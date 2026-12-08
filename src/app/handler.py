"""The member API: everything a user does in the app that is not an upload
(docs/app-plan/04-api.md). Behind `ANY /api/v1/{proxy+}` and the same JWT
authorizer as the desk's API.

Kept apart from src/admin on purpose: its role can read the dataset
(bgucats-data) and never write it, and writes only bgucats-social
(infra/main/app_api.tf). Uploads stay on the desk's capture routes, which
keep the write order of spec §10.

Since milestone F4: who you are (`GET /me`, which makes your account on
the first call) and accepting the terms. Since B2: the cats. Since B3a:
posts, likes and the feed. Since B3b: what a person met, on `/me` and on
each cat (and since 2026-12-02 every cat at once, `/me/cats`, the app's
collection). Since B6: new-cat proposals, and posts held until an admin
decides one. Each later milestone adds its routes to ROUTES.

With the `social` flag off (production until the app opens), every route
answers 404, and nothing here runs.
"""

import base64
import hashlib
import json
import logging
import math
import os
import re
import secrets
import time
from datetime import UTC, datetime, timedelta
from zoneinfo import ZoneInfo

import boto3
from boto3.dynamodb.conditions import Key

from common import (
    achievements,
    admission,
    api,
    cases,
    encounters,
    ids,
    limits,
    media,
    polls,
    proposals,
    regions,
    reports,
    tables,
    text,
)
from common.admission import ROLE_ADMIN
from common.api import ApiError

logger = logging.getLogger()
logger.setLevel(logging.INFO)

DATA_TABLE_NAME = os.environ["DATA_TABLE_NAME"]
SOCIAL_TABLE_NAME = os.environ["SOCIAL_TABLE_NAME"]
MEDIA_BUCKET = os.environ.get("MEDIA_BUCKET", "")
SOCIAL = os.environ.get("SOCIAL", "off") == "on"
SIGNUP_POLICY = os.environ.get("SIGNUP_POLICY", "allowlist")
SIGNUP_DOMAINS = admission.domains_from(os.environ.get("SIGNUP_DOMAINS"))
# The terms a person must accept before they write anything. A new version
# asks everyone again (docs/app-plan/OWNER_STEPS.md, O10).
TERMS_VERSION = os.environ.get("TERMS_VERSION", "draft")
# What the client may offer, per account (infra/main/variables.tf).
FLAGS = json.loads(os.environ.get("FLAGS") or "{}")

dynamodb = boto3.resource("dynamodb")
data_table = dynamodb.Table(DATA_TABLE_NAME)
social_table = dynamodb.Table(SOCIAL_TABLE_NAME)
s3 = boto3.client("s3")

USERNAME_PATTERN = re.compile(r"^[a-z0-9._]{3,20}$")
# Names nobody may hold: they would read as the app speaking.
RESERVED_USERNAMES = frozenset(
    {
        "admin",
        "administrator",
        "api",
        "app",
        "bgu",
        "bgucats",
        "cats",
        "help",
        "me",
        "moderator",
        "null",
        "official",
        "root",
        "staff",
        "support",
        "system",
        "undefined",
    }
)
INVITE_ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789"  # no 0/o, 1/l/i
INVITE_LENGTH = 10
CREATE_ATTEMPTS = 5


class _Taken(Exception):
    """A username or invite code another account already holds."""


# --------------------------------------------------------------------------
# The caller and their account
# --------------------------------------------------------------------------


def _claims(event):
    return (
        event.get("requestContext", {})
        .get("authorizer", {})
        .get("jwt", {})
        .get("claims", {})
    )


def _admit(email):
    """The caller's role, or 403 not_admitted (common.admission)."""
    role = admission.role_for(
        email,
        tables.get_one(data_table, f"ADMIN#{email}"),
        SIGNUP_POLICY,
        SIGNUP_DOMAINS,
    )
    if role is None:
        raise ApiError(
            403, "this account is not let in to BGU Cats", code="not_admitted"
        )
    return role


def username_base(email):
    """A first guess at a username from the address: "Maya.Levi+x@..." ->
    "maya.levi". Chosen properly at first run (G16); this is only a start."""
    local = email.split("@", 1)[0].split("+", 1)[0].lower()
    base = re.sub(r"[^a-z0-9._]", "", local)
    base = re.sub(r"[._]{2,}", ".", base).strip("._")[:16]
    if len(base) < 3:
        base = (base + "cat")[:16] if base else "cat"
    return base


def _candidates(email):
    base = username_base(email)
    if base not in RESERVED_USERNAMES:
        yield base
    while True:
        yield f"{base[:15]}{secrets.randbelow(10_000):04d}"


def _invite_code():
    return "".join(secrets.choice(INVITE_ALPHABET) for _ in range(INVITE_LENGTH))


def _new_account(email, display_name, now):
    """Writes the account in one transaction: the sign-in lookup, the user,
    their username and their invite code. Every key is conditional, so two
    first calls at once make one account (03-data-model.md, "Writes that
    must be all-or-nothing")."""
    user_id = ids.new_ulid()
    names = _candidates(email)
    for _ in range(CREATE_ATTEMPTS):
        username, code = next(names), _invite_code()
        user = {
            "PK": f"USER#{user_id}",
            "SK": "PROFILE",
            "userId": user_id,
            "email": email,
            "username": username,
            "displayName": display_name or username,
            "inviteCode": code,
            "status": "active",
            "language": "en",
            "notifications": True,
            "createdAt": now,
            "GSI2PK": "ENTITY#USER",
            "GSI2SK": now,
        }
        items = [
            {"PK": f"IDENTITY#{email}", "SK": "META", "userId": user_id},
            user,
            {"PK": f"USERNAME#{username}", "SK": "META", "userId": user_id},
            {"PK": f"INVITE#{code}", "SK": "META", "userId": user_id},
        ]
        try:
            social_table.meta.client.transact_write_items(
                TransactItems=[
                    {
                        "Put": {
                            "TableName": SOCIAL_TABLE_NAME,
                            # The resource's client takes plain values, as
                            # everywhere in this project's transactions.
                            "Item": item,
                            "ConditionExpression": "attribute_not_exists(PK)",
                        }
                    }
                    for item in items
                ]
            )
            logger.info("new account user=%s", user_id)
            return user
        except social_table.meta.client.exceptions.TransactionCanceledException as exc:
            reasons = [
                r.get("Code") for r in exc.response.get("CancellationReasons", [])
            ]
            if reasons and reasons[0] == "ConditionalCheckFailed":
                # Another call made this person's account a moment ago.
                return None
            if "ConditionalCheckFailed" not in reasons:
                raise
            # The username or the invite code was taken: try others.
    raise ApiError(503, "could not make the account; try again", code="try_again")


def _account(email, claims):
    """The caller's user item, made on their first call."""
    identity = tables.get_one(social_table, f"IDENTITY#{email}")
    if identity is None:
        name = text.clean(claims.get("name"), "name", 30, required=False)
        made = _new_account(email, name, api.now_iso())
        if made is not None:
            return made
        identity = tables.get_one(social_table, f"IDENTITY#{email}")
    user = tables.get_one(social_table, f"USER#{identity['userId']}", "PROFILE")
    if user is None:
        raise ApiError(503, "the account is being made; try again", code="try_again")
    return user


def _require_usable(user):
    if user.get("status") == "banned":
        raise ApiError(403, "this account is blocked", code="banned")
    if user.get("status") == "deleting":
        raise ApiError(403, "this account is being deleted", code="gone")


# --------------------------------------------------------------------------
# Routes
# --------------------------------------------------------------------------


def _me_payload(user, role):
    return {
        "userId": user["userId"],
        "email": user["email"],
        "username": user["username"],
        # A name just changed is shown to its owner at once; everyone else
        # sees `displayName` until the new one has been checked (B1).
        "displayName": user.get("pendingName") or user["displayName"],
        "namePending": bool(user.get("pendingName")),
        # The same for a photo: the owner sees the new one while it waits.
        "avatar": _avatar_url(user.get("pendingAvatarKey") or user.get("avatarKey")),
        "avatarPending": bool(user.get("pendingAvatarKey")),
        "inviteCode": user["inviteCode"],
        "language": user.get("language", "en"),
        "theme": user.get("theme"),
        "notifications": user.get("notifications", True),
        "role": role,
        "since": user["createdAt"],
        "terms": {
            "current": TERMS_VERSION,
            "accepted": user.get("termsVersion"),
            "required": user.get("termsVersion") != TERMS_VERSION,
        },
        "flags": FLAGS,
        # What the person may do with cases (09-cases.md, H6): all false
        # while the account's `cases` flag is off. `open`: cases are for
        # every member. `member`: may open one (not stopped). `responder`:
        # an admin, who also closes one alone; kept for the iPhone app on
        # `main` until H7 reads `open`.
        # `alerts`: the volunteers' switch (CA13), "Tell me about cats that
        # need help"; false while the flag is off.
        "cases": {
            "member": cases.may_open(user, FLAGS),
            "responder": cases.may_close(user, role, FLAGS),
            "open": cases.enabled(FLAGS),
            "alerts": cases.alerts(user, FLAGS),
        },
    }


def _get_me(user, role, **_):
    return {**_me_payload(user, role), "counters": _counters_of(user)}


def _counters_of(user):
    """What the events Lambda counted from the person's encounters (B3b):
    in all, and this month. A second or two behind a pick or a label."""
    month = _israel_today().isoformat()[:7]
    keys = [
        {"PK": user["PK"], "SK": "STATS#ALL"},
        {"PK": user["PK"], "SK": f"STATS#{month}"},
    ]
    found = {item["SK"]: item for item in _batch_get(social_table, keys)}

    def counts(sk):
        item = found.get(sk, {})
        return {
            "catsMet": _number(item.get("catsMet")),
            "encounters": _number(item.get("encounters")),
        }

    return {"all": counts("STATS#ALL"), "month": counts(f"STATS#{month}")}


NAME_MAX = 30
NAME_CHANGES_PER_DAY = 10
LANGUAGES = ("en", "he", "ru", "ar")
THEMES = ("bgu-light", "bgu-dark", "cats-light", "cats-dark")


def _update_me(user, role, body, **_):
    """`PATCH /me`: the display name, and the settings that follow a person
    from phone to phone. Only the fields sent change.

    A display name is what other people read, so it is written beside the
    published one (`pendingName`) and takes its place once it has been
    checked: the events Lambda does that (publish_name; moderation, C1,
    goes there). Its owner sees it at once. The settings are the person's
    own business and are simply stored.
    """
    sets, removes, values = [], [], {}
    if "displayName" in body:
        require_terms(user)
        name = text.clean(body["displayName"], "displayName", NAME_MAX)
        if name == user["displayName"]:
            # Back to the name everyone already sees: nothing to check.
            removes += ["pendingName", "pendingNameAt"]
        elif name != user.get("pendingName"):
            limits.take(
                social_table, f"{user['userId']}#names", NAME_CHANGES_PER_DAY, 86400
            )
            sets += ["pendingName = :name", "pendingNameAt = :now"]
            values |= {":name": name, ":now": api.now_iso()}
    for field, allowed in (("language", LANGUAGES), ("theme", THEMES)):
        if field in body:
            if body[field] not in allowed:
                raise ApiError(400, f"{field} is one of: {', '.join(allowed)}")
            sets.append(f"#{field} = :{field}")
            values[f":{field}"] = body[field]
    if "notifications" in body:
        if not isinstance(body["notifications"], bool):
            raise ApiError(400, "notifications is true or false")
        sets.append("notifications = :notifications")
        values[":notifications"] = body["notifications"]
    # The volunteers' switch (CA13): only while the account offers cases;
    # with the flag off it is a key like any unknown one. On, the profile
    # also goes on GSI1 for the events Lambda to find (cases.ALERTS_INDEX);
    # off, it leaves it, in the same write.
    if cases.enabled(FLAGS) and "caseAlerts" in body:
        if not isinstance(body["caseAlerts"], bool):
            raise ApiError(400, "caseAlerts is true or false")
        if body["caseAlerts"]:
            sets += ["#alerts = :alerts", "GSI1PK = :alertsIndex", "GSI1SK = :userId"]
            values |= {
                ":alerts": True,
                ":alertsIndex": cases.ALERTS_INDEX,
                ":userId": user["userId"],
            }
        else:
            sets.append("#alerts = :alerts")
            values[":alerts"] = False
            removes += ["GSI1PK", "GSI1SK"]
    if not sets and not removes:
        if "displayName" in body:
            return _get_me(user, role)  # the name it already is
        raise ApiError(
            400, "nothing to change: displayName, language, theme, notifications"
        )

    expression = (f"SET {', '.join(sets)} " if sets else "") + (
        f"REMOVE {', '.join(removes)}" if removes else ""
    )
    names = {f"#{f}": f for f in ("language", "theme") if f"#{f} = :{f}" in sets}
    condition = "attribute_exists(PK)"
    if ":alerts" in values:
        # A person banned, or being deleted, a moment ago is no volunteer:
        # the switch is written only on an active profile, so no pointer
        # outlives the write that removed it.
        names |= {"#alerts": cases.ALERTS, "#s": "status"}
        values[":active"] = "active"
        condition += " AND #s = :active"
    try:
        changed = social_table.update_item(
            Key={"PK": user["PK"], "SK": "PROFILE"},
            UpdateExpression=expression.strip(),
            ConditionExpression=condition,
            ReturnValues="ALL_NEW",
            **({"ExpressionAttributeNames": names} if names else {}),
            **({"ExpressionAttributeValues": values} if values else {}),
        )["Attributes"]
    except social_table.meta.client.exceptions.ConditionalCheckFailedException:
        _require_usable(tables.get_one(social_table, user["PK"], "PROFILE") or {})
        raise
    return _get_me(changed, role)


# Attempts, not successes: a taken name counts, so the route cannot be used
# to ask which names exist more than a few times a day.
USERNAME_CHANGES_PER_DAY = 10


def _clean_username(value):
    """The username as it will be stored, or ApiError(400) saying the rule.
    Lower case, so "Maya" and "maya" are one name; 3 to 20 of a-z, 0-9, dot
    and underscore; a letter or digit at each end; none of the names that
    would read as the app speaking."""
    if not isinstance(value, str):
        raise ApiError(400, "username must be text", code="bad_username")
    name = value.strip().lower()
    if (
        not USERNAME_PATTERN.match(name)
        or name[0] in "._"
        or name[-1] in "._"
        or re.search(r"[._]{2}", name)
    ):
        raise ApiError(
            400,
            "a username is 3 to 20 letters a-z, digits, dots or underscores, "
            "with a letter or digit at each end",
            code="bad_username",
        )
    if name in RESERVED_USERNAMES:
        raise ApiError(409, "that username is not available", code="name_taken")
    return name


def _choose_username(user, role, body, **_):
    """`PUT /me/username`: one transaction, so two people asking for the
    same name at once cannot both get it, and the old name is free the
    moment the new one is held (03-data-model.md, "Writes that must be
    all-or-nothing"). Not held for a check as a display name is: its
    alphabet leaves little to check, and a lookup key cannot be pending.
    C1 adds the check; until then the reserved list is the rule."""
    require_terms(user)
    new = _clean_username(body.get("username"))
    old = user["username"]
    if new == old:
        return _get_me(user, role)
    limits.take(
        social_table, f"{user['userId']}#usernames", USERNAME_CHANGES_PER_DAY, 86400
    )
    client = social_table.meta.client
    try:
        client.transact_write_items(
            TransactItems=[
                {
                    "Put": {
                        "TableName": SOCIAL_TABLE_NAME,
                        "Item": {
                            "PK": f"USERNAME#{new}",
                            "SK": "META",
                            "userId": user["userId"],
                        },
                        "ConditionExpression": "attribute_not_exists(PK)",
                    }
                },
                {
                    "Delete": {
                        "TableName": SOCIAL_TABLE_NAME,
                        "Key": {"PK": f"USERNAME#{old}", "SK": "META"},
                        "ConditionExpression": "userId = :me",
                        "ExpressionAttributeValues": {":me": user["userId"]},
                    }
                },
                {
                    "Update": {
                        "TableName": SOCIAL_TABLE_NAME,
                        "Key": {"PK": user["PK"], "SK": "PROFILE"},
                        "UpdateExpression": "SET username = :new",
                        "ConditionExpression": "username = :old",
                        "ExpressionAttributeValues": {":new": new, ":old": old},
                    }
                },
            ]
        )
    except client.exceptions.TransactionCanceledException as exc:
        reasons = [r.get("Code") for r in exc.response.get("CancellationReasons", [])]
        if reasons and reasons[0] == "ConditionalCheckFailed":
            raise ApiError(409, "that username is taken", code="name_taken")
        # The person's own name changed under this call (two phones).
        raise ApiError(503, "your username just changed; try again", code="try_again")
    return _get_me({**user, "username": new}, role)


# --------------------------------------------------------------------------
# The profile photo (B1b)
# --------------------------------------------------------------------------

AVATAR_CHANGES_PER_DAY = 5
AVATAR_UPLOAD_TTL_SECONDS = 300


def _avatar_url(key):
    """A signed address for a profile photo, or None. An avatar's object is
    never rewritten (a new photo is a new key), so it may be cached like a
    cat's photo."""
    return media.presign(s3, MEDIA_BUCKET, key) if key else None


def _start_avatar(user, **_):
    """`POST /me/avatar`: where to send the picture. The phone has already
    scaled and re-encoded it (02-architecture.md, "Storage"); the upload is
    pinned to this person's own key, to JPEG and to 200 KB."""
    require_terms(user)
    limits.take(
        social_table, f"{user['userId']}#avatars", AVATAR_CHANGES_PER_DAY, 86400
    )
    avatar_id = ids.new_ulid()
    upload = s3.generate_presigned_post(
        Bucket=MEDIA_BUCKET,
        Key=media.avatar_key(user["userId"], avatar_id),
        Fields={"Content-Type": media.AVATAR_TYPE},
        Conditions=[
            {"Content-Type": media.AVATAR_TYPE},
            ["content-length-range", 1, media.AVATAR_MAX_BYTES],
        ],
        ExpiresIn=AVATAR_UPLOAD_TTL_SECONDS,
    )
    return {"avatarId": avatar_id, "upload": upload}


def _complete_avatar(user, role, avatar_id, **_):
    """`POST /me/avatar/{id}/complete`: the picture arrived. Checked by its
    own bytes, never by what the phone said it was, and refused if it still
    carries the camera's metadata. Then it waits beside the published one
    (`pendingAvatarKey`) for the events Lambda, as a changed name does."""
    key = media.avatar_key(user["userId"], avatar_id)
    if key in (user.get("pendingAvatarKey"), user.get("avatarKey")):
        return _get_me(user, role)  # a retry of a call that already worked
    try:
        head = s3.head_object(Bucket=MEDIA_BUCKET, Key=key)
        start = s3.get_object(
            Bucket=MEDIA_BUCKET, Key=key, Range=f"bytes=0-{media.AVATAR_HEAD_BYTES - 1}"
        )["Body"].read()
    except s3.exceptions.ClientError:
        raise ApiError(409, "the photo has not reached storage yet", code="try_again")
    problem = (
        "it is too large"
        if head["ContentLength"] > media.AVATAR_MAX_BYTES
        else media.jpeg_problem(start)
    )
    if problem:
        _delete_avatar_objects(user, keep=_avatar_keys(user))
        raise ApiError(
            400, f"this photo cannot be a profile photo: {problem}", code="bad_photo"
        )
    changed = social_table.update_item(
        Key={"PK": user["PK"], "SK": "PROFILE"},
        UpdateExpression="SET pendingAvatarKey = :key, pendingAvatarAt = :now",
        ConditionExpression="attribute_exists(PK)",
        ExpressionAttributeValues={":key": key, ":now": api.now_iso()},
        ReturnValues="ALL_NEW",
    )["Attributes"]
    # What this photo replaces, and any upload that was never confirmed.
    # The published one stays until this one is.
    _delete_avatar_objects(changed, keep=_avatar_keys(changed))
    return _get_me(changed, role)


def _remove_avatar(user, role, **_):
    """`DELETE /me/avatar`: back to the cat's face, at once and for everyone."""
    changed = social_table.update_item(
        Key={"PK": user["PK"], "SK": "PROFILE"},
        UpdateExpression="REMOVE avatarKey, pendingAvatarKey, pendingAvatarAt",
        ConditionExpression="attribute_exists(PK)",
        ReturnValues="ALL_NEW",
    )["Attributes"]
    _delete_avatar_objects(changed, keep=set())
    return _get_me(changed, role)


def _avatar_keys(user):
    return {user.get("avatarKey"), user.get("pendingAvatarKey")} - {None}


def _delete_avatar_objects(user, keep):
    """Every version of every object under this person's avatar prefix that
    is not in `keep`. The bucket keeps versions, so a plain delete would
    leave the picture there: a removed photo has to be gone."""
    prefix = f"avatars/{user['userId']}/"
    paginator = s3.get_paginator("list_object_versions")
    for page in paginator.paginate(Bucket=MEDIA_BUCKET, Prefix=prefix):
        targets = [
            {"Key": v["Key"], "VersionId": v["VersionId"]}
            for v in (page.get("Versions", []) + page.get("DeleteMarkers", []))
            if v["Key"] not in keep
        ]
        if targets:
            s3.delete_objects(Bucket=MEDIA_BUCKET, Delete={"Objects": targets})


def _delete_me(user, body, claims=None, **_):
    """`DELETE /me`, body `{"confirm": "delete"}`: the account goes
    (03-data-model.md, "Deleting an account"; D14). This marks it
    `deleting`, after which every call by this person, this one again
    included, answers `gone`; the events Lambda does the rest from that
    change, a step at a time (`delete_account` in src/events/handler.py).

    Two parts are done here, because only this Lambda may do them: the
    profile photo's objects (the events Lambda has no access to the
    bucket), and the list of cats whose polls and feedings the job must
    look through (it cannot read the dataset, where the cats are listed).

    The job's first step signs the person out everywhere and deletes their
    Cognito user (B10b), which only the token says: Cognito names a Google
    user `Google_…`, and nothing in the tables does. So the token's
    `cognito:username` is kept on the profile here, in the same write
    that marks it `deleting`."""
    if body.get("confirm") != "delete":
        raise ApiError(400, 'confirm is "delete"', code="confirm")
    cognito_user = str((claims or {}).get("cognito:username") or "")
    try:
        social_table.update_item(
            Key={"PK": user["PK"], "SK": "PROFILE"},
            # The volunteers' switch and its pointer go in this write (CA13):
            # nobody being deleted is told of a case.
            UpdateExpression=(
                "SET #s = :deleting, deletingAt = :now, deletingCats = :cats, "
                "deletionStep = :zero"
                + (", cognitoUser = :cognito" if cognito_user else "")
                + f" REMOVE {cases.ALERTS}, GSI1PK, GSI1SK"
            ),
            # Banned a moment ago, or a second call: the ban stands, and a
            # deletion already started is not started again.
            ConditionExpression="#s = :active",
            ExpressionAttributeNames={"#s": "status"},
            ExpressionAttributeValues={
                ":active": "active",
                ":deleting": "deleting",
                ":now": api.now_iso(),
                ":cats": sorted({c["catId"] for c in _cats()}),
                ":zero": 0,
                **({":cognito": cognito_user} if cognito_user else {}),
            },
        )
    except social_table.meta.client.exceptions.ConditionalCheckFailedException:
        fresh = tables.get_one(social_table, user["PK"], "PROFILE") or {}
        _require_usable(fresh)
        raise ApiError(403, "this account is being deleted", code="gone") from None
    _delete_avatar_objects(user, keep=set())
    logger.info("deleting user=%s", user["userId"])
    return {"deleting": True}


def _accept_terms(user, role, body, **_):
    version = body.get("version")
    if version != TERMS_VERSION:
        raise ApiError(409, "these are not the current terms", code="stale_terms")
    now = api.now_iso()
    social_table.update_item(
        Key={"PK": user["PK"], "SK": "PROFILE"},
        UpdateExpression="SET termsVersion = :v, termsAcceptedAt = :now",
        ExpressionAttributeValues={":v": version, ":now": now},
    )
    return _me_payload({**user, "termsVersion": version, "termsAcceptedAt": now}, role)


# A phone that takes notifications (B9). At most this many per person: a
# sixth pushes out the one heard from longest ago.
MAX_DEVICES = 5
APNS_TOKEN = re.compile(r"^[0-9a-f]{64,200}$")
APNS_ENVIRONMENTS = ("production", "development")


def _devices(user):
    return tables.query_all(
        social_table,
        KeyConditionExpression=Key("PK").eq(user["PK"]) & Key("SK").begins_with("DEVICE#"),
        ConsistentRead=True,
    )


def _put_device(user, device_id, body, **_):
    """`PUT /me/devices/{deviceId}`: this phone's address for Apple's
    notifications, and which of Apple's two worlds it belongs to (a build
    from Xcode is `development`, TestFlight and the App Store `production`).
    Sent by the phone at every launch with notifications on: the same call
    again only renews it. The events Lambda reads it and nothing else does;
    no route gives a token back."""
    token = body.get("apnsToken")
    if not isinstance(token, str) or not APNS_TOKEN.match(token):
        raise ApiError(400, "apnsToken is the device token, in lowercase hex")
    environment = body.get("environment")
    if environment not in APNS_ENVIRONMENTS:
        raise ApiError(400, "environment is production or development")
    now = api.now_iso()
    social_table.put_item(
        Item={
            "PK": user["PK"],
            "SK": f"DEVICE#{device_id}",
            "userId": user["userId"],
            "deviceId": device_id,
            "apnsToken": token,
            "environment": environment,
            "updatedAt": now,
        }
    )
    devices = sorted(_devices(user), key=lambda d: d.get("updatedAt") or "", reverse=True)
    for old in devices[MAX_DEVICES:]:
        social_table.delete_item(Key={"PK": old["PK"], "SK": old["SK"]})
    return {"deviceId": device_id, "environment": environment, "updatedAt": now}


def _delete_device(user, device_id, **_):
    """`DELETE /me/devices/{deviceId}`: at sign-out, and when the person
    turns notifications off on this phone. Removing one that is not there
    removes nothing and says the same."""
    social_table.delete_item(Key={"PK": user["PK"], "SK": f"DEVICE#{device_id}"})
    return {"deviceId": device_id, "removed": True}


def require_terms(user):
    """For every route that writes (B1 onward): the terms come first."""
    if user.get("termsVersion") != TERMS_VERSION:
        raise ApiError(403, "accept the terms first", code="terms_required")


# --------------------------------------------------------------------------
# Cats (B2)
# --------------------------------------------------------------------------

ISRAEL = ZoneInfo("Asia/Jerusalem")
BATCH_GET_LIMIT = 100
CAT_PAGE_PHOTOS = 12
# Where a photo was made (#108), as every photo in an answer says: the
# camera on the spot, or the phone's gallery. Bots' photos say "camera".
ORIGIN_CAMERA = "camera"
ORIGIN_GALLERY = "gallery"
# A cat of the day is one seen this recently, when there is any.
CAT_OF_THE_DAY_DAYS = 30


def _cats():
    return tables.query_all(
        data_table,
        IndexName="GSI2",
        KeyConditionExpression=Key("GSI2PK").eq("ENTITY#CAT"),
        ScanIndexForward=True,
    )


def _counters(cat_ids):
    """Each cat's public counters (CAT#{id} / PUBLIC in bgucats-social),
    kept by the events Lambda. A cat with none yet has none."""
    found = {}
    name = social_table.name
    client = social_table.meta.client  # plain values, like the table itself
    keys = [{"PK": f"CAT#{c}", "SK": "PUBLIC"} for c in cat_ids]
    for start in range(0, len(keys), BATCH_GET_LIMIT):
        request = {name: {"Keys": keys[start : start + BATCH_GET_LIMIT]}}
        while request:
            answer = client.batch_get_item(RequestItems=request)
            for item in answer["Responses"].get(name, []):
                found[item["PK"].removeprefix("CAT#")] = item
            request = answer.get("UnprocessedKeys") or None
    return found


shown_name = polls.shown_name


def _photos_of(cat_id, newest_first, limit):
    """Labeled photos of a cat, not videos (no derivatives exist for them)."""
    photos, query = (
        [],
        {
            "IndexName": "GSI3",
            "KeyConditionExpression": Key("GSI3PK").eq(f"CAT#{cat_id}"),
            "ScanIndexForward": not newest_first,
            "Limit": max(limit * 2, 10),
        },
    )
    while len(photos) < limit:
        page = data_table.query(**query)
        photos += [p for p in page["Items"] if p.get("mediaType") != "video"]
        if "LastEvaluatedKey" not in page:
            break
        query["ExclusiveStartKey"] = page["LastEvaluatedKey"]
    return photos[:limit]


def _number(value):
    return int(value) if value is not None else 0


# The grade looks at this month and the two before (D9).
GPA_MONTHS = 3


def _popularity(public, today):
    """A cat's popularity now: its counted encounters, and the points they
    earned, over the current month and the two before (`pop{yyyy-mm}`, kept
    by the events Lambda)."""
    month, total = today.isoformat()[:7], 0
    for _ in range(GPA_MONTHS):
        total += _number(public.get(f"pop{month}"))
        month = _previous_month(month)
    return total


def grades(counters, today):
    """{catId: GPA}: a popularity grade the app works out; nobody grades a
    cat (D9). `1 + 3 × √(popularity ÷ the most popular cat's)`, to one
    decimal, so the most popular cat has 4.0 and the square root keeps the
    rest of the campus off the floor. A cat nobody met in that time has
    none, not a low one. With the `gpa` flag off, nobody has one."""
    if not FLAGS.get("gpa"):
        return {}
    popular = {c: _popularity(public, today) for c, public in counters.items()}
    top = max(popular.values(), default=0)
    return {
        c: round(1 + 3 * math.sqrt(points / top), 1)
        for c, points in popular.items()
        if points > 0
    }


def public_cat(cat, public, cover, gpa=None):
    """What a user may see of a cat. The desk's own fields (notes, who
    created it) never leave here: tests/app/test_cats.py lists every key."""
    name, source = shown_name(cat, public)
    return {
        "gpa": gpa,
        "catId": cat["catId"],
        "name": name,
        "nameSource": source,
        "regionId": cat.get("usualRegionId"),
        "coat": cat.get("coat"),
        "cover": media.photo_urls(s3, MEDIA_BUCKET, cover["photoId"])
        if cover
        else None,
        "photoCount": _number(cat.get("photoCount")),
        "posts": _number(public.get("posts")),
        "likes": _number(public.get("likes")),
        "lastSeenAt": public.get("lastSeenAt"),
        "lastFedAt": public.get("lastFedAt"),
        "firstSeenAt": cat.get("createdAt"),
    }


def cat_of_the_day(cats, today):
    """The same cat for everyone on one Israel day, and nothing stored: among
    cats with a photo, seen in the last 30 days if any were, the one at
    hash(date) mod count."""
    shown = [c for c in cats if c["cover"]]
    since = (today - timedelta(days=CAT_OF_THE_DAY_DAYS)).isoformat()
    recent = [c for c in shown if (c["lastSeenAt"] or "") >= since]
    pool = sorted(recent or shown, key=lambda c: c["catId"])
    if not pool:
        return None
    digest = hashlib.sha256(today.isoformat().encode()).digest()
    return pool[int.from_bytes(digest[:8], "big") % len(pool)]["catId"]


def _israel_today():
    return datetime.now(UTC).astimezone(ISRAEL).date()


def _get_cats(**_):
    cats = _cats()
    counters = _counters([c["catId"] for c in cats])
    today = _israel_today()
    gpa = grades(counters, today)
    listed = []
    for cat in cats:
        cat_id = cat["catId"]
        cover = next(iter(_photos_of(cat_id, newest_first=False, limit=1)), None)
        listed.append(
            public_cat(cat, counters.get(cat_id, {}), cover, gpa.get(cat_id))
        )
    return {"cats": listed, "catOfTheDay": cat_of_the_day(listed, today)}


def _get_cat(user, cat_id, **_):
    cat = tables.get_one(data_table, f"CAT#{cat_id}")
    if cat is None:
        raise ApiError(404, "no such cat", code="gone")
    public = tables.get_one(social_table, f"CAT#{cat_id}", "PUBLIC") or {}
    photos = _photos_of(cat_id, newest_first=True, limit=CAT_PAGE_PHOTOS)
    oldest = next(iter(_photos_of(cat_id, newest_first=False, limit=1)), None)
    # A grade is relative to the most popular cat, so it needs them all.
    gpa = grades(_counters([c["catId"] for c in _cats()]), _israel_today())
    return {
        "cat": {
            **public_cat(cat, public, oldest, gpa.get(cat_id)),
            "bio": cat.get("bio") or "",
            "met": _met(user, cat_id),
            "photos": [
                {
                    "photoId": p["photoId"],
                    **media.photo_urls(s3, MEDIA_BUCKET, p["photoId"]),
                    "origin": p.get("origin") or ORIGIN_CAMERA,
                }
                for p in photos
            ],
        }
    }


def _met(user, cat_id):
    """The caller and this cat: how often and since when (B3b), or None."""
    item = tables.get_one(social_table, user["PK"], f"MET#{cat_id}")
    if item is None:
        return None
    return _met_counts(item)


def _met_counts(item):
    """A `MET#` item as the app reads it, on a cat's page and in the
    collection alike."""
    return {
        "encounters": _number(item.get("encounters")),
        "days": _number(item.get("days")),
        "firstDay": item.get("firstDay"),
        "lastDay": item.get("lastDay"),
    }


def _my_cats(user, **_):
    """`GET /me/cats`: every cat the caller met, the one met last first, each
    `{catId, encounters, days, firstDay, lastDay}`: the app's collection.

    The caller's `MET#` items, which the events Lambda keeps from their
    encounters (the label, else their own pick or post's claim; nothing for
    a rejected one), in one Query. A cat that is gone (deleted, or merged
    into another) is left out: its item goes a moment after the label
    moves, and a slot for no cat would never fill. Every cat listed is
    public (`GET /cats` lists them all). Names and covers are `GET /cats`',
    which the phone already holds for the gallery, and which is also every
    slot of the collection, met or not; so nothing here signs a photo."""
    met = tables.query_all(
        social_table,
        KeyConditionExpression=Key("PK").eq(user["PK"])
        & Key("SK").begins_with("MET#"),
    )
    there = {
        cat["catId"]
        for cat in _batch_get(
            data_table, [{"PK": f"CAT#{m['catId']}", "SK": "META"} for m in met]
        )
    }
    met = [m for m in met if m["catId"] in there]
    met.sort(key=lambda m: (m.get("lastDay") or "", m["catId"]), reverse=True)
    return {"cats": [{"catId": m["catId"], **_met_counts(m)} for m in met]}


# --------------------------------------------------------------------------
# The name poll (B4)
# --------------------------------------------------------------------------

SUGGESTIONS_PER_DAY = 10
SUGGESTIONS_PER_CAT_PER_DAY = 3
VOTES_PER_HOUR = 60
# A vote reads, then writes on the condition that what it read still holds;
# someone else's vote in between means reading again.
VOTE_ATTEMPTS = 4


def _require_cat(cat_id):
    cat = tables.get_one(data_table, f"CAT#{cat_id}")
    if cat is None:
        raise ApiError(404, "no such cat", code="gone")
    return cat


def _admins_name(cat):
    """(key, name) of the name the admins gave the cat, or (None, None). It
    stands in the poll from the start, so people can vote to keep it."""
    try:
        name = polls.clean_name(cat.get("name"))
    except ApiError:
        return None, None  # none, or one the poll cannot hold
    return name.casefold(), name


def _options(cat_id):
    return tables.query_all(
        social_table,
        KeyConditionExpression=Key("PK").eq(f"CAT#{cat_id}")
        & Key("SK").begins_with("NAME#"),
        ConsistentRead=True,
    )


def _names_view(cat, user):
    """The poll as this person may see it: the live options with their
    votes, most first; their own vote; and their own suggestion while it is
    being checked or if it was refused. Nobody else's pending name."""
    cat_id, me = cat["catId"], user["userId"]
    options = _options(cat_id)
    public = tables.get_one(social_table, f"CAT#{cat_id}", "PUBLIC") or {}
    vote = tables.get_one(social_table, f"CAT#{cat_id}", f"VOTE#{me}")
    mine = vote["nameKey"] if vote else None
    # A vote for a name an admin has since removed is no vote (it is deleted
    # a moment later, by the events Lambda).
    if mine and any(
        o["nameKey"] == mine and o["status"] in ("removed", "rejected") for o in options
    ):
        mine = None

    live = [o for o in options if o["status"] == "live"]
    key, name = _admins_name(cat)
    if key and key not in {o["nameKey"] for o in options}:
        live.append({"nameKey": key, "name": name, "votes": 0, "createdAt": ""})
    live.sort(key=lambda o: (-_number(o.get("votes")), o.get("createdAt") or "", o["nameKey"]))
    own = [
        o
        for o in options
        if o.get("suggestedBy") == me and o["status"] in ("pending", "rejected")
    ]
    own.sort(key=lambda o: o.get("createdAt") or "")

    # The leader as these options make it, not as the events Lambda last
    # wrote it: the page that just voted must not show the vote and the old
    # name together. The same rule as `lead` in src/events/handler.py.
    leader = polls.leader(live)
    locked = public.get("lockedName")

    def shown(option, **extra):
        return {
            "nameKey": option["nameKey"],
            "name": option["name"],
            "votes": _number(option.get("votes")),
            "leading": option is leader,
            "mine": option["nameKey"] == mine,
            **extra,
        }

    shown_now, source = shown_name(
        cat, {"lockedName": locked, "leaderName": leader["name"] if leader else None}
    )
    return {
        "catId": cat_id,
        "name": shown_now,
        "nameSource": source,
        "options": [shown(o) for o in live]
        + [shown(o, pending=True) for o in own if o["status"] == "pending"],
        "total": sum(_number(o.get("votes")) for o in live),
        "locked": locked,
        "myVote": mine,
        "mySuggestion": {"name": own[-1]["name"], "status": own[-1]["status"]}
        if own
        else None,
    }


def _get_names(user, cat_id, **_):
    return _names_view(_require_cat(cat_id), user)


def _votes_change(cat_id, option, by):
    """One option's count moved by `by`, for a transaction, on the condition
    that the option is still in the state it was read in: the total counts
    live options only, so a name going live between the read and the write
    must fail the write, not be miscounted."""
    return {
        "Update": {
            "TableName": social_table.name,
            "Key": polls.option_key(cat_id, option["nameKey"]),
            "UpdateExpression": "ADD votes :by",
            "ConditionExpression": "#status = :status",
            "ExpressionAttributeNames": {"#status": "status"},
            "ExpressionAttributeValues": {":by": by, ":status": option["status"]},
        }
    }


def _move_vote(cat, user, new_key, create=None):
    """The caller's vote moves to `new_key` (None takes it back), in one
    transaction (03-data-model.md, "Writes that must be all-or-nothing"):
    one off the old option, one on the new, the vote item itself, and the
    cat's total if a live option gained or lost. The vote item must still
    say what was read, so two taps at once cannot count twice.

    `create` is a new option to write with the vote: a suggestion."""
    cat_id, me = cat["catId"], user["userId"]
    client = social_table.meta.client
    for _ in range(VOTE_ATTEMPTS):
        vote = tables.get_one(social_table, f"CAT#{cat_id}", f"VOTE#{me}")
        old_key = vote["nameKey"] if vote else None
        if old_key == new_key:
            return
        items, total = [], 0
        if old_key:
            old = tables.get_one(social_table, f"CAT#{cat_id}", f"NAME#{old_key}")
            # A name an admin removed or the check refused is out of the
            # poll and its count is no longer this vote's to change: the
            # events Lambda takes its votes away as a whole (`remove_name`).
            if old and old["status"] in ("live", "pending"):
                items.append(_votes_change(cat_id, old, -1))
                total -= old["status"] == "live"
        if new_key:
            new = tables.get_one(social_table, f"CAT#{cat_id}", f"NAME#{new_key}")
            if new is None and create is None:
                raise ApiError(404, "no such name in this poll", code="gone")
            if new is None:
                items.append(
                    {
                        "Put": {
                            "TableName": social_table.name,
                            "Item": create,
                            "ConditionExpression": "attribute_not_exists(PK)",
                        }
                    }
                )
                total += create["status"] == "live"
            else:
                if new["status"] in ("rejected", "removed"):
                    raise ApiError(409, "this name was not accepted", code="not_accepted")
                if new["status"] == "pending" and new.get("suggestedBy") != me:
                    raise ApiError(
                        409, "that name is being checked; try again", code="try_again"
                    )
                items.append(_votes_change(cat_id, new, 1))
                total += new["status"] == "live"
            was = (
                {
                    "ConditionExpression": "nameKey = :old",
                    "ExpressionAttributeValues": {":old": old_key},
                }
                if old_key
                else {"ConditionExpression": "attribute_not_exists(PK)"}
            )
            at = api.now_iso()
            items.append(
                {
                    "Put": {
                        "TableName": social_table.name,
                        "Item": {
                            **polls.vote_key(cat_id, me),
                            "catId": cat_id,
                            "userId": me,
                            "nameKey": new_key,
                            "at": at,
                            # In the feed's index, where a friend's vote
                            # becomes a card (`_vote_card`). One item per
                            # person per cat, so a changed vote moves and a
                            # vote taken back is gone from the feed too.
                            "GSI2PK": f"FEED#{_month(at)}",
                            "GSI2SK": f"{at}#V#{cat_id}#{me}",
                        },
                        **was,
                    }
                }
            )
        else:
            items.append(
                {
                    "Delete": {
                        "TableName": social_table.name,
                        "Key": polls.vote_key(cat_id, me),
                        "ConditionExpression": "nameKey = :old",
                        "ExpressionAttributeValues": {":old": old_key},
                    }
                }
            )
        if total:
            items.append(_cat_counts(cat_id, voteTotal=total))
        try:
            client.transact_write_items(TransactItems=items)
            return
        except client.exceptions.TransactionCanceledException:
            continue  # the poll moved under this vote: read it again
    raise ApiError(503, "the poll is busy; try again", code="try_again")


def _suggest_name(user, cat_id, body, **_):
    """`POST /cats/{id}/names`: a name for the poll. One that is already an
    option, whatever its capitals, is a vote for it. A new one is written
    as pending with its author's vote and is theirs alone until it has been
    checked (the events Lambda, where moderation goes, C1)."""
    require_terms(user)
    cat = _require_cat(cat_id)
    name = polls.clean_name(body.get("name"))
    key, me = name.casefold(), user["userId"]
    if tables.get_one(social_table, f"CAT#{cat_id}", f"NAME#{key}"):
        limits.take(social_table, f"{me}#votes", VOTES_PER_HOUR, 3600)
        _move_vote(cat, user, key)
        return _names_view(cat, user)

    limits.take(social_table, f"{me}#suggestions", SUGGESTIONS_PER_DAY, 86400)
    limits.take(
        social_table, f"{me}#suggestions#{cat_id}", SUGGESTIONS_PER_CAT_PER_DAY, 86400
    )
    # The admins' own name needs no check: everyone reads it already.
    admins_key, admins_name = _admins_name(cat)
    theirs = key == admins_key
    option = {
        **polls.option_key(cat_id, key),
        "catId": cat_id,
        "nameKey": key,
        "name": admins_name if theirs else name,
        "votes": 1,
        "status": "live" if theirs else "pending",
        "createdAt": api.now_iso(),
    }
    if not theirs:
        option["suggestedBy"] = me
    _move_vote(cat, user, key, create=option)
    return _names_view(cat, user)


def _vote(user, cat_id, body, **_):
    """`PUT /cats/{id}/vote`: the caller's one vote on this cat, moved."""
    require_terms(user)
    cat = _require_cat(cat_id)
    key = body.get("nameKey")
    if not isinstance(key, str) or not key:
        raise ApiError(400, "nameKey is the option to vote for")
    limits.take(social_table, f"{user['userId']}#votes", VOTES_PER_HOUR, 3600)
    create = None
    admins_key, admins_name = _admins_name(cat)
    if key == admins_key:
        # The first vote for the admins' own name writes it into the poll.
        create = {
            **polls.option_key(cat_id, key),
            "catId": cat_id,
            "nameKey": key,
            "name": admins_name,
            "votes": 1,
            "status": "live",
            "createdAt": api.now_iso(),
        }
    _move_vote(cat, user, key, create=create)
    return _names_view(cat, user)


def _unvote(user, cat_id, **_):
    """`DELETE /cats/{id}/vote`: taken back. Not voting is not writing, so
    it needs neither the terms nor a place in the hour's votes."""
    cat = _require_cat(cat_id)
    _move_vote(cat, user, None)
    return _names_view(cat, user)


# --------------------------------------------------------------------------
# Achievements (B7)
# --------------------------------------------------------------------------


def _get_achievements(user, **_):
    """`GET /achievements`: points and the level they make, the counters,
    and every badge with whether it is earned. All of it is the events
    Lambda's bookkeeping, a second or two behind, except "Dean's List",
    which is asked of the cats as they stand: you have met every cat whose
    grade is at or over the mark, while there is such a cat."""
    rules = achievements.rules()
    stats = tables.get_one(social_table, user["PK"], "STATS#ALL") or {}
    mine = tables.query_all(
        social_table,
        KeyConditionExpression=Key("PK").eq(user["PK"]),
        ConsistentRead=True,
    )
    held = {
        i["SK"].removeprefix("BADGE#"): i["at"]
        for i in mine
        if i["SK"].startswith("BADGE#")
    }
    met = {i["catId"] for i in mine if i["SK"].startswith("MET#")}
    mark = rules["badges"]["deans-list"]["gpa"]
    gpa = grades(_counters([c["catId"] for c in _cats()]), _israel_today())
    top = {cat for cat, grade in gpa.items() if grade >= mark}
    feeding = bool(FLAGS.get("feeding"))
    # What encounters earned and what feedings earned are kept apart, each
    # by its own recount (the events Lambda), and added here.
    points = _number(stats.get("points")) + (
        _number(stats.get("fedPoints")) if feeding else 0
    )
    return {
        "points": points,
        "level": achievements.level_of(points),
        "counters": {
            "catsMet": _number(stats.get("catsMet")),
            "encounters": _number(stats.get("encounters")),
            "posts": _number(stats.get("posts")),
            **({"catsFed": _number(stats.get("catsFed"))} if feeding else {}),
        },
        "badges": [
            {
                "id": badge,
                "earned": bool(top) and top <= met
                if badge == "deans-list"
                else badge in held,
                "at": held.get(badge),
            }
            for badge in rules["badges"]
            if feeding or badge != "snack-giver"
        ],
        "rules": [
            *([{"id": "feed", "points": rules["points"]["feed"]}] if feeding else []),
            {"id": "post", "points": rules["points"]["post"]},
        ],
    }


# --------------------------------------------------------------------------
# The global top (the owner's word of 2026-12-02)
# --------------------------------------------------------------------------
#
# Every member with points, most first: Social's list in the iPhone app.
# The events Lambda keeps each person's `STATS#ALL` item on GSI2 as
# `TOP#ALL` / `{points, ten digits}#{userId}` (`place_on_top` in
# src/events/handler.py), so the first of them are one Query, highest
# first. Nobody with no points, and nobody banned, is on it.

TOP_PK = "TOP#ALL"
TOP_SIZE = 50
# Entries read at a time: more than the top holds, for the people a block
# or an account going away leaves out of it.
TOP_READ = 100


def _top_points(key):
    """The points in an entry's sort key."""
    return int(key.split("#", 1)[0])


def _ranked(entries):
    """Ranks as a race's: one more than the people above, so people with
    the same points share a place (1, 2, 2, 4)."""
    rank, last = 0, None
    for place, entry in enumerate(entries, 1):
        if entry["points"] != last:
            rank, last = place, entry["points"]
        entry["rank"] = rank
    return entries


def _top_row(profile, points, me):
    """A person on the top: what others see of them (`_person_brief`); the
    caller's own row as they see themselves elsewhere (`GET /me`)."""
    row = {**_person_brief(profile), "points": points, "me": profile["userId"] == me}
    if row["me"]:
        row["displayName"] = profile.get("pendingName") or profile["displayName"]
        row["avatar"] = _avatar_url(
            profile.get("pendingAvatarKey") or profile.get("avatarKey")
        )
    return row


def _get_top(user, **_):
    """`GET /top`: the first fifty members by points, each with their rank,
    and the caller's own row (`me`), with their rank wherever they are;
    `rank` is null while they have no points. Never anyone a block keeps
    apart from the caller, either way, and never an account that is not
    active: they are left out, and the ranks are counted among the people
    shown, so a gap never says that someone was left out."""
    me = user["userId"]
    hidden = _hidden(me)
    shown, start = [], None
    while len(shown) < TOP_SIZE:
        page = social_table.query(
            IndexName="GSI2",
            KeyConditionExpression=Key("GSI2PK").eq(TOP_PK),
            ScanIndexForward=False,
            Limit=TOP_READ,
            **({"ExclusiveStartKey": start} if start else {}),
        )
        entries = [
            (i["PK"].removeprefix("USER#"), _top_points(i["GSI2SK"]))
            for i in page["Items"]
        ]
        wanted = [user_id for user_id, _ in entries if user_id not in hidden]
        profiles = {
            p["userId"]: p
            for p in _batch_get(
                social_table, [{"PK": f"USER#{i}", "SK": "PROFILE"} for i in wanted]
            )
        }
        for user_id, points in entries:
            profile = profiles.get(user_id)
            if profile and profile.get("status") == "active":
                shown.append(_top_row(profile, points, me))
        start = page.get("LastEvaluatedKey")
        if not start:
            break
    _ranked(shown)
    people = shown[:TOP_SIZE]
    mine = next((row for row in shown if row["me"]), None)
    if mine is None:
        mine = _my_place(user, hidden)
    return {"people": people, "me": mine}


def _my_place(user, hidden):
    """The caller's row when the top as read does not reach them: their
    points, and one more than the people above them on the whole top, less
    those a block keeps apart. (An account in the minute its deletion takes
    may still be counted above.)"""
    stats = tables.get_one(social_table, user["PK"], "STATS#ALL") or {}
    points = _number(stats.get("points")) + _number(stats.get("fedPoints"))
    row = {**_top_row(user, points, user["userId"]), "rank": None}
    if points <= 0:
        return row
    above = 0
    kwargs = {
        "IndexName": "GSI2",
        "KeyConditionExpression": Key("GSI2PK").eq(TOP_PK)
        & Key("GSI2SK").gte(f"{points + 1:010d}"),
        "Select": "COUNT",
    }
    while True:
        page = social_table.query(**kwargs)
        above += page["Count"]
        if "LastEvaluatedKey" not in page:
            break
        kwargs["ExclusiveStartKey"] = page["LastEvaluatedKey"]
    theirs = _batch_get(
        social_table, [{"PK": f"USER#{i}", "SK": "STATS#ALL"} for i in sorted(hidden)]
    )
    above -= sum(
        1
        for i in theirs
        if i.get("GSI2PK") == TOP_PK and _top_points(i["GSI2SK"]) > points
    )
    row["rank"] = above + 1
    return row


# --------------------------------------------------------------------------
# Feedings (B7c, D10)
# --------------------------------------------------------------------------

FEEDINGS_PER_DAY = 6
FEED_AGAIN_AFTER_S = 4 * 3600


def _clock():
    return time.time()


def _feed(user, cat_id, body, **_):
    """`POST /cats/{id}/feedings`: the caller fed this cat, now.

    One log per cat per person every four hours, held by a pointer item
    whose condition is the rule, so two phones at once cannot both pass;
    six logs a day. The same `feedingId` again answers as the first time.
    Writes the feeding under the cat (which the events Lambda follows: the
    cat's "last fed", the person's points) and a copy under the person,
    which is how their feedings are counted again from nothing."""
    if not FLAGS.get("feeding"):
        raise ApiError(404, "not found")
    feeding_id = api.ulid_param(body, "feedingId")
    spot_id = body.get("spotId")
    if spot_id is not None and spot_id not in regions.feeding_spot_ids():
        raise ApiError(400, "spotId is not a feeding spot")
    _require_cat(cat_id)
    me = user["userId"]
    pointer = tables.get_one(social_table, user["PK"], f"FEDCAT#{cat_id}")
    if pointer and pointer.get("feedingId") == feeding_id:
        return {"lastFedAt": pointer["at"], "feedingId": feeding_id}  # asked twice

    now = _clock()
    again = int(_number((pointer or {}).get("atS"))) + FEED_AGAIN_AFTER_S
    too_soon = ApiError(
        429,
        "You logged a feeding for this cat a short while ago.",
        code="too_soon",
        details={"retryAfter": max(1, math.ceil(again - now))},
    )
    if pointer and now < again:
        raise too_soon
    limits.take(social_table, f"{me}#feedings", FEEDINGS_PER_DAY, 86400, now=now)

    at = datetime.fromtimestamp(now, UTC).strftime("%Y-%m-%dT%H:%M:%S.%fZ")
    feeding = {
        "feedingId": feeding_id,
        "catId": cat_id,
        "userId": me,
        "at": at,
        "day": encounters.day_of(at),
        **({"spotId": spot_id} if spot_id else {}),
    }
    client = social_table.meta.client
    name = social_table.name
    new = {"ConditionExpression": "attribute_not_exists(PK)"}
    try:
        client.transact_write_items(
            TransactItems=[
                {
                    "Put": {
                        "TableName": name,
                        "Item": {"PK": f"CAT#{cat_id}", "SK": f"FED#{at}#{me}", **feeding},
                        **new,
                    }
                },
                {
                    "Put": {
                        "TableName": name,
                        "Item": {"PK": user["PK"], "SK": f"FED#{at}#{cat_id}", **feeding},
                        **new,
                    }
                },
                {
                    "Put": {
                        "TableName": name,
                        "Item": {
                            "PK": user["PK"],
                            "SK": f"FEDCAT#{cat_id}",
                            "catId": cat_id,
                            "feedingId": feeding_id,
                            "at": at,
                            "atS": int(now),
                        },
                        "ConditionExpression": "attribute_not_exists(PK) OR atS <= :before",
                        "ExpressionAttributeValues": {
                            ":before": int(now) - FEED_AGAIN_AFTER_S
                        },
                    }
                },
            ]
        )
    except client.exceptions.TransactionCanceledException:
        raise too_soon from None  # another phone of theirs got there first
    return {"lastFedAt": at, "feedingId": feeding_id}


# --------------------------------------------------------------------------
# Friends (B5)
# --------------------------------------------------------------------------
#
# People become friends through an invite link, at once: sharing your link
# is consent (D4). A friendship is two items, one under each person, always
# written and deleted together (03-data-model.md, invariant 5).

INVITES_PER_DAY = 30
PERIODS = ("month", "all")
LATEST_CATS = 3


def _friendships(user_id):
    """{friendId: the FRIEND item}, for one person."""
    items = tables.query_all(
        social_table,
        KeyConditionExpression=Key("PK").eq(f"USER#{user_id}")
        & Key("SK").begins_with("FRIEND#"),
        ConsistentRead=True,
    )
    return {item["SK"].removeprefix("FRIEND#"): item for item in items}


def _friend_key(a, b):
    return {"PK": f"USER#{a}", "SK": f"FRIEND#{b}"}


def person(profile, friendship, me):
    """A person as others see them (04-api.md). Never their email, and only
    what has been published: a name or a photo still being checked is its
    owner's alone. tests/app/test_friends.py lists every key."""
    return {
        "userId": profile["userId"],
        "username": profile["username"],
        "displayName": profile["displayName"],
        "avatar": _avatar_url(profile.get("avatarKey")),
        "since": profile["createdAt"],
        "friend": "yes" if friendship else "no",
        "friendSince": friendship["since"] if friendship else None,
        "me": profile["userId"] == me,
    }


def _found(user_id, period="all"):
    sk = "STATS#ALL" if period == "all" else f"STATS#{_israel_today().isoformat()[:7]}"
    stats = tables.get_one(social_table, f"USER#{user_id}", sk) or {}
    return _number(stats.get("catsMet"))


def _require_person(user_id, me=None):
    """The person's profile, or 404: nobody, an account that is banned or
    going away, or (given `me`) someone a block keeps apart from the caller,
    who is told nothing more than that."""
    profile = tables.get_one(social_table, f"USER#{user_id}", "PROFILE")
    if profile is None or profile.get("status") != "active":
        raise ApiError(404, "no such person", code="gone")
    if me and me != user_id and user_id in _hidden(me):
        raise ApiError(404, "no such person", code="gone")
    return profile


def _get_invite(user, **_):
    """`GET /me/invite`: the code. The link is the phone's to build, from
    the address it was opened at."""
    return {"code": user["inviteCode"]}


def _accept_invite(user, code, **_):
    """`POST /invites/{code}/accept`: the caller and the code's owner are
    friends, both ways, in one transaction. The same answer whether they
    just became friends or were already; `gone` for a code nobody has, and
    for a block between the two, which says nothing more than that."""
    require_terms(user)
    me = user["userId"]
    limits.take(social_table, f"{me}#invites", INVITES_PER_DAY, 86400)
    invite = tables.get_one(social_table, f"INVITE#{code}")
    other = invite and tables.get_one(
        social_table, f"USER#{invite['userId']}", "PROFILE"
    )
    if not other or other.get("status") != "active":
        raise ApiError(404, "this invite does not work", code="gone")
    them = other["userId"]
    if them == me:
        raise ApiError(409, "this is your own invite", code="own_invite")
    now, pairs = api.now_iso(), ((me, them), (them, me))
    client = social_table.meta.client
    items = [
        {
            "Put": {
                "TableName": social_table.name,
                "Item": {
                    **_friend_key(a, b),
                    "userId": a,
                    "friendId": b,
                    "since": now,
                    "via": "invite",
                    # Who accepted: the other one's link it was (the
                    # events Lambda tells them, B9).
                    "by": me,
                },
                "ConditionExpression": "attribute_not_exists(PK)",
            }
        }
        for a, b in pairs
    ] + [
        {
            "ConditionCheck": {
                "TableName": social_table.name,
                "Key": {"PK": f"USER#{a}", "SK": f"BLOCK#{b}"},
                "ConditionExpression": "attribute_not_exists(PK)",
            }
        }
        for a, b in pairs
    ]
    try:
        client.transact_write_items(TransactItems=items)
        logger.info("friends user=%s and user=%s via invite", me, them)
    except client.exceptions.TransactionCanceledException as exc:
        reasons = [r.get("Code") for r in exc.response.get("CancellationReasons", [])]
        if "ConditionalCheckFailed" in reasons[2:]:
            raise ApiError(404, "this invite does not work", code="gone") from None
        if "ConditionalCheckFailed" not in reasons[:2]:
            raise
        # Friends already: the same answer.
    friendship = tables.get_one(social_table, f"USER#{me}", f"FRIEND#{them}")
    return {"person": {**person(other, friendship, me), "found": _found(them)}}


def _remove_friend(user, user_id, **_):
    """`DELETE /friends/{userId}`: both sides, together. Removing someone
    who is not a friend removes nothing and says the same."""
    me = user["userId"]
    if user_id != me:
        social_table.meta.client.transact_write_items(
            TransactItems=[
                {"Delete": {"TableName": social_table.name, "Key": _friend_key(a, b)}}
                for a, b in ((me, user_id), (user_id, me))
            ]
        )
    return {"userId": user_id, "friend": "no"}


def _latest_cats(user_id):
    """The ids of the cats a person met last, newest first. Names and
    photos are the cat list's, which the phone already holds."""
    met = tables.query_all(
        social_table,
        KeyConditionExpression=Key("PK").eq(f"USER#{user_id}")
        & Key("SK").begins_with("MET#"),
    )
    met.sort(key=lambda m: (m.get("lastDay") or "", m["catId"]), reverse=True)
    return [m["catId"] for m in met[:LATEST_CATS]]


def _get_friends(user, query, **_):
    """`GET /friends?period=month|all`: the caller and their friends, whoever
    found the most cats in the period first. The podium is the first
    three."""
    period = query.get("period") or "month"
    if period not in PERIODS:
        raise ApiError(400, f"period is one of {', '.join(PERIODS)}")
    me = user["userId"]
    friendships = _friendships(me)
    stats_sk = (
        "STATS#ALL" if period == "all" else f"STATS#{_israel_today().isoformat()[:7]}"
    )
    ids = [me, *friendships]
    found = _batch_get(
        social_table,
        [{"PK": f"USER#{i}", "SK": sk} for i in ids for sk in ("PROFILE", stats_sk)],
    )
    profiles = {i["userId"]: i for i in found if i["SK"] == "PROFILE"}
    stats = {i["PK"].removeprefix("USER#"): i for i in found if i["SK"] == stats_sk}
    people = []
    for user_id in ids:
        profile = profiles.get(user_id)
        if profile is None or profile.get("status") != "active":
            continue
        row = person(profile, friendships.get(user_id), me)
        if user_id == me:
            # Their own row as they see themselves elsewhere (`GET /me`).
            row["displayName"] = profile.get("pendingName") or profile["displayName"]
            row["avatar"] = _avatar_url(
                profile.get("pendingAvatarKey") or profile.get("avatarKey")
            )
        row["found"] = _number(stats.get(user_id, {}).get("catsMet"))
        row["cats"] = _latest_cats(user_id)
        people.append(row)
    people.sort(
        key=lambda p: (-p["found"], (p["displayName"] or "").casefold(), p["userId"])
    )
    # No requests in this build: an invite link is instant (D4).
    return {"period": period, "people": people, "requests": 0}


def _get_user(user, user_id, **_):
    """`GET /users/{userId}`: a person as others see them."""
    me = user["userId"]
    profile = _require_person(user_id, me)
    friendship = (
        None
        if user_id == me
        else tables.get_one(social_table, f"USER#{me}", f"FRIEND#{user_id}")
    )
    # Friends in common: how many, never who (B5). None on one's own page.
    mutual = (
        None
        if user_id == me
        else len(set(_friendships(me)) & set(_friendships(user_id)) - _hidden(me))
    )
    return {
        "person": {
            **person(profile, friendship, me),
            "found": _found(user_id),
            "cats": _latest_cats(user_id),
            "mutual": mutual,
        }
    }


def _user_posts(user, user_id, **_):
    """`GET /users/{userId}/posts`: what everyone may see of theirs (D3:
    the whole campus reads every visible post)."""
    _require_person(user_id, user["userId"])
    items = social_table.query(
        IndexName="GSI1",
        KeyConditionExpression=Key("GSI1PK").eq(f"AUTHOR#{user_id}"),
        ScanIndexForward=False,
        Limit=FEED_QUERY,
    )["Items"]
    # Those the index says are public, then as they are now (`_posts_now`).
    listed = [i for i in items if _public(i)][:FEED_PAGE]
    return {"cards": _cards(_posts_now(listed, _public), user)}


# --------------------------------------------------------------------------
# Blocks (B8)
# --------------------------------------------------------------------------
#
# Blocking a person hides each from the other everywhere and ends the
# friendship (06-moderation.md, "Reports, blocks and bans"; Apple's rule
# 1.2). A block is two items, `BLOCK#` under the one who blocked and
# `BLOCKEDBY#` under the other, so "whom must I not see, and who must not
# see me" is one read of one's own partition.

BLOCKS_PER_DAY = 50


def _hidden(user_id):
    """The people this person and the app keep apart: everyone they blocked
    and everyone who blocked them. Neither sees the other's posts or page."""
    items = tables.query_all(
        social_table,
        KeyConditionExpression=Key("PK").eq(f"USER#{user_id}")
        & Key("SK").begins_with("BLOCK"),  # BLOCK# and BLOCKEDBY#
        ConsistentRead=True,
    )
    return {item["SK"].split("#", 1)[1] for item in items}


def _block_pair(me, them):
    return (
        {"PK": f"USER#{me}", "SK": f"BLOCK#{them}"},
        {"PK": f"USER#{them}", "SK": f"BLOCKEDBY#{me}"},
    )


def _block(user, user_id, **_):
    """`PUT /blocks/{userId}`: the block and its mirror, and the end of the
    friendship both ways, in one transaction. Blocking twice is blocking
    once."""
    me = user["userId"]
    if user_id == me:
        raise ApiError(400, "that is you")
    if tables.get_one(social_table, f"USER#{user_id}", "PROFILE") is None:
        raise ApiError(404, "no such person", code="gone")
    limits.take(social_table, f"{me}#blocks", BLOCKS_PER_DAY, 86400)
    now = api.now_iso()
    mine, theirs = _block_pair(me, user_id)
    social_table.meta.client.transact_write_items(
        TransactItems=[
            {
                "Put": {
                    "TableName": social_table.name,
                    "Item": {**mine, "userId": me, "blockedId": user_id, "at": now},
                }
            },
            {
                "Put": {
                    "TableName": social_table.name,
                    "Item": {**theirs, "userId": user_id, "blockerId": me, "at": now},
                }
            },
            *(
                {"Delete": {"TableName": social_table.name, "Key": _friend_key(a, b)}}
                for a, b in ((me, user_id), (user_id, me))
            ),
        ]
    )
    logger.info("user=%s blocked user=%s", me, user_id)
    return {"userId": user_id, "blocked": True}


def _unblock(user, user_id, **_):
    """`DELETE /blocks/{userId}`: both items. They are not friends again:
    that takes a new invite."""
    mine, theirs = _block_pair(user["userId"], user_id)
    social_table.meta.client.transact_write_items(
        TransactItems=[
            {"Delete": {"TableName": social_table.name, "Key": key}}
            for key in (mine, theirs)
        ]
    )
    return {"userId": user_id, "blocked": False}


def _get_blocks(user, **_):
    """`GET /blocks`: the people the caller blocked, newest first, so there
    is somewhere to unblock from. Not those who blocked the caller: nobody
    is told that."""
    items = tables.query_all(
        social_table,
        KeyConditionExpression=Key("PK").eq(user["PK"]) & Key("SK").begins_with("BLOCK#"),
        ConsistentRead=True,
    )
    items.sort(key=lambda i: i["at"], reverse=True)
    profiles = {
        p["userId"]: p
        for p in _batch_get(
            social_table,
            [{"PK": f"USER#{i['blockedId']}", "SK": "PROFILE"} for i in items],
        )
    }
    return {
        "people": [
            {**_person_brief(profiles[i["blockedId"]]), "at": i["at"]}
            for i in items
            if i["blockedId"] in profiles
        ]
    }


# --------------------------------------------------------------------------
# Reports (B8)
# --------------------------------------------------------------------------

REPORTS_PER_DAY = 20


def _report_target(user, target_type, target_id):
    """The thing reported, checked to be there; and whose it is, for the
    desk. None if there is no such thing."""
    if target_type == "post":
        post = tables.get_one(social_table, f"POST#{target_id}")
        if post is None or post.get("status") == "removed":
            return None
        return post["authorId"]
    if target_type in ("user", "avatar"):
        profile = tables.get_one(social_table, f"USER#{target_id}", "PROFILE")
        return profile["userId"] if profile else None
    cat_id, _, name_key = target_id.partition("/")
    option = tables.get_one(social_table, f"CAT#{cat_id}", f"NAME#{name_key}")
    return (option.get("suggestedBy") or "") if option else None


def _reported_case(case_id):
    """A reported case's reporter ("" once their account went) and what the
    report carries of it for the desk; (None, None) when there is no such
    case or its reporter deleted it."""
    item = tables.get_one(social_table, f"CASE#{case_id}")
    if item is None or item.get("status") == cases.DELETED:
        return None, None
    return item.get("reporterId") or "", reports.case_snapshot(item)


def _report(user, body, **_):
    """`POST /reports`: one person says a post, a person, a photo, a name
    or (since H6, CA8) a case should not be here, with a reason from the
    list. It joins the desk's queue; the events Lambda emails the admins
    and, for a post, hides it once enough different people have said so.
    A case is never hidden or closed by reports, however many.

    The answer is always the same: a reporter learns nothing about earlier
    reports, nor whether the thing still exists. One report per person per
    thing counts; a second is accepted and changes nothing."""
    me = user["userId"]
    report_id = api.ulid_param(body, "reportId")
    target_type, target_id, reason = (
        body.get("targetType"),
        body.get("targetId"),
        body.get("reason"),
    )
    # A case is reported only while the account offers cases (CA8); with
    # the flag off, `case` is a target like any unknown one.
    targets = [t for t in reports.TARGETS if t != reports.CASE or cases.may_use(user, FLAGS)]
    if target_type not in targets:
        raise ApiError(400, f"targetType is one of {', '.join(targets)}")
    if not isinstance(target_id, str) or not 0 < len(target_id) <= 120:
        raise ApiError(400, "targetId is what is reported")
    if reason not in reports.REASONS:
        raise ApiError(400, f"reason is one of {', '.join(reports.REASONS)}")
    note = text.clean(
        body.get("note"), "note", reports.NOTE_MAX, required=False, multiline=True
    )
    limits.take(social_table, f"{me}#reports", REPORTS_PER_DAY, 86400)
    answer = {"reported": True}
    snapshot = None
    if target_type == reports.CASE:
        # Never hidden by reports, however many (09-cases.md, "Moderation"):
        # it goes to the admins, with what the desk shows of it.
        owner, snapshot = _reported_case(target_id)
    else:
        owner = _report_target(user, target_type, target_id)
    if owner is None or owner == me:
        return answer  # nothing there, or their own: nothing to queue
    now = api.now_iso()
    client = social_table.meta.client
    try:
        client.transact_write_items(
            TransactItems=[
                {
                    "Put": {
                        "TableName": social_table.name,
                        "Item": {
                            **reports.report_key(report_id),
                            "reportId": report_id,
                            "reporterId": me,
                            "targetType": target_type,
                            "targetId": target_id,
                            "targetOwnerId": owner or None,
                            "reason": reason,
                            "note": note,
                            "status": "open",
                            "createdAt": now,
                            "GSI2PK": "REPORTS#open",
                            "GSI2SK": now,
                            **({"case": snapshot} if snapshot else {}),
                        },
                        "ConditionExpression": "attribute_not_exists(PK)",
                    }
                },
                {
                    "Put": {
                        "TableName": social_table.name,
                        "Item": {
                            "PK": reports.reported_pk(target_type, target_id),
                            "SK": f"BY#{me}",
                            "reporterId": me,
                            "reportId": report_id,
                            "at": now,
                        },
                        "ConditionExpression": "attribute_not_exists(PK)",
                    }
                },
            ]
        )
        logger.info("report=%s on %s by user=%s", report_id, target_type, me)
    except client.exceptions.TransactionCanceledException:
        pass  # sent twice, or this person reported this before: the same answer
    return answer


# --------------------------------------------------------------------------
# Posts, likes and the feed (B3a)
# --------------------------------------------------------------------------

POST_TEXT_MAX = 280
# Every photo of an encounter (#105): no client stops a person, and no real
# encounter comes near this. It only bounds the item and the card: each
# photo is one read when posting and two signed URLs each time a card is
# drawn, so a feed page of 20 posts at the ceiling is 2,000 signatures.
POST_PHOTOS_MAX = 50
PHOTO_STATES_POSTABLE = ("unlabeled", "labeled")
POSTS_PER_DAY = 20
LIKES_PER_HOUR = 300
FEED_PAGE = 20
FEED_QUERY = 50
FEED_QUERIES = 6
# The month the app began: the feed never looks further back than this.
FEED_START = "2026-11"


def _month(iso):
    return iso[:7]


def _previous_month(month):
    year, mon = int(month[:4]), int(month[5:7])
    return f"{year - 1}-12" if mon == 1 else f"{year}-{mon - 1:02d}"


def _encode_cursor(value):
    return base64.urlsafe_b64encode(json.dumps(value).encode()).decode()


def _decode_cursor(text_value):
    try:
        return json.loads(base64.urlsafe_b64decode(text_value.encode()))
    except ValueError:
        raise ApiError(400, "not a cursor from this API", code="bad_cursor")


def _batch_get(table, keys, consistent=False):
    """Items by key, any number of them, in no particular order."""
    found, name, client = [], table.name, table.meta.client
    for start in range(0, len(keys), BATCH_GET_LIMIT):
        request = {
            name: {
                "Keys": keys[start : start + BATCH_GET_LIMIT],
                "ConsistentRead": consistent,
            }
        }
        while request:
            answer = client.batch_get_item(RequestItems=request)
            found += answer["Responses"].get(name, [])
            request = answer.get("UnprocessedKeys") or None
    return found


def _posts_now(items, keep):
    """The posts an index listed, each read again by its own key, in the
    index's order, keeping those `keep` accepts as they are now.

    An index is a copy of the table that DynamoDB brings up to date a
    moment after each write, and it can never be read consistently
    (docs/notes.md, "DynamoDB"). Right after an author deletes a post, the
    lists built from an index can still hold it as it was, `visible`; the
    app reads them again at once (Social's grid as the author comes back
    from My posts), and the post was there again: "I can't delete some
    posts". So whether a post is shown is decided from the post itself.
    One read of each post on the page, which is at most a page."""
    if not items:
        return []
    now = {
        post["PK"]: post
        for post in _batch_get(
            social_table,
            [{"PK": item["PK"], "SK": item["SK"]} for item in items],
            consistent=True,
        )
    }
    return [
        now[item["PK"]]
        for item in items
        if item["PK"] in now and keep(now[item["PK"]])
    ]


def _public(post):
    return post.get("status") == "visible"


def _post_photos_ok(session_id, photo_ids, email):
    """The encounter is the caller's, and every photo is in it and has
    finished uploading. 425, "not yet", while one is still on its way: the
    phone's outbox tries again (docs/app-plan/04-api.md, "Conventions").
    Answers the encounter, and which of the photos came from the phone's
    gallery (#108)."""
    session = tables.get_one(data_table, f"SESSION#{session_id}")
    if session is None or session.get("channel") != "app":
        raise ApiError(404, "no such encounter", code="gone")
    if session.get("startedBy") != email:
        raise ApiError(403, "this encounter is someone else's", code="not_yours")
    gallery = []
    for photo_id in photo_ids:
        photo = tables.get_one(data_table, f"PHOTO#{photo_id}")
        if photo is None or photo.get("status") == "pending":
            raise ApiError(425, "a photo is still uploading", code="not_ready")
        if photo.get("sessionId") != session_id:
            raise ApiError(400, "a photo is not from this encounter")
        if (
            photo.get("status") not in PHOTO_STATES_POSTABLE
            or photo.get("mediaType") == "video"
        ):
            raise ApiError(400, "this photo cannot be posted")
        if photo.get("origin") == ORIGIN_GALLERY:
            gallery.append(photo_id)
    return session, gallery


def _create_post(user, body, **_):
    require_terms(user)
    post_id = api.ulid_param(body, "postId")
    session_id = api.ulid_param(body, "sessionId")
    photo_ids = body.get("photoIds")
    if (
        not isinstance(photo_ids, list)
        or not 1 <= len(photo_ids) <= POST_PHOTOS_MAX
        or len(set(photo_ids)) != len(photo_ids)
    ):
        raise ApiError(400, f"photoIds: one to {POST_PHOTOS_MAX} different photos")
    for photo_id in photo_ids:
        api.ulid_param({"id": photo_id}, "id")
    claim = body.get("claim") or {}
    if (
        not isinstance(claim, dict)
        or len(claim) > 1
        or set(claim) - {"catId", "proposalId"}
    ):
        raise ApiError(400, "claim is {catId}, {proposalId} or nothing")
    cat_id = claim.get("catId")
    if cat_id is not None and tables.get_one(data_table, f"CAT#{cat_id}") is None:
        raise ApiError(400, "no such cat")
    proposal = _claimed_proposal(claim.get("proposalId"), user, session_id)
    words = text.clean(
        body.get("text"), "text", POST_TEXT_MAX, required=False, multiline=True
    )

    existing = tables.get_one(social_table, f"POST#{post_id}")
    if existing is not None:
        if existing.get("authorId") != user["userId"]:
            raise ApiError(409, "that post id is taken")
        return {"post": _cards([existing], user)[0]}  # the same request, sent again

    session, gallery = _post_photos_ok(session_id, photo_ids, user["email"])
    place = encounters.place_fields(session)
    region = place["regionId"] if body.get("shareRegion") else None
    enc = tables.get_one(social_table, user["PK"], f"ENC#{session_id}") or {}
    if enc.get("postId") and enc["postId"] != post_id:
        earlier = tables.get_one(social_table, f"POST#{enc['postId']}") or {}
        if earlier.get("status") not in (None, "removed"):
            raise ApiError(
                409, "this encounter is posted already", code="already_posted"
            )
    limits.take(social_table, f"{user['userId']}#posts", POSTS_PER_DAY, 86400)

    now = api.now_iso()
    post = {
        "PK": f"POST#{post_id}",
        "SK": "META",
        "postId": post_id,
        "authorId": user["userId"],
        "sessionId": session_id,
        "photoIds": photo_ids,
        # Copied from the photos, which never change it, so the feed need
        # not read every photo to mark one "not made on the spot".
        "galleryPhotoIds": gallery,
        "claimedCatId": cat_id,
        "catId": cat_id,
        # A post for a new cat waits for an admin's decision (D7): the
        # events Lambda publishes it under the decided cat, or never.
        "proposalId": proposal["proposalId"] if proposal else None,
        "text": words,
        "regionId": region,
        "status": "pending",
        "likeCount": 0,
        "createdAt": now,
        # Always: the author sees their own post in every state.
        "GSI1PK": f"AUTHOR#{user['userId']}",
        "GSI1SK": now,
    }
    try:
        social_table.put_item(Item=post, ConditionExpression="attribute_not_exists(PK)")
    except social_table.meta.client.exceptions.ConditionalCheckFailedException:
        return {
            "post": _cards([tables.get_one(social_table, f"POST#{post_id}")], user)[0]
        }
    # The encounter learns its post, and the events Lambda puts the post on
    # the label's cat when there is one (B3b). Posting without picking
    # still counts as meeting the cat claimed here.
    encounters.update(
        social_table,
        user["userId"],
        session_id,
        {
            **place,
            "userId": user["userId"],
            "claimedCatId": cat_id,
            "postId": post_id,
            "updatedAt": now,
        },
        keep=("claimedCatId",),
    )
    return {"post": _cards([post], user)[0]}


def _claimed_proposal(proposal_id, user, session_id):
    """The caller's own proposal for this encounter, if the post names one."""
    if proposal_id is None:
        return None
    api.ulid_param({"proposalId": proposal_id}, "proposalId")
    proposal = tables.get_one(social_table, f"PROPOSAL#{proposal_id}")
    if (
        proposal is None
        or proposal.get("proposerId") != user["userId"]
        or proposal["sessionId"] != session_id
    ):
        raise ApiError(400, "no such proposal for this encounter")
    if proposal["status"] == "rejected":
        raise ApiError(400, "this new cat was not accepted", code="not_accepted")
    return proposal


# --------------------------------------------------------------------------
# New-cat proposals (B6)
# --------------------------------------------------------------------------

PROPOSALS_PER_DAY = 10


def proposal_view(item):
    """What the proposer sees of their proposal. Nobody else sees it until an
    admin decides, and then they see the cat, not the proposal (D7)."""
    return {
        "proposalId": item["proposalId"],
        "sessionId": item["sessionId"],
        "nameIdea": item.get("nameIdea") or "",
        "about": item.get("about") or "",
        "coat": item.get("coat"),
        "regionId": item.get("regionId"),
        "traits": list(item.get("traits") or []),
        "status": item["status"],
        "catId": item.get("catId"),
        "createdAt": item["createdAt"],
    }


def _own_session(session_id, email):
    session = tables.get_one(data_table, f"SESSION#{session_id}")
    if session is None or session.get("channel") != "app":
        raise ApiError(404, "no such encounter", code="gone")
    if session.get("startedBy") != email:
        raise ApiError(403, "this encounter is someone else's", code="not_yours")
    return session


def _create_proposal(user, body, **_):
    """ "A cat that isn't here": a new cat for an admin to approve, merge into
    a known one, or reject. Its id, made on the phone, becomes the cat's id
    if approved. One proposal per encounter."""
    require_terms(user)
    proposal_id = api.ulid_param(body, "proposalId")
    session_id = api.ulid_param(body, "sessionId")
    idea = text.clean(body.get("nameIdea"), "nameIdea", 24, required=False)
    # Cleaned as the cat's description is, which it becomes if approved.
    about = text.clean(
        body.get("about"), "about", proposals.ABOUT_MAX, required=False, multiline=True
    )
    coat = body.get("coat")
    if coat is not None and coat not in proposals.COATS:
        raise ApiError(400, f"coat is one of {', '.join(proposals.COATS)}")
    region = body.get("regionId")
    if (
        region is not None
        and region != proposals.ELSEWHERE
        and region not in regions.ids()
    ):
        raise ApiError(400, "regionId is not one of the campus places")
    traits = body.get("traits") or []
    if not isinstance(traits, list) or not set(traits) <= set(proposals.TRAITS):
        raise ApiError(400, f"traits are from {', '.join(proposals.TRAITS)}")
    traits = [t for t in proposals.TRAITS if t in traits]  # one order, no repeats

    existing = tables.get_one(social_table, f"PROPOSAL#{proposal_id}")
    if existing is not None:
        if existing.get("proposerId") != user["userId"]:
            raise ApiError(409, "that proposal id is taken")
        return {"proposal": proposal_view(existing)}  # the same request, again

    session = _own_session(session_id, user["email"])
    enc = tables.get_one(social_table, user["PK"], f"ENC#{session_id}") or {}
    if enc.get("proposalId") and enc["proposalId"] != proposal_id:
        earlier = tables.get_one(social_table, f"PROPOSAL#{enc['proposalId']}") or {}
        if earlier.get("status") != "rejected":
            raise ApiError(
                409, "this encounter has a proposal already", code="already_proposed"
            )
    limits.take(social_table, f"{user['userId']}#proposals", PROPOSALS_PER_DAY, 86400)

    now = api.now_iso()
    item = {
        "PK": f"PROPOSAL#{proposal_id}",
        "SK": "META",
        "proposalId": proposal_id,
        "proposerId": user["userId"],
        "sessionId": session_id,
        "nameIdea": idea,
        "coat": coat,
        "regionId": region,
        "traits": traits,
        "status": "open",
        "createdAt": now,
        # The desk's queue, by status; and the proposer's own list.
        "GSI2PK": "PROPOSALS#open",
        "GSI2SK": now,
        "GSI1PK": f"PROPOSER#{user['userId']}",
        "GSI1SK": now,
    }
    if about:
        item["about"] = about  # absent when nothing was said
    try:
        social_table.put_item(Item=item, ConditionExpression="attribute_not_exists(PK)")
    except social_table.meta.client.exceptions.ConditionalCheckFailedException:
        item = tables.get_one(social_table, f"PROPOSAL#{proposal_id}")
        return {"proposal": proposal_view(item)}
    # The encounter's claim is "a new cat": nobody, until an admin decides.
    encounters.update(
        social_table,
        user["userId"],
        session_id,
        {
            **encounters.place_fields(session),
            "userId": user["userId"],
            "claimedCatId": None,
            "proposalId": proposal_id,
            "updatedAt": now,
        },
    )
    return {"proposal": proposal_view(item)}


def _my_proposals(user, **_):
    items = tables.query_all(
        social_table,
        IndexName="GSI1",
        KeyConditionExpression=Key("GSI1PK").eq(f"PROPOSER#{user['userId']}"),
        ScanIndexForward=False,
    )
    return {"proposals": [proposal_view(i) for i in items]}


def _visible_or_own(post, user):
    if post is None or post.get("status") == "removed":
        raise ApiError(404, "no such post", code="gone")
    if post["status"] != "visible" and post["authorId"] != user["userId"]:
        raise ApiError(404, "no such post", code="gone")
    return post


def _get_post(user, post_id, **_):
    post = _visible_or_own(tables.get_one(social_table, f"POST#{post_id}"), user)
    if post["authorId"] in _hidden(user["userId"]):
        raise ApiError(404, "no such post", code="gone")
    return {"post": _cards([post], user)[0]}


def _delete_post(user, post_id, **_):
    post = tables.get_one(social_table, f"POST#{post_id}")
    if post is None or post.get("status") == "removed":
        return {"removed": post_id}
    if post["authorId"] != user["userId"]:
        raise ApiError(403, "this post is someone else's", code="not_yours")
    client = social_table.meta.client
    items = [
        {
            "Update": {
                "TableName": social_table.name,
                "Key": {"PK": f"POST#{post_id}", "SK": "META"},
                "UpdateExpression": "SET #s = :removed, removedAt = :now "
                "REMOVE GSI2PK, GSI2SK, GSI3PK, GSI3SK",
                "ConditionExpression": "#s = :was",
                "ExpressionAttributeNames": {"#s": "status"},
                "ExpressionAttributeValues": {
                    ":removed": "removed",
                    ":was": post["status"],
                    ":now": api.now_iso(),
                },
            }
        }
    ]
    if post["status"] == "visible" and post.get("catId"):
        items.append(
            _cat_counts(post["catId"], posts=-1, likes=-int(post.get("likeCount", 0)))
        )
    try:
        client.transact_write_items(TransactItems=items)
    except client.exceptions.TransactionCanceledException:
        raise ApiError(503, "the post changed meanwhile; try again", code="try_again")
    return {"removed": post_id}


def _cat_counts(cat_id, **deltas):
    """One update of a cat's public counters, for a transaction."""
    names = {f"#{k}": k for k in deltas}
    values = {f":{k}": v for k, v in deltas.items()}
    return {
        "Update": {
            "TableName": social_table.name,
            "Key": {"PK": f"CAT#{cat_id}", "SK": "PUBLIC"},
            "UpdateExpression": "ADD " + ", ".join(f"#{k} :{k}" for k in deltas),
            "ExpressionAttributeNames": names,
            "ExpressionAttributeValues": values,
        }
    }


def _like(user, post_id, **_):
    require_terms(user)
    limits.take(social_table, f"{user['userId']}#likes", LIKES_PER_HOUR, 3600)
    post = tables.get_one(social_table, f"POST#{post_id}")
    if post is None or post.get("status") != "visible":
        raise ApiError(404, "no such post", code="gone")
    client = social_table.meta.client
    items = [
        {
            "Put": {
                "TableName": social_table.name,
                "Item": {
                    "PK": f"POST#{post_id}",
                    "SK": f"LIKE#{user['userId']}",
                    "at": api.now_iso(),
                },
                "ConditionExpression": "attribute_not_exists(PK)",
            }
        },
        _post_likes(post_id, 1, post.get("catId")),
    ]
    if post.get("catId"):
        items.append(_cat_counts(post["catId"], likes=1))
    try:
        client.transact_write_items(TransactItems=items)
    except client.exceptions.TransactionCanceledException as exc:
        reasons = [r.get("Code") for r in exc.response.get("CancellationReasons", [])]
        if reasons and reasons[0] != "ConditionalCheckFailed":
            fresh = tables.get_one(social_table, f"POST#{post_id}") or {}
            if fresh.get("status") == "visible":
                # Its cat was corrected between the read and the write.
                raise ApiError(503, "the post changed; try again", code="try_again")
            raise ApiError(404, "no such post", code="gone")
        # Already liked: the same answer as the first time.
    return _like_state(post_id, True)


def _unlike(user, post_id, **_):
    post = tables.get_one(social_table, f"POST#{post_id}")
    if post is None:
        raise ApiError(404, "no such post", code="gone")
    client = social_table.meta.client
    items = [
        {
            "Delete": {
                "TableName": social_table.name,
                "Key": {"PK": f"POST#{post_id}", "SK": f"LIKE#{user['userId']}"},
                "ConditionExpression": "attribute_exists(PK)",
            }
        },
        _post_likes(post_id, -1, post.get("catId")),
    ]
    if post.get("catId") and post.get("status") == "visible":
        items.append(_cat_counts(post["catId"], likes=-1))
    try:
        client.transact_write_items(TransactItems=items)
    except client.exceptions.TransactionCanceledException as exc:
        reasons = [r.get("Code") for r in exc.response.get("CancellationReasons", [])]
        fresh = tables.get_one(social_table, f"POST#{post_id}") or {}
        if reasons and reasons[0] != "ConditionalCheckFailed" and fresh:
            raise ApiError(503, "the post changed; try again", code="try_again")
        # Not liked, or the post is gone: either way, not liked now.
    return _like_state(post_id, False)


def _post_likes(post_id, delta, cat_id):
    """The post's like count, for a transaction. A like needs the post
    visible; taking one back needs only the post. Both need its cat to be
    the one whose count moves with it: the events Lambda moves a post to
    the label's cat, likes and all (B3b)."""
    values = {":d": delta}
    if cat_id is None:
        values[":nocat"] = None
        same_cat = "(attribute_not_exists(catId) OR catId = :nocat)"
    else:
        values[":cat"] = cat_id
        same_cat = "catId = :cat"
    update = {
        "TableName": social_table.name,
        "Key": {"PK": f"POST#{post_id}", "SK": "META"},
        "UpdateExpression": "ADD likeCount :d",
        "ExpressionAttributeValues": values,
        "ConditionExpression": f"attribute_exists(PK) AND {same_cat}",
    }
    if delta > 0:
        update["ConditionExpression"] = f"#s = :visible AND {same_cat}"
        update["ExpressionAttributeNames"] = {"#s": "status"}
        values[":visible"] = "visible"
    return {"Update": update}


def _like_state(post_id, liked):
    post = tables.get_one(social_table, f"POST#{post_id}") or {}
    return {"postId": post_id, "liked": liked, "likes": _number(post.get("likeCount"))}


def _cat_names(cat_ids):
    """{catId: shown name} for the cats a page of posts names."""
    if not cat_ids:
        return {}
    keys = [{"PK": f"CAT#{c}", "SK": "META"} for c in cat_ids]
    cats = {c["catId"]: c for c in _batch_get(data_table, keys)}
    public = _counters(list(cats))
    return {c: shown_name(cat, public.get(c, {}))[0] for c, cat in cats.items()}


def _cards(posts, user, friends=None):
    """Posts as the app shows them: who, which cat, the photos, the words,
    the likes; the author marked if a friend of the caller's; and the area
    to the author and their friends only (D3: friends see roughly where)."""
    posts = [p for p in posts if p]
    if not posts:
        return []
    if friends is None:
        friends = _friendships(user["userId"])
    author_keys = {p["authorId"] for p in posts}
    authors = {
        a["userId"]: a
        for a in _batch_get(
            social_table, [{"PK": f"USER#{a}", "SK": "PROFILE"} for a in author_keys]
        )
    }
    liked = {
        item["PK"].removeprefix("POST#")
        for item in _batch_get(
            social_table,
            [
                {"PK": f"POST#{p['postId']}", "SK": f"LIKE#{user['userId']}"}
                for p in posts
            ],
        )
    }
    names = _cat_names({p["catId"] for p in posts if p.get("catId")})
    cards = []
    for p in posts:
        author = authors.get(p["authorId"], {})
        mine = p["authorId"] == user["userId"]
        card = {
            "postId": p["postId"],
            "author": {
                "userId": p["authorId"],
                "username": author.get("username"),
                "displayName": author.get("displayName"),
                # The published photo only: one still waiting is its
                # owner's alone (`GET /me`).
                "avatar": _avatar_url(author.get("avatarKey")),
                "friend": "yes" if p["authorId"] in friends else "no",
            },
            "cat": {"catId": p["catId"], "name": names.get(p["catId"])}
            if p.get("catId")
            else None,
            "photos": [
                {
                    "photoId": photo_id,
                    **media.photo_urls(s3, MEDIA_BUCKET, photo_id),
                    "origin": ORIGIN_GALLERY
                    if photo_id in (p.get("galleryPhotoIds") or ())
                    else ORIGIN_CAMERA,
                }
                for photo_id in p["photoIds"]
            ],
            "text": p.get("text") or "",
            "likes": _number(p.get("likeCount")),
            "liked": p["postId"] in liked,
            "createdAt": p["createdAt"],
            "region": p.get("regionId")
            if mine or p["authorId"] in friends
            else None,
            "mine": mine,
        }
        if mine:
            card["state"] = p["status"]
            if p.get("proposalId"):
                # Only its author sees that a post waits for a new cat (D7).
                proposal = tables.get_one(social_table, f"PROPOSAL#{p['proposalId']}")
                if proposal:
                    card["proposal"] = {
                        "proposalId": proposal["proposalId"],
                        "status": proposal["status"],
                        "nameIdea": proposal.get("nameIdea") or "",
                    }
        cards.append(card)
    return cards


def _person_brief(profile):
    """A person beside something they did: who, and their published photo."""
    return {
        "userId": profile["userId"],
        "username": profile["username"],
        "displayName": profile["displayName"],
        "avatar": _avatar_url(profile.get("avatarKey")),
    }


def _vote_card(cat_id, user, friends):
    """Friends' votes on one cat's name, as one card: "Daniel and Noa voted
    to call Professor Pumpkin 'Mango'", over the poll itself with the
    friends who chose each name. Built from the poll as it is now, not from
    the feed's items, so it holds every friend's vote wherever the page
    ends. None when there is nothing to show: the cat is gone, or no friend
    has a vote on a name that is in the poll."""
    cat = tables.get_one(data_table, f"CAT#{cat_id}")
    if cat is None:
        return None
    poll = _names_view(cat, user)
    in_poll = {o["nameKey"] for o in poll["options"] if not o.get("pending")}
    votes = tables.query_all(
        social_table,
        KeyConditionExpression=Key("PK").eq(f"CAT#{cat_id}")
        & Key("SK").begins_with("VOTE#"),
    )
    theirs = [v for v in votes if v["userId"] in friends and v["nameKey"] in in_poll]
    if not theirs:
        return None
    theirs.sort(key=lambda v: v["at"], reverse=True)
    people = {
        p["userId"]: _person_brief(p)
        for p in _batch_get(
            social_table,
            [{"PK": f"USER#{v['userId']}", "SK": "PROFILE"} for v in theirs],
        )
    }
    theirs = [v for v in theirs if v["userId"] in people]
    if not theirs:
        return None
    newest = theirs[0]
    for option in poll["options"]:
        option["friends"] = [
            people[v["userId"]] for v in theirs if v["nameKey"] == option["nameKey"]
        ]
    chosen = next(o for o in poll["options"] if o["nameKey"] == newest["nameKey"])
    cover = next(iter(_photos_of(cat_id, newest_first=False, limit=1)), None)
    return {
        "type": "vote",
        "cardId": f"vote-{cat_id}",
        "createdAt": newest["at"],
        "cat": {
            "catId": cat_id,
            "name": poll["name"],
            "cover": media.photo_urls(s3, MEDIA_BUCKET, cover["photoId"])
            if cover
            else None,
        },
        # What the newest of the friends' votes says, and who else says it.
        "name": chosen["name"],
        "voters": chosen["friends"],
        "friendsVoted": len(theirs),
        "poll": poll,
    }


def _get_feed(user, query, **_):
    """Newest first, month by month, over the whole campus (D3): posts, and
    friends' name votes folded into one card per cat. At most a page of
    cards and a few queries per call; the cursor says where to go on: the
    month, the last key read inside it, and the cats whose vote card an
    earlier page already carried."""
    state = _decode_cursor(query["cursor"]) if query.get("cursor") else {}
    month = state.get("month") or _month(api.now_iso())
    start_key = state.get("key")
    voted = set(state.get("cats") or [])
    friends = _friendships(user["userId"])
    hidden = _hidden(user["userId"])  # a block, either way: not in this feed
    entries, queries = [], 0  # ("post", item) or ("vote", catId), in order
    while queries < FEED_QUERIES and month >= FEED_START:
        request = {
            "IndexName": "GSI2",
            "KeyConditionExpression": Key("GSI2PK").eq(f"FEED#{month}"),
            "ScanIndexForward": False,
            "Limit": FEED_QUERY,
        }
        if start_key:
            request["ExclusiveStartKey"] = start_key
        page = social_table.query(**request)
        queries += 1
        for item in page["Items"]:
            start_key = {k: item[k] for k in ("PK", "SK", "GSI2PK", "GSI2SK")}
            if "#P#" in item["GSI2SK"]:
                if item["authorId"] not in hidden:
                    entries.append(("post", item))
            elif (
                "#V#" in item["GSI2SK"]
                and item["userId"] in friends
                and item["catId"] not in voted
            ):
                voted.add(item["catId"])
                entries.append(("vote", item["catId"]))
            if len(entries) == FEED_PAGE:
                break
        if len(entries) == FEED_PAGE:
            break
        if "LastEvaluatedKey" in page:
            start_key = page["LastEvaluatedKey"]
            continue
        month, start_key = _previous_month(month), None
    # Whether the index filled the page, decided before anything is left
    # out below: a page one short because a post went a moment ago is not
    # the feed's end, and the cursor still goes on from where it stopped.
    filled = len(entries) == FEED_PAGE
    # A post the index still holds a moment after it was deleted or hidden
    # is left out; one moved to another cat shows that cat (`_posts_now`).
    now = {
        post["PK"]: post
        for post in _posts_now([e for kind, e in entries if kind == "post"], _public)
    }
    entries = [
        (kind, now[entry["PK"]] if kind == "post" else entry)
        for kind, entry in entries
        if kind != "post" or entry["PK"] in now
    ]
    posts = iter(_cards([e for kind, e in entries if kind == "post"], user, friends))
    cards = [
        next(posts) if kind == "post" else _vote_card(entry, user, friends)
        for kind, entry in entries
    ]
    answer = {"cards": [card for card in cards if card]}
    if month >= FEED_START and (filled or queries == FEED_QUERIES):
        answer["cursor"] = _encode_cursor(
            {"month": month, "key": start_key, "cats": sorted(voted)}
        )
    return answer


def _my_posts(user, **_):
    items = tables.query_all(
        social_table,
        IndexName="GSI1",
        KeyConditionExpression=Key("GSI1PK").eq(f"AUTHOR#{user['userId']}"),
        ScanIndexForward=False,
    )
    # Every state but removed, as each post is now: the author reads this
    # list again the moment they come back from deleting one (`_posts_now`).
    mine = _posts_now(
        [i for i in items if i.get("status") != "removed"],
        lambda post: post.get("status") != "removed",
    )
    return {"cards": _cards(mine, user)}


def _cat_posts(user, cat_id, **_):
    items = social_table.query(
        IndexName="GSI3",
        KeyConditionExpression=Key("GSI3PK").eq(f"CATPOST#{cat_id}"),
        ScanIndexForward=False,
        Limit=FEED_PAGE,
    )["Items"]
    hidden = _hidden(user["userId"])
    posts = _posts_now(
        [i for i in items if i["authorId"] not in hidden],
        lambda post: _public(post) and post.get("catId") == cat_id,
    )
    return {"cards": _cards(posts, user)}


# --------------------------------------------------------------------------
# Cases (09-cases.md; H1, reshaped by H6 on the owner's word of 2026-12-01):
# every member opens a case for a cat that is hurt or sick, reads the open
# ones, says "I'm going" and "The cat is OK", and writes on them; two
# people's "OK" close a case, or an admin closes it alone with any outcome;
# its reporter may delete it. Every route answers 404 while the account's
# `cases` flag is off (`cases.may_use`), as the member API does for the
# whole app while `social` is off. There is no circle and no responder.
# --------------------------------------------------------------------------

CASES_PER_DAY = cases.PER_DAY
CASE_MESSAGES_PER_DAY = cases.MESSAGES_PER_DAY
# Closed cases, a page at a time (open ones are few and come all at once).
CASES_PAGE = 20
# A change read and written again when something moved under it (a
# reporter's count of false reports, another "OK", another "I'm going").
CASE_STATUS_ATTEMPTS = 4
# What the deletion job (src/events) writes in place of a deleted person.
DELETED = "deleted"


def _require_cases(user):
    if not cases.may_use(user, FLAGS):
        raise ApiError(404, "not found", code="not_found")


def _case_reader(user, role, case_id):
    """The case, and whether the caller reads it as an admin. Every member
    reads every case; a case its reporter deleted is gone for everyone."""
    _require_cases(user)
    item = tables.get_one(social_table, f"CASE#{case_id}")
    if item is None or item.get("status") == cases.DELETED:
        raise ApiError(404, "no such case", code="gone")
    return item, role == ROLE_ADMIN


def _cases_settings():
    key = cases.settings_key()
    return tables.get_one(social_table, key["PK"], key["SK"])


def _cases_info(user, role, **_):
    """`GET /cases/info`: whether a case can be opened now, and the number
    to call when it is an emergency (CA4). Not ready while no number is
    set: the form does not open without one."""
    _require_cases(user)
    call_info = cases.call_info(_cases_settings())
    stopped = cases.stopped(user)
    return {
        "ready": call_info is not None and not stopped,
        # CA8: two of their cases closed as false reports, until an admin
        # lifts it. The number is still shown: it is for an emergency.
        "stopped": stopped,
        "number": call_info["number"] if call_info else None,
        "label": call_info["label"] if call_info else None,
        # Who reads an open case's exact place (CA3), so the form can say
        # it before sending without guessing which server it talks to.
        "placeShownTo": cases.PLACE_SHOWN_TO,
    }


def _case_photos(session_id, photo_ids):
    """Each photo is of this encounter and is a photo. A case does not wait
    for an upload to finish, as a post does: its record, written before the
    bytes (CLAUDE.md's write order), is enough. A photo with no record yet
    is 425: the outbox sends the case again after it. Answers which came
    from the phone's gallery (#108)."""
    gallery = []
    for photo_id in photo_ids:
        photo = tables.get_one(data_table, f"PHOTO#{photo_id}")
        if photo is None:
            raise ApiError(425, "a photo is still on its way", code="uploading")
        if photo.get("sessionId") != session_id:
            raise ApiError(400, "a photo is not from this encounter")
        if photo.get("mediaType") == "video":
            raise ApiError(400, "a case's photos are photos, not videos")
        if photo.get("origin") == ORIGIN_GALLERY:
            gallery.append(photo_id)
    return gallery


def _case_cat(cat_id):
    """The cat a case names: its id, shown name and cover. None if there
    is none, or it is gone."""
    if not cat_id:
        return None
    cat = tables.get_one(data_table, f"CAT#{cat_id}")
    if cat is None:
        return None
    public = tables.get_one(social_table, f"CAT#{cat_id}", "PUBLIC") or {}
    cover = next(iter(_photos_of(cat_id, newest_first=False, limit=1)), None)
    return {
        "catId": cat_id,
        "name": shown_name(cat, public)[0],
        "cover": media.photo_urls(s3, MEDIA_BUCKET, cover["photoId"])
        if cover
        else None,
    }


def _case_messages(case_id):
    """A case's messages, oldest first."""
    items = tables.query_all(
        social_table,
        KeyConditionExpression=Key("PK").eq(f"CASE#{case_id}")
        & Key("SK").begins_with("MSG#"),
    )
    return sorted(items, key=lambda m: (m["at"], m["messageId"]))


def _profiles_by_id(user_ids):
    ids = sorted({u for u in user_ids if u and u != DELETED})
    return {
        p["userId"]: p
        for p in _batch_get(
            social_table, [{"PK": f"USER#{u}", "SK": "PROFILE"} for u in ids]
        )
    }


def _shown(profile):
    return profile.get("displayName") or profile.get("username")


def _message_view(message, viewer_id, profiles, admin=False):
    """A message as a member reads it: which side wrote it, the words,
    when, and whether it is the reader's own. Anyone but the reporter is
    named by their name in the app; the reporter's read "the reporter",
    with no name, to everyone but an admin (who sees the reporter anyway).
    Never an address or a phone number: nothing else is stored."""
    author = profiles.get(message.get("authorId")) or {}
    named = message.get("from") != "reporter" or admin
    return {
        "messageId": message["messageId"],
        "from": message["from"],
        "name": _shown(author) if named and author else None,
        "text": message["text"],
        "at": message["at"],
        "mine": bool(viewer_id) and message.get("authorId") == viewer_id,
    }


def _false_reports_before(item):
    """How many of the reporter's other cases were closed as false reports."""
    reporter = item.get("reporterId")
    if not reporter:
        return 0
    theirs = tables.query_all(
        social_table,
        IndexName="GSI1",
        KeyConditionExpression=Key("GSI1PK").eq(f"CASESBY#{reporter}"),
    )
    return sum(
        1
        for c in theirs
        if c["caseId"] != item["caseId"] and c.get("outcome") == cases.FALSE_REPORT
    )


def _people(ids):
    return sorted(ids or (), key=str)


def case_view(item, settings, viewer_id=None, admin=False):
    """A case as a member reads it (H6; 09-cases.md, "What a case holds").
    Every member: the photos, what is wrong, the words, urgency, `canStay`,
    the cat, the status and its history with when, `waiting`, the
    messages, who said "I'm going" and "The cat is OK" (by their name in
    the app), how it ended, and where the cat was seen (`place`: exactly
    as the phone gave it while the case is open, rounded with no accuracy
    once it is closed, none once deleted; the owner's CA3 of 2026-12-01,
    CLAUDE.md's one exception to rounding). Who reported it (`reporter`)
    and who made each change are an admin's alone. An admin's view is
    the whole case, as a responder's was."""
    gallery = set(item.get("galleryPhotoIds") or ())
    messages = _case_messages(item["caseId"])
    history = item.get("history") or []
    going, oks = _people(item.get("goingBy")), _people(item.get("okBy"))
    profiles = _profiles_by_id(
        [m.get("authorId") for m in messages]
        + going
        + oks
        + ([item.get("reporterId")] + [h.get("by") for h in history] if admin else [])
    )

    def who(user_id):
        profile = profiles.get(user_id)
        if profile is None:
            return None  # deleted, or gone
        return {"userId": user_id, "displayName": _shown(profile)}

    view = {
        "caseId": item["caseId"],
        "sessionId": item["sessionId"],
        "status": item["status"],
        "kinds": list(item.get("kinds") or []),
        "text": item.get("text") or "",
        "urgency": item["urgency"],
        "canStay": item["canStay"],
        "cat": _case_cat(item.get("catId")),
        "photos": [
            {
                "photoId": photo_id,
                **media.photo_urls(s3, MEDIA_BUCKET, photo_id),
                "origin": ORIGIN_GALLERY if photo_id in gallery else ORIGIN_CAMERA,
            }
            for photo_id in item["photoIds"]
        ],
        "createdAt": item["createdAt"],
        "history": [{"status": h["status"], "at": h["at"]} for h in history],
        "outcome": item.get("outcome"),
        # H4: while it is still `sent`, since when, and whether two hours
        # have passed with nobody looking; null once someone has.
        "waiting": cases.waiting(item, api.now_iso()),
        "call": cases.call_info(settings),
        "messages": [_message_view(m, viewer_id, profiles, admin) for m in messages],
        # H6: who is going and who said the cat is OK, by name; a person
        # whose account went is left out.
        "going": [w for w in map(who, going) if w],
        "goingByMe": bool(viewer_id) and viewer_id in going,
        "ok": [w for w in map(who, oks) if w],
        "okByMe": bool(viewer_id) and viewer_id in oks,
        "mine": bool(viewer_id) and item.get("reporterId") == viewer_id,
        # Every member, the reporter too (CA3): the exact place while the
        # case is open; the close rounded it and the delete erased it in
        # the stored item, so what is stored is what is shown. Never logged.
        "place": _place_view(item.get("place")),
        # "a member": who reported it is an admin's to see.
        "reporter": None,
    }
    if admin:
        reporter = profiles.get(item.get("reporterId"))
        view["reporter"] = (
            {
                "userId": reporter["userId"],
                "displayName": _shown(reporter),
                "avatar": _avatar_url(reporter.get("avatarKey")),
            }
            if reporter
            else None
        )
        view["history"] = [
            {"status": h["status"], "at": h["at"], "by": who(h.get("by"))}
            for h in history
        ]
        view["falseReports"] = _false_reports_before(item)
    return view


def _place_view(place):
    if not place:
        return None
    view = {"lat": float(place["lat"]), "lon": float(place["lon"])}
    if place.get("accuracyM") is not None:
        view["accuracyM"] = float(place["accuracyM"])
    return view


def _create_case(user, role, body, **_):
    """`POST /cases`: a case for a cat that is hurt or sick (09-cases.md,
    "What a case holds"). Any member, while the flag is on and their cases
    are not stopped. Its id is made on the phone, so the same request
    again answers the same case. It points at the caller's own encounter
    (CA3) and writes nothing to the dataset. It may hold the exact place
    the phone gave (`place`, CA3), stored as sent, shown to every member
    while the case is open, and rounded when the case closes; the encounter keeps its own
    rounded place as before. Never logged. Moderation never holds it
    (CA8): nothing here waits on a check."""
    _require_cases(user)
    require_terms(user)
    me = user["userId"]
    case_id = api.ulid_param(body, "caseId")
    session_id = api.ulid_param(body, "sessionId")
    photo_ids = body.get("photoIds")
    if (
        not isinstance(photo_ids, list)
        or not cases.PHOTOS_MIN <= len(photo_ids) <= cases.PHOTOS_MAX
        or len(set(map(str, photo_ids))) != len(photo_ids)
    ):
        raise ApiError(
            400,
            f"photoIds: {cases.PHOTOS_MIN} to {cases.PHOTOS_MAX} different photos",
        )
    for photo_id in photo_ids:
        api.ulid_param({"photoId": photo_id}, "photoId")
    kinds = body.get("kinds")
    if (
        not isinstance(kinds, list)
        or not kinds
        or not all(isinstance(k, str) for k in kinds)
        or not set(kinds) <= set(cases.KINDS)
    ):
        raise ApiError(400, f"kinds: one or more of {', '.join(cases.KINDS)}")
    kinds = [k for k in cases.KINDS if k in kinds]  # one order, no repeats
    words = text.clean(
        body.get("text"), "text", cases.TEXT_MAX, required=False, multiline=True
    )
    urgency, stay = body.get("urgency"), body.get("canStay")
    if urgency not in cases.URGENCIES:
        raise ApiError(400, f"urgency is one of {', '.join(cases.URGENCIES)}")
    if stay not in cases.STAYS:
        raise ApiError(400, f"canStay is one of {', '.join(cases.STAYS)}")
    cat_id = body.get("catId")
    if cat_id is not None:
        api.ulid_param(body, "catId")
        if tables.get_one(data_table, f"CAT#{cat_id}") is None:
            raise ApiError(400, "no such cat")
    place = cases.clean_place(body.get("place"))

    settings = _cases_settings()

    def again(existing):
        # The same request again answers the same case; a deleted one is
        # gone, and someone else's id is taken.
        if existing.get("reporterId") != me:
            raise ApiError(409, "that case id is taken")
        if existing.get("status") == cases.DELETED:
            raise ApiError(404, "no such case", code="gone")
        return {"case": case_view(existing, settings, me, role == ROLE_ADMIN)}

    existing = tables.get_one(social_table, f"CASE#{case_id}")
    if existing is not None:
        return again(existing)
    if cases.stopped(user):
        raise ApiError(
            403, "cases are stopped for this account until an admin looks", code="stopped"
        )
    if cases.call_info(settings) is None:
        raise ApiError(
            409, "cases cannot be opened until a number to call is set", code="not_ready"
        )
    _own_session(session_id, user["email"])
    gallery = _case_photos(session_id, photo_ids)
    limits.take(social_table, f"{me}#cases", CASES_PER_DAY, 86400)

    now = api.now_iso()
    item = {
        **cases.case_key(case_id),
        "caseId": case_id,
        "reporterId": me,
        "sessionId": session_id,
        "photoIds": photo_ids,
        "galleryPhotoIds": gallery,
        "kinds": kinds,
        "text": words,
        "urgency": urgency,
        "canStay": stay,
        "catId": cat_id,
        **({"place": place} if place else {}),
        "status": "sent",
        "history": [{"status": "sent", "at": now, "by": me}],
        "outcome": None,
        "createdAt": now,
        # The reporter's own list; and every case by status, for the
        # list of open cases.
        "GSI1PK": f"CASESBY#{me}",
        "GSI1SK": now,
        "GSI2PK": "CASES#sent",
        "GSI2SK": now,
    }
    try:
        social_table.put_item(Item=item, ConditionExpression="attribute_not_exists(PK)")
    except social_table.meta.client.exceptions.ConditionalCheckFailedException:
        return again(tables.get_one(social_table, f"CASE#{case_id}"))
    logger.info("case=%s opened by user=%s", case_id, me)
    return {"case": case_view(item, settings, me, role == ROLE_ADMIN)}


def _my_cases(user, role, **_):
    """`GET /cases/mine`: the caller's cases, newest first; not the ones
    they deleted."""
    _require_cases(user)
    items = tables.query_all(
        social_table,
        IndexName="GSI1",
        KeyConditionExpression=Key("GSI1PK").eq(f"CASESBY#{user['userId']}"),
        ScanIndexForward=False,
    )
    settings = _cases_settings()
    return {
        "cases": [
            case_view(i, settings, user["userId"], role == ROLE_ADMIN)
            for i in items
            if i.get("status") != cases.DELETED
        ]
    }


def _mark_seen(item, me):
    """H6, "Seen": the first member other than the reporter who opens a
    `sent` case's page makes it `seen`, by itself, in a write conditional
    on its still being `sent`. Two readers at once: one entry. Answers
    the case as it is now."""
    now = api.now_iso()
    try:
        answer = social_table.update_item(
            Key=cases.case_key(item["caseId"]),
            UpdateExpression=(
                "SET #s = :seen, history = list_append(history, :entry), GSI2PK = :index"
            ),
            ConditionExpression="#s = :sent",
            ExpressionAttributeNames={"#s": "status"},
            ExpressionAttributeValues={
                ":seen": cases.SEEN,
                ":sent": cases.STATUSES[0],
                ":entry": [{"status": cases.SEEN, "at": now, "by": me}],
                ":index": f"CASES#{cases.SEEN}",
            },
            ReturnValues="ALL_NEW",
        )
    except social_table.meta.client.exceptions.ConditionalCheckFailedException:
        return _case_item(item["caseId"]) or item
    logger.info("case=%s seen by user=%s", item["caseId"], me)
    return answer["Attributes"]


def _get_case(user, role, case_id, **_):
    """`GET /cases/{caseId}`: one case, to every member (H6). The first
    member other than its reporter to read a `sent` case makes it `seen`
    (the list does not)."""
    item, admin = _case_reader(user, role, case_id)
    me = user["userId"]
    if item.get("status") == cases.STATUSES[0] and item.get("reporterId") != me:
        item = _mark_seen(item, me)
        if item.get("status") == cases.DELETED:
            raise ApiError(404, "no such case", code="gone")
    return {"case": case_view(item, _cases_settings(), me, admin)}


def _list_cases(user, role, query, **_):
    """`GET /cases?state=open|closed`: every member's list. Open cases all
    at once, `now` first, then `today`, then `wait`, the oldest first within
    each; closed ones newest first, a page at a time with a cursor."""
    _require_cases(user)
    admin = role == ROLE_ADMIN
    state = query.get("state") or "open"
    settings, me = _cases_settings(), user["userId"]
    if state == "open":
        items = []
        for status in cases.OPEN_STATUSES:
            items += tables.query_all(
                social_table,
                IndexName="GSI2",
                KeyConditionExpression=Key("GSI2PK").eq(f"CASES#{status}"),
            )
        items.sort(key=cases.open_order)
        return {"cases": [case_view(i, settings, me, admin) for i in items]}
    if state != "closed":
        raise ApiError(400, "state is open or closed")
    request = {
        "IndexName": "GSI2",
        "KeyConditionExpression": Key("GSI2PK").eq(f"CASES#{cases.CLOSED}"),
        "ScanIndexForward": False,
        "Limit": CASES_PAGE,
    }
    if query.get("cursor"):
        start = _decode_cursor(query["cursor"])
        if not isinstance(start, dict) or start.get("GSI2PK") != f"CASES#{cases.CLOSED}":
            raise ApiError(400, "not a cursor from this API", code="bad_cursor")
        request["ExclusiveStartKey"] = start
    page = social_table.query(**request)
    answer = {"cases": [case_view(i, settings, me, admin) for i in page["Items"]]}
    if page.get("LastEvaluatedKey"):
        answer["cursor"] = _encode_cursor(page["LastEvaluatedKey"])
    return answer


def _closed(item, me, admin):
    raise ApiError(
        409,
        "this case is closed",
        code="closed",
        details={"case": case_view(item, _cases_settings(), me, admin)},
    )


def _close_sets(item, outcome, now, me):
    """What a close writes on the case, whoever closes it: the status and
    the outcome, when, the list of closed cases, a history entry, and the
    exact place rounded (CA3: it goes with the case's being open)."""
    sets = [
        "#s = :closed",
        "history = list_append(history, :entry)",
        "GSI2PK = :index",
        "outcome = :outcome",
        "closedAt = :now",
        # Closed cases are listed newest closed first.
        "GSI2SK = :now",
    ]
    values = {
        ":closed": cases.CLOSED,
        ":entry": [{"status": cases.CLOSED, "at": now, "by": me}],
        ":index": f"CASES#{cases.CLOSED}",
        ":outcome": outcome,
        ":now": now,
    }
    if item.get("place"):
        sets.append("place = :place")
        values[":place"] = cases.rounded_place(item["place"])
    return sets, values


def _cancelled_by_condition(exc):
    reasons = [r.get("Code") for r in exc.response.get("CancellationReasons", [])]
    return "ConditionalCheckFailed" in reasons


def _set_case_status(user, role, case_id, body, **_):
    """`PUT /cases/{caseId}/status`, `{status: "closed", outcome}`: an
    admin closes a case alone, with any outcome (CA12); anyone else is 403.
    `seen` and `going` are no longer set here: the first other reader and
    the first "I'm going" set them. The write is conditional on the status
    read, so a close that crosses another (a second "OK") answers 409
    `closed` with the case as it is; the same close again is once.

    Closing a case as a false report counts it on the reporter's profile,
    in the same transaction; at the second, their cases stop (CA8) until an
    admin lifts it from the desk."""
    _require_cases(user)
    if not cases.may_close(user, role, FLAGS):
        raise ApiError(403, "only an admin closes a case", code="admins_only")
    require_terms(user)
    me = user["userId"]
    if not isinstance(body, dict):
        raise ApiError(400, "send {status: closed, outcome}")
    wanted, outcome = body.get("status"), body.get("outcome")
    if wanted != cases.CLOSED:
        raise ApiError(400, "status is closed: seen and going are set by members")
    if outcome not in cases.OUTCOMES:
        raise ApiError(400, f"outcome is one of {', '.join(cases.OUTCOMES)}")

    client = social_table.meta.client
    for _attempt in range(CASE_STATUS_ATTEMPTS):
        item = _case_item(case_id)
        if item is None or item.get("status") == cases.DELETED:
            raise ApiError(404, "no such case", code="gone")
        current = item["status"]
        if current == cases.CLOSED:
            if item.get("outcome") == outcome:
                # The same close again: once.
                return {"case": case_view(item, _cases_settings(), me, True)}
            _closed(item, me, True)

        now = api.now_iso()
        sets, values = _close_sets(item, outcome, now, me)
        values[":current"] = current
        writes = [
            {
                "Update": {
                    "TableName": SOCIAL_TABLE_NAME,
                    "Key": cases.case_key(case_id),
                    "UpdateExpression": "SET " + ", ".join(sets),
                    "ConditionExpression": "#s = :current",
                    "ExpressionAttributeNames": {"#s": "status"},
                    "ExpressionAttributeValues": values,
                }
            }
        ]
        stops = False
        reporter = item.get("reporterId")
        profile = (
            tables.get_one(social_table, f"USER#{reporter}", "PROFILE")
            if outcome == cases.FALSE_REPORT and reporter
            else None
        )
        if profile is not None:
            before = int(profile.get(cases.FALSE_REPORTS) or 0)
            count = before + 1
            stops = count >= cases.FALSE_REPORTS_STOP
            update = "SET #n = :count"
            names = {"#n": cases.FALSE_REPORTS}
            counted = {":count": count}
            if stops:
                update += ", #stop = :true, casesStoppedAt = :at"
                names["#stop"] = cases.STOPPED
                counted[":true"], counted[":at"] = True, now
            if before:
                condition = "attribute_exists(PK) AND #n = :before"
                counted[":before"] = before
            else:
                condition = "attribute_exists(PK) AND attribute_not_exists(#n)"
            writes.append(
                {
                    "Update": {
                        "TableName": SOCIAL_TABLE_NAME,
                        "Key": {"PK": f"USER#{reporter}", "SK": "PROFILE"},
                        "UpdateExpression": update,
                        "ConditionExpression": condition,
                        "ExpressionAttributeNames": names,
                        "ExpressionAttributeValues": counted,
                    }
                }
            )
        try:
            client.transact_write_items(TransactItems=writes)
        except client.exceptions.TransactionCanceledException as exc:
            if not _cancelled_by_condition(exc):
                raise
            continue  # the case or the reporter's count moved: read both again
        logger.info("case=%s %s -> closed by user=%s (%s)", case_id, current, me, outcome)
        if stops:
            logger.info("cases of user=%s stopped: false reports", reporter)
        return {"case": case_view(_case_item(case_id), _cases_settings(), me, True)}
    raise ApiError(503, "could not change the case; try again", code="try_again")


def _case_item(case_id):
    return tables.get_one(social_table, f"CASE#{case_id}")


def _open_case_for(user, role, case_id):
    """The case a member acts on ("I'm going", "OK"): it exists and is not
    deleted, else 404 `gone`; closed is 409 `closed` with the case."""
    item, admin = _case_reader(user, role, case_id)
    require_terms(user)
    if item["status"] == cases.CLOSED:
        _closed(item, user["userId"], admin)
    return item, admin


def _set_going(user, role, case_id, **_):
    """`PUT /cases/{caseId}/going`: "I'm going" (CA12), any member. The
    first moves a `sent` or `seen` case to `going`, in the same write that
    adds the person; several may say it. The same call again is once.
    Never its reporter's (409 `own_case`): every member reads who is
    going by name, and who reported a case is an admin's alone."""
    me = user["userId"]
    for _attempt in range(CASE_STATUS_ATTEMPTS):
        item, admin = _open_case_for(user, role, case_id)
        if item.get("reporterId") == me:
            raise ApiError(409, "the reporter does not say they are going", code="own_case")
        if me in (item.get("goingBy") or ()):
            return {"case": case_view(item, _cases_settings(), me, admin)}
        current = item["status"]
        names = {"#s": "status"}
        values = {":me": {me}, ":current": current}
        update = "ADD goingBy :me"
        if current in (cases.STATUSES[0], cases.SEEN):
            update += " SET #s = :going, history = list_append(history, :entry), GSI2PK = :index"
            values[":going"] = cases.GOING
            values[":entry"] = [{"status": cases.GOING, "at": api.now_iso(), "by": me}]
            values[":index"] = f"CASES#{cases.GOING}"
        try:
            answer = social_table.update_item(
                Key=cases.case_key(case_id),
                UpdateExpression=update,
                ConditionExpression="#s = :current",
                ExpressionAttributeNames=names,
                ExpressionAttributeValues=values,
                ReturnValues="ALL_NEW",
            )
        except social_table.meta.client.exceptions.ConditionalCheckFailedException:
            continue  # it moved: read it again
        logger.info("case=%s going: user=%s", case_id, me)
        return {"case": case_view(answer["Attributes"], _cases_settings(), me, admin)}
    raise ApiError(503, "could not change the case; try again", code="try_again")


def _take_back(user, role, case_id, attribute):
    """Take back one's "I'm going" or "OK" on an open case. It never moves
    the status back. Not said: answers the case as it is."""
    me = user["userId"]
    item, admin = _open_case_for(user, role, case_id)
    if me not in (item.get(attribute) or ()):
        return {"case": case_view(item, _cases_settings(), me, admin)}
    try:
        answer = social_table.update_item(
            Key=cases.case_key(case_id),
            UpdateExpression="DELETE #a :me",
            ConditionExpression="#s IN (:sent, :seen, :going)",
            ExpressionAttributeNames={"#a": attribute, "#s": "status"},
            ExpressionAttributeValues={
                ":me": {me},
                ":sent": cases.STATUSES[0],
                ":seen": cases.SEEN,
                ":going": cases.GOING,
            },
            ReturnValues="ALL_NEW",
        )
    except social_table.meta.client.exceptions.ConditionalCheckFailedException:
        item, admin = _open_case_for(user, role, case_id)  # closed or gone: says so
        return {"case": case_view(item, _cases_settings(), me, admin)}
    logger.info("case=%s %s taken back: user=%s", case_id, attribute, me)
    return {"case": case_view(answer["Attributes"], _cases_settings(), me, admin)}


def _unset_going(user, role, case_id, **_):
    """`DELETE /cases/{caseId}/going`: "I'm not going after all"."""
    return _take_back(user, role, case_id, "goingBy")


def _set_ok(user, role, case_id, **_):
    """`PUT /cases/{caseId}/ok`: "The cat is OK" (CA12), one per person,
    never its reporter's (409 `own_case`). The second person's closes the
    case as `ok`, its place rounded, in the same write that adds them: a
    write conditional on the status and on how many had said it, so two
    people racing on the second end in one closed case and a 409 `closed`
    for the other, and an admin's close crossing it does the same."""
    me = user["userId"]
    for _attempt in range(CASE_STATUS_ATTEMPTS):
        item, admin = _open_case_for(user, role, case_id)
        if item.get("reporterId") == me:
            raise ApiError(409, "the reporter's own word does not close a case", code="own_case")
        said = set(item.get("okBy") or ())
        if me in said:
            return {"case": case_view(item, _cases_settings(), me, admin)}
        current = item["status"]
        names = {"#s": "status"}
        values = {":me": {me}, ":current": current}
        if said:
            condition = "#s = :current AND size(okBy) = :n"
            values[":n"] = len(said)
        else:
            condition = "#s = :current AND attribute_not_exists(okBy)"
        closes = len(said) + 1 >= cases.OKS_TO_CLOSE
        update = "ADD okBy :me"
        if closes:
            sets, close_values = _close_sets(item, cases.OK, api.now_iso(), me)
            update += " SET " + ", ".join(sets)
            values.update(close_values)
        try:
            answer = social_table.update_item(
                Key=cases.case_key(case_id),
                UpdateExpression=update,
                ConditionExpression=condition,
                ExpressionAttributeNames=names,
                ExpressionAttributeValues=values,
                ReturnValues="ALL_NEW",
            )
        except social_table.meta.client.exceptions.ConditionalCheckFailedException:
            continue  # another "OK", or a close: read it again
        logger.info("case=%s ok: user=%s%s", case_id, me, " (closed)" if closes else "")
        return {"case": case_view(answer["Attributes"], _cases_settings(), me, admin)}
    raise ApiError(503, "could not change the case; try again", code="try_again")


def _unset_ok(user, role, case_id, **_):
    """`DELETE /cases/{caseId}/ok`: taking back "The cat is OK" while the
    case is open."""
    return _take_back(user, role, case_id, "okBy")


def _delete_case(user, role, case_id, **_):
    """`DELETE /cases/{caseId}`: its reporter deletes it (H6), and nobody
    else (403 `not_yours`, an admin included: an admin closes). The case
    leaves every list and answers 404 `gone` to everyone; its place, exact
    or rounded, is erased in the same write, and so are who was going and
    who said it is OK. What stays is a tombstone with the reporter's id,
    so the same call again answers the same, the three a day still count
    it, and deleting the account still finds it. Its messages are deleted
    after: unreachable from that write on, gone a moment later, and a
    second call deletes any left. Its encounter and photos stay, as any
    encounter's do. Not a false report."""
    _require_cases(user)
    me = user["userId"]
    item = _case_item(case_id)
    if item is None:
        raise ApiError(404, "no such case", code="gone")
    if item.get("reporterId") != me:
        if item.get("status") == cases.DELETED:
            raise ApiError(404, "no such case", code="gone")
        raise ApiError(403, "only its reporter deletes a case", code="not_yours")
    if item.get("status") != cases.DELETED:
        now = api.now_iso()
        try:
            social_table.update_item(
                Key=cases.case_key(case_id),
                UpdateExpression=(
                    "SET #s = :deleted, deletedAt = :now, GSI2PK = :index, GSI2SK = :now"
                    " REMOVE place, goingBy, okBy"
                ),
                ConditionExpression="reporterId = :me",
                ExpressionAttributeNames={"#s": "status"},
                ExpressionAttributeValues={
                    ":deleted": cases.DELETED,
                    ":now": now,
                    # Off the lists of open and closed cases, and still
                    # found by status where the deletion job looks.
                    ":index": f"CASES#{cases.DELETED}",
                    ":me": me,
                },
            )
        except social_table.meta.client.exceptions.ConditionalCheckFailedException:
            raise ApiError(403, "only its reporter deletes a case", code="not_yours") from None
        logger.info("case=%s deleted by its reporter user=%s", case_id, me)
    for message in _case_messages(case_id):
        social_table.delete_item(Key={"PK": message["PK"], "SK": message["SK"]})
    return {"deleted": case_id}


def _post_case_message(user, role, case_id, body, **_):
    """`POST /cases/{caseId}/messages`, `{messageId, text}` (CA5): any
    member writes on an open case. The id is made on the phone, so the same
    message again is once. 30 a day per person per case. Nobody's address
    or number is in it: a message holds its writer's id, whether they
    reported the case (`from`: `reporter` or `member`), the words and when."""
    item, admin = _case_reader(user, role, case_id)
    require_terms(user)
    me = user["userId"]
    message_id = api.ulid_param(body, "messageId")
    words = text.clean(body.get("text"), "text", cases.MESSAGE_MAX, multiline=True)
    key = cases.message_key(case_id, message_id)

    def already():
        existing = tables.get_one(social_table, key["PK"], key["SK"])
        if existing is None:
            return None
        if existing.get("authorId") != me:
            raise ApiError(409, "that message id is taken")
        return {"message": _message_view(existing, me, _profiles_by_id([me]), admin)}

    answer = already()
    if answer:
        return answer
    if item["status"] == cases.CLOSED:
        raise ApiError(409, "this case is closed", code="closed")
    limits.take(
        social_table, f"{me}#messages#{case_id}", CASE_MESSAGES_PER_DAY, 86400
    )
    now = api.now_iso()
    message = {
        **key,
        "messageId": message_id,
        "caseId": case_id,
        "authorId": me,
        # Which side wrote it, kept even if the writer's account goes.
        "from": "reporter" if item.get("reporterId") == me else "member",
        "text": words,
        "at": now,
        # A person's own messages, for deleting an account.
        "GSI1PK": f"CASEMSGBY#{me}",
        "GSI1SK": now,
    }
    client = social_table.meta.client
    try:
        client.transact_write_items(
            TransactItems=[
                {
                    "ConditionCheck": {
                        "TableName": SOCIAL_TABLE_NAME,
                        "Key": cases.case_key(case_id),
                        "ConditionExpression": "#s IN (:sent, :seen, :going)",
                        "ExpressionAttributeNames": {"#s": "status"},
                        "ExpressionAttributeValues": {
                            ":sent": cases.STATUSES[0],
                            ":seen": cases.SEEN,
                            ":going": cases.GOING,
                        },
                    }
                },
                {
                    "Put": {
                        "TableName": SOCIAL_TABLE_NAME,
                        "Item": message,
                        "ConditionExpression": "attribute_not_exists(PK)",
                    }
                },
            ]
        )
    except client.exceptions.TransactionCanceledException as exc:
        if not _cancelled_by_condition(exc):
            raise
        answer = already()
        if answer:
            return answer
        if (_case_item(case_id) or {}).get("status") == cases.DELETED:
            raise ApiError(404, "no such case", code="gone") from None
        raise ApiError(409, "this case is closed", code="closed") from None
    logger.info("case=%s message by user=%s", case_id, me)
    return {"message": _message_view(message, me, _profiles_by_id([me]), admin)}


ID = r"[0-9A-Za-z]+"
# A phone's own name for itself: an id the app makes once and keeps.
DEVICE_ID = r"[0-9A-Za-z-]{8,64}"

ROUTES = (
    ("GET", r"^/api/v1/me$", _get_me, "user"),
    ("PATCH", r"^/api/v1/me$", _update_me, "user"),
    ("DELETE", r"^/api/v1/me$", _delete_me, "user"),
    ("PUT", r"^/api/v1/me/username$", _choose_username, "user"),
    ("POST", r"^/api/v1/me/avatar$", _start_avatar, "user"),
    (
        "POST",
        rf"^/api/v1/me/avatar/(?P<avatar_id>{api.ULID_PATTERN})/complete$",
        _complete_avatar,
        "user",
    ),
    ("DELETE", r"^/api/v1/me/avatar$", _remove_avatar, "user"),
    ("POST", r"^/api/v1/me/terms$", _accept_terms, "user"),
    ("PUT", rf"^/api/v1/me/devices/(?P<device_id>{DEVICE_ID})$", _put_device, "user"),
    ("DELETE", rf"^/api/v1/me/devices/(?P<device_id>{DEVICE_ID})$", _delete_device, "user"),
    ("GET", r"^/api/v1/cats$", _get_cats, "user"),
    ("GET", rf"^/api/v1/cats/(?P<cat_id>{ID})$", _get_cat, "user"),
    ("GET", rf"^/api/v1/cats/(?P<cat_id>{ID})/posts$", _cat_posts, "user"),
    ("GET", rf"^/api/v1/cats/(?P<cat_id>{ID})/names$", _get_names, "user"),
    ("POST", rf"^/api/v1/cats/(?P<cat_id>{ID})/names$", _suggest_name, "user"),
    ("PUT", rf"^/api/v1/cats/(?P<cat_id>{ID})/vote$", _vote, "user"),
    ("DELETE", rf"^/api/v1/cats/(?P<cat_id>{ID})/vote$", _unvote, "user"),
    ("POST", rf"^/api/v1/cats/(?P<cat_id>{ID})/feedings$", _feed, "user"),
    ("GET", r"^/api/v1/feed$", _get_feed, "user"),
    ("POST", r"^/api/v1/posts$", _create_post, "user"),
    ("GET", rf"^/api/v1/posts/(?P<post_id>{ID})$", _get_post, "user"),
    ("DELETE", rf"^/api/v1/posts/(?P<post_id>{ID})$", _delete_post, "user"),
    ("PUT", rf"^/api/v1/posts/(?P<post_id>{ID})/like$", _like, "user"),
    ("DELETE", rf"^/api/v1/posts/(?P<post_id>{ID})/like$", _unlike, "user"),
    ("GET", r"^/api/v1/me/posts$", _my_posts, "user"),
    ("GET", r"^/api/v1/me/cats$", _my_cats, "user"),
    ("GET", r"^/api/v1/me/invite$", _get_invite, "user"),
    ("GET", r"^/api/v1/achievements$", _get_achievements, "user"),
    ("GET", r"^/api/v1/top$", _get_top, "user"),
    ("POST", r"^/api/v1/invites/(?P<code>[a-z0-9]{1,32})/accept$", _accept_invite, "user"),
    ("GET", r"^/api/v1/friends$", _get_friends, "user"),
    ("POST", r"^/api/v1/reports$", _report, "user"),
    ("GET", r"^/api/v1/blocks$", _get_blocks, "user"),
    ("PUT", rf"^/api/v1/blocks/(?P<user_id>{ID})$", _block, "user"),
    ("DELETE", rf"^/api/v1/blocks/(?P<user_id>{ID})$", _unblock, "user"),
    ("DELETE", rf"^/api/v1/friends/(?P<user_id>{ID})$", _remove_friend, "user"),
    ("GET", rf"^/api/v1/users/(?P<user_id>{ID})$", _get_user, "user"),
    ("GET", rf"^/api/v1/users/(?P<user_id>{ID})/posts$", _user_posts, "user"),
    ("POST", r"^/api/v1/proposals$", _create_proposal, "user"),
    ("GET", r"^/api/v1/me/proposals$", _my_proposals, "user"),
    ("GET", r"^/api/v1/cases/info$", _cases_info, "user"),
    ("GET", r"^/api/v1/cases/mine$", _my_cases, "user"),
    ("POST", r"^/api/v1/cases$", _create_case, "user"),
    ("GET", r"^/api/v1/cases$", _list_cases, "user"),
    ("GET", rf"^/api/v1/cases/(?P<case_id>{ID})$", _get_case, "user"),
    ("DELETE", rf"^/api/v1/cases/(?P<case_id>{ID})$", _delete_case, "user"),
    ("PUT", rf"^/api/v1/cases/(?P<case_id>{ID})/status$", _set_case_status, "user"),
    ("PUT", rf"^/api/v1/cases/(?P<case_id>{ID})/going$", _set_going, "user"),
    ("DELETE", rf"^/api/v1/cases/(?P<case_id>{ID})/going$", _unset_going, "user"),
    ("PUT", rf"^/api/v1/cases/(?P<case_id>{ID})/ok$", _set_ok, "user"),
    ("DELETE", rf"^/api/v1/cases/(?P<case_id>{ID})/ok$", _unset_ok, "user"),
    ("POST", rf"^/api/v1/cases/(?P<case_id>{ID})/messages$", _post_case_message, "user"),
)


def _answer(status, payload):
    return api.response(status, payload)


def handler(event, context):
    method = event.get("requestContext", {}).get("http", {}).get("method", "")
    path = event.get("requestContext", {}).get("http", {}).get("path", "")
    if method == "OPTIONS":
        return api.preflight(event)
    try:
        if not SOCIAL:
            raise ApiError(404, "not found", code="not_found")
        email = api.caller_email(event)
        role = _admit(email)
        handler_fn, params, _ = api.match_route(ROUTES, method, path)
        claims = _claims(event)
        user = _account(email, claims)
        _require_usable(user)
        body = api.parse_body(event)
        result = handler_fn(
            user=user,
            role=role,
            body=body,
            query=api.query_params(event),
            claims=claims,
            **params,
        )
        return _answer(200, result)
    except ApiError as exc:
        payload = {"error": exc.message, **exc.details}
        if exc.code:
            payload["code"] = exc.code
        return _answer(exc.status, payload)
    except Exception:
        logger.exception("unhandled error on %s %s", method, path)
        return _answer(500, {"error": "internal error", "code": "internal"})
