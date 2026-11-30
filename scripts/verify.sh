#!/bin/sh
# End-to-end verification: compile Python source to RITE bytecode and run the
# result on mruby (and optionally go-mrbvm).
#
#   GOMRBC=/path/to/gomrbc \
#   MRUBY=mruby GOMRUBY=/path/to/gomruby make verify
set -eu

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
py2mrb=${PY2MRB:-"$root/bin/py2mrb"}
pylib=${PYLIB:-"$root/runtime/pylib/pylib.mrb"}
mruby=${MRUBY:-mruby}
gomruby=${GOMRUBY:-}

for required in "$py2mrb" "$pylib"; do
	if [ ! -e "$required" ]; then
		echo "verify: missing $required (run make build pylib)" >&2
		exit 1
	fi
done

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM
cat >"$tmp/check.py" <<'PY'
def fib(n):
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

print(fib(10))

class Point:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def norm2(self):
        return self.x * self.x + self.y * self.y

print(Point(3, 4).norm2())

try:
    raise ValueError("boom")
except ValueError as e:
    print("caught", e)

print([x * x for x in range(4)])

def gen(n):
    for i in range(n):
        yield i

print(list(gen(3)))
print(sorted({"b": 2, "a": 1}.keys()))
print(f"{255:x}")

match 2:
    case 1:
        print("one")
    case 2:
        print("two")
    case _:
        print("other")
PY

cat >"$tmp/expected.out" <<'OUT'
55
25
caught boom
[0, 1, 4, 9]
[0, 1, 2]
['a', 'b']
ff
two
OUT

"$py2mrb" --runtime "$pylib" -o "$tmp/check.mrb" "$tmp/check.py"
if [ "$(head -c 4 "$tmp/check.mrb")" != "RITE" ]; then
	echo "verify: output is not RITE bytecode" >&2
	exit 1
fi
printf 'bytecode: %s, %s bytes\n' "$(head -c 8 "$tmp/check.mrb" | tr -d '\000')" "$(wc -c < "$tmp/check.mrb" | tr -d ' ')"

run_and_check() {
	label=$1
	executable=$2
	"$executable" "$tmp/check.mrb" >"$tmp/$label.out" 2>"$tmp/$label.err"
	if ! diff -u "$tmp/expected.out" "$tmp/$label.out"; then
		echo "verify: $label output mismatch" >&2
		cat "$tmp/$label.err" >&2
		exit 1
	fi
	printf '%s: ok\n' "$label"
}

run_and_check mruby "$mruby"
if [ -n "$gomruby" ]; then
	run_and_check go-mrbvm "$gomruby"
fi
printf 'verified: %s\n' "$tmp/check.mrb"
