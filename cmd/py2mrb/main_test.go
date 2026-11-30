package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/onohiroki/py2mrb"
)

func TestVersion(t *testing.T) {
	var stdout, stderr bytes.Buffer
	if code := run([]string{"--version"}, &stdout, &stderr); code != 0 {
		t.Fatalf("exit = %d, want 0 (stderr %q)", code, stderr.String())
	}
	if !strings.Contains(stdout.String(), "py2mrb "+py2mrb.Version) {
		t.Errorf("stdout = %q", stdout.String())
	}
	if !strings.Contains(stdout.String(), "grammar: Python 3.13") {
		t.Errorf("stdout = %q, want grammar line", stdout.String())
	}
}

func TestCheckValid(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "ok.py")
	if err := os.WriteFile(path, []byte("x = 1\nprint(x)\n"), 0o600); err != nil {
		t.Fatal(err)
	}

	var stdout, stderr bytes.Buffer
	if code := run([]string{"-c", path}, &stdout, &stderr); code != 0 {
		t.Fatalf("exit = %d, want 0 (stderr %q)", code, stderr.String())
	}
	if stderr.Len() != 0 {
		t.Errorf("stderr = %q, want empty", stderr.String())
	}
}

func TestCheckInvalid(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "bad.py")
	if err := os.WriteFile(path, []byte("def f(:\n    pass\n"), 0o600); err != nil {
		t.Fatal(err)
	}

	var stdout, stderr bytes.Buffer
	if code := run([]string{"-c", path}, &stdout, &stderr); code != 1 {
		t.Fatalf("exit = %d, want 1", code)
	}
	if !strings.Contains(stderr.String(), "bad.py:1:") {
		t.Errorf("stderr = %q, want located error", stderr.String())
	}
}

func TestCompileWritesMrb(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "hello.py")
	if err := os.WriteFile(path, []byte("print(\"hello\")\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	out := filepath.Join(dir, "hello.mrb")

	var stdout, stderr bytes.Buffer
	if code := run([]string{"-no-runtime", "-o", out, path}, &stdout, &stderr); code != 0 {
		t.Fatalf("exit = %d, want 0 (stderr %q)", code, stderr.String())
	}
	data, err := os.ReadFile(out)
	if err != nil {
		t.Fatal(err)
	}
	if len(data) < 4 || string(data[:4]) != "RITE" {
		t.Fatalf("output does not look like RITE: %q", data[:min(8, len(data))])
	}
}

func min(a, b int) int {
	if a < b {
		return a
	}
	return b
}

func TestNoArgs(t *testing.T) {
	var stdout, stderr bytes.Buffer
	if code := run(nil, &stdout, &stderr); code != 2 {
		t.Fatalf("exit = %d, want 2", code)
	}
	if !strings.Contains(stderr.String(), "usage: py2mrb") {
		t.Errorf("stderr = %q, want usage", stderr.String())
	}
}
