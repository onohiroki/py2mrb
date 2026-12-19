package py2mrb

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestCompile(t *testing.T) {
	irep, err := Compile(context.Background(), []byte("x = 1\nprint(x)\n"), Options{FilePath: "macro.py"})
	if err != nil {
		t.Fatalf("Compile: %v", err)
	}
	if irep == nil || len(irep.Code) == 0 {
		t.Fatal("Compile returned an empty irep")
	}
}

func TestCompileSyntaxError(t *testing.T) {
	_, err := Compile(context.Background(), []byte("def f(:\n    pass\n"), Options{FilePath: "macro.py"})
	if err == nil {
		t.Fatal("Compile succeeded, want a syntax error")
	}
	if !strings.HasPrefix(err.Error(), "macro.py:1:") {
		t.Errorf("err = %q, want macro.py:1: prefix", err)
	}
}

func TestCheck(t *testing.T) {
	if err := Check("ok.py", []byte("x = 1\n")); err != nil {
		t.Errorf("Check valid: %v", err)
	}
	if err := Check("bad.py", []byte("def f(:\n")); err == nil {
		t.Error("Check invalid: got nil, want error")
	}
}

func TestCompileProjectImport(t *testing.T) {
	dir := t.TempDir()
	helper := filepath.Join(dir, "helper.py")
	if err := os.WriteFile(helper, []byte("def add(a, b):\n    return a + b\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	main := filepath.Join(dir, "main.py")
	src := []byte("from helper import add\nprint(add(1, 2))\n")
	if err := os.WriteFile(main, src, 0o600); err != nil {
		t.Fatal(err)
	}
	irep, err := Compile(context.Background(), src, Options{FilePath: main})
	if err != nil {
		t.Fatalf("Compile: %v", err)
	}
	if irep == nil || len(irep.Code) == 0 {
		t.Fatal("empty irep")
	}
}

func TestCompileUnknownImportFallsBack(t *testing.T) {
	dir := t.TempDir()
	main := filepath.Join(dir, "main.py")
	src := []byte("import missing\n")
	if err := os.WriteFile(main, src, 0o600); err != nil {
		t.Fatal(err)
	}
	// Unknown imports are resolved at run time so feature checks can catch
	// ImportError. Compilation therefore succeeds.
	if _, err := Compile(context.Background(), src, Options{FilePath: main}); err != nil {
		t.Fatalf("Compile: %v", err)
	}
}

func TestCompileModule(t *testing.T) {
	src := []byte(`VALUE = 1
def add(a, b=2):
    return a + b
class Doc:
    @classmethod
    def make(cls):
        return cls()
if False:
    CONDITIONAL = 3
def bump():
    global VALUE
    VALUE += 1
`)
	irep, err := CompileModule(context.Background(), "demo.mod", src, Options{FilePath: "demo.py"})
	if err != nil {
		t.Fatalf("CompileModule: %v", err)
	}
	if irep == nil || len(irep.Code) == 0 {
		t.Fatal("CompileModule returned an empty irep")
	}
}

func TestCompileModuleInvalidName(t *testing.T) {
	for _, name := range []string{"", "9demo", "demo.", ".demo", "demo..mod", "demo-mod"} {
		if _, err := CompileModule(context.Background(), name, []byte("x = 1\n"), Options{FilePath: "demo.py"}); err == nil {
			t.Errorf("CompileModule(%q) succeeded, want an invalid-name error", name)
		}
	}
}

func TestCompileModuleRuntimeImportStaysRuntime(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "main.py")
	src := []byte("import external\nfrom external import Thing\n")
	if err := os.WriteFile(path, src, 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := Compile(context.Background(), src, Options{FilePath: path}); err != nil {
		t.Fatalf("Compile: %v", err)
	}
}

func TestCompileModulePaths(t *testing.T) {
	helperDir := t.TempDir()
	helper := filepath.Join(helperDir, "helper.py")
	if err := os.WriteFile(helper, []byte("VALUE = 42\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	mainDir := t.TempDir()
	main := filepath.Join(mainDir, "main.py")
	src := []byte("from helper import nope\n")
	if err := os.WriteFile(main, src, 0o600); err != nil {
		t.Fatal(err)
	}
	// Without -I the module is an unknown runtime import and compiles.
	if _, err := Compile(context.Background(), src, Options{FilePath: main}); err != nil {
		t.Fatalf("Compile without ModulePaths: %v", err)
	}
	// With -I the project module is resolved at compile time, so the missing
	// attribute is diagnosed.
	if _, err := Compile(context.Background(), src, Options{FilePath: main, ModulePaths: []string{helperDir}}); err == nil {
		t.Fatal("Compile with ModulePaths succeeded, want missing-attribute error")
	}
}
