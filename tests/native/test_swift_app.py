"""The Swift iPhone app (native/swift/): what can be held to from Linux.

Nothing here compiles Swift: the `swift` job of .github/workflows/ios.yml
does, on a Mac, and walks the app through its screens. These hold the
things that job cannot see or that a text edit breaks quietly: the project
file's references, the one iOS version, that nothing is signed, that the
pictures come out under the names the tests gave them, and that the upload
to TestFlight is this app, archived the way every pull request archived it.
"""

import io
import json
import plistlib
import re
import xml.etree.ElementTree as ET
from pathlib import Path

import pytest
import yaml

import ios_archive
import ios_screenshots
import ios_walk
import privacy_table

REPO = Path(__file__).resolve().parents[2]
SWIFT = REPO / "native" / "swift"
PROJECT = (SWIFT / "BGUCats.xcodeproj" / "project.pbxproj").read_text()
SCHEME = SWIFT / "BGUCats.xcodeproj" / "xcshareddata" / "xcschemes" / "BGUCats.xcscheme"
ID = r"\b[0-9A-F]{24}\b"


def settings(name):
    return set(re.findall(rf"\b{name} = ([^;]+);", PROJECT))


def python_function(source, name):
    """The body of a top-level Python function, found by its name alone.

    Tests here hold the Swift app to what the server writes, by reading
    the server's code as text. Matching a whole signature broke `main`
    on 2026-12-01, when one pull request added an argument to
    `case_view` and another read it by its old one: the name up to the
    opening bracket is enough, and a new argument changes nothing.
    """
    found = re.split(rf"^def {re.escape(name)}\(", source, maxsplit=1, flags=re.MULTILINE)
    assert len(found) == 2, f"no function {name} in the source"
    return found[1].split("\ndef ")[0]


# ------------------------------------------------------------ the project


def test_every_reference_in_the_project_file_is_defined():
    # The file is written by hand: nobody here has Xcode to write it.
    defined = set(re.findall(rf"^\t\t({ID[2:-2]})(?: /\*.*?\*/)? = \{{", PROJECT, re.MULTILINE))
    used = set(re.findall(ID, PROJECT))
    assert used - defined == set()
    assert PROJECT.count("{") == PROJECT.count("}") and PROJECT.count("(") == PROJECT.count(")")


def test_the_scheme_names_targets_the_project_has():
    targets = dict(
        re.findall(rf"^\t\t({ID[2:-2]}) /\* (\w+) \*/ = \{{\n\t\t\tisa = PBXNativeTarget;", PROJECT, re.MULTILINE)
    )
    assert sorted(targets.values()) == ["BGUCats", "BGUCatsUITests"]
    refs = ET.parse(SCHEME).getroot().iter("BuildableReference")
    named = {(ref.get("BlueprintIdentifier"), ref.get("BlueprintName")) for ref in refs}
    assert named == set(targets.items())
    # The UI tests are what `xcodebuild test -scheme BGUCats` runs.
    testable = ET.parse(SCHEME).getroot().find("TestAction/Testables/TestableReference/BuildableReference")
    assert testable.get("BlueprintName") == "BGUCatsUITests"


def test_both_folders_are_read_whole_so_a_new_file_needs_no_project_edit():
    groups = re.findall(r"isa = PBXFileSystemSynchronizedRootGroup;\n\t\t\tpath = (\w+);", PROJECT)
    assert groups == ["BGUCats", "BGUCatsUITests"]
    for folder in groups:
        assert any((SWIFT / folder).glob("*.swift")), folder


def test_one_ios_version_exactly_and_iphone_only():
    # The owner, issue 99: one version, the newest.
    assert settings("IPHONEOS_DEPLOYMENT_TARGET") == {"26.0"}
    assert settings("TARGETED_DEVICE_FAMILY") == {"1"}
    assert "macos-26" in (REPO / ".github" / "workflows" / "ios.yml").read_text()


def test_it_is_the_same_app_to_apple_and_nothing_in_the_project_signs_it():
    # The same bundle id as the packed app: on TestFlight the Swift app is
    # an update of it (the owner, 2026-11-23: the same app, not a second
    # one), and Cognito still answers at org.arip.bgucats://signin.
    assert settings("PRODUCT_BUNDLE_IDENTIFIER") == {"org.arip.bgucats", "org.arip.bgucats.uitests"}
    assert ios_archive.BUNDLE_ID == "org.arip.bgucats"
    # A version above the packed app's, so TestFlight offers it as newer.
    packed = (REPO / "native" / "ios" / "App" / "App.xcodeproj" / "project.pbxproj").read_text()
    newest_packed = max(tuple(map(int, v.split("."))) for v in re.findall(r"MARKETING_VERSION = ([\d.]+);", packed))
    (ours,) = {v for v in settings("MARKETING_VERSION") if v.count(".") == 2}
    assert tuple(map(int, ours.split("."))) > newest_packed
    for never in ("DEVELOPMENT_TEAM", "PROVISIONING_PROFILE", "CODE_SIGN_IDENTITY", "CODE_SIGN_ENTITLEMENTS"):
        assert never not in PROJECT, never
    # App Store Connect asks about encryption on every build without it.
    assert settings("INFOPLIST_KEY_ITSAppUsesNonExemptEncryption") == {"NO"}
    owners = (REPO / ".github" / "CODEOWNERS").read_text()
    assert "/native/swift/BGUCats.xcodeproj/" in owners


# -------------------------------------------------------------- the trail


def test_the_trail_keeps_what_the_web_apps_keeps():
    trail = (SWIFT / "BGUCats" / "Trail.swift").read_text()
    page = (REPO / "web" / "app.html").read_text()
    assert "static let limit = 80" in trail and "static let lineLimit = 200" in trail
    assert 'static let key = "bgucats.trail"' in trail and '"bgucats.trail"' in page


# --------------------------------------------------------------- the job


def workflow():
    return yaml.safe_load((REPO / ".github" / "workflows" / "ios.yml").read_text())


def test_the_swift_job_builds_and_looks_with_no_secret():
    for name in ("swift", "walk"):
        job = workflow()["jobs"][name]
        text = yaml.safe_dump(job)
        assert "secrets." not in text and "environment" not in job, name
        # Signed to run locally, as any simulator build: nothing to hold.
        assert "CODE_SIGN" not in text and "DEVELOPMENT_TEAM" not in text, name
    job = workflow()["jobs"]["walk"]
    test = next(step for step in job["steps"] if step.get("name") == "walk through its share of the screens")
    assert "xcodebuild test-without-building" in test["run"]
    assert "-scheme BGUCats" in test["run"] and "-resultBundlePath" in test["run"]
    # Each Mac keeps its own pictures, under a name of its own.
    kept = next(step for step in job["steps"] if step.get("name") == "keep the pictures")
    assert kept["if"] == "always()" and kept["with"]["name"] == "ios-swift-walk-${{ matrix.part }}"


def test_an_upload_builds_and_archives_without_walking_again():
    # Every change walked every screen on its own pull request, and the
    # reviewer passes none whose walk failed. On 2026-11-29 a TestFlight
    # build failed after an hour with the app right: a slow Mac took one
    # test past its eight minutes. Before an upload the job builds and
    # archives as the upload will, and walks nothing.
    flow = workflow()
    job = flow["jobs"]["swift"]
    steps = {step.get("name"): step for step in job["steps"]}
    assert set(steps) == {None, "choose a simulator", "build it", "archive it as the upload will"}, steps
    for name in ("choose a simulator", "build it", "archive it as the upload will"):
        assert "if" not in steps[name], name
    # The walk is its own job, on a pull request alone.
    assert "github.event_name == 'pull_request'" in flow["jobs"]["walk"]["if"]
    upload = flow["jobs"]["testflight"]
    assert upload["needs"] == "swift"
    assert upload["if"] == "${{ !cancelled() && needs.swift.result == 'success' && (github.event_name == 'workflow_dispatch' || github.event_name == 'push') && github.ref == 'refs/heads/main' }}"


def test_every_merge_of_the_swift_app_goes_to_testflight_and_no_walk_runs():
    # The owner, 2026-12-02: a walk cost every change about an hour; he
    # tests each build on his phone instead. A merge to main that changes
    # the Swift app is uploaded to TestFlight, and the walk runs only when
    # the repository variable IOS_WALK is "on".
    flow = workflow()
    push = flow[True]["push"]
    assert push["branches"] == ["main"]
    assert "native/swift/**" in push["paths"] and "scripts/ios_archive.py" in push["paths"]
    assert "github.event_name == 'push'" in flow["jobs"]["testflight"]["if"]
    assert "github.ref == 'refs/heads/main'" in flow["jobs"]["testflight"]["if"]
    assert flow["jobs"]["testflight"]["environment"] == "testflight"
    assert "vars.IOS_WALK == 'on'" in flow["jobs"]["walk"]["if"]
    # A push to main is never cut off half-way: only a pull request's
    # check gives way to a newer push.
    assert flow["concurrency"]["cancel-in-progress"] == "${{ github.event_name == 'pull_request' }}"
    # The pull request still builds and archives the app as the upload
    # will, so main never holds an app that does not build.
    assert flow["jobs"]["swift"]["if"].startswith("${{ !cancelled() && (github.event_name != 'pull_request' || ")


def test_a_skipped_job_up_the_chain_never_skips_an_upload():
    # `changes` runs on a pull request only, so before an upload it is
    # skipped, and a job with a plain `if` anywhere below it is skipped
    # too, whatever its own `needs` did. On 2026-12-01 the owner's upload
    # built the app and skipped the upload. Every job that needs another
    # here says how it reads its needs: `!cancelled()` and the results it
    # wants.
    jobs = workflow()["jobs"]
    for name, job in jobs.items():
        if "needs" not in job:
            continue
        assert job["if"].startswith("${{ !cancelled() && "), name
    assert "needs.swift.result == 'success'" in jobs["testflight"]["if"]


def test_the_walks_time_limits_hold_every_test_at_its_longest():
    # A walk grows with every screen. At three minutes a test, the cold
    # walk (281 s with five launches of the app) was failed with every
    # step passed (2026-11-24); at eight, Profile took the one walk past
    # it on a slow Mac (#150, 2026-11-27), and the walk was cut by launch
    # into tests of their own. The limit is there for a hang: it is well
    # over what a test takes, the step's limit holds every test of
    # ScreensUITests at its longest (the account's and every screen's
    # walks in each look, then Scan a cat's three tests), and the job's
    # holds the step with the warm-up and the build before it and the
    # archive after.
    job = workflow()["jobs"]["walk"]
    test = next(step for step in job["steps"] if step.get("name") == "walk through its share of the screens")
    assert "-test-timeouts-enabled YES" in test["run"]
    default = int(re.search(r"-default-test-execution-time-allowance (\d+)", test["run"]).group(1))
    most = int(re.search(r"-maximum-test-execution-time-allowance (\d+)", test["run"]).group(1))
    assert 420 <= default <= most
    # Fifteen minutes (2026-11-30): the same test ran 342 seconds on one
    # Mac and 567 on another, and every screen's walk passed ten on a slow
    # one with its twin at 456 (#182).
    assert most >= 900
    walks = re.findall(
        r"^    func (test\w+)\(\)", (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text(), flags=re.MULTILINE
    )
    assert {"testAccountInLight", "testAccountInDark", "testEveryScreenInLight", "testEveryScreenInDark"} <= set(walks), walks
    # Three Macs (2026-11-30): each walks every third test, so a step
    # holds its share at its longest.
    parts = job["strategy"]["matrix"]["part"]
    assert parts == list(range(1, job["env"]["PARTS"] + 1)) and len(parts) == 3, parts
    assert -(-len(walks) // len(parts)) * most <= test["timeout-minutes"] * 60, (walks, test["timeout-minutes"])
    # Room to split a long test without a change to the workflow, which
    # is the owner's: thirteen tests filled the step exactly until then.
    assert -(-16 // len(parts)) * most <= test["timeout-minutes"] * 60
    wake = next(step for step in job["steps"] if step.get("name") == "wake the simulator")
    assert test["timeout-minutes"] + wake["timeout-minutes"] + 20 <= job["timeout-minutes"]


def test_a_walk_cut_in_two_keeps_both_looks():
    # The walk is cut by launch into tests of their own (#150,
    # 2026-11-27), and each part is still walked in both looks: a test
    # for one look has its twin for the other, calling the same walk.
    text = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    calls = dict(re.findall(r"^    func (test\w+)\(\) \{\n\s+(\w+)\(look: \"(?:light|dark)\"\)", text, flags=re.MULTILINE))
    looks = {name: walk for name, walk in calls.items() if name.endswith(("InLight", "InDark"))}
    assert {"testAccountInLight", "testEveryScreenInLight", "testScanInLight"} <= set(looks), looks
    for name, walk in looks.items():
        twin = name.replace("InLight", "InDark") if name.endswith("InLight") else name.replace("InDark", "InLight")
        assert looks.get(twin) == walk, (name, twin, looks)
    for name, walk in looks.items():
        look = "light" if name.endswith("InLight") else "dark"
        assert f'    func {name}() {{\n        {walk}(look: "{look}")' in text, name


def test_the_simulator_is_woken_before_the_walk_and_that_is_not_counted():
    # Whatever runs first on a simulator that has just started pays for
    # its first minutes. The first walk failed three Mac runs in a row
    # with the app right, each time somewhere else (a launch of 118 s, a
    # question of 29 s, an app the simulator could not close), and the
    # second walk passed every time (2026-11-24). So the first thing to
    # run opens and closes the app and is no test: it asserts nothing,
    # its step cannot fail the job, and the walk runs the walk alone.
    job = workflow()["jobs"]["walk"]
    names = [step.get("name") for step in job["steps"]]
    assert names.index("build it") < names.index("wake the simulator") < names.index("walk through its share of the screens")
    wake = job["steps"][names.index("wake the simulator")]
    assert wake["continue-on-error"] is True and wake["run"].rstrip().endswith("exit 0")
    assert "-only-testing:BGUCatsUITests/WarmUpUITests" in wake["run"]
    assert "-resultBundlePath" not in wake["run"]
    walk = job["steps"][names.index("walk through its share of the screens")]
    # Its share of ScreensUITests, one -only-testing each (scripts/ios_walk.py).
    assert 'scripts/ios_walk.py share "$PART" "$PARTS"' in walk["run"] and '"${only[@]}"' in walk["run"]
    # The Macs' bash is 3.2: no mapfile, no readarray (exit 127, 2026-11-30).
    commands = "\n".join(
        line
        for job in workflow()["jobs"].values()
        for step in job["steps"]
        for line in step.get("run", "").splitlines()
        if not line.strip().startswith("#")
    )
    for newer in ("mapfile", "readarray", "declare -A"):
        assert newer not in commands, newer
    assert ios_walk.TARGET == "BGUCatsUITests/ScreensUITests"
    assert "continue-on-error" not in walk
    warm = (SWIFT / "BGUCatsUITests" / "WarmUpUITests.swift").read_text()
    assert "final class WarmUpUITests: XCTestCase" in warm
    assert len(re.findall(r"^    func test\w+\(\)", warm, flags=re.MULTILINE)) == 1
    assert "XCTAssert" not in warm.split("final class")[1] and "XCTFail" not in warm
    # It takes the road the walk takes: the same made-up world, no network,
    # and waits for the first screen, the camera (2026-12-08).
    assert '["-uiTesting", "-signedOut"]' in warm and '"scan.take"' in warm
    # Every class of UI tests is run by one step or the other.
    classes = sorted(
        name
        for file in (SWIFT / "BGUCatsUITests").glob("*.swift")
        for name in re.findall(r"final class (\w+): XCTestCase", file.read_text())
    )
    assert classes == ["ScreensUITests", "WarmUpUITests"]


def test_the_upload_to_testflight_is_the_swift_app():
    # The owner, 2026-11-23: the native app ships now, in the same
    # TestFlight app, and its screens arrive one by one.
    jobs = workflow()["jobs"]
    upload = jobs["testflight"]
    assert upload["needs"] == "swift" and upload["environment"] == "testflight"
    assert upload["if"] == "${{ !cancelled() && needs.swift.result == 'success' && (github.event_name == 'workflow_dispatch' || github.event_name == 'push') && github.ref == 'refs/heads/main' }}"
    text = yaml.safe_dump(upload)
    # Nothing of the packed app: no web/ copied in, no Capacitor.
    for packed in ("native_bundle", "cap sync", "npm ", "setup-node", "$PROJECT"):
        assert packed not in text, packed
    archive = next(step for step in upload["steps"] if step.get("name") == "archive")
    assert "scripts/ios_archive.py" in archive["run"]
    assert '--build "$GITHUB_RUN_NUMBER"' in archive["run"] and '--team "$TEAM_ID"' in archive["run"]
    assert "BGUCats.xcarchive" in archive["run"]
    export = next(step for step in upload["steps"] if "-exportArchive" in step.get("run", ""))
    assert '-archivePath "$RUNNER_TEMP/BGUCats.xcarchive"' in export["run"]


def test_every_pull_request_archives_the_app_as_the_upload_will():
    jobs = workflow()["jobs"]
    # Before an upload too: the upload needs this job, so its `if` lets
    # every run but a pull request's through, and a pull request's unless
    # it changed only words.
    assert jobs["swift"]["if"].startswith("${{ !cancelled() && (github.event_name != 'pull_request' || ")
    check = next(step for step in jobs["swift"]["steps"] if step.get("name") == "archive it as the upload will")
    assert "scripts/ios_archive.py" in check["run"] and "if" not in check
    assert "scripts/ios_archive.py" in workflow()[True]["pull_request"]["paths"]
    # The packed app is checked on a pull request and uploaded by nothing.
    assert "github.event_name == 'pull_request'" in jobs["simulator"]["if"]
    assert "native/swift" not in yaml.safe_dump(jobs["simulator"])


def test_three_macs_walk_every_test_once_and_twins_apart():
    # One Mac walked every test one after another for 67 minutes
    # (2026-11-30); three walk a third each. Every test is walked, by one
    # Mac only, and a walk's twins (in light, in dark) are on different
    # Macs, so no Mac gets both halves of the longest walk.
    names = ios_walk.tests((SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text())
    shares = [ios_walk.share(names, part, 3) for part in (1, 2, 3)]
    walked = [name for share in shares for name in share]
    assert sorted(walked) == names and len(set(walked)) == len(walked)
    assert all(shares), shares
    for share in shares:
        looks = [name[: -len("InLight")] for name in share if name.endswith("InLight")]
        assert not any(f"{base}InDark" in share for base in looks), share
    # As the workflow asks for it: one -only-testing a line.
    out = io.StringIO()
    assert ios_walk.main(["", "share", "2", "3"], out=out) == 0
    assert out.getvalue().splitlines() == [f"-only-testing:BGUCatsUITests/ScreensUITests/{n}" for n in shares[1]]
    # A share with nothing in it is refused: no -only-testing would walk all.
    assert ios_walk.share(["a"], 2, 3) == []
    with pytest.raises(ValueError):
        ios_walk.share(names, 4, 3)


def test_a_change_of_words_alone_walks_nothing():
    # A README's change took a whole walk on 2026-11-30 (#184).
    changed = ios_walk.code_changed
    assert not changed(["native/swift/README.md\n"])
    assert not changed(["native/swift/README.md", "docs/notes.md", "web/app.js"])
    assert changed(["native/swift/README.md", "native/swift/BGUCats/FeedView.swift"])
    assert changed([".github/workflows/ios.yml"]) and changed(["scripts/ios_walk.py"])
    assert changed(["native/swift/BGUCats.xcodeproj/project.pbxproj"])
    # The script's paths are the workflow's own.
    assert list(ios_walk.PATHS) == workflow()[True]["pull_request"]["paths"]
    # A job that could not tell is not "words alone": the Macs run unless
    # it said "false".
    jobs = workflow()["jobs"]
    for name in ("swift", "walk", "simulator"):
        assert jobs[name]["needs"] == "changes", name
        assert jobs[name]["if"].startswith("${{ !cancelled() && "), name
        assert "needs.changes.outputs.code != 'false'" in jobs[name]["if"], name
    step = next(s for s in jobs["changes"]["steps"] if s.get("id") == "files")
    assert "scripts/ios_walk.py changes" in step["run"] and "per_page=100&page=$page" in step["run"]
    out = io.StringIO()
    assert ios_walk.main(["", "changes"], stdin=io.StringIO("native/swift/README.md\n"), out=out) == 0
    assert out.getvalue() == "false\n"


def test_the_packed_apps_check_waits_for_the_page_not_for_a_clock():
    # It slept thirty seconds and then looked; a slow runner made a late
    # start read as a crash (2026-11-23).
    look = next(step for step in workflow()["jobs"]["simulator"]["steps"] if step.get("name") == "start it and look")
    run = look["run"]
    assert "sleep 30" not in run
    wait = run.split("console=$!")[1].split("simctl io")[0]
    assert 'grep -q "WebView loaded" build/ios/app.log' in wait and "for _ in $(seq 1 90)" in wait
    # The look comes after the wait, and still fails a page that never loaded.
    assert run.index("for _ in $(seq 1 90)") < run.index("screenshot build/ios/launch.png")
    assert "The web view never finished loading the page." in run


# ------------------------------------------------------------ the archive


def test_both_jobs_run_one_archive_line_unsigned_for_a_real_iphone():
    line = ios_archive.command("out.xcarchive", 41)
    assert line[:2] == ["xcodebuild", "archive"]
    assert line[line.index("-project") + 1] == "native/swift/BGUCats.xcodeproj"
    assert line[line.index("-scheme") + 1] == "BGUCats"
    assert line[line.index("-configuration") + 1] == "Release"
    assert line[line.index("-destination") + 1] == "generic/platform=iOS"
    assert "CURRENT_PROJECT_VERSION=41" in line and "CODE_SIGNING_ALLOWED=NO" in line
    assert not any(part.startswith("DEVELOPMENT_TEAM") for part in line)
    assert ios_archive.command("out.xcarchive", 41, team="ABCDE12345")[-1] == "DEVELOPMENT_TEAM=ABCDE12345"
    assert (REPO / ios_archive.PROJECT).is_dir()


def built_app(tmp_path, **changes):
    """An app folder as Xcode leaves one, from this repository's own files."""
    app = tmp_path / "BGUCats.app"
    app.mkdir(parents=True)
    info = {
        "CFBundleIdentifier": "org.arip.bgucats",
        "CFBundleVersion": "41",
        "CFBundleShortVersionString": "0.2.0",
        "MinimumOSVersion": "26.0",
        "ITSAppUsesNonExemptEncryption": False,
        "CFBundleIcons": {"CFBundlePrimaryIcon": {"CFBundleIconName": "AppIcon"}},
        "NSCameraUsageDescription": "The camera takes the photos.",
        "NSLocationWhenInUseUsageDescription": "A photo carries where it was taken.",
    }
    info.update(changes)
    (app / "Info.plist").write_bytes(plistlib.dumps({k: v for k, v in info.items() if v is not None}))
    (app / "Assets.car").write_bytes(b"car")
    (app / "PrivacyInfo.xcprivacy").write_bytes((SWIFT / "BGUCats" / "PrivacyInfo.xcprivacy").read_bytes())
    return app


def test_a_whole_app_passes_the_look_inside_the_archive(tmp_path):
    assert ios_archive.faults(built_app(tmp_path), 41) == []


def test_the_look_inside_the_archive_names_what_is_wrong(tmp_path):
    def said(**changes):
        folder = tmp_path / str(len(list(tmp_path.iterdir())))
        folder.mkdir()
        return " ".join(ios_archive.faults(built_app(folder, **changes), 41))

    assert "CFBundleIdentifier is 'org.example.other'" in said(CFBundleIdentifier="org.example.other")
    assert "CFBundleVersion is '1', not '41'" in said(CFBundleVersion="1")
    assert "MinimumOSVersion" in said(MinimumOSVersion="18.0")
    assert "ITSAppUsesNonExemptEncryption" in said(ITSAppUsesNonExemptEncryption=None)
    assert "names no icon" in said(CFBundleIcons=None)
    assert "no NSCameraUsageDescription" in said(NSCameraUsageDescription=None)
    assert "no NSLocationWhenInUseUsageDescription" in said(NSLocationWhenInUseUsageDescription="  ")

    app = built_app(tmp_path / "bare")
    (app / "PrivacyInfo.xcprivacy").unlink()
    (app / "Assets.car").unlink()
    wrong = " ".join(ios_archive.faults(app, 41))
    assert "No PrivacyInfo.xcprivacy" in wrong and "No Assets.car" in wrong
    assert "holds no app" in ios_archive.faults(tmp_path / "nothing.app", 41)[0]


def test_the_privacy_manifest_gives_a_reason_for_what_the_app_reads():
    # The trail is kept in UserDefaults, which Apple wants a reason for.
    assert "UserDefaults.standard" in (SWIFT / "BGUCats" / "Trail.swift").read_text()
    privacy = plistlib.loads((SWIFT / "BGUCats" / "PrivacyInfo.xcprivacy").read_bytes())
    assert privacy["NSPrivacyTracking"] is False and privacy["NSPrivacyTrackingDomains"] == []
    reasons = {api["NSPrivacyAccessedAPIType"]: api["NSPrivacyAccessedAPITypeReasons"] for api in privacy["NSPrivacyAccessedAPITypes"]}
    assert reasons == {ios_archive.USER_DEFAULTS: ["CA92.1"]}


def sources():
    return {path.name: path.read_text() for path in (SWIFT / "BGUCats").glob("*.swift")}


def test_the_privacy_manifest_says_what_this_app_sends_off_the_phone():
    # Apple's names for the kinds in docs/privacy-data.md (the output of
    # scripts/privacy_table.py). The manifest lists what this app can send
    # today; a kind joins it with the screen that first sends it.
    apple = {
        privacy_table.EMAIL: "EmailAddress",
        privacy_table.NAME: "Name",
        privacy_table.USER_ID: "UserID",
        privacy_table.CONTENT: "OtherUserContent",
        privacy_table.USAGE: "OtherUsageData",
        privacy_table.DIAGNOSTICS: "OtherDiagnosticData",
        privacy_table.PHOTOS: "PhotosorVideos",
        privacy_table.LOCATION: "PreciseLocation",
        privacy_table.CONTACTS: "Contacts",
        privacy_table.DEVICE_ID: "DeviceID",
    }
    assert set(apple) == set(privacy_table.KINDS)
    privacy = plistlib.loads((SWIFT / "BGUCats" / "PrivacyInfo.xcprivacy").read_bytes())
    declared = {}
    for kind in privacy["NSPrivacyCollectedDataTypes"]:
        # Every kind: tied to the account, for the app to work, never to track.
        assert kind["NSPrivacyCollectedDataTypeLinked"] is True
        assert kind["NSPrivacyCollectedDataTypeTracking"] is False
        assert kind["NSPrivacyCollectedDataTypePurposes"] == ["NSPrivacyCollectedDataTypePurposeAppFunctionality"]
        declared[kind["NSPrivacyCollectedDataType"].removeprefix("NSPrivacyCollectedDataType")] = kind

    code = "".join(sources().values())
    # It signs in and reads the feed: an account, a like, and the servers'
    # logs and counters that follow from any call.
    expected = {"EmailAddress", "Name", "UserID", "OtherUserContent", "OtherUsageData", "OtherDiagnosticData"}
    # What later screens bring. Each of these words in the code without its
    # kind in the manifest fails here, in the pull request that adds it.
    if re.search(r"CLLocation|CoreLocation", code):
        expected.add("PreciseLocation")
    if re.search(r"PhotosPicker|PHPicker|UIImagePickerController|AVCapture", code):
        expected.add("PhotosorVideos")
    if "/friends" in code or "/blocks" in code:
        expected.add("Contacts")
    if "registerForRemoteNotifications" in code:
        expected.add("DeviceID")
    assert set(declared) == expected
    assert set(declared) <= set(apple.values())


# ------------------------------------------------- signing in and the API


def test_the_app_belongs_to_the_deployment_the_builds_are_for():
    site = sources()["Site.swift"]
    assert f'URL(string: "{workflow()["env"]["SITE"]}")!' in site
    # Cognito answers the sign-in at the bundle id as a scheme, and the
    # user pool's client lists exactly that address.
    assert f'static let scheme = "{ios_archive.BUNDLE_ID}"' in site
    redirect = re.search(r'native_app_redirect = "([^"]+)"', (REPO / "infra" / "main" / "api.tf").read_text())[1]
    assert f'static let redirect = "{redirect}"' in site and redirect == f"{ios_archive.BUNDLE_ID}://signin"
    assert "local.native_app_redirect" in (REPO / "infra" / "main" / "cognito.tf").read_text()


def test_signing_in_is_the_web_apps_in_the_systems_own_sheet():
    auth = sources()["Auth.swift"]
    # Authorization code with PKCE, straight to Google, the account chooser
    # every time: web/lib/auth.js, line for line.
    web = (REPO / "web" / "lib" / "auth.js").read_text()
    for name, value in (
        ("response_type", "code"),
        ("scope", "openid email profile"),
        ("code_challenge_method", "S256"),
        ("identity_provider", "Google"),
        ("prompt", "select_account"),
    ):
        assert f'URLQueryItem(name: "{name}", value: "{value}")' in auth, name
        assert f'{name}: "{value}"' in web, name
    assert "/oauth2/authorize" in auth and "/oauth2/token" in auth
    # Google refuses a sign-in inside an app's own web view.
    code = "".join(sources().values())
    assert "webAuthenticationSession.authenticate(using: url, callbackURLScheme: Site.scheme)" in code
    assert "WKWebView" not in code and "SFSafariViewController" not in code
    # The tokens are in the keychain, on this phone only; nowhere else.
    assert "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in auth
    assert not re.search(r"defaults\.set\([^)]*[Tt]oken", code)


def test_a_sign_in_that_ends_puts_the_sign_in_screen_up():
    # Found in review: the server refused the token, the tokens were
    # dropped, and the tabs stayed up over calls that could only fail.
    code = sources()
    backend = code["Backend.swift"].split("final class StandInBackend")[0]
    assert 'auth.ended("the API answered 401")' in backend and "auth.signOut()" not in backend
    assert "world.gate.onEnded = { [weak self] in" in code["Session.swift"]
    assert 'phase = .signedOut(note: "Your sign-in ended. Sign in again.")' in code["Session.swift"]
    # Only Cognito refusing the grant itself ends a sign-in. A 429 or a 5xx
    # from it, or no connection, keeps the sign-in and sends no stale token.
    auth = code["Auth.swift"]
    assert "status == 400 || status == 401" in auth
    renew = auth.split("func pass() async -> Pass")[1].split("private func exchange")[0]
    assert renew.count("return .notNow") == 2 and renew.count("ended(") == 2
    assert "tokens.idToken)" in renew and renew.count("tokens.idToken") == 1  # only while it is still good
    # The feed leaves it to the session to say: no alert over the sign-in screen.
    # Reading the feed, a like, accepting the terms before one, and deleting a post.
    assert code["FeedView.swift"].count("if FeedModel.signInEnded(error) { return }") == 4
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    assert 'ending.launchArguments = ["-uiTesting", "-look", look, "-signInEnds"]' in tests
    assert 'keep(ending, "sign-in-ended-\\(look)")' in tests


def test_a_ui_test_reads_no_network_and_keeps_nothing():
    code = sources()
    stand_in = code["BGUCatsApp.swift"].split("static func standIn")[1]
    for made_up in ("MemoryStore()", "StandInGate(", "StandInBackend(", "DrawnPhotos()", "StandInModel(", "NoModel()"):
        assert made_up in stand_in, made_up
    for real in ("KeychainVault", "LiveBackend", "NetPhotos", "Auth(", "SiteModel"):
        assert real not in stand_in, real
    # The network is reached from five places, each behind a protocol the
    # stand-in world replaces (the model's files: `ModelSource`; the
    # photos' bytes: `BackgroundUploads`, reached from the live backend
    # alone). The app's delegate only names iOS's call that wakes it.
    reaching = {
        name
        for name, text in code.items()
        if "URLSession" in text.replace("handleEventsForBackgroundURLSession", "")
    }
    assert reaching == {
        "Auth.swift",
        "Backend.swift",
        "Photos.swift",
        "Model.swift",
        "Uploads.swift",
    }
    live, stand_in_backend = code["Backend.swift"].split("final class StandInBackend")
    assert "BackgroundUploads.shared.send(" in live and "BackgroundUploads" not in stand_in_backend
    assert 'arguments.contains("-signedOut")' in code["BGUCatsApp.swift"]


def test_the_trail_says_what_happened_and_never_who():
    # A line of the trail is copied by its owner to whoever is fixing the
    # app: no name, no address, no token, nothing anyone wrote.
    # "trail?.mark(" too: ARKit's camera marks a trail it may not have yet.
    marks = re.findall(r"trail\??\.mark\((.*)\)\s*$", "\n".join(sources().values()), re.MULTILINE)
    assert len(marks) > 15
    assert any(mark.startswith('"ar: ') for mark in marks)
    for mark in marks:
        # What a line takes from the running app is what it interpolates.
        for taken in re.findall(r"\\\((.*?)\)", mark):
            for who in ("displayName", "username", "email", "userId", "oken", "text", "url", "path", "callback", "message"):
                assert who not in taken, mark
    # A call is named by its kind, never by its address, which carries ids.
    backend = sources()["Backend.swift"]
    assert 'trail.mark("api: \\(name) \\(status) in' in backend


def test_the_first_frame_is_the_camera_with_no_loading_screen():
    """The owner, 2026-12-08: "I want the camera open when the application
    opens ... no loading screen, the camera opens instantly." The root
    draws the home, and the home draws the camera whatever the account
    says: nothing on the way to it waits for the network or spins."""
    code = sources()
    root = code["RootView.swift"]
    body = root.split("struct RootView: View {")[1].split("\n}\n")[0]
    assert "HomeView(world: world, session: session, camera: camera)" in body
    for waiting in ("StartingView", "ProgressView", "session.phase", "session.load()", ".task"):
        assert waiting not in body, waiting
    home = code["Home.swift"]
    view = home.split("struct HomeView: View {")[1]
    drawn = view.split("var body: some View {")[1].split("\n    }\n")[0]
    # The camera is in the body unconditionally, last in the stack, so on
    # top: a child of the ZStack itself (its indentation), never inside an
    # `if` or a switch on the account.
    assert "ZStack {\n" in drawn
    assert "\n            ScanView(world: world, session: session, camera: camera, home: home)\n" in drawn
    assert drawn.index("ScanView(") > drawn.index("tabs\n") and drawn.index("ScanView(") > drawn.index("collection\n")
    assert "switch" not in drawn and "ProgressView" not in drawn and "StartingView" not in drawn
    # The one fallback: the tabs asked for while the account is read with
    # none kept. Never on the way to the camera.
    tabs = view.split("@ViewBuilder private var tabs: some View {")[1].split("\n    }\n")[0]
    assert "case .starting where screen == .tabs:\n            StartingView {" in tabs
    assert view.count("StartingView") == 1
    # The camera is made and started with the app, before anything is drawn,
    # and nothing else is read there: no account, no keychain, no network.
    app = code["BGUCatsApp.swift"]
    made = app.split("init() {")[1].split("\n    }\n")[0]
    assert made.index("let camera = CameraModel()") < made.index("camera.start()") < made.index("_session = StateObject(")
    for heavy in ("load(", "open()", "prepare(", "readAhead(", "signedIn", "account", "Data(contentsOf"):
        assert heavy not in made, heavy
    assert "RootView(world: world, session: session, camera: camera)" in app
    # Its session starts off the main thread, as it always did.
    rig = code["Camera.swift"].split("final class CameraRig")[1]
    start = rig.split("func start(front: Bool, _ done:")[1].split("\n    }\n")[0]
    assert "queue.async {" in start and "self.session.startRunning()" in start
    # A call gives up, so "Loading" ends; and a start that failed offers
    # the way on, App info and the way out, and the camera, which needs
    # none of it.
    assert "request.timeoutInterval = 20" in code["Backend.swift"]
    failed = root.split("struct FailedView")[1].split("struct ")[0]
    assert '"Try again"' in failed and "AppInfoView(world: world)" in failed and '"Sign out"' in failed
    assert "HomeCameraButton(action: camera)" in failed
    for state in ("case .signedIn(let me) where live || screen == .tabs:", "case .failed(let why):"):
        assert state in tabs, state
    # The walk opens on the camera too, pictures it, and reaches the tabs
    # by its circle; a launch that wants the tabs goes the same way.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    walk = tests.split("private func walk(look: String) {")[1].split("\n    }\n")[0]
    assert walk.index('find(app, "scan.take").waitForExistence(timeout: patience)') < walk.index('keep(app, "camera-home-\\(look)")')
    assert walk.index('keep(app, "camera-home-\\(look)")') < walk.index("toTabs(app)") < walk.index("XCTAssertTrue(atFeed(app)")
    to_tabs = tests.split("private func toTabs(_ app: XCUIApplication) {")[1].split("\n    }\n")[0]
    assert 'app.buttons["home.tabs"].firstMatch.tap()' in to_tabs
    assert "toTabs(app)" in tests.split("private func tabButton(")[1].split("\n    }\n")[0]


def test_the_account_kept_on_the_phone_is_shown_at_once_and_read_again():
    # The web app "opens with the account it last read on this phone"
    # (CLAUDE.md, "A launch is never a blank screen"); so does this one,
    # and reads GET /me again behind the camera.
    code = sources()
    session = code["Session.swift"]
    begin = session.split("func begin() -> Bool {")[1].split("\n    }\n")[0]
    assert begin.index("guard world.gate.signedIn else {") < begin.index("world.account.read()")
    assert "if case .starting = phase, let kept = world.account.read() {\n            phase = .signedIn(kept)" in begin
    home = code["Home.swift"]
    start = home.split("private func start() async {")[1].split("\n    }\n")[0]
    # Shown first, then read again while the camera starts: not awaited
    # before the camera is live, nor before what loads behind it.
    assert start.index("session.begin()") < start.index("async let account: Void = readAccount(signedIn)")
    assert start.index("async let account") < start.index("await cameraLive()") < start.index("behind()") < start.index("await account")
    assert "await session.load()" in home.split("private func readAccount(")[1].split("\n    }\n")[0]
    # Kept whenever it is shown, forgotten once nobody is signed in, so a
    # launch with no tokens never shows anyone's.
    assert "@Published private(set) var phase: Phase = .starting {\n        didSet {\n            remember()" in session
    remember = session.split("private func remember() {")[1].split("\n    }\n")[0]
    assert "case .signedIn(let me):\n            world.account.keep(me)" in remember
    assert "case .signedOut:\n            world.account.drop()" in remember
    # No signal, or a server's bad moment, leaves the kept account up;
    # a refused sign-in, a deleted or a banned account end as they did.
    load = session.split("func load() async -> Bool {")[1].split("\n    private func remember")[0]
    assert "} else if case .signedIn = phase, error.status == 0 || error.status >= 500 {" in load
    assert load.index("if error.status == 401 {") < load.index("error.status == 0 || error.status >= 500")
    for end in ('phase = .signedOut(note: "Your sign-in ended. Sign in again.")', "phase = .signedOut(note: Session.deletedNote)", "world.gate.signOut()"):
        assert end in load, end
    # What the screens draw, in UserDefaults (declared in the privacy
    # manifest), never a token: those stay in the keychain.
    kept = session.split("final class KeptAccount: AccountStore {")[1].split("\n}\n")[0]
    assert 'static let key = "bgucats.account"' in kept
    assert "JSONEncoder().encode(me)" in kept and "defaults.set(data, forKey: KeptAccount.key)" in kept
    assert "try? JSONDecoder().decode(Me.self, from: data)" in kept
    assert "oken" not in swift_code(kept) and "Tokens" not in swift_code(kept)
    assert "struct Me: Equatable, Codable {" in code["Models.swift"]
    me = code["Models.swift"].split("struct Me: Equatable, Codable {")[1].split("\n}\n")[0]
    assert "oken" not in me
    # The real phone's is UserDefaults; a UI test's keeps nothing.
    app = code["BGUCatsApp.swift"]
    assert "account: KeptAccount()," in app.split("static func current")[1].split("static func standIn")[0]
    assert "account: MemoryAccount()," in app.split("static func standIn")[1]


def test_a_pull_to_refresh_reads_anew_and_an_admins_phone_teaches_once_known():
    # The reviewer, #262: the start's read-ahead answered every read for two
    # minutes, a pull to refresh included; and the model, started before
    # the account was read, learned as a member's phone and then waited
    # five minutes before an admin's could teach.
    code = sources()
    backend = code["Backend.swift"]
    assert "func forgetReadAhead()" in backend.split("protocol Backend {")[1].split("\n}\n")[0]
    live = backend.split("final class LiveBackend")[1].split("final class StandInBackend")[0]
    forget = live.split("func forgetReadAhead() {")[1].split("\n    }\n")[0]
    assert "aheadCats.forget()" in forget and "aheadMet.forget()" in forget
    gallery = code["CatsView.swift"].split(".refreshable {")[1].split("\n            }\n")[0]
    assert gallery.index("world.backend.forgetReadAhead()") < gallery.index("await model.refresh()")
    recognizer = code["Recognizer.swift"]
    learn = recognizer.split("private func learn(admin: Bool) {")[1].split("\n    }\n")[0]
    assert "let teachDue = admin && (taughtAt.map" in learn and "guard readDue || teachDue else { return }" in learn
    assert learn.index("await teach(engine)") < learn.index("taughtAt = Date()")
    home = code["Home.swift"]
    known = home.split(".onChange(of: session.me?.isAdmin == true) { _, admin in")[1].split("\n        }\n")[0]
    assert "if admin && live {" in known and "world.recognizer.prepare(admin: true)" in known
    # An admin's ask that comes while the model still loads or reads is kept
    # and acted on when that ends, never dropped (the reviewer, #263).
    prepare = recognizer.split("func prepare(admin: Bool, anyway: Bool = false) {")[1].split("\n    }\n")[0]
    assert prepare.index("if admin {\n            adminAsked = true") < prepare.index("if loading == nil {")
    assert "self.learn(admin: self.adminAsked)" in prepare and "learn(admin: adminAsked)" in prepare
    assert "learn(admin: admin)" not in prepare
    assert learn.index("learning = nil") < learn.index("if adminAsked && !teachDue {\n                learn(admin: true)")


def test_what_loads_behind_the_camera_waits_for_it_and_never_for_the_account():
    # The owner: "while people interact with the cat on the camera,
    # everything else loads in the background". Once the camera is live,
    # with the tokens kept on the phone: the upload queue, the model and its
    # shared vectors, the cats and the collection; the tabs, and the feed's
    # first page with them. Again after a sign-in.
    code = sources()
    home = code["Home.swift"]
    start = home.split("private func start() async {")[1].split("\n    }\n")[0]
    assert start.index("await cameraLive()") < start.index("live = true") < start.index("behind()")
    assert "if session.signedIn {\n            behind()" in start
    behind = home.split("private func behind() {")[1].split("\n    }\n")[0]
    for step in ("world.outbox.open()", "world.recognizer.prepare(admin: session.me?.isAdmin == true)", "world.backend.readAhead()"):
        assert step in behind, step
    assert "await" not in behind and "session.load" not in behind
    signed = home.split("private func signedInChanged(_ now: Bool) {")[1].split("\n    }\n")[0]
    assert "if live {\n                behind()" in signed
    # The model starts detached, at utility priority, never in a tap.
    prepare = code["Recognizer.swift"].split("func prepare(admin: Bool, anyway: Bool = false)")[1].split("\n    func ")[0]
    assert "Task.detached(priority: .utility)" in prepare
    # The cats and the collection read ahead, at utility priority, for the
    # screens that ask a moment later; any write forgets them.
    backend = code["Backend.swift"]
    ahead = backend.split("final class ReadAhead<Value: Sendable>")[1].split("\n}\n")[0]
    assert "Task(priority: .utility)" in ahead and "try? await kept.value" in ahead
    live = backend.split("final class LiveBackend: Backend {")[1].split("final class StandInBackend")[0]
    reads = live.split("func readAhead() {")[1].split("\n    }\n")[0]
    assert 'call("GET", "/cats", as: "cats")' in reads and 'call("GET", "/me/cats", as: "my cats")' in reads
    for name, ahead_of in (("catList", "aheadCats"), ("meCats", "aheadMet")):
        body = live.split(f"func {name}() async throws")[1].split("\n    }\n")[0]
        assert f"if let read = await {ahead_of}.take() {{" in body, name
    exchange = live.split("private func exchange(")[1].split("let token: String")[0]
    assert 'if method != "GET" {' in exchange and "aheadCats.forget()" in exchange and "aheadMet.forget()" in exchange
    assert "func readAhead()" in backend.split("protocol Backend {")[1].split("\n}\n")[0]
    # The camera's cats wait for it to be live and for someone signed in.
    scan = code["ScanView.swift"]
    assert ".task(id: home?.ready ?? true) {" in scan
    assert "ready: live && session.signedIn," in home
    # The queue is opened there and only there; the home's camera brings a
    # scan left half done back once the queue is read and it is on screen.
    assert "world.outbox.open()" not in code["RootView.swift"]
    assert "@Published private(set) var isOpen = false" in code["Outbox.swift"]
    opened = code["Outbox.swift"].split("    func open() {")[1].split("\n    }\n")[0]
    assert opened.index("openFlow()") < opened.index("isOpen = true")
    assert ".onChange(of: outbox.isOpen && scenePhase == .active) { _, now in" in scan
    # The tabs, made once the camera is live: the feed reads itself then.
    tabs = home.split("@ViewBuilder private var tabs: some View {")[1].split("\n    }\n")[0]
    assert "TabsView(world: world, session: session, me: me) {" in tabs


def test_signed_out_the_camera_opens_and_sign_in_is_asked_for_a_cat():
    # Signed out, or a first launch: the camera all the same. A friendly
    # sheet asks for the sign-in when something needs the account, "Sign in
    # to collect this cat" when a cat is about to be collected, and what was
    # asked goes on after it.
    code = sources()
    scan, home, sign = code["ScanView.swift"], code["Home.swift"], code["SignInView.swift"]
    assert 'case .collect: "Sign in to collect this cat"' in sign
    ready = scan.split("private func ready() {")[1].split("\n    }\n")[0]
    gate = "if let home, !session.signedIn {\n            home.signIn(.collect) {\n                ready()\n            }\n            return\n        }"
    assert gate in ready
    # Before anything is kept or sent: the draft, the model's look.
    assert ready.index(gate) < ready.index("outbox.keepDraft(shots)") < ready.index("stage = .which")
    opened = scan.split("private func openLive() {")[1].split("\n    }\n")[0]
    assert opened.index("home.signIn(.collect) {\n                openLive()") < opened.index("live.take()")
    unsure = scan.split("private func sendUnsure() async {")[1].split("\n    }\n")[0]
    assert unsure.index("home.signIn(.send)") < unsure.index("await commit {")
    # The tabs and the collection need the account: asked first.
    go = home.split("private func go(_ next: HomeScreen) {")[1].split("\n    }\n")[0]
    assert "if next != .camera && !session.signedIn {\n            signIn(next == .collection ? .collection : .app) {\n                go(next)" in go
    # The sheet: Google through iOS's own sign-in sheet, as before; it goes
    # once someone is signed in, and what was asked goes on once it is gone.
    assert "webAuthenticationSession.authenticate(using: url, callbackURLScheme: Site.scheme)" in sign
    assert '.accessibilityIdentifier("sign-in.google")' in sign and 'NavigationLink("App info")' in sign
    assert '.sheet(item: $asking, onDismiss: { signInClosed() }) { ask in\n            SignInView(world: world, session: session, ask: ask)' in home
    closed = home.split("private func signInClosed() {")[1].split("\n    }\n")[0]
    assert "if session.signedIn {\n            then?()" in closed
    # An ended, refused or deleted sign-in brings the camera back with the
    # sheet saying why: the session's note, as the screen said it before.
    ended = home.split("private func ended(_ note: String?) {")[1].split("\n    }\n")[0]
    assert "go(.camera)" in ended and "asking = .again" in ended
    assert "if let note = session.note {" in sign and '.accessibilityIdentifier("sign-in.note")' in sign
    # The tokens go as before: the session's refusals are unchanged.
    session = code["Session.swift"]
    assert 'phase = .signedOut(note: "\\(refused.reason) Sign in with a different Google account.")' in session
    # Signed in or not is the phase, read once at the start, not the
    # keychain at every look.
    assert "var signedIn: Bool {\n        if case .signedOut = phase {" in session
    # The walk: signed out, the camera, and no sheet until the tabs are
    # asked for; then the sheet, with App info.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    account = tests.split("private func account(look: String) {")[1].split("signedOut.terminate()")[0]
    assert account.index('find(signedOut, "scan.take").waitForExistence(timeout: patience)') < account.index("XCTAssertFalse(google.exists")
    assert account.index('keep(signedOut, "camera-signed-out-\\(look)")') < account.index('signedOut.buttons["home.tabs"].firstMatch.tap()')
    assert account.index('signedOut.buttons["home.tabs"].firstMatch.tap()') < account.index('keep(signedOut, "sign-in-\\(look)")')


def test_the_trail_says_how_long_the_start_took():
    # Kinds and milliseconds only, counted from the app's start by the
    # world's clock (a UI test's stands still): never `systemUptime`, which
    # the privacy manifest gives Apple no reason for.
    code = sources()
    home = code["Home.swift"]
    for line in (
        'world.trail.mark("start: camera live in \\(world.sinceLaunch) ms")',
        'world.trail.mark("start: account read in \\(world.sinceLaunch) ms")',
        'world.trail.mark("start: model ready in \\(world.sinceLaunch) ms")',
        'world.trail.mark("start: ready")',
    ):
        assert line in home, line
    live = home.split("private func cameraLive() async {")[1].split("\n    }\n")[0]
    assert "for await state in camera.$state.values where state != .starting {" in live
    model = home.split("private func modelReady() async {")[1].split("\n    }\n")[0]
    assert "world.recognizer.$phase.values where phase == .ready" in model
    app = code["BGUCatsApp.swift"]
    assert "max(0, Int((now().timeIntervalSince(launched) * 1000).rounded()))" in app
    assert "let launched = Date()" in app.split("static func current")[1].split("static func standIn")[0]
    assert "launched: start" in app.split("static func standIn")[1]
    for name, text in code.items():
        assert "systemUptime" not in text, name


def test_the_camera_is_home_and_the_rest_is_a_tap_away():
    # Two circles on the camera: the tabs (Feed, Help needed, Social,
    # Profile) and the collection; from the tabs, Scan brings the camera
    # back. One screen of three layers, never rebuilt: hidden, the camera
    # stops, its live recognition and automatic photos with it.
    code = sources()
    scan, home = code["ScanView.swift"], code["Home.swift"]
    circles = scan.split("if let home, !alone {")[1].split("Spacer()")[0]
    assert 'id: "home.tabs") {\n                        stopRecording()\n                        home.go(.tabs)' in circles
    assert 'id: "home.collection") {\n                        stopRecording()\n                        home.go(.collection)' in circles
    # Close only when there is something to close; never an empty screen.
    assert "} else if home == nil || alone || !shots.isEmpty {" in scan
    close = scan.split("private func close() {")[1].split("\n    }\n")[0]
    assert "if home != nil {\n            fresh()\n        } else {\n            dismiss()" in close
    fresh = scan.split("private func fresh() {")[1].split("\n    }\n")[0]
    assert "stage = .camera" in fresh and "auto.fresh()" in fresh
    # The collection: the gallery on "Collected", the camera its way back.
    collection = home.split("private var collection: some View {")[1].split("\n    }\n")[0]
    assert "CatsView(world: world, session: session, embedded: true, showing: .collected)" in collection
    assert "HomeCameraButton {\n                            go(.camera)" in collection
    assert "_showing = State(initialValue: showing)" in code["CatsView.swift"]
    # Hidden, the camera is off the screen: its session and the place stop,
    # and what runs only on the screen stops as when the app leaves it.
    assert ".environment(\\.scenePhase, screen == .camera ? scenePhase : .background)" in home
    off = home.split("private func cameraOff() {")[1].split("\n    }\n")[0]
    assert "camera.stop()" in off and "world.places.stop()" in off
    on = home.split("private func cameraOn() {")[1].split("\n    }\n")[0]
    assert "camera.start()" in on and "world.places.start()" in on and "world.recognizer.prepare(" in on
    # Hidden layers take no touch and are not read out.
    for layer in ("screen == .tabs", "screen == .camera"):
        assert f".allowsHitTesting({layer})" in home, layer
    # The tabs' Scan brings the camera back.
    assert "TabsView(world: world, session: session, me: me) {\n                go(.camera)" in home
    # One dialog for the terms over the three; a cover over the tabs keeps its own.
    assert ".termsDialog(session)" in home.split("var body: some View {")[2].split("\n    }\n")[0]
    tabs = code["RootView.swift"].split("struct TabsView")[1]
    assert tabs.count(".termsDialog(session)") == 1


def test_a_posts_menu_deletes_ones_own_and_reports_anyone_elses():
    code = sources()
    feed = code["FeedView.swift"]
    menu = feed.split("private var menu: some View")[1].split("/// ")[0]
    assert "if post.mine {" in menu and '"Delete post"' in menu and '"Report"' in menu
    assert 'accessibilityIdentifier("menu.\\(post.id)")' in menu
    # Delete asks first, with the system's own alert.
    assert '.alert("Delete this post?", isPresented: deleteAsked, presenting: model.toDelete)' in feed
    # The routes of docs/app-plan/04-api.md, word for word.
    live = code["Backend.swift"].split("final class StandInBackend")[0]
    assert 'call("DELETE", "/posts/\\(Auth.encode(postId))", as: "delete post")' in live
    assert 'call("POST", "/reports", body: body, as: "report")' in live
    for key in ("reportId", "targetType", "targetId", "reason"):
        assert f'"{key}": report.' in live, key
    assert 'body["note"] = note' in live
    # Neither asks for the terms: the API needs them for neither.
    report = code["ReportView.swift"]
    assert "termsRequired" not in report and "termsRequired" not in feed
    # A report's id is made once, when the sheet opens, so a retry is the
    # same report.
    assert "@State private var reportId = Ulid.make()" in report
    assert report.count("Ulid.make(") == 1


def test_a_deleted_post_leaves_every_list_and_the_server_is_always_asked():
    """The owner on build 134 (2026-12-02): "I can't delete some posts that
    I did." Only the list a post was deleted in let it go; Feed, which never
    reads itself again unasked, kept it."""
    feed = sources()["FeedView.swift"]
    delete = feed.split("func delete(_ post: Post) async {")[1].split("\n    }\n")[0]
    # Asked whether or not the card is still in this list.
    assert "guard let index = place(of: post.id) else { return }" not in delete
    assert "try await world.backend.deletePost(postId: post.id)" in delete
    # Told to every list once the server took it.
    told = delete.split("try await world.backend.deletePost(postId: post.id)")[1].split("} catch {")[0]
    assert "Posts.post(deleted: post.id)" in told
    actions = feed.split("struct PostActions: ViewModifier {")[1].split("private var noteShown")[0]
    assert ".onReceive(NotificationCenter.default.publisher(for: Posts.deleted))" in actions
    assert "model.forget(postId)" in actions and "model.forgetDeleted()" in actions
    # A list read again leaves it out, the first page and the next ones.
    assert "cards = Posts.kept(page.cards)" in feed
    assert "cards += Posts.kept(page.cards).filter { !known.contains($0.id) }" in feed
    # The lists that show one's own posts all have the actions.
    for name in ("MyPostsView.swift", "PersonView.swift", "CatView.swift"):
        assert ".postActions(" in sources()[name], name
    # A single photo takes no touch: clipped, it reached over the menu.
    card = feed.split("struct PostCard: View {")[1]
    single = card.split("if post.photos.count == 1 {")[1].split("} else {")[0]
    assert ".allowsHitTesting(false)" in single
    # The server decides from each post, not from an index's copy.
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    for route in ("_my_posts", "_user_posts", "_get_feed", "_cat_posts"):
        assert "_posts_now(" in python_function(handler, route), route


def test_the_reasons_are_the_servers_with_the_web_apps_words():
    from common import reports

    report = sources()["ReportView.swift"]
    cases = re.findall(r"^    case (\w+)(?: = \"(\w+)\")?$", report, re.MULTILINE)
    assert tuple(raw or name for name, raw in cases) == reports.REASONS
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    for name, raw in cases:
        assert f'case .{name}: "{words["report.reason." + (raw or name)]}"' in report, name
    assert f"static let noteLimit = {reports.NOTE_MAX}" in report
    assert f'Text("{words["report.lead"]}")' in report
    assert f'TextField("{words["report.note"]}"' in report
    assert words["report.sent"] == "Thank you. Someone looks at every report within a day."
    assert 'Text("Someone looks at every report within a day.")' in report


def test_an_id_made_on_the_phone_is_a_ulid():
    ulid = sources()["Ulid.swift"]
    # Crockford's base 32: no I, L, O or U. Ten characters of time, first,
    # then sixteen random ones: 26 in all.
    assert 'Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")' in ulid
    assert "for _ in 0..<10 {" in ulid and "for _ in 0..<16 {" in ulid
    assert "String(head.reversed()) + tail" in ulid
    assert "timeIntervalSince1970 * 1000" in ulid


# ----------------------------------------------------------- the pictures


def test_every_screen_is_kept_in_light_and_in_dark():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    assert 'walk(look: "light")' in tests and 'walk(look: "dark")' in tests
    # The look is asked of the app, and each picture is checked to be it.
    assert 'app.launchArguments = ["-uiTesting", "-look", look]' in tests
    assert 'name.hasSuffix("-dark")' in tests and "XCTAssertLessThan(bright" in tests
    # The sign-in screen, Home with the feed, the three other tabs, and
    # App info.
    assert 'signedOut.launchArguments = ["-uiTesting", "-look", look, "-signedOut"]' in tests
    assert 'keep(signedOut, "sign-in-\\(look)")' in tests and 'keep(app, "home-liked-\\(look)")' in tests
    assert 'keep(app, "home-\\(look)")' in tests and 'keep(app, "app-info-\\(look)")' in tests
    assert 'keep(app, "profile-\\(look)")' in tests
    # Social, the third tab's first page (issue 232), before Profile.
    assert 'keep(app, "social-\\(look)")' in tests
    # Cats (issue 143): the gallery, a search with one cat and with none, a
    # cat's page and its post, and the page of the cat with no name.
    for name in ("cats", "cats-search", "cats-search-none", "cat", "cat-post", "cat-unnamed"):
        assert f'keep(app, "{name}-\\(look)")' in tests, name
    assert "cats(app, look: look)" in tests.split("private func walk(")[1].split("private func cats(")[0]
    # Scan a cat (docs/ui-v4-spec.md, §12 to §16): the camera empty and
    # with photos, "Which cat is it?", the cat met while a photo retries
    # and once all are sent, the post, and the feed with the post first.
    assert 'func testScanInLight()' in tests and 'func testScanInDark()' in tests
    for name in (
        "camera-empty",
        "camera-photos",
        "which-cat",
        "met-retrying",
        "met",
        "post",
        "home-after-post",
        # A new cat: its sheet, the new cat met, and the feed with its post
        # first (issue 141).
        "which-new-cat",
        "met-new-cat",
        "home-after-new-cat",
    ):
        assert f'keep(app, "{name}-\\(look)")' in tests, name
    # The name poll on a cat's page (issue 146): as it is, after a vote,
    # and after a name suggested under -termsRequired.
    for name in ("cat-poll", "cat-poll-voted"):
        assert f'keep(app, "{name}-\\(look)")' in tests, name
    assert 'keep(naming, "cat-poll-suggested-\\(look)")' in tests
    # A post's menu, both ways, and the report sheet.
    for picture in ("post-menu-own", "post-menu-other", "report"):
        assert f'keep(app, "{picture}-\\(look)")' in tests, picture
    assert 'shown.contains("post: deleted")' in tests and 'shown.contains("report: sent (spam)")' in tests
    # The app under test reads no network and keeps nothing.
    assert 'arguments.contains("-uiTesting")' in (SWIFT / "BGUCats" / "BGUCatsApp.swift").read_text()


def test_pictures_come_out_under_the_names_their_tests_gave_them():
    uuid = "0A1B2C3D-0000-4000-8000-00000000ABCD"
    manifest = [
        {
            "testIdentifier": "ScreensUITests/testEveryScreenInLight()",
            "attachments": [
                {"exportedFileName": "one.png", "suggestedHumanReadableName": f"home-light_0_{uuid}.png"},
                {"exportedFileName": "two.png", "suggestedHumanReadableName": f"app-info-light_1_{uuid}.png"},
                # The same name twice: both are kept.
                {"exportedFileName": "three.png", "suggestedHumanReadableName": f"home-light_0_{uuid}.png"},
                # No name from Xcode: the exported one.
                {"exportedFileName": "four.png"},
                # What a failed test attaches: a name GitHub would refuse.
                {"exportedFileName": "five.txt", "suggestedHumanReadableName": f'Debug description for `"like.p1" Any`_0_{uuid}.txt'},
                {"suggestedHumanReadableName": "nothing-exported.png"},
            ],
        },
        {"testIdentifier": "a test that kept nothing"},
    ]
    assert ios_screenshots.named(manifest) == {
        "one.png": "home-light.png",
        "two.png": "app-info-light.png",
        "three.png": "home-light-2.png",
        "four.png": "four.png",
        "five.txt": "Debug description for -like.p1- Any-.txt",
    }
    # Nothing GitHub refuses in an artifact's file names.
    for name in ios_screenshots.named(manifest).values():
        assert not set(name) & set('"<>:|*?\r\n\\/`'), name


# ------------------------------------------------------------ Scan a cat


def test_the_app_says_why_it_asks_for_the_camera_and_the_place():
    # Asking without the sentence ends the app; the archive's look checks
    # the built app too (ios_archive.PERMISSIONS).
    app_configs = [
        block
        for block in re.findall(r"buildSettings = \{(.*?)\n\t\t\t\};", PROJECT, re.DOTALL)
        if "PRODUCT_BUNDLE_IDENTIFIER = org.arip.bgucats;" in block
    ]
    assert len(app_configs) == 2  # Debug and Release
    for key in ios_archive.PERMISSIONS:
        for block in app_configs:
            sentence = re.search(rf'INFOPLIST_KEY_{key} = "([^"]+)";', block)
            assert sentence and len(sentence[1]) > 20, key
    code = "".join(sources().values())
    assert "requestWhenInUseAuthorization" in code and "requestAlwaysAuthorization" not in code
    assert "sourceType = .camera" in code and "PhotosPicker(" in code


def test_scan_sends_by_the_web_apps_routes_in_its_write_order():
    code = sources()
    backend = code["Backend.swift"].split("final class StandInBackend")[0]
    # docs/app-plan/04-api.md, "The capture flow", rows 1 to 4, on the
    # desk's API, as web/outbox.js calls them.
    assert '"POST", "/encounters", base: "/api"' in backend
    assert '"/encounters/\\(Auth.encode(photo.encounterId))/media"' in backend
    assert '"/photos/\\(Auth.encode(photoId))/complete", base: "/api"' in backend
    assert '"contentType": "image/jpeg"' in backend and '"origin": gallery ? "gallery" : "camera"' in backend
    # A gallery photo sends no place at all, not even an empty one.
    start = backend.split("struct PhotoStart")[1].split("struct Presigned")[0]
    assert "if !gallery, let place {" in start
    # The file goes last in the presigned POST, as S3 wants.
    form = backend.split("static func form(")[1].split("\n    }\n")[0]
    assert form.index("for name in fields.keys.sorted()") < form.index('name=\\"file\\"')

    outbox = code["Outbox.swift"]
    # The encounter before any photo, and only an encounter with photos.
    one_pass = outbox.split("private func pass()")[1].split("private func sendOne")[0]
    assert one_pass.index("backend.createEncounter") < one_pass.index("withTaskGroup")
    assert "index.encounters.filter(\\.created)" in one_pass
    # Each photo: record, bytes, confirmation; three at a time.
    one = outbox.split("private func sendOne")[1].split("struct Outcome")[0]
    assert one.index("backend.startPhoto") < one.index("backend.upload") < one.index("backend.complete")
    assert "static let parallel = 3" in outbox
    # The bytes are on the phone before the index names them, and leave it
    # only once the server has confirmed them.
    send = outbox.split("func send(_ photos")[1].split("func retryFailed")[0]
    assert send.index("photo.jpeg.write") < send.index("save()")
    assert one.index("backend.complete") < one.index("forget(item.id)")
    # 20 MB at most, JPEG only.
    assert "static let limit = 20 * 1024 * 1024" in code["ScanView.swift"]
    assert "jpegData(compressionQuality:" in code["ScanView.swift"]
    # Ids are ULIDs made on the phone, by the app's one maker (Ulid.swift),
    # in web/outbox.js's alphabet.
    assert "Encounter(id: Ulid.make()," in outbox and "id: Ulid.make()," in code["ScanView.swift"]
    assert "enum ULID" not in outbox and "enum Ulid" not in outbox
    assert 'Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")' in code["Ulid.swift"]
    assert '"0123456789ABCDEFGHJKMNPQRSTVWXYZ"' in (REPO / "web" / "outbox.js").read_text()


def test_a_photos_bytes_go_on_when_the_app_leaves_the_screen():
    # The owner's phone, build 154 (2026-12-02): eight photos waited half
    # an hour. Every send of their bytes went through the app's own
    # session, which iOS stops once the app leaves the screen, and every
    # retry began again from nothing. The bytes go through iOS's
    # background transfers now, which carry on while the app is away.
    code = sources()
    uploads = code["Uploads.swift"]
    assert "URLSessionConfiguration.background(withIdentifier: BackgroundUploads.identifier)" in uploads
    assert "configuration.isDiscretionary = false" in uploads
    assert "configuration.sessionSendsLaunchEvents = true" in uploads
    # A background transfer is sent from a file, and one left from before
    # for the same photo is cancelled first.
    send = uploads.split("func send(")[1].split("\n    }\n")[0]
    assert "session.uploadTask(with: request, fromFile: file)" in send
    assert "task.taskDescription = photoId" in send
    assert send.index("left.cancel()") < send.index("form.write(to: file")
    assert send.index("waiting[task.taskIdentifier] = ") < send.index("task.resume()")
    # A whole transfer ends well within the hour its storage slot is good
    # for, and a slot that ran out is asked for again, never a photo lost.
    handler = (REPO / "src" / "admin" / "handler.py").read_text()
    ttl = int(re.search(r"UPLOAD_URL_TTL_SECONDS = (\d+)", handler).group(1))
    resource = re.search(r"timeoutIntervalForResource = (\d+) \* (\d+)", uploads)
    assert int(resource.group(1)) * int(resource.group(2)) < ttl
    outbox = code["Outbox.swift"]
    judge = outbox.split("static func judge(")[1].split("\n    }\n")[0]
    assert judge.index('case 403 where step == "storage":') < judge.index("case 400, 403, 404, 409, 413:")
    assert 'line: "upload: retry, storage 403")' in judge
    # iOS wakes the app for what it finished while the app was closed,
    # and is told when everything has been handed over, even when it says
    # so before the app has stored how to answer.
    app = code["BGUCatsApp.swift"]
    assert "@UIApplicationDelegateAdaptor(AppDelegate.self)" in app
    assert "handleEventsForBackgroundURLSession identifier: String," in app
    assert "BackgroundUploads.shared.wake(completionHandler)" in app
    assert "func urlSessionDidFinishEvents(forBackgroundURLSession" in uploads and "handedOver = true" in uploads
    # The live backend reads the queue's copy and never writes it again.
    live = code["Backend.swift"].split("final class LiveBackend")[1].split("final class StandInBackend")[0]
    upload = live.split("func upload(_ file: URL")[1].split("\n    }\n")[0]
    assert "Pictures.sendable(kept)" in upload and "write(to:" not in upload
    assert "URLSession.shared.upload(for: request, from: form" not in live


def test_a_photo_queued_at_full_size_is_sent_at_the_size_of_todays():
    # Photos queued before build 154 were kept whole: five to twenty
    # megabytes, minutes on a phone's link. Each is sent at most
    # `Pictures.longest` on a side, decoded straight to that size, and
    # only when that is smaller.
    pictures = sources()["ScanView.swift"].split("enum Pictures")[1]
    sendable = pictures.split("static func sendable(")[1].split("\n    }\n")[0]
    assert "CGFloat(max(width, height)) > longest" in sendable
    assert "kCGImageSourceThumbnailMaxPixelSize: longest" in sendable
    assert "kCGImageSourceCreateThumbnailWithTransform: true" in sendable
    assert "jpeg.count < data.count" in sendable and "return data" in sendable


def test_app_info_says_how_much_each_upload_weighed_and_where_a_retry_failed():
    # On 2026-12-02 App info said "upload: retry, no connection" and not
    # which step; nor how big a photo was, nor when the app left the
    # screen. Each says so now, in kinds and numbers.
    code = sources()
    outbox = code["Outbox.swift"]
    assert 'line: "upload: retry, \\(step), \\(kind)")' in outbox
    one = outbox.split("private func sendOne")[1].split("struct Outcome")[0]
    assert 'trail.mark("upload: storage \\(stored.status), \\(Outbox.megabytes(stored.bytes))' in one
    assert 'stored.smaller ? " made smaller" : ""' in one
    app = code["BGUCatsApp.swift"]
    assert 'world.trail.mark("app: left the screen")' in app and 'world.trail.mark("app: back")' in app
    # iOS brings an app back through `.inactive`, never straight from
    # `.background` to `.active` (the reviewer, #253): having gone away is
    # remembered, not read from the phase before.
    assert "@State private var away = false" in app
    assert "now == .background && !away {\n                        away = true" in app
    assert "now == .active && away {\n                        away = false" in app
    assert "before == .background" not in app
    # Coming back, what waits goes at once.
    back = app.split('world.trail.mark("app: back")')[1].split("}")[0]
    assert "world.outbox.kick()" in back


def test_the_queue_is_kept_where_the_app_keeps_its_own_and_a_test_keeps_nothing_real():
    code = sources()
    app = code["BGUCatsApp.swift"]
    live = app.split("static func current")[1].split("static func standIn")[0]
    assert "Outbox(folder: Outbox.home" in live and "DevicePlaces()" in live
    stand_in = app.split("static func standIn")[1]
    assert "temporaryDirectory" in stand_in and "StandInPlaces(" in stand_in and "Outbox.home" not in stand_in
    assert ".applicationSupportDirectory" in code["Outbox.swift"]
    # The queue goes on at the start, behind the camera, with the tokens
    # kept on the phone and no tap.
    behind = code["Home.swift"].split("private func behind() {")[1].split("\n    }\n")[0]
    assert "world.outbox.open()" in behind
    # The queue reaches the server only through Backend: no network of its own.
    assert "URLSession" not in code["Outbox.swift"] + code["ScanView.swift"]


def test_the_scan_walk_reads_the_retry_while_it_is_there():
    # A slow Mac read the "retrying" line's words after the retry had sent
    # the photo, and the question about a line already gone failed the
    # walk (2026-11-29): the stand-in's retry waited twelve seconds. Its
    # words are read once, at once; the retry waits twenty.
    app = sources()["BGUCatsApp.swift"].split("static func standIn")[1]
    waits = re.search(r"Outbox\(folder: queue, [^)]*waits: \[(\d+)\]\)", app)
    assert waits and int(waits.group(1)) >= 20, app
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    scan = tests.split("private func scan(look: String) {")[1].split("\n    private func ")[0]
    seen = scan.index('XCTAssertTrue(retrying.waitForExistence(timeout: patience)')
    read = scan.index("let why = retrying.label")
    assert seen < read < scan.index('expect(app, "scan.progress", "5 of 6 sent")')
    # What only the retry brings is waited for with the retry's own wait
    # added: counted from before it, the patience left a slow Mac ten
    # seconds, and a twelve-second stall failed the walk (2026-11-30).
    retry = re.search(r"private let retry: TimeInterval = (\d+)", tests)
    assert retry and int(retry.group(1)) == int(waits.group(1)), "the walk's retry is the stand-in's"
    assert 'expect(app, "scan.sent", "Sent: 6 photos", within: retry + patience)' in scan
    assert scan.count("retrying.label") == 1


# --------------------------------------------------------------- the terms


def test_the_terms_are_asked_before_the_first_like_in_the_web_apps_words():
    code = sources()
    # The words are the web app's, in English (web/i18n/en.json, terms.*).
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    terms = code["Terms.swift"]
    for key, name in (("terms.title", "title"), ("terms.body", "body"), ("terms.accept", "accept")):
        assert f"static let {name} = {json.dumps(words[key])}" in terms, key
    # Accepting sends the version in force, read from GET /me.
    backend = code["Backend.swift"].split("final class StandInBackend")[0]
    assert 'call("POST", "/me/terms", body: ["version": version], as: "terms")' in backend
    assert 'termsCurrent: text(terms?["current"])' in code["Models.swift"]
    # The like asks first; a refusal for the terms asks once more.
    feed = code["FeedView.swift"]
    assert "try await session.termsFirst(changed: termsChanged)" in feed
    assert '(error as? ApiError)?.code == "terms_required" && !termsChanged' in feed
    assert ".termsDialog(session)" in code["RootView.swift"]
    session = code["Session.swift"]
    for mark in ("terms: asked", "terms: declined", "terms: accepted"):
        assert f'world.trail.mark("{mark}")' in session, mark
    # Its pictures, and the made-up member who has not accepted them.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    assert 'asking.launchArguments = ["-uiTesting", "-look", look, "-termsRequired"]' in tests
    assert 'changed.launchArguments = ["-uiTesting", "-look", look, "-termsChanged"]' in tests
    assert 'keep(asking, "terms-\\(look)")' in tests
    app = code["BGUCatsApp.swift"]
    assert 'arguments.contains("-termsRequired")' in app and 'arguments.contains("-termsChanged")' in app
    # The README no longer lists it as missing.
    missing = (SWIFT / "README.md").read_text().split("## Not here yet")[1]
    assert "accepting the terms" not in missing


def test_no_name_is_declared_twice_in_one_function_of_the_ui_tests():
    # Swift refuses it ("invalid redeclaration"), and only a Mac says so:
    # #127 added a second `again` to the walk and main stopped compiling
    # (2026-11-24). The walk is one long function that every screen's pull
    # request adds to, so two of them choosing one name is the likely way
    # for it to happen again. This reads the names declared at a function's
    # own level; one inside a loop or a closure is its own scope.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    functions = re.split(r"^    (?:private )?func ", tests, flags=re.MULTILINE)[1:]
    assert len(functions) >= 5
    for body in functions:
        name = body.split("(")[0]
        declared = re.findall(r"^        (?:let|var) (\w+)\b", body, flags=re.MULTILINE)
        twice = sorted({one for one in declared if declared.count(one) > 1})
        assert not twice, f"{name} declares {twice} more than once"


def test_a_dialogs_button_is_tapped_as_the_first_of_its_matches():
    # iOS 26 reports each button of a system dialog twice: a button inside
    # a button, with the same name and the same identifier. Asking whether
    # it exists is fine with two; a tap wants exactly one and fails with
    # "Multiple matching elements found" (2026-11-24: the terms' walk, the
    # first time it ran on a Mac). Only a Mac says so, so this reads the
    # walk: a button of a dialog is tapped through `.firstMatch`.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    dialogs = set(re.findall(r"let (\w+) = \w+\.alerts\[", tests))
    assert {"terms", "asked"} <= dialogs
    bare = re.compile(r"\.buttons\[[^\]]+\]\.tap\(\)")
    wrong = [
        line.strip()
        for line in tests.splitlines()
        if bare.search(line)
        and (".alerts" in line or any(re.search(rf"\b{one}\.buttons\[", line) for one in dialogs))
    ]
    assert not wrong, f"tapped without .firstMatch: {wrong}"
    assert 'answer(terms, "Cancel")' in tests


def test_a_dialogs_button_is_tapped_once_it_can_be_and_again_if_the_tap_was_lost():
    # On a slow Mac a tap sent while a dialog still slid in was lost: the
    # friends walk waited for a friend removed with "Remove …?" still up,
    # its buttons there (2026-11-29). Nothing the app does can keep a
    # system dialog up once its button is tapped, so every dialog's button
    # is tapped through `answer`: when it can be tapped, the first of its
    # matches, and once more only if the dialog is still there after the
    # walk's patience.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    helper = tests.split("private func answer(_ dialog: XCUIElement, _ name: String) {")[1].split("\n    }\n")[0]
    assert "let button = dialog.buttons[name].firstMatch" in helper
    assert 'NSPredicate(format: "hittable == true")' in helper and "timeout: patience" in helper
    assert helper.index("button.tap()") < helper.index("if !gone(dialog), button.exists {")
    assert helper.count("button.tap()") == 2
    dialogs = set(re.findall(r"let (\w+) = \w+\.alerts(?:\[|\.firstMatch)", tests))
    assert {"terms", "asked", "blocking", "confirming"} <= dialogs
    tapped = [
        line.strip()
        for line in tests.splitlines()
        if any(re.search(rf"\b{one}\.buttons\[[^\]]+\](\.firstMatch)?\.tap\(\)", line) for one in dialogs)
    ]
    assert not tapped, f"a dialog's button tapped without answer: {tapped}"


def test_a_menu_is_opened_once_it_can_be_and_again_if_the_tap_was_lost():
    # On a slow Mac a tap on a friend's menu, sent while the list still
    # glided after a scroll, was lost: "A friend's menu has no Remove from
    # friends", the button right there (2026-11-30). Every menu is opened
    # through `openMenu`: once the button can be tapped, and once more only
    # if its item has not come after the walk's patience and the button can
    # still be tapped, which it cannot behind an open menu.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    helper = tests.split("private func openMenu(_ button: XCUIElement, in app: XCUIApplication, until words: String) -> XCUIElement {")[1].split("\n    }\n")[0]
    assert 'NSPredicate(format: "hittable == true")' in helper and "timeout: patience" in helper
    assert helper.count("button.tap()") == 2
    assert helper.index("button.tap()") < helper.index("if !entry.waitForExistence(timeout: patience), button.isHittable {")
    # The menus the walk opens: a person's and the profile photo's.
    for button in ("menu", "photo"):
        assert f"openMenu({button}, in: app, until: " in tests, button
        assert f"        {button}.tap()\n" not in tests, f"{button} tapped bare"


def test_the_walk_waits_with_one_patience_for_what_it_expects():
    # A wait is for "never", not for "slowly". The first walk runs on a
    # simulator still busy starting up: one question to it took nine
    # seconds, a wait of ten gave up on a post that was already deleted,
    # and the walk failed with the app right (2026-11-24). Every wait for
    # something expected takes the walk's one `patience`; a number of its
    # own is only for a wait that must not be met.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    patience = int(re.search(r"private let patience: TimeInterval = (\d+)", tests).group(1))
    assert patience >= 30
    assert tests.count("timeout: patience)") >= 30
    own = [line.strip() for line in tests.splitlines() if re.search(r"timeout: \d", line)]
    assert len(own) == 1 and own[0].startswith("XCTAssertFalse("), own
    # Nor a helper whose default is a number of its own (Scan a cat's
    # `expect` waited ten seconds unless told otherwise).
    assert not re.search(r"(?i)timeout: TimeInterval = \d", tests)


# ------------------------------------------------ Scan a cat, the second half


def test_the_pick_and_the_post_go_by_the_routes_of_the_capture_flow():
    # docs/app-plan/04-api.md, "The capture flow", rows 6 and 9, and
    # GET /cats; the pick on the desk's API, the post and the cats on the
    # member's, as web/outbox.js and web/social/scan.js call them.
    code = sources()
    live = code["Backend.swift"].split("final class StandInBackend")[0]
    assert '"POST", "/encounters/\\(Auth.encode(encounterId))/pick", base: "/api", body: pick.body' in live
    assert 'exchange("POST", "/posts", body: post.body, as: "post", quiet: true)' in live
    assert 'call("GET", "/cats", as: "cats")' in live
    post = live.split("struct PostBody")[1].split("struct Presigned")[0]
    for key in ("postId", "sessionId", "photoIds", "claim", "shareRegion"):
        assert f'"{key}": ' in post, key
    # A cat chosen, else a new cat's proposal, else nothing ("Not sure").
    claim = '"claim": catId.map { ["catId": $0] as Any } ?? proposalId.map { ["proposalId": $0] as Any } ?? NSNull()'
    assert claim in post
    assert 'body["text"] = text' in post


def test_a_pick_with_no_model_is_what_the_server_takes():
    # src/admin/handler.py, `_record_pick`: `shown` lists one to five cats
    # and `ranked` may be empty. With no model, the cat chosen is the one
    # shown, as web/social/scan.js does; "Not sure" shows nothing and so
    # sends no pick at all.
    import re as regex

    handler = (REPO / "src" / "admin" / "handler.py").read_text()
    assert "not 0 < len(shown) <= PICK_SHOWN" in handler
    web = (REPO / "web" / "social" / "scan.js").read_text()
    no_model = regex.search(r'const NO_MODEL = "(\w+)"', web)[1]
    pick = sources()["Backend.swift"].split("struct PickBody")[1].split("struct PostBody")[0]
    assert f'static let noModel = "{no_model}"' in pick
    assert regex.fullmatch(r"[a-z0-9][a-z0-9.-]{0,39}", no_model)
    no_guess = pick.split("} else {")[1]
    for line in ('body["modelVersion"] = PickBody.noModel', 'body["shown"] = catId.map { [$0] } ?? []', 'body["ranked"] = [Any]()'):
        assert line in no_guess, line
    for line in ('"choice": choice ?? "cat"', '"photoCount": max(1, photoCount)'):
        assert line in pick, line
    flow = sources()["ScanFlow.swift"]
    assert "if let catId, !unsure {\n            pick = PickBody(catId: catId, photoCount: photos.count, guess: guess)" in flow
    assert "catId: unsure ? nil : catId," in flow
    # Every photo of the encounter, in the order they were taken.
    assert "photoIds: photos.map(\\.id)," in flow


def test_the_pick_and_the_post_wait_for_every_photo_and_go_once():
    outbox = sources()["Outbox.swift"]
    one_pass = outbox.split("private func pass()")[1].split("private func sendOne")[0]
    # After the photos of the pass, and only for an encounter none of whose
    # photos is still in the queue.
    assert one_pass.index("withTaskGroup") < one_pass.index("await sendAfter()")
    after = outbox.split("private func sendAfter()")[1].split("private func changeAfter")[0]
    assert "let waiting = Set(index.items.map(\\.encounterId))" in after
    assert "encounter.created && !waiting.contains(encounter.id)" in after
    # The pick before the post; each marked sent in the index once it went.
    assert after.index("backend.pick(") < after.index("backend.post(")
    assert "$0.pickSent = true" in after and "postWent(encounter.id, post)" in after
    # not_ready is "again later", never shown; already_posted is success.
    ready = after.split('failure.code == "not_ready"')[1].split("} catch {")[0]
    assert "again = true" in ready and "posts[" not in ready
    posted = after.split('failure.code == "already_posted"')[1].split("} catch let")[0]
    assert "postWent(encounter.id, post)" in posted
    # An encounter is forgotten only when nothing follows it any more, and
    # not while its post's refusal is what its flow shows.
    # (Since #201 through `holds`, which a case waiting holds too.)
    assert outbox.count("!encounter.holds") == 2 and "(after?.kept ?? false) ||" in outbox
    assert "pending ?? false" not in outbox
    assert "pending || postFailed != nil" in outbox


def test_a_post_refused_for_good_outlives_a_launch_until_its_flow_ends():
    # The refusal lives in the index alone. Forgotten in the pass that got it,
    # a launch read the kept "Posted" flow as sent: "It is in your feed".
    outbox = sources()["Outbox.swift"]
    opened = outbox.split("func open()")[1].split("func send(")[0]
    assert opened.index("posts[encounter.id] = .failed(failed)") < opened.index("openFlow()")
    assert opened.index("openFlow()") < opened.index("dropRefused(keeping: flow?.encounterId)")
    ended = outbox.split("func endFlow()")[1].split("private func dropRefused")[0]
    assert "dropRefused(keeping: nil)" in ended
    dropped = outbox.split("private func dropRefused")[1].split("private func openFlow")[0]
    assert "after.postFailed != nil, !after.pending" in dropped
    assert "encounter.id != encounterId && !waiting.contains(encounter.id)" in dropped


def test_the_terms_come_before_post_sends_anything():
    action = sources()["ScanView.swift"].split("private func post() async")[1].split("\n    }\n")[0]
    assert action.index("session.termsFirst()") < action.index("outbox.finish(")
    # The post's id is made once and kept before the post is queued.
    assert "flow.postId = flow.postId ?? Ulid.make()" in action
    assert action.index("flow.postId = flow.postId ?? Ulid.make()") < action.index("outbox.keepFlow(flow)")


def test_a_kept_flow_is_checked_before_it_is_used():
    code = sources()
    flow = code["ScanFlow.swift"]
    assert "guard let flow = try? JSONDecoder().decode(ScanFlow.self, from: data), flow.whole else { return nil }" in flow
    for check in ("ScanFlow.isUlid(encounterId)", "!ids.isEmpty", "Set(ids).count == ids.count", "!(unsure && catId != nil)"):
        assert check in flow, check
    opened = code["Outbox.swift"].split("private func openFlow()")[1].split("private func setFlowThumb")[0]
    assert "guard let kept = ScanFlow.read(data) else {" in opened
    assert 'trail.mark("scan: kept flow dropped, not whole")' in opened and "endFlow()" in opened
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    assert '["-uiTesting", "-look", "light", "-keepQueue", "-flowBroken"]' in tests
    assert 'arguments.contains("-flowBroken")' in code["BGUCatsApp.swift"]
    # The limits are the server's.
    assert "static let textLimit = 280" in flow and "static let photoLimit = 50" in flow
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert "POST_TEXT_MAX = 280" in handler and "POST_PHOTOS_MAX = 50" in handler


def test_a_description_is_counted_as_the_server_counts_it():
    # The server counts code points after NFKC (src/common/text.py); Swift's
    # String.count counts characters, and "❤️" is one of those and two code
    # points. Counted the Swift way, 200 of them passed on the phone and the
    # post was refused for good.
    code = sources()
    flow = code["ScanFlow.swift"]
    page = code["ScanScreens.swift"].split("struct NewPostScreen")[1]
    scan = code["ScanView.swift"]
    assert "text.precomposedStringWithCompatibilityMapping.unicodeScalars.count" in flow
    assert "ScanFlow.length(text) <= ScanFlow.textLimit" in flow
    assert "text.count <= ScanFlow.textLimit" not in flow
    assert "ScanFlow.length(now) > ScanFlow.textLimit" in page and "text = ScanFlow.cut(now)" in page
    assert 'Text("\\(ScanFlow.length(text))/\\(ScanFlow.textLimit)")' in page
    assert "flow.text = ScanFlow.cut(text)" in scan
    for text in (page, scan):
        assert "prefix(ScanFlow.textLimit)" not in text and "text.count" not in text


def test_a_post_sent_before_a_launch_says_it_was_sent_after_it():
    # A sent post's encounter is forgotten once nothing of it waits; a kept
    # "Posted" (or "Added") flow with no state for its post was sent.
    opened = sources()["Outbox.swift"].split("private func openFlow()")[1].split("private func setFlowThumb")[0]
    assert "if kept.ended, posts[kept.encounterId] == nil {" in opened
    assert "posts[kept.encounterId] = .sent" in opened
    assert "step == .posted || step == .added" in sources()["ScanFlow.swift"]


def test_the_post_pages_use_the_web_apps_words():
    # Scan's screens after "Ready" (docs/ui-v4-spec.md, §13 to §16) say
    # what the web app says, where the design has words of its own
    # ("Which cat is it?", "Browse all", "Location") those.
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    page = sources()["ScanScreens.swift"]
    for key in ("scan.locationOn", "scan.locationOff", "scan.post", "scan.descriptionHint", "scan.newPost", "scan.newCat", "feed.search"):
        assert f'"{words[key]}"' in page, key
    for design in ('"Which cat is it?"', '"Browse all"', '"Location"', '"Add cat"', '"Done"', '"\\(verb) \\($0.shownName)"', 'var verb = "Meet"'):
        assert design in page, design


def test_a_post_made_a_moment_ago_says_just_now_as_the_web_app_does():
    # A post's time is the server's, a second ahead of the phone's now and
    # then: the post at the top of Home read "in 0s" (2026-11-26). Under a
    # minute either way is "Just now", in the web app's word.
    feed = (SWIFT / "BGUCats" / "FeedView.swift").read_text()
    assert "abs(at.timeIntervalSince(now)) < 60" in feed
    assert 'return "Just now"' in feed
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    assert words["time.justNow"] == "Just now"
    assert "Math.abs(seconds) < 60" in (REPO / "web" / "social" / "i18n.js").read_text()
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    # The line under the name is the time alone since the v4 card (#230).
    assert '"identifier BEGINSWITH %@ AND label == %@", "post.when.", "Just now"' in tests
    assert '"identifier BEGINSWITH %@ AND label BEGINSWITH %@", "post.when.", "in "' in tests


# ------------------------------------------------- Scan a cat, a new cat


def swift_strings(text, call):
    """The (id, words) pairs of every `call(id: "...", name: "...")`."""
    return re.findall(rf'{call}\(id: "([^"]+)", name: "([^"]+)"\)', text)


def test_the_new_cats_choices_are_the_servers_with_the_web_apps_words():
    # src/common/proposals.py is what the server takes, web/regions.json the
    # places it knows; the app holds a copy of both, in the web app's words.
    import importlib.util

    spec = importlib.util.spec_from_file_location("proposals", REPO / "src" / "common" / "proposals.py")
    proposals = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(proposals)
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    models = sources()["Models.swift"].split("enum Campus")[1].split("struct FeedPage")[0]
    coats = models.split("static let coats")[1].split("static let traits")[0]
    traits = models.split("static let traits")[1].split("static let places")[0]
    places = models.split("static let places")[1].split("static let elsewhere")[0]
    assert swift_strings(coats, "Choice") == [(c, words[f"coat.{c}"]) for c in proposals.COATS]
    assert swift_strings(traits, "Choice") == [(t, words[f"trait.{t}"]) for t in proposals.TRAITS]
    # The places are the regions' copy (held to the file by
    # test_the_apps_regions_are_web_regions_json), as choices.
    assert places.strip() == "= regions.map { Choice(id: $0.id, name: $0.name) }"
    assert f'static let elsewhere = Choice(id: "{proposals.ELSEWHERE}", name: "{words["scan.elsewhere"]}")' in models


def test_a_proposal_goes_by_its_route_with_the_body_the_server_takes():
    # docs/app-plan/04-api.md, POST /proposals, and row 8 of the capture flow.
    code = sources()
    live = code["Backend.swift"].split("final class StandInBackend")[0]
    assert 'exchange("POST", "/proposals", body: proposal.body, as: "proposal", quiet: true)' in live
    body = live.split("struct ProposalBody")[1].split("struct PostBody")[0]
    for key in ("proposalId", "sessionId"):
        assert f'"{key}": {key},' in body, key
    for key in ("nameIdea", "coat", "regionId", "traits", "about"):
        assert f'body["{key}"] = {key}' in body, key
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert 'text.clean(body.get("nameIdea"), "nameIdea", 24, required=False)' in handler
    assert 'body.get("about"), "about", proposals.ABOUT_MAX, required=False, multiline=True' in handler
    flow = code["ScanFlow.swift"]
    assert "static let nameLimit = 24" in flow
    # What the member says of the cat: as long as the server takes, nil
    # when nothing was said, and absent from a proposal queued before it.
    import importlib.util

    spec = importlib.util.spec_from_file_location("proposals", REPO / "src" / "common" / "proposals.py")
    proposals = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(proposals)
    assert f"static let aboutLimit = {proposals.ABOUT_MAX}" in flow
    assert "about: proposal.said" in flow and "return words.isEmpty ? nil : words" in flow
    assert "if let about, !about.isEmpty {" in body and "var about: String? = nil" in body
    # The id is made on the phone, once, and is what the post names.
    assert "proposalId: proposed?.proposalId," in flow


def test_a_new_cat_or_not_sure_sends_a_pick_only_to_a_guess_shown():
    # With no model nothing was shown, and a pick that shows nothing is
    # refused (400); the web app sends none either (`endingWrites`). With
    # the model's guess shown, "new" and "unsure" are answers to it, which
    # the server takes (`PICK_CHOICES`), and "Done" on a new cat sends it
    # too.
    web = (REPO / "web" / "social" / "scan.js").read_text()
    assert "if (!writes.pick.shown.length) writes.pick = null;" in web
    handler = (REPO / "src" / "admin" / "handler.py").read_text()
    assert 'PICK_CHOICES = ("cat", "none", "unsure", "new")' in handler
    code = sources()
    flow = code["ScanFlow.swift"]
    # A new cat has no catId.
    assert "proposal == nil || (catId == nil && !unsure && proposal?.whole == true)" in flow
    assert "let shown = !(guess?.shownIds.isEmpty ?? true)" in flow
    assert "} else if shown && (unsure || proposal != nil) {" in flow
    assert 'guess: guess, choice: unsure ? "unsure" : "new")' in flow
    done = code["ScanView.swift"].split("private func done() async")[1].split("\n    }\n")[0]
    assert "outbox.finish(encounterId: flow.encounterId, pick: writes.pick, proposal: writes.proposal, post: nil)" in done
    # Photos left with no cat said send a pick only if a guess was shown.
    unsure = code["ScanView.swift"].split("private func sendUnsure() async")[1].split("\n    }\n")[0]
    assert "if writes.pick != nil {" in unsure and "post: nil" in unsure


def test_the_proposal_waits_for_every_photo_and_the_post_for_the_proposal():
    outbox = sources()["Outbox.swift"]
    after = outbox.split("private func sendAfter()")[1].split("private func changeAfter")[0]
    # After the pick and before the post, in the pass that waits for every
    # photo of the encounter.
    assert after.index("backend.pick(") < after.index("backend.propose(") < after.index("backend.post(")
    proposing = after.split("backend.propose(")[1].split("backend.post(")[0]
    # Tried again: the post waits for it, in order.
    again = proposing.split("if outcome.again {")[1].split("}")[0]
    assert "again = true" in again and "continue" in again
    # already_proposed is sent.
    assert 'failure.code == "already_proposed"' in proposing
    taken = proposing.split('failure.code == "already_proposed"')[1].split("} catch {")[0]
    assert "again" not in taken and "postFailed" not in taken
    # Refused for good: the post that names it cannot go, and the screen
    # says why.
    assert "$0.postFailed = outcome.words" in proposing and "posts[encounter.id] = .failed(outcome.words)" in proposing
    assert "$0.proposalDone = true" in proposing
    # Kept until it has gone; an index from before it existed still reads.
    assert "(proposal != nil && proposalDone != true)" in outbox
    assert "var proposal: ProposalBody?" in outbox and "var proposalDone: Bool?" in outbox
    assert "from.proposal != after.proposal" in outbox
    # Ten a day: refused, not tried again all day.
    assert 'case 429 where step == "proposal":' in outbox
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert "PROPOSALS_PER_DAY = 10" in handler


def test_the_terms_come_before_just_add_sends_anything():
    # "Done" on a new cat sends its proposal, written for the campus: the
    # terms first, as for every write others read.
    scan = sources()["ScanView.swift"]
    done = scan.split("private func done() async")[1].split("\n    }\n")[0]
    assert done.index("session.termsFirst()") < done.index("outbox.finish(")
    # The proposal's id is made once and kept before it is queued.
    made = "flow.proposalId = flow.proposalId ?? Ulid.make()"
    assert made in done and done.index(made) < done.index("outbox.keepFlow(flow)") < done.index("outbox.finish(")
    # "Post" asks, and queues both.
    post = scan.split("private func post() async")[1].split("\n    }\n")[0]
    assert made in post and post.index("session.termsFirst()") < post.index(made) < post.index("outbox.finish(")
    assert "proposal: writes.proposal, post: made" in post


def test_a_kept_new_cat_form_is_checked_before_it_is_used():
    code = sources()
    flow = code["ScanFlow.swift"]
    proposal = flow.split("struct Proposal")[1].split("/// The name idea")[0]
    for check in (
        "ScanFlow.length(nameIdea) <= ScanFlow.nameLimit",
        'ScanFlow.length(about ?? "") <= ScanFlow.aboutLimit',
        "Campus.coats.contains",
        "region == Campus.elsewhere.id || Campus.places.contains",
        "Set(traits).count == traits.count",
        "Campus.traits.contains",
    ):
        assert check in proposal, check
    assert "proposalId.map(ScanFlow.isUlid) ?? true" in flow
    whole = flow.split("var whole: Bool {")[2]
    assert "case .new:\n            return proposal != nil" in whole
    assert "case .added:\n            return proposal != nil && proposed" in whole
    # The walk's broken flow reads as one, on the form, with a coat the
    # server does not take.
    app = code["BGUCatsApp.swift"]
    assert '"step":"new"' in app and '"coat":"purple"' in app


def test_the_new_cat_form_uses_the_web_apps_words():
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    code = sources()
    sheet = code["ScanScreens.swift"].split("struct NewCatSheet")[1].split("struct MetScreen")[0]
    for key in ("scan.newCatTitle", "scan.nameIdeaHint", "scan.coat", "scan.where", "scan.traits", "scan.newCatNote"):
        assert f'"{words[key]}"' in sheet, key
    assert f'"{words["scan.nameIdea"]} {words["scan.optional"]}"' in sheet
    # The post names the new cat as the web app does.
    post = code["ScanScreens.swift"].split("struct NewPostScreen")[1]
    assert f'"{words["scan.newCat"]}"' in post
    # "New cat" on "Which cat is it?" opens it.
    which = code["ScanScreens.swift"].split("struct WhichCatSheet")[1].split("struct BrowseAllSheet")[0]
    assert "Not built yet" not in which and "naming = true" in which and "NewCatSheet { proposal in" in which
    # A whole page (the owner, 2026-12-02), every answer in sight.
    assert ".presentationDetents([.large])" in which
    # Every answer the server takes: its coats, places and traits.
    for choices in ("ForEach(Campus.coats)", "ForEach(Campus.places + [Campus.elsewhere])", "ForEach(Campus.traits)"):
        assert choices in sheet, choices
    # And what the cat is like, which becomes its description (`bio`) once
    # an admin adds it, cut to what the server takes as it is typed.
    assert '.accessibilityIdentifier("new.about")' in sheet and "axis: .vertical" in sheet
    assert "ScanFlow.cut(now, to: ScanFlow.aboutLimit)" in sheet
    admin = (REPO / "src" / "admin" / "handler.py").read_text()
    assert 'public["bio"] = proposal["about"]' in admin


def test_the_trail_marks_a_new_cats_steps_and_never_its_answers():
    code = sources()
    page = code["ScanView.swift"]
    for mark in ("scan: new cat", "scan: post queued\\(claim)"):
        assert f'world.trail.mark("{mark}")' in page, mark
    assert '"scan: new cat added, no post"' in page
    outbox = code["Outbox.swift"]
    assert 'trail.mark("upload: proposal \\(status)")' in outbox
    marks = re.findall(r"trail\.mark\((.*)\)", page + code["ScanScreens.swift"] + outbox)
    for mark in marks:
        for answer in ("nameIdea", "coat", "regionId", "traits", "proposalId", "name", "cat.id", "shownName"):
            assert answer not in mark.replace("new cat", ""), mark



# ------------------------------------------------------------------- Cats


def test_the_cats_tab_is_built_on_the_systems_own_controls():
    # Since the v4 design (docs/ui-v4-spec.md, §3, §6) the gallery is
    # pushed from Feed's leading circle, on Feed's own stack.
    code = sources()
    feed = code["FeedView.swift"]
    assert "CatsView(world: world, session: session, embedded: true)" in feed
    assert '.accessibilityIdentifier("feed.gallery")' in feed
    gallery = code["CatsView.swift"]
    for control in ("NavigationStack {", ".navigationDestination(for: CatRoute.self)", ".refreshable {", "Menu {", "Picker(", ".pickerStyle(.inline)"):
        assert control in gallery, control
    # §6: the bar's middle is the "Search" pill of regular glass, its
    # trailing circle the sort; two columns of masonry, a `Layout` that
    # puts each tile in the shortest column; a sort re-flows it with the
    # design's spring, a cross-fade with Reduce Motion.
    assert 'TextField("Search", text: $search)' in gallery
    assert ".glassEffect(.regular.interactive(), in: .capsule)" in gallery
    assert "ToolbarItem(placement: .principal) {\n                    searchPill" in gallery
    assert "struct Masonry: Layout {" in gallery and "Masonry(columns: 2, spacing: 12) {" in gallery
    assert "for index in heights.indices where heights[index] < heights[shortest] {" in gallery
    assert ".animation(motion, value: shown.map(\\.id))" in gallery
    assert "reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86)" in gallery
    # Tiles: the photo at radius 20 and the name alone (§1: no place, no
    # counters).
    tile = gallery.split("private struct CatTile: View {")[1]
    assert ".clipShape(RoundedRectangle(cornerRadius: 20))" in tile
    assert "Text(cat.shownName)" in tile and "area" not in tile
    for gone in ("LazyVGrid(", "MapView(", ".searchable("):
        assert gone not in gallery, gone
    # The cat of the day is back above the masonry (the owner, 2026-12-02),
    # in the web app's words, while nothing is searched: the server's
    # `catOfTheDay`, one of the cats listed. Its name and its picture, one
    # link to its page; no place under it (§1).
    loaded = gallery.split("case .loaded:")[1].split("\n    }\n")[0]
    assert loaded.index("if words.isEmpty, let today = model.catOfTheDay {") < loaded.index("Masonry(columns: 2, spacing: 12) {")
    assert "catOfTheDay = list.cats.first { $0.id == list.catOfTheDay }" in gallery
    today = gallery.split("private struct CatOfTheDay: View {")[1].split("\n}\n")[0]
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    assert f'Text("{words["feed.cotd"]}")' in today
    assert "NavigationLink(value: CatRoute(id: cat.id))" in today and '.accessibilityIdentifier("cats.today")' in today
    assert "Text(cat.shownName)" in today and "area" not in today
    assert ".clipShape(RoundedRectangle(cornerRadius: 20))" in today
    page = code["CatView.swift"]
    # The posts are the feed's own card, with its like, menu and sheets,
    # under "See all", on the same list the page read.
    assert "PostCard(post: post, world: world, model: posts)" in page
    assert ".postActions(posts, world: world)" in page.split("struct CatPostsView: View {")[1]
    assert "CatPostsView(world: world, session: session, posts: posts, name: title)" in page
    assert "FeedModel(world: world, session: session, source: .cat(catId))" in page
    assert ".postActions(model, world: world)" in code["FeedView.swift"]


def test_the_cats_go_by_the_routes_of_the_api():
    # docs/app-plan/04-api.md: GET /cats, GET /cats/{catId}, GET
    # /cats/{catId}/posts. Each call is named for the trail by its kind,
    # never by its address, which carries the cat's id.
    live = sources()["Backend.swift"].split("final class StandInBackend")[0]
    assert 'call("GET", "/cats", as: "cats")' in live
    assert 'call("GET", "/cats/\\(Auth.encode(id))", as: "cat")' in live
    assert 'call("GET", "/cats/\\(Auth.encode(id))/posts", cursor: cursor, as: "cat posts")' in live
    # "Which cat?" reads the same answer.
    assert "try await catList().cats" in live
    plan = (REPO / "docs" / "app-plan" / "04-api.md").read_text()
    for route in ("| `GET /cats` |", "| `GET /cats/{catId}` |", "| `GET /cats/{catId}/posts` |"):
        assert route in plan, route


def test_a_cat_is_read_field_by_field_as_the_server_writes_it():
    import ast

    handler = (REPO / "src" / "app" / "handler.py").read_text()
    tree = ast.parse(handler)
    public = next(n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == "public_cat")
    sent = {k.value for n in ast.walk(public) if isinstance(n, ast.Dict) for k in n.keys if isinstance(k, ast.Constant)}
    models = sources()["Models.swift"]
    reader = models.split("static func cat(_ json")[1].split("static func cats(")[0]
    for key in ("catId", "name", "cover", "nameSource", "regionId", "coat", "gpa", "posts", "likes", "lastSeenAt", "firstSeenAt"):
        assert key in sent, key
        assert f'json["{key}"]' in reader, key
    # A number the server did not send is nil, never a zero.
    for key in ("posts", "likes"):
        assert f'number(json["{key}"])' in reader, key
    detail = models.split("static func catDetail")[1]
    for key in ("met", "bio", "photos", "encounters", "days", "firstDay", "lastDay"):
        assert f'"{key}"' in detail, key
    assert '"catOfTheDay": cat_of_the_day(listed, today)' in handler
    assert 'text(json["catOfTheDay"])' in models
    for key in ('"bio"', '"met": _met(user, cat_id)', '"photos"'):
        assert key in handler.split("def _get_cat(")[1].split("def _met(")[0], key


def test_which_cat_still_reads_the_cat_it_read():
    # Cat is widened with defaults, so "Which cat is it?" builds it as
    # before and stays as it is (issue 143).
    code = sources()
    cat = code["Models.swift"].split("struct Cat: Equatable, Identifiable {")[1].split("\n}\n")[0]
    for kept in ("let id: String", "let name: String?", "let cover: URL?"):
        assert kept in cat, kept
    widened = re.findall(r"^    var (\w+): [^=]+= nil$", cat, re.MULTILINE)
    assert set(widened) >= {"coverMedium", "nameSource", "regionId", "coat", "gpa", "posts", "likes", "lastSeenAt", "firstSeenAt"}
    listing = code["ScanView.swift"].split("private func loadCats() async")[1].split("\n    }\n")[0]
    assert "world.backend.cats()" in listing


def test_the_sorts_are_the_designs_in_its_order_with_its_words():
    # docs/ui-v4-spec.md, §6 (`57:1230`): Most met (the first), Recently
    # seen, Highest GPA, Name. The web app's five sorts gave way (#231).
    spec = (REPO / "docs" / "ui-v4-spec.md").read_text()
    assert "Options: **Most met** (default), **Recently seen**, **Highest GPA**, **Name**." in spec
    view = sources()["CatsView.swift"]
    assert "case met, seen, gpa, name" in view
    for case, words in (("met", "Most met"), ("seen", "Recently seen"), ("gpa", "Highest GPA"), ("name", "Name")):
        assert f'case .{case}: "{words}"' in view, case
    # GPA only when there are grades: the server sends none with the flag off.
    assert "cats.contains { $0.gpa != nil } ? allCases : allCases.filter { $0 != .gpa }" in view
    # "Most met" counts the posts, the meetings people shared: the API
    # sends no other count of a cat's meetings. A tie goes to the cat
    # seen last.
    met = view.split("case .met:")[2].split("case .seen:")[0]
    assert "(a.posts ?? 0, b.posts ?? 0)" in met and "seen(a, b)" in met


def test_the_cats_screens_use_the_web_apps_words():
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    code = sources()
    gallery, page, models = code["CatsView.swift"], code["CatView.swift"], code["Models.swift"]
    # The pill says "Search" (§4); VoiceOver hears the web app's words.
    for key in ("feed.search", "gallery.empty", "gallery.failed", "gallery.sort", "gallery.sortBy"):
        assert f'"{words[key]}"' in gallery, key
    assert '"No cat called “\\(words)”."' in gallery and words["gallery.noMatch"] == "No cat called “{search}”."
    assert f'static let noName = "{words["cat.noName"]}"' in models
    for key in ("cat.namedByVote", "cat.namedByAdmins", "cat.notNamed"):
        assert f'"{words[key]}"' in models, key
    assert f'"{words["cat.lastSeen"]}"' in page
    assert f'"{words["cat.posts"]["one"]}" : "{words["cat.posts"]["other"]}"' in page
    # §1: no place name on a cat's page, and no count of meetings.
    assert "Usually near" not in page and "You met this cat" not in page


def test_a_field_the_server_left_out_is_left_out_of_the_page():
    page = sources()["CatView.swift"]
    hero = page.split("private struct CatHero")[1].split("private struct CatPill")[0]
    about = page.split("private struct CatAbout")[1].split("private struct MetByRow")[0]
    # The pills: the likes and the GPA, each only when sent.
    for shown in ("if let likes = cat.likes", "if let gpa = cat.gpa"):
        assert shown in hero, shown
    # The name: the poll's answer once read, else the cat's (issue 146).
    assert "guard let poll, poll.nameSource != nil else { return cat.shownName }" in hero
    # About: the bio, Posts and Last seen, each only when sent; no card
    # at all when none was.
    for shown in ("if let bio = detail.bio", "if let posts = cat.posts", "if let seen = cat.lastSeenAt"):
        assert shown in about, shown
    assert "if detail.bio != nil || cat.posts != nil || cat.lastSeenAt != nil {" in about
    # Nothing stands in for a missing number.
    for part in (hero, about):
        assert '"—"' not in part and "?? 0" not in part


def test_the_stand_in_campus_has_what_the_pictures_need():
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    campus = stand_in.split("static let campus = [")[1].split("    ]\n")[0]
    assert campus.count("Cat(") == 3 and 'id: "c3", name: nil' in campus
    assert campus.count("regionId:") == 2 and campus.count("coat:") == 2
    detail = stand_in.split("func cat(id: String)")[1].split("func catPosts")[0]
    # The member met one cat, twice, and the unnamed one never.
    assert detail.count("Met(") == 1 and "Met(encounters: 2" in detail
    assert "return CatDetail(cat: cat, bio: nil, met: nil" in detail
    assert 'catOfTheDay: "c2"' in stand_in


def test_the_trail_marks_the_cats_and_never_which():
    code = sources()
    for mark in ("cats: opened a cat",):
        assert f'world.trail.mark("{mark}")' in code["CatView.swift"], mark
    assert 'world.trail.mark("cats: \\(list.cats.count) listed")' in code["CatsView.swift"]
    marks = re.findall(r"trail\.mark\((.*)\)", code["CatsView.swift"] + code["CatView.swift"] + code["FeedView.swift"])
    for mark in marks:
        for taken in re.findall(r"\\\((.*?)\)", mark):
            for who in ("catId", "id", "name", "search", "words"):
                assert who not in taken.replace("kind", ""), mark


# ------------------------------------------------- Cats, the collection


def test_the_collection_calls_the_servers_route_and_reads_what_it_sends():
    # GET /api/v1/me/cats (the owner, 2026-12-02: "like Pokémon Go"): the
    # app calls the route the server has, a member's own like /me/posts,
    # named for the trail by its kind, and reads every field it writes.
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    route = re.search(r'\("GET", r"\^/api/v1(/me/cats)\$", _my_cats, "user"\)', handler)
    assert route, "the member API has no GET /me/cats for members"
    assert '("GET", r"^/api/v1/me/posts$", _my_posts, "user")' in handler
    live = sources()["Backend.swift"].split("final class StandInBackend")[0]
    assert f'Read.meCats(try await call("GET", "{route[1]}", as: "my cats"))' in live
    assert 'base: String = "/api/v1"' in live
    protocol = live.split("protocol Backend {")[1].split("\n}\n")[0]
    assert "func meCats() async throws -> [String: Met]" in protocol
    sent = python_function(handler, "_my_cats") + python_function(handler, "_met_counts")
    reader = sources()["Models.swift"].split("static func meCats(")[1].split("\n    }\n")[0]
    for key in ("catId", "encounters", "days", "firstDay", "lastDay"):
        assert f'"{key}"' in sent, key
        assert f'cat["{key}"]' in reader, key
    assert 'json["cats"]' in reader and '"cats": [' in python_function(handler, "_my_cats")
    # One Query of the member's own items, and names and covers from GET
    # /cats, which the phone holds: nothing signed, no cat's photos read.
    mine = python_function(handler, "_my_cats")
    assert 'Key("SK").begins_with("MET#")' in mine and "_photos_of" not in mine
    plan = (REPO / "docs" / "app-plan" / "04-api.md").read_text()
    assert "| `GET /me/cats` |" in plan


def test_the_collection_is_every_cat_a_slot_filled_once_met():
    code = sources()
    view, gallery = code["CollectionView.swift"], code["CatsView.swift"]
    # The control at the top of the gallery: the system's segmented
    # Picker, as Friends' "This month · All time", in the owner's words.
    assert "Picker(CollectionWords.showing, selection: $showing) {" in gallery
    assert ".pickerStyle(.segmented)" in gallery and '.accessibilityIdentifier("cats.showing")' in gallery
    assert 'static let all = "All cats"' in view and 'static let collected = "Collected"' in view
    loaded = gallery.split("case .loaded:")[1].split("\n    }\n")[0]
    assert loaded.index("showingPicker") < loaded.index("if showing == .collected {") < loaded.index("Masonry(columns: 2, spacing: 12) {")
    # "N of M cats": the cats met of every cat listed, whatever is searched.
    assert '"\\(met) of \\(all) \\(all == 1 ? "cat" : "cats")"' in view
    assert "CollectionWords.count(CatCollection.collected(cats, met: met), of: cats.count)" in view
    assert '.accessibilityIdentifier("collection.count")' in view
    # Every cat is a slot: one met opens its page, on the gallery's stack
    # (its own, or Feed's when pushed from there), in colour with its name
    # and "met N×"; one not met is "?" and never its name, and a tap only
    # says how to fill it.
    grid = view.split("struct CollectionGrid: View {")[1].split("\n}\n")[0]
    met_branch = grid.split("if let times = slot.met {")[1].split("} else {")[0]
    assert "NavigationLink(value: CatRoute(id: slot.cat.id))" in met_branch
    assert "MetSlot(cat: slot.cat, met: times, photos: world.photos, fresh: CollectionMemory.shared.isFresh(slot.cat.id))" in met_branch
    assert "UnmetSlot(cat: slot.cat, photos: world.photos)" in grid.split("if let times = slot.met {")[1].split("} else {")[1]
    assert ".navigationDestination(for: CatRoute.self)" in gallery and ".navigationDestination(for: CatRoute.self)" in code["FeedView.swift"]
    met_slot = view.split("private struct MetSlot: View {")[1].split("\n}\n")[0]
    assert "Text(cat.shownName)" in met_slot and "Text(CollectionWords.met(met.encounters))" in met_slot
    assert '"met \\(times)×"' in view
    assert "grayscale" not in met_slot
    unmet = view.split("private struct UnmetSlot: View {")[1].split("\n}\n")[0]
    assert 'static let unknown = "?"' in view and "Text(CollectionWords.unknown)" in unmet
    for named in ("shownName", "cat.name", "NavigationLink", "CatRoute"):
        assert named not in unmet, named
    assert ".grayscale(1)" in unmet and ".popover(isPresented: $hinted)" in unmet
    assert 'static let hint = "Meet this cat to collect it."' in view
    # VoiceOver: "Hummus, met 3 times" and "A cat not met yet"; each slot
    # its identifier on the element itself.
    assert '"\\(name), met \\(times) \\(times == 1 ? "time" : "times")"' in view
    assert ".accessibilityLabel(CollectionWords.spoken(slot.cat.shownName, times: times.encounters))" in met_branch
    assert 'static let notMet = "A cat not met yet"' in view and ".accessibilityLabel(CollectionWords.notMet)" in unmet
    assert met_branch.count('.accessibilityIdentifier("collection.\\(slot.cat.id)")') == 1
    assert unmet.count('.accessibilityIdentifier("collection.\\(cat.id)")') == 1
    # A slot keeps its place: the order the campus got its cats, not the
    # gallery's sort, which is hidden while the collection shows.
    assert "a.firstSeenAt, b.firstSeenAt" in view.split("static func slots(")[1]
    assert "if showing == .all {\n                    ToolbarItem(placement: .topBarTrailing) {\n                        sortMenu" in gallery
    # Dynamic Type: two columns at the largest sizes; the design's spring,
    # a cross-fade with Reduce Motion.
    assert "count: typeSize.isAccessibilitySize ? 2 : 3" in grid
    assert "reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86)" in grid


def test_the_collection_is_read_again_each_time_it_shows():
    code = sources()
    view, gallery = code["CollectionView.swift"], code["CatsView.swift"]
    # Back from a cat's page, from Scan's camera or from another tab; when
    # pulled; and a moment after the upload queue goes quiet, when the
    # pick of a cat just met has gone.
    assert "CollectionGrid(world: world, cats: model.cats, search: words, collection: collection)\n                            .task {\n                                await readCollection()" in gallery
    assert "if showing == .collected {\n                    await collection.refresh()" in gallery.split(".refreshable {")[1]
    assert "let read = try await world.backend.meCats()" in view
    assert ".onChange(of: outbox.busy) { was, now in" in view and "if was && !now {" in view
    # A cat met that the list does not hold yet reads the list again.
    assert "if let met = collection.met, CatCollection.newer(met, than: model.cats) {\n            await model.refresh()" in gallery
    # Nothing is counted on the phone; what is on screen stays when a read
    # fails, and a failure with nothing on screen says so, with Try again.
    model = view.split("final class CollectionModel: ObservableObject {")[1].split("\n}\n")[0]
    assert "if FeedModel.signInEnded(error) { return }" in model
    assert '.accessibilityIdentifier("collection.retry")' in view
    assert 'static let failed = "Your collection could not be loaded."' in view
    # The trail says how many, never which cat or whose.
    marks = re.findall(r"trail\.mark\((.*)\)", view)
    assert marks == ['"collection: \\(read.count) met"']
    # The gallery itself is still the masonry: the grid lives apart.
    assert "LazyVGrid(" in view and "LazyVGrid(" not in gallery


def test_the_stand_in_member_met_one_cat_of_three_as_her_page_says():
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    collection = stand_in.split("func meCats() async throws -> [String: Met] {")[1].split("\n    }\n")[0]
    assert "try await reach()" in collection
    assert '["c1": Met(encounters: 2, days: 2, firstDay: day(20), lastDay: day(1))]' in collection
    page = stand_in.split("func cat(id: String)")[1].split("func catPosts")[0]
    assert "met: Met(encounters: 2, days: 2, firstDay: day(20), lastDay: day(1))" in page



# ------------------------------------------- The unlock, and collecting cats


def unlock_parts():
    code = sources()
    scan = code["ScanView.swift"]
    unlock = code["Unlock.swift"]
    return {
        "unlock": unlock,
        "memory": unlock.split("final class CollectionMemory {")[1].split("\n}\n")[0],
        "meeting": unlock.split("    func meeting(")[1].split("\n    }\n")[0],
        "view": unlock.split("struct UnlockView: View {")[1].split("\n}\n")[0],
        "met": code["ScanScreens.swift"].split("struct MetScreen")[1].split("struct NewPostScreen")[0],
        "meet": scan.split("private func meet(_ cat: Cat) async {")[1].split("\n    }\n")[0],
        "scan": scan,
    }


def test_the_phone_tells_a_first_meeting_from_what_it_read_before_the_answer():
    # The owner, 2026-12-08: the first time a member meets a cat, it is
    # unlocked for them. The pick goes only with Done or Post and the
    # server counts it a moment later, so the phone decides at "Meet",
    # from the collection it read (`GET /me/cats`) and the cats said on
    # this phone since, never by waiting for the server.
    parts = unlock_parts()
    memory, meeting, meet, scan = parts["memory"], parts["meeting"], parts["meet"], parts["scan"]
    assert "static let shared = CollectionMemory()" in memory
    # Read when Scan opens, and each time the collection is read.
    assert "guard let met = try? await backend.meCats() else { return false }" in memory
    task = scan.split("// The member's collection, read before they say which cat, so")[1].split("\n        }\n")[0]
    assert "guard home?.ready ?? true else { return }" in task
    assert "await CollectionMemory.shared.refresh(world.backend, member: session.me?.userId)" in task
    assert scan.count(".task(id: home?.ready ?? true) {") == 2
    model = sources()["CollectionView.swift"].split("final class CollectionModel: ObservableObject {")[1].split("\n}\n")[0]
    assert model.index("let read = try await world.backend.meCats()") < model.index("CollectionMemory.shared.learn(read, member: session.me?.userId)")
    assert "CollectionModel(world: world, session: session)" in sources()["CatsView.swift"]
    # A cat in neither is new; one in either is met again. The encounter's
    # own earlier answer ("not this cat", then the same cat) is not "before".
    assert "guard let read, !cats.isEmpty else { return .unknown }" in meeting
    assert "for (encounter, one) in said where encounter != encounterId {" in meeting
    assert meeting.index("if let before = known[cat.id] {") < meeting.index("return .again(") < meeting.index("return .first(")
    # "8 of 24 collected": the cats met that the campus lists, as the
    # collection counts them, and this one.
    assert "let before = known.keys.filter { listed.contains($0) }.count" in meeting
    assert "let after = before + 1" in meeting
    # Decided at "Meet", after the photos are queued and before the cat
    # met shows; the cat's page is read after, as before, and not waited for.
    assert meet.index("await commit {") < meet.index("meeting = CollectionMemory.shared.meeting(")
    assert meet.index("unlock = meeting.unlock") < meet.index("stage = .met") < meet.index("try? await world.backend.cat(id: cat.id)")
    assert "encounterId: outbox.flow?.encounterId" in meet and "now: world.now()" in meet
    # Offline, or nothing read yet: it cannot tell, and the cat met is as it
    # always was, with no unlock and no "Met again".
    assert "case unknown" in parts["unlock"]
    assert '@State private var meeting: Meeting = .unknown' in scan
    # The member's own, for this launch: another member signed in starts
    # afresh, and nothing is kept on the phone.
    assert "guard let who, who != member else { return }" in memory and "said = [:]" in memory
    # The home's camera stays up between scans: each starts with no meeting.
    fresh = scan.split("private func fresh() {")[1].split("\n    }\n")[0]
    assert "meeting = .unknown" in fresh and "unlock = nil" in fresh
    for kept in ("UserDefaults", "FileManager", ".write(", "Keychain"):
        assert kept not in swift_code(parts["unlock"]), kept
    # The day is Israel's, as the server writes an encounter's.
    assert 'TimeZone(identifier: "Asia/Jerusalem")' in memory and 'Read.day(CollectionMemory.israelDate(now))' in meeting


def test_the_unlock_shows_only_for_a_first_meeting():
    parts = unlock_parts()
    unlock, met, scan = parts["unlock"], parts["met"], parts["scan"]
    # Only a first meeting has one to play.
    assert "if case .first(let unlock) = self {\n            return unlock\n        }\n        return nil" in unlock
    # Over the cat met, until it is tapped away; ScanView keeps it, so the
    # post and back do not play it again.
    assert "@Binding var unlock: Unlock?" in met and "unlock: $unlock" in scan
    assert "if let unlock {\n                UnlockView(unlock: unlock, photos: world.photos) {" in met
    assert "self.unlock = nil" in met
    # A new cat (a proposal), a flow resumed after a launch and a new post
    # from "+" play nothing.
    for name in ("private func newCat(", "private func resume()", "private func composePost()"):
        body = scan.split(name)[1].split("\n    }\n")[0]
        assert "meeting" not in body and "unlock" not in body, name
    # A cat met again: the toast says so, for the cat said now.
    assert "Label(againTimes.map(UnlockWords.again) ?? UnlockWords.met, systemImage: \"pawprint.fill\")" in met
    assert 'guard case .again(let catId, let times, _) = meeting, catId == outbox.flow?.catId else { return nil }' in met
    # The owner's words.
    assert 'static let title = "New cat!"' in unlock
    assert '"\\(count) of \\(total) collected"' in unlock
    assert '"Met again · \\(times)×"' in unlock
    assert '"Achievement: \\(name)"' in unlock
    assert '"Met again, \\(times) \\(times == 1 ? "time" : "times")"' in unlock
    # A reusable view, for any screen: the cat, its cover and the counts in,
    # the way on out.
    view = parts["view"]
    assert "    let unlock: Unlock\n    let photos: Photos\n" in view and "let done: () -> Void" in view
    assert "init(cat: Cat, collected: Int, total: Int, earned: [String] = []) {" in unlock
    # The walk: the unlock in a launch of its own, in both looks, and the
    # cat met again with none; the scan walk taps it away at once.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    for look in ("light", "dark"):
        pair = tests.split(f"func testAchievementsIn{look.title()}() {{")[1].split("\n    }\n")[0]
        assert f'unlockLaunch(look: "{look}")' in pair, look
    launch = tests.split("private func unlockLaunch(look: String) {")[1].split("\n    }\n")[0]
    for said in ('expect(app, "unlock.title", "New cat!")', 'expect(app, "unlock.name", "Shachor")', 'expect(app, "unlock.count", "2 of 3 collected")'):
        assert said in launch, said
    assert 'keep(app, "unlock-\\(look)")' in launch and 'keep(app, "met-again-\\(look)")' in launch
    assert 'XCTAssertFalse(find(app, "unlock").exists, "A cat met before was unlocked.' in launch
    assert launch.index('keep(app, "unlock-\\(look)")') < launch.index('"scan.candidate.2"')
    walk = tests.split("private func scan(look: String) {")[1].split("\n    }\n")[0]
    assert walk.index('let unlocked = find(app, "unlock")') < walk.index('expect(app, "met.name", "Shachor")')
    # Dark in both looks, as the camera is.
    assert 'let camera = name.hasPrefix("camera-") || name.hasPrefix("unlock-")' in tests


def test_the_unlock_moves_in_3d_and_respects_reduce_motion():
    parts = unlock_parts()
    view, unlock = parts["view"], parts["unlock"]
    # The card spins in, in perspective, on a spring, and lands face up
    # (past a quarter turn its back, a "?", shows); stars burst from it,
    # drawn on the display's clock; the phone taps once.
    assert ".rotation3DEffect(.degrees(degrees), axis: (x: 0, y: 1, z: 0), perspective: 0.5)" in unlock
    assert "private struct CardTurn<Back: View>: ViewModifier, Animatable {" in unlock
    assert "@State private var turn: Double = 540" in view
    assert "withAnimation(.spring(response: 0.95, dampingFraction: 0.72)) {\n            shown = true\n            turn = 0\n        }" in view
    assert "TimelineView(.animation(paused: start == nil || over)) { timeline in\n            Canvas { context, size in" in unlock
    assert ".sensoryFeedback(.success, trigger: landed)" in view
    # A tap or a swipe goes on, and VoiceOver's way out too; it is modal.
    assert ".onTapGesture(perform: finish)" in view and "DragGesture(minimumDistance: 30)" in view
    assert ".accessibilityAction(.escape, finish)" in view and ".accessibilityAddTraits(.isModal)" in view
    # Reduce Motion: no turn, no stars, no spring; the same words fade in.
    assert "@Environment(\\.accessibilityReduceMotion) private var reduceMotion" in view
    assert ".modifier(CardTurn(degrees: reduceMotion ? 0 : turn, back: cardBack))" in view
    assert "if !reduceMotion {\n                StarBurst(start: burst)" in view
    assert "if reduceMotion {\n            withAnimation(.easeInOut(duration: 0.2)) {\n                shown = true\n            }" in view
    assert "reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.8).delay(delay)" in view
    for still in (".scaleEffect(shown || reduceMotion ? 1 : 0.3)", ".offset(y: shown || reduceMotion ? 0 : 140)"):
        assert still in view, still
    # The touch for a cat met again and the slot's shine follow it too.
    met = parts["met"]
    assert "if !reduceMotion {\n                    bounce += 1\n                }" in met
    assert ".symbolEffect(.bounce, value: bounce)" in met
    shine = sources()["CollectionView.swift"].split("private struct Shine: ViewModifier {")[1].split("\n}\n")[0]
    assert "if armed && !reduceMotion {" in shine and ".scaleEffect(lit && !reduceMotion ? 1.04 : 1)" in shine
    # No fixed font size, no colour by hex, no blur (docs/ui-v4-spec.md, §18).
    code = swift_code(unlock)
    assert ".font(.system(size:" not in code and "Color(red:" not in code and "#" not in code.replace("#if", "")
    assert ".blur(" not in code


def test_the_unlock_sends_nothing_new():
    # Pointing and saying the cat send exactly what they sent: the unlock
    # only reads what the phone holds and the collection it read.
    parts = unlock_parts()
    code = swift_code(parts["unlock"])
    assert code.count("backend.") == 1 and "backend.meCats()" in code
    for word in ("outbox", "keepFlow", "finish(encounterId", "pick", "post(", "URLSession", "trail.mark("):
        assert word not in code, word
    # What "Meet" asks of the queue is what it asked: the same flow.
    meet = parts["meet"]
    said = meet.split("await commit { flow in")[1].split("}")[0]
    assert [line.strip() for line in said.strip().splitlines()] == [
        "flow.catId = cat.id",
        "flow.catName = cat.name",
        "flow.unsure = false",
        "flow.proposal = nil",
        "flow.proposalId = nil",
        "flow.step = .post",
    ]
    # The cat met adds no call: its unlock and toasts are drawn from what
    # it was handed.
    met = swift_code(parts["met"])
    assert "backend" not in met and "outbox.finish(" not in met
    # The stand-in's collection keeps no line of what it was asked, so the
    # walks' records of what was sent are as they were.
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    assert "keep(" not in stand_in.split("func meCats() async throws -> [String: Met] {")[1].split("\n    }\n")[0]


def test_the_trail_marks_the_unlock_and_never_which_cat():
    met = unlock_parts()["met"]
    marks = re.findall(r"trail\.mark\((.*)\)", met)
    for mark in ('"unlock: shown, \\(unlock.earned.count) earned"', '"unlock: closed"', '"unlock: met again"', '"unlock: an achievement"'):
        assert mark in marks, mark
    for mark in marks:
        for taken in re.findall(r"\\\((.*?)\)", mark):
            assert taken == "unlock.earned.count", mark


def test_the_achievements_a_meeting_earns_are_the_servers_badges():
    rules = json.loads((REPO / "web" / "achievements.json").read_text())
    unlock = sources()["Unlock.swift"]
    badges = unlock.split("enum MeetingBadges {")[1].split("\n}\n")[0]
    # The collection's milestones, the file's, in its order.
    milestones = re.findall(r'\("([a-z-]+)", (\d+)\)', badges.split("static let milestones")[1].split("= [")[1].split("]")[0])
    assert [(b, int(n)) for b, n in milestones] == [(b, r["cats"]) for b, r in rules["badges"].items() if "cats" in r]
    assert [b for b, _ in milestones] == ["meet-cute", "high-five", "purrfect-ten", "clowder-keeper"]
    # Every campus cat: worked out when asked on the server, by its id.
    assert 'static let everyCat = "every-whisker"' in badges and rules["badges"]["every-whisker"] == {}
    handler = (REPO / "src" / "app" / "handler.py").read_text().split("def _get_achievements(")[1].split("\ndef ")[0]
    assert '"every-whisker": bool(campus) and set(campus) <= met' in handler
    # One cat on ten different days, the file's number.
    assert 'static let whisperer = "cat-whisperer"' in badges
    assert f"static let whispererDays = {rules['badges']['cat-whisperer']['days']}" in badges
    # A milestone is crossed by this cat, never one already passed.
    assert "milestones.filter { before < $0.cats && $0.cats <= after }" in badges
    assert "if total > 0, before < total, after >= total {" in badges
    # Shown by the names the pop-up has (held to web/i18n/en.json and the
    # file by test_the_levels_badges_and_rules_are_the_servers_with_the_web_apps_words):
    # after the cat on the unlock, or as a toast on a cat met again.
    view = unlock_parts()["view"]
    assert "let known = unlock.earned.compactMap { AchievementsWords.badge($0) }" in view
    assert view.index("card\n") < view.index("earned\n")
    assert 'Text(UnlockWords.achievement(badge.name))' in view and '.accessibilityIdentifier("unlock.achievement.\\(badge.id)")' in view
    met = unlock_parts()["met"]
    assert "let badge = earned.compactMap({ AchievementsWords.badge($0)?.name }).first" in met
    assert 'Label(UnlockWords.achievement(award), systemImage: "trophy.fill")' in met
    page = sources()["AchievementsView.swift"]
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    for badge in ("meet-cute", "high-five", "purrfect-ten", "clowder-keeper", "every-whisker"):
        assert f'Known(id: "{badge}", name: "{words[f"badge.{badge}"]}", how: "{words[f"badge.{badge}.how"]}"' in page, badge


def test_the_collection_shows_how_far_along_and_shines_a_cat_just_unlocked():
    view = sources()["CollectionView.swift"]
    grid = view.split("struct CollectionGrid: View {")[1].split("\n}\n")[0]
    # "N of M cats" and a bar of the same numbers, VoiceOver hearing the words.
    assert grid.index('.accessibilityIdentifier("collection.count")') < grid.index(
        "ProgressView(value: Double(CatCollection.collected(cats, met: met)), total: Double(cats.count))"
    )
    # A cat unlocked on this phone shines the first time its slot is seen
    # filled: the server's answer fills it, as ever, and nothing is counted
    # on the phone for the slot.
    met_branch = grid.split("if let times = slot.met {")[1].split("} else {")[0]
    assert ".onAppear {\n                                CollectionMemory.shared.seen(slot.cat.id)\n                            }" in met_branch
    slot = view.split("private struct MetSlot: View {")[1].split("\n}\n")[0]
    assert ".modifier(Shine(playing: fresh))" in slot and "var fresh = false" in slot
    unmet = view.split("private struct UnmetSlot: View {")[1].split("\n}\n")[0]
    assert "Shine" not in unmet
    memory = unlock_parts()["memory"]
    assert "fresh.insert(cat.id)" in unlock_parts()["meeting"] and "fresh.remove(catId)" in memory


# ------------------------------------------------------- Cats, the name poll


def test_the_poll_goes_by_the_routes_of_the_api():
    # docs/app-plan/04-api.md: GET and POST /cats/{catId}/names, PUT and
    # DELETE /cats/{catId}/vote, each answering the poll as it now is.
    # Named for the trail by kind, never by the address.
    live = sources()["Backend.swift"].split("final class StandInBackend")[0]
    assert 'call("GET", "/cats/\\(Auth.encode(catId))/names", as: "names")' in live
    assert 'call("POST", "/cats/\\(Auth.encode(catId))/names", body: ["name": name], as: "suggest")' in live
    assert 'call("PUT", "/cats/\\(Auth.encode(catId))/vote", body: ["nameKey": nameKey], as: "vote")' in live
    assert 'call("DELETE", "/cats/\\(Auth.encode(catId))/vote", as: "unvote")' in live
    protocol = live.split("protocol Backend {")[1].split("\n}\n")[0]
    for call in (
        "func names(catId: String) async throws -> Poll",
        "func suggest(catId: String, name: String) async throws -> Poll",
        "func vote(catId: String, nameKey: String) async throws -> Poll",
        "func unvote(catId: String) async throws -> Poll",
    ):
        assert call in protocol, call
    plan = (REPO / "docs" / "app-plan" / "04-api.md").read_text()
    for route in (
        "| `GET /cats/{catId}/names` |",
        "| `POST /cats/{catId}/names` |",
        "| `PUT /cats/{catId}/vote` |",
        "| `DELETE /cats/{catId}/vote` |",
    ):
        assert route in plan, route


def test_the_poll_is_read_field_by_field_as_the_server_writes_it():
    import ast

    handler = (REPO / "src" / "app" / "handler.py").read_text()
    tree = ast.parse(handler)
    view = next(n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == "_names_view")
    sent = {k.value for n in ast.walk(view) if isinstance(n, ast.Dict) for k in n.keys if isinstance(k, ast.Constant)}
    reader = sources()["Models.swift"].split("static func poll(_ json")[1].split("static func page(")[0]
    for key in ("name", "nameSource", "options", "total", "locked"):
        assert key in sent, key
        assert f'json["{key}"]' in reader, key
    for key in ("nameKey", "name", "votes", "leading", "mine"):
        assert key in sent, key
        assert f'option["{key}"]' in reader, key
    # The member's own pending name is marked by the keyword `pending`.
    assert "pending=True" in handler.split("def _names_view")[1].split("def _get_names")[0]
    assert 'option["pending"]' in reader
    # A total the server did not send is nil, never a zero.
    assert 'total: number(json["total"])' in reader


def test_the_poll_uses_the_web_apps_words():
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    poll = sources()["NamePoll.swift"].split("enum PollWords {")[1].split("\n}\n")[0]
    for key in (
        "title",
        "lead",
        "leading",
        "checking",
        "suggest",
        "suggestButton",
        "suggested",
        "notAccepted",
        "tryAgain",
        "slowDown",
    ):
        assert f"static let {key} = {json.dumps(words['poll.' + key])}" in poll, key
    assert words["poll.locked"] == "The people who look after the cats have set the name: {name}. The poll goes on."
    assert '"The people who look after the cats have set the name: \\(name). The poll goes on."' in poll
    assert words["poll.votes"] == {"one": "{count} vote", "other": "{count} votes"}
    assert 'count == 1 ? "1 vote" : "\\(count) votes"' in poll
    assert words["error.generic"] == "Something went wrong: {message}"
    assert '"Something went wrong: \\(message)"' in poll
    # The page's name follows the poll's answer, the vote just cast with it.
    assert "CatHero.name(detail.cat, poll: poll.poll)" in sources()["CatView.swift"]


def test_the_poll_says_each_refusal_in_the_web_apps_words_never_as_a_code():
    poll = sources()["NamePoll.swift"].split("final class PollModel")[1].split("struct NamePollSection")[0]
    send = poll.split("private func send(")[1].split("private func isUnvote")[0]
    # The web app's REFUSED in poll.js, word for word.
    refused = (REPO / "web" / "social" / "poll.js").read_text().split("export const REFUSED = {")[1].split("};")[0]
    for code, key in (("not_accepted", "notAccepted"), ("try_again", "tryAgain"), ("rate_limited", "slowDown")):
        assert f'{code}: "poll.{key}"' in refused, code
        assert f'"{code}"' in send and f"note = PollWords.{key}" in send, code
    # The poll changed: it is read again before the words are said.
    changed = send.split('case "try_again", "gone":')[1].split("case ")[0]
    assert changed.index("await read()") < changed.index("note = PollWords.tryAgain")
    # Nothing is drawn but the server's answer.
    assert "poll = now" in send and "moved(" not in poll


def test_the_terms_come_before_a_vote_or_a_suggestion_and_not_before_taking_one_back():
    poll = sources()["NamePoll.swift"].split("final class PollModel")[1].split("struct NamePollSection")[0]
    send = poll.split("private func send(")[1].split("private func isUnvote")[0]
    assert "if changed || !isUnvote(write) {" in send
    assert "guard try await session.termsFirst(changed: changed) else { return false }" in send
    # A refusal for the terms asks once more instead of showing the code.
    assert 'case "terms_required" where !changed:' in send
    # The stand-in refuses a vote and a suggestion without them, and asks
    # nothing to take a vote back, as the API (`_unvote`).
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    for call in ("func suggest(catId", "func vote(catId"):
        assert "try termsFirst()" in stand_in.split(call)[1].split("    func ")[0], call
    assert "termsFirst" not in stand_in.split("func unvote(catId")[1].split("    func ")[0]
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert "require_terms" not in handler.split("def _unvote(")[1].split("\ndef ")[0]


def test_the_poll_is_built_on_the_systems_own_controls():
    page = sources()["CatView.swift"]
    assert "NamePollSection(model: poll)" in page
    assert "PollModel(world: world, session: session, catId: catId)" in page
    poll = sources()["NamePoll.swift"]
    section = poll.split("struct NamePollSection: View {")[1]
    # §7: "Suggest a name" is a large glass button, and the name is asked
    # in the system's alert with a text field; rows of 48 pt.
    for control in (".buttonStyle(.glass)", ".controlSize(.large)", ".alert(PollWords.suggest, isPresented: $asking) {", "TextField(PollWords.suggest, text: $typed)", ".buttonStyle(.plain)", "minHeight: 48"):
        assert control in section, control
    # Hidden once the cat has its final name; a total the server left out
    # is left out.
    assert "if let poll = model.poll, poll.locked == nil {" in section
    assert "if let total = poll.total {" in section
    # No share before the member has voted, none for a name still being
    # checked, none with no total.
    share = section.split("static func share(")[1].split("\n    }\n")[0]
    assert "guard poll.options.contains(where: \\.mine), !option.pending, let total = poll.total, total > 0 else {" in share
    # The member's choice is orange with a check; no hex colour.
    row = poll.split("private struct PollRow: View {")[1]
    assert "if option.mine {\n                    Image(systemName: \"checkmark.circle.fill\")" in row
    assert "Color.orange" in row and "#" not in row
    # The field takes what the server takes: 24 characters as it counts.
    assert "ScanFlow.cut(now, to: ScanFlow.nameLimit)" in poll
    assert "NAME_MAX = 24" in (REPO / "src" / "common" / "polls.py").read_text()


def test_the_stand_in_poll_has_what_the_pictures_need():
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    polls = stand_in.split("private static let madeUpPolls")[1].split("    ]\n")[0]
    mitzi = polls.split('"c1": [')[1].split("],")[0]
    # Three options: one leads, one is the member's own name being checked.
    assert mitzi.count("Option(") == 3 and mitzi.count("pending: true") == 1
    assert 'Option(key: "mitzi", name: "Mitzi", votes: 5' in mitzi


def test_the_trail_marks_the_poll_and_never_a_name_a_key_or_a_cat():
    poll = sources()["NamePoll.swift"]
    for line in ('"poll: voted"', '"poll: vote taken back"', '"poll: suggested, \\(state)"'):
        assert line in poll, line
    assert 'world.trail.mark("poll: \\(write.kind) refused (\\(status))")' in poll
    marks = re.findall(r"trail\.mark\((.*)\)", poll)
    assert len(marks) == 2, marks
    for mark in marks:
        for taken in re.findall(r"\\\((.*?)\)", mark):
            for who in ("catId", "name", "key", "typed", "option"):
                assert who not in taken, mark
    # What a suggestion's line says of the answer: its state, never which.
    done = poll.split("private static func done(")[1].split("\n}\n")[0]
    assert "nameKey" not in done and ".name" not in done
    # The walk reads them back, with the made-up server's record.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    assert '["vote pilpel", "vote mitzi from pilpel", "unvote mitzi"]' in tests
    assert '["suggest Hummus, new"]' in tests
    assert 'naming.launchArguments = ["-uiTesting", "-look", look, "-termsRequired"]' in tests
    missing = (SWIFT / "README.md").read_text().split("## Not here yet")[1]
    assert "name poll" not in missing


# ------------------------------------------------------------- the profile


def test_the_profile_goes_by_the_routes_of_the_api():
    code = sources()
    live = code["Backend.swift"].split("final class StandInBackend")[0]
    # docs/app-plan/04-api.md, the rows PATCH /me, PUT /me/username,
    # GET /me/posts and DELETE /me, word for word.
    assert 'call("PATCH", "/me", body: ["displayName": displayName], as: "rename")' in live
    assert 'call("PUT", "/me/username", body: ["username": username], as: "username")' in live
    assert 'call("GET", "/me/posts", as: "my posts")' in live
    assert 'call("DELETE", "/me", body: ["confirm": confirm], as: "delete account")' in live
    assert '(json["deleting"] as? Bool) == true' in live
    # What the app sends as `confirm` is the one word the server takes.
    assert code["Session.swift"].count('deleteAccount(confirm: "delete")') == 1
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    for route in (
        '("PATCH", r"^/api/v1/me$", _update_me, "user")',
        '("DELETE", r"^/api/v1/me$", _delete_me, "user")',
        '("PUT", r"^/api/v1/me/username$", _choose_username, "user")',
    ):
        assert route in handler, route
    assert "_my_posts" in handler and r"/api/v1/me/posts$" in handler
    assert 'if body.get("confirm") != "delete":' in handler and 'return {"deleting": True}' in handler
    api = (REPO / "docs" / "app-plan" / "04-api.md").read_text()
    for row in ("| `PATCH /me` |", "| `PUT /me/username` |", "| `GET /me/posts` |", "| `DELETE /me` |"):
        assert row in api, row


def test_the_account_and_a_post_are_read_as_the_server_writes_them():
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert '"namePending": bool(user.get("pendingName"))' in handler
    # Only its author is told a post waits for a new cat: its proposal.
    assert 'card["proposal"] = {' in handler and '"status": proposal["status"],' in handler
    assert '"status": "open",' in handler
    models = sources()["Models.swift"]
    assert 'namePending: (json["namePending"] as? Bool) ?? false' in models
    assert 'heldForNewCat: text((json["proposal"] as? [String: Any])?["status"]) == "open"' in models


def test_the_profile_uses_the_web_apps_words_and_the_plans_for_deleting():
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    profile = sources()["ProfileView.swift"]
    for name, key in (
        ("name", "profile.name"),
        ("nameLabel", "profile.nameLabel"),
        ("namePlaceholder", "profile.namePlaceholder"),
        ("nameChecking", "profile.nameChecking"),
        ("nameLimit", "profile.nameLimit"),
        ("username", "profile.username"),
        ("usernameSaved", "profile.usernameSaved"),
        ("usernameTaken", "profile.usernameTaken"),
        ("usernameRule", "profile.usernameRule"),
        ("usernameLimit", "profile.usernameLimit"),
        ("myPosts", "home.myPosts"),
    ):
        assert f'static let {name} = "{words[key]}"' in profile, name
    # The web app has no deletion yet: the plan's sentence (D14), and that
    # the photos stay, with nothing that points to the person.
    decisions = (REPO / "docs" / "app-plan" / "DECISIONS.md").read_text()
    said = '"Your posts, badges, points and friends will be removed for\ngood."'
    assert said in decisions and "nothing left that points to the person" in decisions
    body = re.search(r'static let deleteBody = "([^"]+)"', profile)[1]
    assert body.startswith("Your posts, badges, points and friends will be removed for good. ")
    assert "cat photos you took stay" in body and "nothing left that points to you" in body
    mine = sources()["MyPostsView.swift"]
    assert f'static let none = "{words["home.noPosts"]}"' in mine
    assert f'static let failed = "{words["home.postsFailed"]}"' in mine
    # A post's state, as the web app says it.
    models = sources()["Models.swift"]
    for state in ("pending", "hidden", "removed"):
        assert f'case "{state}": return "{words["post.state." + state]}"' in models, state
    assert f'return "{words["post.waitingNewCat"]}"' in models
    # The sentence the sign-in screen says after.
    assert 'nonisolated static let deletedNote = "Your account is being deleted."' in sources()["Session.swift"]


def test_the_profile_says_each_refusal_in_the_web_apps_words_never_as_a_code():
    profile = sources()["ProfileView.swift"]
    words = profile.split("static func words(")[1].split("private func setNote")[0]
    # `said` in the web app's Profile, code for code.
    web = (REPO / "web" / "social" / "home.js").read_text().split("const said = {")[1].split("};")[0]
    for code, name in (
        ("rate_limited", "usernameLimit"),
        ("name_taken", "usernameTaken"),
        ("bad_username", "usernameRule"),
    ):
        assert f"{code}:" in web and f'case "{code}"' in words and f"ProfileWords.{name}" in words, code
    assert "ProfileWords.nameLimit" in words
    # A name refused is put back as it was; a username refused keeps what
    # was typed, under its reason.
    commit = profile.split("private func commit(")[1].split("private var noteShown")[0]
    assert "if field == .name && !saved {" in commit and "name = session.me?.displayName ?? now" in commit
    assert "username = " not in commit.split("sending = field")[1]


def test_a_field_finished_while_the_other_is_sent_waits_and_is_not_dropped():
    # The username finished while the name is on its way is sent once the
    # name is answered, against the account that answer left; the same
    # field again ("done", then leaving it) sends nothing more.
    profile = sources()["ProfileView.swift"]
    assert "@State private var waiting: ProfileModel.Field?" in profile
    commit = profile.split("private func commit(")[1].split("private var noteShown")[0]
    busy = commit.split("guard sending == nil else {")[1].split("return\n")[0]
    assert "if sending != field {" in busy and "waiting = field" in busy
    assert "let account = session.me ?? me" in commit
    answered = commit.split("let saved = await model.save(field, typed)")[1]
    assert "sending = nil" in answered
    assert answered.index("sending = nil") < answered.index("if let next = waiting {")
    assert "waiting = nil" in answered and "commit(next)" in answered


def test_the_name_and_the_username_ask_for_the_terms_and_deleting_does_not():
    profile = sources()["ProfileView.swift"]
    save = profile.split("func save(_ field: Field")[1].split("static func words(")[0]
    assert "guard try await session.termsFirst(changed: changed) else { return false }" in save
    assert 'if refusal?.code == "terms_required" && !changed {' in save
    delete = profile.split("func deleteAccount() async {")[1]
    assert "termsFirst" not in delete
    session = sources()["Session.swift"].split("func deleteAccount() async throws {")[1].split("private func endDeleted")[0]
    assert "termsFirst" not in session
    # The server: the name and the username need them, deleting does not.
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert "require_terms(user)" in handler.split("def _choose_username(")[1].split("\ndef ")[0]
    assert "require_terms(user)" in handler.split("def _update_me(")[1].split("\ndef ")[0]
    assert "require_terms" not in handler.split("def _delete_me(")[1].split("\ndef ")[0]
    # The stand-in refuses the two without them, as the API.
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    for call in ("func rename(", "func chooseUsername("):
        assert "try termsFirst()" in stand_in.split(call)[1].split("    func ")[0], call


def test_an_account_being_deleted_ends_the_session_with_its_own_sentence():
    code = sources()
    live = code["Backend.swift"].split("final class StandInBackend")[0]
    gone = live.split('if status == 403 && (json["code"] as? String) == "gone" {')[1].split("}")[0]
    assert "auth.accountGone()" in gone and "Session.deletedNote" in gone
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert 'raise ApiError(403, "this account is being deleted", code="gone")' in handler
    session = code["Session.swift"]
    assert "world.gate.onGone = { [weak self] in" in session
    ended = session.split("private func endDeleted()")[1].split("\n    }\n")[0]
    for step in ("world.gate.signOut()", "world.outbox.dropEverything()", "phase = .signedOut(note: Session.deletedNote)"):
        assert step in ended, step
    assert "error.status == 403 && error.code == \"gone\"" in session
    # A screen says nothing of its own over it: the feed's test for an
    # ended sign-in counts the account going too.
    assert "return refusal.status == 401 || Session.isGone(refusal)" in code["FeedView.swift"]
    # The upload queue and the kept flow leave the phone.
    drop = code["Outbox.swift"].split("func dropEverything()")[1].split("\n    }\n")[0]
    for part in ("index = Index()", "flow = nil", "try? FileManager.default.removeItem(at: folder)"):
        assert part in drop, part
    assert "var onGone: (() -> Void)? { get set }" in code["Auth.swift"]


def test_my_posts_says_each_state_and_deletes_as_the_feed_does():
    mine = sources()["MyPostsView.swift"]
    for state in ("case .loading:", "case .failed(let why):", "case .loaded:", "model.posts.isEmpty"):
        assert state in mine, state
    assert 'Button("Try again")' in mine
    assert "FeedModel(world: world, session: session, source: .mine)" in mine
    assert "PostCard(post: post, world: world, model: model)" in mine
    assert ".postActions(model, world: world)" in mine
    feed = sources()["FeedView.swift"]
    assert "case .mine:\n            try await world.backend.myPosts()" in feed
    assert "if let words = post.stateWords {" in feed
    # The mark is one element read as its words: on a bare Label the
    # identifier reached the symbol, which answered "Clock".
    mark = feed.split("if let words = post.stateWords {")[1].split('.accessibilityIdentifier("post.state.')[0]
    assert ".accessibilityElement(children: .ignore)" in mark
    assert ".accessibilityLabel(words)" in mark
    # The stand-in's member has one public post and one being checked.
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    my_posts = stand_in.split("func myPosts()")[1].split("    func ")[0]
    assert 'state: "visible"' in my_posts and "madeUp.filter(\\.mine)" in my_posts
    made_up = stand_in.split("private var madeUp: [Post]")[1]
    assert made_up.count("mine: true") == 1 and 'state: "pending"' in made_up


def test_a_posts_card_shows_no_place_even_where_the_server_sends_one():
    # Issue 174 showed the area a post was met in after its time; the v4
    # design (docs/ui-v4-spec.md, §1, §5; #230) shows no place name
    # anywhere: the card's line is the time alone. The server still sends
    # `region` to the author and their friends, and the app still reads it.
    code = sources()
    models = code["Models.swift"]
    assert "region: text(json[\"region\"])" in models
    assert '"region": p.get("regionId")' in (REPO / "src" / "app" / "handler.py").read_text()
    feed = code["FeedView.swift"]
    card = feed.split("struct PostCard: View {")[1]
    when = card.split("private var when: some View {")[1].split("\n    }\n")[0]
    assert "Text(under)" in when
    assert '.accessibilityIdentifier("post.when.\\(post.id)")' in when
    for place in ("post.area", "post.region", "mappin", "Campus.places", "PlaceLabelStyle"):
        assert place not in card, place
    # The stand-in still sends areas: a known one, an unknown one, none.
    stand_in = code["Backend.swift"].split("final class StandInBackend")[1]
    made_up = stand_in.split("private var madeUp: [Post]")[1].split("\n    }\n")[0]
    regions = re.findall(r'region: "([^"]+)"', made_up)
    known = {r["id"] for r in json.loads((REPO / "web" / "regions.json").read_text())["regions"]}
    assert len(regions) == 2 and made_up.count("Post(") == 3
    assert regions[0] in known and regions[1] not in known
    # The walk finds none of them on Home: not the name, not the raw id.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    assert '"A place\'s name is on Home. ' in tests
    assert 'find(app, "post.when.p2")' in tests and 'find(app, "post.when.p3")' in tests
    assert '"Aranne Library", "old-quad"]' in tests
    # The README no longer says the card shows it.
    readme = (SWIFT / "README.md").read_text()
    assert "A post's card says where the cat was met" not in readme


def test_the_trail_gains_no_place_from_a_posts_card():
    # The card shows a place the server sent; the trail says nothing of it.
    feed = sources()["FeedView.swift"]
    for mark in re.findall(r"trail\.mark\((.*)\)", feed):
        assert "area" not in mark and "region" not in mark, mark


def test_the_profile_is_built_on_the_systems_own_controls():
    profile = sources()["ProfileView.swift"]
    for control in ("List {", "TextField(ProfileWords.namePlaceholder", "TextField(ProfileWords.username", ".alert(ProfileWords.deleteTitle", "NavigationLink {"):
        assert control in profile, control
    # One glass surface, the pencil on the photo (docs/ui-v4-spec.md,
    # §16a), and it is the system's: no material, no blur.
    assert profile.count(".glassEffect(") == 1 and ".glassEffect(.regular, in: .circle)" in profile
    assert ".buttonStyle(.glass" not in profile
    assert "Material" not in profile and ".blur(" not in profile
    # Pushed from Social's pill: no stack of its own, the tab bar stays.
    assert "NavigationStack" not in profile and ".toolbar(.hidden" not in profile
    assert "ProfileView(world: world, session: session, me: account)" in sources()["SocialView.swift"]
    # Name and username are typed in place, under the photo.
    header = profile.split("private var header: some View {")[1].split("\n    }\n")[0]
    assert header.index("photoMenu") < header.index("nameField") < header.index("usernameField")
    assert ".font(.largeTitle.bold())" in profile.split("private var nameField: some View {")[1].split("\n    }\n")[0]
    # Delete account is last in the list, and destructive.
    rows = profile.split("List {")[1].split(".navigationTitle(")[0]
    assert re.sub(r"[\s}]+$", "", rows).endswith('.accessibilityIdentifier("profile.delete-account")')
    assert "Button(role: .destructive) {" in rows.split("profile.sign-out")[1]
    assert "struct ProfileView" not in sources()["RootView.swift"]


def test_the_trail_marks_the_profile_and_never_a_name_or_an_id():
    code = sources()
    profile, session = code["ProfileView.swift"], code["Session.swift"]
    for line in (
        'world.trail.mark("profile: \\(field.rawValue) saved")',
        'world.trail.mark("profile: \\(field.rawValue) refused (\\(why))")',
        'world.trail.mark("account: delete asked")',
        'world.trail.mark("account: delete cancelled")',
    ):
        assert line in profile, line
    assert 'world.trail.mark("account: deleting")' in session
    for mark in re.findall(r"trail\.mark\((.*)\)", profile):
        for taken in re.findall(r"\\\((.*?)\)", mark):
            assert taken in ("field.rawValue", "why", "status", "kb"), mark
    # The walk reads them back, with the made-up server's record.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    for line in ('"profile: name saved"', '"profile: username refused (name_taken)"', '"account: delete asked"', '"account: deleting"'):
        assert line in tests, line


def test_the_walk_deletes_the_account_once_and_cancel_sends_nothing():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    walk = tests.split("private func walk(")[1].split("\n    private func ")[0]
    # In the account's walk, in the launch that accepted the terms (#154).
    account = tests.split("private func account(")[1].split("\n    private func ")[0]
    assert "profile(naming, look: look)" in account
    assert "profile(" not in walk
    profile = tests.split("private func profile(")[1].split("\n    private func ")[0]
    assert profile.index('answer(asked, "Cancel")') < profile.index('answer(asked, "Delete account")')
    assert 'XCTAssertFalse(served(cancelled).contains { $0.hasPrefix("delete me") }' in profile
    assert '["delete me confirm delete"]' in profile
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    assert 'keep("delete me confirm \\(confirm)")' in stand_in
    # Each picture the issue asks for, in both looks.
    for name in ("profile-name-pending", "profile-username-taken", "my-posts", "delete-account", "signed-out-deleted"):
        assert f'keep(app, "{name}-\\(look)")' in profile, name
    assert 'keep(app, "profile-\\(look)")' in walk
    # Behind the system's dialog the screen is dimmed, as for the terms.
    assert 'name.hasPrefix("delete-account-")' in tests
    # The sentence is over XCUITest's 128 characters for an identifier:
    # it is found by its label.
    assert 'asked.staticTexts[sentence]' not in profile
    assert 'NSPredicate(format: "label == %@", sentence)' in profile
    # My posts is mostly photos; its light bar is lower, still far above dark.
    assert 'let photos = name.hasPrefix("my-posts-")' in tests


# ------------------------------------------------------- the profile photo


def test_the_profile_photo_is_made_with_the_web_apps_and_the_servers_numbers():
    # web/social/avatar.js and src/common/media.py: a square of 512 px at
    # most, a JPEG of 200,000 bytes at most, the quality stepped down the
    # same way, and the same segments refused.
    avatar = sources()["Avatar.swift"]
    web = (REPO / "web" / "social" / "avatar.js").read_text()
    media = (REPO / "src" / "common" / "media.py").read_text()
    side = re.search(r"const SIDE = (\d+);", web)[1]
    most = re.search(r"const MAX_BYTES = ([\d_]+);", web)[1]
    qualities = re.search(r"const QUALITIES = \[([^\]]+)\];", web)[1]
    smallest = re.search(r"side >= (\d+);", web)[1]
    assert f"static let side = {side}" in avatar and side == "512"
    assert f"static let maxBytes = {most}" in avatar and most == "200_000"
    assert f"AVATAR_MAX_BYTES = {most}" in media
    assert f"static let qualities: [Double] = [{qualities}]" in avatar
    assert f"static let smallest = {smallest}" in avatar
    assert 'static let type = "image/jpeg"' in avatar and 'AVATAR_TYPE = "image/jpeg"' in media
    assert 'canvas.toBlob(resolve, "image/jpeg", quality)' in web
    assert "UTType.jpeg.identifier" in avatar.split("private static func encode(")[1]
    markers = re.search(r"_METADATA_MARKERS = \{([^}]+)\}", media)[1]
    assert '0xE1: "EXIF or XMP", 0xED: "IPTC"' in markers
    assert 'static let metadata: [UInt8: String] = [0xE1: "EXIF or XMP", 0xED: "IPTC"]' in avatar
    # Cut to a centred square, turned upright, drawn anew, and checked the
    # way the server will check it before it is sent. Core Graphics and
    # ImageIO, no third-party code.
    assert "kCGImageSourceCreateThumbnailWithTransform: true" in avatar
    assert "image.cropping(to: CGRect(" in avatar and "(image.width - cut) / 2" in avatar
    assert "jpeg.count <= maxBytes, problem(jpeg) == nil" in avatar
    assert "edge = Int((Double(edge) * 0.75).rounded())" in avatar and "side = Math.round(side * 0.75)" in web
    imports = set(re.findall(r"^import (\w+)$", avatar, flags=re.MULTILINE))
    assert imports == {"CoreGraphics", "Foundation", "ImageIO", "UniformTypeIdentifiers"}, imports
    # The stand-in hands the screen a picture with made-up EXIF, TIFF and
    # GPS in it, larger than a profile photo and not square.
    drawn = sources()["Photos.swift"].split("static func cameraFile(")[1]
    for part in ("kCGImagePropertyExifDictionary", "kCGImagePropertyGPSDictionary", "kCGImagePropertyTIFFDictionary"):
        assert part in drawn, part
    assert "CGSize(width: 1200, height: 900)" in drawn


def test_the_profile_photo_goes_by_the_three_routes_and_removing_by_the_fourth():
    code = sources()
    live = code["Backend.swift"].split("final class StandInBackend")[0]
    # docs/app-plan/04-api.md, the three avatar rows, as web/social/data.js
    # calls them: the file last in the presigned POST.
    assert 'call("POST", "/me/avatar", body: [:], as: "avatar")' in live
    assert 'call("POST", "/me/avatar/\\(Auth.encode(avatarId))/complete", body: [:], as: "avatar complete")' in live
    assert 'call("DELETE", "/me/avatar", as: "remove avatar")' in live
    assert "LiveBackend.form(target.fields, data: jpeg, boundary: boundary)" in live
    upload = live.split("final class LiveBackend")[1].split("func uploadAvatar(")[1].split("func completeAvatar(")[0]
    assert "request.timeoutInterval = 20" in upload
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert '("POST", r"^/api/v1/me/avatar$", _start_avatar, "user")' in handler
    assert "/complete$\",\n        _complete_avatar," in handler
    assert '("DELETE", r"^/api/v1/me/avatar$", _remove_avatar, "user")' in handler
    assert 'return {"avatarId": avatar_id, "upload": upload}' in handler
    api = (REPO / "docs" / "app-plan" / "04-api.md").read_text()
    for row in ("| `POST /me/avatar` |", "| `POST /me/avatar/{avatarId}/complete` |", "| `DELETE /me/avatar` |"):
        assert row in api, row
    web = (REPO / "web" / "social" / "data.js").read_text()
    assert 'post("/v1/me/avatar")' in web and 'del("/v1/me/avatar")' in web
    # The account says a new photo waits to be checked.
    assert '"avatarPending": bool(user.get("pendingAvatarKey"))' in handler
    assert 'avatarPending: (json["avatarPending"] as? Bool) ?? false' in code["Models.swift"]
    # The three calls in order, then the account is the session's.
    send = code["ProfileView.swift"].split("func sendPhoto() async {")[1].split("static func photoWords(")[0]
    assert send.index("backend.startAvatar()") < send.index("backend.uploadAvatar(") < send.index("backend.completeAvatar(")
    assert send.index("backend.completeAvatar(") < send.index("session.update(now)")


def test_the_terms_come_before_a_photo_and_not_before_removing_one():
    code = sources()
    profile = code["ProfileView.swift"]
    send = profile.split("func sendPhoto() async {")[1].split("static func photoWords(")[0]
    assert send.index("session.termsFirst(changed: changed)") < send.index("backend.startAvatar()")
    assert 'if code == "terms_required" && !changed {' in send
    remove = profile.split("func removePhoto() async {")[1].split("/// \"Delete account\", confirmed.")[0]
    assert "termsFirst" not in remove
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert "require_terms(user)" in handler.split("def _start_avatar(")[1].split("\ndef ")[0]
    assert "require_terms" not in handler.split("def _remove_avatar(")[1].split("\ndef ")[0]
    stand_in = code["Backend.swift"].split("final class StandInBackend")[1]
    assert "try termsFirst()" in stand_in.split("func startAvatar(")[1].split("    func ")[0]
    assert "termsFirst" not in stand_in.split("func removeAvatar(")[1].split("    func ")[0]
    # Removing asks first, with the system's alert.
    assert ".alert(ProfileWords.photoRemoveTitle, isPresented: $removeAsked) {" in profile


def test_the_profile_photo_uses_the_web_apps_words_and_never_a_code():
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    profile = sources()["ProfileView.swift"]
    for name, key in (
        ("photoChange", "profile.photoChange"),
        ("photoMenu", "profile.photoMenu"),
        ("photoTake", "profile.photoTake"),
        ("photoChoose", "profile.photoChoose"),
        ("photoRemove", "profile.photoRemove"),
        ("photoSaved", "profile.photoSaved"),
        ("photoRemoved", "profile.photoRemoved"),
        ("photoChecking", "profile.photoChecking"),
        ("photoLimit", "profile.photoLimit"),
        ("photoBad", "profile.photoBad"),
    ):
        assert f'static let {name} = "{words[key]}"' in profile, name
    # The menu's words are the web app's (#225): "Take photo", then
    # "Choose from library".
    assert words["profile.photoTake"] == "Take photo"
    assert words["profile.photoChoose"] == "Choose from library"
    # A picture the server took says "Photo saved", as the web app's toast.
    send = profile.split("func sendPhoto() async {")[1].split("static func photoWords(")[0]
    assert send.index("session.update(now)") < send.index("photoSaid = ProfileWords.photoSaved")
    said = profile.split("static func photoWords(")[1].split("func removePhoto()")[0]
    assert 'case "bad_photo": ProfileWords.photoBad' in said
    assert 'case "rate_limited": ProfileWords.photoLimit' in said
    web = (REPO / "web" / "social" / "home.js").read_text().split("const photoPicked = ")[1].split("const removePhoto")[0]
    assert 'err.code === "rate_limited"' in web and 't("profile.photoBad")' in web
    # A picture the phone cannot open says so and sends nothing.
    choose = profile.split("func choosePhoto(_ file: Data?) async {")[1].split("func sendPhoto()")[0]
    unread = choose.split("guard let made else {")[1].split("}")[0]
    assert "photoNote = ProfileWords.photoBad" in unread and "return" in unread
    assert choose.index("guard let made else {") < choose.index("await sendPhoto()")
    # A failure to reach the server or storage keeps the picture for
    # "Try again"; a refusal for good does not.
    send = profile.split("func sendPhoto() async {")[1].split("static func photoWords(")[0]
    for_good = send.split('case "bad_photo", "rate_limited":')[1].split("default:")[0]
    assert "ready = nil" in for_good and "photoRetry" not in for_good
    assert "photoRetry = true" in send.split('case "bad_photo", "rate_limited":')[1].split("default:")[1]
    assert 'Button("Try again") {\n                    Task { await model.sendPhoto() }' in profile
    # Until the server takes the new one, the account (and its photo) is
    # not changed.
    assert send.count("session.update(") == 1


def test_the_profile_photo_is_the_systems_menu_and_picker():
    profile = sources()["ProfileView.swift"]
    menu = profile.split("private var photoMenu: some View {")[1].split("private var photoNotes")[0]
    assert "Menu {" in menu and "if me.avatar != nil {" in menu
    assert menu.index("ProfileWords.photoTake") < menu.index("ProfileWords.photoChoose") < menu.index("ProfileWords.photoRemove")
    # "Take photo" only where there is a camera, or drawn photos for one.
    assert menu.index("if world.drawn || CameraView.available {") < menu.index("ProfileWords.photoTake")
    assert '.accessibilityIdentifier("profile.photo")' in menu
    assert ".photosPicker(isPresented: $picking, selection: $picked, matching: .images)" in profile
    assert "item.loadTransferable(type: Data.self)" in profile
    # Under UI tests there is no picker to drive: a drawn picture instead.
    choose = profile.split("private func choose() {")[1].split("\n    }\n")[0]
    assert "if world.drawn {" in choose and "DrawnPhotos.cameraFile(" in choose and "picking = true" in choose
    # "Take photo": the system's camera, or a drawn camera file, and the
    # picture goes the way a chosen one goes.
    take = profile.split("private func take() {")[1].split("\n    }\n")[0]
    assert "if world.drawn {" in take and "DrawnPhotos.cameraFile(" in take and "camera = true" in take
    assert "model.choosePhoto(file)" in take
    model = profile.split("func takePhoto(_ image: UIImage) async {")[1].split("func sendPhoto()")[0]
    assert "Pictures.jpeg(image)" in model and "Task.detached" in model and "await choosePhoto(file)" in model


def test_the_profile_photo_uses_the_camera_the_scan_uses_front_first():
    code = sources()
    camera = code["Camera.swift"]
    assert "struct CameraView: UIViewControllerRepresentable {" in camera
    assert "UIImagePickerController.isSourceTypeAvailable(.camera)" in camera
    assert "if front && UIImagePickerController.isCameraDeviceAvailable(.front) {" in camera
    assert "picker.cameraDevice = .front" in camera
    # Cancel says so, and then closes as a photo taken does.
    cancel = camera.split("func imagePickerControllerDidCancel(")[1]
    assert cancel.index("parent.cancelled()") < cancel.index("parent.close()")
    # One camera: not a copy in each screen.
    for name, text in code.items():
        if name != "Camera.swift":
            assert "struct CameraView" not in text, name
    # Scan has a live camera of its own (docs/ui-v4-spec.md, §12): many
    # photos in one session, which the system's picker cannot take. The
    # home's is the one started with the app; one over the tabs makes its
    # own.
    assert "@StateObject private var camera: CameraModel" in code["ScanView.swift"]
    assert "_camera = StateObject(wrappedValue: camera ?? CameraModel())" in code["ScanView.swift"]
    assert "CameraPreview(session: camera.session" in code["ScanView.swift"]
    assert "CameraView" not in code["ScanView.swift"]
    profile = code["ProfileView.swift"]
    cover = profile.split(".fullScreenCover(isPresented: $camera) {")[1].split(".alert(")[0]
    assert "CameraView(front: true, took:" in cover and "model.takePhoto(image)" in cover
    # The permission is the one the scan already asks with: nothing new.
    project = (SWIFT / "BGUCats.xcodeproj" / "project.pbxproj").read_text()
    assert "INFOPLIST_KEY_NSCameraUsageDescription" in project
    # "-noDrawn": the stand-in world with no drawn photos, as the walk's
    # launch with no camera.
    app = code["BGUCatsApp.swift"]
    assert 'drawn: !arguments.contains("-noDrawn")' in app
    assert "drawn: drawn," in app


def test_the_trail_marks_the_profile_photo_and_never_a_file_an_id_or_a_place():
    profile = sources()["ProfileView.swift"]
    for line in (
        'world.trail.mark("avatar: chosen")',
        'world.trail.mark("avatar: made ready, \\(kb) KB")',
        'world.trail.mark("avatar: refused (\\(why))")',
        'world.trail.mark("avatar: removed")',
        'world.trail.mark("avatar: could not be read")',
        'world.trail.mark("profile photo: camera")',
        'world.trail.mark("profile photo: taken")',
        'world.trail.mark("profile photo: camera cancelled")',
    ):
        assert line in profile, line
    live = sources()["Backend.swift"].split("final class StandInBackend")[0]
    assert 'trail.mark("api: avatar upload \\(status) in' in live
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    for line in ('"profile photo: camera"', '"profile photo: taken"', '"avatar: chosen"', '"avatar: made ready, "', '"avatar: refused (bad_photo)"', '"avatar: removed"'):
        assert line in tests, line


def test_the_walk_takes_a_photo_has_one_chosen_refused_and_removes_it():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    profile = tests.split("private func profile(")[1].split("\n    private func ")[0]
    for name in ("profile-photo-taken", "profile-photo-menu", "profile-photo-refused", "profile-photo-removed"):
        assert f'keep(app, "{name}-\\(look)")' in profile, name
    assert profile.index("profile-photo-taken") < profile.index("profile-photo-menu") < profile.index("profile-photo-refused")
    # Taken from the menu, "Take photo" first; then "Photo saved".
    assert profile.index('openMenu(photo, in: app, until: "Take photo")') < profile.index("takePhoto.tap()")
    assert profile.index("takePhoto.tap()") < profile.index('XCTAssertEqual(photoSaved.label, "Photo saved")') < profile.index("profile-photo-taken")
    assert profile.count('\\"Take photo\\" is not first in the menu.') == 2
    assert profile.index('item(app, "Choose from library").tap()') < profile.index("profile-photo-refused")
    # Without drawn photos the simulator has no camera, and no "Take photo",
    # a launch after Profile's in the account's test.
    account = tests.split("private func account(look: String) {")[1].split("\n    private func ")[0]
    assert account.index("profile(naming, look: look)") < account.index("profileWithNoCamera(look: look)")
    none = tests.split("private func profileWithNoCamera(look: String) {")[1].split("\n    private func ")[0]
    assert '"-noDrawn"' in none and 'until: "Choose from library"' in none
    assert 'XCTAssertFalse(item(app, "Take photo").exists' in none
    assert profile.index("profile-photo-refused") < profile.index("profile-photo-removed") < profile.index("profile.delete-account")
    # The three calls in order, once each, from the stand-in's record; and
    # what storage was sent, read from its bytes.
    assert '"avatar start 1", "avatar upload 1", "avatar complete 1"' in profile
    assert '"avatar complete 2 bad_photo", "avatar remove"' in profile
    for check in ('words[3], "jpeg"', "200_000", "sides.first, sides.last", "512", 'words[8], "none"'):
        assert check in profile, check
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    upload = stand_in.split("func uploadAvatar(")[1].split("    func ")[0]
    assert 'keep("avatar upload \\(number) \\(kind) \\(jpeg.count) bytes \\(size) metadata \\(metadata)")' in upload
    assert "Avatar.problem(jpeg) == nil" in upload and "Avatar.pixels(jpeg)" in upload
    # The open menu dims the screen behind it, as a dialog does.
    assert 'name.hasPrefix("profile-photo-menu-")' in tests


# ---------------------------------------- the global top and a person's page


def test_the_top_goes_by_the_route_of_the_api():
    # Social's list (the owner, 2026-12-02): `GET /top`, the route the
    # server has, word for word; a person's page and blocking as before.
    backend = sources()["Backend.swift"]
    live = backend.split("final class StandInBackend")[0]
    for call in (
        'Read.top(try await call("GET", "/top", as: "top"))',
        'call("GET", "/users/\\(Auth.encode(userId))", as: "person")',
        'call("GET", "/users/\\(Auth.encode(userId))/posts", cursor: cursor, as: "person posts")',
        'call("PUT", "/blocks/\\(Auth.encode(userId))", as: "block")',
    ):
        assert call in live, call
    assert "func top() async throws -> Top" in backend.split("protocol Backend {")[1].split("\n}\n")[0]
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    for route in (
        '("GET", r"^/api/v1/top$", _get_top, "user")',
        '("PUT", rf"^/api/v1/blocks/(?P<user_id>{ID})$", _block, "user")',
        '("GET", rf"^/api/v1/users/(?P<user_id>{ID})$", _get_user, "user")',
        '("GET", rf"^/api/v1/users/(?P<user_id>{ID})/posts$", _user_posts, "user")',
    ):
        assert route in handler, route
    api = (REPO / "docs" / "app-plan" / "04-api.md").read_text()
    for row in ("| `GET /top` |", "| `GET /users/{userId}` |", "| `GET /users/{userId}/posts` |", "| `PUT /blocks/{userId}`,"):
        assert row in api, row
    # The stand-in plays it, recorded by its kind alone.
    assert 'kept.append("top")' in backend.split("final class StandInBackend")[1]
    # A person's posts are a list of posts like the feed's.
    feed = sources()["FeedView.swift"]
    assert "case .person(let id):\n            try await world.backend.personPosts(userId: id, cursor: cursor)" in feed


def test_a_row_of_the_top_is_read_field_by_field_as_the_server_writes_it():
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    row = python_function(handler, "_top_row")
    assert "_person_brief(profile)" in row and '"points": points' in row and '"me": profile["userId"] == me' in row
    brief = python_function(handler, "_person_brief")
    for key in ('"userId"', '"username"', '"displayName"', '"avatar"'):
        assert key in brief, key
    assert 'entry["rank"] = rank' in python_function(handler, "_ranked")
    assert '"rank": None' in python_function(handler, "_my_place")
    assert 'return {"people": people, "me": mine}' in python_function(handler, "_get_top")
    models = sources()["Models.swift"]
    top = models.split("static func top(_ json: [String: Any]) -> Top {")[1].split("\n    }\n")[0]
    assert 'json["people"] as? [[String: Any]] ?? []' in top and 'json["me"] as? [String: Any]' in top
    entry = models.split("static func topEntry(_ row: [String: Any]) -> TopEntry? {")[1].split("\n    }\n")[0]
    for read in (
        'guard text(row["userId"]) != nil else { return nil }',
        "person: person(row)",
        'points: int(row["points"])',
        'rank: number(row["rank"])',
        'me: (row["me"] as? Bool) ?? false',
    ):
        assert read in entry, read
    # The member's own row is shown under the top only when not in it.
    assert "people.contains(where: \\.me) ? nil : me" in models
    # A name to show: the display name, or the username (the web app's
    # `displayName || username`).
    assert 'displayName.isEmpty ? (username ?? "") : displayName' in models


def test_people_use_the_web_apps_words():
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    people = sources()["People.swift"]
    for name, key in (
        ("block", "block.block"),
        ("blockTitle", "block.title"),
        ("blockButton", "block.button"),
        ("report", "report.report"),
        ("generic", "error.generic"),
        ("foundOne", ("person.found", "one")),
        ("foundOther", ("person.found", "other")),
        ("thisIsYou", "person.you"),
        ("posts", "person.posts"),
        ("noPosts", "person.noPosts"),
        ("gone", "person.gone"),
    ):
        said = words[key[0]][key[1]] if isinstance(key, tuple) else words[key]
        assert f'static let {name} = "{said}"' in people, name
    # The app's own: what blocking does, which says nothing of friends any
    # more; a person's menu for VoiceOver; the member's own row.
    assert 'static let blockBody = "You will not see each other\'s posts or pages. They are not told."' in people
    assert 'static let optionsFor = "Options for {name}"' in people and 'static let you = "You"' in people
    # The report sheet's title for a person is the web app's `report.title`.
    report = sources()["ReportView.swift"]
    assert words["report.title"] == "Report {name}"
    assert 'title = "Report \\(person.shownName)"' in report
    # Social's own words, the design's.
    social = sources()["SocialView.swift"]
    for name, said in (("title", "Social"), ("top", "Top"), ("catsMetOne", "{count} cat met"), ("catsMetOther", "{count} cats met")):
        assert f'static let {name} = "{said}"' in social, name


def test_nothing_of_friends_is_left_in_the_app():
    # The owner, 2026-12-02: "delete everything connected to friends". No
    # screen, call, type or word of them is left; the server's routes go
    # in a pull request of their own, and the app calls none of them.
    code = sources()
    for gone in ("FriendsView.swift", "InviteView.swift", "VoteCard.swift"):
        assert gone not in code, gone
    every = "\n".join(code.values())
    for word in (
        "/friends",
        "/invites",
        "/me/invite",
        "FriendsWords",
        "InviteWords",
        "FriendsPeriod",
        "NameVote",
        "removeFriend",
        "acceptInvite",
        "inviteCode",
        "friendSince",
        "mutual",
        "unfriended",
        "Podium",
        "add-friends",
    ):
        assert word not in every, word
    assert not re.search(r"\bFriend\b", every)
    # What is left of the word: a cat's trait ("friendly"), the plan's
    # sentence for deleting an account (D14, the owner's), and Scan's line
    # on sharing where a post was met, another pull request's file.
    left = {name for name, text in code.items() if re.search(r"(?i)friend(?!ly)", text)}
    assert left <= {"ProfileView.swift", "ScanScreens.swift"}, left
    # The UI tests ask for none of it.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    for gone in ("friend.u-", "friends.invite", "invite.field", "vote.option.", "podium.1\").waitForExistence", "testFriendsIn", "testInviteBeforeTermsIn"):
        assert gone not in tests, gone


def test_blocking_takes_a_person_off_at_once_and_asks_no_terms():
    code = sources()
    model = code["PersonView.swift"].split("final class PersonModel")[1]
    block = model.split("func block(_ person: Person) async {")[1].split("\n    }\n")[0]
    assert "termsFirst" not in block
    assert block.index("try await world.backend.block(userId: person.userId)") < block.index("People.post(person.userId, .blocked)")
    assert "left = true" in block
    # A block takes their posts off the lists on screen, and them off the
    # top; an unblock reads the top again.
    feed, social = code["FeedView.swift"], code["SocialView.swift"]
    assert "NotificationCenter.default.publisher(for: People.changed)" in feed
    assert "change.kind == .blocked" in feed and "model.keepApart(change.userId)" in feed
    assert "if change.kind == .blocked {\n                        top.drop(change.userId)" in social
    assert "Task { await top.load() }" in social
    assert "case blocked, unblocked" in code["People.swift"]
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert "require_terms" not in handler.split("def _block(")[1].split("\ndef ")[0]
    # The stand-in plays it, and leaves the blocked out of the feed and
    # the top.
    stand_in = code["Backend.swift"].split("final class StandInBackend")[1]
    assert 'kept.append("block \\(userId)")' in stand_in
    assert 'keep("report user \\(report.targetId) \\(report.reason.rawValue)")' in stand_in
    assert "!apart.contains($0.author.userId)" in stand_in.split("func feed(cursor:")[1].split("    func ")[0]
    assert "!blocked.contains($0.person.userId)" in stand_in.split("func top() async throws -> Top {")[1].split("\n    }\n")[0]


def test_the_trail_marks_the_top_and_people_and_never_a_name_or_an_id():
    code = sources()
    social, person, people, report = code["SocialView.swift"], code["PersonView.swift"], code["People.swift"], code["ReportView.swift"]
    assert 'world.trail.mark("top: \\(answer.people.count) people")' in social
    assert 'world.trail.mark(entry.me ? "social: opened own page" : "social: opened a person")' in social
    assert 'world.trail.mark("block: sent")' in person and 'world.trail.mark("person: opened")' in person
    assert 'world.trail.mark("block: cancelled")' in people
    assert 'world.trail.mark("report: sent (\\(targetType))")' in report
    for text in (social, person, people):
        for mark in re.findall(r"trail\.mark\((.*)\)", text):
            for taken in re.findall(r"\\\((.*?)\)", mark):
                assert taken in ("answer.people.count", "(error as? ApiError"), mark
    # "api: top 200 in … ms": the call is named by its kind.
    assert 'as: "top")' in code["Backend.swift"]


def test_the_top_walk_is_a_launch_of_its_own_in_both_looks():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    assert 'func testSocialTopInLight() {\n        socialTop(look: "light")' in tests
    assert 'func testSocialTopInDark() {\n        socialTop(look: "dark")' in tests
    walk = tests.split("private func socialTop(look: String) {")[1].split("\n    private func ")[0]
    assert 'app.launchArguments = ["-uiTesting", "-look", look]' in walk
    for name in ("social-top", "social-folded", "person", "person-menu", "person-block", "person-gone"):
        assert f'keep(app, "{name}-\\(look)")' in walk, name
    # The member under the top as read, a launch of its own.
    assert 'below.launchArguments = ["-uiTesting", "-look", look, "-topBelow"]' in walk
    assert 'keep(below, "social-top-below-\\(look)")' in walk
    assert 'arguments.contains("-topBelow")' in sources()["BGUCatsApp.swift"]
    # The stand-in's order, the same points sharing a place.
    for said in ('"1. Second Tester, 410 points"', '"3. You, 120 points"', '"3. Third Tester, 120 points"', '"5. Fourth Tester, 40 points"'):
        assert said in walk, said
    # Cancel first, then the block, once; the places close up after it.
    assert walk.index('answer(blocking, "Cancel")') < walk.index('answer(blocking, "Block")') < walk.index('expect(app, "top.u-test", "2. You, 120 points")')
    for record in ('["block u-a"]', '["report user u-a harassment"]'):
        assert record in walk, record
    # The menu and the confirmation dim the screen, as a dialog does.
    assert 'name.hasPrefix("person-menu-")' in tests and 'name.hasPrefix("person-block-")' in tests
    # The made-up people have no real names.
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    people = stand_in.split("private static let madeUpPeople = [")[1].split("]\n")[0]
    assert re.findall(r'displayName: "(\w+ Tester)"', people) == ["First Tester", "Second Tester", "Third Tester", "Fourth Tester"]
    assert "private static let memberPoints = 120" in stand_in


# ------------------------------------------------- Social and Profile, v4


def test_social_is_the_third_tabs_first_page_with_the_designs_top_row():
    # docs/ui-v4-spec.md, §4 and §10 (issue 232; the owner, 2026-12-02):
    # the member's bar, regular glass, no search and nothing of friends;
    # then the achievements card, the global top and My posts.
    code = sources()
    root = code["RootView.swift"]
    assert 'Tab("Social", systemImage: "person.2.fill", value: AppTab.social) {\n                SocialView(world: world, session: session, me: me)' in root
    social = code["SocialView.swift"]
    assert "NavigationStack {" in social and ".toolbar(.hidden, for: .navigationBar)" in social
    assert ".safeAreaInset(edge: .top, spacing: 0) {\n                memberBar" in social
    assert ".searchable(" not in social
    for gone in ("person.crop.circle.badge.plus", "social.add-friends", "social.friends", "Podium"):
        assert gone not in social, gone
    page = social.split("var body: some View {")[1].split("\n    }\n")[0]
    assert page.index("achievementsCard") < page.index("topSection") < page.index("postsSection")
    # The card: the trophy and the points, the level and its bar, the
    # badges earned; glass with nothing behind it: the orange glow went
    # (the owner, 2026-12-02). Never a blur.
    card = social.split("private var achievementsCard: some View {")[1].split("\n    }\n")[0]
    assert card.index('Image(systemName: "trophy.fill")') < card.index("AchievementsWords.levelNumber(") < card.index(".filter(\\.earned)")
    assert ".glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))" in card
    for gone in ("RadialGradient(", "Ellipse()", ".background {"):
        assert gone not in card, gone
    assert ".blur(" not in social and "Material" not in social
    assert ".onScrollGeometryChange(for: CGFloat.self)" in page and ".scrollMovesTabBar()" in page
    # Read again each time the page shows: the top, the posts, the card.
    assert ".task {\n                await reload()\n            }" in social
    reload = social.split("private func reload() async {")[1].split("\n    }\n")[0]
    assert reload.index("await top.load()") < reload.index("await posts.refresh()")
    assert "TopModel(world: world)" in social and "FeedModel(world: world, session: session, source: .mine)" in social
    # My posts: the count and three columns, each opening My posts.
    posts = social.split("private var postsSection: some View {")[1].split("\n    }\n")[0]
    assert "count: 3)" in posts and posts.count("MyPostsView(world: world, session: session)") == 2
    # The card's words: "1,240 points", grouped, and "Level 4".
    words = code["AchievementsView.swift"]
    assert 'fill(points == 1 ? pointsOne : pointsOther, ["count": points.formatted()])' in words
    assert 'static let earn = "Earn"' in words


def test_the_members_bar_is_the_tab_bars_capsule_across_the_screen_and_lower():
    # The owner, on TestFlight (2026-12-02): the profile pill was too high,
    # out of proportion and looked past the screen's edges. It is the tab
    # bar's glass capsule now, across the screen less the tab bar's side
    # margins, a little taller, and under the status bar with room.
    social = sources()["SocialView.swift"]
    bar = social.split("private var memberBar: some View {")[1].split("\n    }\n")[0]
    assert "ProfileView(world: world, session: session, me: account)" in bar
    assert ".glassEffect(.regular.interactive(), in: .capsule)" in bar
    assert ".frame(maxWidth: .infinity, minHeight: height, alignment: .leading)" in bar
    assert ".padding(.horizontal, SocialBar.margin)" in bar and ".padding(.top, SocialBar.below)" in bar
    assert bar.index("AvatarView(") < bar.index("Text(account.displayName)") < bar.index("Spacer(minLength: 8)") < bar.index('Image(systemName: "chevron.right")')
    assert "SocialWords.catsMet(account.catsMet)" in bar
    assert '.accessibilityLabel("\\(account.displayName), \\(SocialWords.catsMet(account.catsMet))")' in bar
    assert '.accessibilityIdentifier("social.profile")' in bar
    # The photo is as far from the capsule's edge as from its top.
    assert ".padding(.leading, (height - photo) / 2)" in bar
    measures = social.split("enum SocialBar {")[1].split("\n}\n")[0]

    def measure(name):
        return float(re.search(rf"static let {name}: CGFloat = ([\d.]+)", measures).group(1))

    # Inside the edges, lower than the status bar, taller than the 52 pt
    # pill was; folded, lower in height alone.
    assert 16 <= measure("margin") <= 28
    assert measure("below") >= 8
    assert measure("height") > 52 and measure("photo") == 44
    assert measure("foldedHeight") < measure("height") and measure("foldedPhoto") < measure("photo")
    # It folds as the page scrolls down and opens as it scrolls up, by
    # Feed's rule (`BarFold`), with the design's spring: a shrink in
    # height and in what it holds, never in width, and the room it takes
    # on the page stays, so nothing under it jumps.
    assert "@State private var fold = BarFold()" in social and "let next = fold.follow(offset, folded: barFolded)" in social
    assert "reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86)" in social
    assert "let height = barFolded ? SocialBar.foldedHeight : SocialBar.height" in bar
    assert "let photo = barFolded ? SocialBar.foldedPhoto : SocialBar.photo" in bar
    assert "if !barFolded {" in bar and bar.index("if !barFolded {") < bar.index("SocialWords.catsMet(")
    assert ".frame(minHeight: SocialBar.height + SocialBar.below + 8, alignment: .top)" in bar
    assert "barFolded ?" not in bar.split(".padding(.horizontal, SocialBar.margin)")[1]
    # Walked: inside the edges, as tall as the design, clear of the top;
    # folded by scrolling down as wide as it was, and open again up.
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    walk = tests.split("private func socialTop(look: String) {")[1].split("\n    private func ")[0]
    for check in (
        "XCTAssertGreaterThan(full.minX, screen.minX + 12",
        "XCTAssertLessThan(full.maxX, screen.maxX - 12",
        "XCTAssertGreaterThanOrEqual(full.height, 60",
        "XCTAssertGreaterThan(full.minY, 50",
        "XCTAssertEqual(bar.frame.width, full.width, accuracy: 1",
        "XCTAssertEqual(bar.frame.height, full.height, accuracy: 1",
    ):
        assert check in walk, check


def test_the_top_is_one_card_of_rows_the_members_own_tinted():
    # Each row: the rank (the first orange), the face, the name, and the
    # points with a small orange trophy; the member's row tinted orange
    # 12 % with their name orange, and under the list when not in it. A
    # row opens the person's page. Content, so solid, never glass.
    social = sources()["SocialView.swift"]
    section = social.split("private var topSection: some View {")[1].split("\n    }\n")[0]
    assert "Text(SocialWords.top)" in section and ".accessibilityAddTraits(.isHeader)" in section
    assert "case .loading:" in section and "case .failed(let why):" in section and "case .loaded:" in section
    listed = social.split("private var topList: some View {")[1].split("\n    }\n")[0]
    assert "ForEach(Array(top.people.enumerated()), id: \\.element.id)" in listed
    assert "if let mine = top.below {" in listed and listed.index("ForEach(") < listed.index("if let mine = top.below {")
    assert "Color(.secondarySystemBackground)" in listed and ".clipShape(RoundedRectangle(cornerRadius: 24))" in listed
    assert "glassEffect" not in listed
    row = social.split("private func topRow(_ entry: TopEntry) -> some View {")[1].split("\n    }\n")[0]
    assert 'Text(entry.rank.map { "\\($0)" } ?? "–")' in row
    assert "entry.rank == 1 ? Color.orange : Color.secondary" in row
    assert "AvatarView(person: entry.person, photos: world.photos, size: 40)" in row
    assert ".foregroundStyle(entry.me ? Color.orange : Color.primary)" in row
    assert ".background(entry.me ? Color.orange.opacity(0.12) : Color.clear)" in row
    assert 'Image(systemName: "trophy.fill")' in row and "entry.points.formatted()" in row
    assert "opened = entry.person" in row
    assert '.accessibilityLabel("\\(place)\\(who), \\(AchievementsWords.points(entry.points))")' in row
    assert '.accessibilityIdentifier("top.\\(entry.id)")' in row
    assert ".navigationDestination(item: $opened) { person in\n                PersonView(world: world, session: session, person: person)" in social
    # The text styles, never a fixed size; no hex colour.
    assert ".font(.system(size" not in social and "Color(red:" not in social and "Color(hex" not in social


def test_profile_is_the_designs_page_with_its_settings_in_order():
    # docs/ui-v4-spec.md, §16a (issue 232): the photo, the name and the
    # username, the counters, Cats met, then the settings with the
    # system's tiles, Sign out and Delete account last.
    profile = sources()["ProfileView.swift"]
    rows = profile.split("List {")[1].split(".navigationTitle(")[0]
    order = [
        "private var header",
        '"row.my-proposals"',
        '"row.language"',
        '"row.appearance"',
        '"row.privacy"',
        '"row.app-info"',
        '"profile.sign-out"',
        '"profile.delete-account"',
    ]
    order[0] = "header\n"
    found = [rows.index(row) for row in order]
    assert found == sorted(found), order
    assert rows.index("counters\n") < rows.index("catsMetRow") < rows.index('"row.my-proposals"')
    # Cats and Posts (My posts), equal columns: Friends went with friends
    # (the owner, 2026-12-02).
    counters = profile.split("private var counters: some View {")[1].split("\n    }\n")[0]
    assert counters.index("ProfileWords.cats") < counters.index("ProfileWords.posts")
    assert "showsPosts = true" in counters and '.accessibilityIdentifier("row.my-posts")' in counters
    assert "Friends" not in counters and "row.friends" not in profile and "FriendsView" not in profile
    assert ".navigationDestination(isPresented: $showsPosts) {\n            MyPostsView(world: world, session: session)" in profile
    # The photo 104 pt; Cats met with "+N" for the rest.
    assert "size: 104" in profile.split("private var photoMenu: some View {")[1].split("private var photoNotes")[0]
    assert "let more = max(me.catsMet - shown.count, 0)" in profile and 'Text("+\\(more)")' in profile
    # Blocked people is under Privacy; the settings are the system's
    # colours, never a hex; the phone number and the contacts wait for an
    # Info.plist sentence, an owner path.
    privacy = profile.split("private struct PrivacyView: View {")[1].split("\n}\n")[0]
    assert "BlockedView(world: world)" in privacy and '.accessibilityIdentifier("row.blocked")' in privacy
    assert "Color(red:" not in profile and "Color(hex" not in profile
    assert "Phone" not in profile and "ontacts" not in profile
    for name, said in (("language", "Language"), ("english", "English"), ("appearance", "Appearance"), ("privacy", "Privacy"), ("catsMet", "Cats met")):
        assert f'static let {name} = "{said}"' in profile, name
    # The pages not designed yet say their name and nothing else (§17).
    assert profile.count("PlaceholderPage(title: ") == 3


def test_a_persons_page_is_profiles_layout_without_its_settings():
    person = sources()["PersonView.swift"]
    header = person.split("private func header(_ detail: PersonDetail) -> some View {")[1].split("\n    }\n")[0]
    assert "size: 104" in header and ".font(.largeTitle.bold())" in header
    # Their cats, and nothing of friends: no "since", nothing in common.
    assert 'id: "found"' in header and 'id: "since"' not in header and 'id: "mutual"' not in header
    assert '.accessibilityIdentifier("person.stat.\\(id)")' in person
    assert "SettingsRow" not in person and "row.privacy" not in person
    assert 'Image(systemName: "ellipsis")' in person
    # Its menu: Block, then Report, last and red; the confirmation is the
    # system's alert, and Report the app's own sheet with a person.
    menu = person.split("Menu {")[1].split("} label:")[0]
    assert menu.index("PeopleWords.block") < menu.index("PeopleWords.report")
    assert 'Button(PeopleWords.report, systemImage: "flag", role: .destructive)' in menu
    people = sources()["People.swift"]
    assert ".alert(\n                PeopleWords.fill(PeopleWords.blockTitle" in people
    assert "Button(PeopleWords.blockButton, role: .destructive)" in people
    assert "ReportView(person: person, world: world)" in people
    report = sources()["ReportView.swift"]
    assert 'targetType = "user"' in report and "targetId = person.userId" in report
    assert "PostCard(post: post, world: world, model: posts)" in person
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    assert 'find(app, "person.stat.found")' in tests and '"person.chip.' not in tests


def test_the_walk_reaches_profile_by_the_bar_and_people_by_the_top():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    profile = tests.split("private func openProfile(_ app: XCUIApplication) {")[1].split("\n    }\n")[0]
    assert "socialRoot(app)" in profile and 'app.buttons["social.profile"].firstMatch' in profile
    assert "private func openFriends(" not in tests and "holdMenu(" not in tests
    info = tests.split("private func appInfo(_ app: XCUIApplication) -> String {")[1].split("\n    }\n")[0]
    assert "openProfile(app)" in info and "reveal(row, in: app)" in info
    # No launch reaches Profile by the tab alone any more.
    assert 'app.tabBars.buttons["Social"]' not in tests
    assert '"row.achievements"' not in tests
    # The top walk: Social first, then a row's page.
    walk = tests.split("private func socialTop(look: String) {")[1].split("\n    private func ")[0]
    assert walk.index("socialRoot(app)") < walk.index("second.tap()") < walk.index('find(app, "person.stat.found")')
    # Blocked people is found under Privacy, Profile's Posts counter
    # saying the page is drawn.
    blocked = tests.split("private func openBlocked(_ app: XCUIApplication) {")[1].split("\n    }\n")[0]
    assert blocked.index('"row.my-posts"') < blocked.index('"row.privacy"') < blocked.index('"row.blocked"')


# ------------------------------------------------------- blocked people


def test_blocked_people_use_the_web_apps_words():
    # Issue 172: the six sentences of the web app's `Blocked`, word for word.
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    blocked = sources()["BlockedView.swift"]
    for name, key in (
        ("listTitle", "block.listTitle"),
        ("listLead", "block.listLead"),
        ("unblock", "block.unblock"),
        ("lifted", "block.lifted"),
        ("none", "block.none"),
        ("failed", "block.failed"),
    ):
        assert f'static let {name} = "{words[key]}"' in blocked, name
    web = (REPO / "web" / "social" / "friends.js").read_text().split("export function Blocked()")[1]
    for key in ("block.listTitle", "block.listLead", "block.unblock", "block.lifted", "block.none", "block.failed"):
        assert f't("{key}"' in web, key
    # "{name} is unblocked", with the name a screen shows.
    assert 'PeopleWords.fill(BlockedWords.lifted, ["name": person.shownName])' in blocked


def test_blocked_people_go_by_the_routes_of_the_api():
    live = sources()["Backend.swift"].split("final class StandInBackend")[0]
    assert 'Read.blocks(try await call("GET", "/blocks", as: "blocks"))' in live
    assert 'call("DELETE", "/blocks/\\(Auth.encode(userId))", as: "unblock")' in live
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert '("GET", r"^/api/v1/blocks$", _get_blocks, "user")' in handler
    assert '("DELETE", rf"^/api/v1/blocks/(?P<user_id>{ID})$", _unblock, "user")' in handler
    # Neither needs the terms, and the page asks none.
    for name in ("def _get_blocks(", "def _unblock("):
        assert "require_terms" not in handler.split(name)[1].split("\ndef ")[0], name
    assert "termsFirst" not in sources()["BlockedView.swift"]
    api = (REPO / "docs" / "app-plan" / "04-api.md").read_text()
    assert "`DELETE /blocks/{userId}`, `GET /blocks`" in api
    # The answer is `{people: [...]}`, each as `_person_brief` writes them.
    blocks = handler.split("def _get_blocks(")[1].split("\ndef ")[0]
    assert '"people": [' in blocks and "_person_brief(" in blocks


def test_a_blocked_person_is_read_field_by_field_and_skipped_when_there_is_nobody():
    models = sources()["Models.swift"]
    read = models.split("static func blocks(_ json: [String: Any]) -> [Person] {")[1].split("\n    }\n")[0]
    assert 'json["people"] as? [[String: Any]] ?? []' in read
    # No id: skipped. No name and no username: skipped. Never a crash.
    assert 'guard text(row["userId"]) != nil else { return nil }' in read
    assert "shown.shownName.isEmpty ? nil : shown" in read
    assert "!" not in read.replace("!=", "")


def test_an_unblock_takes_the_row_off_once_the_server_has_it_and_the_app_hears():
    code = sources()
    blocked = code["BlockedView.swift"]
    lift = blocked.split("func lift(_ person: Person) async {")[1].split("\n    }\n")[0]
    done, failed = lift.split("} catch {")
    # The row goes after the call, never before, so a failure leaves it.
    assert done.index("try await world.backend.unblock(userId: person.userId)") < done.index("people.removeAll")
    assert "people" not in failed and "PeopleWords.failure(" in failed
    assert "People.post(person.userId, .unblocked)" in done
    # Read each time the page opens, and a list that cannot be read says so
    # with a way to try again.
    assert ".task {\n            world.trail.mark(\"blocked: opened\")\n            await model.load()" in blocked
    assert 'Text(BlockedWords.failed)' in blocked and '"blocked.retry"' in blocked
    # A row is not a link: their page answers `gone` while the block stands.
    assert "NavigationLink" not in blocked and "PersonView" not in blocked
    # The feed and Social's top read again: the feed when it hears, or
    # when it shows next if it was out of sight; the top when it hears, and
    # each time Social shows.
    feed, social = code["FeedView.swift"], code["SocialView.swift"]
    assert "change.kind == .unblocked" in feed and "await model.catchUpUnblocks()" in feed
    assert "guard People.unblocks != unblocksRead, opened, !reading else { return }" in feed
    assert "} else {\n                        Task { await top.load() }" in social
    assert "case blocked, unblocked" in code["People.swift"]
    # The stand-in plays both, newest first, and the unblock ends nothing
    # else.
    stand_in = code["Backend.swift"].split("final class StandInBackend")[1]
    assert 'kept.append("list blocks")' in stand_in and 'kept.append("unblock \\(userId)")' in stand_in
    unblock = stand_in.split("func unblock(userId: String) async throws {")[1].split("\n    }\n")[0]
    assert "_ = blocked.remove(userId)" in unblock and "blockedOrder.removeAll { $0 == userId }" in unblock
    assert "blockedOrder.insert(userId, at: 0)" in stand_in
    # Profile has the row, under its counters.
    profile = code["ProfileView.swift"]
    assert "BlockedView(world: world)" in profile and '.accessibilityIdentifier("row.blocked")' in profile
    assert profile.index('"row.my-posts"') < profile.index('"row.blocked"')


def test_the_trail_marks_blocked_people_and_never_a_name_or_an_id():
    blocked = sources()["BlockedView.swift"]
    marks = re.findall(r"trail\.mark\((.*)\)", blocked)
    for line in ('"blocked: opened"', '"blocked: \\(answer.count) listed"', '"block: lifted"'):
        assert line in marks, line
    for mark in marks:
        for taken in re.findall(r"\\\((.*?)\)", mark):
            assert taken in ("answer.count", "(error as? ApiError"), mark
    # The calls are named by their kind ("api: blocks 200 in … ms").
    live = sources()["Backend.swift"].split("final class StandInBackend")[0]
    assert 'as: "blocks")' in live and 'as: "unblock")' in live


def test_the_blocked_walk_is_a_launch_of_its_own_in_both_looks():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    assert 'func testBlockedAndFeedingInLight() {\n        blocked(look: "light")' in tests
    assert 'func testBlockedAndFeedingInDark() {\n        blocked(look: "dark")' in tests
    walk = tests.split("private func blocked(look: String) {")[1].split("\n    private func ")[0]
    assert 'app.launchArguments = ["-uiTesting", "-look", look]' in walk
    for name in ("blocked", "blocked-lifted", "blocked-none"):
        assert f'keep(app, "{name}-\\(look)")' in walk, name
    # Blocked from their page, found in the list, unblocked, and their
    # post back in the feed; each call once, the list at each opening.
    order = ['find(app, "author.p3")', 'answer(blocking, "Block")', 'find(app, "blocked.u-b")', "unblock.tap()", 'let back = find(app, "like.p3")']
    assert [walk.index(step) for step in order] == sorted(walk.index(step) for step in order)
    assert 'XCTAssertTrue(gone(post)' in walk
    for record in ('["block u-b"]', '["unblock u-b"]', '$0 == "list blocks" }.count, 2'):
        assert record in walk, record
    for line in ('"blocked: opened"', '"block: lifted"'):
        assert line in walk, line


# ---------------------------------------------------------- Achievements


def swift_list(text, name):
    """The `Known(id: …, name: …, how: …, symbol: …)` of one static list."""
    part = text.split(f"static let {name} = [")[1].split("\n    ]\n")[0]
    return re.findall(r'Known\(id: "([^"]+)", name: "([^"]+)", how: "([^"]+)", symbol: "([^"]+)"\)', part)


def test_achievements_go_by_the_route_of_the_api():
    live = sources()["Backend.swift"].split("final class StandInBackend")[0]
    # "api: achievements 200 in … ms": the call is named by its kind.
    assert 'Read.achievements(try await call("GET", "/achievements", as: "achievements"))' in live
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert '("GET", r"^/api/v1/achievements$", _get_achievements, "user")' in handler
    api = (REPO / "docs" / "app-plan" / "04-api.md").read_text()
    assert "| `GET /achievements` |" in api


def test_achievements_are_read_field_by_field_as_the_server_writes_them():
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    sent = handler.split("def _get_achievements(")[1].split("\ndef ")[0]
    for key in ('"points"', '"level"', '"counters"', '"catsMet"', '"encounters"', '"posts"', '"catsFed"', '"badges"', '"id"', '"earned"', '"at"', '"rules"'):
        assert key in sent, key
    levels = (REPO / "src" / "common" / "achievements.py").read_text()
    for key in ('"level"', '"from"', '"next"'):
        assert key in levels, key
    reader = sources()["Models.swift"].split("static func achievements(")[1].split("\n    }\n")[0]
    for read in (
        'int(json["points"])',
        'json["level"] as? [String: Any]',
        'number(sent["level"])',
        'int(sent["from"])',
        'number(sent["next"])',
        'json["counters"] as? [String: Any]',
        'int(counters?["catsMet"])',
        'int(counters?["encounters"])',
        'int(counters?["posts"])',
        'number(counters?["catsFed"])',
        'json["badges"] as? [[String: Any]] ?? []',
        'text(badge["id"])',
        '(badge["earned"] as? Bool) ?? false',
        'date(badge["at"])',
        'json["rules"] as? [[String: Any]] ?? []',
        'text(rule["id"])',
        'int(rule["points"])',
    ):
        assert read in reader, read
    # Nothing read is forced: a field left out never crashes the page.
    assert "!" not in reader.replace("!=", "")
    # The flag is GET /me's, and the row is drawn only while it is on.
    me = sources()["Models.swift"].split("static func me(")[1].split("\n    }\n")[0]
    assert '((json["flags"] as? [String: Any])?["achievements"] as? Bool) ?? false' in me
    assert '"flags": FLAGS' in handler
    variables = (REPO / "infra" / "main" / "variables.tf").read_text()
    assert re.search(r"^\s+achievements = (true|false)$", variables, flags=re.MULTILINE)
    social = sources()["SocialView.swift"]
    assert "if account.achievements {\n                        achievementsCard\n                    }" in social
    assert "if account.achievements, let answer = try? await world.backend.achievements() {" in social


def test_the_levels_badges_and_rules_are_the_servers_with_the_web_apps_words():
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    rules = json.loads((REPO / "web" / "achievements.json").read_text())
    page = sources()["AchievementsView.swift"]
    # The six level names, level 1 first, one for each level the server has.
    names = re.findall(r'^        "([^"]+)",$', page.split("static let levels = [")[1].split("\n    ]\n")[0], flags=re.MULTILINE)
    assert len(names) == len(rules["levels"])
    assert names == [words[f"level.{n}"] for n in range(1, len(rules["levels"]) + 1)]
    # Every badge of web/achievements.json, in its order, with its name and
    # how it is earned: a badge added on the server's side and forgotten
    # here fails this.
    badges = swift_list(page, "knownBadgeWords")
    assert [badge[0] for badge in badges] == list(rules["badges"])
    for badge, name, how, _ in badges:
        assert name == words[f"badge.{badge}"], badge
        assert how == words[f"badge.{badge}.how"], badge
    # Every rule that earns points, with its words.
    known = swift_list(page, "knownRuleWords")
    assert sorted(rule[0] for rule in known) == sorted(rules["points"])
    for rule, name, how, _ in known:
        assert name == words[f"rule.{rule}"] and how == words[f"rule.{rule}.how"], rule
    # The server sends nothing else.
    handler = (REPO / "src" / "app" / "handler.py").read_text().split("def _get_achievements(")[1].split("\ndef ")[0]
    assert set(re.findall(r'\{"id": "(\w+)", "points"', handler)) == set(rules["points"])
    assert "for badge in rules[\"badges\"]" in handler


def test_achievements_use_the_web_apps_words():
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    page = sources()["AchievementsView.swift"]
    for name, key in (
        ("title", "ach.title"),
        ("failed", "ach.failed"),
        ("pointsOne", ("ach.points", "one")),
        ("pointsOther", ("ach.points", "other")),
        ("badgeCountOne", ("ach.badgeCount", "one")),
        ("badgeCountOther", ("ach.badgeCount", "other")),
        ("number", "ach.number"),
        ("socialPointsOne", ("ach.socialPoints", "one")),
        ("socialPointsOther", ("ach.socialPoints", "other")),
        ("level", "ach.level"),
        ("toNext", "ach.toNext"),
        ("topLevel", "ach.topLevel"),
        ("progress", "ach.progress"),
        ("catsMetOne", ("ach.catsMet", "one")),
        ("catsMetOther", ("ach.catsMet", "other")),
        ("catsFedOne", ("ach.catsFed", "one")),
        ("catsFedOther", ("ach.catsFed", "other")),
        ("encountersOne", ("ach.encounters", "one")),
        ("encountersOther", ("ach.encounters", "other")),
        ("postsOne", ("ach.posts", "one")),
        ("postsOther", ("ach.posts", "other")),
        ("badges", "ach.badges"),
        ("badgesOfTemplate", "ach.badgesOf"),
        ("badgeEarned", "ach.badgeEarned"),
        ("badgeLocked", "ach.badgeLocked"),
        ("howPoints", "ach.howPoints"),
        ("plus", "ach.plus"),
    ):
        said = words[key[0]][key[1]] if isinstance(key, tuple) else words[key]
        assert f'static let {name} = "{said}"' in page, name
    # The row's summary is the web card's: points, then badges earned.
    card = (REPO / "web" / "social" / "achievements.js").read_text()
    assert '${tRich("ach.points", { count: data.points }, "count")} · ${t("ach.badgeCount"' in card
    assert 'plural(pointsOne, pointsOther, shown.points) + " · " + plural(badgeCountOne, badgeCountOther, earned)' in page


def test_achievements_are_built_on_the_systems_own_controls():
    page = sources()["AchievementsView.swift"]
    for control in ("ScrollView {", "ViewThatFits(in: .vertical) {", "ProgressView(value:", "ContentUnavailableView {", "LazyVGrid(", '"Try again"'):
        assert control in page, control
    # The pop-up (docs/ui-v4-spec.md, §11): clear glass, the system's, and
    # its xmark the one regular glass circle; and inside the glass the
    # system's material, since clear glass alone let Social's words run
    # into the points and badges. No blur of its own.
    assert ".glassEffect(.clear, in: .rect(cornerRadius: 34))" in page
    assert page.count(".glassEffect(") == 2
    assert ".glassEffect(.regular.interactive(), in: .circle)" in page
    assert ".background(.regularMaterial, in: .rect(cornerRadius: 34))\n        .glassEffect(.clear" in page
    assert ".blur(" not in page
    # Closed by its xmark or a swipe down on its top; Social dims the
    # screen by 45 %, closes it on a tap outside, and grows it out of the
    # card, a cross-fade with Reduce Motion.
    assert '.accessibilityIdentifier("achievements.close")' in page and "Button(action: close)" in page
    assert "if drag.translation.height > 90 {\n                        close()" in page
    social = sources()["SocialView.swift"]
    popup = social.split("private var achievementsPopup: some View {")[1].split("\n    }\n")[0]
    assert "Color.black.opacity(0.45)" in popup and "closeAchievements()" in popup.split(".onTapGesture {")[1]
    assert "AchievementsView(world: world) {" in popup
    assert ".transition(reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0.6, anchor: .top).combined(with: .opacity))" in popup
    assert ".animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86), value: achievementsOpen)" in popup
    # Earn: the rules two to a row, each its symbol, name and points only.
    rules = page.split("@ViewBuilder private func rules(")[1].split("\n    }\n")[0]
    assert "count: 2)" in rules and "words.how" not in rules and "AchievementsWords.earn" in rules
    # Read each time the page opens; the second tile is cats fed only
    # when the server sends them; an unknown badge or rule is left out.
    assert ".task {\n            await model.open()\n        }" in page
    assert "if let fed = shown.catsFed {" in page
    assert "shown.badges.filter { badge($0.id) != nil }" in page
    assert "shown.rules.filter { AchievementsWords.rule($0.id) != nil }" in page
    # A tap on a badge says how it is earned.
    assert "model.tell(badge)" in page and 'fill(badge.earned ? badgeEarned : badgeLocked, ["how": words.how])' in page
    # Social's card opens the pop-up, with or without its numbers; Profile
    # no longer has a row for it.
    assert '.accessibilityIdentifier("social.achievements")' in social
    assert "if let answer = try? await world.backend.achievements()" in social
    assert "Achievements" not in sources()["ProfileView.swift"]


def test_the_trail_marks_achievements_and_never_a_number_of_points():
    page = sources()["AchievementsView.swift"]
    assert 'world.trail.mark("achievements: opened")' in page
    assert 'world.trail.mark("achievements: shown")' in page
    assert 'world.trail.mark("achievements: not loaded (\\(status))")' in page
    for mark in re.findall(r"trail\.mark\((.*)\)", page):
        for taken in re.findall(r"\\\((.*?)\)", mark):
            assert taken == "status", mark
    # Social's card says it was opened, never with what.
    card = sources()["SocialView.swift"].split("private var achievementsCard: some View {")[1].split("\n    }\n")[0]
    assert re.findall(r"trail\.mark\((.*)\)", card) == ['"social: achievements"']


def test_the_walk_pictures_achievements_and_their_failure_in_both_looks():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    walk = tests.split("private func walk(")[1].split("    /// Achievements, Social's card and its pop-up")[0]
    # Launches of their own, in a test pair of their own, in both looks:
    # the walk was cut off at ten minutes on a slow Mac (#180).
    assert "achievements(" not in walk and "achievementsFailed(" not in walk
    launch = tests.split("private func achievementsLaunch(look: String) {")[1].split("\n    }\n")[0]
    assert "achievements(app, look: look)" in launch and '"achievements: shown"' in launch
    for look in ("light", "dark"):
        pair = tests.split(f"func testAchievementsIn{look.title()}() {{")[1].split("\n    }\n")[0]
        assert f'achievementsLaunch(look: "{look}")' in pair and f'achievementsFailed(look: "{look}")' in pair, look
    # Social is kept with its card's numbers, then Profile.
    assert walk.index('"120 points · 2 badges"') < walk.index('keep(app, "social-\\(look)")') < walk.index('keep(app, "profile-\\(look)")')
    # The pop-up closes by its xmark, then by a swipe down on its top.
    popup = tests.split("private func achievements(_ app: XCUIApplication, look: String) {")[1].split("\n    }\n")[0]
    assert popup.index("close.tap()") < popup.index("thenDragTo:")
    assert popup.count("XCTAssertTrue(gone(popup)") == 2
    for name in ("achievements", "achievements-badge", "achievements-failed"):
        assert f'keep(app, "{name}-\\(look)")' in tests, name
    assert 'app.launchArguments = ["-uiTesting", "-look", look, "-achievementsFail"]' in tests
    assert 'arguments.contains("-achievementsFail")' in sources()["BGUCatsApp.swift"]
    # The stand-in: part-way through a level, badges earned and locked, a
    # badge and a rule this app does not know.
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    made_up = stand_in.split("static var madeUpAchievements")[1].split("\n    }\n")[0]
    assert '"level": ["level": 2, "from": 50, "next": 200]' in made_up
    assert '"earned": true' in made_up and '"earned": false' in made_up
    assert '["id": "critic"' in made_up and '["id": "grade"' in made_up
    assert "achievements: true" in stand_in


# ------------------------------------------------------ the feed's authors


def test_the_feed_skips_a_card_of_a_kind_it_does_not_know():
    # Friends' votes on a cat's name went with friends (the owner,
    # 2026-12-02): a card of that kind the server still sends is skipped
    # like any card this app does not know, never drawn half.
    models = sources()["Models.swift"]
    page = models.split("static func page(_ json: [String: Any]) -> FeedPage {")[1].split("\n    }\n")[0]
    assert "post(card).map(FeedCard.post)" in page and "vote" not in page
    post = models.split("static func post(_ json: [String: Any]) -> Post? {")[1]
    assert 'if let type = json["type"] as? String, type != "post" { return nil }' in post
    card = models.split("enum FeedCard: Equatable, Identifiable {")[1].split("\n}\n")[0]
    assert "case post(Post)" in card and "vote" not in card
    # Nothing of it is left in the feed's model.
    feed = sources()["FeedView.swift"]
    for gone in ("func choose(_ vote", "voting", "VoteCard(", "vote card"):
        assert gone not in feed, gone


def test_a_posts_author_opens_their_page_except_where_it_is_open():
    code = sources()
    feed = code["FeedView.swift"]
    card = feed.split("struct PostCard: View {")[1]
    assert "init(post: Post, world: World, model: FeedModel, openAuthor: ((Person) -> Void)? = nil)" in card
    author = card.split("private var author: some View {")[1].split("\n    }\n")[0]
    assert "if let openAuthor {" in author and author.count("openAuthor(post.author)") == 2
    assert '.accessibilityIdentifier("author.\\(post.id)")' in author
    assert '.accessibilityIdentifier("author.name.\\(post.id)")' in author
    # "@name · when" (and the area, issue 174) is text outside the
    # buttons: a test reads "Just now".
    assert author.rindex("\n                when\n") > author.rindex("} else {")
    assert "Text(under)" in card.split("private var when: some View {")[1].split("\n    }\n")[0]
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    assert words["post.openAuthor"] == "Open {name}'s page"
    assert '.accessibilityLabel("Open \\(post.author.shownName)\'s page")' in author
    # Home and a cat's page open it, on their own stacks.
    for name in ("FeedView.swift", "CatView.swift"):
        assert "PostCard(post: post, world: world, model: " in code[name] and ") { person in" in code[name], name
        assert ".navigationDestination(item: $author) { person in\n" in code[name], name
        assert "PersonView(world: world, session: session, person: person)" in code[name], name
    # A person's own page and My posts do not.
    assert "PostCard(post: post, world: world, model: posts)\n" in code["PersonView.swift"]
    assert "PostCard(post: post, world: world, model: model)\n" in code["MyPostsView.swift"]
    # One's own post opens one's own page, as the web app does.
    assert 'push("person", { userId: card.author.userId, title: author })' in (REPO / "web" / "social" / "feed.js").read_text()
    assert "if post.mine" not in author


def test_the_walk_keeps_home_and_the_authors_page_in_both_looks():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    walk = tests.split("private func walk(")[1].split("    /// A post's author, photo and name, opens their page")[0]
    # The author first, while the feed is at its top, then Home, then the
    # like: scrolled back up to, the first post's author stopped under the
    # navigation bar and the tap landed on the bar (the light walk,
    # 2026-11-29).
    assert walk.index("feedAuthor(app, look: look)") < walk.index('keep(app, "home-\\(look)")') < walk.index("first.tap()")
    assert "feedVotes(" not in tests and "vote.option." not in tests
    for name in ("home", "home-liked", "person-from-feed"):
        assert f'keep(app, "{name}-\\(look)")' in tests, name
    # The stand-in's feed: its posts alone, newest first.
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    feed = stand_in.split("func feed(cursor: String?)")[1].split("    func ")[0]
    assert "return FeedPage(posts: posts, cursor: nil)" in feed
    made_up = stand_in.split("private var madeUp: [Post]")[1]
    assert "createdAt: start.addingTimeInterval(-2 * 3600)" in made_up and "createdAt: start.addingTimeInterval(-26 * 3600)" in made_up
    missing = (SWIFT / "README.md").read_text().split("## Not here yet")[1]
    assert "author" not in missing


# ------------------------------------------------------------ feeding (#177)


def test_the_apps_feeding_spots_are_web_regions_json():
    # The spots join the app's copy of web/regions.json, under the same
    # rule: equal to the file, in its order, with its English names.
    models = sources()["Models.swift"].split("enum Campus")[1].split("enum FeedCard")[0]
    spots = models.split("static let feedingSpots = [")[1].split("\n    ]\n")[0]
    found = re.findall(r'Spot\(id: "([^"]+)", name: "([^"]+)", regionId: "([^"]+)"\)', spots)
    regions = json.loads((REPO / "web" / "regions.json").read_text())
    assert found == [(s["id"], s["names"]["en"], s["regionId"]) for s in regions["feedingSpots"]]
    # Each spot is in one of the places the app knows.
    places = {r["id"] for r in regions["regions"]}
    assert {region for _, _, region in found} <= places
    # The cat's own place first, then the rest, each in the file's order
    # (`near` in web/social/feeding.js).
    near = models.split("static func spots(near regionId: String?) -> [Spot] {")[1].split("\n    }\n")[0]
    assert "feedingSpots.filter { $0.regionId == regionId } + feedingSpots.filter { $0.regionId != regionId }" in near


def test_the_feeding_words_are_the_web_apps():
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    view = sources()["FeedingView.swift"]
    told = view.split("enum FeedingWords {")[1].split("\n}\n")[0]

    def swift(template, **names):
        for key, name in names.items():
            template = template.replace("{" + key + "}", "\\(" + name + ")")
        return '"' + template + '"'

    plain = {
        "title": "fed.title",
        "lastNow": "fed.lastNow",
        "never": "fed.never",
        "by": "fed.by",
        "log": "fed.log",
        "lead": "fed.lead",
        "whereTo": "fed.where",
        "optional": "scan.optional",
        "send": "fed.send",
        "tooSoon": "fed.tooSoon",
        "enoughToday": "fed.enoughToday",
    }
    for name, key in plain.items():
        assert f"static let {name} = {json.dumps(words[key], ensure_ascii=False)}" in told, key
    assert swift(words["fed.last"], when="when") in told
    assert swift(words["fed.ask"], name="name") in told
    assert swift(words["fed.done"], name="name") in told
    assert swift(words["error.generic"], message="message") in told
    # Every fed.* sentence of the web app is here (fed.title names the card
    # to VoiceOver).
    for key in (k for k in words if k.startswith("fed.")):
        assert words[key].split("{")[0] in told, key
    # "Last fed just now" in the first minute, "No feeding logged yet" with
    # none, and "Logged by people using the app" only under a time.
    last = told.split("static func lastFed(_ at: Date?, now: Date) -> String {")[1]
    assert "guard let at else { return never }" in last
    assert "abs(at.timeIntervalSince(now)) < 60 ? lastNow : last(PostCard.age(of: at, now: now))" in last
    card = view.split("struct FedCard: View {")[1].split("\nstruct FeedingSheet")[0]
    assert "if cat.lastFedAt != nil {\n                            Text(FeedingWords.by)" in card


def test_the_feeding_card_and_sheet_follow_the_flag_and_the_systems_controls():
    code = sources()
    # The flag is GET /me's, read as achievements is.
    me = code["Models.swift"].split("static func me(")[1].split("\n    }\n")[0]
    assert '((json["flags"] as? [String: Any])?["feeding"] as? Bool) ?? false' in me
    assert 'lastFedAt: date(json["lastFedAt"])' in code["Models.swift"]
    assert '"lastFedAt": public.get("lastFedAt")' in (REPO / "src" / "app" / "handler.py").read_text()
    view = code["FeedingView.swift"]
    card = view.split("struct FedCard: View {")[1].split("\nstruct FeedingSheet")[0]
    # Nothing at all with the flag off.
    assert "if session.me?.feeding == true {" in card
    # The design's content (§2): solid, with a large glass button.
    assert '.accessibilityIdentifier("cat.fed.log")' in card
    assert ".background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24))" in card
    assert ".buttonStyle(.glass)" in card and ".controlSize(.large)" in card
    sheet = view.split("struct FeedingSheet: View {")[1]
    # The system's own sheet: a Form, Cancel and the confirmation, and the
    # terms' dialog the sheet asks itself.
    for part in ("NavigationStack {", "Form {", ".cancellationAction", ".confirmationAction", ".termsDialog(session, inSheet: true)"):
        assert part in sheet, part
    # No spots known: no "Where?". At most one chosen; a second tap takes
    # it back.
    assert "if !spots.isEmpty {" in sheet
    assert "spot = spot == each.id ? nil : each.id" in sheet
    assert "Campus.spots(near: cat.regionId)" in sheet
    # The id made once, when the sheet opens; the terms before the write.
    assert "@State private var feedingId = Ulid.make()" in sheet
    send = sheet.split("private func send() async {")[1]
    assert send.index("session.termsFirst(changed: changed)") < send.index("world.backend.logFeeding(")
    assert "FeedingBody(feedingId: feedingId, spotId: spot)" in send
    # A refusal: the sheet stays (no dismiss), the card is not told.
    refused = send.split("} catch {")[2]
    assert 'case "too_soon":\n                    said = FeedingWords.tooSoon' in refused
    assert 'case "rate_limited":\n                    said = FeedingWords.enoughToday' in refused
    assert "said = FeedingWords.failed(refusal.message)" in refused
    assert "fed(" not in refused
    # On a cat's page, after what is said of it and before the poll, as in
    # web/social/cat.js; a feeding sets the card's "last fed" and thanks.
    page = code["CatView.swift"]
    body = page.split("case .loaded(let detail):")[1]
    assert body.index("CatAbout(") < body.index("FedCard(") < body.index("NamePollSection(")
    fed = page.split("private func fed(_ at: Date) {")[1].split("\n    }\n")[0]
    assert "cat.lastFedAt = at" in fed and "thanks = FeedingWords.done(title)" in fed


def test_a_feeding_goes_by_the_route_of_the_api_and_the_trail_says_no_cat():
    code = sources()
    live = code["Backend.swift"].split("final class StandInBackend")[0]
    api = (REPO / "docs" / "app-plan" / "04-api.md").read_text()
    assert "| `POST /cats/{catId}/feedings` | `{feedingId, spotId?}`." in api
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert '("POST", rf"^/api/v1/cats/(?P<cat_id>{ID})/feedings$", _feed, "user")' in handler
    call = live.split("func logFeeding(catId: String, _ feeding: FeedingBody) async throws -> Date? {")[1].split("\n    }\n")[0]
    assert 'exchange("POST", "/cats/\\(Auth.encode(catId))/feedings", body: feeding.body, as: "feeding", quiet: true)' in call
    assert 'Read.date(answer.json["lastFedAt"])' in call
    # "api: feeding 200 in … ms", "api: feeding refused (too_soon)".
    assert 'trail.mark("api: feeding \\(answer.status) in \\(Int(Date().timeIntervalSince(began) * 1000)) ms")' in call
    assert 'trail.mark("api: feeding refused (\\(refusal.code ?? "\\(refusal.status)"))")' in call
    body = live.split("struct FeedingBody: Equatable {")[1].split("\n}\n")[0]
    assert 'var body: [String: Any] = ["feedingId": feedingId]' in body
    assert 'body["spotId"] = spotId' in body and "if let spotId {" in body
    # The server's words for the refusals the sheet names.
    assert 'code="too_soon"' in handler
    # Never which cat, which spot or who: no line built from them.
    for name in ("FeedingView.swift", "CatView.swift"):
        for mark in re.findall(r"trail\.mark\((.*)\)", code[name]):
            for word in ("cat", "spot", "name", "feedingId"):
                assert f"\\({word}" not in mark, mark
    for mark in re.findall(r"trail\.mark\((.*)\)", call):
        assert "catId" not in mark and "spotId" not in mark, mark
    # The stand-in: Shachor answers too_soon, the others the clock's now;
    # 404 with the flag off; the terms first.
    stand_in = code["Backend.swift"].split("final class StandInBackend")[1]
    fake = stand_in.split("func logFeeding(catId: String, _ feeding: FeedingBody) async throws -> Date? {")[1].split("\n    }\n")[0]
    assert 'if catId == "c2" {' in fake and 'code: "too_soon"' in fake
    assert "if feedingOff {" in fake and "try termsFirst()" in fake
    assert '"-feedingOff"' in code["BGUCatsApp.swift"]


def test_the_feeding_walk_keeps_its_pictures_and_tries_the_flag_off():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    # In the Blocked pair, a launch after its own: the step holds thirteen
    # tests, and a fourteenth would need its limit raised in an owner path.
    assert 'blocked(look: "light")\n        feeding(look: "light")' in tests
    assert 'blocked(look: "dark")\n        feeding(look: "dark")' in tests
    walk = tests.split("private func feeding(look: String) {")[1].split("\n    }\n")[0]
    for name in ("feeding", "cat-fed", "feeding-too-soon"):
        assert f'keep(app, "{name}-\\(look)")' in walk, name
    assert 'expect(app, "cat.fed.last", "Last fed just now")' in walk
    assert '"Thanks! Mitzi\'s feeding is logged."' in walk
    assert '"You logged a feeding for this cat a short while ago."' in walk
    assert 'off.launchArguments = ["-uiTesting", "-look", look, "-feedingOff"]' in walk
    # The cat page's picture has the card in it.
    cats = tests.split("private func cats(_ app: XCUIApplication, look: String) {")[1]
    assert cats.index('reveal(feedButton, in: app)') < cats.index('keep(app, "cat-about-\\(look)")')
    # A sheet dims the page behind it.
    assert 'name.hasPrefix("feeding-")' in tests
    # The README no longer lists it as missing.
    missing = (SWIFT / "README.md").read_text().split("## Not here yet")[1]
    assert "Feed a cat" not in missing


# ------------------------------------------------------- My proposals


def test_my_proposals_knows_every_status_the_server_has():
    # Issue 180: a status added on the server (src/common/proposals.py) is
    # red here until the Swift app has words for it. Read as text: this
    # file imports nothing new for it.
    server = (REPO / "src" / "common" / "proposals.py").read_text()
    statuses = re.findall(r'"(\w+)"', re.search(r"^STATUSES = \(([^)]*)\)", server, re.MULTILINE).group(1))
    assert statuses == ["open", "approved", "merged", "rejected"]
    models = sources()["Models.swift"]
    known = re.findall(r'"(\w+)"', re.search(r"static let statuses = \[([^\]]*)\]", models).group(1))
    assert known == statuses
    page = sources()["MyProposalsView.swift"]
    words = page.split("static func status(_ status: String?) -> String? {")[1].split("\n    }\n")[0]
    assert re.findall(r'case "(\w+)": \w+', words) == statuses
    # A status this app does not know has no line: never the raw word.
    assert "default: nil" in words


def test_my_proposals_uses_the_planners_words_in_one_place():
    page = sources()["MyProposalsView.swift"]
    words = page.split("enum MyProposalsWords {")[1]
    for name, said in (
        ("title", "My proposals"),
        ("noNameIdea", "No name idea"),
        ("waiting", "Waiting for an admin to look"),
        ("added", "Added as a new cat"),
        ("known", "It is a cat we already know"),
        ("notAdded", "Not added"),
        ("none", "You have not added a new cat yet. Scan a cat that isn't here to add one."),
        ("failed", "Your proposals could not be loaded."),
    ):
        assert f'static let {name} = "{said}"' in words, name
        # Said once in the app, in that enum, so one edit changes it.
        if name != "title":
            assert sum(text.count(f'"{said}"') for text in sources().values()) == 1, said
    assert "Text(MyProposalsWords.none)" in page and "Text(MyProposalsWords.failed)" in page
    assert "MyProposalsWords.noNameIdea" in page


def test_my_proposals_goes_by_the_route_of_the_api():
    live = sources()["Backend.swift"].split("final class StandInBackend")[0]
    assert 'Read.proposals(try await call("GET", "/me/proposals", as: "my proposals"))' in live
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    assert '("GET", r"^/api/v1/me/proposals$", _my_proposals, "user")' in handler
    view = python_function(handler, "proposal_view")
    for key in ("proposalId", "nameIdea", "regionId", "status", "catId", "createdAt"):
        assert f'"{key}":' in view, key
    # The trail names the call by its kind: "api: my proposals 200 in … ms".
    assert 'trail.mark("api: \\(name) \\(status) in' in live
    # Reading asks no terms.
    assert "termsFirst" not in sources()["MyProposalsView.swift"]


def test_a_proposal_is_read_field_by_field_and_drawn_with_what_there_is():
    models = sources()["Models.swift"]
    read = models.split("static func proposals(_ json: [String: Any]) -> [Proposal] {")[1].split("\n    }\n")[0]
    assert 'json["proposals"] as? [[String: Any]] ?? []' in read
    # Nothing is skipped and nothing is forced: one with no id is known by
    # its place in the list.
    assert 'text(row["proposalId"]) ?? "proposal-\\(index)"' in read
    assert 'text(row["nameIdea"]) ?? ""' in read
    for field in ("regionId", "status", "catId"):
        assert f'text(row["{field}"])' in read, field
    assert 'date(row["createdAt"])' in read
    assert "!" not in read and "compactMap" not in read
    proposal = models.split("struct Proposal:")[1].split("\n}\n")[0]
    # The place only when this app knows it; a cat opened only once an
    # admin made it one or found it to be one.
    assert "Campus.places.first { $0.id == id }?.name" in proposal
    assert 'status == "approved" || status == "merged" ? catId : nil' in proposal


def test_my_proposals_is_a_row_in_profile_and_a_list_read_each_time_it_opens():
    code = sources()
    profile = code["ProfileView.swift"]
    assert "MyProposalsView(world: world, session: session)" in profile
    assert '.accessibilityIdentifier("row.my-proposals")' in profile
    # One place only: not a second entry in Scan a cat.
    assert [name for name, text in code.items() if "MyProposalsView(" in text and name != "MyProposalsView.swift"] == ["ProfileView.swift"]
    page = code["MyProposalsView.swift"]
    assert '.task {\n            guard !opened else { return }\n            opened = true\n            world.trail.mark("my proposals: opened")\n            await model.load()' in page
    # Once a page: coming back from a cat it opened does not read it again
    # (the walk counts one GET /me/proposals), and a pull does.
    assert "@State private var opened = false" in page
    assert ".refreshable {\n            await model.load()" in page
    assert "List {" in page and '"my-proposals.retry"' in page and '"my-proposals.loading"' in page
    # A row with a cat opens CatView; the others open nothing.
    assert "if let catId = proposal.opensCat {\n                            NavigationLink {" in page
    assert "CatView(world: world, session: session, catId: catId)" in page
    # The cat's name from the cats read, and its failure costs nothing.
    assert "try? await world.backend.cats()" in page


def test_the_trail_marks_my_proposals_and_never_what_was_proposed():
    page = sources()["MyProposalsView.swift"]
    marks = re.findall(r"trail\.mark\((.*)\)", page)
    for line in ('"my proposals: opened"', '"my proposals: \\(answer.count) listed"', '"my proposals: opened a cat"'):
        assert line in marks, line
    for mark in marks:
        for taken in re.findall(r"\\\((.*?)\)", mark):
            assert taken in ("answer.count", "(error as? ApiError"), mark
        for word in ("nameIdea", "regionId", "catId", "area", "name"):
            assert word not in mark.replace("my proposals", ""), mark


def test_the_walk_keeps_my_proposals_in_both_looks():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    walk = tests.split("private func myProposals(_ app: XCUIApplication, look: String) {")[1].split("\n    }\n")[0]
    for name in ("my-proposals", "cat-from-proposal"):
        assert f'keep(app, "{name}-\\(look)")' in walk, name
    for words in ("Waiting for an admin to look", "Added as a new cat", "It is a cat we already know", "Not added", "No name idea"):
        assert f'"{words}"' in walk, words
    none = tests.split("private func myProposalsNone(look: String) {")[1].split("\n    }\n")[0]
    assert 'app.launchArguments = ["-uiTesting", "-look", look, "-noProposals"]' in none
    assert 'keep(app, "my-proposals-none-\\(look)")' in none
    # Launches of their own after Scan a cat's, in both looks: no
    # fourteenth test (the step's limit is in an owner path), and out of
    # the account's, which neared its ten minutes on a slow Mac.
    launch = tests.split("private func myProposalsLaunch(look: String) {")[1].split("\n    }\n")[0]
    assert "myProposals(app, look: look)" in launch and "myProposalsNone(look: look)" in launch
    assert '"my proposals: 5 listed"' in launch and '$0 == "my proposals"' in launch
    for look in ("light", "dark"):
        pair = tests.split(f"func testScanIn{look.title()}() {{")[1].split("\n    }\n")[0]
        assert f'myProposalsLaunch(look: "{look}")' in pair, look
    assert "myProposals" not in tests.split("private func profile(")[1].split("\n    }\n")[0]
    assert "myProposals" not in tests.split("private func account(look: String) {")[1].split("\n    }\n")[0]
    assert '"-noProposals"' in sources()["BGUCatsApp.swift"]
    # The stand-in: one of each status, one it does not know, an unknown place.
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    made_up = stand_in.split("static var madeUpProposals")[1].split("\n    }\n")[0]
    for status in ("open", "approved", "merged", "rejected", "withdrawn"):
        assert f'"status": "{status}"' in made_up, status
    assert '"regionId": "old-quad"' in made_up
    # The README no longer lists it as missing.
    missing = (SWIFT / "README.md").read_text().split("## Not here yet")[1]
    assert "My proposals" not in missing


# ------------------------------------------------------------ the map (#188)


def map_sources():
    code = sources()
    return code["CampusMap.swift"], code["MapView.swift"]


def test_the_apps_regions_are_web_regions_json():
    # The map draws each place at its middle with its radius: the app's
    # copy carries them, equal to the file, in its order, with its English
    # names, and the file's `placeholder`.
    models = sources()["Models.swift"].split("enum Campus")[1].split("enum FeedCard")[0]
    copy = models.split("static let regions = [")[1].split("\n    ]\n")[0]
    found = re.findall(
        r'Region\(id: "([^"]+)", name: "([^"]+)", lat: ([\d.]+), lon: ([\d.]+), radiusM: ([\d.]+)\)', copy
    )
    data = json.loads((REPO / "web" / "regions.json").read_text())
    assert [(i, n, float(a), float(o), float(r)) for i, n, a, o, r in found] == [
        (r["id"], r["names"]["en"], float(r["lat"]), float(r["lon"]), float(r["radiusM"])) for r in data["regions"]
    ]
    assert len(found) == copy.count("Region(")
    assert f"static let placeholder = {'true' if data.get('placeholder') else 'false'}" in models


def test_the_maps_words_are_the_web_apps():
    model, view = map_sources()
    words = json.loads((REPO / "web" / "i18n" / "en.json").read_text())
    said = dict(re.findall(r'static let (\w+) = "([^"]*)"', model.split("enum MapWords")[1]))
    assert said["title"] == words["map.title"]
    assert said["showOnMap"] == words["cat.showOnMap"]
    # The planner's draft for the line about the placeholder places; the
    # design's filter pill and locate-me (§9a), named for VoiceOver.
    assert said["placeholder"] == "These places are stand-ins until the real ones are set."
    assert said["everyCat"] == "Show every cat" and said["locate"] == "Show where I am"
    assert 'static func seen(_ age: String) -> String {\n        "Seen \\(age)"' in model
    # The page's words come from MapWords alone.
    for name in ("title", "placeholder", "failed", "everyCat", "locate", "cat"):
        assert f"MapWords.{name}" in view, name
    assert "Text(\"" not in view
    # The placeholder line only while the file says the places are stand-ins.
    assert "if Campus.placeholder {\n                Text(MapWords.placeholder)" in view
    # §1: no place names on the map: a region's name is never drawn.
    assert "region.name" not in view


def test_the_map_shows_where_the_phone_is_only_after_locate_me():
    # §9a: the system's blue dot only once the member taps locate-me
    # (#231). Before that nothing of CoreLocation's is made, nothing is
    # asked; the question is the when-in-use one Scan already asks, with
    # its sentence in the project (the owner's file, unchanged). Nothing
    # of the place is kept or sent: the map's model knows nothing of it.
    model, view = map_sources()
    for asking in ("CLLocationManager", "UserAnnotation", "requestWhenInUseAuthorization", "world.places", "DevicePlaces", ".fix"):
        assert asking not in model, asking
    for never in ("requestAlwaysAuthorization", "startUpdatingLocation", "world.places", "DevicePlaces", "MapUserLocationButton", "showsUserLocation"):
        assert never not in view, never
    locate = view.split("private func locate() {")[1].split("\n    }\n")[0]
    assert "let manager = CLLocationManager()" in locate and "manager.requestWhenInUseAuthorization()" in locate
    assert "locating = true" in locate
    assert view.count("CLLocationManager()") == 1
    assert "if locating {\n                UserAnnotation()\n            }" in view
    assert "@State private var locating = false" in view and "@State private var locator: CLLocationManager?" in view
    project = (SWIFT / "BGUCats.xcodeproj" / "project.pbxproj").read_text()
    assert "INFOPLIST_KEY_NSLocationWhenInUseUsageDescription" in project
    assert "NSLocationAlways" not in project
    # The model knows nothing of MapKit: the drawing can be replaced alone.
    assert "import MapKit" not in model and "import SwiftUI" not in model
    assert "import MapKit" in view
    assert "MapKit" not in "".join(t for n, t in sources().items() if n not in ("MapView.swift", "CampusMap.swift"))


def test_the_map_is_the_designs():
    # docs/ui-v4-spec.md, §9a (`58:1289`): Apple's map, muted, no points of
    # interest, none of its controls; each habitat three circles of
    # falling strength; the cats as photos in circles, the chosen one
    # 58 pt with a 3 pt orange ring, the others 34 pt at 70 %; the map's
    # own selection, so the empty map tapped hides the card.
    _, view = map_sources()
    assert ".mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))" in view
    assert ".mapControlVisibility(.hidden)" in view
    assert "Map(position: $camera, selection: chosen) {" in view
    assert "MapCircle(center: MapView.point(habitat.region.lat, habitat.region.lon), radius: radius)" in view
    assert ".tag(pin.cat.id)" in view
    marker = view.split("private struct CatMarker: View {")[1].split("\n}\n")[0]
    assert ".frame(width: chosen ? 58 : 34, height: chosen ? 58 : 34)" in marker
    assert ".stroke(chosen ? Color.orange : Color.white, lineWidth: chosen ? 3 : 2)" in marker
    assert ".opacity(faint ? 0.7 : 1)" in marker
    # The card: glass, opening the cat's page; the pill's ✕ every cat.
    assert ".glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))" in view
    assert '.accessibilityIdentifier("map.card")' in view and '.accessibilityIdentifier("map.filter.clear")' in view


def test_the_map_model_groups_the_cats_by_their_place():
    # Swift does not run on Linux and the project has no unit-test target
    # (adding one is the owner's project file): the model's rules, read.
    model, _ = map_sources()
    body = model.split("struct CampusMap: Equatable {")[1].split("\n}\n")[0]
    # Each habitat is a place of the copy, in its order, with the cats
    # whose regionId is that place: an unknown or missing one is in none.
    assert "init(cats: [Cat], regions: [Campus.Region] = Campus.regions) {" in body
    assert "habitats = regions.map { region in" in body
    assert "cats.filter { $0.regionId == region.id }" in body
    assert body.count("habitats =") == 1
    # A cat with no cover has no marker (a marker is its photo); only a
    # habitat with someone living there glows.
    assert "cats.filter { $0.cover != nil }" in body
    assert "habitats.filter { !$0.cats.isEmpty }" in body
    # Never a point of a cat's own: one alone stands at its place's
    # middle, more on a ring around it, three glows at the middle.
    spot = body.split("static func spot(")[1]
    assert "guard count > 1 else { return (region.lat, region.lon) }" in spot
    assert "static let glows: [Double] = [45, 30, 16]" in body
    # The web app's order: grade, then name.
    web = (REPO / "web" / "social" / "map.js").read_text()
    assert "(b.gpa ?? 0) - (a.gpa ?? 0) || (a.name || \"\").localeCompare(b.name || \"\")" in web
    assert "return x > y" in body and '(a.name ?? "").localizedCompare(b.name ?? "") == .orderedAscending' in body
    # The stand-in campus the walk reads: one cat in the library, one in
    # the engineering building, one with no place.
    campus = sources()["Backend.swift"].split("final class StandInBackend")[1].split("static let campus = [")[1].split("    ]\n")[0]
    places = re.findall(r'regionId: "(\w+)"', campus)
    assert sorted(places) == ["engineering", "library"]
    # The map opens on the cat it was opened from.
    assert "init(world: World, catId: String?) {" in model and "chosen = catId" in model


def test_the_map_opens_from_a_cats_page_only():
    code = sources()
    cat = code["CatView.swift"]
    assert "map = MapRoute(catId: detail.cat.id)" in cat
    assert "Button(MapWords.showOnMap, systemImage: \"map\")" in cat
    assert "MapView(world: world, session: session, catId: route.catId)" in cat
    assert "if showsMap, case .loaded(let detail) = phase {" in cat
    # The gallery has no map (§6): the whole campus is the ✕ on the
    # filter pill.
    assert "MapView(" not in code["CatsView.swift"] and "cats.map" not in code["CatsView.swift"]
    # The cat met in Scan opens it on that cat.
    assert "MapView(world: world, session: session, catId: detail?.cat.id)" in code["ScanScreens.swift"]
    # A cat's page opened from the map has no way to the map again.
    assert "CatView(world: world, session: session, catId: route.id, showsMap: false)" in code["MapView.swift"]


def test_the_maps_trail_says_neither_which_place_nor_whose():
    model, view = map_sources()
    marks = re.findall(r"trail\.mark\((.*)\)", model + view)
    assert sorted(set(marks)) == ['"map: located"', '"map: opened a cat"', '"map: opened"', 'id == nil ? "map: every cat" : "map: a cat"']


def test_the_walk_keeps_the_maps_pictures_in_both_looks():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    walk = tests.split("private func mapLaunch(look: String) {")[1].split("\n    }\n")[0]
    for name in ("map", "map-other", "map-every-cat"):
        assert f'keep(app, "{name}-\\(look)")' in walk, name
    # On what the app draws over the map, never on the map's tiles.
    for words in (
        '"These places are stand-ins until the real ones are set."',
        'expect(app, "map.filter", "Mitzi")',
        'expect(app, "map.filter", "Shachor")',
        '"map: opened"',
        '"map: a cat"',
        '"map: every cat"',
    ):
        assert words in walk, words
    # Opened from a cat's page: the gallery has no map button.
    assert 'app.buttons["cat.map"].firstMatch' in walk and "cats.map" not in walk.replace('find(app, "cats.map")', "")
    # A launch after the feeding's, in both looks: no fourteenth test.
    for look in ("light", "dark"):
        pair = tests.split(f"func testBlockedAndFeedingIn{look.title()}() {{")[1].split("\n    }\n")[0]
        assert f'mapLaunch(look: "{look}")' in pair, look
    # The cat's page, with its map circle, in the every-screen walk.
    cat = tests.split('keep(app, "cat-\\(look)")')[0].rsplit("// Mitzi's page", 1)[1]
    assert 'app.buttons["cat.map"].firstMatch' in cat and 'XCTAssertEqual(toMap.label, "Show on map")' in cat
    # The README no longer lists it as missing.
    missing = (SWIFT / "README.md").read_text().split("## Not here yet")[1]
    assert "map" not in missing.lower()


# ---------------------------------------------------------- cases (#201)


def server_tuple(name):
    """A tuple of words in src/common/cases.py, read as text: this file
    imports nothing new for it."""
    server = (REPO / "src" / "common" / "cases.py").read_text()
    return re.findall(r'"(\w+)"', re.search(rf"^{name} = \(([^)]*)\)", server, re.MULTILINE).group(1))


def test_a_case_sends_only_what_the_server_takes():
    # What the Swift app sends and the server accepts cannot drift: the
    # kinds, urgencies and canStay values, and the statuses it has words
    # for, are the server's, in its order.
    models = sources()["Models.swift"]
    case = models.split("struct CatCase:")[1].split("\n}\n")[0]
    for swift, server in (("kinds", "KINDS"), ("urgencies", "URGENCIES"), ("stays", "STAYS"), ("steps", "STATUSES")):
        listed = re.findall(r'"(\w+)"', re.search(rf"static let {swift} = \[([^\]]*)\]", case).group(1))
        assert listed == server_tuple(server), swift
    server = (REPO / "src" / "common" / "cases.py").read_text()
    assert "TEXT_MAX = 280" in server and "PHOTOS_MIN, PHOTOS_MAX = 1, 6" in server
    assert "static let photoLimit = 6" in case and "static let textLimit = 280" in case
    # Each has words, and one this app does not know has none: never the
    # raw word.
    words = sources()["Cases.swift"].split("enum CasesWords {")[1]
    for func, server_name in (
        ("kind", "KINDS"), ("urgency", "URGENCIES"), ("stay", "STAYS"), ("status", "STATUSES"), ("outcome", "OUTCOMES"),
    ):
        body = words.split(f"static func {func}(")[1].split("\n    }\n")[0]
        assert re.findall(r'case "(\w+)": "', body) == server_tuple(server_name), func
        assert "default: nil" in body, func
    # The body is the route's (src/app/handler.py, `_create_case`).
    body = sources()["Backend.swift"].split("struct CaseBody:")[1].split("\n}\n")[0]
    handler = (REPO / "src" / "app" / "handler.py").read_text().split("def _create_case(")[1].split("\ndef ")[0]
    for key in ("caseId", "sessionId", "photoIds", "kinds", "text", "urgency", "canStay", "catId"):
        assert f'"{key}"' in body, key
        assert f'"{key}"' in handler, key


def test_cases_use_the_planners_words_in_one_place():
    code = sources()
    words = code["Cases.swift"].split("enum CasesWords {")[1]
    for said in (
        "Does this cat look hurt or sick?",
        "Cases cannot be opened right now.",
        "You have opened three cases today.",
        "Sent. A person has not looked yet.",
        "A person has not looked yet.",
        "You have not opened a case.",
        "Your cases could not be loaded.",
        "My cases",
        "Hurt or bleeding",
        "Limping",
        "Eyes or nose",
        "Very thin",
        "Not moving",
        "A kitten alone",
        "Something else",
        "It can wait",
        "I can stay",
        "I can come back",
        "Seen by a person",
        "Someone is going",
        "Taken to a vet",
        "Treated on the spot",
        "The cat was not found",
        "Already being cared for",
        "No help was needed",
        "Closed as a false report",
        # H7 (#245): the Emergency case page and the volunteers' switch.
        "Emergency case",
        "I'm going",
        "The cat is OK",
        "You said the cat is OK",
        "The reporter",
        "Report a problem",
        "Delete my case",
        "Delete this case? It leaves everyone's list.",
        "This case is closed.",
        "This case was deleted.",
        "Tell me about cats that need help",
        "One notification for each new case. Notifications on this phone are not set up yet.",
    ):
        assert f'"{said}"' in words, said
        # Said once in the app, in that enum, so one edit changes it
        # ("Something else" is a report's reason too, with its own words;
        # "The cat is OK" is both an outcome and the button).
        if said not in ("Something else", "The cat is OK"):
            spoken = [line for text in code.values() for line in text.splitlines() if not line.strip().startswith("//")]
            assert sum(line.count(f'"{said}"') for line in spoken) == 1, said
    assert "This is not an emergency service." in words
    # Nothing the app says promises help.
    for text in code.values():
        assert not re.search(r'"[^"\n]*help is (coming|on)[^"\n]*"', text, re.IGNORECASE)


def test_cases_go_by_the_routes_of_the_api():
    live = sources()["Backend.swift"].split("final class StandInBackend")[0]
    assert 'Read.caseInfo(try await call("GET", "/cases/info", as: "case info"))' in live
    assert 'exchange("POST", "/cases", body: body.body, as: "case", quiet: true)' in live
    assert 'Read.cases(try await call("GET", "/cases/mine", as: "my cases"))' in live
    assert 'call("GET", "/cases/\\(Auth.encode(id))", as: "case page")' in live
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    for route in (
        '("GET", r"^/api/v1/cases/info$", _cases_info, "user")',
        '("GET", r"^/api/v1/cases/mine$", _my_cases, "user")',
        '("POST", r"^/api/v1/cases$", _create_case, "user")',
        '("GET", rf"^/api/v1/cases/(?P<case_id>{ID})$", _get_case, "user")',
    ):
        assert route in handler, route
    view = python_function(handler, "case_view")
    for key in ("caseId", "status", "kinds", "text", "urgency", "canStay", "cat", "photos", "createdAt", "history", "outcome", "call"):
        assert f'"{key}":' in view, key
    # Read field by field: one with no id is skipped, anything else left
    # out is drawn as nothing; and `GET /me`'s `cases.open` decides (H7).
    models = sources()["Models.swift"]
    read = models.split("static func catCase(_ json: [String: Any]) -> CatCase? {")[1].split("\n    }\n")[0]
    assert 'guard let caseId = text(json["caseId"]) else { return nil }' in read
    assert "!" not in read.replace("!=", "")
    assert '((json["cases"] as? [String: Any])?["open"] as? Bool) ?? false' in models
    assert '((json["cases"] as? [String: Any])?["alerts"] as? Bool) ?? false' in models
    info = models.split("static func caseInfo(")[1].split("\n    }\n")[0]
    assert '(json["ready"] as? Bool) == true && number != nil' in info


def test_a_case_rides_the_queue_behind_its_photos_with_an_id_made_once():
    code = sources()
    # The form queues; only the queue sends.
    assert [name for name, text in code.items() if "backend.openCase(" in text] == ["Outbox.swift"]
    assert "outbox.openCase(CaseBody(" in code["Cases.swift"]
    outbox = code["Outbox.swift"]
    send = outbox.split("private func sendCases() async -> Bool {")[1].split("\n    }\n")[0]
    # After the pass's photos; 425 is tried again with nothing on screen;
    # three a day and any other refusal leave the queue and are said.
    assert outbox.index("let behind = await sendAfter()") < outbox.index("let cased = await sendCases()")
    assert 'failure.status == 425 || failure.code == "uploading"' in send
    assert "outcome.again && failure?.status != 429" in send
    assert send.count("dropCase(body)") == 2
    # An encounter is kept while a case of it waits, across launches.
    assert "(after?.kept ?? false) || !(cases ?? []).isEmpty" in outbox
    assert outbox.count("!encounter.holds") == 2
    # The id is made once, when the form opens; the terms come first.
    cases = code["Cases.swift"]
    assert "caseId = Ulid.make()" in cases.split("struct CaseDraft")[1].split("\n}\n")[0]
    form = cases.split("private func send() async {")[1].split("\n    }\n")[0]
    assert form.index("session.termsFirst(changed: termsChanged)") < form.index("outbox.openCase(")
    assert 'case "not_ready": notReady' in cases and 'case "rate_limited": rateLimited' in cases
    # The number dials through the system: no Info.plist key is needed.
    assert 'URL(string: "tel:\\(digits)")' in cases and "openURL(address)" in cases


def test_cases_show_for_every_member_while_the_account_has_them():
    # H7: `cases.open` decides what is shown; `cases.responder` is read
    # nowhere. The ways to open a case follow `cases.member` (may open:
    # not stopped for false reports, CA8), as the server refuses a
    # stopped member's case: they are never sent to take its photos.
    code = sources()
    for name, text in code.items():
        assert "casesMember" not in text and "casesResponder" not in text, name
    models = code["Models.swift"]
    assert '(json["cases"] as? [String: Any])?["member"] as? Bool) ?? false' in models
    assert '(json["cases"] as? [String: Any])?["open"] as? Bool) ?? false' in models
    assert "if me.mayOpenCase {\n                    Button(HelpWords.reportEmergency" in code["FeedView.swift"]
    scan = code["ScanView.swift"]
    assert "asCase && session.me?.mayOpenCase == true" in scan
    assert "private var caseMember: Bool {\n        session.me?.mayOpenCase == true" in scan
    assert "mayOpenCase: !casesOff" in code["Backend.swift"]
    met = code["ScanScreens.swift"].split("struct MetScreen")[1].split("struct NewPostScreen")[0]
    assert "if session.me?.mayOpenCase == true, outbox.flow != nil {" in met
    # A line, not a question: no alert, no badge.
    line = met.split("if session.me?.mayOpenCase == true, outbox.flow != nil {")[1].split('.accessibilityIdentifier("scan.case")')[0]
    assert "CasesWords.line" in line and ".alert" not in line and ".badge" not in line
    profile = code["ProfileView.swift"]
    assert "if me.casesOpen {\n                    NavigationLink {\n                        MyCasesView(world: world, session: session)" in profile
    assert [name for name, text in code.items() if "MyCasesView(" in text and name != "Cases.swift"] == ["ProfileView.swift"]
    # The responders' row and lists are gone: Help needed is that list.
    assert "ResponderCasesView" not in "".join(code.values()) and "CasesResponders.swift" not in code
    assert "row.responder-cases" not in profile
    # An admin is still `role == admin`.
    assert 'role == "admin"' in code["Models.swift"].split("var isAdmin: Bool {")[1].split("\n    }\n")[0]
    # The stand-in has cases unless told otherwise, and an admin on "-admin".
    assert "casesOpen: !casesOff" in code["Backend.swift"]
    assert 'role: admin ? "admin" : "user"' in code["Backend.swift"]
    app = code["BGUCatsApp.swift"]
    for flag in ('"-casesOff"', '"-casesNotReady"', '"-noCases"', '"-admin"', '"-noOpenCases"'):
        assert flag in app, flag
    assert '"-responder"' not in app


def test_the_trail_marks_cases_and_never_what_was_reported():
    code = sources()
    marks = re.findall(r"trail\.mark\((.*)\)", code["Cases.swift"])
    for line in ('"case: form opened"', '"case: queued"', '"case: sent"', '"my cases: opened"', '"my cases: \\(answer.count) listed"'):
        assert line in marks, line
    assert '"case: refused (\\(code ?? "no code"))"' in marks
    backend = code["Backend.swift"].split("final class StandInBackend")[0]
    assert 'trail.mark("api: case \\(answer.status) in \\(Int(Date().timeIntervalSince(began) * 1000)) ms")' in backend
    assert 'trail.mark("api: case refused (\\(refusal.code ?? "\\(refusal.status)"))")' in backend
    outbox = re.findall(r"trail\.mark\((.*)\)", code["Outbox.swift"].split("private func sendCases()")[1].split("private func dropCase")[0])
    for mark in marks + outbox + ['"case: line tapped"']:
        for word in ("kind", "text", "urgency", "stay", "number", "label", "catId", "catName", "caseId", "photo"):
            for taken in re.findall(r"\\\((.*?)\)", mark):
                assert word not in taken, mark


def test_the_walk_keeps_the_cases_pictures_in_both_looks():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    for look in ("light", "dark"):
        assert f'func testCases{"In" + look.title()}() {{\n        cases(look: "{look}")' in tests, look
    whole = tests.split("private func cases(look: String) {")[1].split("\n    /// Scan a cat (docs/ui-v4-spec.md")[0]
    for name in ("met-case-line", "case-form", "case-sent", "my-cases", "case-closed", "case-form-not-ready", "my-cases-none"):
        assert f'keep(app, "{name}-\\(look)")' in whole, name
    # A case sent from an encounter, found in My cases; nothing of cases
    # with the account's flag off: no Help needed, no dot, no switch.
    assert '"case 1 kinds hurt urgency now stay stay cat c1 photos 1 no-note"' in whole
    off = whole.split("private func casesOff(look: String) {")[1].split("\n    }\n")[0]
    for absent in ("scan.case", "row.my-cases", "feed.tab.help", "feed.help.dot", "profile.case-alerts"):
        assert f'XCTAssertFalse(find(app, "{absent}").exists' in off, absent
    assert '["-uiTesting", "-look", look, "-casesOff"]' in whole
    assert '["-uiTesting", "-look", look, "-casesNotReady", "-noCases"]' in whole
    # The stand-in has a case in each status, the closed one with how it
    # ended, and one with a status and an outcome this app does not know.
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    made_up = stand_in.split("private var madeUpCases")[1].split("\n    }\n")[0]
    for status in server_tuple("STATUSES") + ["paused"]:
        assert f'status: "{status}"' in made_up or f'"status": "{status}"' in made_up, status
    assert 'outcome: "vet"' in made_up and '"outcome": "adopted"' in made_up
    # The README no longer lists them as missing.
    missing = (SWIFT / "README.md").read_text().split("## Not here yet")[1]
    assert "My cases" not in missing


# ------------------------------------------ the Emergency case page (H7, #245)


def server_number(name):
    """A number in src/common/cases.py, found by its name alone: a later
    line that keeps the value keeps this test (#205)."""
    server = (REPO / "src" / "common" / "cases.py").read_text()
    return int(re.search(rf"\b{name}\s*=\s*(\d+)", server).group(1))


def test_the_outcomes_and_the_reports_target_are_the_servers():
    # Matched loosely: the names of the server's tuples and numbers, never
    # a whole line, so a change to its code that keeps the values keeps
    # this test.
    models = sources()["Models.swift"]
    case = models.split("struct CatCase:")[1].split("\n}\n")[0]
    outcomes = re.findall(r'"(\w+)"', re.search(r"static let outcomes = \[([^\]]*)\]", case).group(1))
    # Every outcome, in the server's order: "The cat is OK" first.
    assert outcomes == server_tuple("OUTCOMES") and outcomes[0] == "ok"
    assert int(re.search(r"static let oksToClose = (\d+)", case).group(1)) == server_number("OKS_TO_CLOSE")
    assert int(re.search(r"static let messageLimit = (\d+)", case).group(1)) == server_number("MESSAGE_MAX")
    # A case is reported as the server takes it: `case` among its targets.
    reports = (REPO / "src" / "common" / "reports.py").read_text()
    targets = re.findall(r'"(\w+)"', re.search(r"^TARGETS = \(([^)]*)\)", reports, re.MULTILINE).group(1))
    report = sources()["ReportView.swift"].split("init(caseId: String, world: World) {")[1].split("\n    }\n")[0]
    sent = re.search(r'targetType = "(\w+)"', report).group(1)
    assert sent == "case" and sent in targets
    words = sources()["Cases.swift"].split("enum CasesWords {")[1]
    close = words.split("static func closeAs(")[1].split("\n    }\n")[0]
    assert '"false_report" ? "A false report"' in close and "self.outcome(outcome)" in close
    # The stand-in takes what the server takes, and nothing else.
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    close_case = stand_in.split("func closeCase(")[1].split("\n    }\n")[0]
    assert "CatCase.outcomes.contains(outcome)" in close_case and '"admins_only"' in close_case
    ok = stand_in.split("func catIsOK(")[1].split("\n    }\n")[0]
    assert "after.count >= CatCase.oksToClose" in ok and 'outcome: "ok"' in ok


def test_the_actions_on_a_case_go_by_the_routes_of_the_api():
    live = sources()["Backend.swift"].split("final class StandInBackend")[0]
    assert 'Read.cases(try await call("GET", "/cases", as: "open cases"))' in live
    assert 'exchange(on ? "PUT" : "DELETE", "/cases/\\(Auth.encode(caseId))/going"' in live
    assert 'exchange(on ? "PUT" : "DELETE", "/cases/\\(Auth.encode(caseId))/ok"' in live
    assert 'exchange("PUT", "/cases/\\(Auth.encode(id))/status"' in live and '["status": "closed", "outcome": outcome]' in live
    assert 'exchange("DELETE", "/cases/\\(Auth.encode(id))"' in live
    assert '"POST", "/cases/\\(Auth.encode(caseId))/messages"' in live
    assert 'body: ["messageId": messageId, "text": text]' in live
    assert 'call("PATCH", "/me", body: ["caseAlerts": on], as: "case alerts")' in live
    # The trail lines the issue names, from the one `marked`.
    for name in ("case going", "case ok", "case status", "case delete", "case message"):
        assert f'marked("{name}")' in live, name
    assert 'trail.mark("api: \\(name) \\(answer.status) in \\(Int(Date().timeIntervalSince(began) * 1000)) ms")' in live
    # A 409 carries the case as it is now.
    assert 'current: status == 409 ? (json["case"] as? [String: Any]).flatMap(Read.catCase) : nil' in live
    handler = (REPO / "src" / "app" / "handler.py").read_text()
    for name in ("_list_cases", "_set_case_status", "_post_case_message", "_delete_case", "_set_going", "_unset_going", "_set_ok", "_unset_ok"):
        assert re.search(rf'\("(GET|PUT|POST|DELETE)", r?f?"\^/api/v1/cases[^"]*", {name}, "user"\)', handler), name
    assert '"caseAlerts"' in handler
    view = python_function(handler, "case_view")
    for field in ("going", "goingByMe", "ok", "okByMe", "mine", "messages"):
        assert f'"{field}"' in view, field
    models = sources()["Models.swift"]
    read = models.split("static func catCase(_ json: [String: Any]) -> CatCase? {")[1].split("\n    }\n")[0]
    for field in ("going", "ok", "goingByMe", "okByMe", "mine"):
        assert f'json["{field}"]' in read, field
    message = python_function(handler, "_message_view")
    read = models.split("static func caseMessage(")[1].split("\n    }\n")[0]
    for key in ("messageId", "from", "name", "text", "at", "mine"):
        assert f'"{key}"' in message, key
        assert f'json["{key}"]' in read, key


def test_help_needed_lists_every_open_case_for_every_member():
    help = sources()["HelpNeeded.swift"]
    model = help.split("final class HelpModel")[1].split("\n}\n")[0]
    assert "me.casesOpen" in model.split("static func reads(")[1].split("\n    }\n")[0]
    assert "let read = try await world.backend.openCases()" in model and "myCases" not in model
    # In the server's order: open ones kept, nothing sorted.
    assert "read.filter(\\.isOpen)" in model and "sorted" not in model
    # "I can help": the terms first, then `going`, on or off.
    go = model.split("func help(_ shown: CatCase, session: Session) async {")[1].split("\n    }\n")[0]
    assert "guard helping == nil, !shown.mine else { return }" in go
    assert go.index("session.termsFirst(") < go.index("world.backend.going(caseId: shown.id, on: !shown.goingByMe)")
    assert 'case "closed":' in go and "CasesWords.isClosed" in go
    # The trail says how many, never which.
    for mark in re.findall(r"trail\.mark\((.*)\)", help):
        for taken in re.findall(r"\\\((.*?)\)", mark):
            assert taken.startswith(("cases.count", "(error as? ApiError")), mark
    assert '"cases: help needed"' in help


def test_the_emergency_card_is_the_designs():
    help = sources()["HelpNeeded.swift"]
    card = help.split("struct EmergencyCard: View {")[1].split("\n}\n")[0]
    assert 'static let emergency = "EMERGENCY"' in help and "Text(HelpWords.emergency)" in card
    assert 'case "hurt": return "Injured cat"' in help
    assert 'static let canHelp = "I can help"' in help
    # "I can help", red prominent glass; "I'm going" once said; never on
    # the member's own case, which says "Your case".
    assert "if !shown.mine {\n                Button(action: help) {" in card
    assert "shown.goingByMe ? CasesWords.imGoing : HelpWords.canHelp" in card
    assert ".buttonStyle(.glassProminent)\n                .tint(.red)" in card
    assert "if shown.mine {\n                    Text(HelpWords.yourCase)" in card
    assert 'static let yourCase = "Your case"' in help
    # How many are on the way, in green; the plain overdue mark.
    assert "HelpWords.onTheWay(shown.going.count)" in card and ".foregroundStyle(.green)" in card
    assert '"\\(count) on the way"' in help
    assert "if shown.overdue {" in card and "CasesWords.waitingLong" in card
    assert "ShareLink(item: HelpWords.share(shown))" in card
    # The map only when the case carries a place.
    assert "if let place = shown.place, let address = CaseView.maps(place) {" in card
    assert "openCat(catId)" in card and 'static func possibly(_ name: String) -> String {\n        "Possibly \\(name)"' in help
    assert ".onTapGesture(perform: open)" in card
    assert '.accessibilityIdentifier("case.\\(shown.id)")' in card
    # No photo, no place in words, no distance.
    for absent in ("PhotoView", "place.lat", "accuracy", "distance"):
        assert absent not in card, absent
    share = help.split("static func share(_ shown: CatCase) -> String {")[1].split("\n    }\n")[0]
    assert "place" not in share and "reporter" not in share
    assert 'static let noneOpen = "No one needs help right now."' in help
    # Its page, on Feed's stack; back from it, the list is read again.
    view = feed_view()
    assert "CaseView(world: world, session: session, caseId: route.id)" in view
    assert "path.append(CaseRoute(id: open.id))" in view
    assert "Task { await help.help(open, session: session) }" in view
    assert "if now < before && now == 0 && tab == .help {" in view


def test_the_emergency_case_page_is_one_page_for_everyone():
    code = sources()
    page = code["CaseView.swift"].split("struct CaseView: View {")[1].split("\nstruct CloseCaseSheet")[0]
    assert ".navigationTitle(CasesWords.pageTitle)" in page
    assert 'static let pageTitle = "Emergency case"' in code["Cases.swift"]
    # The menu: Share, Report a problem, the reporter's Delete my case.
    menu = page.split("private func menu(_ shown: CatCase) -> some View {")[1].split("\n    }\n")[0]
    assert "ShareLink(item: HelpWords.share(shown))" in menu
    assert "CasesWords.reportProblem" in menu and "if shown.mine {" in menu and "CasesWords.deleteMine" in menu
    assert ".alert(CasesWords.deleteAsk, isPresented: $deleteAsked)" in page
    assert "ReportView(caseId: caseId, world: world)" in page
    # The map only with a place, and nothing without.
    assert "if let place = shown.place {\n                map(place)\n            }" in page
    assert "interactionModes: []" in code["MapView.swift"].split("struct CaseMap")[1]
    # Pinned above the tab bar; neither action on one's own case.
    assert ".safeAreaInset(edge: .bottom, spacing: 0) {" in page
    bottom = page.split("@ViewBuilder private func bottom(_ shown: CatCase) -> some View {")[1].split("\n    }\n")[0]
    assert "let others = shown.isOpen && !shown.mine" in bottom and "let closable = shown.isOpen && admin" in bottom
    assert "shown.okByMe ? CasesWords.youSaidOK : CasesWords.catIsOK" in bottom
    assert "CasesWords.okCount(shown.ok.count)" in bottom
    standing = page.split("@ViewBuilder private func standing(_ shown: CatCase) -> some View {")[1].split("\n    }\n")[0]
    assert "if shown.overdue {" in standing and "CasesWords.overdue" in standing and "CallButton(" in standing
    # 409 closed reads the case again and says so; 404 says it was
    # deleted, and goes back.
    act = page.split("private func act(")[1].split("\n    }\n")[0]
    assert act.index("termsFirst(") < act.index("try await send()")
    assert 'case "closed":' in act and "await load()" in act and "notice = CasesWords.isClosed" in act
    assert 'case "gone":\n                gone()' in act
    assert "goneShown = true" in page and "dismiss()" in page.split(".alert(CasesWords.isDeleted")[1].split("}\n            }")[0]
    load = page.split("private func load() async {")[1].split("\n    }\n")[0]
    assert "status == 404" in load and "gone()" in load
    # The updates, and the reporter's messages read "The reporter".
    assert "CasesWords.onTheWay(helper.name)" in page and "CasesWords.saysOK(helper.name)" in page
    assert 'message.from == "reporter" ? CasesWords.theReporter' in page
    assert '"\\(count) of \\(CatCase.oksToClose) people say the cat is OK"' in code["Cases.swift"]
    # An admin's Close…, "The cat is OK" first; a false report asked again.
    sheet = code["CaseView.swift"].split("struct CloseCaseSheet")[1]
    assert "ForEach(CatCase.outcomes, id: \\.self)" in sheet
    assert 'if outcome == "false_report" {\n                                falseAsked = true' in sheet
    # Only the page moves a case; opening it is a read.
    task = page.split(".task {")[1].split("\n            }\n")[0]
    assert "await load()" in task and "going" not in task
    for call in ("backend.going(", "backend.catIsOK(", "backend.closeCase(", "backend.deleteCase("):
        users = sorted(name for name, text in code.items() if call in text)
        assert users == (["CaseView.swift", "HelpNeeded.swift"] if call == "backend.going(" else ["CaseView.swift"]), call


def test_a_message_has_one_id_until_the_server_has_it():
    page = sources()["CaseView.swift"].split("struct CaseView: View {")[1].split("\nstruct CloseCaseSheet")[0]
    assert "@State private var messageId = Ulid.make()" in page
    send = page.split("private func sendMessage() async {")[1].split("\n    }\n")[0]
    assert send.index("termsFirst(") < send.index("backend.sendCaseMessage(") < send.index("messageId = Ulid.make()")
    # A failure leaves the words in the field: only a success empties it.
    assert send.count('draft = ""') == 1 and send.index('draft = ""') < send.index("} catch {")
    assert 'case "closed":\n                messagesClosed = true' in send
    words = sources()["Cases.swift"].split("enum CasesWords {")[1]
    assert 'static let messagesLimit = "That is enough messages on this case for today."' in words
    assert 'case "rate_limited": messagesLimit' in words.split("static func messageRefused(")[1]
    # The field only while the case is open, up to the server's length.
    assert "} else if shown.isOpen {\n                field" in page and "CatCase.messageLimit" in page


def test_the_trail_marks_a_case_and_never_who_or_what():
    code = sources()
    marks = re.findall(r"trail\.mark\((.*)\)", code["CaseView.swift"] + code["HelpNeeded.swift"] + code["ReportView.swift"] + code["ProfileView.swift"])
    for line in ('"cases: help needed"', '"case: deleted"', '"case: reported"', '"case: message sent"',
                 'now.caseAlerts ? "profile: case alerts on" : "profile: case alerts off"'):
        assert line in marks, line
    for mark in re.findall(r"trail\.mark\((.*)\)", code["CaseView.swift"] + code["HelpNeeded.swift"]):
        for taken in re.findall(r"\\\((.*?)\)", mark):
            for word in ("text", "draft", "words", "name", "outcome", "caseId", "reporter", "message.", "sent.", "place", "lat"):
                assert word not in taken, mark


def test_the_volunteers_switch_reads_and_writes_case_alerts():
    profile = sources()["ProfileView.swift"]
    section = profile.split("// The volunteers' switch (CA13)")[1].split("// The settings (§16a)")[0]
    assert "if me.casesOpen {" in section and "Toggle(isOn: alertsBinding)" in section
    assert "CasesWords.alertsTitle" in section and "CasesWords.alertsNote" in section
    assert '.accessibilityIdentifier("profile.case-alerts")' in section
    assert "_alerts = State(initialValue: (session.me ?? me).caseAlerts)" in profile
    set_alerts = profile.split("private func setAlerts(_ on: Bool) async {")[1].split("\n    }\n")[0]
    assert "world.backend.setCaseAlerts(on)" in set_alerts and "session.update(now)" in set_alerts
    # A failure puts the switch back and says so.
    failed = set_alerts.split("} catch {")[1]
    assert "alerts = !on" in failed and "alertsSaid = CasesWords.alertsFailed" in failed


def test_the_stand_in_counts_two_different_people_and_keeps_the_admins_view():
    stand_in = sources()["Backend.swift"].split("final class StandInBackend")[1]
    # Second Tester already says CB2's cat is OK; the member's is the
    # second. Second Tester is on the way to CA2.
    assert 'private static let okBefore = ["CB2": ["u-b"]]' in stand_in
    assert 'private static let goingBefore = ["CA2": ["u-b"]]' in stand_in
    helpable = stand_in.split("private func helpable(")[1].split("\n    }\n")[0]
    assert '"own_case"' in helpable and '"closed"' in helpable and "current: Read.catCase(view(found))" in helpable
    # The first other reader of a sent case makes it seen.
    page = stand_in.split("func catCase(id: String)")[1].split("\n    }\n")[0]
    assert 'found.reporter != StandInBackend.memberId && status(of: found) == "sent"' in page
    # Who reported it, who made each step and the place: an admin's alone.
    view = stand_in.split("private func view(")[1].split("\n    }\n")[0]
    assert "guard admin else {\n            made[\"place\"] = nil" in view
    assert '"reporter" && !admin' in view
    delete = stand_in.split("func deleteCase(id: String)")[1].split("\n    }\n")[0]
    assert '"not_yours"' in delete and "casesDeleted.insert(id)" in delete


def test_the_walk_keeps_the_emergency_case_pictures_in_both_looks():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    for look in ("light", "dark"):
        assert f'func testEmergencyCase{"In" + look.title()}() {{\n        emergency(look: "{look}")' in tests, look
    assert "testResponders" not in tests
    whole = tests.split("private func emergency(look: String) {")[1].split("\n    /// Feed's Help needed tab.")[0]
    for name in (
        "case-page", "case-going", "case-ok-closed", "case-messages", "case-overdue-page", "case-delete-ask",
        "case-place", "case-no-place", "case-close-ask", "case-closed-admin", "home-help-none", "profile-case-alerts",
    ):
        assert f'keep(app, "{name}-\\(look)")' in whole, name
    # The issue's "Done when": going, a second OK closing, the reporter
    # deleting theirs, a report sent, a page with and without a place, and
    # the switch on after Profile is opened again.
    for line in ('"case going CB3 on"', '"case ok CB2 closed"', '"case delete CA4"', '"report case spam"',
                 '"case status CB2 closed vet"', '"case alerts on"'):
        assert line in whole, line
    assert 'XCTAssertEqual(mine.label, "Test Member is on the way")' in whole
    assert 'expect(app, "case.state", "The cat is OK")' in whole
    assert 'XCTAssertEqual(again.value as? String, "1"' in whole
    assert '["-uiTesting", "-look", look, "-admin"]' in whole and '["-uiTesting", "-look", look, "-noOpenCases"]' in whole
    missing = (SWIFT / "README.md").read_text().split("## Not here yet")[1]
    assert "Emergency case" not in missing


# ---------------------------- cases: where, nobody yet, on its own (#221)


def test_a_case_carries_the_phones_exact_place_as_the_server_takes_it():
    code = sources()
    places = code["Places.swift"]
    # Exact: a struct of its own, never `Fix`, which rounds for photos.
    exact = places.split("struct ExactPlace")[1].split("\n}\n")[0]
    assert "rounded" not in exact and "accuracyM" in exact
    assert "var exact: ExactPlace? { get }" in places
    device = places.split("final class DevicePlaces")[1].split("final class StandInPlaces")[0]
    accuracy_max = server_number("PLACE_ACCURACY_MAX_M")
    assert f"horizontalAccuracy <= {accuracy_max}" in device and "horizontalAccuracy > 0" in device
    # The body: `place` with `lat`, `lon`, `accuracyM`, only when there is
    # one (matched loosely: the server's names, not its lines).
    server = (REPO / "src" / "common" / "cases.py").read_text()
    assert "def clean_place(" in server and '"accuracyM"' in server
    body = code["Backend.swift"].split("struct CaseBody")[1].split("\n}\n")[0]
    assert "var place: ExactPlace? = nil" in body
    assert 'body["place"] = ["lat": place.lat, "lon": place.lon, "accuracyM": place.accuracyM]' in body
    # The form reads it at "Send", and says before it whether it goes.
    form = code["Cases.swift"].split("struct CaseForm")[1].split("struct CallButton")[0]
    send = form.split("private func send()")[1].split("\n    }\n")[0]
    assert "let place = world.places.exact" in send and "place: place" in send
    assert 'world.trail.mark(place == nil ? "case: no place" : "case: place sent")' in send
    for words in ("CasesWords.placeSent", "CasesWords.noPlace"):
        assert words in form, words
    # Never in the trail: no mark of the cases' files holds a place.
    for name in ("Cases.swift", "CaseView.swift", "HelpNeeded.swift", "ScanView.swift", "Places.swift"):
        for mark in re.findall(r"trail\.mark\((.*)\)", code[name]):
            for taken in re.findall(r"\\\((.*?)\)", mark):
                # Whether there is one may be said; never what it is.
                taken = re.sub(r'"[^"]*"', "", taken.replace("place == nil", ""))
                for word in ("lat", "lon", "accuracy", "place", "exact", "fix"):
                    assert word not in taken.lower(), (name, mark)


def test_a_cases_place_is_shown_only_when_the_server_sends_it():
    code = sources()
    # My cases and the form never read a case's place.
    cases = code["Cases.swift"]
    mine = cases.split("struct MyCasesView")[1].split("enum CasesWords")[0]
    assert "place" not in mine.lower()
    draft = cases.split("struct CaseDraft")[1].split("struct CaseSheet")[0]
    assert "place" not in draft.lower()
    form = cases.split("struct CaseForm")[1].split("struct CallButton")[0]
    assert re.search(r"\.place\b(?!-)", form.replace("world.places", "")) is None
    # The stand-in, as `case_view` today: the place in an admin's view
    # alone; a closed case's rounded with no accuracy.
    stand_in = code["Backend.swift"].split("final class StandInBackend")[1]
    view = stand_in.split("private func view(")[1].split("\n    }\n")[0]
    assert '== "closed"' in view and "* 1000).rounded() / 1000" in view
    # It has a case with a place, one without, and a closed one with one.
    others = stand_in.split("private var othersCases")[1].split("\n    }\n")[0]
    assert others.count("place: [") == 2
    assert others.split('"CB2"')[1].split("madeUpCase(")[0].count("place:") == 0


def test_the_case_page_opens_maps_and_draws_its_own_map():
    code = sources()
    page = code["CaseView.swift"]
    assert 'URLComponents(string: "https://maps.apple.com/")' in page
    assert 'world.trail.mark("case: opened in Maps")' in page and "CasesWords.openInMaps" in page
    # The map is drawn where MapKit is, and asks nothing of the phone.
    case_map = code["MapView.swift"].split("struct CaseMap")[1]
    assert "MapCircle(center: point, radius: accuracyM)" in case_map and "Marker(" in case_map and ".tint(.red)" in case_map
    for asking in ("UserAnnotation", "MapUserLocationButton", "world.places"):
        assert asking not in case_map
    read = code["Models.swift"].split("static func casePlace(")[1].split("\n    }\n")[0]
    assert "(-90...90).contains(lat)" in read and "(-180...180).contains(lon)" in read


def test_nobody_having_looked_is_said_plainly_from_the_servers_waiting():
    code = sources()
    server = (REPO / "src" / "common" / "cases.py").read_text()
    assert "def waiting(" in server and '"overdue"' in server and "WAIT_FOR_A_PERSON" in server
    models = code["Models.swift"]
    assert 'json["waiting"]' in models and 'waiting["overdue"]' in models
    assert "waiting?.overdue == true" in models
    cases = code["Cases.swift"]
    overdue = cases.split("struct OverdueSection")[1].split("\n}\n")[0]
    assert "CasesWords.overdue" in overdue and "CallButton(" in overdue
    words = cases.split("enum CasesWords {")[1]
    assert 'static let overdue = "No one has looked at this case yet."' in words
    assert 'static let waitingLong = "Waiting over two hours"' in words
    # My cases says it above its list.
    mine = cases.split("struct MyCasesView")[1].split("enum CasesWords")[0]
    assert mine.index("OverdueSection(") < mine.index("ForEach(cases)")
    # Never a promise of help.
    assert "help is coming" not in words.lower()


def test_a_case_on_its_own_makes_an_encounter_and_nothing_else():
    code = sources()
    scan = code["ScanView.swift"]
    # Offered until the member has taken a photo of their own: what the
    # camera took by itself does not hide it.
    start = scan.split("if caseMember && !alone && !composing && noneByHand {")[1].split('.accessibilityIdentifier("scan.case-start")')[0]
    by_hand = scan.split("private var noneByHand: Bool {")[1].split("\n    }\n")[0]
    assert "shots.allSatisfy { auto.ids.contains($0.id) }" in by_hand
    assert 'world.trail.mark("case: started on its own")' in start and "CasesWords.start" in scan
    assert "session.me?.mayOpenCase == true" in scan.split("private var caseMember: Bool {")[1].split("\n    }\n")[0]
    # Through the same queue, then straight to the form.
    send = scan.split("private func sendForCase() async {")[1].split("\n    }\n")[0]
    assert "world.outbox.send(photos, lateFix: world.places.fix, alone: true)" in send
    assert "caseDraft = CaseDraft(flow: flow)" in send
    # Never "Which cat is it?" for its photos: "Next" goes to the form, and
    # a kept flow of a case opens the form again.
    ready = scan.split("private func ready() {")[1].split("\n    }\n")[0]
    assert ready.index("if alone {") < ready.index("stage = .which")
    resume = scan.split("private func resume() {")[1].split("\n    }\n")[0]
    assert resume.index("if flow.isAlone {") < resume.index("stage = .which")
    flow = code["ScanFlow.swift"]
    assert "var alone: Bool?" in flow
    assert "!isAlone || (step == .sent && catId == nil && !unsure && proposal == nil && postId == nil)" in flow
    outbox = code["Outbox.swift"]
    assert "func send(_ photos: [Chosen], lateFix: Fix?, alone: Bool = false)" in outbox
    assert "startFlow(encounterId: encounter.id, photos: photos, alone: alone)" in outbox


def test_the_walk_keeps_the_pictures_of_221_in_both_looks():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    # Launches of the cases' test: the step holds eighteen tests, and a
    # pair of its own would be the nineteenth.
    cases = tests.split("private func cases(look: String) {")[1].split("private func emergency(look: String) {")[0]
    assert "\n        caseAlone(look: look)\n" in cases.split("private func caseSent(")[0]
    alone = cases.split("private func caseAlone(look: String) {")[1]
    for name in ("camera-with-case-entry", "case-form-alone", "case-overdue"):
        assert f'keep(app, "{name}-\\(look)")' in alone, name
    assert '"case 1 kinds limping urgency today stay back cat none photos 1 no-note"' in alone
    assert '$0.hasPrefix("pick") || $0.hasPrefix("proposal") || $0.hasPrefix("post")' in alone
    assert 'expect(app, "case.place-line", "Your exact location is sent' in cases
    assert 'keep(app, "case-form-\\(look)")' in cases
    assert 'XCTAssertFalse(find(app, "scan.case-start").exists' in cases


# ------------------------------------------------------------ recognition


def test_a_pick_with_a_guess_is_what_the_server_takes():
    # `_record_pick`: the model's version as `_model_version_param` takes
    # it, up to PICK_SHOWN cats shown, up to MAX_PREDICTION_CATS ranked,
    # each a cosine. The web app shows three (`SHOWN`).
    import re as regex

    handler = (REPO / "src" / "admin" / "handler.py").read_text()
    recognition = sources()["Recognition.swift"]
    shown = int(regex.search(r"^PICK_SHOWN = (\d+)$", handler, regex.MULTILINE)[1])
    kept = int(regex.search(r"^MAX_PREDICTION_CATS = (\d+)$", handler, regex.MULTILINE)[1])
    web = int(regex.search(r"^const SHOWN = (\d+);", (REPO / "web" / "social" / "scan.js").read_text(), regex.MULTILINE)[1])
    swift_shown = int(regex.search(r"static let shown = (\d+)", recognition)[1])
    assert swift_shown == web <= shown
    assert f"static let keep = {kept}" in recognition
    assert 'r"[a-z0-9][a-z0-9.-]{0,39}"' in handler
    assert '"^[a-z0-9][a-z0-9.-]{0,39}$"' in recognition
    assert "-1...1).contains($0.score)" in recognition
    pick = sources()["Backend.swift"].split("struct PickBody")[1].split("struct PostBody")[0]
    with_guess = pick.split("if let guess, !guess.shownIds.isEmpty {")[1].split("} else {")[0]
    for line in ('body["modelVersion"] = guess.version', 'body["shown"] = guess.shownIds', '"catId": $0.catId, "score":'):
        assert line in with_guess, line


def test_the_ranking_is_the_web_apps():
    # web/recognition.js `rank`: per cat, the mean over the encounter's
    # photos of its best template; eight photos at most, spread over it.
    web = (REPO / "web" / "recognition.js").read_text()
    assert "if (s > row[q]) row[q] = s;" in web
    assert "score: row.reduce((a, b) => a + b, 0) / row.length" in web
    code = sources()
    recognition = code["Recognition.swift"]
    assert "row[index] = max(row[index], dot(vector, template.vector))" in recognition
    assert "[Float](repeating: -1, count: query.count)" in recognition
    assert "reduce(0, +)) / Double(query.count)" in recognition
    assert "return (0..<n).map { items[$0 * items.count / n] }" in recognition
    assert "Math.floor((i * items.length) / n)" in web
    frames = int(re.search(r"^const MAX_QUERY_FRAMES = (\d+);", web, re.MULTILINE)[1])
    assert f"static let frames = {frames}" in code["Recognizer.swift"]


def test_vectors_go_by_the_desk_apis_routes_as_the_server_keeps_them():
    handler = (REPO / "src" / "admin" / "handler.py").read_text()
    for route in (
        '("GET", r"^/api/recognition/vectors$", _get_vectors, ANYONE)',
        '("POST", r"^/api/recognition/vectors$", _put_vectors, ADMINS)',
        '("GET", r"^/api/recognition/gallery$", _get_recognition_gallery, ADMINS)',
    ):
        assert route in handler, route
    batch = int(re.search(r"^VECTOR_WRITE_BATCH = (\d+)$", handler, re.MULTILINE)[1])
    assert f"static let batch = {batch}" in sources()["Recognizer.swift"]
    live = sources()["Backend.swift"].split("final class StandInBackend")[0]
    assert '"/recognition/vectors?version=" + Auth.encode(version)' in live
    assert 'query += "&after=" + Auth.encode(after)' in live
    assert 'exchange("GET", "/recognition/gallery", base: "/api", as: "gallery")' in live
    assert 'exchange("POST", "/recognition/vectors", base: "/api", body: body, as: "share vectors")' in live
    # Little-endian float32s in base64, of unit length (`_decode_vector`).
    assert "base64.b64decode(value, validate=True)" in handler and 'memoryview(raw).cast("f")' in handler
    recognition = sources()["Recognition.swift"]
    assert "value.bitPattern.littleEndian" in recognition
    for key in ('"templates"', '"photoId"', '"catId"', '"vector"', '"next"', '"photos"', '"mediumUrl"', '"sessionId"'):
        assert key in recognition, key


def test_the_self_test_inputs_are_the_exporters_formulas():
    # research/catreid/export_coreml.py `pattern`, which tests/research/
    # test_export_coreml.py holds to known pixels: the same names, in the
    # same order, and the same formulas, term by term.
    exporter = (REPO / "research" / "catreid" / "export_coreml.py").read_text()
    assert 'PATTERNS = ("ramp", "checker", "rings")' in exporter
    for python in (
        "channels = [x / (size - 1), y / (size - 1), (x + y) / (2 * (size - 1))]",
        "cell = ((x // 16 + y // 16) % 2).astype(np.float32)",
        "channels = [cell, 1 - cell, np.full_like(cell, 0.5)]",
        "r = np.sqrt((x - size / 2) ** 2 + (y - size / 2) ** 2)",
        "(np.sin(r / 6) + 1) / 2,",
        "(np.cos(r / 9) + 1) / 2,",
        "(np.sin(r / 13 + 1) + 1) / 2,",
    ):
        assert python in exporter, python
    swift = sources()["Recognition.swift"].split("enum SelfTest")[1].split("enum Pixels")[0]
    assert 'static let names = ["ramp", "checker", "rings"]' in swift
    for line in (
        "let last = Float(size - 1)",
        "let half = Float(size) / 2",
        "rgb = (fx / last, fy / last, (fx + fy) / (2 * last))",
        "let cell = Float((x / 16 + y / 16) % 2)",
        "rgb = (cell, 1 - cell, 0.5)",
        "let r = ((fx - half) * (fx - half) + (fy - half) * (fy - half)).squareRoot()",
        "rgb = ((sin(r / 6) + 1) / 2, (cos(r / 9) + 1) / 2, (sin(r / 13 + 1) + 1) / 2)",
        "out[index] = rgb.0",
        "out[plane + index] = rgb.1",
        "out[2 * plane + index] = rgb.2",
    ):
        assert line in swift, line


def test_a_photo_is_made_into_pixels_as_the_web_app_makes_it():
    # web/recognition.js `pixelsOfBlob`: the centre square, scaled, RGB
    # over 255, channels first.
    web = (REPO / "web" / "recognition.js").read_text()
    assert "(bitmap.width - side) / 2" in web and "out[plane + i] = data[i * 4 + 1] / 255;" in web
    pixels = sources()["Recognition.swift"].split("enum Pixels")[1]
    for line in (
        "let side = min(image.width, image.height)",
        "x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side",
        "context.interpolationQuality = .high",
        "out[index] = Float(bytes[index * 4]) / 255",
        "out[plane + index] = Float(bytes[index * 4 + 1]) / 255",
        "out[2 * plane + index] = Float(bytes[index * 4 + 2]) / 255",
        "kCGImageSourceCreateThumbnailWithTransform: true",
    ):
        assert line in pixels, line


def test_the_model_is_checked_before_it_is_used():
    model = sources()["Model.swift"]
    live = model.split("final class SiteModel")[1].split("actor CoreMLEngine")[0]
    # Every file by its size and hash, then the self-test, before use.
    assert "guard read.bytes == file.bytes, read.digest == file.sha256 else {" in live
    assert "if least >= expected.floor {" in live
    # A file that fails its self-test is tried once more on the CPU alone,
    # then marked refused and kept: never downloaded again a minute later
    # (the reviewer, #213), until another version is published.
    assert "for units in [MLComputeUnits.all, .cpuOnly] {" in live
    engine = live.split("func engine(anyway: Bool) async -> ModelStart {")[1].split("private func manifest()")[0]
    assert 'folder.appendingPathComponent("\\(part.version).refused")' in engine
    assert engine.index(".refused") < engine.index("try await compiledModel(part, anyway: anyway)")
    assert "try? Data().write(to: refused)" in engine
    assert "removeItem" not in engine
    # The marker is named after its version, so a new version's download
    # clears it with the old files.
    assert "where !name.hasPrefix(part.version)" in live
    assert "configuration.computeUnits = units" in live
    assert "isExcludedFromBackup = true" in live
    assert 'Site.origin.appendingPathComponent("model/manifest.json")' in live


def test_the_models_small_reads_go_in_low_data_mode_and_its_download_asks_first():
    # The owner's phone (build 154), in Low Data Mode: "model: not now (no
    # connection)" a fifth of a second after Scan opened, with a model
    # compiled there the day before. The manifest was read over the same
    # session as the model's files, which refused every byte in Low Data
    # Mode, so the model on the phone was never used. Now the small reads
    # go on any network, and only the 27 MB wait, or are asked for.
    model = sources()["Model.swift"]
    live = model.split("final class SiteModel")[1].split("actor CoreMLEngine")[0]
    # Two sessions, one setting apart.
    assert "configuration.allowsConstrainedNetworkAccess = constrained" in live
    assert "anyNetwork = SiteModel.session(constrained: true)" in live
    assert "notInLowData = SiteModel.session(constrained: false)" in live
    assert live.count("allowsConstrainedNetworkAccess") == 1
    # The manifest, each start, and the self-test, once per version: any
    # network. Nothing else reads over it unless asked.
    manifest = live.split("private func manifest()")[1].split("\n    }\n")[0]
    assert "try await anyNetwork.data(from: Site.origin.appendingPathComponent(\"model/manifest.json\"))" in manifest
    selftest = live.split("private func selfTest(")[1].split("\n    }\n")[0]
    assert "try await anyNetwork.data(from: Site.origin.appendingPathComponent(String(part.selftest.dropFirst())))" in selftest
    assert "notInLowData" not in manifest + selftest
    # A model already on the phone is used before anything is downloaded.
    compiled = live.split("private func compiledModel(_ part: ModelPart, anyway: Bool) async throws -> URL {")[1].split(
        "\n    }\n"
    )[0]
    assert compiled.index("if files.fileExists(atPath: compiled.path) {\n            return compiled") < compiled.index(".download(")
    # The model's files: never in Low Data Mode unless the member asked.
    assert "let network = anyway ? anyNetwork : notInLowData" in compiled
    assert "fetched = try await network.download(from: address)" in compiled
    assert live.count(".download(from:") == 1
    assert live.count("notInLowData") == 3
    # Low Data Mode is told by the reason iOS gives, not by the code alone
    # ("not connected" is also a phone with no network).
    assert (
        "} catch let failure as URLError where failure.networkUnavailableReason == .constrained {" in compiled
    )
    assert "throw LowDataMode(bytes: part.bytes)" in compiled
    assert "notConnectedToInternet" not in model
    # The download is said once its first file comes: a refused one says
    # only that it waits.
    assert compiled.index("network.download(from: address)") < compiled.index('trail.mark("model: downloading')
    engine = live.split("func engine(anyway: Bool) async -> ModelStart {")[1].split("private func manifest()")[0]
    waits = engine.split("} catch let waiting as LowDataMode {")[1].split("} catch {")[0]
    assert 'trail.mark("model: waiting, Low Data Mode is on")' in waits
    assert "return .lowData(bytes: waiting.bytes)" in waits
    assert "struct LowDataMode: Error {\n    /// The download that waits.\n    let bytes: Int\n}" in model


def test_every_model_source_says_why_there_is_none():
    # The protocol's one call, the start's outcome, and every stand-in UI
    # tests get still answers it (BGUCatsApp.swift builds them).
    code = sources()
    model = code["Model.swift"]
    assert "func engine(anyway: Bool) async -> ModelStart" in model.split("protocol ModelSource")[1].split("}")[0]
    outcome = model.split("enum ModelStart: Sendable {")[1].split("\n}\n")[0]
    for case in ("case ready(Engine)", "case lowData(bytes: Int)", "case off"):
        assert case in outcome, case
    sources_ = {
        name: text.split(f"final class {name}: ModelSource")[1].split("\n}\n")[0]
        for text in code.values()
        for name in re.findall(r"final class (\w+): ModelSource", text)
    }
    assert set(sources_) == {"SiteModel", "StandInModel", "NoModel"}
    for name, body in sources_.items():
        assert "func engine(anyway: Bool) async -> ModelStart {" in body, name
    assert "return .ready(StandInEngine())" in sources_["StandInModel"]
    assert ".off" in sources_["NoModel"]
    for name, text in code.items():
        assert "func engine() async" not in text and ".engine()" not in text, name


def test_a_model_waiting_for_low_data_mode_is_said_and_asked_for():
    # Its own phase, said in App info; tried again by itself at the next
    # Scan a minute on, so it starts once Low Data Mode is off.
    code = sources()
    recognizer = code["Recognizer.swift"]
    phases = recognizer.split("enum Phase: Equatable {")[1].split("\n    }\n")[0]
    assert "case lowData(bytes: Int)" in phases
    assert 'case .lowData: return "model: waiting for Low Data Mode to be off"' in recognizer
    assert "static let retry: TimeInterval = 60" in recognizer
    prepare = recognizer.split("func prepare(admin: Bool, anyway: Bool = false) {")[1].split("\n    func ")[0]
    waiting = prepare.split("case .lowData(let bytes):")[1].split("case .off:")[0]
    for line in ("self.loading = nil", "self.failedAt = Date()", "self.phase = .lowData(bytes: bytes)", "return nil"):
        assert line in waiting, line
    # "Download now" does not wait the minute out.
    assert "if !anyway, let failedAt, Date().timeIntervalSince(failedAt) < Recognizer.retry {" in prepare
    # The phase is said and the learning begun before anything waiting
    # for the start goes on: a guess made while the model downloads finds
    # the labeled photos, not an empty list.
    ready = prepare.split("case .ready(let made):")[1].split("case .lowData")[0]
    assert ready.index("self.learn(admin: self.adminAsked)") < ready.index("return made")
    assert "loading = Task { () -> Engine? in" in prepare
    # With no model on its way nothing is looked at, so the photos are
    # looked at again once one is.
    look = recognizer.split("func look(_ shots: [(id: String, jpeg: Data)]) {")[1].split("\n    }\n")[0]
    assert look.strip().startswith("guard engine != nil || loading != nil else { return }")
    assert "var waitingDownload: Int? {\n        if case .lowData(let bytes) = phase {" in recognizer
    # "Which cat is it?" says why there is no guess, with "Download now":
    # the system's glass, tinted orange, labelled and named for the walk.
    which = code["ScanScreens.swift"].split("struct WhichCatSheet")[1].split("struct BrowseAllSheet")[0]
    asked = which.split("} else if let waiting {")[1].split("HStack(spacing: 12) {")[0]
    assert (
        'Text("Guesses need a one-time \\(WhichCatSheet.megabytes(waiting)) download, and this phone is in Low Data Mode.")'
        in asked
    )
    assert "Button(action: download) {" in asked and 'Label("Download now", systemImage: "arrow.down.circle")' in asked
    for line in (
        ".buttonStyle(.glass)",
        ".tint(.orange)",
        '.accessibilityLabel("Download now, \\(WhichCatSheet.megabytes(waiting))")',
        '.accessibilityIdentifier("which.download")',
    ):
        assert line in asked, line
    # Below a guess and a list that could not be read, which come first.
    assert which.index("if guessing {") < which.index("} else if let failed {") < which.index("} else if let waiting {")
    assert '"\\(max(1, Int((Double(bytes) / 1_048_576).rounded()))) MB"' in which
    # Both of Scan's sheets offer it; the tap starts the model over Low
    # Data Mode in the background, then looks at the photos and guesses.
    scan = code["ScanView.swift"]
    assert scan.count("waiting: recognizer.waitingDownload,") == 2
    assert scan.count("download: { downloadModel() }") == 2
    download = scan.split("private func downloadModel() {")[1].split("\n    }\n")[0]
    assert 'world.trail.mark("scan: model download asked for")' in download
    assert (
        download.index("world.recognizer.prepare(admin: admin, anyway: true)")
        < download.index("world.recognizer.look(")
        < download.index("await makeGuess(photoIds: shots.map(\\.id))")
    )
    # The download that was asked for says so in the trail.
    assert '\\(anyway ? ", asked for in Low Data Mode" : "")' in code["Model.swift"]


def test_photos_at_which_cat_are_kept_on_the_phone_until_sent():
    # From "Ready" until the cat is said the photos are not in the queue:
    # they are kept as a draft beside it, so an app iOS closes while "Which
    # cat is it?" is up finds them at the next launch (the reviewer, #233).
    code = sources()
    scan, outbox = code["ScanView.swift"], code["Outbox.swift"]
    ready = scan.split("private func ready() {")[1].split("\n    }\n")[0]
    assert ready.index("outbox.keepDraft(shots)") < ready.index("stage = .which")
    # Dropped once they are in the queue, and whenever Scan closes.
    commit = scan.split("private func commit(")[1].split("\n    }\n")[0]
    assert commit.index("try await world.outbox.send(photos") < commit.index("world.outbox.dropDraft()")
    close = scan.split("private func close() {")[1].split("\n    }\n")[0]
    assert "outbox.dropDraft()" in close
    # Brought back only with no flow open and nothing taken yet.
    resume = scan.split("private func resume() {")[1]
    assert "await outbox.draft()" in resume
    assert "guard shots.isEmpty, stage == .camera, outbox.flow == nil else { return }" in resume
    # A draft found is said before it is used, so a walk sees one that
    # should not be there even when a tap came first.
    assert resume.index('photos back from before")') < resume.index("guard shots.isEmpty")
    # Retake hands the photos back to the camera, where they change: the
    # draft goes, and the next Ready keeps them as they are then.
    retake = scan.split('world.trail.mark("scan: retake")')[1].split("stage = .camera")[0]
    assert "outbox.dropDraft()" in retake
    # In a folder of its own, which the queue's cleanup of stray photos at
    # launch never reads; writes and deletes in the order asked; the
    # listing written last, and a draft missing a photo not read.
    draft = outbox.split("extension Outbox {")[-1]
    assert 'folder.appendingPathComponent("draft", isDirectory: true)' in draft
    assert draft.count("Outbox.draftQueue.async") == 3
    keep = draft.split("func keepDraft(")[1].split("\n    }\n")[0]
    assert keep.index("file.jpeg.write(") < keep.index('"draft.json"')
    assert "A photo missing: the draft is not whole." in draft
    # Never what it is or where: a count.
    assert 'trail.mark("scan: \\(shots.count) photos kept until the cat is said")' in draft


def test_the_model_starts_in_the_background_when_scan_opens():
    # CLAUDE.md, "Starting the model stops the thread it starts on": never
    # inside a tap. Scan starts it when it appears; it loads detached.
    code = sources()
    assert "world.recognizer.prepare(admin: admin)" in code["ScanView.swift"].split(".onAppear {")[1].split("}")[0]
    prepare = code["Recognizer.swift"].split("func prepare(admin: Bool, anyway: Bool = false)")[1].split("\n    func ")[0]
    assert "Task.detached(priority: .utility) { await source.engine(anyway: anyway) }" in prepare
    # The photos are looked at once "Ready" is tapped. While live
    # recognition is on the cat they are also looked at as they come, for
    # the card's guess (`lookAtShots`); a hold's frames wait for "Ready".
    ready = code["ScanView.swift"].split("private func ready() {")[1].split("\n    }\n")[0]
    assert "world.recognizer.look(" in ready


def test_no_file_attribute_api_needs_a_reason_apple_was_not_given():
    # The privacy manifest gives a reason for UserDefaults alone; file
    # timestamps, uptime and disk space would each need one.
    for name, text in sources().items():
        for api in ("attributesOfItem", "creationDate", "modificationDate", "systemUptime", "volumeAvailableCapacity", "stat("):
            assert api not in text, (name, api)


def test_photos_are_kept_by_their_address_without_its_signature():
    # The owner (2026-12-02): photos came slowly on the feed, the gallery
    # and a cat's page. A presigned S3 URL is signed anew in every answer,
    # so a cache keyed by the whole URL is never hit: the web app keys on
    # the address without its query (CLAUDE.md, "Caching lives in
    # web/lib/"), and so does this app, in memory and on the phone.
    photos = sources()["Photos.swift"]
    net = photos.split("final class NetPhotos: Photos {")[1].split("\nactor PhotoLoads {")[0]
    loads = photos.split("actor PhotoLoads {")[1].split("\n/// The photos' files")[0]
    files = photos.split("final class PhotoFiles")[1].split("\n/// For UI tests")[0]
    assert '"\\(url.host ?? "")\\(url.path) \\(Int(size.width))x\\(Int(size.height))" as NSString' in net
    assert 'SHA256.hash(data: Data("\\(url.host ?? "")\\(url.path)".utf8))' in files
    for part in (net, loads, files):
        for signed in ("url.query", "absoluteString", "relativeString"):
            assert signed not in part, signed
    # Memory: the decoded pictures, by the size they were made for, in an
    # NSCache with a limit, which empties itself when the phone needs it.
    assert "NSCache<NSString, UIImage>()" in net and "drawn.totalCostLimit = 128 * 1024 * 1024" in net
    # The phone: the Caches folder (never backed up, emptied by iOS when it
    # needs the room), a limit counted by the app itself in its own index,
    # never by the file system's dates or sizes (the test above).
    assert "FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)" in files
    assert 'appendingPathComponent("photos", isDirectory: true)' in files
    assert "static let limit = 200 * 1024 * 1024" in files and '"index.json"' in files
    assert "while total > PhotoFiles.limit / 4 * 3, !order.isEmpty {" in files
    # One download at a time per photo, read from the phone first and kept
    # there after; no URL cache, which would key on the signed address.
    assert "if let waiting = running[name] {" in loads and "settings.urlCache = nil" in loads
    assert loads.index("files.read(name)") < loads.index("PhotoLoads.session.data(for: request)") < loads.index("files.write(data, name)")
    # Decoded away from the screen's thread, made as large as it is drawn
    # and never larger than it is (ImageIO's thumbnail), not decoded whole
    # on the screen's thread when first drawn.
    assert "Task.detached(priority: .userInitiated) {\n            NetPhotos.picture(data, filling: size)" in net
    for option in ("CGImageSourceCreateThumbnailAtIndex(", "kCGImageSourceThumbnailMaxPixelSize", "kCGImageSourceShouldCacheImmediately: true", "kCGImageSourceCreateThumbnailWithTransform: true"):
        assert option in net, option
    assert "let scale = min(1, max(Double(size.width) / width, Double(size.height) / height))" in net
    assert "UIImage(data:" not in net
    # A picture that is not one is not kept, so it is downloaded again.
    assert "files.remove(name)" in net
    # A photo's view measures its place, asks for that many pixels, draws
    # from memory at once, and shows the small thumbnail until the photo.
    view = photos.split("struct PhotoView: View {")[1].split("\n/// A person's round picture")[0]
    assert "GeometryReader { space in" in view and "@Environment(\\.displayScale)" in view
    assert ".task(id: Wanted(url: url, preview: preview, size: size)) {" in view
    assert "url.flatMap({ photos.kept($0, filling: size) }) ?? image ?? preview.flatMap({ photos.kept($0, filling: size) })" in view
    code = sources()
    feed = code["FeedView.swift"]
    assert "preview: post.photos[0].thumb)" in feed and "preview: photo.thumb)" in feed
    assert code["CatsView.swift"].count("PhotoView(url: cat.coverMedium ?? cat.cover, photos: photos, preview: cat.cover)") == 2
    assert "PhotoView(url: cover, photos: photos, preview: cat.cover)" in code["CatView.swift"]
    # The next three posts' first photos are fetched as a card shows,
    # unless the phone has them already.
    ahead = feed_view().split("private func fetchAhead(after card: FeedCard) {")[1].split("\n    }\n")[0]
    assert ".prefix(3)" in ahead and "world.photos.prefetch(" in ahead
    assert "fetchAhead(after: card)" in feed_view()
    assert "guard !files.has(name) else { return }" in net
    # UI tests keep their drawn pictures: the protocol's defaults, and no
    # network; the model still reads a labeled photo whole, kept nowhere.
    drawn = photos.split("final class DrawnPhotos: Photos {")[1].split("\n/// One picture,")[0]
    assert "URLSession" not in drawn and "func kept(" not in drawn
    defaults = photos.split("extension Photos {")[1].split("\n}\n")[0]
    assert "await image(url)" in defaults and "func prefetch(_ urls: [URL]) {}" in defaults
    whole = net.split("func data(_ url: URL) async -> Data? {")[1].split("\n    }\n")[0]
    assert "URLSession.shared.data(for: request)" in whole and "files" not in whole


def test_the_model_is_credited_as_its_licence_asks():
    info = sources()["AppInfoView.swift"]
    assert "MegaDescriptor" in info and "CC BY-NC 4.0" in info
    assert "world.recognizer.summary" in info


def test_the_app_reads_the_manifest_part_the_publisher_writes(tmp_path):
    # scripts/publish_model.py writes the `coreml` part; ModelPart.read
    # takes every field it needs from it, by the same names, and the
    # self-test by the exporter's.
    import publish_model

    package = tmp_path / "model.mlpackage"
    (package / "Data").mkdir(parents=True)
    (package / "Manifest.json").write_text("{}")
    (package / "Data" / "model.mlmodel").write_bytes(b"program")
    test = tmp_path / "selftest.json"
    names = ("ramp", "checker", "rings")
    unit = lambda i: [1.0 if j == i else 0.0 for j in range(64)]
    test.write_text(json.dumps({"inputSize": 224, "floor": 0.98, "patterns": [{"name": n, "embedding": unit(i)} for i, n in enumerate(names)]}))
    _, part = publish_model.build_coreml(package, test)

    reader = sources()["Recognition.swift"].split("struct ModelPart")[1].split("enum SelfTest")[0]
    for key in ("version", "inputSize", "input", "output", "dimensions", "package", "selftest", "files", "license"):
        assert f'part["{key}"]' in reader, key
        assert key in part, key
    for key in ("path", "bytes", "sha256"):
        assert f'entry["{key}"]' in reader, key
        assert all(key in entry for entry in part["files"]), key
    assert part["package"].startswith("/model/") and part["package"].endswith("/")
    assert part["selftest"].startswith("/model/")
    assert any(entry["path"] == "Manifest.json" for entry in part["files"])
    assert 'files.contains(where: { $0.path == "Manifest.json" })' in reader
    assert "(64...4096).contains(dimensions)" in reader
    # The version is one the server keeps vectors under.
    assert re.fullmatch(r"[a-z0-9][a-z0-9.-]{0,39}", part["version"])

    selftest = sources()["Recognition.swift"].split("enum SelfTest")[1].split("enum Pixels")[0]
    for key in ('json["inputSize"]', 'json["floor"]', 'json["patterns"]', '$0["name"]', 'pattern["embedding"]'):
        assert key in selftest, key


def test_a_guess_waits_a_little_for_an_admins_phone_still_learning():
    # The owner's first Scan with the model (2026-12-01) guessed while the
    # phone was still learning the 47 labeled photos: against half the
    # campus. The guess now waits for the learning, a bounded while.
    recognizer = sources()["Recognizer.swift"]
    guess = recognizer.split("func guess(photoIds: [String], cats: Set<String>) async -> Guess? {")[1].split("\n    }\n")[0]
    assert "while learning != nil, Date().timeIntervalSince(waiting) < Recognizer.learningWait {" in guess
    # A cancelled sleep throws at once: the wait must end on it, never
    # swallow it and spin on the main thread (the reviewer, #224).
    assert "do {\n                try await Task.sleep(for: .milliseconds(250))\n            } catch {\n                return nil\n            }" in guess
    assert "try? await Task.sleep" not in guess
    assert guess.index("Recognizer.learningWait") < guess.index("Ranking.rank(")
    wait = float(re.search(r"static let learningWait: TimeInterval = (\d+)", recognizer)[1])
    assert 10 <= wait <= 30


def test_a_call_the_app_let_go_of_says_so():
    # "api: cats not reached (network -999)" on the owner's phone was a tab
    # left before the answer: URLError.cancelled, not the network.
    auth = sources()["Auth.swift"]
    assert 'case .cancelled:\n                // The app let go of the call itself' in auth
    assert 'return "cancelled"' in auth
    backend = sources()["Backend.swift"]
    assert 'kind == "cancelled" ? "api: \\(name) cancelled, left before the answer" : "api: \\(name) not reached (\\(kind))"' in backend


def test_three_tabs_and_scan_is_an_action_over_them():
    # docs/ui-v4-spec.md, §3: Feed, Scan and Social; Scan never becomes the
    # selected tab; the bar is the system's, tinted orange, and shrinks as a
    # screen scrolls. Since the camera is the home (the owner, 2026-12-08),
    # Scan brings it back rather than opening a cover; the cover is for a
    # new post and "Report emergency".
    root = sources()["RootView.swift"]
    tabs = root.split("struct TabsView")[1].split("struct NotBuiltYet")[0]
    for tab in ('Tab("Feed", systemImage: "pawprint.fill", value: AppTab.feed)', 'Tab("Scan", systemImage: "camera.fill", value: AppTab.scan)', 'Tab("Social", systemImage: "person.2.fill", value: AppTab.social)'):
        assert tab in tabs, tab
    assert "if chosen == .scan {\n                camera()\n            } else {\n                tab = chosen\n            }" in tabs
    assert "ScanOpening(asCase: false)" not in tabs
    assert ".fullScreenCover(item: $scanning) { opening in" in tabs
    assert ".tabBarFollowsScroll()" in tabs and ".tint(.orange)" in tabs
    assert tabs.count("Tab(") == 3


def test_the_tab_bar_grows_again_as_soon_as_a_page_scrolls_up():
    # The owner, on TestFlight (2026-12-02): the system's `.onScrollDown`
    # grew the bar back only at the very top; he wants it back as soon as
    # a page scrolls up, as Reddit's. The pages say which way they go, and
    # the tabs hold the bar open (`.never`) after more than 24 pt up, and
    # give it back to `.onScrollDown` after more than 24 pt down or at the
    # top: Feed's row's thresholds (§4).
    motion = sources()["TabBarMotion.swift"]
    assert ".tabBarMinimizeBehavior(motion.heldOpen ? TabBarMinimizeBehavior.never : TabBarMinimizeBehavior.onScrollDown)" in motion
    assert ".environment(\\.tabBarMotion, motion)" in motion
    assert "static let threshold: CGFloat = 24" in motion and "static let top: CGFloat = 8" in motion
    follow = motion.split("func scrolled(from old: CGFloat, to new: CGFloat) {")[1].split("\n    }\n")[0]
    assert "if new <= TabBarMotion.top {" in follow and "hold(false)" in follow
    assert "if goingDown != down {" in follow and "travel = 0" in follow
    assert "if travel > TabBarMotion.threshold {\n            hold(!down)" in follow
    # Only a change draws: following the offset publishes nothing.
    assert "if heldOpen != open {\n            heldOpen = open" in motion
    # A bounce past either end, or a pull to refresh, is not a scroll.
    assert "min(max(geometry.contentOffset.y, top), bottom) - top" in motion
    # A page that is gone gives the bar back to the system's rule, so no
    # page that says nothing is left with a bar held open.
    assert ".onDisappear {\n                motion?.reset()" in motion
    # The pages under the tabs that scroll say so: Feed and Help needed,
    # the gallery, a cat's page, Social and Profile.
    code = sources()
    assert feed_view().count(".scrollMovesTabBar()") == 2
    for name in ("CatsView.swift", "CatView.swift", "SocialView.swift", "ProfileView.swift"):
        assert code[name].count(".scrollMovesTabBar()") == 1, name
    # Not inside Scan's cover, which has no tab bar.
    for name in ("ScanView.swift", "ScanScreens.swift"):
        assert ".scrollMovesTabBar()" not in code[name], name


# ------------------------------------------------- Feed, the v4 design (#230)


def feed_view():
    feed = sources()["FeedView.swift"]
    return feed.split("struct FeedView: View {")[1].split("/// What a post's card can ask for")[0]


def test_feeds_top_bar_is_a_pinned_row_of_regular_glass():
    # docs/ui-v4-spec.md, §4: no navigation title; a row pinned with
    # safeAreaInset, built only from regular glass: the gallery, "Search",
    # and "+".
    view = feed_view()
    assert "navigationTitle" not in view
    assert ".toolbar(.hidden, for: .navigationBar)" in view
    assert ".safeAreaInset(edge: .top, spacing: 0) {\n                    header\n                }" in view
    row = view.split("private var row: some View {")[1].split("\n    }\n")[0]
    assert "GlassEffectContainer(spacing: 8)" in row
    assert '.accessibilityIdentifier("feed.gallery")' in row and "path.append(GalleryRoute())" in row
    assert 'glyph("square.grid.2x2.fill")' in row
    assert '.accessibilityIdentifier("chrome.top")' in row
    # Glass only, and only the regular kind: no material, no blur.
    for name in ("FeedView.swift", "HelpNeeded.swift"):
        code = sources()[name]
        assert ".glassEffect(.clear" not in code and "Material" not in code and ".blur(" not in code, name
        for glass in re.findall(r"\.glassEffect\(([^)]*\)?)", code):
            assert glass.startswith(".regular"), (name, glass)
    pill = view.split("private var searchPill: some View {")[1].split("\n    }\n")[0]
    assert "TextField(HelpWords.search, text: $search)" in pill and 'static let search = "Search"' in sources()["HelpNeeded.swift"]
    assert ".glassEffect(.regular.interactive(), in: .capsule)" in pill
    assert ".frame(maxWidth: .infinity, minHeight: 44)" in pill
    # Circles of 44 pt.
    assert ".frame(width: 44, height: 44)" in view.split("private func glyph(")[1]


def test_a_new_post_starts_with_the_phones_photos_and_says_the_cat_before_post():
    # The owner, 2026-12-02: a new post is not the camera first. The
    # library opens first; the camera adds more; the cat is said before
    # "Post", which sends the photos as one encounter, then the post.
    code = sources()
    scan, screens = code["ScanView.swift"], code["ScanScreens.swift"]
    assert "_stage = State(initialValue: composes ? .compose : .camera)" in scan
    appear = scan.split(".onAppear {")[1].split("\n        }\n")[0]
    assert "if composing && stage == .compose && shots.isEmpty {" in appear and "libraryOpen = true" in appear
    post = scan.split("private func composePost() async {")[1].split("\n    }\n")[0]
    assert post.index("guard composeCat != nil || composeProposal != nil else {") < post.index("await commit {")
    assert post.index("await commit {") < post.index("await post()")
    # The terms before anything is queued (the reviewer, #248): a "no"
    # leaves the photos on the page, and Post works again.
    assert post.index("try await session.termsFirst()") < post.index("await commit {")
    assert post.index("composeSent = outbox.flow?.encounterId") < post.index("await post()")
    # The draft is Scan's: a new post keeps nothing between launches.
    resume = scan.split("private func resume() {")[1].split("// Photos left at")[0]
    assert "if composing {" in resume
    # A scan left half done comes first, and a new post never joins it
    # (the reviewer, #248): its own photos would not be sent.
    kept = scan.split("private func resume() {")[1].split("\n    }\n")[0]
    assert kept.index("if flow.ended {") < kept.index("composing = false") < kept.index("if flow.isAlone {")
    commit = scan.split("private func commit(")[1].split("\n    }\n")[0]
    # Another scan's flow refuses it; this post's own, once sent, goes on.
    assert commit.index("if composing, let open = outbox.flow, open.encounterId != composeSent {") < commit.index(
        "try await world.outbox.send("
    )
    alert = scan.split('.alert("Discard this post?"')[1].split(".sheet(")[0]
    assert "if composeSent == nil {" in alert and "Its photos are on their way, with no post." in alert
    compose = screens.split("struct ComposeScreen: View {")[1]
    assert '.disabled(working || shots.isEmpty || !hasCat)' in compose
    for id in ("compose.library", "compose.camera", "compose.cat", "compose.post", "compose.cancel"):
        assert f'"{id}"' in compose, id
    # The Scan tab is never shown: it is the camera's way back, the app's
    # home (2026-12-08), not a cover over the gallery any more.
    root = code["RootView.swift"]
    tab = root.split('Tab("Scan", systemImage: "camera.fill", value: AppTab.scan) {')[1].split("}")[0]
    assert "Color.clear" in tab and "CatsView" not in tab


def test_a_hold_on_the_shutter_records_up_to_twenty_seconds_as_photos():
    # The owner, 2026-12-02: hold to record, a ring around the button, 20 s
    # at most. The server takes photos, so a frame about every second of
    # the hold becomes a photo of the encounter.
    code = sources()
    scan, camera = code["ScanView.swift"], code["Camera.swift"]
    assert "static let longest: TimeInterval = 20" in camera and "static let every: Double = 1" in camera
    began = scan.split("private func pressBegan() {")[1].split("\n    }\n")[0]
    assert "Task.sleep(for: .milliseconds(350))" in began and "startRecording()" in began
    ended = scan.split("private func pressEnded() {")[1].split("\n    }\n")[0]
    assert ended.index("if recording {") < ended.index("take()")
    start = scan.split("private func startRecording() {")[1].split("\n    private func stopRecording")[0]
    assert "withAnimation(.linear(duration: CameraModel.longest))" in start
    assert "Task.sleep(for: .seconds(CameraModel.longest))" in start and "stopRecording()" in start
    assert "shots.count < ScanFlow.photoLimit" in start
    # The frames are the preview's own, made upright on the frames' queue.
    assert "watcher.burst = kept" in camera and "watcher.burst = nil" in camera
    assert ".oriented(burstFront ? .leftMirrored : .right)" in camera
    # For a case the shutter and the brackets are red.
    shutter = scan.split("private var shutter: some View {")[1].split("\n    }\n")[0]
    assert ".fill(alone ? Color.red : Color.white)" in shutter and '"cross.case.fill"' in shutter
    assert "CatBrackets(\n                    frame: catFrame,\n                    size: geometry.size,\n                    alarm: alone," in scan
    assert "if alarm {\n            return .red" in camera


def test_photos_are_made_no_larger_than_sent_and_the_librarys_read_side_by_side():
    scan = sources()["ScanView.swift"]
    assert "static let longest: CGFloat = 2048" in scan
    gallery = scan.split("static func fromGallery(_ data: Data) -> Chosen? {")[1].split("\n    }\n")[0]
    assert "CGImageSourceCreateThumbnailAtIndex" in gallery and "kCGImageSourceThumbnailMaxPixelSize: Pictures.longest" in gallery
    read = scan.split("private func read(_ items: [PhotosPickerItem]) async {")[1].split("\n    }\n")[0]
    assert "withTaskGroup" in read and "found[index] = chosen" in read


def test_feeds_plus_opens_scan_and_on_help_needed_is_a_menu():
    view = feed_view()
    plus = view.split("@ViewBuilder private var newButton: some View {")[1].split("\n    }\n")[0]
    assert "if tab == .help {\n            Menu {" in plus
    # Report emergency for every member who may open a case (H7;
    # `cases.member`, false when stopped): Scan in its case mode. Report missing: a placeholder page titled
    # with its name.
    assert "if me.mayOpenCase {\n                    Button(HelpWords.reportEmergency" in plus
    assert "scan(true)" in plus and "scan(false)" in plus
    assert "path.append(MissingRoute())" in plus
    help = sources()["HelpNeeded.swift"]
    missing = help.split("struct ReportMissingView: View {")[1].split("\n}\n")[0]
    assert ".navigationTitle(HelpWords.reportMissing)" in missing
    assert 'static let reportMissing = "Report missing"' in help and 'static let reportEmergency = "Report emergency"' in help
    # The tabs open Scan for it, and Scan starts in its case mode.
    root = sources()["RootView.swift"]
    # The mode rides in the cover's item: a second @State read inside an
    # isPresented: cover was the value before the tap (the walk, 2026-12-02).
    # "+" on Feed opens a new post (photos chosen first), "Report
    # emergency" the camera in its case mode (the owner, 2026-12-02).
    assert "scanning = ScanOpening(asCase: asCase, compose: !asCase)" in root
    assert "ScanView(world: world, session: session, asCase: opening.asCase, compose: opening.compose)" in root
    assert "@State private var scanning: ScanOpening?" in root and "isPresented: $scanning" not in root
    assert "scanAsCase" not in root
    scan = sources()["ScanView.swift"]
    assert "_alone = State(initialValue: asCase && session.me?.mayOpenCase == true)" in scan


def test_the_bar_folds_as_the_design_says():
    # §4, phase 1: fold after more than 24 pt down past the last change of
    # direction once above 60 pt; open at 8 pt or less, or after more than
    # 24 pt up; the design's spring, a cross-fade with Reduce Motion.
    help = sources()["HelpNeeded.swift"]
    fold = help.split("final class BarFold {")[1]
    for rule in ("if offset <= 8 {", "if down && offset > 60 && offset - turn > 24 {", "if !down && turn - offset > 24 {", "turn = last"):
        assert rule in fold, rule
    view = feed_view()
    assert "reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86)" in view
    # Folded: a magnifier joined to "+" in one glass; the tabs fade up 20.
    row = view.split("private var row: some View {")[1].split("\n    }\n")[0]
    folded = row.split("if folded {")[1].split("} else {")[0]
    assert folded.count('.glassEffectUnion(id: "tools", namespace: glass)') == 2
    assert '.glassEffectID("search", in: glass)' in folded and '.glassEffectID("new", in: glass)' in folded
    assert 'glyph("magnifyingglass")' in folded
    # A union is drawn in its pieces' shape over both: circles there are
    # one empty circle between the glyphs, capsules one pill (2026-12-02).
    assert ".glassEffect(.regular.interactive(), in: .circle)" not in folded
    assert ".glassEffect(.regular.interactive(), in: .capsule)" in folded
    plus = view.split("@ViewBuilder private var newButton: some View {")[1].split("\n    }\n")[0]
    assert plus.count(".glassEffect(.regular.interactive(), in: .capsule)") == 2 and "in: .circle" not in plus
    header = view.split("private var header: some View {")[1].split("\n    }\n")[0]
    assert ".offset(y: folded && !reduceMotion ? -20 : 0)" in header and ".opacity(folded ? 0 : 1)" in header
    # Solid at rest, soft under the row when folded.
    assert "Color(.systemBackground)\n                .opacity(folded ? 0 : 1)" in header
    assert view.count(".scrollEdgeEffectStyle(folded ? ScrollEdgeEffectStyle.soft : ScrollEdgeEffectStyle.hard, for: .top)") == 2
    assert view.count(".onScrollGeometryChange(for: CGFloat.self)") == 2


def test_feed_and_help_needed_are_two_tabs_with_a_sliding_line():
    view = feed_view()
    tabs = view.split("private var tabs: some View {")[1].split("\n    }\n")[0]
    assert "tabButton(.feed, HelpWords.feed, dot: false)" in tabs
    # Help needed for every member while the account has cases; its dot
    # while one is open.
    assert "if helpShown {\n                tabButton(.help, HelpWords.helpNeeded, dot: help.anyOpen)" in tabs
    assert '.accessibilityIdentifier("feed.switch")' in tabs
    button = view.split("private func tabButton(")[1].split("\n    }\n")[0]
    assert ".font(.headline)" in button
    assert "chosen ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary" in button
    assert '.frame(height: 3)\n                                .matchedGeometryEffect(id: "underline", in: underline)' in button
    assert ".fill(Color.red)" in button
    assert '.accessibilityIdentifier("feed.tab.\\(which.rawValue)")' in button
    help = sources()["HelpNeeded.swift"]
    assert "static func reads(_ me: Me) -> Bool {\n        me.casesOpen\n    }" in help


def test_the_post_card_is_the_designs_encounter():
    feed = sources()["FeedView.swift"]
    card = feed.split("struct PostCard: View {")[1].split("/// The cats' gallery on Feed's stack.")[0]
    # "{name} met {cat}", the cat orange and a way to its page.
    met = card.split("@ViewBuilder private var met: some View {")[1].split("\n    }\n")[0]
    assert 'Text("met")' in met
    assert "if let openCat, let catId = post.catId, !post.heldForNewCat {" in met
    assert '.accessibilityIdentifier("post.cat.\\(post.id)")' in met
    assert ".foregroundStyle(.orange)" in card.split("private func catName(")[1]
    # 4:5, corners of 28, the cat's name on a glass chip.
    pictures = card.split("@ViewBuilder private var pictures: some View {")[1]
    assert ".aspectRatio(4.0 / 5.0, contentMode: .fit)" in pictures
    assert ".clipShape(RoundedRectangle(cornerRadius: 28))" in pictures
    assert ".glassEffect(.regular, in: .capsule)" in pictures
    # Today's identifiers, for the walk.
    for id in ('"like.\\(post.id)"', '"author.\\(post.id)"', '"menu.\\(post.id)"', '"post.when.\\(post.id)"'):
        assert id in card, id
    # Feed's cards open the cat on Feed's stack; the post reads its id.
    assert ".opensCat { catId in" in feed_view() and "path.append(CatRoute(id: catId))" in feed_view()
    assert 'catId: text((json["cat"] as? [String: Any])?["catId"])' in sources()["Models.swift"]
    assert '"cat": {"catId": p["catId"], "name": names.get(p["catId"])}' in (REPO / "src" / "app" / "handler.py").read_text()


def test_feeds_search_filters_on_the_phone():
    view = feed_view()
    found = view.split("private var found: [FeedCard] {")[1].split("\n    }\n")[0]
    assert "case .post(let post): has(post.catName) || has(post.text)" in found
    assert ".vote" not in found
    assert "[.caseInsensitive, .diacriticInsensitive]" in found
    # No call: the search reads nothing from the server.
    assert "backend" not in found
    # A search does not page on.
    assert "if model.hasMore && search.isEmpty {" in view
    assert "HelpWords.matches($0, search)" in view


def test_a_cases_camera_says_so_just_above_the_shutter():
    # The owner, 2026-12-02: the line "Photos of the cat that needs help.
    # Then the case form." sat at the top, under the close button, out of
    # proportion. It sits just above the shutter now, in the bottom row.
    scan = sources()["ScanView.swift"]
    capture = scan.split("private var capture: some View {")[1].split("private var shutter: some View {")[0]
    bottom = capture.split(".overlay(alignment: .bottom) {")[1]
    assert "Text(CasesWords.startHint)" in bottom
    row = "library\n                    Spacer()\n                    shutter"
    assert bottom.index('.accessibilityIdentifier("scan.case-hint")') < bottom.index(row)
    assert ".padding(.top, 64)" not in capture
    top = capture.split(".overlay(alignment: .bottom) {")[0]
    assert "CasesWords.startHint" not in top


def test_the_walk_holds_feeds_bar_tabs_and_cards():
    tests = (SWIFT / "BGUCatsUITests" / "ScreensUITests.swift").read_text()
    # Feed has no title: the walk knows it by its row.
    assert 'navigationBars["Home"]' not in tests
    assert 'find(app, "chrome.top").exists' in tests
    cases = tests.split("private func cases(look: String) {")[1].split("\n    }\n")[0]
    assert "helpNeeded(look: look)" in cases
    assert "helpForResponders" not in tests
    help = tests.split("private func helpNeeded(look: String) {")[1].split("\n    }\n")[0]
    for name in ("home-search", "home-folded", "home-help", "home-help-going", "home-help-menu"):
        assert f'keep(app, "{name}-\\(look)")' in help, name
    for step in ('expect(app, "feed.tab.help", "Help needed, cases open")', 'find(app, "feed.search.open")', 'find(app, "post.cat.p1")',
                 'app.navigationBars["Emergency case"]', 'app.navigationBars["Report missing"]', 'find(app, "scan.case-hint").exists'):
        assert step in help, step
    # H7's "Done when": another member's card, "I can help", "1 on the way".
    assert 'expect(app, "case.going.01JC0000000000000000000CB3", "1 on the way")' in help
    assert '"case going CB3 on"' in help
    # A flow's first call is still the encounter; Feed's read of the cases
    # at the start is passed over.
    assert tests.count('record.first { !ScreensUITests.feedReads.contains($0) }, "encounter place"') == 2
    assert 'private static let feedReads: Set<String> = ["my cases", "open cases"]' in tests


# ------------------------------------------------------------ live recognition


def swift_code(text):
    """A Swift file without its comment lines: what runs, not what is said."""
    return "\n".join(line for line in text.splitlines() if not line.strip().startswith("//"))


def live_parts():
    code = sources()
    scan = code["ScanView.swift"]
    return {
        "live": code["Live.swift"],
        "auto": code["Auto.swift"],
        "camera": code["Camera.swift"],
        "scan": scan,
        "open": scan.split("private func openLive() {")[1].split("\n    }\n")[0],
        "keep": scan.split("private func keepLive() async {")[1].split("\n    }\n")[0],
        "leave": scan.split("private func leaveLive() {")[1].split("\n    }\n")[0],
        "start": scan.split("private func startLive() {")[1].split("\n    }\n")[0],
        "weigh": scan.split("private func weigh(_ frame: LiveFrame) async {")[1].split("\n    }\n")[0],
        "keepAuto": scan.split("private func keepAuto(_ shot: AutoShots.Shot) {")[1].split("\n    }\n")[0],
    }


def test_pointing_the_camera_at_a_cat_sends_and_writes_nothing():
    # The owner, 2026-12-02: the name on the camera, just by pointing. What
    # is looked at stays in memory; a photo the camera takes by itself is
    # a photo in the scan's hands, on the phone, and nothing goes anywhere
    # until the member has said which cat it is.
    parts = live_parts()
    for name in ("live", "open", "start", "weigh", "keepAuto"):
        running = swift_code(parts[name])
        for word in ("outbox", "backend", "URLSession", "keepDraft", "keepFlow", "FileManager", "UserDefaults", ".write(", "jpegData"):
            assert word not in running, (name, word)
    # Automatic photos: the one thing kept on the phone is the switch.
    auto = swift_code(parts["auto"])
    for word in ("outbox", "backend", "URLSession", "keepDraft", "keepFlow", "FileManager", ".write(", "jpegData", "Outbox", "Backend"):
        assert word not in auto, word
    assert auto.count("UserDefaults") == 2
    switch = auto.split("enum AutoSwitch {")[1].split("\n}\n")[0]
    assert switch.count("UserDefaults") == 2
    # The camera's part of it hands frames on and keeps none.
    watcher = parts["camera"].split("final class CatWatcher")[1].split("\nstruct CameraPreview")[0]
    made = watcher.split("private func liveFrame(")[1].split("\n    }\n")[0]
    assert "return LiveFrame(crop: crop, whole: whole, sharp: Sharpness.of(crop), box: box, at: now)" in made
    for word in ("jpegData", "FileManager", ".write(", "URLSession"):
        assert word not in watcher, word
    # The model's part: a vector made and handed back, kept nowhere.
    recognizer = sources()["Recognizer.swift"]
    glance = recognizer.split("func glance(_ frame: LiveFrame) async -> [Float]? {")[1].split("\n    }\n")[0]
    assert "guard let engine else { return nil }" in glance and "Pixels.of(frame.crop, size: size)" in glance
    assert "vectors[" not in glance and "backend" not in glance and "finished[" not in glance
    # A cat that leaves the view takes its vectors and frames with it.
    cleared = parts["live"].split("mutating func clear() {")[1].split("\n    }\n")[0]
    for held in ("vectors = []", "own = []", "kept = []", "top = nil", "held = 0"):
        assert held in cleared, held
    lost = parts["live"].split("func lost() {")[1].split("\n    }\n")[0]
    assert "window.clear()" in lost and "guess = nil" in lost
    gone = parts["scan"].split(".onChange(of: camera.catBox == nil) { _, gone in")[1].split("\n            }\n")[0]
    assert "live.lost()" in gone and "auto.lost()" in gone
    # Another cat, by a box that shares nothing with the last one.
    assert "!lastBox.intersects(box) || at < last" in parts["live"]


def test_live_recognition_looks_at_most_twice_a_second_and_one_at_a_time():
    parts = live_parts()
    camera = parts["camera"]
    assert "static let liveEvery: TimeInterval = 0.5" in camera
    # Only with a cat found, only when the last was looked at, and no
    # sooner than half a second after it.
    found = camera.split("if let box = CatWatcher.cat(in: buffer) {")[1].split("} else if showing")[0]
    assert "if let live, !liveBusy, lastLive < 0 || now - lastLive >= CatWatcher.liveEvery || now < lastLive," in found
    assert found.index("liveBusy = true") < found.index("live(frame)")
    assert camera.count("liveFrame(buffer, box: box, at: now)") == 1
    # The next is made only once the last has been looked at, and weighed
    # as a photo: one frame is in hand at a time, for both.
    start = camera.split("func startLive(_ saw: @escaping @MainActor (LiveFrame) async -> Void) {")[1].split("\n    }\n")[0]
    assert start.index("await saw(frame)") < start.index("rig.liveDone()")
    assert camera.count("watcher.liveBusy = false") == 1
    assert "camera.startLive { frame in\n                await weigh(frame)\n            }" in parts["start"]
    weigh = parts["weigh"]
    assert weigh.index("await live.saw(") < weigh.index("await auto.saw(") < weigh.index("keepAuto(shot)")
    # It stops with the camera, with Scan, and with the app off the screen.
    stop = camera.split("final class CameraRig")[1].split("func stop() {")[1].split("\n    }\n")[0]
    assert "stopLive()" in stop
    wanted = parts["scan"].split("private var liveWanted: Bool {")[1].split("\n    }\n")[0]
    for must in ("stage == .camera", "scenePhase == .active", "recognizer.phase == .ready", "!recording"):
        assert must in wanted, must
    following = parts["scan"].split("private var liveCapture: some View {")[1].split("\n    }\n")[0]
    assert ".onChange(of: liveWanted, initial: true) { _, wanted in" in following
    assert ".onChange(of: liveWanted || autoWanted, initial: true) { _, wanted in" in following
    assert following.count("stopLive()") == 2 and ".onDisappear {" in following
    assert "live.stop(trail: world.trail)" in following
    halt = parts["scan"].split("private func stopLive() {")[1].split("\n    }\n")[0]
    for must in ("camera.stopLive()", "live.stop(trail: world.trail)", "auto.stop(trail: world.trail)"):
        assert must in halt, must
    # The window: a few seconds, as many vectors as an encounter's photos.
    live = parts["live"]
    assert "static let seconds: Double = 4" in live and "static let most = 8" in live
    assert "static let frames = 8" in sources()["Recognizer.swift"]
    # Ranked as an encounter's photos are, by the same code.
    rank = sources()["Recognizer.swift"].split("func rank(_ vectors: [[Float]], cats: Set<String>) -> Guess? {")[1].split("\n    }\n")[0]
    assert "Ranking.rank(vectors, templates: templates).filter { cats.contains($0.catId) }" in rank


def test_a_steady_top_guess_is_the_only_rule_for_a_name_and_no_score_decides():
    # CLAUDE.md: "It only ranks", `thresholds: null`. No score is compared
    # with anything: a name shows when the top guess has stayed the same.
    parts = live_parts()
    live = swift_code(parts["live"])
    assert "static let least = 3" in live and "static let steady = 3" in live
    settled = live.split("var settled: String? {")[1].split("\n    }\n")[0]
    assert settled.strip() == "vectors.count >= LiveWindow.least && held >= LiveWindow.steady ? top : nil"
    ranked = live.split("mutating func ranked(top now: String?) {")[1].split("\n    }\n")[0]
    assert "if let now, now == top {" in ranked and "held += 1" in ranked and "held = now == nil ? 0 : 1" in ranked
    rank = sources()["Recognizer.swift"].split("func rank(_ vectors: [[Float]], cats: Set<String>) -> Guess? {")[1].split("\n    }\n")[0]
    brackets = parts["camera"].split("struct CatBrackets: View {")[1].split("\nstruct BracketShape")[0]
    for text in (live, swift_code(rank), swift_code(brackets)):
        assert not re.search(r"(?i)threshold|confiden|minScore|floor", text)
        # A score is shown and handed on, never weighed.
        assert not re.search(r"score\s*(>|<|>=|<=)\s*[\d.]", text)
        assert not re.search(r"[\d.]\s*(>|<|>=|<=)\s*\S*score", text)
    # The only numbers in the window's rules are counts and seconds: the
    # second version added none.
    rules = live.split("struct LiveWindow {")[1].split("private(set)")[0]
    assert set(re.findall(r"static let (\w+)", rules)) == {"seconds", "most", "least", "steady", "frames"}
    # The model's guess is no part of whether a photo is taken: the
    # automatic photos never read a ranking or a known cat's vector.
    auto = swift_code(parts["auto"])
    for word in ("Guess", "templates", "ranked", ".rank(", "catId", "score"):
        assert word not in auto.replace("overallScore", ""), word


def test_the_card_is_the_cats_photo_first_and_carries_no_number():
    # The owner, 2026-12-03: "people might not know a cat's name but will
    # recognize its photo. So the accent is on the photo, not the name.
    # Instead of the confidence number, change the colour of the frame."
    parts = live_parts()
    live = parts["live"]
    assert "struct LiveChip" not in live
    card = live.split("struct LiveCard: View {")[1]
    assert "static let side: CGFloat = 96" in card
    assert 'static func words(_ name: String?) -> String {\n        name.map { "\\($0)?" } ?? "?"\n    }' in card
    body = card.split("var body: some View {")[1].split("\n    }\n")[0]
    # The photo, large and sharp: the larger picture, the small one until
    # it comes. It is drawn before the words, and at the card's own side.
    photo = "PhotoView(url: pictured.coverMedium ?? pictured.cover, photos: photos, preview: pictured.cover)"
    assert photo in body
    assert body.index(photo) < body.index(".frame(width: LiveCard.side, height: LiveCard.side)") < body.index("Text(LiveCard.words(cat?.name))")
    assert ".clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))" in body
    # The name is drawn through `words` and nowhere else, small; under it,
    # smaller, how often the cat was met.
    assert body.count("Text(") == 2 and "Text(LiveCard.times(max(met, 1)))" in body
    assert ".font(.subheadline.weight(.semibold))" in body and ".font(.caption2)" in body
    assert "shownName" not in card
    # While unsure: the same card, a cat's outline where the photo will
    # be, both lines of words in place, and a cross-fade to the guess.
    assert 'Image(systemName: "cat.fill")' in body and ".opacity(pictured == nil ? 1 : 0)" in body
    assert ".opacity(cat != nil && met > 0 ? 0.85 : 0)" in body
    assert ".transition(.opacity)" in body and ".animation(.easeInOut(duration: 0.25), value: cat?.id)" in body
    # No number on it for anyone: the card takes no score at all.
    assert "score" not in swift_code(card) and "%.2f" not in card
    assert "let score" not in live and "score:" not in swift_code(live)
    made = parts["scan"].split("private var liveCard: some View {")[1].split("\n    }\n")[0]
    assert "admin" not in made and "score" not in made and "tap: { openLive() }" in made
    # An admin still reads the similarity in "Which cat is it?".
    assert parts["scan"].count("admin: admin,\n                selected: $selected") == 2
    # The whole card is the tap, on glass, and it is read aloud whole.
    assert "Button(action: tap) {" in body and ".glassEffect(.clear.interactive(), in: .rect(cornerRadius: 26))" in body
    assert 'accessibilityIdentifier("scan.live")' in body and '.accessibilityHint("Say which cat it is")' in body
    assert ".accessibilityLabel(LiveCard.spoken(cat?.name, guessed: cat != nil, met: met))" in body
    spoken = card.split("static func spoken(_ name: String?, guessed: Bool, met: Int) -> String {")[1].split("\n    }\n")[0]
    for said in ('"A cat, not known yet"', '"Maybe \\($0)"', "met once", "met \\(met) times"):
        assert said in spoken, said
    # Unsure until the window is steady, and with no model or no cats.
    show = live.split("private func show() {")[1].split("\n    }\n")[0]
    assert "var now = Card.unsure" in show
    assert "if let catId = window.settled, let entry = guess?.ranked.first, entry.catId == catId {" in show
    assert "now = .named(catId: catId)" in show


def test_the_card_keeps_clear_of_the_controls_and_inside_the_screen():
    parts = live_parts()
    place = parts["live"].split("static func place(over frame: CGRect?, in size: CGSize, card: CGSize, top: CGFloat, bottom: CGFloat) -> CGPoint {")[1].split("\n    }\n")[0]
    assert "let highest = top + card.height / 2" in place
    assert "let lowest = max(highest, size.height - bottom - card.height / 2)" in place
    assert "min(max(box.minY - CatBrackets.margin - 8 - card.height / 2, highest), lowest)" in place
    assert "min(max(box.midX, side), size.width - side)" in place
    scan = parts["scan"]
    # Its measured size, so a larger text size keeps clear too.
    assert ".onGeometryChange(for: CGSize.self) { proxy in" in scan and "cardSize = size" in scan
    assert "top: roomAbove(geometry.safeAreaInsets.top)," in scan and "bottom: roomBelow(geometry.safeAreaInsets.bottom)" in scan
    above = scan.split("private func roomAbove(_ inset: CGFloat) -> CGFloat {")[1].split("\n    }\n")[0]
    assert "max(inset, 47) + 8 + 44 + 12" in above
    below = scan.split("private func roomBelow(_ inset: CGFloat) -> CGFloat {")[1].split("\n    }\n")[0]
    assert "max(inset, 34) + 12 + 84 + 16" in below and "if !shots.isEmpty {" in below and "if auto.hint {" in below


def test_the_brackets_colour_says_how_settled_the_guess_is_and_red_is_a_cases():
    parts = live_parts()
    brackets = parts["camera"].split("struct CatBrackets: View {")[1].split("\nstruct BracketShape")[0]
    colour = brackets.split("static func colour(alarm: Bool, cat: Bool, settled: Bool) -> Color {")[1].split("\n    }\n")[0]
    # A case first, whatever else is true; then white, orange, green.
    assert colour.index("if alarm {\n            return .red") < colour.index("if !cat {\n            return .white")
    assert colour.index("return .white") < colour.index("return settled ? .green : .orange")
    assert colour.count(".red") == 1 and colour.count(".green") == 1
    assert "CatBrackets.colour(alarm: alarm, cat: frame != nil, settled: settled)" in brackets
    # Green is the stability rule that names the cat, and nothing else.
    scan = parts["scan"]
    assert "alarm: alone," in scan and "settled: cardShown && guessed != nil," in scan
    guessed = scan.split("private var guessed: Cat? {")[1].split("\n    }\n")[0]
    assert "guard case .named(let catId) = live.card else { return nil }" in guessed
    # The stroke grows with how much the window's looks agree: a share
    # counted from the looks, not a chance of being right.
    agreement = parts["live"].split("var agreement: Double {")[1].split("\n    }\n")[0]
    assert "Double(own.filter { $0 == top }.count) / Double(own.count)" in agreement
    stroke = brackets.split("static func stroke(alarm: Bool, cat: Bool, agreement: Double) -> CGFloat {")[1].split("\n    }\n")[0]
    assert "return 3 + CGFloat(min(max(agreement, 0), 1))" in stroke and "return 4" in stroke
    assert "agreement: cardShown ? live.agreement : 0," in scan
    saw = parts["live"].split("func saw(_ frame: LiveFrame")[1].split("\n    }\n")[0]
    assert "let first = recognizer.rank([vector], cats: cats)?.ranked.first?.catId" in saw
    assert "window.add(vector, own: first, frame: frame.whole, box: frame.box, at: frame.at)" in saw
    # The colour and the stroke move, and a photo taken flashes them.
    assert ".animation(.easeInOut(duration: 0.25), value: colour)" in brackets
    assert ".onChange(of: pulse) {" in brackets and "pulse: auto.pulse" in scan
    # Said where it is read: agreement, not the chance of being right.
    said = parts["camera"].split("struct CatBrackets: View {")[0].split("/// Four corner brackets")[1]
    assert "never the chance that the guess is right" in said


def test_the_card_is_there_with_photos_taken_but_not_for_a_case_or_a_new_post():
    parts = live_parts()
    shown = parts["scan"].split("private var cardShown: Bool {")[1].split("\n    }\n")[0]
    assert "guard !alone, !composing, !recording else { return false }" in shown
    assert "shots" not in shown
    wanted = parts["scan"].split("private var liveWanted: Bool {")[1].split("\n    }\n")[0]
    assert "!alone && !composing && !recording" in wanted and "shots" not in wanted
    capture = parts["scan"].split("private var capture: some View {")[1].split(".overlay(alignment: .top) {")[0]
    # One card: in the room when the cat has a place there (with a
    # stand-in for VoiceOver), else over its box, and neither otherwise.
    assert "if cardShown && camera.anchored {" in capture and "} else if cardShown {\n" in capture
    assert capture.index("liveStandIn\n") < capture.index("} else if cardShown {") < capture.index("liveCard\n")
    assert parts["scan"].count("liveCard\n") == 1 and parts["scan"].count("liveStandIn\n") == 1
    face = parts["scan"].split("private var spaceFace: CardFace? {")[1].split("\n    }\n")[0]
    assert "guard cardShown else { return nil }" in face
    # The guess is ranked from the live view and the photos taken
    # together, with the vectors `look` made of them: none is waited for.
    saw = parts["live"].split("func saw(_ frame: LiveFrame")[1].split("\n    }\n")[0]
    assert "let photos = recognizer.seen(taken)" in saw
    assert "guess = recognizer.rank(window.vectors + photos, cats: cats)" in saw
    assert "taken: shots.map(\\.id))" in parts["weigh"]
    recognizer = sources()["Recognizer.swift"]
    seen = recognizer.split("func seen(_ photoIds: [String]) -> [[Float]] {")[1].split("\n    }\n")[0]
    assert seen.strip() == "photoIds.compactMap { finished[$0] }"
    assert "self.finished[shot.id] = vector" in recognizer
    looking = parts["scan"].split("private func lookAtShots() {")[1].split("\n    }\n")[0]
    assert "guard recognizer.phase == .ready, !recording, stage == .camera, !alone, !composing else { return }" in looking
    assert parts["scan"].count("lookAtShots()") == 3


def test_a_tap_on_the_card_asks_with_the_guess_made_before_the_answer():
    parts = live_parts()
    opened, live = parts["open"], parts["live"]
    # The guess is taken as it stood, then the sheet opens on it.
    take = live.split("func take() -> Held {")[1].split("\n    }\n")[0]
    assert "Held(guess: guess, frames: window.kept.map { UIImage(cgImage: $0) }, vectors: window.vectors.count + beside)" in take
    assert opened.index("let held = live.take()") < opened.index("guess = held.guess") < opened.index("stage = .which")
    assert "selected = held.guess?.shownIds.first" in opened
    # The same sheet as after "Ready", and the same way on.
    assert parts["scan"].count("WhichCatSheet(") == 2
    # The pick carries it: the flow takes the guess shown, and the pick the
    # flow's, with its shown ids and its ranking.
    commit = parts["scan"].split("private func commit(_ change: (inout ScanFlow) -> Void) async -> Bool {")[1].split("\n    }\n")[0]
    assert "if flow.guess == nil, let guess, guess.whole {\n            flow.guess = guess" in commit
    writes = sources()["ScanFlow.swift"].split("func writes()")[1]
    assert "PickBody(catId: catId, photoCount: photos.count, guess: guess)" in writes
    body = sources()["Backend.swift"].split("struct PickBody: Codable, Equatable {")[1].split("\n}\n")[0]
    assert 'body["shown"] = guess.shownIds' in body and 'body["ranked"] = guess.ranked.map' in body
    # With photos taken, by the camera or by hand, the tap is "Ready" on
    # the guess the card stood on: the same draft, the same sheet.
    assert "guard shots.isEmpty else {\n            readyLive(held.guess)\n            return\n        }" in opened
    assert opened.index("readyLive(held.guess)") < opened.index("shootAndReady()") < opened.index("liveFrames = held.frames")
    ready = parts["scan"].split("private func readyLive(_ stood: Guess?) {")[1].split("\n    }\n")[0]
    assert "guard let stood else {\n            ready()\n            return\n        }" in ready
    assert ready.index("outbox.keepDraft(shots)") < ready.index("guess = stood") < ready.index("stage = .which")
    assert "selected = stood.shownIds.first" in ready and "fromLive" not in ready
    # Nothing after the tap makes the guess again.
    for part in (opened, parts["keep"], ready):
        assert "recognizer.look(" not in part and "makeGuess(" not in part
    # With nothing held (no model, or before its first look) the tap is the
    # shutter and "Ready": the sheet as it was, "Download now" included.
    assert "guard !held.frames.isEmpty else {\n            shootAndReady()\n            return\n        }" in opened
    shoot = parts["scan"].split("private func shootAndReady() {")[1].split("\n    }\n")[0]
    assert "await camera.shoot()" in shoot and shoot.rstrip().endswith("ready()\n        }")


def test_the_live_frames_become_photos_only_after_the_answer():
    parts = live_parts()
    scan, opened, keep = parts["scan"], parts["open"], parts["keep"]
    # The tap holds them in memory: no photo, no draft, nothing queued.
    assert "liveFrames = held.frames" in opened
    for word in ("shots.append", "shots =", "Pictures.", "send("):
        assert word not in opened, word
    # The window's frames are the photos only when none was taken.
    assert opened.index("guard shots.isEmpty else {") < opened.index("liveFrames = held.frames")
    # The answer makes them photos, as a recorded hold's frames are, and
    # then they go by the one way photos go.
    assert "guard fromLive, !liveFrames.isEmpty else { return }" in keep
    assert "Pictures.chosen(image: $0, gallery: false, capturedAt: at, place: place)" in keep and "shots = made" in keep
    assert scan.count("keepLive()") == 3
    for answer in ("private func meet(_ cat: Cat) async {", "private func newCat(_ proposal: ScanFlow.Proposal) async {"):
        said = scan.split(answer)[1].split("\n    }\n")[0]
        assert said.index("await keepLive()") < said.index("await commit {"), answer
    assert "try await world.outbox.send(photos, lateFix: world.places.fix)" in scan
    # About four, the most recent, half a second apart as the camera makes
    # them; no larger than any photo sent.
    assert "static let frames = 4" in parts["live"]
    assert "kept.removeFirst(kept.count - LiveWindow.frames)" in parts["live"]
    assert "if side > longest {" in scan
    # "Not sure" keeps nothing.
    for dropped in ("liveFrames = []", "shots = []", "stage = .camera"):
        assert dropped in parts["leave"], dropped
    assert "outbox" not in parts["leave"]
    frozen = scan.split("private var frozen: some View {")[1].split("\n    }\n")[0]
    assert "if outbox.flow == nil && fromLive {" in frozen and "leaveLive()" in frozen


# ------------------------------------------------------------ automatic photos


def auto_rules():
    rules = swift_code(sources()["Auto.swift"]).split("enum AutoRules {")[1].split("\n}\n")[0]
    return dict(re.findall(r"static let (\w+)(?:: \w+)? = ([\d.]+)", rules))


def test_an_automatic_photo_is_a_large_whole_sharp_cat():
    # The owner, 2026-12-03: "make it choose when to take a photo and take
    # it automatically". With what the phone has: Vision, Core Motion, the
    # model and the live window. ARKit came on 2026-12-08, as a camera
    # (ARCamera.swift): the rules here ask it one thing, where the camera
    # stood around the cat, and import nothing of it.
    parts = live_parts()
    auto = parts["auto"]
    for kit in ("import CoreMotion", "import Vision"):
        assert kit in auto, kit
    for name, text in sources().items():
        if name != "ARCamera.swift":
            assert "import ARKit" not in text and "ARSession" not in swift_code(text), name
    assert "RealityKit" not in swift_code(auto) and "ARFrame" not in swift_code(auto)
    rules = auto_rules()
    assert rules == {
        "least": "0.08", "edge": "0.01", "window": "1", "apart": "2", "angle": "25",
        "alike": "0.9", "still": "6", "most": "6", "recent": "8", "patch": "192",
    }
    candidate = auto.split("private func candidate(_ frame: LiveFrame, vector: [Float]?) -> Candidate? {")[1].split("\n    }\n")[0]
    # Big enough: the box's share of the frame. Whole: a box on two of the
    # frame's sides or more is a cat mostly out of the picture.
    assert "let area = box.width * box.height\n        guard area >= AutoRules.least else {" in candidate
    assert "for near in [box.minX, box.minY, 1 - box.maxX, 1 - box.maxY] where near <= AutoRules.edge {" in candidate
    assert "guard touching < 2 else {" in candidate
    # Sharp for this cat in this light: no softer than the middle one of
    # the frames before it. Compared with them and with no fixed number.
    assert "if before.count >= 3, frame.sharp < before[before.count / 2] {" in candidate
    assert "recent.removeFirst(recent.count - AutoRules.recent)" in candidate
    assert candidate.index("guard area >= AutoRules.least") < candidate.index("guard touching < 2") < candidate.index("frame.sharp < before[") < candidate.index("news(at:")
    # The measure: the variance of a Laplacian over a patch at the frame's
    # own pixels, made where the frame is made, never on the main thread.
    sharp = auto.split("enum Sharpness {")[1].split("\n}\n")[0]
    assert "let here = 4 * Int(grey[at])" in sharp and "return squares / count - mean * mean" in sharp
    assert "min(AutoRules.patch, image.width, image.height)" in sharp and "context.interpolationQuality = .none" in sharp
    watcher = parts["camera"].split("final class CatWatcher")[1].split("\nstruct CameraPreview")[0]
    assert "sharp: Sharpness.of(crop)" in watcher
    # The whole video frame, upright, is the photo: not the cat's square.
    assert "let all = image.oriented(liveFront ? .leftMirrored : .right)" in watcher
    saw = auto.split("func saw(_ frame: LiveFrame, vector: [Float]?, holding: Bool, room: Bool, vet: Bool) async -> Shot? {")[1].split("\n    }\n")[0]
    assert "image: UIImage(cgImage: best.whole)," in saw
    # Kept as any photo is: an upright JPEG no larger than any photo sent.
    assert "Pictures.chosen(image: image, gallery: false, capturedAt: at, place: place)" in parts["keepAuto"]
    assert "static let longest: CGFloat = 2048" in parts["scan"]


def test_an_automatic_photo_is_a_new_view_and_the_best_of_a_window():
    parts = live_parts()
    auto = parts["auto"]
    news = auto.split("private func news(at: Double, heading: Double?, vector: [Float]?, stance: Stance?) -> Why? {")[1].split("\n    }\n")[0]
    # The first; then never two closer than two seconds; then either
    # measure is enough: a new angle, or the model sees another view.
    assert "guard let last = kept.last else { return .first }" in news
    assert "guard gap >= AutoRules.apart else { return nil }" in news
    # The angle is the camera's place around the cat where ARKit's camera
    # has the cat placed: 25° of azimuth from every photo kept. There a
    # turn of the wrist is not asked about at all. Core Motion's turn is
    # the measure only with no such place.
    assert (
        "if let around = around(from: stance) {\n"
        "            if around >= AutoRules.angle {\n"
        "                return .angle(Int(around.rounded()))\n"
        "            }\n"
        "        } else if let turned = turned(from: heading), turned >= AutoRules.angle {\n"
        "            return .angle(Int(turned.rounded()))"
    ) in news
    around = auto.split("private func around(from stance: Stance?) -> Double? {")[1].split("\n    }\n")[0]
    assert "guard let stance else { return nil }" in around
    assert "return kept.compactMap { $0.stance?.around(stance) }.min()" in around
    angle = sources()["Angle.swift"]
    apart = angle.split("func around(_ other: Stance) -> Double? {")[1].split("\n    }\n")[0]
    # Two tracking worlds have two zeros: their bearings are not compared.
    assert "guard world == other.world else { return nil }" in apart
    assert "return abs((bearing - other.bearing).remainder(dividingBy: 360))" in apart
    # The frame says where the camera stood; only ARKit's rig fills it in.
    assert "var stance: Stance? = nil" in parts["camera"].split("struct LiveFrame: @unchecked Sendable {")[1].split("\n}\n")[0]
    assert "placed.stance = self?.standing()" in sources()["ARCamera.swift"]
    candidate = auto.split("private func candidate(_ frame: LiveFrame, vector: [Float]?) -> Candidate? {")[1].split("\n    }\n")[0]
    assert "news(at: frame.at, heading: heading, vector: vector, stance: frame.stance)" in candidate
    assert "stance: frame.stance," in candidate
    assert "let closest = known.map { Ranking.dot(vector, $0) }.max() ?? 1" in news
    assert "return closest < AutoRules.alike ? .view : nil" in news
    # With no model, the turn and the time decide alone.
    assert news.rstrip().endswith("return gap >= AutoRules.still ? .time : nil")
    assert news.index("AutoRules.apart") < news.index("AutoRules.angle") < news.index("AutoRules.alike") < news.index("AutoRules.still")
    # The turn is from every photo kept, the member's own included.
    turned = auto.split("private func turned(from heading: Double?) -> Double? {")[1].split("\n    }\n")[0]
    assert "guard !marks.isEmpty else { return nil }" in turned
    assert "marks.map { Turning.between(heading, $0) }.min()" in turned
    noted = auto.split("func noted(_ stance: Stance? = nil) {")[1].split("\n    }\n")[0]
    assert "kept.append(Kept(at: lastAt, heading: turning.degrees, vector: lastVector, stance: stance))" in noted
    by_hand = parts["scan"].split("private func keep(_ image: UIImage, place: Fix?, at: Date) {")[1].split("\n    }\n")[0]
    assert by_hand.index("let stance = camera.stood") < by_hand.index("shots.append(made.at(angle))") < by_hand.index("auto.noted(stance)")
    # Core Motion's device motion, which asks no permission: the rotation
    # about the vertical, added up. No ARKit, no compass, no new key.
    turning = auto.split("final class Turning")[1].split("\n}\n")[0]
    assert "motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue)" in turning
    assert "let about = (rate.x * down.x + rate.y * down.y + rate.z * down.z) / length" in turning
    assert "motion.stopDeviceMotionUpdates()" in turning
    for other in ("CMPedometer", "CMMotionActivityManager", "CMAltimeter", "MagneticNorth", "CLLocation"):
        assert other not in auto, other
    assert "NSMotionUsageDescription" not in PROJECT
    start = auto.split("    func start() {\n        guard !running else { return }")[1].split("\n    }\n")[0]
    stop = auto.split("func stop(trail: Trail) {")[1].split("\n    }\n")[0]
    assert "turning.start()" in start and "turning.stop()" in stop
    # The best of about a second, not the first that passes.
    saw = auto.split("func saw(_ frame: LiveFrame, vector: [Float]?, holding: Bool, room: Bool, vet: Bool) async -> Shot? {")[1].split("\n    }\n")[0]
    assert "if passed.sharp > best.sharp {\n                    pending = passed" in saw
    assert "pending = passed\n                opened = frame.at" in saw
    assert "guard let best = pending, let opened, frame.at - opened >= AutoRules.window else { return nil }" in saw
    # Vision's look at the picture is the costly one: of the window's one
    # frame, so once a second at most, off the main thread, one at a time.
    assert saw.count("Looks.of(") == 1 and auto.count("Looks.of(") == 1
    assert "looks = await Task.detached(priority: .utility) { Looks.of(best.whole) }.value" in saw
    assert saw.index("frame.at - opened >= AutoRules.window") < saw.index("Looks.of(best.whole)")
    assert "guard running, !judging else { return nil }" in saw
    assert saw.index("judging = true") < saw.index("Looks.of(best.whole)") < saw.index("judging = false")
    looks = auto.split("struct Looks: Sendable {")[1].split("\n}\n")[0]
    assert "VNCalculateImageAestheticsScoresRequest()" in looks
    assert "Looks(overall: found.overallScore, utility: found.isUtility)" in looks
    # A "utility" picture is not kept; its score is said in the trail and
    # weighed against nothing, until a number has been earned.
    assert "if looks?.utility == true {" in saw
    assert not re.search(r"overall\s*(>|<|>=|<=)", swift_code(auto))


def test_automatic_photos_have_a_cap_and_keep_out_of_the_members_way():
    parts = live_parts()
    auto, scan = parts["auto"], parts["scan"]
    saw = auto.split("func saw(_ frame: LiveFrame, vector: [Float]?, holding: Bool, room: Bool, vet: Bool) async -> Shot? {")[1].split("\n    }\n")[0]
    # Six of an encounter at most, within what a scan may hold; never
    # while the member's finger is on the shutter or their own photo is
    # being made.
    assert "guard !holding, room, taken < AutoRules.most else {" in saw
    assert saw.index("taken < AutoRules.most") < saw.index("candidate(frame, vector: vector)")
    assert "static let photoLimit = 50" in sources()["ScanFlow.swift"]
    weigh = parts["weigh"]
    assert "let room = shots.count < ScanFlow.photoLimit" in weigh
    assert "holding: pressing || working, room: room, vet: !world.drawn" in weigh
    # Not for a case, not for a new post, not during a hold, not with the
    # app off the screen; and only with the switch on.
    wanted = scan.split("private var autoWanted: Bool {")[1].split("\n    }\n")[0]
    for must in ("autoOn", "stage == .camera", "!alone", "!composing", "!recording", "scenePhase == .active"):
        assert must in wanted, must
    assert "recognizer" not in wanted
    following = scan.split("private var liveCapture: some View {")[1].split("\n    }\n")[0]
    assert ".onChange(of: autoWanted, initial: true) { _, wanted in" in following
    assert "auto.start()" in following and "auto.stop(trail: world.trail)" in following
    assert "guard running, !judging else { return nil }" in saw
    # One that comes back after the camera was left joins nothing.
    kept = parts["keepAuto"]
    assert "guard let made, stage == .camera, !alone, !composing, shots.count < ScanFlow.photoLimit else { return }" in kept
    # A case's photos are the ones taken for it: the camera's own, taken
    # before, go, and "A cat needs help" stays in reach meanwhile.
    assert "if caseMember && !alone && !composing && noneByHand {" in scan
    drop = scan.split("private func dropAuto() {")[1].split("\n    }\n")[0]
    assert "shots.removeAll { auto.ids.contains($0.id) }" in drop and "auto.fresh()" in drop
    start = scan.split("if caseMember && !alone && !composing && noneByHand {")[1].split('.accessibilityIdentifier("scan.case-start")')[0]
    assert start.index("dropAuto()") < start.index("alone = true")
    # The shutter is as it was: a tap takes, a hold records.
    ended = scan.split("private func pressEnded() {")[1].split("\n    }\n")[0]
    assert ended.index("if recording {") < ended.index("take()")
    # Felt softly, seen in the strip and on the brackets; a video frame
    # makes no sound, and the member's own photos keep their own tap.
    assert kept.index("shots.append(made.at(angle))") < kept.index("auto.joined(made.id)") < kept.index("UIImpactFeedbackGenerator(style: .soft).impactOccurred()")
    joined = auto.split("func joined(_ id: String) {")[1].split("\n    }\n")[0]
    assert "ids.insert(id)" in joined and "pulse += 1" in joined
    assert ".sensoryFeedback(.impact(weight: .medium), trigger: shots.filter { !auto.ids.contains($0.id) }.count)" in scan
    for word in ("capturePhoto", "AudioServices", "AVAudio"):
        assert word not in auto and word not in kept, word
    # "Walk around the cat": once an encounter, for a few seconds.
    suggest = auto.split("private func suggest(_ best: Candidate) {")[1].split("\n    }\n")[0]
    assert "let moved = around(from: best.stance) ?? turned(from: best.heading)" in suggest
    assert "guard !hinted, let moved, moved < AutoRules.angle else { return }" in suggest
    assert "Task.sleep(for: .seconds(4))" in suggest
    assert 'Text("Walk around the cat")' in scan and "if auto.hint && !alone && !composing {" in scan


def test_the_auto_switch_is_on_until_turned_off_and_remembered():
    parts = live_parts()
    auto, scan = parts["auto"], parts["scan"]
    switch = auto.split("enum AutoSwitch {")[1].split("\n}\n")[0]
    assert 'static let key = "bgucats.scan.auto"' in switch
    # On by default; what the member chose is kept in UserDefaults, which
    # the privacy manifest declares.
    assert "return UserDefaults.standard.object(forKey: key) as? Bool ?? true" in switch
    assert "UserDefaults.standard.set(on, forKey: key)" in switch
    privacy = plistlib.loads((SWIFT / "BGUCats" / "PrivacyInfo.xcprivacy").read_bytes())
    kinds = [api["NSPrivacyAccessedAPIType"] for api in privacy["NSPrivacyAccessedAPITypes"]]
    assert kinds == ["NSPrivacyAccessedAPICategoryUserDefaults"]
    # The stand-in world keeps nothing on the phone and takes none unless
    # a UI test asks, so a test's photos are the ones it took.
    assert 'if drawn {\n            return arguments.contains("-autoPhotos")\n        }' in switch
    assert "guard !drawn else { return }" in switch
    assert "_autoOn = State(initialValue: AutoSwitch.on(drawn: world.drawn))" in scan
    # Among the top controls, beside the flash, in their style, and it
    # says what it does.
    top = scan.split("private var capture: some View {")[1].split(".overlay(alignment: .top) {")[1].split(".overlay(alignment: .bottom) {")[0]
    button = 'circle(autoOn ? "livephoto" : "livephoto.slash", label: autoOn ? "Automatic photos on" : "Automatic photos off", id: "scan.auto") {'
    assert button in top and top.index(button) < top.index('id: "scan.flash"')
    toggled = top.split(button)[1].split('id: "scan.flash"')[0]
    assert toggled.index("autoOn.toggle()") < toggled.index("AutoSwitch.keep(autoOn, drawn: world.drawn)")
    assert "The camera takes a photo by itself" in toggled and "Nothing is sent until you say which cat it is." in toggled
    assert "if !alone && !composing && (world.drawn || camera.state == .running) {" in top


def test_automatic_photos_are_the_scans_photos_and_go_only_after_the_answer():
    # A photo the camera took is a shot like any other: in the scan's
    # hands, in the draft at "Ready", and sent by the one `send` there is,
    # after the member has said which cat (or sends them unnamed).
    parts = live_parts()
    scan = parts["scan"]
    assert "shots.append(made.at(angle))" in parts["keepAuto"]
    for part in ("weigh", "keepAuto"):
        for word in ("send(", "commit", "keepDraft", "outbox", "finish("):
            assert word not in parts[part], (part, word)
    assert "Outbox.swift" not in changed_with_auto() and "Backend.swift" not in changed_with_auto()
    # One way out for photos, and it is behind the answer.
    assert scan.count("world.outbox.send(") == 2
    commit = scan.split("private func commit(_ change: (inout ScanFlow) -> Void) async -> Bool {")[1].split("\n    }\n")[0]
    assert "try await world.outbox.send(photos, lateFix: world.places.fix)" in commit
    callers = re.findall(r"await commit \{", scan)
    assert len(callers) == 4
    for answer in ("private func meet(_ cat: Cat) async {", "private func newCat(_ proposal: ScanFlow.Proposal) async {", "private func sendUnsure() async {", "private func composePost() async {"):
        assert "await commit {" in scan.split(answer)[1].split("\n    }\n")[0], answer
    # The draft is "Ready"'s, from the button or from the card.
    assert scan.count("outbox.keepDraft(shots)") == 2
    ready = scan.split("private func ready() {")[1].split("\n    }\n")[0]
    assert "outbox.keepDraft(shots)" in ready
    # Closing with photos still asks before anything goes.
    assert "leaving = true" in scan and '.alert("Send these photos without saying which cat?", isPresented: $leaving) {' in scan


def changed_with_auto():
    """The files automatic photos reach into, by the names they use."""
    return [name for name, text in sources().items() if re.search(r"\bAutoShots\b|\bAutoSwitch\b|\bAutoRules\b", text)]


def test_the_trail_marks_live_recognition_and_automatic_photos_in_kinds_and_numbers():
    code = sources()
    marked = code["Live.swift"] + code["Auto.swift"] + code["ScanView.swift"]
    marks = re.findall(r'trail\.mark\((?:autoOn \? )?"((?:live|auto): .*)\)\s*$', marked, re.MULTILINE)
    assert sorted(marks) == sorted([
        'auto: \\(before - shots.count) photos dropped for a case"',
        'auto: stopped, \\(taken - since) photos of \\(frames) frames; passed over \\(small) small, \\(cut) cut off, \\(soft) soft, \\(same) nothing new, \\(plain) plain"',
        'auto: took a photo (\\(shot.why.words)\\(around)), the cat \\(shot.share)% of the frame, sharpness \\(shot.sharp)\\(seen)"',
        'auto: turned on" : "auto: turned off"',
        'live: card tapped, \\(held.frames.count) frames, a guess from \\(held.vectors) vectors"',
        'live: kept \\(made.count) frames"',
        'live: not sure, nothing kept"',
        'live: started"',
        'live: stopped, \\(made) vectors"',
    ])
    # What a line takes from the running app is a count or a measure,
    # never a cat and never a photo.
    allowed = {
        "before - shots.count", "taken - since", "frames", "small", "cut", "soft", "same", "plain",
        "shot.why.words", "shot.share", "shot.sharp", "seen", "held.frames.count", "held.vectors", "made.count", "made",
        "around",
    }
    for mark in marks:
        for taken in re.findall(r"\\\((.*?)\)", mark):
            assert taken in allowed, mark
    # Why a photo was taken is a kind and, for an angle, its degrees.
    why = code["Auto.swift"].split("var words: String {")[1].split("\n        }\n")[0]
    for said in ('return "first"', 'return "new angle, \\(degrees)°"', 'return "new view"', 'return "a while on"'):
        assert said in why, said
    kept = code["ScanView.swift"].split("private func keepAuto(_ shot: AutoShots.Shot) {")[1].split("\n    }\n")[0]
    assert 'let seen = shot.looks.map { ", looks \\($0)" } ?? ""' in kept
    # And from where, when that is known: degrees and metres, made by
    # one function from three numbers.
    assert "let angle = angles.of(shot.stance)\n            let around = ShotAngle.words(angle)" in kept
    words = code["Angle.swift"].split("static func words(_ angle: ShotAngle?) -> String {")[1].split("\n    }\n")[0]
    assert 'guard let angle else { return "" }' in words
    assert 'return ", azimuth \\(Int(angle.azimuth))°, \\(String(format: "%.1f", angle.distance)) m"' in words
    shot = code["Auto.swift"].split("struct Shot {")[1].split("\n    }\n")[0]
    assert set(re.findall(r"let (\w+):", shot)) == {"image", "why", "share", "sharp", "looks", "stance"}


def test_the_drawn_camera_has_the_card_and_can_take_a_stand_in_photo():
    parts = live_parts()
    start = parts["start"]
    assert "if world.drawn {" in start and 'DrawnPhotos.draw("live").cgImage' in start
    assert "live.card == .unsure || auto.waiting" in start and "for number in 0..<20 {" in start
    assert "sharp: 0," in start and "await weigh(frame)" in start
    shown = parts["scan"].split("private var cardShown: Bool {")[1].split("\n    }\n")[0]
    assert "world.drawn ? liveWanted : catFrame != nil" in shown
    # Vision is not asked about a drawn picture, and the simulator has no
    # motion: the first photo and the time decide there.
    assert "vet: !world.drawn" in parts["weigh"]
    turning = parts["auto"].split("final class Turning")[1].split("\n}\n")[0]
    assert "guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }" in turning
    waiting = parts["auto"].split("var waiting: Bool {")[1].split("\n    }\n")[0]
    assert "running && taken == 0" in waiting


def test_live_recognition_is_written_down_where_it_is_read():
    readme = (SWIFT / "README.md").read_text()
    said = readme.split("- **Live recognition")[1].split("\n- **")[0]
    for must in (
        "Pointing sends nothing", "twice a second", "no confidence threshold", "`thresholds: null`", "Live.swift",
        "96 pt", "No number", "white", "orange", "green", "not the chance that it is right", "red",
    ):
        assert must in said, must
    auto = readme.split("- **Automatic photos")[1].split("\n- **")[0]
    for must in (
        "Auto.swift", "8%", "25°", "0.9", "six", "Core Motion", "ARKit's camera", "azimuth", "`VNCalculateImageAestheticsScoresRequest`",
        "nothing is sent until the member says which cat", "`bgucats.scan.auto`", "Walk around the cat", "Not seen on a phone yet",
    ):
        assert must in auto, must
    assert "| `Live.swift` |" in readme and "| `Auto.swift` |" in readme
    ar = readme.split("- **The live camera in ARKit")[1].split("\n- **")[0]
    for must in (
        "ARCamera.swift", "ARCard.swift", "Angle.swift", "`ARWorldTrackingConfiguration`", "No scene reconstruction",
        "\"No\n    depth sensor\"", "the front camera", "a case", "a new post", "UI tests", "`captureHighResolutionFrame`",
        "`configurableCaptureDeviceForPrimaryCamera`", "question mark", "no number", "2D card", "azimuth", "elevation",
        "distance", "not sent yet", "`PhotoStart`", "25°", "`ParticleEmitterComponent`", "30 seconds", "`willResignActive`",
        "ar: tracking limited (initializing)", "Reduce Motion", "Not seen on a phone yet",
    ):
        assert must in ar, must
    for file in ("ARCamera.swift", "ARCard.swift", "Angle.swift"):
        assert f"| `{file}` |" in readme, file
    spec = (REPO / "docs" / "ui-v4-spec.md").read_text()
    assert "## 12a. Scan — live recognition" in spec
    section = spec.split("## 12a. Scan — live recognition")[1].split("\n## 13.")[0]
    for must in ("96 pt", "green", "Auto", "No number"):
        assert must in section, must
    for must in ("question mark", "Fallback", "No depth sensor", "azimuth", "Caught", "front camera", "pauses"):
        assert must in section.split("- **In AR**")[1], must


# ------------------------------------------------------------ the live camera in ARKit


def ar_parts():
    code = sources()
    camera, space, scan = code["Camera.swift"], code["ARCamera.swift"], code["ScanView.swift"]
    model = camera.split("final class CameraModel")[1].split("\nfinal class CameraRig")[0]
    return {
        "camera": camera,
        "model": model,
        "settle": model.split("private func settle() {")[1].split("\n    }\n")[0],
        "space": space,
        "rig": space.split("final class SpaceRig")[1].split("\nfinal class SpaceCamera")[0],
        "main": space.split("final class SpaceCamera")[1].split("\nstruct SpacePreview")[0],
        "preview": space.split("struct SpacePreview")[1],
        "card": code["ARCard.swift"],
        "angle": code["Angle.swift"],
        "scan": scan,
        "capture": scan.split("private var capture: some View {")[1].split(".overlay(alignment: .top) {")[0],
    }


def test_the_plain_scans_back_camera_is_plain_world_tracking_and_nothing_of_depth():
    # The owner, 2026-12-08: "I want it to look like Pokémon Go: AR, real
    # 3D." CLAUDE.md, "No depth sensor": the depth sensor never enters
    # recognition. So: world tracking, planes for placing the card, and
    # not one thing that asks for depth or a mesh.
    parts = ar_parts()
    plan = parts["rig"].split("static func plan() -> ARWorldTrackingConfiguration {")[1].split("\n    }\n")[0]
    assert "let plan = ARWorldTrackingConfiguration()" in plan
    assert "plan.worldAlignment = .gravity" in plan and "plan.planeDetection = [.horizontal, .vertical]" in plan
    # Every line of the plan is one of these: nothing else is turned on.
    lines = [line.strip() for line in swift_code(plan).splitlines() if line.strip()]
    assert lines == [
        "let plan = ARWorldTrackingConfiguration()",
        "plan.worldAlignment = .gravity",
        "plan.planeDetection = [.horizontal, .vertical]",
        "plan.environmentTexturing = .none",
        "plan.isLightEstimationEnabled = false",
        "if let sharp = ARWorldTrackingConfiguration.recommendedVideoFormatForHighResolutionFrameCapturing {",
        "plan.videoFormat = sharp",
        "}",
        "return plan",
    ]
    run = parts["rig"].split("func run() -> String {")[1].split("\n    }\n")[0]
    assert "session.run(SpaceRig.plan(), options: [.resetTracking, .removeExistingAnchors])" in run
    assert parts["space"].count("session.run(") == 1 and parts["space"].count("ARWorldTrackingConfiguration()") == 1
    # The view configures nothing by itself.
    assert "ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)" in parts["main"]
    depth = (
        "sceneReconstruction", "frameSemantics", "sceneDepth", "smoothedSceneDepth", "ARDepthData", "depthMap",
        "AVDepthData", "capturedDepthData", "estimatedDepthData", "ARMeshAnchor", "sceneUnderstanding",
        "personSegmentation", "ARFaceTrackingConfiguration", "TrueDepth", "LiDAR",
    )
    for name, text in sources().items():
        running = swift_code(text)
        for word in depth:
            assert word not in running, (name, word)
    # ARKit is one file's, and RealityKit two: the camera and the card.
    kits = {name for name, text in sources().items() if "import ARKit" in text}
    assert kits == {"ARCamera.swift"}
    drawn = {name for name, text in sources().items() if "import RealityKit" in text}
    assert drawn == {"ARCamera.swift", "ARCard.swift"}
    # The cat's place is for the card and the angle. What the model reads
    # is what it read: a square of pixels, and nothing of where anything is.
    for name in ("Recognizer.swift", "Recognition.swift", "Model.swift", "Live.swift"):
        running = swift_code(sources()[name])
        for word in ("Stance", "ShotAngle", "Sight", "SIMD3", "simd", "ARFrame", ".stance", "spot"):
            assert word not in running, (name, word)
    glance = sources()["Recognizer.swift"].split("func glance(_ frame: LiveFrame) async -> [Float]? {")[1].split("\n    }\n")[0]
    assert "Pixels.of(frame.crop, size: size)" in glance and glance.count("frame.") == 1
    # No new permission and no new key: the camera's, already asked for.
    assert sorted(set(re.findall(r"INFOPLIST_KEY_(NS\w+)", PROJECT))) == ["NSCameraUsageDescription", "NSLocationWhenInUseUsageDescription"]
    assert "arkit" not in PROJECT.lower() and "RealityKit" not in PROJECT
    # Time is the frame's own, or the drawn frame's: no uptime is asked.
    for name in ("ARCamera.swift", "ARCard.swift", "Angle.swift"):
        running = swift_code(sources()[name])
        for word in ("systemUptime", "mach_absolute_time", "CACurrentMediaTime", "FileManager", "UserDefaults", "URLSession", ".write(", "jpegData", "backend", "outbox"):
            assert word not in running, (name, word)
    assert "let now = frame.timestamp" in parts["rig"]


def test_avfoundation_stays_for_the_front_camera_a_case_a_new_post_ui_tests_and_no_world_tracking():
    parts = ar_parts()
    model, settle, scan = parts["model"], parts["settle"], parts["scan"]
    # One rule says when ARKit's camera is the one, and one function
    # starts and stops both, so they never hold the camera together.
    fits = model.split("private var fits: Bool {")[1].split("\n    }\n")[0]
    assert fits.strip() == "plain && !front && SpaceCamera.supported && space?.failed != true"
    assert "let want: Rig = !wanted ? .none : fits ? .space : .video" in settle
    supported = parts["main"].split("static var supported: Bool {")[1].split("\n    }\n")[0]
    assert supported.strip() == "ARWorldTrackingConfiguration.isSupported"
    assert settle.index("rig.stop()") < settle.index("space.start(trail: trail)")
    assert settle.index("space?.stop()") < settle.index("rig.start(front: front)")
    assert model.count("rig.start(") == 1 and model.count("space.start(") == 1
    # A case and a new post: Scan says so, as it appears and when it changes.
    following = scan.split("private var liveCapture: some View {")[1].split("\n    }\n")[0]
    assert ".onChange(of: alone || composing, initial: true) { _, chosen in" in following
    assert "camera.use(plain: !chosen, trail: world.trail)" in following
    use = model.split("func use(plain: Bool, trail: Trail) {")[1].split("\n    }\n")[0]
    assert "self.plain = plain" in use and "later()" in use
    # The front camera: from ARKit's it is AVFoundation's, and back.
    flip = model.split("func flip() {")[1].split("\n    }\n")[0]
    assert "if on == .space {\n            front = true\n            settle()\n            return\n        }" in flip
    assert "if on == .video, front, plain, SpaceCamera.supported, space?.failed != true {\n            front = false\n            settle()" in flip
    assert flip.index("on == .space") < flip.index("rig.flip {")
    start = parts["camera"].split("final class CameraRig")[1].split("func start(front: Bool, _ done: @escaping @Sendable (Bool, Bool) -> Void) {")[1].split("\n    }\n")[0]
    assert "if self.configured, (self.input?.device.position == .front) != front {\n                self.turn()" in start
    # UI tests: the drawn world starts no camera at all, and the simulator
    # has no world tracking, so what touches `ARView` is not built there.
    assert "if !world.drawn && stage == .camera {\n                camera.start()" in scan
    capture = parts["capture"]
    assert capture.index("if world.drawn || camera.state != .running {\n                still") < capture.index("} else if camera.ar {")
    assert capture.index("} else if camera.ar {") < capture.index("SpacePreview(camera: camera, catFrame: $catFrame, face: spaceFace, photos: world.photos, tap: { openLive() })")
    assert capture.index("SpacePreview(") < capture.index("CameraPreview(session: camera.session, catBox: camera.catBox, catFrame: $catFrame)")
    space = parts["space"]
    assert space.count("#if targetEnvironment(simulator)") == 1 and space.count("#if !targetEnvironment(simulator)") == 4
    outside = re.sub(r"#if !targetEnvironment\(simulator\).*?#endif", "", swift_code(space), flags=re.DOTALL)
    outside = re.sub(r"#else.*?#endif", "", outside, flags=re.DOTALL)
    for word in ("ARView", "view.", "SceneEvents", "#selector"):
        assert word not in outside, word
    assert "ARView" not in swift_code(parts["card"])
    # A session that fails hands the scan back to AVFoundation's camera.
    broke = parts["main"].split("private func broke() {")[1].split("\n    }\n")[0]
    assert "failed = true" in broke and "gaveUp?()" in broke
    assert "func session(_ session: ARSession, didFailWithError error: Error) {\n        failed?()" in parts["rig"]


def test_arkits_frames_go_through_the_same_watcher_at_the_same_rates_off_the_main_thread():
    parts = ar_parts()
    camera, rig = parts["camera"], parts["rig"]
    # One watcher's code for both cameras: AVFoundation's frames and
    # ARKit's enter by the same door.
    watcher = camera.split("final class CatWatcher")[1].split("\nstruct CameraPreview")[0]
    out = watcher.split("func captureOutput(")[1].split("\n    }\n")[0]
    assert "look(buffer, at: now)" in out and "CatWatcher.cat(" not in out
    look = watcher.split("func look(_ buffer: CVPixelBuffer, at now: Double) {")[1].split("\n    }\n")[0]
    for must in ("now - lastBurst >= burstEvery", "now - looked >= CatWatcher.every", "CatWatcher.cat(in: buffer)", "now - lastLive >= CatWatcher.liveEvery"):
        assert must in look, must
    assert rig.count("self.watcher.look(frame.capturedImage, at: frame.timestamp)") == 1
    assert "let watcher = CatWatcher()" in rig
    assert "VNRecognizeAnimalsRequest" not in parts["space"] and "VNImageRequestHandler" not in parts["space"]
    # Upright as AVFoundation's back camera's frames are: the model must
    # not get a cat on its side.
    assert "self.watcher.liveFront = false" in rig and "self.watcher.burstFront = false" in rig
    assert "image.cropped(to: square).oriented(liveFront ? .leftMirrored : .right)" in watcher
    # About six a second go on; none while one is being looked at; and
    # the looking is on a queue of its own, never the session's, never
    # the main one.
    update = rig.split("func session(_ session: ARSession, didUpdate frame: ARFrame) {")[1].split("\n    }\n")[0]
    assert "let due = watching && !busy && (handed < 0 || now - handed >= CatWatcher.every || now < handed)" in update
    assert update.index("busy = true") < update.index("work.async {") < update.index("self.watcher.look(") < update.index("self.busy = false")
    assert "guard due else { return }" in update
    assert "session.delegateQueue = frames" in rig
    assert 'DispatchQueue(label: "bgucats.ar.frames")' in rig and 'DispatchQueue(label: "bgucats.ar.work")' in rig
    for word in ("DispatchQueue.main.sync", "MainActor.run", "Thread.sleep", "sleep("):
        assert word not in swift_code(rig), word
    # The frame in hand is let go when the look is over: none is kept.
    assert update.index("self.current = frame") < update.index("self.watcher.look(") < update.index("self.current = nil")
    # Live frames, one at a time, as AVFoundation's: the next is not made
    # until the last was looked at and weighed.
    live = parts["main"].split("func startLive(_ saw: @escaping @MainActor (LiveFrame) async -> Void) {")[1].split("\n    }\n")[0]
    assert live.index("await saw(frame)") < live.index("rig.liveDone()")
    hand = parts["model"].split("func startLive(_ saw: @escaping @MainActor (LiveFrame) async -> Void) {")[1].split("\n    }\n")[0]
    assert "if on == .space, let space {\n            space.startLive(saw)\n            return\n        }" in hand
    done = rig.split("func liveDone() {")[1].split("\n    }\n")[0]
    assert "self.watcher.liveBusy = false" in done
    # A camera that changes under live recognition goes on with it.
    assert "looking = saw" in hand and "if let looking {\n                startLive(looking)" in parts["settle"]
    # Scan's own wiring is what it was.
    scan = parts["scan"]
    assert "camera.startLive { frame in\n                await weigh(frame)\n            }" in scan


def test_the_shutter_in_arkit_is_the_full_still_and_the_flash_is_the_torch():
    parts = ar_parts()
    rig, model = parts["rig"], parts["model"]
    shoot = rig.split("func shoot(flash: Bool, _ done: @escaping @Sendable (Still?, Bool) -> Void) {")[1].split("\n    }\n")[0]
    # The full-resolution still, which does not stop tracking; where the
    # phone gives none, the video's latest frame, so the tap is a photo.
    assert "self.session.captureHighResolutionFrame { frame, _ in" in shoot
    assert "answer(frame ?? self.session.currentFrame, frame != nil)" in shoot
    # Answered once, and never left waiting: a still that does not come
    # is not waited for, so the shutter cannot hang.
    assert "self.work.asyncAfter(deadline: .now() + SpaceRig.patience) {\n                    answer(self.session.currentFrame, false)" in shoot
    assert "guard !answered.yet else { return }\n                    answered.yet = true" in shoot
    assert shoot.count("done(") == 2 and "static let patience: Double = 2.5" in rig
    assert "plan.videoFormat = sharp" in rig
    # Upright as a hold's frame is, and no larger than any photo sent
    # before it is ever drawn: then the JPEG every photo gets.
    still = rig.split("private func still(_ buffer: CVPixelBuffer) -> CGImage? {")[1].split("\n    }\n")[0]
    assert "CIImage(cvPixelBuffer: buffer).oriented(.right)" in still
    assert "if side > Pictures.longest {" in still and "kCIInputScaleKey: Pictures.longest / side," in still
    taken = model.split("func shoot() async -> UIImage? {")[1].split("\n    }\n")[0]
    assert "if on == .space, let space {\n            let still = await space.shoot(flash: flash)\n            stood = still?.stance" in taken
    scan = parts["scan"]
    take = scan.split("private func take() {")[1].split("\n    }\n")[0]
    assert "let image = await camera.shoot()" in take and "keep(image, place: place, at: at)" in take
    assert "static let longest: CGFloat = 2048" in scan
    # The flash: ARKit owns the camera, so its light is the torch of the
    # device ARKit says may be configured, around the still and no longer.
    torch = rig.split("static func torch(_ on: Bool) -> Bool {")[1].split("\n    }\n")[0]
    assert "let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera," in torch
    assert "device.hasTorch, device.isTorchAvailable, device.isTorchModeSupported(mode)" in torch
    assert torch.index("try device.lockForConfiguration()") < torch.index("device.torchMode = mode") < torch.index("device.unlockForConfiguration()")
    assert shoot.index("let lit = flash && SpaceRig.torch(true)") < shoot.index("captureHighResolutionFrame")
    answer = shoot.split("let answer: @Sendable (ARFrame?, Bool) -> Void = { got, full in")[1].split("let take:")[0]
    assert "if lit {\n                        SpaceRig.torch(false)" in answer and answer.index("SpaceRig.torch(false)") < answer.index("done(")
    assert "let flash = flashOn" in taken
    # ARKit's camera opens no capture session of its own.
    for word in ("AVCaptureSession", "AVCapturePhotoOutput", "AVCaptureVideoDataOutput", "startRunning"):
        assert word not in swift_code(parts["space"]), word
    # A hold records ARKit's frames at the rate it recorded AVFoundation's.
    hold = model.split("func startRecording(_ kept: @escaping @MainActor (UIImage) -> Void) {")[1].split("\n    }\n")[0]
    assert "space.startBurst(every: CameraModel.every) { [weak self] frame, stance in" in hold
    assert "static let every: Double = 1" in model


def test_the_card_in_the_room_keeps_the_2d_cards_rules():
    parts = ar_parts()
    card, scan = parts["card"], parts["scan"]
    # Always a question mark: a guess's words go through the 2D card's
    # own function. The one name with none is the member's own answer.
    face = card.split("struct CardFace: Equatable {")[1].split("\n}\n")[0]
    assert "said ? (name ?? \"\") : LiveCard.words(name)" in face
    assert "!said && catId != nil && met > 0 ? LiveCard.times(met) : nil" in face
    assert set(re.findall(r"(?:let|var) (\w+)[:=]? ", face.split("@MainActor")[0])) == {"catId", "name", "met", "cover", "said"}
    assert sum(text.count("said: true") for text in sources().values()) == 1 and scan.count("said: true") == 1
    celebrate = scan.split("private func celebrate(_ cat: Cat) async {")[1].split("\n    }\n")[0]
    assert "said: true" in celebrate
    art = card.split("enum CardArt {")[1].split("\nenum Billboard")[0]
    assert "let words = face?.words ?? LiveCard.words(nil)" in art
    assert art.count(".draw(\n") == 2 and "(words as NSString).draw(" in art and "(times as NSString).draw(" in art
    # No number on it for anyone, and none handed to it: no score, no
    # threshold, nothing of the ranking.
    running = swift_code(card)
    assert not re.search(r"(?i)score|similar|threshold|confiden|ranked|Guess\b|admin", running)
    made = scan.split("private var spaceFace: CardFace? {")[1].split("\n    }\n")[0]
    assert "let cat = guessed" in made and "admin" not in made and "score" not in made and "said" not in made
    assert "cover: cat.flatMap { $0.coverMedium ?? $0.cover }" in made
    # The same states: "unsure" is the same card, a cat's outline where
    # the photo will be.
    assert 'UIImage(systemName: "cat.fill"' in art
    assert "let size = LiveCard.about" in art and "width: LiveCard.side, height: LiveCard.side" in art
    # The same tap: the card in the room calls what the 2D card calls.
    assert "tap: { openLive() }" in parts["capture"] and scan.count("openLive()") == 5
    tapped = parts["main"].split("@objc private func tapped(_ sender: UITapGestureRecognizer) {")[1].split("\n    }\n")[0]
    assert "guard watching, anchored, let corners = card.corners() else { return }" in tapped
    assert tapped.rstrip().endswith("if around.contains(sender.location(in: view)) {\n            tap?()\n        }")
    # And VoiceOver's: the same words, the same action, the same name for
    # UI tests, from a stand-in that draws nothing and takes no touch.
    stand_in = scan.split("private var liveStandIn: some View {")[1].split("\n    }\n")[0]
    for must in (
        "Color.clear", ".allowsHitTesting(false)", ".accessibilityAddTraits(.isButton)",
        ".accessibilityLabel(LiveCard.spoken(cat?.name, guessed: cat != nil, met: met))",
        '.accessibilityHint("Say which cat it is")', ".accessibilityAction { openLive() }", '.accessibilityIdentifier("scan.live")',
    ):
        assert must in stand_in, must
    # It faces the camera, wherever the member walks; it is unlit, so the
    # sun and the dusk leave it readable.
    tick = card.split("func tick(_ passed: Double, eye: simd_float4x4) {")[1].split("\n    }\n")[0]
    assert "lift.orientation = Billboard.facing(from: at + over, to: from)" in tick
    facing = card.split("static func facing(from at: SIMD3<Float>, to eye: SIMD3<Float>) -> simd_quatf {")[1].split("\n    }\n")[0]
    assert "var side = simd_cross(SIMD3<Float>(0, 1, 0), front)" in facing and "let top = simd_cross(front, side)" in facing
    assert "return simd_quatf(simd_float3x3(columns: (side, top, front)))" in facing
    assert "UnlitMaterial(" in card
    for other in ("PhysicallyBasedMaterial(", "SimpleMaterial(", "CustomMaterial("):
        assert other not in card, other
    # Tasteful: a shadow under the cat, a gentle float, a scale in; none
    # of the motion with Reduce Motion.
    for must in ("static let grow: Double = 0.3", "static let bob: Float = 0.012", "static let bobEvery: Double = 2.6"):
        assert must in card, must
    assert "shade = ModelEntity(mesh: .generatePlane(width: 1, depth: 1, cornerRadius: 0.5), materials: [shadow])" in card
    assert "let still = UIAccessibility.isReduceMotionEnabled" in tick
    assert "if !still {\n            drift = SpaceCard.bob" in tick and "if !still {\n                spin =" in tick
    assert "grown = min(1, grown + step / SpaceCard.grow)" in tick
    # The brackets stay 2D, coloured as they were.
    assert parts["capture"].count("CatBrackets(") == 1
    assert "settled: cardShown && guessed != nil," in parts["capture"]


def test_with_no_place_for_the_cat_the_2d_card_stays_over_its_box():
    parts = ar_parts()
    rig, main = parts["rig"], parts["main"]
    # A place: a raycast against estimated planes from the middle of the
    # box, then feature points. No depth is read for either.
    place = rig.split("private func place(_ box: CGRect, in frame: ARFrame) -> SIMD3<Float>? {")[1].split("\n    }\n")[0]
    assert "let middle = CGPoint(x: box.midX, y: box.midY)" in place
    assert "frame.raycastQuery(from: middle, allowing: .estimatedPlane, alignment: .any)" in place
    assert place.index("session.raycast(query).first") < place.index("return points(in: box, of: frame)")
    points = rig.split("private func points(in box: CGRect, of frame: ARFrame) -> SIMD3<Float>? {")[1].split("\n    }\n")[0]
    assert "guard let cloud = frame.rawFeaturePoints else { return nil }" in points
    assert "guard found.count >= SpaceRig.fewest else { return nil }" in points and "return found[found.count / 2].at" in points
    saw = rig.split("private func saw(_ box: CGRect?) {")[1].split("\n    }\n")[0]
    # Only while tracking is normal, only at a believable distance, and
    # found afresh for another cat.
    assert "if case .normal = camera.trackingState {" in saw
    limited = swift_code(saw).split("if case .normal = camera.trackingState {")[1].split("var tall: Float = 0")[0]
    assert "if far >= Stance.nearest, far <= Stance.farthest {\n                    spot = found" in limited
    assert "} else {" in limited and limited.rstrip().endswith("spot = nil\n        }")
    assert "if let lastBox, !lastBox.intersects(box) {\n            spot = nil\n        }" in saw
    # The cat gone: nothing held of where it was, on the rig.
    assert "guard let box, let frame = current else {\n            spot = nil\n            lastBox = nil\n            sighted?(nil)" in saw
    # The card is in the room only with a place; and Scan draws the 2D
    # card whenever it is not, so something always shows.
    seen = main.split("private func saw(_ sight: Sight?) {")[1].split("\n    }\n")[0]
    assert "if let sight, let spot = sight.spot {" in seen
    assert seen.index("card.place(spot, tall: sight.tall)") < seen.index("anchored = true") < seen.index("card.leave()") < seen.index("anchored = false")
    capture = parts["capture"]
    assert "if cardShown && camera.anchored {" in capture and "} else if cardShown {\n" in capture
    # Any camera but ARKit's has no place for anything.
    unsee = parts["model"].split("private func unsee() {")[1].split("\n    }\n")[0]
    assert "anchored = false" in unsee
    sighted = parts["model"].split("private func sighted() {")[1].split("\n    }\n")[0]
    assert "guard on == .space, let space else { return }" in sighted
    # The cat's box on the screen comes from the frame's own transform,
    # for the brackets and the 2D card, as the preview layer gave it.
    assert "box.applying(frame.displayTransform(for: .portrait, viewportSize: size))" in saw
    assert "let result = camera.catRect" in parts["preview"]
    # Tracking is said in the trail, a few lines a start.
    assert "tracked?(SpaceRig.words(camera.trackingState))" in rig


def test_every_photo_knows_its_angle_around_the_cat_and_keeps_it_on_the_phone():
    # The owner, 2026-12-08: "we can also collect a lot of information,
    # such as the angle each photo was taken from".
    parts = ar_parts()
    angle, scan, model = parts["angle"], parts["scan"], parts["model"]
    # The maths, from where the camera is and where the cat is.
    stance = angle.split("static func of(eye: SIMD3<Float>, cat: SIMD3<Float>, world: String) -> Stance? {")[1].split("\n    }\n")[0]
    assert "let away = eye - cat" in stance and "let far = Double(simd_length(away))" in stance
    assert "let bearing = atan2(Double(away.x), Double(away.z)) * 180 / Double.pi" in stance
    assert "let elevation = asin(max(-1, min(1, Double(away.y) / far))) * 180 / Double.pi" in stance
    assert "guard far.isFinite, far >= nearest, far <= farthest else { return nil }" in stance
    # Azimuth: from the encounter's first photo, which is 0.
    of = angle.split("mutating func of(_ stance: Stance?) -> ShotAngle? {")[1].split("\n    }\n")[0]
    assert "guard let stance else { return nil }" in of
    assert "let zero = first[stance.world] ?? stance.bearing\n        first[stance.world] = zero" in of
    assert "let azimuth = (stance.bearing - zero).remainder(dividingBy: 360)" in of
    assert "distance: (stance.distance * 10).rounded() / 10," in of
    kept = angle.split("struct ShotAngle: Codable, Equatable, Sendable {")[1].split("static func words")[0]
    assert re.findall(r"let (\w+): (\w+)", kept) == [("azimuth", "Double"), ("elevation", "Double"), ("distance", "Double"), ("world", "String")]
    # Each way a photo is taken: the shutter, a hold, the camera itself.
    by_hand = scan.split("private func keep(_ image: UIImage, place: Fix?, at: Date) {")[1].split("\n    }\n")[0]
    # The encounter's zero is its first photo kept: an angle is said only
    # once the photo is past everything that can still drop it, and on
    # its way into the scan's photos (the reviewer, #261).
    assert "if let made {" in by_hand
    assert by_hand.index("if let made {") < by_hand.index("let angle = angles.of(stance)") < by_hand.index("shots.append(made.at(angle))")
    assert by_hand.count("angles.of(") == 1 and ".at(angle)" not in by_hand.split("if let made {")[0]
    assert "auto.noted(stance)" in by_hand
    hold = model.split("func startRecording(_ kept: @escaping @MainActor (UIImage) -> Void) {")[1].split("\n    }\n")[0]
    assert hold.index("self?.stood = stance") < hold.index("kept(image)")
    burst = parts["rig"].split("func startBurst(every: Double, _ kept: @escaping @Sendable (CGImage, Stance?) -> Void) {")[1].split("\n    }\n")[0]
    assert "kept(picture, self?.standing())" in burst
    auto = scan.split("private func keepAuto(_ shot: AutoShots.Shot) {")[1].split("\n    }\n")[0]
    dropped = "guard let made, stage == .camera, !alone, !composing, shots.count < ScanFlow.photoLimit else { return }"
    assert auto.index(dropped) < auto.index("let angle = angles.of(shot.stance)") < auto.index("shots.append(made.at(angle))")
    assert auto.count("angles.of(") == 1 and "return" not in auto.split("let angle = angles.of(shot.stance)")[1].split("shots.append(")[0]
    card = scan.split("private func shootAndReady() {")[1].split("\n    }\n")[0]
    assert card.index("let stance = camera.stood") < card.index("guard stage == .camera else { return }")
    assert card.index("guard stage == .camera else { return }") < card.index("let angle = angles.of(stance)") < card.index("shots.append(made.at(angle))")
    assert scan.count("angles.of(") == 3 and scan.count("shots.append(made.at(angle))") == 3
    # A tracking world's id is made at each start and never made twice:
    # a count began again at 1 with every launch, and a photo back from a
    # draft passed for one of a new world with another zero (the
    # reviewer, #261). The trail still counts starts, in numbers.
    run = parts["rig"].split("func run() -> String {")[1].split("\n    }\n")[0]
    assert "world = UUID().uuidString" in run and "world += 1" not in parts["space"]
    assert "private var first: [String: Double] = [:]" in angle
    assert "let world: String" in angle.split("struct Stance")[1].split("static let nearest")[0]
    # A draft of the build that counted them is still read: its number is
    # a world of its own, which no id made since can be.
    old = angle.split("extension ShotAngle {")[1].split("\n}\n")[0]
    assert "if let id = try? kept.decode(String.self, forKey: .world) {\n            world = id" in old
    assert 'let counted = try kept.decode(Int.self, forKey: .world)' in old and 'world = "before-\\(counted)"' in old
    assert "case azimuth, elevation, distance, world" in angle
    assert "@State private var angles = Angles()" in scan
    # A photo from the gallery has none, nor a drawn one.
    gallery = scan.split("static func fromGallery(_ data: Data) -> Chosen? {")[1].split("\n    }\n")[0]
    assert ".at(" not in gallery
    # With the photo in memory and in the draft; an older draft is read
    # as it was.
    outbox = sources()["Outbox.swift"]
    chosen = outbox.split("struct Chosen: Identifiable {")[1].split("\n}\n")[0]
    assert "var angle: ShotAngle? = nil" in chosen
    draft = outbox.split("struct DraftShot: Codable {")[1].split("\n    }\n")[0]
    assert "var angle: ShotAngle? = nil" in draft
    assert "DraftShot(id: $0.id, gallery: $0.gallery, capturedAt: $0.capturedAt, place: $0.place, angle: $0.angle)" in outbox
    assert "capturedAt: shot.capturedAt, place: shot.place, angle: shot.angle))" in outbox
    # Not sent yet: the queue's item and the API's bodies have no word of
    # it, until the server has somewhere to put it.
    item = outbox.split("struct Item: Codable {")[1].split("\n    }\n")[0]
    assert "angle" not in item and "ShotAngle" not in outbox.split("struct Chosen: Identifiable {")[0]
    for name in ("Backend.swift", "Uploads.swift", "ScanFlow.swift", "Models.swift"):
        running = swift_code(sources()[name])
        for word in ("ShotAngle", "Stance", "azimuth", "elevation", ".angle"):
            assert word not in running, (name, word)
    start = sources()["Backend.swift"].split("struct PhotoStart {")[1].split("\n}\n")[0]
    assert sorted(set(re.findall(r'body\["(\w+)"\]', start))) == ["accuracyM", "capturedAt", "lat", "lon"]
    # It is said in the trail, in degrees and metres.
    assert 'world.trail.mark("scan: took a photo\\(place == nil ? ", no place yet" : "")\\(ShotAngle.words(angle))")' in scan


def test_arkits_session_is_paused_when_scan_closes_or_the_app_leaves_the_screen():
    parts = ar_parts()
    model, settle, main, scan = parts["model"], parts["settle"], parts["main"], parts["scan"]
    # Scan closes, or its camera leaves the screen: `stop`, as ever.
    assert ".onDisappear {\n            world.places.stop()\n            stopLive()\n            camera.stop()\n        }" in scan
    stage = scan.split(".onChange(of: stage) { _, now in")[1].split("\n        }\n")[0]
    assert "if now == .camera {\n                camera.start()\n            } else {\n                camera.stop()" in stage
    stop = model.split("    func stop() {")[1].split("\n    }\n")[0]
    assert stop.index("wanted = false") < stop.index("settle()")
    assert "space?.stop()" in settle
    paused = main.split("    func stop() {")[1].split("\n    }\n")[0]
    assert paused.index("quiet()") < paused.index("running = false") < paused.index("rig.pause()")
    pause = parts["rig"].split("    func pause() {")[1].split("\n    }\n")[0]
    assert "watch(false)" in pause and "session.pause()" in pause
    assert parts["space"].count("session.pause()") == 1
    # The app leaves the screen: paused; back: run again, in a new world.
    assert "name: UIApplication.willResignActiveNotification" in model and "name: UIApplication.didBecomeActiveNotification" in model
    resigned = model.split("@objc private func resigned() {")[1].split("\n    }\n")[0]
    assert "away = true" in resigned and "settle()" in resigned
    returned = model.split("@objc private func returned() {")[1].split("\n    }\n")[0]
    assert "away = false" in returned and "settle()" in returned
    assert "if away {\n                // Off the screen: the session waits for the app.\n                space.stop()" in settle
    start = main.split("func start(trail: Trail?) {")[1].split("\n    }\n")[0]
    assert "if !running {\n            world = rig.run()" in start
    # The home's camera starts with the app, before there is a trail:
    # the start is said once, as soon as there is one.
    assert "if !announced, let trail = self.trail {\n            announced = true" in start
    use = model.split("func use(plain: Bool, trail: Trail) {")[1].split("\n    }\n")[0]
    assert "let first = self.trail == nil" in use and "guard self.plain != plain || first else { return }" in use
    # The home hides its camera under the tabs and the collection: it is
    # stopped, which pauses the session, and started when it is back.
    home = sources()["Home.swift"]
    off = home.split("private func cameraOff() {")[1].split("\n    }\n")[0]
    on = home.split("private func cameraOn() {")[1].split("\n    }\n")[0]
    assert "camera.stop()" in off and "camera.start()" in on
    # Another encounter on the home's camera has its own first photo.
    fresh = scan.split("private func fresh() {")[1].split("\n    }\n")[0]
    assert "angles = Angles()" in fresh and "catching = false" in fresh
    # The one time it is kept: behind "Which cat is it?", for the
    # answer's moment, looking at nothing, and not for long.
    assert "static let wait: Double = 30" in model
    assert "if want == .none, lingering, !away, let space, space.running {" in settle
    kept = settle.split("if want == .none, lingering, !away, let space, space.running {")[1].split("}")[0]
    assert "space.rest()" in kept
    quiet = main.split("private func quiet() {")[1].split("\n    }\n")[0]
    for must in ("rig.watch(false)", "rig.stopLive()", "rig.stopBurst()", "card.leave()"):
        assert must in quiet, must
    rest = main.split("    func rest() {")[1].split("\n    }\n")[0]
    assert "quiet()" in rest and "rig.pause()" not in rest
    update = parts["rig"].split("func session(_ session: ARSession, didUpdate frame: ARFrame) {")[1].split("\n    }\n")[0]
    assert "let due = watching &&" in update
    linger = model.split("    func linger() {")[1].split("\n    }\n")[0]
    assert "try? await Task.sleep(for: .seconds(CameraModel.wait))" in linger and "self?.letGo()" in linger
    let_go = model.split("    func letGo() {")[1].split("\n    }\n")[0]
    assert "lingering = false\n        later()" in let_go
    later = model.split("private func later() {")[1].split("\n    }\n")[0]
    assert "self?.settle()" in later
    # Asked for before each way into the question, and let go when the
    # question leaves the screen, answered or not.
    assert scan.count("camera.linger()\n        stage = .which") == 3
    frozen = scan.split("private var frozen: some View {")[1].split("\n    }\n")[0]
    assert ".onDisappear {" in frozen and "camera.letGo()" in frozen


def test_the_answers_moment_is_played_in_arkit_before_the_cat_met():
    parts = ar_parts()
    scan, card, main = parts["scan"], parts["card"], parts["main"]
    # After the answer and the photos' way out, before the cat met: the
    # moment changes nothing of what is sent or when.
    meet = scan.split("private func meet(_ cat: Cat) async {")[1].split("\n    }\n")[0]
    assert meet.index("await keepLive()") < meet.index("await commit {") < meet.index("guard ok else { return }")
    assert meet.index("guard ok else { return }") < meet.index("await celebrate(cat)") < meet.index("stage = .met")
    assert scan.count("celebrate(") == 2
    celebrate = scan.split("private func celebrate(_ cat: Cat) async {")[1].split("\n    }\n")[0]
    assert celebrate.index("guard camera.lingers else { return }") < celebrate.index("catching = true")
    assert celebrate.index("await camera.caught(face, photos: world.photos)") < celebrate.index("catching = false")
    for word in ("outbox", "commit", "send(", "keepFlow", "backend"):
        assert word not in celebrate, word
    # The sheet steps aside and ARKit's picture is behind it.
    assert "Binding(get: { stage == .which && caseDraft == nil && !catching }, set: { _ in })" in scan
    frozen = scan.split("private var frozen: some View {")[1].split("\n    }\n")[0]
    assert "if catching {" in frozen and "SpacePreview(camera: camera, catFrame: $catFrame, photos: world.photos, still: true)" in frozen
    # The card turns, with sparks, where the cat was if the camera still
    # sees that place, else in front of the camera; then it is gone.
    caught = main.split("func caught(_ face: CardFace, photos: Photos) async {")[1].split("\n    }\n")[0]
    assert "if !there {\n            card.stand(at: from + ahead * SpaceCard.ahead)" in caught
    assert "await card.caught(face, photos: photos)" in caught
    moment = card.split("func caught(_ face: CardFace, photos: Photos) async {")[1].split("\n    }\n")[0]
    assert "try? await Task.sleep(for: .seconds(SpaceCard.moment))" in moment
    assert "if !UIAccessibility.isReduceMotionEnabled {\n            burst()" in moment
    assert moment.index("caughtAt = clock") < moment.index("Task.sleep") < moment.index("caughtAt = nil")
    assert "static let moment: Double = 1.1" in card and "static let turns: Float = 2" in card
    burst = card.split("private func burst() {")[1].split("\n    }\n")[0]
    assert "var emitter = ParticleEmitterComponent()" in burst and "emitter.burst()" in burst
    assert "sparks.components.set(emitter)" in burst
    tick = card.split("func tick(_ passed: Double, eye: simd_float4x4) {")[1].split("\n    }\n")[0]
    assert "spin = SpaceCard.turns * 2 * Float.pi * Float(SpaceCard.eased(part))" in tick
    # A guess never writes over the answer's card.
    show = card.split("func show(_ face: CardFace?, photos: Photos) {")[1].split("\n    }\n")[0]
    assert "guard caughtAt == nil, face != self.face else { return }" in show
    # Not for a new cat, whose first-time screen is its own.
    new_cat = scan.split("private func newCat(_ proposal: ScanFlow.Proposal) async {")[1].split("\n    }\n")[0]
    assert "celebrate" not in new_cat


def test_the_trail_marks_arkit_in_kinds_and_numbers():
    parts = ar_parts()
    marks = re.findall(r"trail\??\.mark\((.*)\)\s*$", parts["space"], re.MULTILINE)
    assert sorted(marks) == sorted([
        '"ar: started, world \\(starts)"',
        '"ar: kept for the answer"',
        '"ar: paused, \\(looks) looks, \\(placed) placed, tracking changed \\(turns) times"',
        '"ar: no full still, the frame instead"',
        'there ? "ar: caught, where the cat was" : "ar: caught, in front of the camera"',
        '"ar: tracking \\(words)"',
        '"ar: failed"',
        '"ar: interrupted"',
        '"ar: back, world \\(starts)"',
    ])
    # What a line takes from the running app is a count, or one of a few
    # fixed words: never a place, a pose, a cat or a photo.
    for mark in marks:
        for taken in re.findall(r"\\\((.*?)\)", mark):
            assert taken in {"starts", "looks", "placed", "turns", "words"}, mark
    words = parts["rig"].split("static func words(_ state: ARCamera.TrackingState) -> String {")[1].split("\n    }\n")[0]
    assert sorted(re.findall(r'return "(.*)"', words)) == [
        "limited (excessive motion)", "limited (initializing)", "limited (insufficient features)",
        "limited (other)", "limited (relocalizing)", "normal", "not available",
    ]
    # The trail is eighty lines for the whole app: a few of them a start.
    tracking = parts["main"].split("private func tracking(_ words: String) {")[1].split("\n    }\n")[0]
    assert "if turns <= SpaceCamera.said {" in tracking and "static let said = 6" in parts["main"]
    # No other file of the camera's marks anything, and none prints.
    for name in ("ARCard.swift", "Angle.swift"):
        assert "trail" not in swift_code(sources()[name]) and "print(" not in sources()[name], name
    assert "print(" not in parts["space"] and "NSLog" not in parts["space"]
