// Package py2mrb compiles a practical subset of Python 3 to mruby 4.0.0
// bytecode (RITE 04.00).
//
// The compiler is written in Go and shares the RITE model and instruction
// codec with go-mrbc and go-mrbvm through the
// github.com/onohiroki/go-mrbc/bytecode package. Python source is parsed by
// CPython's ast module in the first implementation; see
// docs/adr/0001-python-frontend.md for the frontend decision.
//
// The compiler is not implemented yet. This package defines the public API
// that the first milestone will provide; Compile currently returns
// ErrNotImplemented. The design is described in docs/architecture.md and
// docs/semantics.md.
package py2mrb

import (
	"context"
	"errors"

	"github.com/onohiroki/go-mrbc/bytecode"
)

const (
	// Version is the py2mrb release version. It is 0.0.0-dev until the first
	// tagged release.
	Version = "0.0.0-dev"

	// Target describes the bytecode target.
	Target = "mruby 4.0.0 / RITE 04.00"
)

// ErrNotImplemented reports that the compiler pipeline has not been built yet.
var ErrNotImplemented = errors.New("py2mrb: compiler is not implemented yet")

// Options controls compilation.
type Options struct {
	// FilePath is used for diagnostics and debug information.
	FilePath string

	// DebugInfo emits the DBG section with Python source lines.
	DebugInfo bool

	// ModulePaths lists directories searched for imported project modules.
	ModulePaths []string

	// PythonPath selects the CPython interpreter used by the v0 frontend.
	// An empty value searches PATH. The interpreter must be Python 3.12 or
	// newer.
	PythonPath string
}

// Compile parses src and lowers it to an mruby irep.
//
// The returned irep can be serialized with bytecode.DumpBinary or passed
// directly to go-mrbvm. Compilation errors carry file, line, and column
// information.
func Compile(ctx context.Context, src []byte, opts Options) (*bytecode.Irep, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	return nil, ErrNotImplemented
}
