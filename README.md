# py2mrb

**py2mrb** compiles a practical subset of **Python 3** to **mruby 4.1.1
bytecode** (RITE 04.00). It is the Python front end of the pure-Go mruby
toolchain:

| Repository | Role | Input | Output |
| --- | --- | --- | --- |
| [`go-mrbc`](https://github.com/onohiroki/go-mrbc) | Ruby compiler | Ruby source | RITE 04.00 |
| [`go-mrbvm`](https://github.com/onohiroki/go-mrbvm) | mruby VM | RITE 04.00 | program behavior |
| **py2mrb** | Python compiler | Python source | RITE 04.00 |

The compiler is written in Go, including the parser. Python source is parsed
by [`grove`](https://github.com/ludo-technologies/grove), a pure-Go
recursive-descent parser that reproduces CPython's `ast` for the **Python
3.13** grammar, with full source positions. py2mrb emits bytecode directly;
no Ruby source is generated in the normal pipeline.

> **Status: core M1–M4 features are implemented.** py2mrb compiles a
> substantial Python 3.13 subset to RITE 04.00 and runs the result on both
> `go-mrbvm` and mruby 4.1.1. The repository includes a conformance corpus, a
> CPython parse gate, a MicroPython test-suite baseline, and an initial CPython
> unittest runner. Generators, basic `match`, project imports, and binary data
> (`bytes`/`bytearray`/`memoryview`), keyword arguments, decorators, relative
> imports, and a host-module bridge are implemented; full multiple-inheritance
> MRO, complex numbers, async, and the wider standard library are still
> deferred.

## Why

- **A second macro language for the Go mruby stack.** `go-mrbc` and
  `go-mrbvm` make it possible to embed mruby scripts in Go applications
  without C. py2mrb adds Python as another source language for the same
  runtime.
- **Compile once, ship bytecode.** Programs are compiled ahead of time to
  `.mrb` files. The runtime needs neither CPython nor a Python parser.
- **Pure Go end to end.** The compiler, parser, and bytecode writer build
  without cgo and without an interpreter process.
- **One runtime contract.** Generated code uses the same RITE 04.00
  container, opcodes, and object model as Ruby code compiled by `go-mrbc`.
- **Python semantics are explicit.** Truthiness, equality, slicing, numeric
  promotion, and iteration differ from Ruby. py2mrb lowers them through a
  small runtime library (`Py.*`) instead of relying on Ruby behavior.

## Macro-language profile

py2mrb targets embedded macro scripts, not general-purpose Python
applications. The profile is deliberately closed-world:

**Excluded by policy**

- `eval`, `exec`, `compile`, `globals`, `locals`, frame introspection
- `__import__`, `importlib`, imports computed from strings
- third-party packages and C extensions
- threads, processes, async/await, and other concurrency
- network access, subprocesses, and unmediated OS access
- `pickle`, `ctypes`, `gc`, and interpreter-internal modules

**Included where feasible**

- the broad expression and statement grammar of Python 3.13
- functions, closures, classes, exceptions, comprehensions, generators,
  decorators, context managers, and basic pattern matching
- a small standard-module set, with file and standard I/O mediated by
  `go-mrbvm`'s capability policy

Unsupported constructs are rejected with a located compile error, not
silently miscompiled.

## Pipeline

```text
Python source
    |
    v
grove  (pure-Go parser; CPython-compatible AST; Python 3.13 grammar)
    |
    v
py2mrb analysis
    |  scopes and bindings, class and attribute analysis,
    |  import graph, builtin resolution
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
go-mrbvm                      mruby 4.1.1
(pure-Go VM)                  (reference VM)
```

At run time, the generated program is loaded together with a small Ruby
runtime library, `runtime/pylib`, which implements the `Py` helpers and
Python object types (exceptions, tuples, dicts, sets).

## Direct bytecode, not generated Ruby

py2mrb lowers Python to mruby bytecode itself:

- For the bytecode contract it imports only `go-mrbc/bytecode`, the shared
  RITE model and instruction codec; the parser is a separate pure-Go
  dependency. It does not depend on `go-mrbc`'s Ruby parser or compiler.
- Python semantics are implemented in the lowering and the `Py` runtime,
  rather than being delegated to Ruby methods with different behavior.
- The generated `.mrb` runs on `go-mrbvm` and on C mruby 4.1.1 without a
  Python installation.
- A Ruby-source backend may be added as a **test oracle**, but it is not the
  production pipeline.

## Parser

The frontend is a thin adapter over `grove`. It is pinned by module version
and hidden behind `frontend.Parser`, so the compiler does not depend on the
parser's internal structure beyond the CPython-compatible AST.

- **Grammar:** Python 3.13. Python 3.14-only syntax (t-strings and PEP 758
  paren-less `except` tuples) is rejected until the parser supports it; the
  error is reported at the source position.
- **Positions:** line, UTF-8 byte column, and end positions match CPython's
  `ast` contract.
- **Validation:** the upstream project compares its AST with CPython's across
  the standard library. py2mrb adds its own gate that parses every parseable
  file in the CPython 3.13 test suite (see [docs/testing.md](docs/testing.md)).
- **Concurrency:** parsing is stateless and safe to call concurrently.

See [ADR 0002](docs/adr/0002-pure-go-frontend.md) for the parser comparison
and the reasons `grove` was chosen over `gopapy`, `gpython`, and a CPython
subprocess.

## Goals

- Compile a practical subset of Python 3 with behavior that matches CPython
  on that subset.
- Emit RITE 04.00 bytecode accepted by both `go-mrbvm` and mruby 4.1.1.
- Reject unsupported syntax with a clear, located compile error instead of
  silently miscompiling it.
- Keep the compiler a single static Go binary with no cgo and no runtime
  Python dependency.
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
  the reference for bytecode validity is `go-mrbvm` and mruby 4.1.1.
- Performance work before correctness. The first backend emits
  straightforward bytecode, like `go-mrbc` does.

## Language support

The current compiler implements:

| Area | Status |
| --- | --- |
| Expressions | literals, names, arithmetic, comparisons, boolean operators, calls, attributes, subscripts, slicing, f-strings |
| Statements | assignment (including unpacking and augmented assignment), `if`/`elif`/`else`, `while`, `for`, `for`/`else`, `while`/`else`, `break`, `continue`, `pass`, `del`, `assert` |
| Functions | `def`, positional/default/`*args`/keyword-only/`**kwargs` parameters, `*args`/`**kwargs` calls, `return`, recursion, closures, `nonlocal`, `lambda` |
| Data | arbitrary-precision `int`, `float`, `bool`, `None`, `str`, `bytes`, `bytearray`, `memoryview`, `list`, `tuple`, `dict`, `set`, `frozenset`, slicing, list/dict/set comprehensions |
| Objects | classes, single inheritance, instance/class attributes, methods, `__init__` and common dunder methods, `super()` for the current method |
| Decorators | arbitrary function/class/method decorators, `@staticmethod`, `@classmethod`, `@property` (getter/setter/deleter) |
| Context managers | `with`, `__enter__`, `__exit__`, exception suppression |
| Exceptions | `try`/`except`/`else`/`finally`, `raise`, built-in exception hierarchy |
| Pattern matching | `match`/`case` literals, singletons, captures, sequence/mapping patterns, keyword class patterns, `|`, guards |
| Generators | generator functions with `yield`/`yield from`; generator expressions are eager iterators |
| Iteration | `for` over sequences, `range`, `enumerate`, `zip`, `map`, `filter`, `reversed` |
| Modules | project modules and relative imports, precompiled host modules (`py2mrb -m NAME`), `math`, `sys`, `os`, `string`, `random`, `bisect`, `struct`, `json`, `itertools`, `functools`, `enum`, `datetime`, `re`, `traceback`, `unittest`, `test.support`, host modules, and runtime shims (`gc`, `io`, `array`, `collections`, `time`, `errno`, `ubinascii`, ...) |
| Builtins | the subset listed in [docs/semantics.md](docs/semantics.md) |

Deferred: match rest/positional-class patterns, multiple-inheritance MRO
beyond the first base, `import *`, complex numbers, async, threads, and most
of the standard library.

Known divergences include CPython's 17-digit shortest float repr (the runtime
uses the VM's shorter representation), printed forms of iterator objects
(`reversed`, `map`, `filter`, `enumerate`, `zip`), eager generator
expressions, and the lack of CPython-style traceback formatting.

## Example

```python
# examples/hello.py
def greet(name):
    print(f"hello, {name}")

for name in ["alice", "bob"]:
    greet(name)
```

Compile and run:

```sh
GOMRBC=/path/to/gomrbc make pylib build
bin/py2mrb -o hello.mrb examples/hello.py
gomruby hello.mrb
# hello, alice
# hello, bob
```

The same `.mrb` runs on the reference VM without loading a runtime library:

```sh
mruby hello.mrb
```

`py2mrb` embeds `runtime/pylib/pylib.mrb` into the generated program as a
child irep. The runtime is therefore a **compile-time** input, not a runtime
dependency. Use `-no-runtime` to produce a program that requires
`mruby -r pylib.mrb` explicitly, or `-runtime FILE` to select another runtime
build.

## CLI

```text
py2mrb [switches] program.py

  -o FILE        write bytecode to FILE (default: program.mrb, - for stdout)
  -m NAME        compile as an importable precompiled module
  -I DIR         add DIR to the project module search path (repeatable)
  -c             check syntax only
  -g             emit debug information (source lines)
  -runtime FILE  embed runtime bytecode (default: runtime/pylib/pylib.mrb)
  -no-runtime    do not embed the runtime (requires pylib.mrb at run time)
  -v, --version  print version information
```

`-oFILE` is accepted as an alias for `-o FILE`. The AST/IR/assembly dump
switches are planned. The implemented switches follow `mrbc` conventions where
they apply.

A precompiled module is compiled with `-m NAME` and loaded into the same VM
before the program that imports it; see
[Embedding and host modules](docs/embedding.md#precompiled-python-modules).

## Go API

```go
import (
    "context"

    "github.com/onohiroki/py2mrb"
)

if err := py2mrb.Check("macro.py", source); err != nil {
    // Syntax error with file, line, and column.
}

binary, err := py2mrb.CompileBytes(ctx, source, py2mrb.Options{
    FilePath: "macro.py",
    Runtime:  pylib, // optional embedded runtime bytecode
})

// Compile an importable module that registers itself in PyHostBridge on run.
moduleBinary, err := py2mrb.CompileModuleBytes(ctx, "rayweave", moduleSource, py2mrb.Options{
    FilePath: "rayweave.py",
})
```

`CompileBytes` and `CompileModuleBytes` write the compiler name `PY2M` into the
RITE header and append a generic `META` section describing the language and
runtime requirement (`language=python`, `requires=pylib`, `embedded=pylib` when
the runtime is embedded, and `module=NAME` for `-m` modules). Hosts can call
`py2mrb.ReadMetadata(data)` to inspect those fields before executing the
bytecode; see [Bytecode metadata](docs/embedding.md#bytecode-metadata).

`Compile` and `CompileModule` still return a `*bytecode.Irep` for direct use
with `go-mrbvm`; serialize them with `py2mrb.DumpBinary` when the header and
`META` section are wanted.

For an embedded macro, compile at build time, commit the `.mrb`, and embed it:

```go
//go:embed macro.mrb
var macro []byte
```

Execution uses `go-mrbvm`; the compiler and parser are not linked into the
application.

## Relationship to go-mrbc and go-mrbvm

```text
Python source ──▶ py2mrb ──▶ RITE 04.00 ──▶ go-mrbvm
                                      └──▶ mruby 4.1.1 (reference)

Ruby source   ──▶ go-mrbc ─▶ RITE 04.00 ──▶ go-mrbvm
```

```text
py2mrb  ----imports----> go-mrbc/bytecode
py2mrb  ----imports----> grove/python/{parser,ast}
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
├── py2mrb.go          public API
├── frontend/          grove adapter, parser contract, CPython corpus test
├── cmd/py2mrb/        command-line interface
├── internal/compiler/ AST -> RITE bytecode
├── runtime/pylib/     Ruby implementation of Py.* helpers
├── scripts/           CPython fetch/manifest and corpus runner
├── testdata/programs/ conformance programs with expected stdout
├── examples/
├── docs/
└── third_party/
```

## Documentation

- [Architecture](docs/architecture.md)
- [Python to mruby semantics](docs/semantics.md)
- [Roadmap](docs/roadmap.md)
- [Testing](docs/testing.md)
- [Embedding and host modules](docs/embedding.md)
- [ADR 0001: Python frontend (superseded)](docs/adr/0001-python-frontend.md)
- [ADR 0002: Pure-Go frontend with grove](docs/adr/0002-pure-go-frontend.md)
- [Implementation plan (Japanese)](docs/implementation-plan.ja.md)
- [日本語の概要](README.ja.md)

## Requirements

- Go 1.24.6 or newer
- `go-mrbc` v0.3.4 (`gomrbc`) to build `runtime/pylib/pylib.mrb`
- Python 3.13 or newer **only** for the CPython test-suite conformance gate
  (the build and compiled programs do not need Python)
- `go-mrbvm` v0.3.0 for execution tests
- mruby 4.1.1 (`mruby`, `mrbc`) for reference tests
- A VM with arbitrary-precision integers for large Python `int` values
  (`go-mrbvm` supports them; C mruby needs the bigint gem)

## Development

```sh
make build          # build bin/py2mrb
make test           # go test ./...
make check          # gofmt, go vet, go test
make pylib          # build runtime/pylib/pylib.mrb (needs gomrbc)
make verify         # compile one program and run it on mruby (and go-mrbvm)
make corpus         # compile and run testdata/programs on go-mrbvm
make mp-tests       # measure MicroPython tests/basics (downloads v1.24.1)
make cpython-tests  # compile and run the CPython unittest subset
make cpython-parse  # download CPython 3.13.7 and parse its test suite
```

End-to-end verification on both VMs:

```sh
GOMRBC=/path/to/gomrbc \
MRUBY=mruby GOMRUBY=/path/to/gomruby make verify
```

Run the corpus on both VMs:

```sh
GOMRBC=/path/to/gomrbc make pylib
RBENV_VERSION=mruby-4.1.1 \
GOMRUBY=/path/to/gomruby MRUBY=mruby make corpus
```

`make cpython-parse` fetches the CPython source tarball into `.cache/`, builds
a manifest of files that CPython's `ast.parse` accepts, and requires the
frontend to parse all of them.

## Author

Created and maintained by [onohiroki](https://github.com/onohiroki).

## License

The original source code and documentation in this repository are licensed
under the **MIT License**; see [LICENSE](LICENSE).

The compiler links [`go-mrbc`](https://github.com/onohiroki/go-mrbc)'s
`bytecode` package (MIT) and [`grove`](https://github.com/ludo-technologies/grove)
(MIT), which uses `golang.org/x/text` (BSD-3-Clause). CPython (PSF-2.0) is
used only as a test oracle; its test suite is downloaded at test time and is
not redistributed. See [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) and
[NOTICE](NOTICE).

`.mrb` files generated from user Python programs are not claimed by this
project's MIT License. Their licensing is determined by the input program and
the user's own distribution terms.
