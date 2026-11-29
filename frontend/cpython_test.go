package frontend

import (
	"bufio"
	"os"
	"path/filepath"
	"testing"
)

// TestCPythonCorpus parses every file listed in a manifest produced by
// scripts/cpython_parse_manifest.py. The manifest contains only files that
// CPython's ast.parse accepts, so any error is a parser difference.
//
// Run it with:
//
//	make cpython-parse
//
// or directly:
//
//	PY2MRB_CPYTHON_TEST_DIR=/path/to/Lib/test \
//	PY2MRB_CPYTHON_MANIFEST=/path/to/manifest.txt \
//	go test ./frontend -run TestCPythonCorpus
func TestCPythonCorpus(t *testing.T) {
	dir := os.Getenv("PY2MRB_CPYTHON_TEST_DIR")
	manifest := os.Getenv("PY2MRB_CPYTHON_MANIFEST")
	if dir == "" || manifest == "" {
		t.Skip("set PY2MRB_CPYTHON_TEST_DIR and PY2MRB_CPYTHON_MANIFEST; see make cpython-parse")
	}

	f, err := os.Open(manifest)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()

	count := 0
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		rel := sc.Text()
		if rel == "" {
			continue
		}
		count++
		t.Run(rel, func(t *testing.T) {
			src, err := os.ReadFile(filepath.Join(dir, rel))
			if err != nil {
				t.Fatal(err)
			}
			if _, err := Parse(rel, src); err != nil {
				t.Errorf("Parse: %v", err)
			}
		})
	}
	if err := sc.Err(); err != nil {
		t.Fatal(err)
	}
	if count == 0 {
		t.Fatal("manifest is empty")
	}
}
