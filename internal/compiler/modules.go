package compiler

import (
	"errors"
	"fmt"
	"path/filepath"
	"strings"

	"github.com/ludo-technologies/grove/python/ast"
	"github.com/ludo-technologies/grove/python/parser"
	"github.com/ludo-technologies/grove/python/token"
)

// ErrModuleNotFound reports that a project module was not found. The compiler
// falls back to a runtime import so feature checks and optional modules can
// raise ImportError at run time.
var ErrModuleNotFound = errors.New("module not found")

// LoadModule reads a Python module by dotted name. The returned source must be
// UTF-8. path is used for diagnostics.
type LoadModule func(name string) (src []byte, path string, err error)

type moduleUnit struct {
	name   string
	prefix string
	path   string
	src    []byte
	mod    *ast.Module
	info   *programInfo
}

func modulePrefix(name string) string {
	safe := strings.NewReplacer(".", "_", "-", "_", "/", "_").Replace(name)
	return "__py_" + safe + "__"
}

func (c *Compiler) loadProject(entry *ast.Module) error {
	if c.opts.LoadModule == nil {
		return nil
	}
	c.loading = make(map[string]bool)
	if err := c.scanModuleImports(entry, "__main__"); err != nil {
		return err
	}
	return nil
}

func (c *Compiler) scanModuleImports(mod *ast.Module, current string) error {
	for _, stmt := range mod.Body {
		if err := c.scanStmtImports(stmt, current); err != nil {
			return err
		}
	}
	return nil
}

func (c *Compiler) scanStmtImports(stmt ast.Stmt, current string) error {
	switch s := stmt.(type) {
	case *ast.Import:
		for _, alias := range s.Names {
			if err := c.ensureModule(alias.Name); err != nil {
				return err
			}
		}
	case *ast.ImportFrom:
		if s.Level > 0 {
			base, err := relativeBase(current, c.moduleIsPackage(current), s.Level)
			if err != nil {
				return c.errorAt(s.Pos(), "%v", err)
			}
			if s.Module != "" {
				resolved := base
				if resolved != "" {
					resolved += "."
				}
				resolved += s.Module
				if !isStdlibModule(resolved) {
					if err := c.ensureModule(resolved); err != nil {
						return err
					}
				}
			} else {
				for _, alias := range s.Names {
					resolved := base
					if resolved != "" {
						resolved += "."
					}
					resolved += alias.Name
					_ = c.ensureModule(resolved)
				}
			}
			return nil
		}
		if s.Module != "" && !isStdlibModule(s.Module) {
			if err := c.ensureModule(s.Module); err != nil {
				return err
			}
		}
	case *ast.FunctionDef:
		for _, st := range s.Body {
			if err := c.scanStmtImports(st, current); err != nil {
				return err
			}
		}
	case *ast.ClassDef:
		for _, st := range s.Body {
			if err := c.scanStmtImports(st, current); err != nil {
				return err
			}
		}
	case *ast.If:
		for _, st := range s.Body {
			if err := c.scanStmtImports(st, current); err != nil {
				return err
			}
		}
		for _, st := range s.OrElse {
			if err := c.scanStmtImports(st, current); err != nil {
				return err
			}
		}
	case *ast.While:
		for _, st := range s.Body {
			if err := c.scanStmtImports(st, current); err != nil {
				return err
			}
		}
		for _, st := range s.OrElse {
			if err := c.scanStmtImports(st, current); err != nil {
				return err
			}
		}
	case *ast.For:
		for _, st := range s.Body {
			if err := c.scanStmtImports(st, current); err != nil {
				return err
			}
		}
		for _, st := range s.OrElse {
			if err := c.scanStmtImports(st, current); err != nil {
				return err
			}
		}
	case *ast.Try:
		for _, st := range s.Body {
			if err := c.scanStmtImports(st, current); err != nil {
				return err
			}
		}
		for _, h := range s.Handlers {
			for _, st := range h.Body {
				if err := c.scanStmtImports(st, current); err != nil {
					return err
				}
			}
		}
		for _, st := range s.OrElse {
			if err := c.scanStmtImports(st, current); err != nil {
				return err
			}
		}
		for _, st := range s.FinalBody {
			if err := c.scanStmtImports(st, current); err != nil {
				return err
			}
		}
	case *ast.With:
		for _, st := range s.Body {
			if err := c.scanStmtImports(st, current); err != nil {
				return err
			}
		}
	case *ast.Match:
		for _, clause := range s.Cases {
			for _, st := range clause.Body {
				if err := c.scanStmtImports(st, current); err != nil {
					return err
				}
			}
		}
	}
	return nil
}

func (c *Compiler) moduleIsPackage(name string) bool {
	if info, ok := c.modules[name]; ok {
		return info.IsPackage
	}
	return false
}

func relativeBase(current string, isPackage bool, level int) (string, error) {
	if current == "" || current == "__main__" {
		return "", fmt.Errorf("attempted relative import with no known parent package")
	}
	parts := strings.Split(current, ".")
	keep := len(parts) - level
	if isPackage {
		keep++
	}
	if keep < 0 {
		return "", fmt.Errorf("attempted relative import beyond top-level package")
	}
	if keep == 0 {
		return "", nil
	}
	return strings.Join(parts[:keep], "."), nil
}

func (c *Compiler) ensureModule(name string) error {
	if name == "" || isStdlibModule(name) {
		return nil
	}
	if c.loading[name] {
		return c.errorAt(token.Position{}, "import cycle involving %q", name)
	}
	if _, ok := c.modules[name]; ok {
		return nil
	}
	if c.opts.LoadModule == nil {
		return c.errorAt(token.Position{}, "project import %q requires a module loader", name)
	}
	c.loading[name] = true
	defer delete(c.loading, name)
	src, path, err := c.opts.LoadModule(name)
	if err != nil {
		if errors.Is(err, ErrModuleNotFound) {
			return nil
		}
		return c.errorAt(token.Position{}, "cannot load module %q: %v", name, err)
	}
	mod, err := parser.Parse(src)
	if err != nil {
		return fmt.Errorf("%s: %w", path, err)
	}
	info := collectProgramInfo(mod, name, modulePrefix(name))
	info.IsPackage = filepath.Base(path) == "__init__.py"
	c.modules[name] = info
	if err := c.scanModuleImports(mod, name); err != nil {
		return err
	}
	c.units = append(c.units, &moduleUnit{
		name:   name,
		prefix: info.Prefix,
		path:   path,
		src:    src,
		mod:    mod,
		info:   info,
	})
	return nil
}
