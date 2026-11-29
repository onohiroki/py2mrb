# Architecture

`py2mrb` compiles Python 3 source to mruby 4.0.0 bytecode. The compiler is
written in Go and emits RITE 04.00 directly. The runtime side is the separate
[`go-mrbvm`](https://github.com/onohiroki/go-mrbvm) repository; C mruby 4.0.0
is the reference implementation.

This document describes the design of the compiler. Nothing below is
implemented yet beyond the public API skeleton; the milestone that delivers
each part is listed in [roadmap.md](roadmap.md).

## Pipeline

```text
Python source
    |
    v
CPython ast  (v0 frontend)
    |  JSON AST contract, versioned and fixture-tested
    v
frontend
    |  decode, normalize, attach source positions
    v
syntax
    |  typed Python AST model, independent of CPython structs
    v
analyze
    |  scopes and bindings, class and attribute analysis,
    |  import graph, builtin resolution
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
bytecode.DumpBinary
    |
    v
RITE 04.00 (.mrb)
    |
    +-----------------------------+
    |                             |
    v                             v
go-mrbvm                      mruby 4.0.0
```

The parser is the only non-Go stage in the default pipeline. The frontend
boundary is an interface, so a pure-Go or WebAssembly parser can replace
CPython without touching lowering or code generation. See
[ADR 0001](adr/0001-python-frontend.md).

## Package layout

The planned layout separates the public API, the frontend contract, the
compiler internals, and the runtime library:

| Package | Responsibility |
| --- | --- |
| `py2mrb` (module root) | Public API: `Compile`, `Options`, version and target |
| `cmd/py2mrb` | Command-line interface |
| `frontend` | Parser interface and CPython process bridge |
| `internal/pyast` | Decoder for the CPython JSON AST contract |
| `internal/syntax` | Normalized Python AST used by lowering |
| `internal/analyze` | Scopes, bindings, classes, attributes, imports, builtins |
| `internal/ir` | Small intermediate representation and printer |
| `internal/codegen` | Assembler, register allocation, irep construction |
| `runtime/pylib` | Ruby implementation of Python semantics and types |
| `cmd/pycompat` | Differential runner against CPython |
| `conformance` | Embedded execution corpus (planned, shared with tooling) |

`internal/*` is private. The public contracts are the root package and the
generated RITE bytecode. `frontend` is exported only so that alternative
parsers can implement it; its AST contract is versioned separately from the
public API.

## Frontend

### v0: CPython AST bridge

The v0 frontend runs a small, fixed Python program with the selected
interpreter:

```sh
python3 -I -S -c '<ast dump script>' program.py
```

The script parses source with `ast.parse`, validates the interpreter version,
and writes one JSON document to standard output. It never executes the input
program.

The JSON contract is deliberately schema-light so that Python AST changes are
visible in one adapter:

```json
{
  "type": "BinOp",
  "line": 3,
  "col": 11,
  "end_line": 3,
  "end_col": 16,
  "fields": {
    "left":  {"type": "Constant", "line": 3, "col": 11, "end_line": 3, "end_col": 12,
              "fields": {"value": {"kind": "int", "text": "1"}}},
    "op":    {"type": "Add"},
    "right": {"type": "Constant", "line": 3, "col": 15, "end_line": 3, "end_col": 16,
              "fields": {"value": {"kind": "int", "text": "2"}}}
  }
}
```

Rules:

- Every AST node is an object with `type`, optional `line`/`col`/`end_line`/
  `end_col`, and `fields`.
- `fields` follows CPython's `_fields` names exactly.
- Lists are JSON arrays; operator and context nodes have no fields.
- Constants use a tagged value (`int`, `float`, `str`, `bool`, `none`,
  `bytes`, `complex`, `ellipsis`) and carry integers and floats as decimal
  text so that large values survive JSON.
- A syntax error is returned as `{"error": {"type": "SyntaxError", ...}}`
  with the CPython message and position, not as a traceback.
- Interpreter versions older than 3.12 are rejected with a clear error.

The Go decoder in `internal/pyast` converts the generic document into
`internal/syntax`. Golden JSON files from several Python versions are stored
under `testdata/ast/`, so most frontend tests run without Python installed.
The CPython-dependent tests are skipped when no suitable interpreter is
found.

### Version policy

The v0 frontend supports the Python 3.12 grammar and later. Tests record the
interpreter version and compare normalized AST shapes across 3.12, 3.13,
3.14, and the current development interpreter. A grammar change that cannot
be adapted is reported as an unsupported-version error rather than
miscompiled.

### Replacement parser

`frontend.Parser` is the seam for a self-contained parser:

```go
type Parser interface {
    Parse(ctx context.Context, filename string, src []byte) (*syntax.Module, error)
}
```

A RustPython-based parser compiled to WebAssembly and run with `wazero`, in
the style of `go-mrbc`'s embedded Prism, is the preferred v1.0 replacement. It
keeps the compiler a single static Go binary and removes the CPython runtime
dependency. The AST contract and all fixtures stay unchanged.

## Syntax model

`internal/syntax` is a hand-written Go model with explicit node types:

- `Module`, `FunctionDef`, `ClassDef`, `Lambda`, `Comprehension`
- statements: `Assign`, `AugAssign`, `AnnAssign`, `If`, `While`, `For`,
  `Return`, `Break`, `Continue`, `Pass`, `Delete`, `Assert`, `Try`, `Raise`,
  `Import`, `ImportFrom`, `With`, `Match`
- expressions: `Constant`, `Name`, `BinOp`, `UnaryOp`, `BoolOp`, `Compare`,
  `Call`, `Attribute`, `Subscript`, `Slice`, `List`, `Tuple`, `Set`, `Dict`,
  `IfExp`, `ListComp`, `SetComp`, `DictComp`, `GeneratorExp`, `JoinedStr`,
  `FormattedValue`, `Starred`, `NamedExpr`, `Yield`, `YieldFrom`
- `Position` and `Span` on every node.

The model is Python-specific, not a generic AST. It is independent of CPython
struct versioning, so later parser replacements and test fixtures do not leak
into lowering.

Annotations are parsed but ignored in v0. Python evaluates annotations at
definition time and stores them in `__annotations__`; ignoring them is a
documented divergence, not a silent assumption.

## Semantic analysis

`internal/analyze` runs before lowering and produces annotations on the
syntax tree plus side tables:

### Scopes and bindings

Python scoping rules are resolved here:

- A function-local name is any name assigned anywhere in the function,
  including `for` targets, `with` targets, imports, and `except ... as`
  targets.
- `global` and `nonlocal` declarations change the binding kind.
- Class bodies use a separate namespace and are not enclosing scopes for
  nested functions; methods do not close over class-body locals.
- Comprehension targets live in their own scope (Python 3).
- Names not bound locally, globally, or nonlocally resolve to builtins if a
  builtin exists; otherwise they are unresolved and produce a runtime
  `NameError` only when the name is actually read.

The result is a binding table per scope with one of: `Local`, `Free`,
`Global`, `Nonlocal`, `Builtin`, `ClassAttr`, `ModuleAttr`.

### Classes and attributes

For each class the analyzer records:

- the base list and whether inheritance is single (v0) or multiple (later);
- method definitions and their Python names;
- attributes assigned through the conventional instance parameter
  (`self.x = ...` or the actual first parameter name) in any method;
- class-body assignments and their mutability;
- dunder methods that have a Ruby counterpart;
- decorators (`staticmethod`, `classmethod`, `property`, others);
- dynamic attribute use (`getattr`, `setattr`, `__dict__`, unknown attribute
  reads), which forces the slower instance-dictionary path.

Attribute names are mangled consistently (`end` is a Ruby keyword; `@end` is a
valid instance variable, but `def end` is not). The analyzer keeps a
Python-name to Ruby-name map for diagnostics and debug information.

### Imports

`import` and `from ... import` are resolved at compile time:

- Standard modules available in the v0 runtime are mapped to `Py::Stdlib::*`
  modules.
- Project modules are found under the file's directory and each `-I` path,
  parsed, and compiled.
- The import graph must be acyclic in v0. A cycle that requires a partially
  initialized module is rejected with a located error. Python allows such
  cycles; supporting them is a later runtime-module feature.
- `import *`, `__import__`, and `importlib` are rejected.

The compiler emits a deterministic module order (dependencies first) as child
ireps; the top-level program initializes them in that order.

### Builtins and shadowing

Builtin names are resolved only when no local, global, or imported binding
shadows them. The builtin table is defined by `runtime/pylib`; an unknown
builtin is a compile error at the use site.

### Optional type hints

The analyzer computes a best-effort static type for expressions: `int`,
`float`, `bool`, `str`, `list`, `tuple`, `dict`, `set`, `range`, `none`, a
user class, or `unknown`. This is not a type checker and never rejects a
program. It only selects Python-semantics helpers and direct calls when the
receiver type is known; `unknown` falls back to runtime dispatch through
`Py.call_method`. Assignments from literals, constructors, and builtins seed
the types, and simple flow merging widens to `unknown`.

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

Python's `self` parameter is mapped to register 0 for instance methods. Other
parameter names, including names that collide with Ruby keywords, are debug
names only; register slots carry the semantics.

### Calls

A call site has three lowering forms:

1. **Direct known call.** A call to a module function, method on `self`, class,
   or imported name uses `SEND` with the receiver in the first register.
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

The code generator lowers these to `Py.*` helpers (`Py.truthy`,
`Py.eq`, `Py.div`, `Py.floordiv`, `Py.mod`, `Py.pow`, ...). The first backend
does not specialize arithmetic opcodes; this matches `go-mrbc`'s
correctness-first policy.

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

`runtime/pylib` is a Ruby program compiled by `go-mrbc` to `pylib.mrb` and
loaded before the generated program:

```sh
gomruby -r pylib.mrb program.mrb
```

It is the authority for Python semantics at run time:

| Namespace | Contents |
| --- | --- |
| `Py` | truthiness, equality, ordering, arithmetic, bit operations, `len`, subscript/slice, iteration, calls, attribute access, `str`/`repr`/`hash`, builtins |
| `Py::Tuple` | immutable sequence, Python `hash`/`eql?` |
| `Py::Dict` | Python key normalization and insertion order |
| `Py::Set` | Python set operations on `Py::Dict` keys |
| `Py::Module` | module object with a globals dict |
| `Py::BoundMethod` | `obj.method` value |
| `Py::BaseException` | Python exception hierarchy rooted at `StandardError` |
| `Py::Stdlib::*` | standard-module subset (`math`, `sys`) |

Implementing the runtime in Ruby has three properties:

- the compiler binary does not embed a Python-specific native library;
- the same `.mrb` works on `go-mrbvm` and C mruby 4.0.0;
- the semantics are testable as ordinary mruby code.

Performance-critical helpers can later be reimplemented as native functions
in `go-mrbvm` behind the same Ruby API, without changing generated bytecode.

### Program and module model

The root irep runs the entry module. Each project module has a generated
module object:

```ruby
module PyMod_helpers
  # functions become singleton methods
  def self.greet(name)
    ...
  end
end
```

- Function, class, and import bindings are **constants** on the module object
  when they are not rebound after definition; direct calls and constant
  references are emitted for them.
- Mutable module-level variables live in the module's globals `Py::Dict`,
  because Python modules allow rebinding and `global` writes from functions.
- `from module import name` reads the constant or global binding at compile
  time and emits a direct reference where possible.
- Builtins resolve to methods on the `Py` module unless shadowed.

Class objects are Ruby classes. Methods are Ruby methods so that dispatch,
`super`, and `go-mrbvm`'s method cache apply. Instance attributes collected by
the analyzer become instance variables with generated accessors. Classes
whose attributes cannot be resolved statically use a per-instance
`Py::Dict` fallback.

Method values (`obj.method` without a call) become `Py::BoundMethod`, and
`Py.call` dispatches methods, procs, and bound methods uniformly.

## Error reporting

Compile errors have one format:

```text
py2mrb: program.py:12:8: unsupported expression: match statement
```

- CPython syntax errors are translated to the same format and keep the
  original message and position.
- Unsupported constructs name the construct and the milestone that will add
  it where one is planned.
- The compiler never emits bytecode for a program with errors.

Runtime errors are Python exception classes implemented by `pylib`, raised
through the VM. Their messages approximate CPython; tracebacks are mruby
backtraces mapped to Python source lines. Exact traceback formatting is not a
v0.1 goal.

## Embedding

Compilation is ahead of time:

```go
irep, err := py2mrb.Compile(ctx, source, py2mrb.Options{FilePath: "macro.py"})
binary, err := bytecode.DumpBinary(irep)
```

Embed the resulting `.mrb` with `//go:embed` and execute it with `go-mrbvm`.
The application does not link the compiler, CPython, or the Python source.
`pylib.mrb` is embedded or shipped alongside the macro; bundling support is a
later integration task.

Execution policy belongs to `go-mrbvm`: Python's `open`, `input`, `sys.exit`,
and standard streams map to the VM's capability-gated file and standard I/O
APIs. The compiler does not add a sandbox of its own.

## Dependencies and contracts

```text
py2mrb ----imports----> go-mrbc/bytecode
py2mrb ----no import---> go-mrbc/internal/*
py2mrb ----no import---> go-mrbvm
```

The shared contract is RITE 04.00 and the `bytecode` package. py2mrb does not
reuse `go-mrbc`'s internal IR or register compiler because both are private
and encode Ruby semantics. Keeping a separate lowering layer makes Python
semantics explicit and keeps the dependency one-way.

`go-mrbvm` is a test-time execution engine only. C mruby 4.0.0 is the
reference for bytecode validity.

## Non-goals of the architecture

- No bytecode-level compatibility with `mrbc` output; only valid RITE 04.00
  and correct behavior matter.
- No JIT or optimizing backend in the first version.
- No Python interpreter embedded in the compiler or the runtime.
- No attempt to represent CPython's full object model (metaclasses,
  descriptors, C-level slots) at run time.
