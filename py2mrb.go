// Package py2mrb compiles a practical subset of Python 3 to mruby 4.0.0
// bytecode (RITE 04.00).
//
// The compiler is written in Go. Python source is parsed by the pure-Go
// github.com/ludo-technologies/grove parser, which produces a
// CPython-compatible AST for the Python 3.13 grammar. Bytecode is built with
// the RITE model and instruction codec shared by go-mrbc and go-mrbvm through
// github.com/onohiroki/go-mrbc/bytecode.
//
// The compiler lowers the parsed AST to mruby bytecode through an internal
// code generator. The supported subset and its milestones are described in
// docs/semantics.md and docs/roadmap.md.
package py2mrb

import (
	"context"

	"github.com/onohiroki/go-mrbc/bytecode"
	"github.com/onohiroki/py2mrb/frontend"
	"github.com/onohiroki/py2mrb/internal/compiler"
)

const (
	// Version is the py2mrb release version. It is 0.0.0-dev until the first
	// tagged release.
	Version = "0.0.0-dev"

	// Target describes the bytecode target.
	Target = "mruby 4.0.0 / RITE 04.00"

	// Grammar describes the Python grammar accepted by the frontend.
	Grammar = "Python 3.13"
)

// Options controls compilation.
type Options struct {
	// FilePath is used for diagnostics and debug information.
	FilePath string

	// DebugInfo emits the DBG section with Python source lines.
	DebugInfo bool

	// ModulePaths lists directories searched for imported project modules.
	ModulePaths []string
}

// Check parses src and reports syntax errors. It does not generate bytecode.
func Check(filename string, src []byte) error {
	_, err := frontend.Parse(filename, src)
	return err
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
	mod, err := frontend.Parse(opts.FilePath, src)
	if err != nil {
		return nil, err
	}
	return compiler.Compile(ctx, mod, opts.FilePath, src, compiler.Options{DebugInfo: opts.DebugInfo})
}
