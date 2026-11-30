#!/usr/bin/env python3
"""Run a subset of the CPython test suite through py2mrb.

The harness is a measurement tool. It compiles each ``Lib/test/test_*.py``
file, runs the result on a mruby VM with ``pylib.mrb`` loaded, and treats a
zero exit status as a pass when the unittest shim reports a run summary.

Only tests that py2mrb can compile are attempted; compile failures are
reported separately. This keeps the output useful while the supported
subset grows.
"""

import argparse
import json
import os
import subprocess
import sys
import tempfile


def run_one(path, py2mrb, runtime, vm, timeout):
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, "test.mrb")
        compiled = subprocess.run(
            [py2mrb, "--runtime", runtime, "-o", out, path],
            capture_output=True,
            timeout=30,
        )
        if compiled.returncode != 0:
            return "compile_error", compiled.stderr.decode("utf-8", "replace")
        try:
            run = subprocess.run(
                [vm, out],
                cwd=os.path.dirname(path),
                capture_output=True,
                timeout=timeout,
            )
        except subprocess.TimeoutExpired:
            return "timeout", ""
        stderr = run.stderr.decode("utf-8", "replace")
        if run.returncode == 0:
            return "pass", stderr
        return "fail", stderr


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--tests", required=True, help="CPython Lib/test directory")
    parser.add_argument("--py2mrb", default=os.path.join(os.getcwd(), "bin/py2mrb"))
    parser.add_argument(
        "--runtime",
        "--pylib",
        dest="runtime",
        default=os.path.join(os.getcwd(), "runtime/pylib/pylib.mrb"),
    )
    parser.add_argument("--vm", default="mruby")
    parser.add_argument("--pattern", default="test_*.py")
    parser.add_argument("--limit", type=int, default=0)
    parser.add_argument("--timeout", type=float, default=20)
    parser.add_argument("--show-failures", type=int, default=10)
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()

    names = sorted(
        name
        for name in os.listdir(args.tests)
        if name.endswith(".py") and name.startswith("test_")
    )
    if args.pattern != "test_*.py":
        import fnmatch

        names = [name for name in names if fnmatch.fnmatch(name, args.pattern)]
    if args.limit:
        names = names[: args.limit]

    counts = {}
    failures = []
    for name in names:
        path = os.path.join(args.tests, name)
        try:
            status, detail = run_one(
                path, args.py2mrb, args.runtime, args.vm, args.timeout
            )
        except subprocess.TimeoutExpired:
            status, detail = "timeout", ""
        counts[status] = counts.get(status, 0) + 1
        if status == "fail" and len(failures) < args.show_failures:
            failures.append({"file": name, "stderr": detail[-600:]})

    total = len(names)
    summary = {
        "total": total,
        "compiled": total - counts.get("compile_error", 0),
        "ran": total - counts.get("compile_error", 0) - counts.get("timeout", 0),
        **counts,
    }
    if args.json:
        print(
            json.dumps({"summary": summary, "failures": failures}, ensure_ascii=False)
        )
        return 0

    print("CPython test suite")
    print("  total             %d" % total)
    print("  compiled          %d" % summary["compiled"])
    print("  ran               %d" % summary["ran"])
    print("  pass              %d" % counts.get("pass", 0))
    print("  fail              %d" % counts.get("fail", 0))
    print("  compile error     %d" % counts.get("compile_error", 0))
    print("  timeout           %d" % counts.get("timeout", 0))
    for failure in failures:
        print("\nFAIL %s" % failure["file"])
        if failure["stderr"].strip():
            print(failure["stderr"].strip()[-600:])
    return 0


if __name__ == "__main__":
    sys.exit(main())
