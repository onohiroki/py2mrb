// Package frontend parses Python source into the CPython-compatible AST
// consumed by the py2mrb compiler.
//
// The default implementation is github.com/ludo-technologies/grove, a pure-Go
// recursive-descent parser. It targets the Python 3.13 grammar and reproduces
// CPython's ast.parse output, including node fields and source positions. See
// docs/adr/0002-pure-go-frontend.md for the parser decision.
package frontend

import (
	"fmt"

	"github.com/ludo-technologies/grove/python/ast"
	"github.com/ludo-technologies/grove/python/parser"
)

// Parser parses a Python module.
//
// Implementations must be safe for concurrent use: each call parses one
// source buffer without shared mutable state.
type Parser interface {
	Parse(filename string, src []byte) (*ast.Module, error)
}

// Grove is the default parser. It is stateless.
type Grove struct{}

// Parse parses src as a Python module and prefixes errors with filename.
func (Grove) Parse(filename string, src []byte) (*ast.Module, error) {
	mod, err := parser.Parse(src)
	if err != nil {
		if filename != "" {
			return nil, fmt.Errorf("%s:%w", filename, err)
		}
		return nil, err
	}
	return mod, nil
}

// Parse parses src with the default parser.
func Parse(filename string, src []byte) (*ast.Module, error) {
	return Grove{}.Parse(filename, src)
}
