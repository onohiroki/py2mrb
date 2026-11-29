# py2mrb

**py2mrb** compiles a practical subset of **Python 3** to **mruby 4.0.0
bytecode** (RITE 04.00). It is the Python front end of the pure-Go mruby
toolchain:

| Repository | Role | Input | Output |
| --- | --- | --- | --- |
| [`go-mrbc`](https://github.com/onohiroki/go-mrbc) | Ruby compiler | Ruby source | RITE 04.00 |
| [`go-mrbvm`](https://github.com/onohiroki/go-mrbvm) | mruby VM | RITE 04.00 | program behavior |
| **py2mrb** | Python compiler | Python source | RITE 04.00 |

The compiler is written in Go. It emits bytecode directly; no Ruby source is
generated in the normal pipeline.

> **Status: design phase.** The compiler is not implemented yet. This
> repository contains the architecture, the semantics specification, the
> roadmap, and a buildable skeleton. `py2mrb --version` works; compiling a
> program reports that the compiler is not implemented.

## Why

- **A second macro language for the Go mruby stack.** `go-mrbc` and
  `go-mrbvm` make it possible to embed mruby scripts in Go applications
  without C. py2mrb adds Python as another source language for the same
  runtime.
- **Compile once, ship bytecode.** Programs are compiled ahead of time to
  `.mrb` files. The runtime needs neither CPython nor a Python parser.
- **One runtime contract.** Generated code uses the same RITE 04.00
  container, opcodes, and object model as Ruby code compiled by `go-mrbc`.
- **Python semantics are explicit.** Truthiness, equality, slicing, numeric
  promotion, and iteration differ from Ruby. py2mrb lowers them through a
  small runtime library (`Py.*`) instead of relying on Ruby behavior.

## Pipeline

```text
Python source
    |
    v
CPython ast  (v0 frontend; JSON; see docs/adr/0001-python-frontend.md)
    |
    v
py2mrb frontend
    |  AST normalization, scope and binding analysis,
    |  class/attribute analysis, import resolution
    v
py2mrb IR
    |  small, Python-specific, stable for golden tests
    v
py2mrb code generator
    |  register allocation, ENTER/SEND lowering,
    |  labels, catch handlers, debug lines
    v
bytecode.Irep  (github.com/onohiroki/go-mrbc/bytecode)
    |
    v
RITE 04.00 (.mrb)
    |
    +-----------------------------+
    |                             |
    v                             v
go-mrbvm                      mruby 4.0.0
(pure-Go VM)                  (reference VM)
```

At run time, the generated program is loaded together with a small Ruby
runtime library, `runtime/pylib`, which implements the `Py` helpers and
Python object types (exceptions, tuples, dicts, sets).

## Direct bytecode, not generated Ruby

py2mrb lowers Python to mruby bytecode itself:

- It imports only `go-mrbc/bytecode`, the shared RITE model and instruction
  codec. It does not depend on `go-mrbc`'s Ruby parser or compiler.
- Python semantics are implemented in the lowering and the `Py` runtime,
  rather than being delegated to Ruby methods with different behavior.
- The generated `.mrb` runs on `go-mrbvm` and on C mruby 4.0.0 without a
  Python installation.
- A Ruby-source backend may be added as a **test oracle**, but it is not the
  production pipeline.

## Goals

- Compile a practical subset of Python 3 with behavior that matches CPython
  on that subset.
- Emit RITE 04.00 bytecode accepted by both `go-mrbvm` and mruby 4.0.0.
- Reject unsupported syntax with a clear, located compile error instead of
  silently miscompiling it.
- Keep the compiler a single static Go binary with no cgo.
- Compile closed-world programs: an entry module plus the project modules it
  imports, resolved at compile time.
- Make the shared bytecode contract with `go-mrbc` / `go-mrbvm` explicit and
  tested.

## Non-goals

- Full CPython compatibility: metaclasses, the descriptor protocol, C
  extensions, async/await, threads, `eval`/`exec`, dynamic imports, and the
  complete standard library are out of scope.
- Running Python source at run time. py2mrb is an ahead-of-time compiler, not
  an interpreter.
- Byte-for-byte parity with `mrbc`. The reference for behavior is CPython;
  the reference for bytecode validity is `go-mrbvm` and mruby 4.0.0.
- Performance work before correctness. The first backend emits
  straightforward bytecode, like `go-mrbc` does.

## Planned language support

The **v0.1 target** is the subset below. Milestones and exit criteria are in
[docs/roadmap.md](docs/roadmap.md).

| Area | v0.1 target |
| --- | --- |
| Expressions | literals, names, arithmetic, comparisons, boolean operators, calls, attributes, subscripts, f-strings |
| Statements | assignment (including unpacking and augmented assignment), `if`/`elif`/`else`, `while`, `for`, `break`, `continue`, `pass`, `del`, `assert` |
| Functions | `def`, positional/default/keyword/`*args`/`**kwargs`, `return`, recursion, closures, `lambda`, `nonlocal` |
| Data | `int` (arbitrary precision), `float`, `bool`, `None`, `str`, `list`, `tuple`, `dict`, `set`, slicing |
| Comprehensions | list, dict, set, and generator expressions |
| Objects | classes, single inheritance, instance/class attributes, methods, `__init__` and common dunder methods |
| Decorators | `@staticmethod`, `@classmethod`, `@property`; other decorators deferred |
| Exceptions | `try`/`except`/`else`/`finally`, `raise`, built-in exception hierarchy |
| Iteration | `for`, `range`, `enumerate`, `zip`, `map`, `filter`, user-defined `__iter__`/`__next__` |
| Generators | `yield`, `yield from` |
| Modules | project modules with `import`/`from ... import`, selected standard modules (`math`, `sys`) |
| Builtins | the subset listed in [docs/semantics.md](docs/semantics.md) |

Explicitly deferred beyond v0.1: multiple inheritance and C3 MRO, decorators
other than `staticmethod`/`classmethod`/`property`, `match`, `with`,
metaclasses, async, threads, and most of the standard library.

## Example

```python
# examples/hello.py
def greet(name):
    print(f"hello, {name}")

for name in ["alice", "bob"]:
    greet(name)
```

Planned usage:

```sh
py2mrb -o hello.mrb examples/hello.py
gomruby -r runtime/pylib/pylib.mrb hello.mrb
# hello, alice
# hello, bob
```

The same file can be run by the reference VM:

```sh
mruby -r runtime/pylib/pylib.mrb hello.mrb
```

These commands do not work yet; the compiler is not implemented.

## Planned CLI

```text
py2mrb [switches] program.py

  -o FILE        write bytecode to FILE (default: program.mrb, - for stdout)
  -c             check only; do not write bytecode
  -g             emit debug information (source lines)
  -I DIR         add DIR to the project module search path
  --python PATH  select the CPython interpreter for the frontend
  --dump-pyast   print the CPython AST as JSON
  --dump-ast     print the normalized Python AST
  --dump-ir      print the py2mrb IR
  --dump-asm     print the generated instruction sequence
  -v, --version  print version information
```

The CLI will follow `mrbc` conventions where they apply, including the
attached `-oFILE` form and `-` for standard output.

## Planned Go API

```go
import (
    "context"

    "github.com/onohiroki/go-mrbc/bytecode"
    "github.com/onohiroki/py2mrb"
)

irep, err := py2mrb.Compile(ctx, source, py2mrb.Options{FilePath: "macro.py"})
if err != nil {
    // Compile errors carry file, line, and column.
}

binary, err := bytecode.DumpBinary(irep)
```

For an embedded macro, compile at build time, commit the `.mrb`, and embed it:

```go
//go:embed macro.mrb
var macro []byte
```

Execution uses `go-mrbvm`; the compiler is not linked into the application.

## Relationship to go-mrbc and go-mrbvm

```text
Python source ──▶ py2mrb ──▶ RITE 04.00 ──▶ go-mrbvm
                                      └──▶ mruby 4.0.0 (reference)

Ruby source   ──▶ go-mrbc ─▶ RITE 04.00 ──▶ go-mrbvm
```

```text
py2mrb  ----imports----> go-mrbc/bytecode
py2mrb  ----no import---> go-mrbc/internal/*
py2mrb  ----no import---> go-mrbvm
```

`go-mrbc`'s frontend and compiler are internal and Ruby-specific, so py2mrb
does not reuse them. The shared contract is the bytecode package. The
dependency direction stays one-way: compilers produce bytecode; the VM
consumes it.

## Repository layout

```text
py2mrb/
├── py2mrb.go          public API (skeleton in M0)
├── cmd/py2mrb/        command-line interface (skeleton in M0)
├── frontend/          CPython AST bridge and AST model (planned)
├── internal/
│   ├── syntax/        normalized Python AST (planned)
│   ├── analyze/       scopes, bindings, classes, imports (planned)
│   ├── ir/            small Python-specific IR (planned)
│   ├── codegen/       IR -> bytecode.Irep (planned)
│   └── pyast/         CPython JSON decoder (planned)
├── runtime/pylib/     Ruby implementation of Py.* helpers (planned)
├── cmd/pycompat/      differential runner against CPython (planned)
├── examples/
├── testdata/          conformance programs and golden files (planned)
├── docs/
└── third_party/
```

## Documentation

- [Architecture](docs/architecture.md)
- [Python to mruby semantics](docs/semantics.md)
- [Roadmap](docs/roadmap.md)
- [Testing](docs/testing.md)
- [ADR 0001: Python frontend](docs/adr/0001-python-frontend.md)
- [Implementation plan (Japanese)](docs/implementation-plan.ja.md)
- [日本語の概要](README.ja.md)

## Requirements

- Go 1.24 or newer
- Python 3.12 or newer for the v0 frontend (not needed to run compiled
  programs)
- `go-mrbvm` v0.1.6 or newer for execution tests
- mruby 4.0.0 (`mruby`, `mrbc`) for reference tests
- A VM with arbitrary-precision integers for large Python `int` values
  (`go-mrbvm` supports them; C mruby needs the bigint gem)

## Development

```sh
make build     # build bin/py2mrb
make test      # go test ./...
make check     # gofmt, go vet, go test
```

At M0, `make check` validates the skeleton and documentation only.

## Author

Created and maintained by [onohiroki](https://github.com/onohiroki).

## License

The original source code and documentation in this repository are licensed
under the **MIT License**; see [LICENSE](LICENSE).

The compiler links [`go-mrbc`](https://github.com/onohiroki/go-mrbc)'s
`bytecode` package (MIT). CPython (PSF-2.0) is invoked as a parser and test
oracle but is not linked or redistributed. See
[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) and
[NOTICE](NOTICE).

`.mrb` files generated from user Python programs are not claimed by this
project's MIT License. Their licensing is determined by the input program and
the user's own distribution terms.
