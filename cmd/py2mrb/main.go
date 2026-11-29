// Command py2mrb compiles Python 3 source to mruby 4.0.0 bytecode.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"

	"github.com/onohiroki/go-mrbc/bytecode"
	"github.com/onohiroki/py2mrb"
)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("py2mrb", flag.ContinueOnError)
	fs.SetOutput(stderr)
	fs.Usage = func() { usage(stderr) }

	var version, check, debug bool
	var out string
	fs.BoolVar(&version, "version", false, "print version information")
	fs.BoolVar(&version, "v", false, "print version information")
	fs.BoolVar(&check, "c", false, "check syntax only")
	fs.BoolVar(&debug, "g", false, "emit debug information")
	fs.StringVar(&out, "o", "", "write bytecode to FILE (- for stdout)")

	if err := fs.Parse(normalizeArgs(args)); err != nil {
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

	opts := py2mrb.Options{FilePath: path, DebugInfo: debug}
	if check {
		if err := py2mrb.Check(path, src); err != nil {
			fmt.Fprintf(stderr, "py2mrb: %v\n", err)
			return 1
		}
		return 0
	}

	irep, err := py2mrb.Compile(context.Background(), src, opts)
	if err != nil {
		fmt.Fprintf(stderr, "py2mrb: %v\n", err)
		return 1
	}
	binary, err := bytecode.DumpBinaryWithOptions(irep, bytecode.DumpOptions{DebugInfo: debug})
	if err != nil {
		fmt.Fprintf(stderr, "py2mrb: %v\n", err)
		return 1
	}

	if out == "-" {
		if _, err := stdout.Write(binary); err != nil {
			fmt.Fprintf(stderr, "py2mrb: %v\n", err)
			return 1
		}
		return 0
	}
	if out == "" {
		out = strings.TrimSuffix(path, filepath.Ext(path)) + ".mrb"
	}
	if err := os.WriteFile(out, binary, 0o644); err != nil {
		fmt.Fprintf(stderr, "py2mrb: %v\n", err)
		return 1
	}
	return 0
}

func normalizeArgs(args []string) []string {
	out := make([]string, 0, len(args))
	for _, arg := range args {
		if strings.HasPrefix(arg, "-o") && arg != "-o" && !strings.HasPrefix(arg, "--") {
			out = append(out, "-o", arg[2:])
			continue
		}
		out = append(out, arg)
	}
	return out
}

func usage(w io.Writer) {
	fmt.Fprint(w, `usage: py2mrb [options] program.py

py2mrb compiles a subset of Python 3 to mruby 4.0.0 bytecode.

options:
  -c              check syntax only
  -g              emit debug information
  -o FILE         write bytecode to FILE (- for stdout)
  -v, --version   print version information
  -h, --help      print this help
`)
}
