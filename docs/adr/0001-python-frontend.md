# ADR 0001: Python frontend

> **Status: Superseded by [ADR 0002](0002-pure-go-frontend.md).**
> This ADR records the original CPython-bridge proposal. The project adopted a
> pure-Go parser instead; ADR 0002 explains the comparison and decision.

- **Status:** Superseded
- **Date:** 2026-11-29
- **Decision owner:** py2mrb maintainers

## Context

py2mrb is a Go program that compiles Python 3 to mruby bytecode. It needs a
Python parser that:

- covers modern Python 3 syntax (f-strings, walrus, positional-only
  parameters, pattern matching nodes at least for rejection, exception
  groups for good errors);
- reports precise line and column positions;
- keeps the compiler a single static binary with no cgo;
- is practical to test across Python versions;
- does not execute user code;
- can eventually be embedded without requiring a CPython installation.

`go-mrbc` solved the analogous problem by embedding the Prism parser as
WebAssembly and calling it through `wazero`. There is no equivalent,
maintained, pure-Go Python parser with modern grammar coverage.

## Options

### A. CPython `ast` bridge (chosen for v0.x)

Run the selected interpreter with a fixed script:

```sh
python3 -I -S dump_ast.py program.py
```

The script calls `ast.parse`, serializes the tree to the documented JSON
contract, and exits. Syntax errors are returned as JSON with CPython's
message and position.

**Pros**

- Exact, reference grammar and error messages.
- Full modern syntax with no parser maintenance.
- Positions and AST shapes are what CPython itself uses.
- Small implementation: one Python script plus a Go JSON→syntax adapter.
- Golden JSON fixtures let most tests run without Python.

**Cons**

- Compilation requires a CPython 3.12+ installation.
- AST clause names change between Python versions; the adapter and fixtures
  must track them.
- The Go library cannot compile at runtime in an environment without Python.
- Process startup adds latency (tens of milliseconds) per compilation.
- It is a non-Go stage in an otherwise Go compiler.

### B. Pure-Go parser (`go-python/gpython` or a fork)

**Pros**

- No external process or interpreter.
- Single static binary today.

**Cons**

- The available pure-Go parser targets an old Python 3 grammar (roughly
  3.4): no f-strings, walrus, positional-only parameters, or match.
- Extending an indentation-sensitive parser to modern Python is a project of
  its own.
- The upstream project is not actively tracking CPython grammar.

This option was rejected for v0.x. It could be reconsidered only as a
long-term fork with a dedicated grammar workstream.

### C. RustPython parser compiled to WebAssembly

Compile `rustpython-parser` (or an equivalent maintained parser) to
`wasm32-wasi`, expose a small JSON interface, embed the `.wasm` with
`go:embed`, and run it with `wazero`, exactly as `go-mrbc` embeds Prism.

**Pros**

- Modern Python grammar with a maintained upstream.
- Pure-Go runtime and a single static binary.
- Same architecture as `go-mrbc`, so the ecosystem stays consistent.
- No Python installation for users.

**Cons**

- Requires a Rust toolchain and a separate build/release artifact.
- The WASM module and its JSON shim become part of the supply chain.
- AST conversion and error mapping still need work.
- Upstream parser behavior and Python compatibility must be validated.

This is the preferred **v1.0** target.

### D. Hand-written parser

**Pros**

- Full control over the grammar and diagnostics.

**Cons**

- Indentation-sensitive lexing, f-strings, and a large grammar are a
  multi-month effort before the compiler can start.
- Error message compatibility with CPython is difficult.
- It duplicates mature work.

Rejected.

## Comparison

| Criterion | A. CPython bridge | B. Pure-Go | C. RustPython WASM | D. Hand-written |
| --- | --- | --- | --- | --- |
| Modern grammar | exact | old | current | as implemented |
| External runtime | CPython 3.12+ | none | none | none |
| Build toolchain | none | Go | Rust + Go | Go |
| Startup cost | process | none | WASM init | none |
| Parser maintenance | low | high | medium | high |
| Error fidelity | CPython | low | medium | medium |
| Embedding | poor | good | good | good |
| Time to first compiler | days | months | weeks | months |

## Decision

1. **v0.x uses option A**, behind a `frontend.Parser` interface.
2. The JSON AST contract and `internal/syntax` model are the stable seam.
   Code generation and analysis never import CPython-specific structs.
3. Golden AST fixtures from Python 3.12–current are committed so the decoder
   and lowering tests run without Python.
4. The CLI accepts `--python PATH`; the compiler reports a clear error when
   the interpreter is missing or older than 3.12.
5. **v1.0 replaces the parser with option C**, keeping the contract and
   fixtures. The release is gated on the full differential corpus passing
   with the WASM parser.

## Consequences

### Positive

- The compiler work starts immediately on the interesting part: Python
  semantics and bytecode generation.
- CPython is the reference parser and the reference behavior oracle, so
  grammar and semantics stay aligned.
- Parser replacement is an implementation detail behind an interface and a
  versioned JSON contract.

### Negative

- v0.x cannot be described as a fully self-contained Go compiler.
- Users need Python 3.12+ to compile, though not to run the output.
- AST changes across Python releases require adapter updates and fixture
  refreshes.

### Mitigations

- Keep the AST dump script tiny and dependency-free (`ast`, `json`, `sys`).
- Pin the contract by tests, not by a Python package version.
- Run the contract matrix in CI (3.12, 3.13, 3.14, current) and reject
  unsupported versions explicitly.
- Record every adapter change as a test fixture diff so grammar drift is
  visible.
- Treat the v1.0 parser replacement as a drop-in: the interface accepts
  source bytes and returns the same syntax tree.

## Revisit triggers

Revisit this decision if any of the following happens:

- a maintained pure-Go parser with full Python 3.12+ grammar and good
  positions appears;
- CPython AST churn makes the adapter disproportionately expensive;
- embedding requirements make the Python dependency unacceptable before
  v1.0;
- the WASM parser proves easier to ship than expected.

## References

- [Architecture: Frontend](../architecture.md#frontend)
- [Testing: AST decoding](../testing.md#unit-and-golden-tests)
- CPython `ast` module documentation
- RustPython parser crate
- `go-mrbc` Prism/WASM integration as prior art
