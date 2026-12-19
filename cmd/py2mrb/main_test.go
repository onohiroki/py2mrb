package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/onohiroki/go-mrbc/bytecode"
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
	if got := string(data[12:16]); got != py2mrb.CompilerName {
		t.Errorf("compiler name = %q, want %q", got, py2mrb.CompilerName)
	}
	meta, found, err := py2mrb.ReadMetadata(data)
	if err != nil || !found {
		t.Fatalf("ReadMetadata = found:%v err:%v, want found", found, err)
	}
	if !meta.RequiresRuntime(py2mrb.RuntimePylib) || meta.EmbedsRuntime(py2mrb.RuntimePylib) {
		t.Errorf("metadata = %+v, want external pylib requirement", meta)
	}
}

func TestCompileEmbedsRuntimeMetadata(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "hello.py")
	if err := os.WriteFile(path, []byte("print(\"hello\")\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	code, err := bytecode.EncodeInstruction(nil, bytecode.OpSTOP)
	if err != nil {
		t.Fatal(err)
	}
	runtimeBytes, err := bytecode.DumpBinary(&bytecode.Irep{Nlocals: 1, Nregs: 1, Code: code})
	if err != nil {
		t.Fatal(err)
	}
	runtimePath := filepath.Join(dir, "pylib.mrb")
	if err := os.WriteFile(runtimePath, runtimeBytes, 0o600); err != nil {
		t.Fatal(err)
	}
	out := filepath.Join(dir, "hello.mrb")
	var stdout, stderr bytes.Buffer
	if code := run([]string{"-runtime", runtimePath, "-o", out, path}, &stdout, &stderr); code != 0 {
		t.Fatalf("exit = %d, want 0 (stderr %q)", code, stderr.String())
	}
	data, err := os.ReadFile(out)
	if err != nil {
		t.Fatal(err)
	}
	meta, found, err := py2mrb.ReadMetadata(data)
	if err != nil || !found {
		t.Fatalf("ReadMetadata = found:%v err:%v, want found", found, err)
	}
	if !meta.RequiresRuntime(py2mrb.RuntimePylib) || !meta.EmbedsRuntime(py2mrb.RuntimePylib) {
		t.Errorf("metadata = %+v, want embedded pylib requirement", meta)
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

func TestCompilePrecompiledModule(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "demo.py")
	if err := os.WriteFile(path, []byte("VALUE = 1\ndef get():\n    return VALUE\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	out := filepath.Join(dir, "demo.mrb")
	var stdout, stderr bytes.Buffer
	if code := run([]string{"-m", "demo", "-no-runtime", "-o", out, path}, &stdout, &stderr); code != 0 {
		t.Fatalf("exit = %d, want 0 (stderr %q)", code, stderr.String())
	}
	data, err := os.ReadFile(out)
	if err != nil {
		t.Fatal(err)
	}
	if len(data) < 4 || string(data[:4]) != "RITE" {
		t.Fatalf("output does not look like RITE: %q", data[:min(8, len(data))])
	}
	if got := string(data[12:16]); got != py2mrb.CompilerName {
		t.Errorf("compiler name = %q, want %q", got, py2mrb.CompilerName)
	}
	meta, found, err := py2mrb.ReadMetadata(data)
	if err != nil || !found {
		t.Fatalf("ReadMetadata = found:%v err:%v, want found", found, err)
	}
	if meta.Module != "demo" {
		t.Errorf("module = %q, want demo", meta.Module)
	}
	if !meta.RequiresRuntime(py2mrb.RuntimePylib) || meta.EmbedsRuntime(py2mrb.RuntimePylib) {
		t.Errorf("metadata = %+v, want external pylib requirement", meta)
	}
}

func TestCompileModuleInvalidName(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "demo.py")
	if err := os.WriteFile(path, []byte("x = 1\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	var stdout, stderr bytes.Buffer
	if code := run([]string{"-m", "9bad", "-no-runtime", "-o", filepath.Join(dir, "bad.mrb"), path}, &stdout, &stderr); code != 1 {
		t.Fatalf("exit = %d, want 1", code)
	}
	if !strings.Contains(stderr.String(), "invalid module name") {
		t.Errorf("stderr = %q, want invalid module name", stderr.String())
	}
}

func TestModulePathFlag(t *testing.T) {
	helperDir := t.TempDir()
	if err := os.WriteFile(filepath.Join(helperDir, "helper.py"), []byte("VALUE = 1\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	mainDir := t.TempDir()
	path := filepath.Join(mainDir, "main.py")
	if err := os.WriteFile(path, []byte("from helper import missing\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	out := filepath.Join(mainDir, "main.mrb")
	var stdout, stderr bytes.Buffer
	if code := run([]string{"-I", helperDir, "-no-runtime", "-o", out, path}, &stdout, &stderr); code != 1 {
		t.Fatalf("exit = %d, want 1 (stderr %q)", code, stderr.String())
	}
	if !strings.Contains(stderr.String(), "has no attribute") {
		t.Errorf("stderr = %q, want missing attribute diagnostic", stderr.String())
	}
	// Attached -IDIR form is accepted too.
	stdout.Reset()
	stderr.Reset()
	if code := run([]string{"-I" + helperDir, "-no-runtime", "-o", out, path}, &stdout, &stderr); code != 1 {
		t.Fatalf("attached -I exit = %d, want 1", code)
	}
}
