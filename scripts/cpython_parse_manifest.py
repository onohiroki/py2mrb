#!/usr/bin/env python3
"""List CPython test files that CPython's ast.parse accepts.

Usage: cpython_parse_manifest.py TEST_DIR OUT_FILE

The manifest is consumed by frontend.TestCPythonCorpus. Files that are not
valid UTF-8 (or UTF-8 with BOM) and files that are intentionally invalid
Python are skipped and reported on stderr.

Requires Python 3.13 or newer, parsing with feature_version=(3, 13).
"""

import ast
import io
import os
import sys
import tokenize


def main(test_dir: str, out_file: str) -> None:
    if sys.version_info < (3, 13):
        sys.exit("cpython_parse_manifest.py: need Python 3.13 or newer")

    total = 0
    accepted = 0
    skipped: list[tuple[str, str]] = []

    with open(out_file, "w", encoding="utf-8") as out:
        for root, dirs, files in os.walk(test_dir):
            dirs.sort()
            for name in sorted(files):
                if not name.endswith(".py"):
                    continue
                path = os.path.join(root, name)
                rel = os.path.relpath(path, test_dir)
                total += 1
                with open(path, "rb") as f:
                    data = f.read()
                try:
                    encoding, _ = tokenize.detect_encoding(io.BytesIO(data).readline)
                    normalized = encoding.lower().replace("_", "-")
                    if normalized not in ("utf-8", "utf-8-sig", "utf8", "utf8-sig"):
                        raise ValueError(f"non-UTF-8 encoding {encoding}")
                    ast.parse(data, filename=rel, feature_version=(3, 13))
                except (SyntaxError, ValueError, UnicodeDecodeError) as exc:
                    skipped.append((rel, f"{type(exc).__name__}: {exc}"))
                    continue
                out.write(rel + "\n")
                accepted += 1

    print(f"cpython manifest: {accepted}/{total} files accepted", file=sys.stderr)
    for rel, reason in skipped:
        print(f"  skip {rel}: {reason}", file=sys.stderr)
    if accepted == 0:
        sys.exit("cpython_parse_manifest.py: no parseable files")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
