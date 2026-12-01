"""scripts/publish_model.py: what the browser and the iPhone download.

No AWS and no model: a few bytes stand in for the ONNX file, a folder of
the package's shape for the Core ML one, and the runtime is not fetched.
"""

import hashlib
import json
import subprocess

import pytest

import publish_model

PACKAGE_FILES = {
    "Manifest.json": b'{"itemInfoEntries": {}}',
    "Data/com.apple.CoreML/model.mlmodel": b"program",
    "Data/com.apple.CoreML/weights/weight.bin": b"\x01\x02\x03" * 100,
}


def unit(n, i):
    vector = [0.0] * n
    vector[i] = 1.0
    return vector


def selftest(**changes):
    test = {
        "inputSize": 224,
        "floor": 0.98,
        "patterns": [
            {"name": name, "embedding": unit(8, i)}
            for i, name in enumerate(("ramp", "checker", "rings"))
        ],
    }
    test.update(changes)
    return test


@pytest.fixture
def built(tmp_path, monkeypatch):
    """A fake ONNX file and a fake Core ML package with its self-test."""
    runtime = tmp_path / "runtime"
    runtime.mkdir()
    for name in publish_model.ORT_FILES:
        (runtime / name).write_bytes(name.encode())
    monkeypatch.setattr(
        publish_model,
        "fetch_runtime",
        lambda: {name: runtime / name for name in publish_model.ORT_FILES},
    )
    onnx = tmp_path / "browser" / "model.onnx"
    onnx.parent.mkdir()
    onnx.write_bytes(b"onnx graph")
    package = tmp_path / "coreml" / "megadescriptor-t-224-w8.mlpackage"
    for path, data in PACKAGE_FILES.items():
        (package / path).parent.mkdir(parents=True, exist_ok=True)
        (package / path).write_bytes(data)
    (package.parent / "selftest.json").write_text(json.dumps(selftest()))
    return onnx, package


def publish(*args):
    publish_model.main([str(a) for a in args])


def manifest_at(out):
    return json.loads((out / "model" / "manifest.json").read_text())


def test_both_models_land_with_one_manifest(built, tmp_path):
    onnx, package = built
    out = tmp_path / "site"
    publish("--model", onnx, "--coreml", package, "--out", out)
    manifest = manifest_at(out)

    # The browser's part is the top level, as web/recognition.js reads it.
    assert manifest["file"] == f"/model/{manifest['version']}/model.onnx"
    assert manifest["thresholds"] is None
    coreml = manifest["coreml"]
    assert coreml["version"].startswith("mega-t224-w8-coreml-")
    assert coreml["version"] != manifest["version"]
    assert coreml["input"] == "image" and coreml["output"] == "embedding"
    assert coreml["inputSize"] == 224 and coreml["dimensions"] == 8
    assert coreml["thresholds"] is None
    assert "CC BY-NC" in coreml["license"]

    # Every file the manifest lists is where it says, with its size and hash.
    folder = out / coreml["package"].lstrip("/")
    assert sorted(f["path"] for f in coreml["files"]) == sorted(PACKAGE_FILES)
    for entry in coreml["files"]:
        data = (folder / entry["path"]).read_bytes()
        assert data == PACKAGE_FILES[entry["path"]]
        assert entry["bytes"] == len(data)
        assert entry["sha256"] == hashlib.sha256(data).hexdigest()
    assert coreml["bytes"] == sum(len(d) for d in PACKAGE_FILES.values())
    assert json.loads((out / coreml["selftest"].lstrip("/")).read_text()) == selftest()


def test_the_iphone_model_alone_keeps_the_browser_one(built, tmp_path):
    onnx, package = built
    out = tmp_path / "site"
    publish("--model", onnx, "--out", out)
    before = manifest_at(out)
    assert "coreml" not in before

    publish("--coreml", package, "--out", out)
    after = manifest_at(out)
    # Not one field of the browser's part changes, its date included: a
    # browser never downloads its model again for the iPhone's sake.
    assert {k: v for k, v in after.items() if k != "coreml"} == before
    assert after["coreml"]["version"].startswith("mega-t224-w8-coreml-")


def test_the_browser_model_alone_keeps_the_iphone_one(built, tmp_path):
    onnx, package = built
    out = tmp_path / "site"
    publish("--model", onnx, "--coreml", package, "--out", out)
    coreml = manifest_at(out)["coreml"]

    onnx.write_bytes(b"another onnx graph")
    publish("--model", onnx, "--out", out)
    after = manifest_at(out)
    assert after["coreml"] == coreml
    assert after["sha256"] == hashlib.sha256(b"another onnx graph").hexdigest()


def test_no_manifest_without_the_browser_model(built, tmp_path):
    _, package = built
    with pytest.raises(SystemExit, match="no browser model"):
        publish("--coreml", package, "--out", tmp_path / "site")
    assert not (tmp_path / "site" / "model" / "manifest.json").exists()


def test_nothing_to_publish_is_said(tmp_path):
    with pytest.raises(SystemExit, match="nothing to publish"):
        publish("--out", tmp_path / "site")


def test_the_version_is_its_files(built):
    _, package = built
    test = package.parent / "selftest.json"
    first = publish_model.build_coreml(package, test)[1]["version"]
    assert publish_model.build_coreml(package, test)[1]["version"] == first

    (package / "Data/com.apple.CoreML/weights/weight.bin").write_bytes(b"other weights")
    second = publish_model.build_coreml(package, test)[1]["version"]
    assert second != first

    other = selftest()
    other["floor"] = 0.97
    test.write_text(json.dumps(other))
    assert publish_model.build_coreml(package, test)[1]["version"] not in (
        first,
        second,
    )


def test_hidden_files_are_not_published(built):
    _, package = built
    (package / ".DS_Store").write_bytes(b"finder")
    files, part = publish_model.build_coreml(package, package.parent / "selftest.json")
    assert not any(".DS_Store" in key for key in files)
    assert ".DS_Store" not in [f["path"] for f in part["files"]]


def test_a_folder_that_is_not_a_package_is_refused(built, tmp_path):
    _, package = built
    (package / "Manifest.json").unlink()
    with pytest.raises(SystemExit, match="not a Core ML package"):
        publish_model.build_coreml(package, package.parent / "selftest.json")


@pytest.mark.parametrize(
    "changes, words",
    [
        ({"inputSize": 256}, "inputSize"),
        (
            {
                "patterns": [
                    {"name": n, "embedding": unit(8, 0)}
                    for n in ("rings", "ramp", "checker")
                ]
            },
            "patterns",
        ),
        ({"floor": 1.0}, "floor"),
        (
            {
                "patterns": [
                    {"name": "ramp", "embedding": unit(8, 0)},
                    {"name": "checker", "embedding": unit(4, 0)},
                    {"name": "rings", "embedding": unit(8, 1)},
                ]
            },
            "differ in length",
        ),
        (
            {
                "patterns": [
                    {"name": "ramp", "embedding": [0.5] * 8},
                    {"name": "checker", "embedding": unit(8, 0)},
                    {"name": "rings", "embedding": unit(8, 1)},
                ]
            },
            "not 1",
        ),
        ({"patterns": "none"}, "not a self-test file"),
    ],
)
def test_a_wrong_selftest_is_refused(built, changes, words):
    _, package = built
    test = package.parent / "selftest.json"
    test.write_text(json.dumps(selftest(**changes)))
    with pytest.raises(SystemExit, match=words):
        publish_model.build_coreml(package, test)


class FakeAws:
    """Records each aws call; answers the manifest read as S3 would."""

    def __init__(self, published=None, error=None):
        self.calls = []
        self.published = published
        self.error = error

    def __call__(self, cmd, **kwargs):
        self.calls.append((cmd, kwargs))
        if cmd[:3] == ["aws", "s3", "cp"] and cmd[3].endswith("/model/manifest.json"):
            if self.error:
                return subprocess.CompletedProcess(cmd, 1, b"", self.error.encode())
            if self.published is None:
                message = b"fatal error: An error occurred (404) when calling the HeadObject operation: Not Found"
                return subprocess.CompletedProcess(cmd, 1, b"", message)
            return subprocess.CompletedProcess(
                cmd, 0, json.dumps(self.published).encode(), b""
            )
        return subprocess.CompletedProcess(cmd, 0, b"", b"")


def test_s3_reads_the_manifest_first_and_writes_it_last(built, monkeypatch):
    _, package = built
    aws = FakeAws(published={"version": "mega-t224-int8-000000000000", "file": "/x"})
    monkeypatch.setattr(subprocess, "run", aws)
    publish("--coreml", package, "--bucket", "bucket")

    commands = [cmd for cmd, _ in aws.calls]
    assert commands[0][3] == "s3://bucket/model/manifest.json"  # read
    assert commands[-1][4] == "s3://bucket/model/manifest.json"  # written last
    written = json.loads(aws.calls[-1][1]["input"])
    assert written["version"] == "mega-t224-int8-000000000000"
    uploads = {cmd[4]: cmd[cmd.index("--content-type") + 1] for cmd in commands[1:-1]}
    version = written["coreml"]["version"]
    assert uploads == {
        f"s3://bucket/model/{version}/model.mlpackage/Manifest.json": "application/json",
        f"s3://bucket/model/{version}/model.mlpackage/Data/com.apple.CoreML/model.mlmodel": "application/octet-stream",
        f"s3://bucket/model/{version}/model.mlpackage/Data/com.apple.CoreML/weights/weight.bin": "application/octet-stream",
        f"s3://bucket/model/{version}/selftest.json": "application/json",
    }


def test_s3_with_nothing_published_takes_both(built, monkeypatch):
    onnx, package = built
    aws = FakeAws(published=None)
    monkeypatch.setattr(subprocess, "run", aws)
    publish("--model", onnx, "--coreml", package, "--bucket", "bucket")
    written = json.loads(aws.calls[-1][1]["input"])
    assert written["version"].startswith("mega-t224-int8-")
    assert written["coreml"]["version"].startswith("mega-t224-w8-coreml-")


def test_s3_that_cannot_be_read_stops_before_any_upload(built, monkeypatch):
    _, package = built
    aws = FakeAws(
        error="An error occurred (AccessDenied) when calling the GetObject operation"
    )
    monkeypatch.setattr(subprocess, "run", aws)
    with pytest.raises(SystemExit, match="AccessDenied"):
        publish("--coreml", package, "--bucket", "bucket")
    assert len(aws.calls) == 1
