package compiler

import (
	"context"
	"strings"
	"testing"

	"github.com/ludo-technologies/grove/python/parser"
	"github.com/onohiroki/go-mrbc/bytecode"
)

func compileSource(t *testing.T, src string) (*bytecode.Irep, error) {
	t.Helper()
	mod, err := parser.Parse([]byte(src))
	if err != nil {
		t.Fatalf("parse: %v", err)
	}
	return Compile(context.Background(), mod, "test.py", []byte(src), Options{})
}

func TestCompileRoundTrip(t *testing.T) {
	irep, err := compileSource(t, "x = 1\nprint(x + 2)\n")
	if err != nil {
		t.Fatalf("Compile: %v", err)
	}
	binary, err := bytecode.DumpBinary(irep)
	if err != nil {
		t.Fatalf("DumpBinary: %v", err)
	}
	read, err := bytecode.ReadBinary(binary)
	if err != nil {
		t.Fatalf("ReadBinary: %v", err)
	}
	if read.Nlocals != irep.Nlocals || read.Nregs != irep.Nregs {
		t.Errorf("round trip sizes = %d/%d, want %d/%d", read.Nlocals, read.Nregs, irep.Nlocals, irep.Nregs)
	}
}

func TestCompileUnsupportedMultipleInheritance(t *testing.T) {
	_, err := compileSource(t, "class C(A, B):\n    pass\n")
	if err == nil || !strings.Contains(err.Error(), "multiple inheritance") {
		t.Fatalf("err = %v, want a multiple-inheritance error", err)
	}
}

func TestCompileClass(t *testing.T) {
	src := "class A:\n    def __init__(self, x):\n        self.x = x\n    def get(self):\n        return self.x\nprint(A(3).get())\n"
	if _, err := compileSource(t, src); err != nil {
		t.Fatalf("Compile: %v", err)
	}
}
