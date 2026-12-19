# Architecture

`py2mrb` compiles Python 3 source to mruby 4.1.1 bytecode. The compiler and
parser are written in Go; bytecode is emitted directly. The runtime side is
the separate [`go-mrbvm`](https://github.com/onohiroki/go-mrbvm) repository;
C mruby 4.1.1 is the reference implementation.

This document describes the compiler design. The code generator is not
implemented yet; the frontend is wired and covered by the CPython test-suite
parse gate. Milestones are listed in [roadmap.md](roadmap.md).

## Pipeline

```text
Python source
    |
    v
grove  (pure-Go parser; CPython-compatible AST; Python 3.13 grammar)
    |
    v
frontend
    |  adapter, parser pinning, syntax-error location
    v
analyze
    |  scopes and bindings, class and attribute analysis,
    |  import graph, builtin resolution, optional type hints
    v
ir
    |  small Python-specific intermediate representation
    v
codegen
    |  irep construction, registers, calls, control flow,
    |  catch handlers, debug lines
    v
bytecode.Irep  (github.com/onohiroki/go-mrbc/bytecode)
    |
    v
py2mrb.DumpBinary  (PY2M header, META section, then bytecode dumper)
    |
    v
RITE 04.00 (.mrb)
    |
    +-----------------------------+
    |                             |
    v                             v
go-mrbvm                      mruby 4.1.1
```

There is no CPython process and no JSON AST in the build path. CPython is used
only as the behavioral and parser oracle in tests.

## Package layout

| Package | Responsibility |
| --- | --- |
| `py2mrb` (module root) | Public API: `Compile`, `Check`, `Options`, version and target |
| `frontend` | `Parser` interface and the grove adapter |
| `internal/analyze` | Scopes, bindings, classes, attributes, imports, builtins |
| `internal/ir` | Small intermediate representation and printer |
| `internal/codegen` | Assembler, register allocation, irep construction |
| `runtime/pylib` | Ruby implementation of Python semantics and types |
| `cmd/py2mrb` | Command-line interface |
| `cmd/pycompat` | Differential runner against CPython |
| `scripts` | CPython test-suite fetch and manifest tools |

`internal/*` is private. The public contracts are the root package, the
generated RITE bytecode, and the `frontend.Parser` seam. The frontend returns
grove's `python/ast.Module`; that AST is the frontend contract consumed by
analysis and lowering.

## Frontend

### grove

[`grove`](https://github.com/ludo-technologies/grove) is a hand-written
recursive-descent Python parser with no cgo. Its stated contract is that node
names, fields, and positions match CPython's `ast` module. py2mrb pins a
specific module version:

```text
github.com/ludo-technologies/grove v0.0.0-20260712160838-e7b607824808
```

The adapter is intentionally small:

- call `parser.Parse(src)`;
- prefix syntax errors with the source filename;
- hand the AST to analysis.

`frontend.Parser` exists so a future parser can be substituted without
touching lowering. Any replacement must produce an equivalent
CPython-compatible AST, including positions.

### Grammar target

The v0.1 grammar target is **Python 3.13**. Constructs introduced only in
Python 3.14 (t-strings and PEP 758 parenthesis-free `except` tuples) are
rejected with a located error until the pinned parser supports them. This is
an explicit boundary, not a silent fallback.

The parser covers the full expression and statement grammar, including
f-strings, positional-only and keyword-only parameters, walrus, comprehensions,
`match`, `with`, `try`/`except*`, and PEP 695 type parameters. Whether a
syntactically accepted construct is lowered depends on the milestone and the
macro-language profile.

### Position contract

grove follows CPython:

- line is 1-based;
- column is a 0-based UTF-8 byte offset within the line;
- spans are half-open `[start, end)`;
- every expression and statement carries a span.

Compiler diagnostics use the span start. Debug information records the line.

### Parser validation

grove's upstream tests compare its AST with CPython for the standard library.
py2mrb adds an independent gate:

1. `scripts/cpython-parse.sh` downloads the pinned CPython 3.13.7 source.
2. `scripts/cpython_parse_manifest.py` lists every file under `Lib/test`
   that CPython's `ast.parse` accepts, using `feature_version=(3, 13)`.
3. `frontend.TestCPythonCorpus` parses every listed file.

On the 3.13.7 test suite this gate covers **1,049 files**. Syntax-error
fixtures and non-UTF-8 files are excluded by the manifest and reported.

This gate verifies acceptance and located failures, not AST equality. AST
equality is covered by grove's own golden corpus and by targeted py2mrb tests.

### Parser upgrades

Because the parser is an early-stage upstream project, upgrading it is a
deliberate change:

- bump the pseudo-version in one commit;
- re-run `make cpython-parse` and the frontend tests;
- record any new grammar or position differences;
- update the grammar-target note if 3.14 support lands.

If a required fix is unavailable upstream, py2mrb may pin a maintained fork
under the same module path, with the divergence documented in ADR 0002.

## Syntax model

py2mrb uses grove's typed AST directly rather than converting it into a second
Python AST. This avoids duplicating roughly the whole `Python.asdl` surface
and keeps positions identical to the parser.

Consequences:

- Analysis and lowering import `grove/python/ast`; they never import the
  parser package.
- The AST is treated as immutable. Analysis attaches information in side
  tables keyed by node pointer.
- A future parser replacement must either produce this AST or add a
  conversion layer inside `frontend`.

Annotations are parsed but ignored in v0.1. Python evaluates annotations at
definition time and stores them in `__annotations__`; ignoring them is a
documented divergence.

## Semantic analysis

`internal/analyze` runs before lowering and produces side tables:

### Scopes and bindings

Python scoping rules are resolved here:

- a function-local name is any name assigned anywhere in the function,
  including `for` targets, `with` targets, imports, and `except ... as`
  targets;
- `global` and `nonlocal` declarations change the binding kind;
- class bodies use a separate namespace and are not enclosing scopes for
  nested functions;
- comprehension targets live in their own scope (Python 3);
- names not bound locally, globally, or nonlocally resolve to builtins if a
  builtin exists, otherwise they are unresolved and raise `NameError` at the
  point of use.

Each scope has a binding table with `Local`, `Free`, `Global`, `Nonlocal`,
`Builtin`, `ClassAttr`, or `ModuleAttr`.

### Classes and attributes

For each class the analyzer records:

- bases and whether inheritance is single (v0.1) or multiple (later);
- methods and their Python names;
- attributes assigned through the instance parameter (`self.x = ...`);
- class-body assignments and their mutability;
- dunder methods that have a Ruby or `Py` counterpart;
- decorators (`staticmethod`, `classmethod`, `property`, others);
- dynamic attribute use (`getattr`, `setattr`, `__dict__`, unknown reads),
  which forces the slower instance-dictionary path.

Attribute names are mangled consistently. Python allows identifiers such as
`end`, which are Ruby keywords; instance variables (`@end`) are valid, but
methods need a mangled Ruby name. The analyzer keeps a Python-name to
Ruby-name map for diagnostics and debug information.

### Imports

`import` and `from ... import` are resolved at compile time:

- standard modules available in the v0.1 runtime map to `Py::Stdlib::*`;
- project modules are found under the file's directory and each `-I` path,
  parsed, and compiled;
- the import graph must be acyclic in v0.1; a cycle that requires a partially
  initialized module is rejected with a located error;
- `import *`, `__import__`, and `importlib` are rejected.

The compiler emits a deterministic module order (dependencies first) as child
ireps; the top-level program initializes them in that order.

### Builtins and shadowing

Builtin names resolve only when no local, global, or imported binding shadows
them. The builtin table is defined by `runtime/pylib`; an unknown builtin is a
compile error at the use site.

### Optional type hints

The analyzer computes a best-effort static type for expressions: `int`,
`float`, `bool`, `str`, `list`, `tuple`, `dict`, `set`, `range`, `none`, a
user class, or `unknown`. This is not a type checker and never rejects a
program. It selects Python-semantics helpers and direct calls when the
receiver type is known; `unknown` falls back to runtime dispatch through
`Py.call_method`.

## IR

The IR is small, Python-specific, and stable for golden tests. It normalizes
constructs that have more than one surface form:

- chained comparisons become explicit temporaries and pairwise tests;
- `a and b` / `a or b` become value-preserving branches;
- augmented assignment distinguishes rebinding from in-place mutation;
- multiple assignment and starred targets become ordered unpack operations;
- `for`/`else` and `while`/`else` become a loop plus a completion flag;
- comprehensions become an immediately invoked closure with its own scope;
- `try`/`except`/`else`/`finally` becomes a protected region with explicit
  handlers;
- `with` becomes a protected region with `__enter__` / `__exit__` calls;
- f-strings become concatenation of parts with `Py.str` / `Py.repr` /
  `Py.format`;
- decorators become an ordered sequence of calls at definition time.

The IR is printed by `--dump-ir` and is the unit for lowering golden tests.
It is private to the module, as with `go-mrbc`'s internal IR.

## Code generation

### Ireps and scopes

One irep is emitted per executable scope:

- the module top level (the root irep);
- each function, method, and lambda;
- class bodies, executed with `CLASS`/`MODULE` and `EXEC`;
- comprehension closures;
- generator bodies, compiled as an `Enumerator` block.

Each irep owns its register file:

- `R0` is `self`;
- Python parameters occupy the fixed `OP_ENTER` layout;
- other locals follow the parameters;
- temporaries are allocated from a stack above the locals;
- `nlocals` covers the local range; `nregs` is the high-water mark.

Python's `self` parameter maps to register 0 for instance methods. Other
parameter names, including names that collide with Ruby keywords, are debug
names only; register slots carry the semantics.

### Calls

A call site has three lowering forms:

1. **Direct known call.** A call to a module function, method on `self`,
   class, or imported name uses `SEND` with the receiver in the first
   register.
2. **Dynamic call.** An arbitrary expression callee uses `Py.call(callee,
   arg_array)` or `Py.callv(callee, positional, keyword)`.
3. **Keyword and splat calls.** Python evaluates arguments left to right and
   allows `*`/`**` in any position. The code generator builds ordered
   positional and keyword containers and uses the `Py.callv` path, which
   performs Python argument binding.

Python function defaults are evaluated **once at definition time**. The
definition site stores them in a hidden slot; the function irep reads that
slot as an upvar (nested functions) or module constant (top-level functions)
and applies defaults in its prologue. This is different from Ruby optional
arguments, which are evaluated per call.

### Operators and truthiness

Python semantics differ from Ruby in ways that cannot be delegated to Ruby
operators:

- `0`, `0.0`, `""`, `[]`, `{}`, empty tuples and sets are false;
- `True == 1` and `1 == 1.0`;
- `/` is true division; `//` floors; `%` follows the divisor's sign;
- `**` with a negative exponent returns a float;
- booleans are integers in arithmetic;
- `int` is arbitrary precision.

The code generator lowers these to `Py.*` helpers (`Py.truthy`, `Py.eq`,
`Py.div`, `Py.floordiv`, `Py.mod`, `Py.pow`, ...). The first backend does not
specialize arithmetic opcodes; this matches `go-mrbc`'s correctness-first
policy.

### Control flow and exceptions

Boolean expressions, `if`, `while`, and chained comparisons use labels plus
`JMP`/conditional jumps and `Py.truthy` tests. `break`, `continue`, and
`return` out of a protected region use `JMPUW` so ensure handlers run.

`try` is emitted with the catch-handler table:

- `except` clauses become rescue entries;
- `else` runs only when no handler was entered (a completion flag);
- `finally` becomes an ensure entry;
- `raise` becomes a call to `Py.raise`;
- bare `raise` re-raises the current exception.

`with` is lowered to a protected region: evaluate the context expression,
call `__enter__`, bind the `as` target, run the body, and call `__exit__`
with the exception triple. If `__exit__` returns true, the exception is
suppressed; otherwise it is re-raised.

Nested handlers are appended in the same order as `go-mrbc`'s compiler:
inner entries later, because mruby searches the table backwards.

### Containers and iteration

- `list` is a Ruby `Array`.
- `tuple` is `Py::Tuple`, an immutable wrapper (so tuples can be hash keys
  distinct from lists).
- `dict` is `Py::Dict`, which implements Python key normalization
  (`1`, `1.0`, and `True` compare equal) and insertion order.
- `set` is `Py::Set`, with the same key normalization.

All subscripting and slicing goes through `Py.getitem`, `Py.setitem`,
`Py.delitem`, and `Py.slice`, because out-of-range and negative-index behavior
differs from Ruby. `len` goes through `Py.len`.

`for x in iterable` is lowered differently by static type:

- `list`, `tuple`, `str`, `dict`, `set`, `range`, and `enumerate`/`zip`
  results use Ruby `each` with a block, so `break`, `continue`, and `return`
  map to block control flow;
- unknown iterables use `Py.iter`, which returns an `Enumerable`, then the
  same block form;
- `for`/`else` maintains a completion flag that `break` clears.

Generators compile their body into an `Enumerator` block; `yield` calls the
yielder and `yield from` delegates to the nested iterable.

### Literals, symbols, and pools

Integers that fit in 32 or 64 bits use `bytecode.IntEntry`; larger integers
use `bytecode.BigIntEntry` with decimal digits. Floats, strings, symbols, and
child ireps use the shared `bytecode` helpers. Negative zero is preserved
through `FloatEntry`.

Two RITE limits need explicit handling:

- A bigint pool entry is length-prefixed with one byte, so a decimal literal
  of more than 255 digits cannot be stored directly. Such a literal is
  emitted as a runtime `Py.int_from_str("...")` call. CPython's own
  4,300-digit literal conversion limit is enforced at compile time, so the
  runtime call is bounded.
- A pool string is limited to 65,535 bytes. Longer string literals are split
  into chunks and concatenated with `Py.concat_str` at run time. The compiler
  reports a clear error above a configurable safety limit.

### Debug information

`-g` records a Python `(file, line)` for each emitted instruction and writes
the mruby `DBG` section. Local names from the binding table populate the
`LVAR` section unless suppressed. Runtime backtraces then point at the Python
source position.

## Runtime library

`runtime/pylib` is a Ruby program compiled by `go-mrbc` to `pylib.mrb`. The
compiler embeds its bytecode as a child irep in every generated program and
executes it before the Python entry body. The resulting `.mrb` is standalone:

```sh
gomruby program.mrb
mruby program.mrb
```

`-no-runtime` produces the old externally-loaded form; `-runtime FILE`
selects a different runtime build.

It is the authority for Python semantics at run time:

| Namespace | Contents |
| --- | --- |
| `Py` | truthiness, equality, ordering, arithmetic, bit operations, `len`, subscript/slice, iteration, calls, attribute access, `str`/`repr`/`hash`, builtins |
| `Py::Tuple` | immutable sequence, Python `hash`/`eql?` |
| `Py::Dict` | Python key normalization and insertion order |
| `Py::Set` | Python set operations on `Py::Dict` keys |
| `Py::ArrayType` | `array.array`-style wrapper |
| `Py::Namespace` | `types.SimpleNamespace` storage |
| `Py::BaseException` | Python exception hierarchy rooted at `StandardError` |
| `Py::Math`, `Py::Sys`, `Py::GC`, `Py::IO`, `Py::Collections`, `Py::ArrayModule`, `Py::Time`, ... | standard-module shims |

Implementing the runtime in Ruby has three properties:

- the compiler binary does not embed a Python-specific native library;
- the same `.mrb` works on `go-mrbvm` and C mruby 4.1.1;
- the semantics are testable as ordinary mruby code.

Performance-critical helpers can later be reimplemented as native functions
in `go-mrbvm` behind the same Ruby API, without changing generated bytecode.

### Program and module model

The entry module compiles into the root irep. Project modules are loaded from
disk at compile time and **flattened** into the same irep in dependency order:

- each module gets a prefix such as `__py_helpers__`;
- its top-level globals become Ruby globals such as
  `$py___py_helpers__VALUE`;
- its functions become prefixed methods on `Object`, for example
  `__py_helpers__greet`;
- its classes become prefixed top-level constants, for example
  `__py_helpers__Point`;
- module top-level statements execute before the entry body, in dependency
  order.

`CompileModule` (`py2mrb -m NAME`) compiles one source as an importable
**precompiled module** instead of an entry program. It uses the same prefixing
scheme, initializes the module globals to `Py::UNDEFINED`, runs the module body
with `__name__` set to `NAME`, and appends generated getter/setter/deleter
accessors plus a `PyHostBridge.register_module(NAME, ...)` call. Executing the
module `.mrb` therefore makes a live host module available to later,
separately compiled `.mrb` files in the same VM; their unknown `import NAME`
statements resolve through `Py.import_module` without the module source at
compile time. The generated accessors read and write the module's prefixed
Ruby globals directly, so module attributes and internal `global` variables
stay in sync without runtime `eval`.

`py2mrb.DumpBinary` (used by the CLI and by `CompileBytes` /
`CompileModuleBytes`) stamps the RITE header compiler name with `PY2M` and
inserts an optional `META` section after `IREP`/`DBG`/`LVAR` and before `END`.
Its `key=value` payload records `language=python`, `compiler=py2mrb`,
`compiler_version`, `requires=pylib`, `embedded=pylib` when `Options.Runtime`
was supplied, and `module=NAME` for precompiled modules. The section is
generic container metadata rather than Python-specific bytecode semantics, so
hosts can inspect it with `py2mrb.ReadMetadata` before decoding or executing
any irep. See [embedding.md](embedding.md#bytecode-metadata).

Imports are resolved at compile time:

- `import helper` records `helper` as an alias; `helper.greet()` is lowered to
  the prefixed method call and `helper.VALUE` to the prefixed global;
- `import helper as h`, packages, and `from helper import name` are supported;
- `from helper import name` binds a method object, class constant, or global
  value;
- import cycles are rejected with a located error.

Standard modules are runtime objects (`Py::Math`, `Py::Sys`, `Py::GC`,
`Py::IO`, ...). Unknown modules compile to a runtime `Py.import_module` or
`Py.import_from` call and raise `ImportError` when unavailable, so tests can
use `try: import ... except ImportError` guards.

Relative imports and `import *` are not implemented yet. Module-level code is
executed eagerly at startup rather than lazily at the import statement; this is
a documented closed-world approximation.

Class objects are Ruby classes. Methods are Ruby methods so that dispatch,
`super`, and `go-mrbvm`'s method cache apply. Instance attributes collected by
the analyzer become instance variables with generated accessors. Classes
whose attributes cannot be resolved statically use a per-instance
`Py::Dict` fallback.

Function values are Ruby `Method` objects (or `Proc` values for closures), and
`Py.call` dispatches methods, procs, and classes uniformly.

## CPython conformance

CPython is not embedded, but its test suite is a first-class reference:

- **Parse corpus:** every file under `Lib/test` that `ast.parse` accepts must
  parse. Implemented in M1.
- **Syntax corpus:** static `check_syntax_error` snippets from CPython tests
  must be rejected at the same position. Planned in M2.
- **Behavioral corpus:** selected CPython test modules run under runtime
  `unittest` / `test.support` shims (`make cpython-tests`). The harness
  compiles 162 of 391 `test_*.py` files and runs three to completion; the rest
  need more stdlib modules or CPython-internal features.

[Testing](testing.md) describes the harness and manifests.

## Error reporting

Compile errors have one format:

```text
py2mrb: program.py:12:8: unsupported expression: match statement
```

- grove syntax errors are prefixed with the filename and keep the parser's
  line and column.
- Unsupported constructs name the construct and, where known, the milestone
  that will add it.
- The compiler never emits bytecode for a program with errors.

Runtime errors are Python exception classes implemented by `pylib`, raised
through the VM. Their messages approximate CPython; tracebacks are mruby
backtraces mapped to Python source lines. Exact traceback formatting is not a
v0.1 goal.

## Embedding

Compilation is ahead of time:

```go
binary, err := py2mrb.CompileBytes(ctx, source, py2mrb.Options{FilePath: "macro.py"})
```

Embed the resulting `.mrb` with `//go:embed` and execute it with `go-mrbvm`.
The application does not link the compiler, the parser, the Python source, or
the runtime library at execution time: set `Options.Runtime` to `pylib.mrb`
when compiling and the runtime is embedded into the output.

Execution policy belongs to `go-mrbvm`: Python's `open`, `input`, `sys.exit`,
and standard streams map to the VM's capability-gated file and standard I/O
APIs. The compiler does not add a sandbox of its own.

## Dependencies and contracts

```text
py2mrb ----imports----> go-mrbc/bytecode
py2mrb ----imports----> grove/python/{parser,ast}
py2mrb ----no import---> go-mrbc/internal/*
py2mrb ----no import---> go-mrbvm
```

The shared runtime contract is RITE 04.00 and the `bytecode` package. py2mrb
does not reuse `go-mrbc`'s internal IR or register compiler because both are
private and encode Ruby semantics.

The parser dependency is pinned. Its AST is CPython-shaped, but the parser
package itself is used only by `frontend`; analysis and lowering depend on the
AST types, not on parsing internals.

## Non-goals of the architecture

- No bytecode-level compatibility with `mrbc` output; only valid RITE 04.00
  and correct behavior matter.
- No JIT or optimizing backend in the first version.
- No Python interpreter embedded in the compiler or the runtime.
- No attempt to represent CPython's full object model (metaclasses,
  descriptors, C-level slots) at run time.
- No support for `eval`, dynamic imports, concurrency, or third-party
  packages in the macro-language profile.
