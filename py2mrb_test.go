package py2mrb

import (
	"context"
	"errors"
	"strings"
	"testing"
)

func TestCompileNotImplemented(t *testing.T) {
	_, err := Compile(context.Background(), []byte("x = 1\n"), Options{FilePath: "macro.py"})
	if !errors.Is(err, ErrNotImplemented) {
		t.Fatalf("err = %v, want ErrNotImplemented", err)
	}
}

func TestCompileSyntaxError(t *testing.T) {
	_, err := Compile(context.Background(), []byte("def f(:\n    pass\n"), Options{FilePath: "macro.py"})
	if err == nil || errors.Is(err, ErrNotImplemented) {
		t.Fatalf("err = %v, want a syntax error", err)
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
