// Package py2mrb compiles a practical subset of Python 3 to mruby 4.1.1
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
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/onohiroki/go-mrbc/bytecode"
	"github.com/onohiroki/py2mrb/frontend"
	"github.com/onohiroki/py2mrb/internal/compiler"
)

const (
	// Version is the py2mrb release version.
	Version = "0.3.4"

	// Target describes the bytecode target.
	Target = "mruby 4.1.1 / RITE 04.00"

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

	// Runtime is compiled runtime bytecode (pylib.mrb) embedded into the
	// generated program. When empty, the program requires the runtime to be
	// loaded externally.
	Runtime []byte
}

// Check parses src and reports syntax errors. It does not generate bytecode.
func Check(filename string, src []byte) error {
	_, err := frontend.Parse(filename, src)
	return err
}

// Compile parses src and lowers it to an mruby irep.
//
// The returned irep can be serialized with py2mrb.DumpBinary (which stamps the
// PY2M compiler name and META section) or bytecode.DumpBinary, or passed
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
	return compiler.Compile(ctx, mod, opts.FilePath, src, compiler.Options{
		DebugInfo:  opts.DebugInfo,
		LoadModule: projectLoader(opts),
		Runtime:    opts.Runtime,
	})
}

// CompileModule parses src and lowers it to an mruby irep for the importable
// precompiled module name. Executing the returned irep runs the module body
// once and registers the module with the embedded PyHostBridge runtime, so a
// separately compiled program can import name without the module's Python
// source at compile time or run time.
func CompileModule(ctx context.Context, name string, src []byte, opts Options) (*bytecode.Irep, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if !compiler.ValidModuleName(name) {
		return nil, fmt.Errorf("py2mrb: invalid module name %q", name)
	}
	mod, err := frontend.Parse(opts.FilePath, src)
	if err != nil {
		return nil, err
	}
	return compiler.CompileModule(ctx, mod, name, opts.FilePath, src, compiler.Options{
		DebugInfo:  opts.DebugInfo,
		LoadModule: projectLoader(opts),
		Runtime:    opts.Runtime,
	})
}

// CompileBytes parses src, lowers it to an mruby irep, and serializes it as a
// RITE 04.00 binary stamped with py2mrb's compiler name and META metadata.
func CompileBytes(ctx context.Context, src []byte, opts Options) ([]byte, error) {
	irep, err := Compile(ctx, src, opts)
	if err != nil {
		return nil, err
	}
	return DumpBinary(irep, DumpOptions{
		DebugInfo:       opts.DebugInfo,
		RuntimeEmbedded: len(opts.Runtime) > 0,
	})
}

// CompileModuleBytes is CompileModule followed by DumpBinary. The META
// metadata records compiler=py2mrb and module=name.
func CompileModuleBytes(ctx context.Context, name string, src []byte, opts Options) ([]byte, error) {
	irep, err := CompileModule(ctx, name, src, opts)
	if err != nil {
		return nil, err
	}
	return DumpBinary(irep, DumpOptions{
		DebugInfo:       opts.DebugInfo,
		RuntimeEmbedded: len(opts.Runtime) > 0,
		ModuleName:      name,
	})
}

func projectLoader(opts Options) compiler.LoadModule {
	dirs := make([]string, 0, len(opts.ModulePaths)+1)
	if opts.FilePath != "" {
		dirs = append(dirs, filepath.Dir(opts.FilePath))
	}
	dirs = append(dirs, opts.ModulePaths...)
	return func(name string) ([]byte, string, error) {
		if name == "" {
			return nil, "", fmt.Errorf("empty module name")
		}
		rel := filepath.FromSlash(strings.ReplaceAll(name, ".", "/"))
		for _, dir := range dirs {
			candidates := []string{
				filepath.Join(dir, rel+".py"),
				filepath.Join(dir, rel, "__init__.py"),
			}
			for _, path := range candidates {
				src, err := os.ReadFile(path)
				if err == nil {
					return src, path, nil
				}
				if !os.IsNotExist(err) {
					return nil, path, err
				}
			}
		}
		return nil, "", fmt.Errorf("%w: module %q not found in %s", compiler.ErrModuleNotFound, name, strings.Join(dirs, ", "))
	}
}
