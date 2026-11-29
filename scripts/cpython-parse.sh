#!/bin/sh
# Parse the CPython 3.13 test suite with the pure-Go frontend.
#
# Downloads the pinned CPython source tarball on first use, then runs
# frontend.TestCPythonCorpus. Override with:
#
#   CPYTHON_VERSION=3.13.7
#   PY2MRB_CACHE=/path/to/cache
#   PYTHON=python3.13
set -eu

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
version=${CPYTHON_VERSION:-3.13.7}
cache=${PY2MRB_CACHE:-"$root/.cache"}
python=${PYTHON:-python3}
src="$cache/Python-$version"
manifest="$cache/cpython-$version.txt"

if [ ! -d "$src/Lib/test" ]; then
	mkdir -p "$cache"
	url="https://www.python.org/ftp/python/$version/Python-$version.tgz"
	tarball="$cache/Python-$version.tgz"
	printf 'downloading %s\n' "$url" >&2
	curl -L --fail --silent --show-error -o "$tarball" "$url"
	tar -xzf "$tarball" -C "$cache" "Python-$version/Lib/test"
	rm -f "$tarball"
fi

"$python" "$root/scripts/cpython_parse_manifest.py" "$src/Lib/test" "$manifest"

cd "$root"
PY2MRB_CPYTHON_TEST_DIR="$src/Lib/test" \
PY2MRB_CPYTHON_MANIFEST="$manifest" \
	go test ./frontend -run TestCPythonCorpus -count=1
