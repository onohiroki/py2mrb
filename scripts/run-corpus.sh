#!/bin/sh
# Compile and run the conformance corpus on go-mrbvm and optionally mruby.
#
#   GOMRUBY=/path/to/gomruby MRUBY=/path/to/mruby make corpus
set -eu

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
py2mrb=${PY2MRB:-"$root/bin/py2mrb"}
gomruby=${GOMRUBY:-gomruby}
mruby=${MRUBY:-}
pylib=${PYLIB:-"$root/runtime/pylib/pylib.mrb"}

if [ ! -x "$py2mrb" ]; then
	echo "run-corpus: missing $py2mrb (run make build)" >&2
	exit 1
fi
if [ ! -f "$pylib" ]; then
	echo "run-corpus: missing $pylib (run make pylib)" >&2
	exit 1
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM
fail=0
count=0

for dir in "$root"/testdata/programs/*/*; do
	[ -f "$dir/main.py" ] || continue
	name=${dir#"$root"/testdata/programs/}
	count=$((count + 1))
	if ! "$py2mrb" -o "$tmp/program.mrb" "$dir/main.py"; then
		echo "FAIL $name: compile" >&2
		fail=1
		continue
	fi
	if ! (cd "$dir" && "$gomruby" -r "$pylib" "$tmp/program.mrb" >"$tmp/gomruby.out" 2>"$tmp/gomruby.err"); then
		echo "FAIL $name: go-mrbvm" >&2
		cat "$tmp/gomruby.err" >&2
		fail=1
		continue
	fi
	if ! diff -u "$dir/stdout.txt" "$tmp/gomruby.out"; then
		echo "FAIL $name: go-mrbvm output" >&2
		fail=1
		continue
	fi
	if [ -n "$mruby" ]; then
		if ! (cd "$dir" && "$mruby" -r "$pylib" "$tmp/program.mrb" >"$tmp/mruby.out" 2>"$tmp/mruby.err"); then
			echo "FAIL $name: mruby" >&2
			cat "$tmp/mruby.err" >&2
			fail=1
			continue
		fi
		if ! diff -u "$dir/stdout.txt" "$tmp/mruby.out"; then
			echo "FAIL $name: mruby output" >&2
			fail=1
			continue
		fi
	fi
	echo "ok $name"
done

if [ "$count" -eq 0 ]; then
	echo "run-corpus: no programs found" >&2
	exit 1
fi
if [ "$fail" -ne 0 ]; then
	exit 1
fi
echo "corpus: $count programs passed"
