#!/usr/bin/env python3
"""Run MicroPython test files through py2mrb and a mruby VM.

CPython is the primary oracle, as requested for py2mrb semantics. A sibling
.exp file is used only when CPython cannot run the test (for example a
MicroPython-specific test). The harness reports counts; it is a measurement
tool, not a pass/fail gate yet.
"""

import argparse
import json
import os
import subprocess
import sys
import tempfile

SKIP_OUTPUTS = (b"SKIP\n",)


def cp_expected(path):
    exp = path + ".exp"
    try:
        p = subprocess.run(
            [sys.executable, "-BS", path],
            cwd=os.path.dirname(path),
            capture_output=True,
            timeout=5,
            env={**os.environ, "PYTHONIOENCODING": "utf-8", "PYTHONHASHSEED": "0"},
        )
        if p.returncode == 0:
            return p.stdout, "cpython"
    except subprocess.TimeoutExpired:
        pass
    if os.path.exists(exp):
        with open(exp, "rb") as f:
            return f.read(), "exp"
    return None, "none"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tests", required=True, help="MicroPython tests directory")
    ap.add_argument("--py2mrb", default=os.path.join(os.getcwd(), "bin/py2mrb"))
    ap.add_argument(
        "--runtime",
        "--pylib",
        dest="runtime",
        default=os.path.join(os.getcwd(), "runtime/pylib/pylib.mrb"),
    )
    ap.add_argument("--vm", default="mruby")
    ap.add_argument("--subdir", default="basics")
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--show-failures", type=int, default=10)
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args()

    root = os.path.join(args.tests, args.subdir)
    files = sorted(
        os.path.join(root, name) for name in os.listdir(root) if name.endswith(".py")
    )
    if args.limit:
        files = files[: args.limit]

    counts = {}
    failures = []
    with tempfile.TemporaryDirectory() as tmp:
        out_mrb = os.path.join(tmp, "test.mrb")
        for path in files:
            rel = os.path.relpath(path, args.tests)
            compiled = subprocess.run(
                [args.py2mrb, "--runtime", args.runtime, "-o", out_mrb, path],
                capture_output=True,
                timeout=20,
            )
            if compiled.returncode != 0:
                counts["compile_error"] = counts.get("compile_error", 0) + 1
                continue

            expected, source = cp_expected(path)
            if expected is None:
                counts["no_expected"] = counts.get("no_expected", 0) + 1
                continue

            try:
                run = subprocess.run(
                    [args.vm, out_mrb],
                    cwd=os.path.dirname(path),
                    capture_output=True,
                    timeout=5,
                )
            except subprocess.TimeoutExpired:
                counts["timeout"] = counts.get("timeout", 0) + 1
                continue

            if run.stdout in SKIP_OUTPUTS or b"\nSKIP\n" in run.stdout:
                counts["skip"] = counts.get("skip", 0) + 1
                continue
            if run.stdout == expected:
                counts["match"] = counts.get("match", 0) + 1
                counts["match_" + source] = counts.get("match_" + source, 0) + 1
            else:
                counts["mismatch"] = counts.get("mismatch", 0) + 1
                counts["mismatch_" + source] = counts.get("mismatch_" + source, 0) + 1
                if len(failures) < args.show_failures:
                    failures.append(
                        {
                            "file": rel,
                            "source": source,
                            "expected": expected[:300].decode("utf-8", "replace"),
                            "got": run.stdout[:300].decode("utf-8", "replace"),
                            "stderr": run.stderr[:300].decode("utf-8", "replace"),
                        }
                    )

    total = len(files)
    runnable = total - counts.get("compile_error", 0) - counts.get("no_expected", 0)
    effective = runnable - counts.get("skip", 0) - counts.get("timeout", 0)
    summary = {
        "total": total,
        "compiled": total - counts.get("compile_error", 0),
        "runnable": runnable,
        "effective": effective,
        **counts,
    }
    if args.json:
        print(
            json.dumps({"summary": summary, "failures": failures}, ensure_ascii=False)
        )
        return 0

    print("MicroPython %s" % args.subdir)
    print("  total             %d" % total)
    print("  compiled          %d" % summary["compiled"])
    print("  runnable          %d" % runnable)
    print("  exact match       %d" % counts.get("match", 0))
    print("  mismatch          %d" % counts.get("mismatch", 0))
    print("  skip              %d" % counts.get("skip", 0))
    print("  timeout           %d" % counts.get("timeout", 0))
    print("  no expected       %d" % counts.get("no_expected", 0))
    if effective > 0:
        print(
            "  effective match   %.1f%% (%d/%d)"
            % (
                100.0 * counts.get("match", 0) / effective,
                counts.get("match", 0),
                effective,
            )
        )
    for failure in failures:
        print("\nFAIL %s (%s)" % (failure["file"], failure["source"]))
        print("expected: %r" % failure["expected"])
        print("got:      %r" % failure["got"])
        if failure["stderr"]:
            print("stderr:   %r" % failure["stderr"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
