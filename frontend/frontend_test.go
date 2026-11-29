package frontend

import (
	"strings"
	"testing"

	"github.com/ludo-technologies/grove/python/ast"
)

const sample = `import math

class Point:
    def __init__(self, x, y):
        self.x = x
        self.y = y

def norm(p):
    return (p.x ** 2 + p.y ** 2) ** 0.5

values = [norm(Point(i, i)) for i in range(3)]

match values:
    case []:
        print("empty")
    case [first, *rest]:
        print(f"{first:0.2f} {len(rest)}")
`

func TestParseModule(t *testing.T) {
	mod, err := Parse("sample.py", []byte(sample))
	if err != nil {
		t.Fatalf("Parse: %v", err)
	}
	if len(mod.Body) != 5 {
		t.Fatalf("body length = %d, want 5", len(mod.Body))
	}

	imp, ok := mod.Body[0].(*ast.Import)
	if !ok {
		t.Fatalf("body[0] = %T, want *ast.Import", mod.Body[0])
	}
	if got := imp.Names[0].Name; got != "math" {
		t.Errorf("import name = %q, want math", got)
	}

	class, ok := mod.Body[1].(*ast.ClassDef)
	if !ok {
		t.Fatalf("body[1] = %T, want *ast.ClassDef", mod.Body[1])
	}
	if class.Name != "Point" {
		t.Errorf("class name = %q, want Point", class.Name)
	}
	if class.Span.Start.Line != 3 {
		t.Errorf("class line = %d, want 3", class.Span.Start.Line)
	}

	if _, ok := mod.Body[2].(*ast.FunctionDef); !ok {
		t.Fatalf("body[2] = %T, want *ast.FunctionDef", mod.Body[2])
	}
	if _, ok := mod.Body[3].(*ast.Assign); !ok {
		t.Fatalf("body[3] = %T, want *ast.Assign", mod.Body[3])
	}
	if _, ok := mod.Body[4].(*ast.Match); !ok {
		t.Fatalf("body[4] = %T, want *ast.Match", mod.Body[4])
	}
}

func TestParsePositions(t *testing.T) {
	mod, err := Parse("pos.py", []byte("x = 1\ny = x + 2\n"))
	if err != nil {
		t.Fatalf("Parse: %v", err)
	}
	if len(mod.Body) != 2 {
		t.Fatalf("body length = %d, want 2", len(mod.Body))
	}
	assign := mod.Body[1].(*ast.Assign)
	if assign.Span.Start.Line != 2 || assign.Span.Start.Col != 0 {
		t.Errorf("assign start = %d:%d, want 2:0", assign.Span.Start.Line, assign.Span.Start.Col)
	}
	if assign.Span.End.Line != 2 || assign.Span.End.Col != 9 {
		t.Errorf("assign end = %d:%d, want 2:9", assign.Span.End.Line, assign.Span.End.Col)
	}
}

func TestParseSyntaxError(t *testing.T) {
	_, err := Parse("bad.py", []byte("def f(:\n    pass\n"))
	if err == nil {
		t.Fatal("Parse succeeded, want syntax error")
	}
	msg := err.Error()
	if !strings.HasPrefix(msg, "bad.py:1:") {
		t.Errorf("error = %q, want bad.py:1: prefix", msg)
	}
}

func TestParseEmpty(t *testing.T) {
	mod, err := Parse("empty.py", nil)
	if err != nil {
		t.Fatalf("Parse: %v", err)
	}
	if len(mod.Body) != 0 {
		t.Errorf("body length = %d, want 0", len(mod.Body))
	}
}
