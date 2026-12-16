#!/usr/bin/env python3
"""Verify localization key parity across Maccy's Swift sources and .strings files.

Collects every NSLocalizedString("KEY", ...) literal from Swift files under Maccy/
and ensures each key exists in both en.lproj and zh-Hans.lproj Localizable.strings.
Also fails on duplicate keys within either .strings file. The project maintains
full en/zh-Hans parity, so a Swift key without a translation is an error.

No external dependencies; run from the repository root with python3.
"""

import collections
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent.parent
SWIFT_ROOT = ROOT / "Maccy"
STRINGS_FILES = [
    ROOT / "Maccy" / "en.lproj" / "Localizable.strings",
    ROOT / "Maccy" / "zh-Hans.lproj" / "Localizable.strings",
]

# A .strings "key" = "value"; entry. The value may contain escaped quotes.
STRINGS_ENTRY_RE = re.compile(
    r'"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;', re.S
)
# A Swift NSLocalizedString call; capture only the first (localization) argument
# so that multi-line calls or extra arguments do not create false positives.
NSLS_RE = re.compile(r'NSLocalizedString\(\s*"((?:[^"\\]|\\.)*)"', re.S)


def swift_keys():
    found = {}
    for swift_file in sorted(SWIFT_ROOT.rglob("*.swift")):
        text = swift_file.read_text(encoding="utf-8")
        for key in NSLS_RE.findall(text):
            found.setdefault(key, []).append(
                swift_file.relative_to(ROOT).as_posix()
            )
    return found


def strings_keys(path):
    text = path.read_text(encoding="utf-8-sig")
    keys = [m.group(1) for m in STRINGS_ENTRY_RE.finditer(text)]
    counts = collections.Counter(keys)
    return set(keys), sorted(k for k, n in counts.items() if n > 1)


def main():
    errors = []
    keys = swift_keys()
    localized = {}
    for path in STRINGS_FILES:
        if not path.is_file():
            errors.append(f"Missing localization file: {path.relative_to(ROOT).as_posix()}")
            localized[path] = (set(), [])
            continue
        localized[path] = strings_keys(path)

    # Duplicate keys within each .strings file are always an error.
    for path, (_, duplicates) in localized.items():
        for key in duplicates:
            errors.append(
                f"Duplicate key in {path.relative_to(ROOT).as_posix()}: {key!r}"
            )

    # Every Swift key must exist in BOTH localization files.
    for key in sorted(keys):
        for path, (present, _) in localized.items():
            if key not in present:
                files = ", ".join(keys[key])
                errors.append(
                    f"Missing key in {path.relative_to(ROOT).as_posix()}: "
                    f"{key!r} (used in {files})"
                )

    if errors:
        print("Localization key check FAILED:")
        for error in errors:
            print(f"  - {error}")
        sys.exit(1)

    total = sum(len(present) for present, _ in localized.values())
    print(
        f"Localization key check OK: {len(keys)} Swift keys verified "
        f"against {len(STRINGS_FILES)} files ({total} entries)"
    )


if __name__ == "__main__":
    main()
