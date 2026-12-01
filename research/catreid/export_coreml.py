"""Export the recognition backbone for the iPhone (Core ML), and the numbers that check it.

The Swift app runs the model with Core ML, on the phone's Neural Engine where
it can: the browser's int8 ONNX file runs there on the CPU, at a fraction of
the speed, and would bring a library of its own (the owner, 2026-12-01: "making
it work fast, because it's the key").

Everything that makes the browser's file hard to get wrong is kept:

* The same model and wrapper (`catreid.export.BrowserModel`): normalisation
  and L2-normalisation inside, so the app passes RGB in [0, 1] and a dot
  product is a cosine similarity.
* The same input as the page: a [1, 3, 224, 224] float tensor named
  `image`, the centre square scaled to 224, channels first; the output is
  named `embedding`, as in the ONNX graph.

Two files, so the owner can choose with numbers: weights in 16-bit floats
(Core ML's own precision, 53.6 MB), and weights in 8 bits (linear, per
output channel, 27.1 MB). The owner chose the 8-bit one (2026-12-01): its
vectors agree with the original's at a cosine of 0.9994 at the least, so
it is the one `make model-publish` publishes for the app.

Core ML cannot run a model on Linux, so nothing here runs the converted
files. What is checked here, against the original PyTorch model:

* `simulated`: the same model with its weights rounded as each file rounds
  them, on the self-test inputs and on random ones. A file whose rounding
  changes the vectors shows it here.
* `selftest`: three inputs anyone can rebuild from a formula (`pattern`
  below, and the same formula in the app), with the original model's
  vector for each. The app runs them through the file it downloaded, the
  first time it loads it, and uses the model only if every cosine is at
  least `SELFTEST_FLOOR`. That is the check of the real file, on the real
  phone, every time a new version arrives.

    PYTHONPATH=research python -m catreid.export_coreml --out research/runs/coreml

Writes `megadescriptor-t-224-fp16.mlpackage`, `megadescriptor-t-224-w8.mlpackage`,
`selftest.json` and `coreml-report.json`. Nothing here is committed: model
files never are (CLAUDE.md, "Do not").
"""

import argparse
import json
import logging
import shutil
from pathlib import Path

import numpy as np

logger = logging.getLogger(__name__)

INPUT_SIZE = 224
# The app refuses a file whose self-test vectors fall below this. The
# browser's int8 file agrees with PyTorch at 0.986 on average (CLAUDE.md,
# "Same pipeline on both sides"): a Core ML file should do at least as well.
SELFTEST_FLOOR = 0.98
PATTERNS = ("ramp", "checker", "rings")


def pattern(name, size=INPUT_SIZE):
    """A [1, 3, size, size] input in [0, 1] from a formula alone.

    The Swift app builds the same arrays from the same formulas, so its
    self-test needs no image file: no photo is ever committed or shipped.
    """
    y, x = np.mgrid[0:size, 0:size].astype(np.float32)
    if name == "ramp":
        channels = [x / (size - 1), y / (size - 1), (x + y) / (2 * (size - 1))]
    elif name == "checker":
        cell = ((x // 16 + y // 16) % 2).astype(np.float32)
        channels = [cell, 1 - cell, np.full_like(cell, 0.5)]
    elif name == "rings":
        r = np.sqrt((x - size / 2) ** 2 + (y - size / 2) ** 2)
        channels = [
            (np.sin(r / 6) + 1) / 2,
            (np.cos(r / 9) + 1) / 2,
            (np.sin(r / 13 + 1) + 1) / 2,
        ]
    else:
        raise ValueError(f"unknown pattern {name!r}")
    return np.stack(channels)[None].astype(np.float32)


def embed(model, inputs):
    import torch

    with torch.inference_mode():
        return np.stack([model(torch.from_numpy(x))[0].numpy() for x in inputs]).astype(
            np.float32
        )


def rounded(model, how):
    """A copy of the model with its weights rounded as a Core ML file stores them.

    "fp16": every weight to a 16-bit float and back. "w8": every weight of a
    linear or convolution layer to 8 bits, symmetric, one scale per output
    channel (coremltools' linear_quantize_weights), and back; the rest to 16
    bits. Activations stay 32-bit here, so this measures the weights alone.
    """
    import copy

    import torch
    from torch import nn

    copied = copy.deepcopy(model)
    with torch.no_grad():
        for module in copied.modules():
            for name, param in list(module.named_parameters(recurse=False)):
                data = param.data
                if (
                    how == "w8"
                    and name == "weight"
                    and isinstance(module, nn.Linear | nn.Conv2d)
                ):
                    flat = data.reshape(data.shape[0], -1)
                    scale = flat.abs().amax(dim=1).clamp_min(1e-12) / 127
                    q = torch.round(flat / scale[:, None]).clamp(-127, 127)
                    param.data = (q * scale[:, None]).reshape(data.shape)
                else:
                    param.data = data.half().float()
    return copied.eval()


def patch_int_cast():
    """Teach coremltools 9 the `int` that newer PyTorch traces of Swin hold.

    A traced Swin turns a few shapes into Python ints from one-element
    tensors (window padding). coremltools 9, tested against PyTorch 2.7,
    reads such a value with `int(array)` and fails on PyTorch 2.14 with
    "only 0-dimensional arrays can be converted to Python scalars"
    (2026-12-01). The value is one number either way; this reads it so.
    torch.export, the converter's other road, fails earlier here.
    """
    from coremltools.converters.mil import Builder as mb
    from coremltools.converters.mil.frontend.torch.ops import _get_inputs
    from coremltools.converters.mil.frontend.torch.torch_op_registry import (
        register_torch_op,
    )

    @register_torch_op(torch_alias=["int"], override=True)
    def _int(context, node):
        x = _get_inputs(context, node, expected=1)[0]
        if x.val is not None:
            context.add(
                mb.const(
                    val=np.int32(int(np.asarray(x.val).reshape(-1)[0])), name=node.name
                )
            )
        else:
            context.add(mb.cast(x=x, dtype="int32", name=node.name))


def convert(model, out_dir, variant):
    """The two .mlpackage files. Needs coremltools; runs on Linux."""
    import coremltools as ct
    import torch

    patch_int_cast()
    traced = torch.jit.trace(model, torch.rand(1, 3, INPUT_SIZE, INPUT_SIZE))
    fp16 = ct.convert(
        traced,
        inputs=[
            ct.TensorType(
                name="image", shape=(1, 3, INPUT_SIZE, INPUT_SIZE), dtype=np.float32
            )
        ],
        outputs=[ct.TensorType(name="embedding", dtype=np.float32)],
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT16,
        minimum_deployment_target=ct.target.iOS18,
    )
    fp16.short_description = (
        f"MegaDescriptor-{variant}, zero-shot, for the BGU Cats app"
    )
    fp16.license = "CC BY-NC 4.0 (BVRA/MegaDescriptor)"
    w8 = ct.optimize.coreml.linear_quantize_weights(
        fp16,
        config=ct.optimize.coreml.OptimizationConfig(
            global_config=ct.optimize.coreml.OpLinearQuantizerConfig(
                mode="linear_symmetric", granularity="per_channel"
            )
        ),
    )
    files = {}
    for name, mlmodel in (("fp16", fp16), ("w8", w8)):
        path = out_dir / f"megadescriptor-{variant.lower()}-{name}.mlpackage"
        if path.exists():
            shutil.rmtree(path)
        mlmodel.save(str(path))
        files[name] = path
    return files


def size_mb(path):
    return round(
        sum(f.stat().st_size for f in Path(path).rglob("*") if f.is_file()) / 2**20, 1
    )


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--out", default="research/runs/coreml")
    parser.add_argument("--variant", default="T-224")
    parser.add_argument("--random-inputs", type=int, default=16)
    parser.add_argument(
        "--no-convert", action="store_true", help="the checks only, no coremltools"
    )
    args = parser.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")

    from catreid.export import BrowserModel

    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    model, _ = BrowserModel.build(args.variant)

    tests = [pattern(name) for name in PATTERNS]
    rng = np.random.default_rng(0)
    random = [
        rng.random((1, 3, INPUT_SIZE, INPUT_SIZE), dtype=np.float32)
        for _ in range(args.random_inputs)
    ]
    reference = embed(model, tests + random)

    report = {
        "model": args.variant,
        "selftest_floor": SELFTEST_FLOOR,
        "files": {},
        "simulated": {},
    }
    for how in ("fp16", "w8"):
        got = embed(rounded(model, how), tests + random)
        cos = (got * reference).sum(axis=1)
        report["simulated"][how] = {
            "selftest_min_cosine": round(float(cos[: len(tests)].min()), 5),
            "random_mean_cosine": round(float(cos[len(tests) :].mean()), 5),
            "random_min_cosine": round(float(cos[len(tests) :].min()), 5),
        }
        logger.info("%s, simulated: %s", how, report["simulated"][how])

    selftest = {
        "inputSize": INPUT_SIZE,
        "floor": SELFTEST_FLOOR,
        "patterns": [
            {"name": name, "embedding": [round(float(v), 6) for v in reference[i]]}
            for i, name in enumerate(PATTERNS)
        ],
    }
    (out_dir / "selftest.json").write_text(json.dumps(selftest))

    if not args.no_convert:
        for name, path in convert(model, out_dir, args.variant).items():
            report["files"][name] = {"file": path.name, "mb": size_mb(path)}
            logger.info("wrote %s (%.1f MB)", path.name, report["files"][name]["mb"])

    (out_dir / "coreml-report.json").write_text(json.dumps(report, indent=2))
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
