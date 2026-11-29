// Command py2mrb compiles Python 3 source to mruby 4.0.0 bytecode.
//
// The compiler is not implemented yet. This command currently provides the
// version and help output and reports that compilation is unavailable.
package main

import (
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

	var version bool
	fs.BoolVar(&version, "version", false, "print version information")
	fs.BoolVar(&version, "v", false, "print version information")

	if err := fs.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return 0
		}
		return 2
	}

	if version {
		fmt.Fprintf(stdout, "py2mrb %s\n", py2mrb.Version)
		fmt.Fprintf(stdout, "target: %s\n", py2mrb.Target)
		return 0
	}

	if fs.NArg() == 0 {
		usage(stderr)
		return 2
	}

	fmt.Fprintln(stderr, "py2mrb: the compiler is not implemented yet; see docs/roadmap.md")
	return 1
}

func usage(w io.Writer) {
	fmt.Fprint(w, `usage: py2mrb [options] program.py

py2mrb compiles a subset of Python 3 to mruby 4.0.0 bytecode.
The compiler is not implemented yet; see docs/roadmap.md.

options:
  -v, --version   print version information
  -h, --help      print this help
`)
}
