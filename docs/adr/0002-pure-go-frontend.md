# ADR 0002: Pure-Go Python frontend with grove

- **Status:** Accepted
- **Date:** 2026-11-29
- **Decision owner:** py2mrb maintainers
- **Supersedes:** [ADR 0001](0001-python-frontend.md)

## Context

py2mrb compiles Python to mruby bytecode. The project direction is:

- the compiler must be pure Go, with no cgo and no CPython subprocess in the
  build or runtime path;
- the parser must cover modern Python broadly, including f-strings, walrus,
  positional-only parameters, `match`, `with`, and PEP 695 type parameters;
- the AST must carry accurate line, column, and end positions for diagnostics
  and debug information;
- CPython's test suite should be usable as the conformance reference;
- the target is a closed-world macro language, not a general Python runtime.

ADR 0001 chose CPython's `ast` through a JSON bridge to get the compiler
started. That decision is now superseded because a viable pure-Go parser
exists.

## Candidates

| Candidate | Grammar | Output | Dependencies | Notes |
| --- | --- | --- | --- | --- |
| [`ludo-technologies/grove`](https://github.com/ludo-technologies/grove) | Python 3.9–3.13 (3.14 partial) | Typed CPython AST with full spans | `golang.org/x/text` | Hand-written, claims exact `ast.parse` parity |
| [`tamnd/gopapy`](https://github.com/tamnd/gopapy) v2 | Python 3.14 | Own AST, `ast.dump`-style | none | Fast, new, full 3.14 grammar claim |
| [`go-python/gpython`](https://github.com/go-python/gpython) | Python 3.4-era | Own AST | old deps | No f-strings, walrus, match, positional-only |
| CPython subprocess (ADR 0001) | exact | JSON AST | CPython 3.12+ | Rejected: not pure Go |
| RustPython parser as WASM | current | custom JSON | Rust build, wazero | Extra artifact and supply chain |
| Pure-Go tree-sitter (`bonsai`, `gotreesitter`) | current | CST | grammar tables | Not a CPython AST; conversion work |

## Evaluation

Method:

- corpus: every parseable `.py` file under CPython 3.13.7's `Lib/test`
  (1,049 of 1,056 files; the rest are intentionally invalid or non-UTF-8);
- parser correctness: compare the AST with CPython `ast.parse` using grove's
  golden-corpus format (node types, fields, positions, constants);
- broader check: parse CPython 3.14's `Lib/test` (1,146 parseable files) to
  find grammar gaps;
- integration check: package build, API ergonomics, error positions.

Results at evaluation time:

| Candidate | CPython 3.13 test suite | CPython 3.14 test suite | Notes |
| --- | --- | --- | --- |
| grove | 1,049 / 1,049 exact AST | 1,142 / 1,146 parse | 4 failures: t-strings and PEP 758 paren-less `except` |
| gopapy v2 | not evaluated for AST equality | 1,072 / 1,153 parse | 81 failures, including big integer literals, `f"{x=}"`, PEP 701 comments in f-strings, large hex/octal, `1e1000` |
| gpython | not viable | not viable | Python 3.4 grammar |
| CPython bridge | exact by definition | exact | violates pure-Go requirement |

The gopapy failures are not cosmetic: Python integers are arbitrary precision,
and `f"{x=}"` is common modern syntax. Its README claims full 3.14 coverage,
so the implementation is promising but not yet reliable enough for a compiler
baseline.

The 3.13 corpus was checked with the available CPython 3.14 as the AST oracle;
grove's contract is Python 3.13, and the node shapes are identical for
3.13-only source. The gate is reproduced by py2mrb's own acceptance tests.

grove also exposes full `[start, end)` spans; gopapy v2 nodes carry only a
start line and column. Spans are useful for precise diagnostics and future
tooling even though bytecode debug info needs only the line.

## Decision

1. Use **grove** as the parser, pinned by module pseudo-version
   `v0.0.0-20260712160838-e7b607824808`.
2. Target the **Python 3.13 grammar**. Reject Python 3.14-only syntax with a
   located error until grove (or a maintained fork) supports it.
3. Keep the parser behind `frontend.Parser`. Analysis and lowering consume
   grove's CPython-compatible AST; they do not import the parser package.
4. Do not use CPython at build time or run time. CPython is a test oracle only.
5. Add a py2mrb-owned gate that parses every parseable file in CPython 3.13.7's
   test suite. This is in addition to grove's upstream golden suite.
6. Use CPython's test suite in three tiers: parser acceptance, syntax-error
   parity, and a later behavior allowlist (see [testing.md](../testing.md)).

## Consequences

### Positive

- The compiler is a single static Go binary with no cgo and no Python
  installation requirement.
- The frontend covers modern Python broadly and provides CPython-compatible
  positions.
- The parser is replaceable without rewriting analysis or code generation.
- CPython's own test tree becomes a large, free parser corpus.

### Negative

- grove is early-stage and untagged. A pseudo-version pin is less reassuring
  than a semver release.
- It currently lacks two Python 3.14 constructs, so the grammar target is
  3.13.
- `golang.org/x/text` becomes a transitive dependency (BSD-3-Clause).
- A parser bug can only be fixed upstream or in a fork; py2mrb does not own the
  grammar implementation.

### Mitigations

- Pin the exact pseudo-version and re-run the full parser gate on every bump.
- Keep the adapter tiny; all compiler logic lives above the AST.
- Record upstream divergence in this ADR and in release notes.
- If a blocking bug appears, maintain a minimal fork under the same module path
  and document the patch set.
- Re-evaluate gopapy when it fixes arbitrary-precision literals and f-string
  handling; a parser swap is a frontend-only change.

## Revisit triggers

Revisit this decision if:

- grove adds complete Python 3.14 support (then raise the grammar target);
- grove becomes unmaintained or a blocking bug cannot be fixed upstream;
- gopapy reaches reliable CPython 3.14 AST parity;
- a maintained parser with better positions, speed, or license terms appears;
- the CPython test gate drops below 100% for reasons py2mrb cannot work around.

## References

- [grove](https://github.com/ludo-technologies/grove)
- [gopapy](https://github.com/tamnd/gopapy)
- [gpython](https://github.com/go-python/gpython)
- [Architecture: Frontend](../architecture.md#frontend)
- [Testing: CPython suite](../testing.md#cpython-test-suite)
