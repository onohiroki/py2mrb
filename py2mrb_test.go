package py2mrb

import (
	"context"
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
