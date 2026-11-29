// Command py2mrb compiles Python 3 source to mruby 4.0.0 bytecode.
//
// The code generator is not implemented yet. The command currently supports
// syntax checking (-c), version output, and parsing diagnostics.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"

	"github.com/onohiroki/py2mrb"
)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("py2mrb", flag.ContinueOnError)
	fs.SetOutput(stderr)
	fs.Usage = func() { usage(stderr) }

	var version, check bool
	fs.BoolVar(&version, "version", false, "print version information")
	fs.BoolVar(&version, "v", false, "print version information")
	fs.BoolVar(&check, "c", false, "check syntax only")

	if err := fs.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return 0
		}
		return 2
	}

	if version {
		fmt.Fprintf(stdout, "py2mrb %s\n", py2mrb.Version)
		fmt.Fprintf(stdout, "target: %s\n", py2mrb.Target)
		fmt.Fprintf(stdout, "grammar: %s\n", py2mrb.Grammar)
		return 0
	}

	if fs.NArg() == 0 {
		usage(stderr)
		return 2
	}
	if fs.NArg() > 1 {
		fmt.Fprintln(stderr, "py2mrb: only one program file is supported")
		return 2
	}

	path := fs.Arg(0)
	src, err := os.ReadFile(path)
	if err != nil {
		fmt.Fprintf(stderr, "py2mrb: %v\n", err)
		return 1
	}

	if check {
		if err := py2mrb.Check(path, src); err != nil {
			fmt.Fprintf(stderr, "py2mrb: %v\n", err)
			return 1
		}
		return 0
	}

	_, err = py2mrb.Compile(context.Background(), src, py2mrb.Options{FilePath: path})
	if errors.Is(err, py2mrb.ErrNotImplemented) {
		fmt.Fprintln(stderr, "py2mrb: syntax OK; the code generator is not implemented yet")
		return 1
	}
	if err != nil {
		fmt.Fprintf(stderr, "py2mrb: %v\n", err)
		return 1
	}
	return 0
}

func usage(w io.Writer) {
	fmt.Fprint(w, `usage: py2mrb [options] program.py

py2mrb compiles a subset of Python 3 to mruby 4.0.0 bytecode.
The code generator is not implemented yet; -c checks syntax.

options:
  -c              check syntax only
  -v, --version   print version information
  -h, --help      print this help
`)
}
