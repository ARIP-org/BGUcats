"""src/events/handler.py: sorting changes by kind, and failing one record
without failing the batch around it."""

import json
import logging

import boto3
import pytest
from moto import mock_aws

from events import handler


def change(pk, sk, sequence="1", name="INSERT"):
    return {
        "eventName": name,
        "dynamodb": {
            "Keys": {"PK": {"S": pk}, "SK": {"S": sk}},
            "SequenceNumber": sequence,
        },
    }


def summary(caplog):
    lines = [r.getMessage() for r in caplog.records if r.getMessage().startswith("{")]
    return json.loads(lines[-1])


def test_a_batch_is_counted_by_kind(caplog):
    caplog.set_level(logging.INFO)
    event = {
        "Records": [
            change("POST#P1", "META", "1"),
            change("POST#P2", "META", "2", "MODIFY"),
            change("CAT#C1", "VOTE#U1", "3"),
            change("CAT#C1", "VOTE#U2", "4", "REMOVE"),
        ]
    }
    assert handler.handler(event, None) == {"batchItemFailures": []}
    assert summary(caplog) == {
        "records": 4,
        "kinds": {
            "post:INSERT": 1,
            "post:MODIFY": 1,
            "vote:INSERT": 1,
            "vote:REMOVE": 1,
        },
        "failed": 0,
    }


def test_one_failing_record_is_reported_alone(monkeypatch):
    def broken(record):
        if record["dynamodb"]["SequenceNumber"] == "2":
            raise RuntimeError("boom")

    monkeypatch.setitem(handler.HANDLERS, "post", broken)
    event = {"Records": [change("POST#A", "META", "1"), change("POST#B", "META", "2")]}
    assert handler.handler(event, None) == {
        "batchItemFailures": [{"itemIdentifier": "2"}]
    }


def test_a_change_no_kind_matches_is_skipped_not_retried(caplog):
    result = handler.handler({"Records": [change("ODD#1", "META")]}, None)
    assert result == {"batchItemFailures": []}
    assert "no kind for a change to ODD / META" in caplog.text


def test_the_log_names_kinds_not_people(caplog):
    caplog.set_level(logging.INFO)
    handler.handler(
        {"Records": [change("USER#01JSECRET", "PROFILE"), change("X#y", "Z#z")]}, None
    )
    assert "01JSECRET" not in caplog.text
    assert "no kind for a change to X / Z" in caplog.text
    assert "#y" not in caplog.text and "#z" not in caplog.text


def test_an_empty_event_is_fine():
    assert handler.handler({}, None) == {"batchItemFailures": []}


@pytest.fixture
def social():
    """A table shaped like bgucats-social, with its stream, in moto."""
    with mock_aws():
        dynamodb = boto3.resource("dynamodb", region_name="us-east-1")
        table = dynamodb.create_table(
            TableName="bgucats-social-test",
            KeySchema=[
                {"AttributeName": "PK", "KeyType": "HASH"},
                {"AttributeName": "SK", "KeyType": "RANGE"},
            ],
            AttributeDefinitions=[
                {"AttributeName": "PK", "AttributeType": "S"},
                {"AttributeName": "SK", "AttributeType": "S"},
            ],
            BillingMode="PAY_PER_REQUEST",
            StreamSpecification={
                "StreamEnabled": True,
                "StreamViewType": "NEW_AND_OLD_IMAGES",
            },
        )
        yield table


def test_records_as_the_stream_gives_them(social, caplog, monkeypatch):
    # The record shape is DynamoDB's, not one written by hand above.
    caplog.set_level(logging.INFO)
    monkeypatch.setattr(handler, "social_table", social)
    social.put_item(Item={"PK": "POST#P1", "SK": "META", "status": "draft"})
    social.update_item(
        Key={"PK": "POST#P1", "SK": "META"},
        UpdateExpression="SET #s = :v",
        ExpressionAttributeNames={"#s": "status"},
        ExpressionAttributeValues={":v": "removed"},
    )
    streams = boto3.client("dynamodbstreams", region_name="us-east-1")
    shard = streams.describe_stream(StreamArn=social.latest_stream_arn)[
        "StreamDescription"
    ]["Shards"][0]["ShardId"]
    iterator = streams.get_shard_iterator(
        StreamArn=social.latest_stream_arn,
        ShardId=shard,
        ShardIteratorType="TRIM_HORIZON",
    )["ShardIterator"]
    records = streams.get_records(ShardIterator=iterator)["Records"]
    assert handler.handler({"Records": records}, None) == {"batchItemFailures": []}
    assert summary(caplog)["kinds"] == {"post:INSERT": 1, "post:MODIFY": 1}


def test_a_new_case_passes_through_and_changes_nothing(social, caplog, monkeypatch):
    """Cases (H1, 2): a case and the number to call. Since H4 a case
    reaches this Lambda, to be told to the responders (tell_case; what is
    told is tests/app/test_cases_push.py); with push off, as here, it
    writes nothing. The number is not admitted by the stream's filter, and
    if it reached the Lambda anyway it is skipped. Nothing fails, and the
    log holds kinds of keys alone (the number may be a phone)."""
    from tests.events.test_filters import admitted

    caplog.set_level(logging.INFO)
    monkeypatch.setattr(handler, "social_table", social)
    case = {
        "PK": "CASE#01JD0000000000000000000CS1",
        "SK": "META",
        "caseId": "01JD0000000000000000000CS1",
        "reporterId": "01JD0000000000000000000US1",
        "sessionId": "01JD0000000000000000000SE1",
        "photoIds": ["01JD0000000000000000000PH1"],
        "kinds": ["limping"],
        "urgency": "today",
        "canStay": "back",
        "status": "sent",
        "history": [{"status": "sent", "at": "2026-11-30T10:00:00Z", "by": "u"}],
        "createdAt": "2026-11-30T10:00:00Z",
        "GSI1PK": "CASESBY#01JD0000000000000000000US1",
        "GSI1SK": "2026-11-30T10:00:00Z",
        "GSI2PK": "CASES#sent",
        "GSI2SK": "2026-11-30T10:00:00Z",
    }
    settings = {"PK": "SETTINGS#cases", "SK": "META", "number": "+1 555 0100"}
    assert admitted(case["PK"], case["SK"])
    assert handler.kind_of(case["PK"], case["SK"]) == "case"
    assert not admitted(settings["PK"], settings["SK"])
    assert handler.kind_of(settings["PK"], settings["SK"]) is None
    for item in (case, settings):
        social.put_item(Item=item)
    before = social.scan()["Items"]

    streams = boto3.client("dynamodbstreams", region_name="us-east-1")
    shard = streams.describe_stream(StreamArn=social.latest_stream_arn)[
        "StreamDescription"
    ]["Shards"][0]["ShardId"]
    iterator = streams.get_shard_iterator(
        StreamArn=social.latest_stream_arn,
        ShardId=shard,
        ShardIteratorType="TRIM_HORIZON",
    )["ShardIterator"]
    records = streams.get_records(ShardIterator=iterator)["Records"]
    assert len(records) == 2
    assert handler.handler({"Records": records}, None) == {"batchItemFailures": []}
    assert summary(caplog) == {
        "records": 2,
        "kinds": {"case:INSERT": 1, "unexpected": 1},
        "failed": 0,
    }
    assert social.scan()["Items"] == before
    assert "555" not in caplog.text and "01JD" not in caplog.text


def _stream_records(social):
    streams = boto3.client("dynamodbstreams", region_name="us-east-1")
    shard = streams.describe_stream(StreamArn=social.latest_stream_arn)[
        "StreamDescription"
    ]["Shards"][0]["ShardId"]
    iterator = streams.get_shard_iterator(
        StreamArn=social.latest_stream_arn,
        ShardId=shard,
        ShardIteratorType="TRIM_HORIZON",
    )["ShardIterator"]
    return streams.get_records(ShardIterator=iterator)["Records"]


def test_the_responders_changes_pass_through_and_change_nothing(social, caplog, monkeypatch):
    """Cases (H1, 3): a case moved on and closed, a message on it, and the
    reporter's profile counting a false report, stopped, then lifted. Since
    H4 the case and its message reach this Lambda, to be told (with push
    off, as here, nothing is); the profile's changes are a profile's, and
    the profile's handlers find nothing in them to do. Nothing is written,
    nothing fails, and no id reaches the log."""
    from tests.events.test_filters import admitted

    caplog.set_level(logging.INFO)
    monkeypatch.setattr(handler, "social_table", social)
    reporter = "01JD0000000000000000000US1"
    profile_key = {"PK": f"USER#{reporter}", "SK": "PROFILE"}
    case_key = {"PK": "CASE#01JD0000000000000000000CS1", "SK": "META"}
    social.put_item(
        Item={
            **profile_key,
            "userId": reporter,
            "username": "madeup",
            "displayName": "Made Up",
            "status": "active",
            "casesMember": True,
        }
    )
    social.put_item(
        Item={
            **case_key,
            "caseId": "01JD0000000000000000000CS1",
            "reporterId": reporter,
            "status": "sent",
            "history": [{"status": "sent", "at": "2026-12-01T10:00:00Z", "by": reporter}],
            "GSI2PK": "CASES#sent",
            "GSI2SK": "2026-12-01T10:00:00Z",
        }
    )
    setup = len(_stream_records(social))

    social.update_item(
        Key=case_key,
        UpdateExpression="SET #s = :s, GSI2PK = :i, history = list_append(history, :h)",
        ExpressionAttributeNames={"#s": "status"},
        ExpressionAttributeValues={
            ":s": "seen",
            ":i": "CASES#seen",
            ":h": [{"status": "seen", "at": "2026-12-01T10:05:00Z", "by": "r"}],
        },
    )
    message = {
        "PK": case_key["PK"],
        "SK": "MSG#01JD0000000000000000000MS1",
        "messageId": "01JD0000000000000000000MS1",
        "caseId": "01JD0000000000000000000CS1",
        "authorId": reporter,
        "from": "reporter",
        "text": "Under the bench.",
        "at": "2026-12-01T10:06:00Z",
        "GSI1PK": f"CASEMSGBY#{reporter}",
        "GSI1SK": "2026-12-01T10:06:00Z",
    }
    assert admitted(message["PK"], message["SK"])
    assert handler.kind_of(message["PK"], message["SK"]) == "case_message"
    social.put_item(Item=message)
    social.update_item(
        Key=case_key,
        UpdateExpression="SET #s = :s, GSI2PK = :i, GSI2SK = :at, outcome = :o, closedAt = :at",
        ExpressionAttributeNames={"#s": "status"},
        ExpressionAttributeValues={
            ":s": "closed",
            ":i": "CASES#closed",
            ":o": "false_report",
            ":at": "2026-12-01T11:00:00Z",
        },
    )
    social.update_item(
        Key=profile_key,
        UpdateExpression="SET casesFalseReports = :n, casesStopped = :t, casesStoppedAt = :at",
        ExpressionAttributeValues={":n": 2, ":t": True, ":at": "2026-12-01T11:00:00Z"},
    )
    social.update_item(
        Key=profile_key,
        UpdateExpression="SET casesStopped = :f",
        ExpressionAttributeValues={":f": False},
    )
    before = social.scan()["Items"]
    records = _stream_records(social)[setup:]
    assert len(records) == 5
    assert handler.handler({"Records": records}, None) == {"batchItemFailures": []}
    assert summary(caplog) == {
        "records": 5,
        "kinds": {"case:MODIFY": 2, "case_message:INSERT": 1, "profile:MODIFY": 2},
        "failed": 0,
    }
    assert social.scan()["Items"] == before
    assert "01JD" not in caplog.text and "Under the bench" not in caplog.text
