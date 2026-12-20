package compiler

import (
	"context"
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

func TestCompileMultipleInheritanceUsesFirstBase(t *testing.T) {
	if _, err := compileSource(t, "class C(A, B):\n    pass\n"); err != nil {
		t.Fatalf("Compile: %v", err)
	}
}

func TestCompileClass(t *testing.T) {
	src := "class A:\n    def __init__(self, x):\n        self.x = x\n    def get(self):\n        return self.x\nprint(A(3).get())\n"
	if _, err := compileSource(t, src); err != nil {
		t.Fatalf("Compile: %v", err)
	}
}

func TestCompileDottedImports(t *testing.T) {
	src := "import os.path\nimport unittest.mock as mock\nfrom test.support.os_helper import TESTFN\nprint(os.path.join('a', 'b'), TESTFN)\n"
	if _, err := compileSource(t, src); err != nil {
		t.Fatalf("Compile: %v", err)
	}
}

func TestValidModuleName(t *testing.T) {
	for _, name := range []string{"demo", "pkg.mod", "_private.mod_2"} {
		if !ValidModuleName(name) {
			t.Errorf("ValidModuleName(%q) = false, want true", name)
		}
	}
	for _, name := range []string{"", "9demo", "demo.", ".demo", "demo..mod", "demo-mod", "démo"} {
		if ValidModuleName(name) {
			t.Errorf("ValidModuleName(%q) = true, want false", name)
		}
	}
}
