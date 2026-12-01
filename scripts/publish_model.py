"""Publish the recognition model to the admin app, where the browser and the iPhone run it.

    python scripts/publish_model.py \
        --model research/runs/browser/megadescriptor-t-224-int8.onnx \
        --coreml research/runs/coreml/megadescriptor-t-224-w8.mlpackage \
        --bucket bgucats-admin-web-<account>

Either file may be left out: the one given is published, and the manifest
keeps the other as it was published before, so a phone or a browser never
downloads a model again because the other one changed.

The models are built in research/ (`catreid.export`, `catreid.export_coreml`),
never committed, so Terraform cannot own these objects: a fresh checkout
without the files would plan to delete them. They live next to the
Terraform-managed app files in the web bucket, under a prefix nothing in
Terraform touches:

    model/{version}/model.onnx            the int8 graph, for the browser
    model/{version}/ort.wasm.min.js       ONNX Runtime Web, self-hosted
    model/{version}/ort-wasm-simd.wasm    ... its WebAssembly (SIMD)
    model/{version}/ort-wasm.wasm         ... and the non-SIMD fallback
    model/{coreml}/model.mlpackage/...    the same model for the iPhone app
                                          (Core ML, 8-bit weights), file by file
    model/{coreml}/selftest.json          what the app checks it with
    model/manifest.json                   which versions the apps load

A version is content-addressed (a hash of its files), so a path never
changes meaning and the service worker may cache it forever. The browser's
version is the manifest's top level, as web/recognition.js has always read
it; the iPhone's is its `coreml` part, a version of its own: its vectors
differ a little from the browser's, and shared vectors are kept per version,
never mixed (CLAUDE.md, "Same pipeline on both sides"). The manifest is
written last — the same "payload first, then the pointer to it" order as
the ingest path — so no app can be pointed at a half-uploaded version.

The package is a folder, and a phone has no unzip of its own, so it is
published file by file with each file's size and SHA-256; the app
downloads them into a folder of the same shape and compiles it. Before it
uses the model it runs the self-test: three inputs built from a formula,
and the original model's vector for each (`catreid.export_coreml`).

ONNX Runtime Web comes from the npm registry, pinned and checked against
the registry's sha512, rather than from a CDN at runtime: the admin page
holds sign-in tokens, and a script loaded from someone else's server could
read them.

--out writes the same tree to a local folder instead of S3, for testing.
Nothing here imports research/ or src/.
"""

import argparse
import base64
import hashlib
import io
import json
import math
import mimetypes
import shutil
import subprocess
import tarfile
import urllib.request
from datetime import UTC, datetime
from pathlib import Path

ORT_VERSION = "1.17.3"  # web/recognition.js is written against this API
ORT_TARBALL = (
    f"https://registry.npmjs.org/onnxruntime-web/-/onnxruntime-web-{ORT_VERSION}.tgz"
)
ORT_SHA512 = (
    "MSDrNUWgc1biP0YzY488OJ9n/jTMS9EXysgm9Aw4CUj2A836ALbO2J1sgzguWJeVUHTlM6p7"
    "tRzo8IGAgaXWKw=="
)
ORT_FILES = ("ort.wasm.min.js", "ort-wasm-simd.wasm", "ort-wasm.wasm")

MODEL_NAME = "MegaDescriptor-T-224, int8, zero-shot"
VERSION_PREFIX = "mega-t224-int8"
INPUT_SIZE = 224

COREML_NAME = "MegaDescriptor-T-224, 8-bit weights, zero-shot"
COREML_PREFIX = "mega-t224-w8-coreml"
# The self-test inputs, in the order catreid.export_coreml writes them. The
# Swift app builds them from the same formulas.
SELFTEST_PATTERNS = ("ramp", "checker", "rings")
# MegaDescriptor's licence: non-commercial, with credit (the app's App info
# gives it). If the app ever earns money the model must change.
LICENSE = "CC BY-NC 4.0, BVRA/MegaDescriptor"

CONTENT_TYPES = {
    ".onnx": "application/octet-stream",
    ".mlmodel": "application/octet-stream",
    ".bin": "application/octet-stream",
    ".wasm": "application/wasm",
    ".js": "text/javascript; charset=utf-8",
    ".json": "application/json",
}

CACHE = Path(__file__).resolve().parent.parent / "research" / ".cache"


def fetch_runtime():
    """The three runtime files, from a verified npm tarball (cached)."""
    folder = CACHE / f"onnxruntime-web-{ORT_VERSION}"
    if all((folder / name).exists() for name in ORT_FILES):
        return {name: folder / name for name in ORT_FILES}
    with urllib.request.urlopen(ORT_TARBALL) as response:
        data = response.read()
    digest = base64.b64encode(hashlib.sha512(data).digest()).decode()
    if digest != ORT_SHA512:
        raise SystemExit(f"onnxruntime-web {ORT_VERSION}: tarball sha512 mismatch")
    folder.mkdir(parents=True, exist_ok=True)
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as tar:
        for name in ORT_FILES:
            member = tar.extractfile(f"package/dist/{name}")
            (folder / name).write_bytes(member.read())
    return {name: folder / name for name in ORT_FILES}


def now():
    return datetime.now(UTC).isoformat(timespec="seconds")


def build(model_path):
    """The browser's model: {published key: local path}, and its manifest."""
    data = model_path.read_bytes()
    sha256 = hashlib.sha256(data).hexdigest()
    version = f"{VERSION_PREFIX}-{sha256[:12]}"
    files = {f"model/{version}/model.onnx": model_path}
    for name, path in fetch_runtime().items():
        files[f"model/{version}/{name}"] = path
    manifest = {
        "version": version,
        "model": MODEL_NAME,
        "inputSize": INPUT_SIZE,
        "file": f"/model/{version}/model.onnx",
        "bytes": len(data),
        "sha256": sha256,
        "runtime": {
            "name": "onnxruntime-web",
            "version": ORT_VERSION,
            "script": f"/model/{version}/ort.wasm.min.js",
            "wasmPath": f"/model/{version}/",
        },
        # Deliberately no thresholds. The only calibration this model has
        # is on polar bears; on BGU cats the scores of right guesses, wrong
        # guesses and never-seen cats overlap. Until the labeling tool has
        # measured enough sessions, the app ranks and never decides.
        "thresholds": None,
        "publishedAt": now(),
    }
    return files, manifest


def check_selftest(path):
    """The self-test file, refused unless it is what the app expects.

    Three patterns in the order the app builds them, one unit vector each,
    all of one length, and a floor: a wrong or half-written file would
    make every phone refuse the model, or worse, pass it.
    """
    try:
        test = json.loads(path.read_text())
        names = tuple(p["name"] for p in test["patterns"])
        vectors = [p["embedding"] for p in test["patterns"]]
        floor = test["floor"]
        size = test["inputSize"]
    except (OSError, ValueError, KeyError, TypeError) as e:
        raise SystemExit(f"{path}: not a self-test file ({e})") from e
    if size != INPUT_SIZE:
        raise SystemExit(f"{path}: inputSize {size}, the app sends {INPUT_SIZE}")
    if names != SELFTEST_PATTERNS:
        raise SystemExit(
            f"{path}: patterns {names}, the app builds {SELFTEST_PATTERNS}"
        )
    if not 0 < floor < 1:
        raise SystemExit(f"{path}: floor {floor} is not a cosine below 1")
    if len({len(v) for v in vectors}) != 1 or not vectors[0]:
        raise SystemExit(f"{path}: the vectors differ in length")
    for name, vector in zip(names, vectors, strict=True):
        norm = math.sqrt(sum(float(v) ** 2 for v in vector))
        if abs(norm - 1) > 1e-3:
            raise SystemExit(f"{path}: the {name} vector has length {norm:.4f}, not 1")
    return len(vectors[0])


def build_coreml(package, selftest):
    """The iPhone's model: {published key: local path}, and its manifest part."""
    if not (package / "Manifest.json").is_file():
        raise SystemExit(f"{package}: not a Core ML package (no Manifest.json)")
    dimensions = check_selftest(selftest)
    found = sorted(
        p for p in package.rglob("*") if p.is_file() and not p.name.startswith(".")
    )
    entries = []
    for path in found:
        data = path.read_bytes()
        entries.append(
            {
                "path": path.relative_to(package).as_posix(),
                "bytes": len(data),
                "sha256": hashlib.sha256(data).hexdigest(),
            }
        )
    if not any(e["path"].endswith(".mlmodel") for e in entries):
        raise SystemExit(f"{package}: not a Core ML package (no .mlmodel)")
    test_sha = hashlib.sha256(selftest.read_bytes()).hexdigest()
    # One hash over every file the version holds: a new weight file or a
    # new self-test is a new version, never a changed one.
    listing = "".join(f"{e['path']} {e['sha256']}\n" for e in entries)
    listing += f"selftest.json {test_sha}\n"
    version = f"{COREML_PREFIX}-{hashlib.sha256(listing.encode()).hexdigest()[:12]}"
    files = {
        f"model/{version}/model.mlpackage/{e['path']}": package / e["path"]
        for e in entries
    }
    files[f"model/{version}/selftest.json"] = selftest
    part = {
        "version": version,
        "model": COREML_NAME,
        "inputSize": INPUT_SIZE,
        "input": "image",
        "output": "embedding",
        "dimensions": dimensions,
        "package": f"/model/{version}/model.mlpackage/",
        "files": entries,
        "bytes": sum(e["bytes"] for e in entries),
        "selftest": f"/model/{version}/selftest.json",
        "license": LICENSE,
        # Ranks only, as the browser's: see "thresholds" there.
        "thresholds": None,
        "publishedAt": now(),
    }
    return files, part


def merged(current, web=None, coreml=None):
    """The manifest to write: what was published, with what is new in place.

    The browser's part is the top level and the iPhone's is `coreml`; each
    publish replaces only its own. web/recognition.js reads the top level,
    so a manifest without the browser's model is refused rather than
    written.
    """
    manifest = dict(current or {})
    if web:
        kept = manifest.get("coreml")
        manifest = dict(web)
        if kept:
            manifest["coreml"] = kept
    if coreml:
        manifest["coreml"] = coreml
    if "version" not in manifest:
        raise SystemExit(
            "no browser model is published here yet: publish it too "
            "(make model-export, then make model-publish)"
        )
    return manifest


def content_type(key):
    return CONTENT_TYPES.get(Path(key).suffix) or mimetypes.guess_type(key)[0]


def read_local(out):
    path = out / "model" / "manifest.json"
    return json.loads(path.read_text()) if path.exists() else None


def read_s3(bucket):
    """The published manifest, or None where nothing was ever published."""
    done = subprocess.run(
        ["aws", "s3", "cp", f"s3://{bucket}/model/manifest.json", "-", "--only-show-errors"],
        capture_output=True,
        check=False,
    )  # fmt: skip
    if done.returncode == 0:
        return json.loads(done.stdout)
    error = done.stderr.decode(errors="replace")
    if "404" in error or "Not Found" in error or "NoSuchKey" in error:
        return None
    raise SystemExit(f"could not read the published manifest: {error.strip()}")


def publish_local(files, manifest, out):
    for key, path in files.items():
        target = out / key
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(path, target)
    (out / "model" / "manifest.json").write_text(json.dumps(manifest, indent=2))


def publish_s3(files, manifest, bucket):
    for key, path in files.items():
        subprocess.run(
            [
                "aws", "s3", "cp", str(path), f"s3://{bucket}/{key}",
                "--content-type", content_type(key), "--only-show-errors",
            ],
            check=True,
        )  # fmt: skip
    subprocess.run(
        [
            "aws", "s3", "cp", "-", f"s3://{bucket}/model/manifest.json",
            "--content-type", CONTENT_TYPES[".json"], "--only-show-errors",
        ],
        input=json.dumps(manifest, indent=2).encode(),
        check=True,
    )  # fmt: skip


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--model", type=Path, help="the browser's ONNX file")
    parser.add_argument("--coreml", type=Path, help="the iPhone's .mlpackage folder")
    parser.add_argument(
        "--selftest", type=Path, help="its self-test (default: selftest.json beside it)"
    )
    target = parser.add_mutually_exclusive_group(required=True)
    target.add_argument("--bucket", help="the admin web bucket")
    target.add_argument("--out", type=Path, help="a local folder instead of S3")
    args = parser.parse_args(argv)

    if not args.model and not args.coreml:
        raise SystemExit(
            "nothing to publish — build a model first: make model-export "
            "(the browser's) or make model-export-coreml (the iPhone's)"
        )
    files, web, coreml = {}, None, None
    if args.model:
        if not args.model.exists():
            raise SystemExit(
                f"{args.model} not found — build it first: make model-export "
                "(see docs/deploy.md)"
            )
        more, web = build(args.model)
        files.update(more)
    if args.coreml:
        selftest = args.selftest or args.coreml.parent / "selftest.json"
        if not args.coreml.is_dir() or not selftest.exists():
            raise SystemExit(
                f"{args.coreml} or {selftest} not found — build them first: "
                "make model-export-coreml (see docs/deploy.md)"
            )
        more, coreml = build_coreml(args.coreml, selftest)
        files.update(more)

    current = read_local(args.out) if args.out else read_s3(args.bucket)
    manifest = merged(current, web, coreml)
    if args.out:
        publish_local(files, manifest, args.out)
    else:
        publish_s3(files, manifest, args.bucket)
    print(json.dumps(manifest, indent=2))
    if web:
        total = sum(
            p.stat().st_size
            for k, p in files.items()
            if k.startswith(f"model/{web['version']}/") and "ort-wasm.wasm" not in k
        )
        print(f"a browser downloads about {total / 2**20:.1f} MB, once per version")
    if coreml:
        print(
            f"an iPhone downloads about {coreml['bytes'] / 2**20:.1f} MB, once per version"
        )


if __name__ == "__main__":
    main()
