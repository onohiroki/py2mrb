# Python to mruby semantics

This document is the normative specification for the **v0.1 subset** of
py2mrb. It describes how Python constructs are represented, lowered, and
executed on mruby 4.1.1. It is provisional until the corresponding milestone
lands; each section names the milestone that adds test coverage.

The grammar target is **Python 3.13**, matching the pure-Go `grove` parser.
Python 3.14-only syntax (t-strings and PEP 758 parenthesis-free `except`
tuples) is rejected until the parser supports it.

The reference for behavior is **CPython 3.13**. The reference for bytecode
validity is **go-mrbvm** and **mruby 4.1.1**. The reference is not Ruby: where
Python and Ruby disagree, this document and `runtime/pylib` define the Python
behavior.

py2mrb targets closed-world macro scripts. `eval`, `exec`, dynamic imports,
third-party packages, and concurrency are outside the profile even when they
are expressible in Python; see §17.

Status notation: **M1**–**M5** are milestones from [roadmap.md](roadmap.md).
Items marked *deferred* are rejected at compile time in v0.1.

Implementation status: the core semantics below for expressions, control flow,
functions, closures, classes, exceptions, `with`, comprehensions, generators,
basic `match`, and the builtin subset are implemented and run on both VMs.
`yield from` delegation edge cases, advanced `match` patterns, and full
multiple-inheritance MRO are deferred. Keyword arguments, keyword-only
parameters, `**kwargs`, decorators, relative imports, and project imports are
implemented.

## 1. Compilation model

### 1.1 Modules and globals

A program is one entry module plus every project module it imports, resolved
at compile time.

- Project modules are flattened into the root irep in dependency order.
- Each module has a hidden prefix such as `__py_helpers__`. Functions and
  classes are renamed with that prefix; module globals become Ruby globals
  such as `$py___py_helpers__VALUE`.
- Module-level variables that can be rebound, and names declared `global` in a
  function, use the module's prefixed globals. Reading an unbound global
  raises `NameError` at the point of use.
- The entry module's top-level statements run after imported modules. The
  value of the last statement is discarded; the process exit status is 0
  unless an uncaught exception or `sys.exit(n)` occurs.
- A program can also be compiled as an importable **precompiled module**
  (`CompileModule`, `py2mrb -m NAME`). Its top-level statements run when the
  host executes its `.mrb`; they initialize the module globals, set
  `__name__` to `NAME`, and then register a live module under `NAME` with
  `PyHostBridge` so another, separately compiled program can resolve
  `import NAME` at run time. Module globals are initialized to `Py::UNDEFINED`,
  so an unassigned or deleted global is absent from the module namespace and
  raises `NameError` if read from module code.
- `py2mrb.DumpBinary` / `CompileBytes` / `CompileModuleBytes` write `PY2M` in
  the RITE header compiler-name field and add a `META` section recording
  `language=python`, `requires=pylib`, and `embedded=pylib` when the runtime is
  embedded. The metadata does not change program semantics; it lets a host
  decide whether to preload `pylib.mrb` before executing the bytecode.
- Standard modules are runtime objects (`Py::Math`, `Py::Sys`, `Py::GC`,
  `Py::IO`, ...). Unknown modules are imported at run time and raise
  `ImportError`.
- Relative imports and `import *` are deferred.

Reserved names: `Py` and the hidden prefix `__py_*`. A program that defines a
top-level name in this set is rejected.

### 1.2 Functions and callables

- A top-level function becomes a prefixed method on `Object` (entry functions
  keep their Python name).
- A nested function or `lambda` becomes a Ruby `Proc` that closes over the
  enclosing function's locals.
- A function value is a Ruby `Method` or `Proc`; both are accepted by
  `Py.call`.
- Python defaults are evaluated once, at definition time, and stored in a
  hidden slot. The function prologue applies them; they are not re-evaluated
  per call.
- Positional-only (`/`), keyword-only (`*`), `*args`, and `**kwargs`
  signatures are bound by the `Py.bind` helper according to Python rules.
- Recursion uses the normal method or upvar binding; there is no special
  recursion construct.
- A function's `__name__`, `__doc__`, and other attributes are not exposed in
  v0.1 unless stated otherwise.

### 1.3 Classes and instances

- A class becomes a Ruby class in its module namespace.
- Methods become Ruby instance methods. The first parameter (conventionally
  `self`) maps to `R0`.
- Instance attributes collected by static analysis become instance variables
  with generated accessors. Classes that use dynamic attributes
  (`getattr`, `setattr`, `__dict__`) use a per-instance `Py::Dict` fallback.
- Class-body assignments become class attributes stored on the class object.
- `C(...)` compiles to `Py.construct(C, args, kwargs)`, which calls
  `__init__` and verifies that it returns `None`.
- Inheritance supports a single effective superclass. When several bases are
  given, the first non-`object` base is used as the Ruby superclass and the
  remaining bases are accepted but do not contribute methods or a C3 MRO.
- `super()` and `super().method(...)` call the parent implementation through
  Ruby `super` or `Py.super_send`.

### 1.4 Dunder mapping

Common Python special methods map to Ruby methods or `Py` operations. The
analyzer records which ones a class defines; `Py` helpers dispatch to them.

| Python | mruby / `Py` | Notes |
| --- | --- | --- |
| `__init__` | `initialize` | called by `Py.construct`; must return `None` |
| `__str__` | `to_s` | used by `Py.str` |
| `__repr__` | `inspect` | used by `Py.repr` |
| `__len__` | `length` / `Py.len` | truthiness and `len` |
| `__bool__` | `Py.truthy` | must return a bool |
| `__eq__`, `__ne__` | `Py.eq`, `Py.ne` | fallback to identity |
| `__lt__`, `__le__`, `__gt__`, `__ge__` | `Py.compare` and ordering helpers | reflected fallbacks |
| `__hash__` | `hash` | `Py::Dict` / `Py::Set` key identity |
| `__getitem__`, `__setitem__`, `__delitem__` | `Py.getitem` / `setitem` / `delitem` | includes slicing |
| `__contains__` | `Py.contains` | `in` |
| `__iter__`, `__next__` | `Py.iter`, `Py.next` | `Py.iter` normalizes the iterator protocol; classes may also implement `each` |
| `__call__` | `Py.call` | callable instances |
| `__add__`, `__sub__`, `__mul__`, `__truediv__`, `__floordiv__`, `__mod__`, `__pow__` | `Py.add` and friends | reflected forms included |
| `__neg__`, `__pos__`, `__invert__` | `Py.neg`, `Py.pos`, `Py.invert` | unary operators |
| `__enter__`, `__exit__` | `Py.enter`, `Py.exit` | `with` |
| `__getattr__`, `__setattr__`, `__delattr__` | dynamic attribute fallback | deferred in v0.1 |

`__new__`, descriptors, metaclasses, and `__slots__` are deferred.

## 2. Values

| Python | mruby representation | Notes |
| --- | --- | --- |
| `None` | `nil` | `str(None)` is `"None"`; `None` is the only nil value |
| `bool` | `true` / `false` | distinct from `nil`; `True == 1` |
| `int` | Ruby `Integer` | arbitrary precision; requires bigint support |
| `float` | Ruby `Float` | IEEE 754 double |
| `str` | Ruby `String` | UTF-8; length and indexing count code points |
| `list` | Ruby `Array` | mutable |
| `tuple` | `Py::Tuple` | immutable wrapper; hashable |
| `dict` | `Py::Dict` | Python key normalization; insertion ordered |
| `set` | `Py::Set` | Python key normalization; iteration order unspecified |
| `range` | `Py::Range` | `start`, `stop`, `step`; enumerable |
| function | `Method` or `Proc` | see §1.2 |
| bound method | a Ruby `Method` | `obj.method` as a value |
| class | Ruby `Class` | `Py.construct` handles construction |
| module | runtime module object | `Py::Math`, `Py::Sys`, ...; project modules are compile-time namespaces |
| iterator | `Enumerator` | `Py.iter` normalizes user iterators |
| generator | `Enumerator` | body compiled as an enumerator block |
| exception | `Py::BaseException` instance | see §12 |

`bytes`, `bytearray`, `memoryview`, and `frozenset` are implemented as runtime
types. `complex` and user-defined `__slots__` objects are deferred.

## 3. Truthiness (M1)

`Py.truthy(x)` implements Python truthiness:

| Value | Truthy? |
| --- | --- |
| `None` | false |
| `False` | false |
| `0`, `0.0`, `-0.0` | false |
| `""` | false |
| `[]`, `()`, `{}`, `set()` | false |
| `range(0)` | false |
| user object | `__bool__()` if defined, else `len(x) != 0` if `__len__` is defined, else true |
| everything else | true |

`if`, `while`, `and`, `or`, `not`, `assert`, and comprehensions use this
helper. A value that defines `__bool__` returning a non-bool is a runtime
`TypeError`, as in Python.

## 4. Equality, ordering, and hashing (M2)

### 4.1 Equality

`Py.eq(a, b)`:

- `bool` is compared as an integer (`True == 1`, `False == 0`);
- `int` and `float` compare numerically (`1 == 1.0`);
- lists compare element-wise and require the other operand to be a list;
- tuples compare element-wise and require a tuple;
- a list never equals a tuple;
- dicts and sets compare by contents using Python key equality;
- user objects use `__eq__` when defined, otherwise identity;
- otherwise the result is `false` (never a Ruby-specific coercion).

`!=` is the negation. `is` uses object identity (`equal?`); `is not` negates.
Interned constants (`None`, `True`, `False`) are compared statically. Identity
of small integers and strings is implementation-defined in CPython and may
differ here; programs must not rely on it.

### 4.2 Ordering

`Py.lt`, `Py.le`, `Py.gt`, `Py.ge`, and `Py.compare` implement:

- numeric ordering across `bool`, `int`, and `float`;
- string ordering by Unicode code point;
- list and tuple lexicographic ordering;
- set subset/superset for `<`, `<=`, `>`, `>=`;
- user `__lt__` and friends, with reflected fallbacks;
- `TypeError` for unsupported pairs.

Chained comparisons (`a < b <= c`) evaluate each operand once and short
circuit.

### 4.3 Hashing and dict keys

`Py.hash_key(x)` normalizes Python keys:

- `True` → `1`, `False` → `0`;
- a float with an integral value → the corresponding integer;
- `None` → a dedicated key;
- a tuple → a tuple of normalized elements;
- a string → itself;
- a user object → `__hash__` if defined, otherwise `TypeError` (mutable
  objects such as lists and dicts are unhashable).

`Py::Dict` stores the first-inserted key object and the latest value, so
iteration yields the original key while `1`, `1.0`, and `True` address the
same entry. `Py::Set` uses the same normalization. `hash(x)` returns an
integer; its value may differ from CPython's and must not be persisted.

## 5. Numbers (M2)

| Expression | Lowering |
| --- | --- |
| `a + b`, `a - b`, `a * b` | `Py.add`, `Py.sub`, `Py.mul` |
| `a / b` | `Py.div` (true division; always float, including int / int) |
| `a // b` | `Py.floordiv` (floor, not truncation) |
| `a % b` | `Py.mod` (sign of divisor) |
| `divmod(a, b)` | `Py.divmod` |
| `a ** b` | `Py.pow` (negative exponent → float) |
| `-a`, `+a`, `~a` | `Py.neg`, `Py.pos`, `Py.invert` |
| `a & b`, `a \| b`, `a ^ b` | `Py.bitand`, `Py.bitor`, `Py.bitxor` |
| `a << b`, `a >> b` | `Py.lshift`, `Py.rshift` (negative shift → `ValueError`) |
| `abs(a)` | `Py.abs` |
| `round(a)`, `round(a, n)` | `Py.round` (banker's rounding) |

Rules:

- Booleans are integers in arithmetic: `True + True == 2`.
- `int / int` produces a float; division by zero raises `ZeroDivisionError`.
- Mixed `int`/`float` arithmetic promotes to float. Very large integers may
  lose precision when compared with or converted to floats; the result
  follows the target VM's double arithmetic.
- `int` is arbitrary precision. The C mruby 4.1.1 build must include bigint
  support; `go-mrbvm` provides it natively. A decimal literal longer than 255
  digits exceeds the RITE bigint pool entry and is built at run time with
  `Py.int_from_str`; CPython's 4,300-digit conversion limit is enforced at
  compile time.
- Very long string literals are split into chunks and concatenated at run
  time because a RITE pool string is limited to 65,535 bytes.
- Float formatting for `str`/`repr` is implemented by `Py.float_str` for the
  common range; exact CPython formatting of extreme exponents is a documented
  divergence.
- `NaN` and infinity follow IEEE 754; `NaN != NaN`.
- Complex numbers are deferred.

## 6. Strings and f-strings (M2)

- `str` is Unicode text, not bytes. `len(s)`, indexing, and slicing count
  code points.
- `s + t` requires both operands to be `str`; otherwise `TypeError`.
- `s * n` repeats, with the usual Python negative and zero behavior.
- `x in s` is a substring test; `s[i]` returns a one-character string.
- Comparison is by code point, matching Python for valid UTF-8.
- `str()` and `repr()` are separate. `Py.repr` produces Python-style quotes
  and escapes; `Py.str` is the user-facing form. `repr` of arbitrary objects
  uses `__repr__` when defined.
- f-strings become a sequence of `Py.str`/`Py.repr` conversions and literal
  parts. Conversion flags `!r`, `!s`, and `!a` are supported; `!a` uses
  `Py.ascii`.
- Format specifications (`f"{x:>10.2f}"`) support width, alignment, fill,
  sign, zero padding, and the `d`, `f`, `e`, `g`, `s`, `x`, `X`, `o`, `b`
  presentation types. Locale-aware and nested-spec forms are deferred.
- `%` formatting on strings supports the common `%s`, `%r`, `%d`, `%i`,
  `%f`, `%x`, `%o`, `%%`, width, and precision forms. Mapping keys and
  starred width are deferred.
- Supported methods: `upper`, `lower`, `strip`, `lstrip`, `rstrip`, `split`,
  `rsplit`, `splitlines`, `join`, `startswith`, `endswith`, `find`, `rfind`,
  `index`, `rindex`, `count`, `replace`, `isdigit`, `isalpha`, `isalnum`,
  `isspace`, `islower`, `isupper`, `title`, `capitalize`, `zfill`, `format`.
  Unicode case mapping may differ from the host Ruby version in rare cases.
- `bytes` methods such as `decode`, `hex`, `find`, `split`, `strip`, and
  `replace` are implemented; `str.encode` remains deferred.
- `re` provides a pure-Ruby subset: literals, classes, anchors, groups,
  named groups, lookahead/lookbehind assertions, alternation,
  `*`/`+`/`?`/`{m,n}`, `match`, `search`, `fullmatch`, `findall`, `finditer`,
  `sub`, and `split`. Matching positions and `\w`/`\s` cover common Unicode
  characters; advanced Unicode properties and case folding remain deferred.
- t-strings (PEP 750) are Python 3.14-only and rejected by the v0.1 grammar
  target.

## 7. Containers and slicing (M2)

### 7.1 Lists

`list` is a Ruby `Array` with Python operations routed through helpers where
behavior differs:

| Operation | Behavior |
| --- | --- |
| `a[i]`, `a[i] = v`, `del a[i]` | `Py.getitem` / `Py.setitem` / `Py.delitem`; out of range raises `IndexError` |
| `a[i:j:k]` | `Py.slice`; clamped bounds, negative indices, `step == 0` raises `ValueError` |
| `len(a)` | `Py.len` |
| `a.append(x)`, `a.extend(it)`, `a.insert(i, x)` | Python semantics; insertion index clamps |
| `a.pop()`, `a.pop(i)` | default last; empty or bad index raises `IndexError` |
| `a.remove(x)` | raises `ValueError` when absent |
| `a.index(x, start, stop)` | raises `ValueError` when absent |
| `a.count(x)` | Python equality |
| `a.sort(key=None, reverse=False)` | stable; returns `None`; mutates |
| `a.reverse()` | returns `None` |
| `a.copy()` | shallow copy |
| `a.clear()` | empties in place |
| `a + b`, `a * n` | new list; no aliasing surprises |
| `a += b` | in-place extend, preserving identity of `a` |

### 7.2 Tuples

`Py::Tuple` is immutable and hashable. It supports indexing, slicing,
iteration, `len`, concatenation, repetition, `count`, and `index`.
Comparison with a list is always false. Unpacking works the same as for
lists.

### 7.3 Dicts

`Py::Dict` preserves insertion order and Python key equality.

Supported operations: `d[k]`, `d[k] = v`, `del d[k]`, `k in d`, `len`,
iteration over keys, `get`, `setdefault`, `pop`, `popitem` (last inserted),
`update`, `clear`, `copy`, `keys`, `values`, `items`, and `fromkeys`.
Missing-key access raises `KeyError`.

In v0.1, `keys()`, `values()`, and `items()` return lists of the current
contents rather than live views. View identity, lazy updates, and set
operations on views are deferred.

### 7.4 Sets

`Py::Set` supports `add`, `remove` (`KeyError` when absent), `discard`, `pop`,
`clear`, `copy`, `update`, and `union`, `intersection`, `difference`,
`symmetric_difference`, plus the corresponding operators, `issubset`,
`issuperset`, and `isdisjoint`. Set iteration order is unspecified and may
differ from CPython. `frozenset` is implemented as an immutable set.

### 7.5 Unpacking and deletion

- `a, b = expr` and `a, *rest = expr` evaluate the iterable once and check the
  element count, raising `ValueError` on a mismatch.
- Nested targets work recursively.
- `del name` removes a local binding or a module global; reading it afterward
  raises `NameError`.
- `del a[i]` and `del d[k]` use the container helpers.
- `del a[i:j]` is supported for lists.

## 8. Iteration (M2)

- `for` evaluates its iterable once.
- Built-in containers, strings, ranges, `enumerate`, `zip`, `map`, `filter`,
  and generators iterate through Ruby `each`.
- User classes with `__iter__` return an iterator object; `__next__` is
  called until it raises `StopIteration`. `Py.iter` wraps this protocol in an
  `Enumerator`.
- `next(iterator)` raises `StopIteration` when exhausted; the two-argument
  form returns the default.
- `break`, `continue`, and `return` inside a `for` body use block control
  flow and run `finally` handlers correctly.
- `for ... else` runs the `else` block only when the loop finishes without
  `break`. `while ... else` is analogous.
- Mutating a list while iterating follows the underlying `Array#each`
  behavior; this matches Python's index-based iteration for common cases and
  is covered by tests.
- `reversed`, `sorted`, `sum`, `min`, `max`, `any`, `all`, `zip`,
  `enumerate`, and `map` follow Python laziness where Python returns an
  iterator. `list(...)` materializes.

## 9. Calls and arguments (M2)

- Arguments are evaluated left to right.
- A call may mix positional arguments, keyword arguments, `*iterable`, and
  `**mapping`. The code generator builds ordered containers and uses
  `Py.callv` whenever the form is not a simple direct call.
- Binding rules match Python:
  - positional-only parameters reject keyword use;
  - duplicate values for a parameter raise `TypeError`;
  - missing required arguments raise `TypeError`;
  - unexpected keywords raise `TypeError`;
  - extra positional arguments are collected by `*args`;
  - extra keywords are collected by `**kwargs`;
  - defaults are applied in declaration order.
- Keyword evaluation keeps source order in the keyword container.
- Calling a non-callable raises `TypeError`.
- Calling a class constructs an instance through `Py.construct`.
- `obj.method` without a call produces a Ruby `Method`, preserving the
  receiver when called later.

## 10. Statements (M1–M4)

### 10.1 Assignment

- Simple and chained assignment evaluate the right-hand side once.
- Augmented assignment evaluates the target's container and index once.
  In-place operations are used for mutable containers (`list += ...`,
  `set |= ...`); immutable values rebind.
- Annotated assignment (`x: int = 1`) behaves as assignment; the annotation
  itself is ignored in v0.1.
- Assignment expressions (`:=`) are supported in M4.

### 10.2 Conditionals and loops

- `if`/`elif`/`else` uses Python truthiness.
- `while` re-evaluates the condition each iteration; `else` uses a completion
  flag.
- `pass` evaluates to `nil` and emits no code beyond a label where needed.
- `assert expr, msg` raises `AssertionError(msg)` when the expression is
  false. Assertions are always enabled.

### 10.3 Functions and classes

- A `def` statement evaluates defaults once, then creates the function value.
- A `class` statement executes its body in a new namespace, then creates the
  class after the body completes.
- Decorators are applied bottom-up after the function or class object is
  created.
- `@staticmethod`, `@classmethod`, and `@property` are recognized. Arbitrary
  function, class, and method decorators are applied bottom-up. Decorated
  methods are installed as Ruby instance methods so inheritance and bound
  calls continue to work; property getter/setter/deleter forms use the
  dedicated property path.
- Docstrings are not stored in `__doc__` in v0.1.
- `global` and `nonlocal` declarations affect binding resolution and emit no
  code.
- A function with `yield` is a generator (M4); calling it returns an
  `Enumerator` without executing the body.

### 10.4 `with` (M4)

`with` is supported for context managers:

- the context expression is evaluated once;
- `__enter__()` is called and its result is bound to the optional `as`
  target;
- the body runs normally;
- on exit, `__exit__(exc_type, exc, tb)` is called with `None` values on the
  normal path, or with the active exception;
- if `__exit__` returns a true value, the exception is suppressed;
- `with a() as x, b() as y:` nests in source order, and a failure in one
  `__enter__` runs the `__exit__` of the managers already entered.

`__enter__` and `__exit__` follow the dunder mapping in §1.4. `contextlib` is
not part of the v0.1 standard library.

### 10.5 `match` (M4)

`match` supports literals, `None`/`True`/`False` singletons, captures,
wildcards, sequence patterns without a rest element, mapping patterns without
`**rest`, keyword class patterns, or-patterns, and guards. Sequence rest
patterns, mapping rest patterns, and positional class patterns are deferred.
Bindings from a failed pattern may remain visible; the case body is not
executed.

## 11. Comprehensions and generators (M4)

- List, set, dict, and generator expressions lower to an immediately invoked
  closure with its own scope.
- `for` clauses are nested in source order; `if` filters run after each
  binding.
- The outermost iterable is evaluated in the enclosing scope, as in Python.
- List/set/dict comprehensions are eager. Generator expressions are currently
  materialized into a list and wrapped in an `Enumerator`; they support
  `next()` and iteration but are not lazy.
- Assignment expressions inside a comprehension bind in the containing
  function scope, following Python 3.8 rules.
- A generator function returns an `Enumerator`. `yield value` suspends and
  produces a value; `yield from iterable` delegates.
- `generator.send`, `throw`, and `close` are deferred. `next()` and `for`
  work.
- A `return value` in a generator ends iteration; the value becomes the
  `StopIteration` argument for `next()` where observable.

## 12. Exceptions (M3)

- Python exceptions are Ruby classes under `Py::BaseException`, which inherits
  from `StandardError` so that ordinary Ruby `rescue` and mruby's catch table
  work.
- The v0.1 hierarchy includes `BaseException`, `Exception`, `SystemExit`,
  `KeyboardInterrupt`, `ArithmeticError`, `ZeroDivisionError`,
  `AssertionError`, `AttributeError`, `IndexError`, `KeyError`, `NameError`,
  `NotImplementedError`, `OSError`, `RuntimeError`, `StopIteration`,
  `TypeError`, `UnicodeError`, and `ValueError`.
- `raise E` and `raise E(args...)` construct and raise an instance. A bare
  `raise` re-raises the active exception.
- `raise ... from ...` and implicit exception chaining are deferred.
- `try`/`except`/`else`/`finally` map to mruby rescue/ensure handlers.
  `except` may name a class, a tuple of classes, or be bare. `as name` binds
  the instance for the handler.
- `else` runs only if no exception occurred. `finally` runs on every path,
  including `return`, `break`, and `continue`.
- Uncaught exceptions terminate the program with a non-zero status; the
  traceback is the VM's, with Python source lines when `-g` is used.
- `sys.exit(n)` raises `SystemExit`; uncaught, it exits with status `n`.
  Catching `SystemExit` is supported but discouraged.

## 13. Imports and modules (M3)

- `import math` binds `math` to the runtime `Py::Math` module. The same applies
  to the other shims (`sys`, `gc`, `micropython`, `types`, `errno`, `io`,
  `collections`, `array`, `struct`, `time`, `builtins`).
- Project modules are found in the importing file's directory and
  `Options.ModulePaths`, parsed as UTF-8, and flattened into the program with
  prefixed names. Packages (`pkg/__init__.py`) and dotted names with an alias
  are supported.
- `import helper as h` records the alias; `h.func()` and `h.VALUE` are lowered
  directly to the prefixed method/global.
- `from module import name` binds a method object (function), class constant,
  or global value. `from module import *` is deferred.
- `import a, b` binds both.
- The import graph is resolved before code generation. Cycles are rejected
  with a located error.
- Unknown modules compile to `Py.import_module` / `Py.import_from` and raise
  `ImportError` at run time, so feature checks such as
  `try: import unicodedata` can work. This is also the path used for host
  modules and precompiled Python modules registered in `PyHostBridge`.
- A precompiled module exposes its module-level names, functions, classes, and
  `__name__` as attributes; each attribute read, assignment, and `del` stays
  synchronized with the module's prefixed globals through generated
  getter/setter/deleter accessors. Functions, classes, and methods exported by
  a precompiled module accept keyword arguments across the module boundary.
- Relative `from .module import name` and `from . import submodule` are
  resolved against the importing module's package. `__import__`,
  `importlib`, string-computed imports, and `from ... import *` remain
  deferred.
- `if __name__ == "__main__":` works by setting the entry module's `__name__`
  to `"__main__"` and imported modules' names to their dotted names.

## 14. Builtins (M1–M5)

The v0.1 builtin set is:

```text
abs  all  any  bin  bool  callable  chr  dict  divmod  enumerate
filter  float  format  getattr  hasattr  hash  hex  id  input
int  isinstance  issubclass  iter  len  list  map  max  min  next
object  oct  open  ord  pow  print  range  repr  reversed  round
set  setattr  sorted  str  sum  super  tuple  type  zip
```

Notes:

- `print` supports `sep`, `end`, `file`, and `flush`; default output goes to
  `STDOUT` and is controlled by the host.
- `sorted` is stable and accepts `key` and `reverse`.
- `min` and `max` accept `key` and `default`.
- `sum` accepts `start`.
- `open` is capability-gated by `go-mrbvm`; without the file capability it
  raises `OSError`.
- `type(x)` returns the class object. Three-argument `type(...)` is deferred.
- `id(x)` uses the VM's object identity; values are not comparable with
  CPython.
- `getattr`/`setattr`/`hasattr` operate on the static attribute model and the
  dynamic fallback.
- `input` reads a line from `STDIN`; the prompt is written to `STDOUT`.
- `object` is the root class. `super` is supported in the forms described in
  §1.3.

## 15. Runtime helper API

Generated code calls the `Py` module. The helper names are part of the
compiler/runtime contract and are stable once a milestone lands.

| Group | Helpers |
| --- | --- |
| truth and ordering | `truthy`, `eq`, `ne`, `lt`, `le`, `gt`, `ge`, `compare`, `contains` |
| numbers | `add`, `sub`, `mul`, `div`, `floordiv`, `mod`, `divmod`, `pow`, `neg`, `pos`, `invert`, `bitand`, `bitor`, `bitxor`, `lshift`, `rshift`, `abs`, `round`, `int_from_str` |
| strings | `str`, `repr`, `ascii`, `float_str`, `format`, `format_percent`, `concat_str` |
| containers | `len`, `getitem`, `setitem`, `delitem`, `slice`, `list`, `tuple`, `dict`, `set`, `sort`, `sorted` |
| iteration | `iter`, `next`, `enumerate`, `zip`, `map`, `filter`, `reversed` |
| calls | `call`, `callv`, `bind`, `construct`, `super_send` |
| attributes | `getattr`, `setattr`, `hasattr`, `delattr` |
| modules | `module`, `module_get`, `module_set`; `PyHostBridge.register`, `register_module`, `set_allowed_modules` |
| exceptions | `raise`, `reraise` |
| output | `print` |

The runtime library is written in Ruby and compiled to `pylib.mrb`. It is
embedded as a child irep when compiling, so generated programs run standalone:

```sh
gomruby program.mrb
mruby program.mrb
```

## 16. Known divergences from CPython

These are intentional or accepted in v0.1 and are covered by documented test
metadata:

1. Error messages and traceback formatting differ.
2. `is` for small integers and strings follows VM identity, not CPython
   interning.
3. `id()` and `hash()` values differ and are not stable across runs for
   strings and sets.
4. Set iteration order differs from CPython.
5. `dict.keys()`, `values()`, and `items()` return lists, not live views.
6. Docstrings and annotations are ignored.
7. `list.sort` is stable (as in Python); other Ruby sort behavior is not
   exposed.
8. Unicode case mapping and float formatting may differ in edge cases.
9. Recursion depth, memory limits, and integer-to-string conversion limits
   are imposed by the VM, not by CPython's defaults.
10. `__cause__`, `__context__`, and `__traceback__` are populated for Python
    exceptions raised explicitly or through the call helpers. The `traceback`
    module uses statement-level line tracking for generated functions;
    runtime/helper errors are annotated when they reach a Python `except`
    handler or the top-level uncaught handler.
11. `sys.exit` and `open` are mediated by the VM's sandbox.
12. Multiple-inheritance MRO beyond the first base, metaclasses,
    descriptors, and `__slots__` are not supported.

## 17. Deferred and rejected constructs

The compiler rejects these with a located "unsupported" error in v0.1:

- `async`/`await`, async generators, `async for`, `async with`
- threads, processes, signals, and `multiprocessing`
- `eval`, `exec`, `compile`, `globals`, `locals`, frame introspection
- `__import__`, `importlib`, dynamic imports, `from ... import *`
- third-party packages, C extensions, and network or subprocess access
- Python 3.14-only syntax: t-strings and PEP 758 parenthesis-free `except`
  tuples (parser limitation)
- metaclasses (`metaclass=`), descriptors, and `__slots__`
- multiple-inheritance MRO beyond the first base, and C3 linearization
- `except*` and exception groups
- match rest patterns, mapping rest patterns, and positional class patterns
- `complex`
- `pickle`, `weakref`, `ctypes`, and most modules outside the runtime shim list

## 18. Test obligations

Every table row and rule above needs an executable case in the conformance
corpus. The minimum per section:

| Section | Corpus focus |
| --- | --- |
| 3 | each falsy value in `if`, `and`, `or`, `not`, comprehensions, user `__bool__`/`__len__` |
| 4 | bool/int/float equality, list vs tuple, dict keys `1`/`1.0`/`True`, NaN, identity, chained comparisons |
| 5 | division and floor signs, negative exponents, big integers, bit operations, `round` ties, overflow |
| 6 | indexing, slicing, f-string conversions and format specs, `%` formatting, method edge cases |
| 7 | negative and out-of-range subscripts, slice steps, in-place mutation, sorting stability, dict key normalization, set operations |
| 8 | `for`/`else`, nested loops, break/continue through `finally`, user iterators, laziness |
| 9 | defaults evaluated once, keyword-only and positional-only binding, splats, bound methods, error cases |
| 10 | chained and augmented assignment, unpack mismatches, `global`/`nonlocal`, decorators, generators, `with` enter/exit and exception suppression |
| 11 | comprehension scope and evaluation order, generator laziness and `yield from` |
| 12 | each handler form, `else`/`finally` interactions, re-raise, uncaught exit status |
| 13 | imports with aliases, `__name__`, cycles rejected, missing modules |
| 14 | each builtin's normal and error behavior |

See [testing.md](testing.md) for the corpus format and differential harness.
