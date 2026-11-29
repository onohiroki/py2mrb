# Roadmap

py2mrb is developed in milestones. Each milestone ends with a runnable
compiler slice, an executable conformance corpus, and a quality gate. The
v0.1 release is the end of M5.

## Milestone summary

| Milestone | Theme | Outcome |
| --- | --- | --- |
| **M0** | Design | Architecture, semantics, roadmap, ADR, buildable skeleton |
| **M1** | Frontend and first bytecode | `print`, literals, arithmetic, names, `if`, `while` run on go-mrbvm |
| **M2** | Functions and data | `def`, calls, list/tuple/dict, `for`, strings, slicing, builtins |
| **M3** | Objects and errors | Classes, inheritance, exceptions, project imports |
| **M4** | Pythonic features | Comprehensions, generators, decorators, `:=` |
| **M5** | v0.1 | Stdlib subset, differential harness, CLI, docs, release |

```text
M0 ──▶ M1 ──▶ M2 ──▶ M3 ──▶ M4 ──▶ M5 (v0.1) ──▶ v0.2 ──▶ v1.0
```

Milestones are sequential, but parser replacement and runtime performance are
parallel research tracks that do not block v0.1.

## M0 — Design (current)

**Goal:** agree on the compiler shape before writing code.

Deliverables:

- this repository with the MIT license, notice, and third-party inventory;
- [architecture.md](architecture.md), [semantics.md](semantics.md),
  [testing.md](testing.md), and [ADR 0001](adr/0001-python-frontend.md);
- a buildable skeleton (`py2mrb.Compile` returns `ErrNotImplemented`;
  `py2mrb --version` works);
- CI that runs `gofmt`, `go vet`, `go test`, and `go build`.

Exit criteria:

- the pipeline, runtime boundary, and bytecode contract are documented;
- every v0.1 feature has a designated milestone;
- `make check` passes;
- open design questions are recorded in the implementation plan.

## M1 — Frontend and first bytecode

**Goal:** compile a tiny Python program to RITE 04.00 and run it.

Work:

- CPython AST dump script and JSON contract;
- `internal/pyast` decoder and `internal/syntax` model;
- `frontend` parser interface with interpreter discovery and version checks;
- scope and binding analysis for module and function scopes;
- `internal/ir` for constants, names, arithmetic, assignment, `if`, `while`,
  expression statements, and `print`;
- `internal/codegen`: assembler, labels, register allocation, `ENTER`,
  `SEND`, pools, and `bytecode.Irep` construction;
- `runtime/pylib` with `Py.print`, `Py.truthy`, and numeric helpers;
- CLI: `-o`, `-c`, `-g` (line map), `--dump-pyast`, `--dump-ast`,
  `--dump-ir`, `--dump-asm`, `--version`;
- `py2mrb.Compile` returning a real irep.

Exit criteria:

- `hello.py` and a 15-program corpus produce the same stdout as CPython on
  `go-mrbvm`;
- the same bytecode runs on mruby 4.0.0 for the subset;
- compile errors carry file/line/column;
- malformed AST JSON never panics (fuzz test);
- `gofmt`, `go vet`, and `go test ./...` pass.

## M2 — Functions and data

**Goal:** make ordinary Python scripts compile.

Work:

- functions, defaults, keyword arguments, `*args`/`**kwargs`, `lambda`,
  closures, `nonlocal`, recursion;
- the `Py.bind` argument binder and `Py.call`/`Py.callv`;
- lists, tuples, dicts, ranges, slicing, unpacking, augmented assignment;
- strings, f-strings, `%` formatting, and the string-method subset;
- `for`/`else`, `while`/`else`, `break`, `continue`, `Py.iter`, `next`;
- truthiness and comparison lowering everywhere;
- builtins: `len`, `range`, `enumerate`, `zip`, `map`, `filter`, `sorted`,
  `sum`, `min`, `max`, `abs`, `int`, `float`, `str`, `bool`, `list`,
  `tuple`, `dict`, `set`, `repr`, `round`, `pow`, `divmod`, `chr`, `ord`;
- optional static type hints for helper selection.

Exit criteria:

- a 40-program corpus covering numbers, strings, containers, recursion, and
  iteration matches CPython on `go-mrbvm`;
- the same corpus passes on mruby 4.0.0 except for cases that require the
  bigint gem, which are marked;
- argument-binding error cases match Python `TypeError` behavior;
- slicing and negative-index tests pass.

## M3 — Objects and errors

**Goal:** compile class-based programs and exception handling.

Work:

- classes, single inheritance, `super()`, instance and class attributes;
- `__init__` and the dunder set in [semantics.md](semantics.md) §12;
- `Py.construct`, `Py.getattr`, `Py.setattr`, `Py::BoundMethod`;
- class attribute analysis and the dynamic-attribute fallback;
- exception hierarchy, `raise`, `try`/`except`/`else`/`finally`, `assert`;
- catch handlers, `JMPUW`, ensure unwinding;
- project module imports, `__name__`, and `math`/`sys` scaffolding;
- `isinstance`, `issubclass`, `type`, `id`, `hash`, `callable`,
  `getattr`/`setattr`/`hasattr`.

Exit criteria:

- a 35-program corpus covers inheritance, dunders, exception flow, and
  multi-module programs;
- `return`/`break`/`continue` inside `finally` behave like CPython;
- uncaught exceptions exit non-zero with a located traceback on `go-mrbvm`;
- import cycles are rejected with a clear error;
- both VMs agree on the corpus (bigint-marked cases aside).

## M4 — Pythonic features

**Goal:** cover the syntax that makes Python feel like Python.

Work:

- list/set/dict comprehensions and generator expressions with correct scope
  and evaluation order;
- generator functions, `yield`, `yield from`, lazy iterators;
- the built-in decorators `@staticmethod`, `@classmethod`, and `@property`,
  applied at definition time; user decorators remain deferred;
- assignment expressions (`:=`);
- `reversed`, `format`, `bin`/`hex`/`oct`, `any`/`all` short-circuit
  behavior;
- improved diagnostics for unsupported constructs.

Exit criteria:

- a 25-program corpus matches CPython for comprehensions, laziness,
  generators, decorators, and `finally` interaction;
- generator memory stays bounded for a large lazy pipeline, compared with a
  materialized list;
- the compiler rejects deferred constructs with the documented messages.

## M5 — v0.1 release

**Goal:** a usable, documented, differential-tested v0.1.0.

Work:

- `cmd/pycompat`: run a program with CPython and with py2mrb + go-mrbvm, then
  compare stdout, stderr class, and exit status;
- standard modules `math` and `sys` (`argv`, `exit`, `stdout`, `stderr`);
- CLI compatibility: `-oFILE`, `-o -`, `--`, `-I`, `--python`, debug dumps;
- debug information (`DBG`, `LVAR`) and source-mapped tracebacks;
- `pylib.mrb` build target and loading instructions for `go-mrbvm` and
  mruby 4.0.0;
- user documentation: support matrix, divergences, embedding guide, examples;
- release checklist, `THIRD_PARTY_LICENSES.md`, and tagged module.

Exit criteria:

- 100+ differential corpus programs pass on `go-mrbvm`;
- the reference mruby run passes for all non-bigint cases;
- no known miscompilation: every rejected case has a test and a message;
- `go install github.com/onohiroki/py2mrb/cmd/py2mrb@v0.1.0` works;
- the README status no longer says "design phase".

## After v0.1

### v0.2 — Control and compatibility

- `with` (`__enter__`/`__exit__`, exception suppression);
- `match` statements and patterns;
- multiple inheritance and C3 MRO;
- `bytes`/`bytearray` and text encodings;
- additional standard modules (`json`, `re` where the VM regexp supports it);
- exception chaining and better traceback formatting;
- generator `send`/`throw`/`close`.

### v0.3 — Embedding and performance

- build-time bundling with `go-mrbpack` and embedded `pylib`;
- host-function bindings for go-mrbvm;
- native accelerators for hot `Py` helpers behind the same API;
- static type analysis for direct method dispatch;
- benchmark suite and performance budget.

### v1.0 — Self-contained frontend

- replace the CPython bridge with an embedded WebAssembly parser
  (RustPython parser or equivalent) running under `wazero`;
- keep the AST contract and fixtures unchanged;
- one static Go binary with no Python dependency;
- re-run the full differential corpus before tagging.

## Quality gates

Every milestone must satisfy:

1. `gofmt -l .` is empty and `go vet ./...` passes.
2. `go test ./...` passes, including golden IR/asm tests.
3. The milestone corpus passes on `go-mrbvm`.
4. The reference mruby run passes for cases not marked as requiring bigint.
5. Every new syntax node has a rejection test or a codegen test.
6. No compiler panic on malformed AST JSON or malformed Python source.
7. New semantics rows in [semantics.md](semantics.md) have corpus cases.

## Risks and mitigation

| Risk | Impact | Mitigation |
| --- | --- | --- |
| CPython AST changes | Frontend breakage | pinned contract, golden fixtures, CI across 3.12–current |
| Python/Ruby semantic gaps | Wrong output | explicit `Py` helpers, differential corpus, no silent fallbacks |
| Big integers on C mruby | Wrong numeric results | require bigint gem for reference runs; mark cases |
| Dict/set key model | Subtle container bugs | single `Py.hash_key` implementation, property-style tests |
| Generator/Fiber cost | Slow or leaking programs | lazy corpus, bounded-memory tests, VM limits |
| Unsupported constructs | User confusion | located errors naming the construct and milestone |
| Scope creep | v0.1 slips | fixed v0.1 matrix; deferred list in semantics §17 |
