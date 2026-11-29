# Roadmap

py2mrb is developed in milestones. Each milestone ends with a runnable
compiler slice, an executable conformance corpus, and a quality gate. The
v0.1 release is the end of M5.

The grammar target is **Python 3.13**, matching the pinned pure-Go parser.
Python 3.14-only syntax is rejected until the parser supports it. The language
profile is a closed-world macro DSL: no `eval`, dynamic imports, third-party
packages, or concurrency.

## Milestone summary

| Milestone | Theme | Outcome | Status |
| --- | --- | --- | --- |
| **M0** | Design and parser selection | Architecture, semantics, roadmap, ADRs, buildable skeleton, pure-Go frontend | Done |
| **M1** | Frontend and first bytecode | `print`, literals, arithmetic, names, `if`, `while` run on go-mrbvm | Core done |
| **M2** | Functions and data | `def`, calls, list/tuple/dict, `for`, strings, slicing, builtins | Mostly done (`**kwargs` deferred) |
| **M3** | Objects and errors | Classes, inheritance, exceptions, `with`, project imports | Core done; project imports and runtime shims added; relative imports deferred |
| **M4** | Pythonic features | Comprehensions, generators, decorators, `:=` | Comprehensions, generators, decorators, and basic `match` done |
| **M5** | v0.1 | Stdlib subset, differential harness, CLI, docs, release | In progress |

The compiler currently produces bytecode for the core corpus and runs it on
both `go-mrbvm` and mruby 4.0.0. Remaining v0.1 work is the differential
harness, expanded builtins and standard modules, and release packaging.

```text
M0 ──▶ M1 ──▶ M2 ──▶ M3 ──▶ M4 ──▶ M5 (v0.1) ──▶ v0.2 ──▶ v0.3 ──▶ v1.0
```

Milestones are sequential. Parser upstream tracking and CPython behavioral
test coverage are parallel workstreams that do not block v0.1, but the parser
gate is part of every milestone.

## M0 — Design and parser selection

**Goal:** agree on the compiler shape and parser before writing code.

Deliverables (completed):

- repository with MIT license, notice, and third-party inventory;
- [architecture.md](architecture.md), [semantics.md](semantics.md),
  [testing.md](testing.md), and [ADR 0002](adr/0002-pure-go-frontend.md);
- pure-Go `frontend` adapter over `grove`, with syntax checking;
- `py2mrb -c` and `py2mrb --version`;
- CPython 3.13 test-suite parse gate (1,049 files);
- CI for `gofmt`, `go vet`, `go test`, `go build`, and the CPython gate.

Exit criteria:

- the pipeline, runtime boundary, and bytecode contract are documented;
- every v0.1 feature has a designated milestone;
- `make check` and `make cpython-parse` pass;
- parser choice and pinning are recorded.

## M1 — Frontend and first bytecode

**Goal:** compile a tiny Python program to RITE 04.00 and run it.

Work:

- `frontend`: keep the grove adapter stable; add `Parser` selection points
  only where needed (completed);
- `internal/analyze`: module and function scopes, local/builtin resolution,
  source-position side tables;
- `internal/ir`: constants, names, arithmetic, assignment, `if`, `while`,
  expression statements, and `print`;
- `internal/codegen`: assembler, labels, register allocation, `ENTER`,
  `SEND`, pools, and `bytecode.Irep` construction;
- `runtime/pylib`: `Py.print`, `Py.truthy`, and numeric helpers;
- CLI: `-o`, `-g` (line map), `--dump-ast`, `--dump-ir`, `--dump-asm`;
- `py2mrb.Compile` returning a real irep.

Exit criteria:

- `hello.py` and a 15-program corpus produce the same stdout as CPython on
  `go-mrbvm`;
- the same bytecode runs on mruby 4.0.0 for the subset;
- compile errors carry file/line/column;
- the CPython 3.13 test-suite gate still passes;
- malformed input never panics;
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
- optional static type hints for helper selection;
- CPython syntax-error corpus: extract static `check_syntax_error` cases from
  `test_grammar.py`, `test_syntax.py`, and f-string tests, and compare
  rejection positions.

Exit criteria:

- a 40-program corpus covering numbers, strings, containers, recursion, and
  iteration matches CPython on `go-mrbvm`;
- the same corpus passes on mruby 4.0.0 except for cases that require the
  bigint gem, which are marked;
- argument-binding error cases match Python `TypeError` behavior;
- slicing and negative-index tests pass;
- syntax-error snippets are rejected at the pinned positions.

## M3 — Objects, errors, and context managers

**Goal:** compile class-based programs, exception handling, and `with`.

Work:

- classes, single inheritance, `super()`, instance and class attributes;
- `__init__` and the dunder table in [semantics.md](semantics.md) §1.4;
- `Py.construct`, `Py.getattr`, `Py.setattr`, `Py::BoundMethod`;
- class attribute analysis and the dynamic-attribute fallback;
- exception hierarchy, `raise`, `try`/`except`/`else`/`finally`, `assert`;
- `with`, `__enter__`/`__exit__`, exception suppression, nested items;
- catch handlers, `JMPUW`, ensure unwinding;
- project module imports, `__name__`, and `math`/`sys` scaffolding;
- `isinstance`, `issubclass`, `type`, `id`, `hash`, `callable`,
  `getattr`/`setattr`/`hasattr`.

Exit criteria:

- a 35-program corpus covers inheritance, dunders, exception flow,
  context managers, and multi-module programs;
- `return`/`break`/`continue` inside `finally` behave like CPython;
- `with` suppresses exceptions only when `__exit__` returns true;
- uncaught exceptions exit non-zero with a located traceback on `go-mrbvm`;
- import cycles are rejected with a clear error;
- both VMs agree on the corpus (bigint-marked cases aside).

## M4 — Pythonic features

**Goal:** cover the syntax that makes Python feel like Python.

Work:

- list/set/dict comprehensions and generator expressions with correct scope
  and evaluation order;
- generator functions, `yield`, `yield from`, lazy iterators;
- decorators, including `@staticmethod`, `@classmethod`, `@property`;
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
- CLI compatibility: `-oFILE`, `-o -`, `--`, `-I`;
- debug information (`DBG`, `LVAR`) and source-mapped tracebacks;
- `pylib.mrb` build target and loading instructions for `go-mrbvm` and
  mruby 4.0.0;
- user documentation: support matrix, divergences, embedding guide, examples;
- release checklist, `THIRD_PARTY_LICENSES.md`, and tagged module;
- CPython behavioral harness spike: minimal `unittest`/`test.support` shim and
  a first allowlist, even if only a handful of methods run.

Exit criteria:

- 100+ differential corpus programs pass on `go-mrbvm`;
- the reference mruby run passes for all non-bigint cases;
- no known miscompilation: every rejected case has a test and a message;
- `make cpython-parse` passes;
- `go install github.com/onohiroki/py2mrb/cmd/py2mrb@v0.1.0` works;
- the README status no longer says "in progress".

## After v0.1

### v0.2 — Control and compatibility

- `match` statements and patterns;
- multiple inheritance and C3 MRO;
- `bytes`/`bytearray` and text encodings;
- additional standard modules (`json`, `re` where the VM regexp supports it);
- exception chaining and better traceback formatting;
- generator `send`/`throw`/`close`;
- expansion of the CPython behavioral allowlist.

### v0.3 — Embedding and performance

- build-time bundling with `go-mrbpack` and embedded `pylib`;
- host-function bindings for go-mrbvm;
- native accelerators for hot `Py` helpers behind the same API;
- static type analysis for direct method dispatch;
- benchmark suite and performance budget;
- Python 3.14 grammar if the parser supports it.

### v1.0 — Broad compatibility

- stable public API and parser pin;
- a large, reviewed CPython behavioral corpus with pass/skip accounting;
- documented upgrade path for the parser;
- one static Go binary with no Python dependency.

## CPython test-suite workstream

CPython's tests are used in tiers, not compiled wholesale:

| Tier | What runs | Status |
| --- | --- | --- |
| A. Parse acceptance | every parseable file in CPython 3.13.7 `Lib/test` | Implemented in M1 |
| B. Syntax errors | static `check_syntax_error` snippets and positions | M2 |
| C. Behavior | selected test modules under a `unittest`/`test.support` shim, with an allowlist | v0.2 onward |

Tier A is a hard gate. Tier B starts with snippets that are constant strings
in `test_grammar.py`, `test_syntax.py`, and the f-string tests. Tier C must
account for every test method as pass or skipped with a reason, following the
manifest style used by `go-mrbvm` for the official mruby tests.

## Quality gates

Every milestone must satisfy:

1. `gofmt -l .` is empty and `go vet ./...` passes.
2. `go test ./...` passes, including golden IR/asm tests.
3. `make cpython-parse` passes.
4. The milestone corpus passes on `go-mrbvm`.
5. The reference mruby run passes for cases not marked as requiring bigint.
6. Every new syntax node has a rejection test or a codegen test.
7. No compiler panic on malformed Python source.
8. New semantics rows in [semantics.md](semantics.md) have corpus cases.

## Risks and mitigation

| Risk | Impact | Mitigation |
| --- | --- | --- |
| Parser is early-stage | Blocking bug or regression | pin pseudo-version, CPython gate, tiny adapter, documented fork path |
| Parser lacks 3.14 syntax | Modern code rejected | state the 3.13 target clearly; upgrade when upstream supports it |
| Python/Ruby semantic gaps | Wrong output | explicit `Py` helpers, differential corpus, no silent fallbacks |
| Big integers on C mruby | Wrong numeric results | require bigint gem for reference runs; mark cases |
| Dict/set key model | Subtle container bugs | single `Py.hash_key` implementation, property-style tests |
| Generator/Fiber cost | Slow or leaking programs | lazy corpus, bounded-memory tests, VM limits |
| CPython tests assume internals | Behavioral suite is hard | tiered approach, allowlists, skip reasons |
| Scope creep | v0.1 slips | fixed v0.1 matrix; deferred list in semantics §17 |
