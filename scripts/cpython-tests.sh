#!/bin/sh
# Compile and run the pinned CPython test suite subset on a mruby VM.
#
#   RBENV_VERSION=mruby-4.0.0 MRUBY=mruby make cpython-tests
set -eu

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
version=${CPYTHON_VERSION:-3.13.7}
cache=${PY2MRB_CACHE:-"$root/.cache"}
src="$cache/Python-$version"

if [ ! -d "$src/Lib/test" ]; then
	mkdir -p "$cache"
	url="https://www.python.org/ftp/python/$version/Python-$version.tgz"
	tarball="$cache/Python-$version.tgz"
	printf 'downloading %s\n' "$url" >&2
	curl -L --fail --silent --show-error -o "$tarball" "$url"
	tar -xzf "$tarball" -C "$cache" "Python-$version/Lib/test"
	rm -f "$tarball"
fi

"$root/scripts/cpython-tests.py" \
	--tests "$src/Lib/test" \
	--py2mrb "$root/bin/py2mrb" \
	--runtime "$root/runtime/pylib/pylib.mrb" \
	--vm "${MRUBY:-mruby}" \
	"$@"
