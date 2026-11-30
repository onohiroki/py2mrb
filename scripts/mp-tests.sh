#!/bin/sh
# Fetch the pinned MicroPython test suite and measure its core-language tests.
#
#   MRUBY=mruby GOMRBC=/path/to/gomrbc make mp-tests
set -eu

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
version=${MICROPYTHON_VERSION:-v1.24.1}
version_num=${version#v}
cache=${PY2MRB_CACHE:-"$root/.cache"}
dir="$cache/micropython-$version_num"

if [ ! -d "$dir/tests" ]; then
	mkdir -p "$cache"
	tarball="$cache/micropython-$version_num.tar.gz"
	url="https://github.com/micropython/micropython/archive/refs/tags/$version.tar.gz"
	printf 'downloading %s\n' "$url" >&2
	curl -L --fail --silent --show-error -o "$tarball" "$url"
	tar -xzf "$tarball" -C "$cache"
	rm -f "$tarball"
fi

"$root/scripts/mp_compat.py" \
	--tests "$dir/tests" \
	--py2mrb "$root/bin/py2mrb" \
	--runtime "$root/runtime/pylib/pylib.mrb" \
	--vm "${MRUBY:-mruby}" \
	"$@"
