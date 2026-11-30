"""What the Macs walk, for .github/workflows/ios.yml.

The screen tests of the Swift app (native/swift/BGUCatsUITests/
ScreensUITests.swift) ran one after another on one Mac: 67 minutes on
2026-11-30, and every change to the iPhone app waited that long for its
review. Each test starts the app from nothing and needs nothing from
another, so three Macs walk a third of them each, at the same time.

    python3 scripts/ios_walk.py changes < files
        "true" if a changed file is one the Macs build from, "false" if
        every change is words (a README): those are not walked.
    python3 scripts/ios_walk.py share PART PARTS
        PART's tests (1 to PARTS), one "-only-testing:" argument a line,
        dealt round in name order so the twins of a walk (in light, in
        dark) go to different Macs.

Nothing here runs a Mac: tests/native holds both to the workflow.
"""

import re
import sys
from fnmatch import fnmatch
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCREENS = ROOT / "native" / "swift" / "BGUCatsUITests" / "ScreensUITests.swift"
TARGET = "BGUCatsUITests/ScreensUITests"

# The paths that start the workflow on a pull request (ios.yml, `on`). A
# test holds the two lists equal.
PATHS = (
    "native/**",
    "scripts/native_bundle.py",
    "scripts/ios_screenshots.py",
    "scripts/ios_archive.py",
    "scripts/ios_walk.py",
    ".github/workflows/ios.yml",
)
# What is only words: a change to these alone builds nothing.
WORDS = (".md",)


def code_changed(files):
    """Whether one of the files is something the Macs build from."""
    return any(
        any(fnmatch(name, path) for path in PATHS) and not name.endswith(WORDS) for name in (f.strip() for f in files) if name
    )


def tests(text):
    """Every test of the walk, in name order."""
    return sorted(set(re.findall(r"^    func (test\w+)\(\)", text, flags=re.MULTILINE)))


def share(names, part, parts):
    """The tests one Mac walks: every PARTS-th, from the PART-th."""
    if not 1 <= part <= parts:
        raise ValueError(f"part {part} of {parts}")
    return names[part - 1 :: parts]


def main(argv, stdin=sys.stdin, out=sys.stdout):
    if argv[1:2] == ["changes"]:
        print("true" if code_changed(stdin) else "false", file=out)
        return 0
    if argv[1:2] == ["share"] and len(argv) == 4:
        mine = share(tests(SCREENS.read_text()), int(argv[2]), int(argv[3]))
        if not mine:
            # An empty share would run xcodebuild with no -only-testing:
            # every test, not none.
            print(f"Part {argv[2]} of {argv[3]} has no test to walk.", file=sys.stderr)
            return 1
        for name in mine:
            print(f"-only-testing:{TARGET}/{name}", file=out)
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
