#!/usr/bin/env python3
"""Run a subset of the CPython test suite through py2mrb.

The harness is a measurement tool. It compiles each ``Lib/test/test_*.py``
file, runs the result on a mruby VM with ``pylib.mrb`` loaded, and classifies
the result from the unittest runner output (or a top-level SkipTest).

Only tests that py2mrb can compile are attempted; compile failures are
reported separately. An allowlist of passing modules can be checked on every
run so regressions in the curated set are visible.
"""

import argparse
import fnmatch
import json
import os
import re
import subprocess
import sys
import tempfile


RAN_RE = re.compile(r"^Ran (\d+) tests?$", re.MULTILINE)
FAILED_RE = re.compile(
    r"^FAILED \(failures=(\d+), errors=(\d+), skipped=(\d+)\)$", re.MULTILINE
)
OK_SKIPPED_RE = re.compile(r"^OK \(skipped=(\d+)\)$", re.MULTILINE)


def _last_line(text):
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    return lines[-1] if lines else ""


def _classify_run(returncode, stdout, stderr):
    text = stderr + "\n" + stdout
    ran_match = RAN_RE.search(text)
    tests_run = int(ran_match.group(1)) if ran_match else 0
    failed_match = FAILED_RE.search(text)
    failures = 0
    errors = 0
    skipped = 0
    if failed_match:
        failures = int(failed_match.group(1))
        errors = int(failed_match.group(2))
        skipped = int(failed_match.group(3))
    else:
        ok_match = OK_SKIPPED_RE.search(text)
        if ok_match:
            skipped = int(ok_match.group(1))

    if returncode == 0:
        if ran_match is None or tests_run == 0:
            return "no_tests", {
                "tests_run": tests_run,
                "failures": 0,
                "errors": 0,
                "skipped": 0,
                "reason": _last_line(text),
            }
        if failures + errors > 0:
            return "fail", {
                "tests_run": tests_run,
                "failures": failures,
                "errors": errors,
                "skipped": skipped,
                "reason": _last_line(text),
            }
        if skipped >= tests_run:
            return "skip", {
                "tests_run": tests_run,
                "failures": 0,
                "errors": 0,
                "skipped": skipped,
                "reason": "all tests skipped",
            }
        return "pass", {
            "tests_run": tests_run,
            "failures": 0,
            "errors": 0,
            "skipped": skipped,
            "reason": "",
        }

    # Top-level SkipTest raised while importing/running the module.
    if "Unittest::SkipTest" in text or "Py::SkipTest" in text:
        return "skip", {
            "tests_run": tests_run,
            "failures": 0,
            "errors": 0,
            "skipped": skipped,
            "reason": _last_line(text),
        }
    return "fail", {
        "tests_run": tests_run,
        "failures": failures,
        "errors": errors,
        "skipped": skipped,
        "reason": _last_line(text),
    }


def run_one(path, py2mrb, runtime, vm, timeout):
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, "test.mrb")
        try:
            compiled = subprocess.run(
                [py2mrb, "--runtime", runtime, "-o", out, path],
                capture_output=True,
                timeout=30,
            )
        except subprocess.TimeoutExpired:
            return (
                "timeout",
                {
                    "tests_run": 0,
                    "failures": 0,
                    "errors": 0,
                    "skipped": 0,
                    "reason": "compile timed out",
                },
                "",
            )
        if compiled.returncode != 0:
            detail = (compiled.stderr + compiled.stdout).decode("utf-8", "replace")
            return (
                "compile_error",
                {
                    "tests_run": 0,
                    "failures": 0,
                    "errors": 0,
                    "skipped": 0,
                    "reason": _last_line(detail),
                },
                detail,
            )
        try:
            run = subprocess.run(
                [vm, out],
                cwd=os.path.dirname(path) or ".",
                capture_output=True,
                timeout=timeout,
            )
        except subprocess.TimeoutExpired:
            return (
                "timeout",
                {
                    "tests_run": 0,
                    "failures": 0,
                    "errors": 0,
                    "skipped": 0,
                    "reason": "run timed out",
                },
                "",
            )
        stdout = run.stdout.decode("utf-8", "replace")
        stderr = run.stderr.decode("utf-8", "replace")
        status, info = _classify_run(run.returncode, stdout, stderr)
        detail = stderr or stdout
        return status, info, detail


def load_allowlist(path):
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    entries = data.get("modules", data) if isinstance(data, dict) else data
    result = []
    for entry in entries:
        if isinstance(entry, str):
            result.append({"module": entry, "status": "pass"})
        elif isinstance(entry, dict):
            result.append(
                {
                    "module": str(entry.get("module", "")),
                    "status": str(entry.get("status", "pass")),
                }
            )
    return result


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
    default_allowlist = os.path.join(
        os.path.dirname(os.path.abspath(__file__)), "cpython_allowlist.json"
    )
    parser.add_argument(
        "--allowlist",
        default=None,
        help="allowlist manifest (default: scripts/cpython_allowlist.json if present)",
    )
    parser.add_argument(
        "--no-allowlist", action="store_true", help="do not check an allowlist"
    )
    parser.add_argument(
        "--only-allowlist",
        action="store_true",
        help="only run modules listed in the allowlist",
    )
    args = parser.parse_args()

    allowlist = None
    allowlist_path = args.allowlist
    if (
        allowlist_path is None
        and not args.no_allowlist
        and os.path.exists(default_allowlist)
    ):
        allowlist_path = default_allowlist
    if allowlist_path is not None and not args.no_allowlist:
        allowlist = load_allowlist(allowlist_path)
    allowed_modules = None
    if allowlist is not None:
        allowed_modules = {entry["module"] for entry in allowlist}

    names = sorted(
        name
        for name in os.listdir(args.tests)
        if name.endswith(".py") and name.startswith("test_")
    )
    if args.pattern != "test_*.py":
        names = [name for name in names if fnmatch.fnmatch(name, args.pattern)]
    if args.only_allowlist:
        if allowed_modules is None:
            parser.error("--only-allowlist requires an allowlist")
        names = [
            name
            for name in names
            if name[:-3] in allowed_modules or name in allowed_modules
        ]
    if args.limit:
        names = names[: args.limit]

    counts = {}
    failures = []
    results = []
    for name in names:
        path = os.path.join(args.tests, name)
        try:
            status, info, detail = run_one(
                path, args.py2mrb, args.runtime, args.vm, args.timeout
            )
        except subprocess.TimeoutExpired:
            status = "timeout"
            info = {
                "tests_run": 0,
                "failures": 0,
                "errors": 0,
                "skipped": 0,
                "reason": "timed out",
            }
            detail = ""
        counts[status] = counts.get(status, 0) + 1
        module = name[:-3]
        result = {"module": module, "status": status}
        result.update(info)
        results.append(result)
        if status in ("fail", "compile_error") and len(failures) < args.show_failures:
            failures.append(
                {
                    "file": name,
                    "status": status,
                    "reason": info.get("reason", ""),
                    "stderr": detail[-600:],
                }
            )

    total = len(names)
    compiled = sum(
        1 for result in results if result["status"] not in ("compile_error", "timeout")
    )
    ran = sum(
        1
        for result in results
        if result["status"] not in ("compile_error", "timeout", "no_tests", "skip")
    )
    summary = {
        "total": total,
        "compiled": compiled,
        "ran": ran,
        **counts,
    }
    allowlist_result = None
    if allowlist is not None:
        by_module = {result["module"]: result for result in results}
        problems = []
        checked = 0
        for entry in allowlist:
            module = entry["module"]
            expected = entry.get("status", "pass")
            result = by_module.get(module)
            if result is None:
                if args.only_allowlist or args.limit or args.pattern != "test_*.py":
                    continue
                problems.append(
                    {
                        "module": module,
                        "expected": expected,
                        "actual": "missing",
                        "reason": "not found",
                    }
                )
                continue
            checked += 1
            if result["status"] != expected:
                problems.append(
                    {
                        "module": module,
                        "expected": expected,
                        "actual": result["status"],
                        "reason": result.get("reason", ""),
                    }
                )
        allowlist_result = {
            "checked": checked,
            "ok": len(problems) == 0,
            "problems": problems,
        }

    if args.json:
        output = {"summary": summary, "failures": failures, "results": results}
        if allowlist_result is not None:
            output["allowlist"] = allowlist_result
        print(json.dumps(output, ensure_ascii=False))
        return 0 if allowlist_result is None or allowlist_result["ok"] else 1

    print("CPython test suite")
    print("  total             %d" % total)
    print("  compiled          %d" % summary["compiled"])
    print("  ran               %d" % summary["ran"])
    print("  pass              %d" % counts.get("pass", 0))
    print("  fail              %d" % counts.get("fail", 0))
    print("  skip              %d" % counts.get("skip", 0))
    print("  no tests          %d" % counts.get("no_tests", 0))
    print("  compile error     %d" % counts.get("compile_error", 0))
    print("  timeout           %d" % counts.get("timeout", 0))
    for failure in failures:
        print("\nFAIL %s (%s)" % (failure["file"], failure["status"]))
        if failure["reason"]:
            print(failure["reason"])
        if failure["stderr"].strip():
            print(failure["stderr"].strip()[-600:])
    if allowlist_result is not None:
        if allowlist_result["ok"]:
            print("\nallowlist: %d modules verified" % allowlist_result["checked"])
        else:
            print("\nallowlist: %d problem(s)" % len(allowlist_result["problems"]))
            for problem in allowlist_result["problems"]:
                print(
                    "  %s: expected %s, got %s (%s)"
                    % (
                        problem["module"],
                        problem["expected"],
                        problem["actual"],
                        problem["reason"],
                    )
                )
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
