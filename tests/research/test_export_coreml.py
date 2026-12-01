"""catreid.export_coreml: the self-test inputs the iPhone app rebuilds.

The app builds the same three arrays from the same formulas, with no image
file, and compares its model's vectors with the ones exported here. These
values are the contract between the two: a change to a formula here is a
change the Swift app must make too, or every phone refuses the model.
Needs numpy only, not torch or coremltools.
"""

import numpy as np
import pytest

from catreid import export_coreml as ex


@pytest.mark.parametrize("name", ex.PATTERNS)
def test_a_pattern_is_an_image_the_app_can_send(name):
    x = ex.pattern(name)
    assert x.shape == (1, 3, 224, 224)
    assert x.dtype == np.float32
    assert x.min() >= 0 and x.max() <= 1
    # Not flat: a flat input would test nothing.
    assert x.std() > 0.1


# (pattern, y, x) -> (r, g, b), as the Swift app must compute them.
KNOWN = [
    ("ramp", 0, 0, (0.0, 0.0, 0.0)),
    ("ramp", 0, 223, (1.0, 0.0, 0.5)),
    ("ramp", 223, 0, (0.0, 1.0, 0.5)),
    ("ramp", 223, 223, (1.0, 1.0, 1.0)),
    ("checker", 0, 0, (0.0, 1.0, 0.5)),
    ("checker", 0, 16, (1.0, 0.0, 0.5)),
    ("checker", 16, 16, (0.0, 1.0, 0.5)),
    ("checker", 15, 31, (1.0, 0.0, 0.5)),
    ("rings", 112, 112, (0.5, 1.0, (np.sin(1) + 1) / 2)),
    (
        "rings",
        0,
        0,
        (
            (np.sin(np.sqrt(2) * 112 / 6) + 1) / 2,
            (np.cos(np.sqrt(2) * 112 / 9) + 1) / 2,
            (np.sin(np.sqrt(2) * 112 / 13 + 1) + 1) / 2,
        ),
    ),
]


@pytest.mark.parametrize("name, y, x, rgb", KNOWN)
def test_known_pixels(name, y, x, rgb):
    got = ex.pattern(name)[0, :, y, x]
    assert got == pytest.approx(rgb, abs=1e-5)


def test_the_publisher_checks_the_same_order_and_size():
    # scripts/publish_model.py refuses a self-test in any other order, or
    # for an input of another size; it imports nothing from research/, so
    # the two are held equal here.
    import publish_model

    assert (
        ex.PATTERNS == publish_model.SELFTEST_PATTERNS == ("ramp", "checker", "rings")
    )
    assert ex.INPUT_SIZE == publish_model.INPUT_SIZE
    assert 0.9 < ex.SELFTEST_FLOOR < 1


def test_an_unknown_pattern_is_refused():
    with pytest.raises(ValueError, match="unknown pattern"):
        ex.pattern("noise")
