# Embedding py2mrb

py2mrb compiles a closed-world Python subset to standalone mruby bytecode. The
runtime `pylib.mrb` is embedded at compile time, so execution needs no runtime
file. The embedding application can still register host modules by setting
`$py2mrb_host_setup` before the compiled program starts; the embedded runtime
runs that proc after `PyHostBridge` is defined.

## Host module bridge

The runtime exposes `PyHostBridge`:

```ruby
PyHostBridge.register("host", {
  "greet" => Proc.new { |name, kwargs|
    "hello " + name.to_s + kwargs["suffix"].to_s
  },
  "counter" => 1
})
```

The macro can then use normal Python imports:

```python
import host
from host import greet

print(host.counter)
print(greet("macro", suffix="!"))
```

Functions registered as `Proc` or `Method` become `HostFunction` values:

- positional arguments arrive first;
- keyword arguments arrive as a `Py::Dict` in the final positional slot;
- a host exception is converted to `RuntimeError` unless it is already a
  `Py::BaseException`;
- `PyHostBridge.register` copies the mapping into a `Py::Dict`.

Host-module attributes can be read, assigned, and deleted from Python. Static
modules keep those changes in their module mapping. Calling a host module's
functions with keyword arguments works for both direct imports and attribute
calls; a host `Proc` registered through `PyHostBridge.register` receives the
keyword `Py::Dict` in its final positional argument.

## Dynamic host modules

`PyHostBridge.register_module` registers a module backed by callbacks rather
than a fixed snapshot. It is the generic hook used by precompiled Python
modules and is also available to custom hosts:

```ruby
PyHostBridge.register_module(
  "config",
  Proc.new { |name|
    if settings.key?(name)
      settings[name]
    else
      raise Py::AttributeError, "module 'config' has no attribute '" + name.to_s + "'"
    end
  },
  Proc.new { |name, value| settings[name] = value },
  Proc.new { |name| settings.delete(name) },   # optional deleter
  ["version", "host"]                          # optional attribute names for dir()
)
```

The getter receives the attribute name as a Python string and returns the
Python-visible value. It reports a missing attribute by raising
`Py::AttributeError` (or returning `Py::UNDEFINED`). The optional setter and
deleter receive the name and value; attributes the callbacks do not handle are
kept in the module's own overflow dictionary, just like a Python module
`__dict__`. A module's `__name__` falls back to its registered name when the
provider does not define it.

## Precompiled Python modules

A Python module can be compiled ahead of time and provided by the host, so a
separately compiled macro can use `import name` or `from name import ...`
without the module's `.py` source at compile time or run time.

```sh
py2mrb -m rayweave -no-runtime -o rayweave.mrb rayweave.py
py2mrb -no-runtime -o app.mrb app.py
```

`-m NAME` (or `--module NAME`) compiles `NAME` as an importable module. The
name is a dotted Python module name. With `-no-runtime` the bytecode expects
the host to load `pylib.mrb` once; omit `-no-runtime` to embed the runtime in
the module `.mrb` as with a normal program. `-I DIR` adds a project-module
search directory during compilation.

When the module `.mrb` executes, its top-level code runs once and registers a
live `PyHostBridge` module under `NAME`:

- module-level globals, functions, and classes become attributes of `NAME`;
- reads, assignments, and `del` operations on module attributes stay
  synchronized with the module's globals used by its own functions;
- `NAME.__name__` is the registered module name;
- unresolved imports inside the module use the runtime import path at
  execution time, just as unknown imports do in any program;
- the compiler generates hidden getter/setter/deleter accessors inside the
  module bytecode, so no source or `eval` is needed at run time.

The host executes the shared runtime, then the precompiled module(s), then the
program in the same VM state. For example, with `go-mrbvm`:

1. load/execute `pylib.mrb` (or let a module compiled with an embedded runtime
   load it);
2. execute `rayweave.mrb`;
3. execute `app.mrb`, compiled with `-no-runtime` when the runtime is already
   loaded.

With a Ruby preload wrapper, compiling the module with its embedded runtime
and the program with `-no-runtime` also works:

```sh
gomruby -r rayweave.mrb app.mrb
```

Avoid placing `rayweave.py` in the program directory or a `-I` directory when
the module is meant to be supplied at run time: a source file found at compile
time is treated as a normal project module and flattened into the program
instead of becoming a runtime import.

The embedded module code registers itself through
`PyHostBridge.register_module(NAME, getter, setter, deleter, keys)`. Because
the registration name is only a module-name key, any host can choose any
import name and provide any number of precompiled Python modules the same way.

## Bytecode metadata

Every binary written by `py2mrb.DumpBinary`, `CompileBytes`, or
`CompileModuleBytes` carries two generic markers:

- the RITE header compiler-name field (offset 12–15) is `PY2M` with compiler
  version `0000`;
- a `META` optional section sits after `IREP`/`DBG`/`LVAR` and immediately
  before `END`.

The `META` payload is UTF-8 `key=value` text starting with the format line
`rite-meta/1`:

```text
rite-meta/1
language=python
compiler=py2mrb
compiler_version=0.3.4
requires=pylib
embedded=pylib
module=rayweave
```

- `language` and `compiler` identify the source language and compiler.
- `requires` names runtimes the bytecode needs before it can run. Python code
  records `requires=pylib`.
- `embedded` names runtimes already included in the same `.mrb`. It is present
  unless the binary was compiled with `-no-runtime` (or without
  `Options.Runtime`).
- `module` is present only for `-m NAME` precompiled modules.
- Keys may repeat where values are sets (`requires`, `embedded`); unknown keys
  are ignored by hosts. Values may not contain newlines or NUL.

`META` is last so existing RITE loaders stay compatible: mruby 4.1.1 stops
scanning sections when it meets the unknown `META` id and runs the already
loaded `IREP`/`DBG`/`LVAR` sections, while go-mrbc and go-mrbvm skip unknown
sections by size. Binaries without `META` (for example `mrbc` output) are
ordinary RITE bytecode.

A host can inspect the metadata without decoding ireps or executing code:

```go
meta, found, err := py2mrb.ReadMetadata(data)
if err != nil {
    return err // malformed RITE container or META payload
}
if found && meta.Language == "python" {
    if meta.RequiresRuntime(py2mrb.RuntimePylib) && !meta.EmbedsRuntime(py2mrb.RuntimePylib) {
        // Execute the host's bundled pylib.mrb in the same VM first.
    }
}
```

Reject unknown `requires` entries or unsupported `rite-meta/N` formats before
execution. A binary with `embedded=pylib` includes the runtime child irep and
does not need a separate preload.

## Capability allowlist

By default only the built-in runtime modules are visible. An embedding can
restrict imports with:

```ruby
PyHostBridge.set_allowed_modules(["host", "sys", "math", "json"])
```

`None`/`nil` restores the unrestricted runtime module set. A denied import
raises `ImportError`, so macro feature checks keep working:

```python
try:
    import socket
except ImportError:
    use_offline_path()
```

The allowlist is a runtime policy, not a compiler policy. The host should also
avoid registering functions that expose filesystem, network, process, or
credential capabilities unless the macro profile permits them.

## Go integration

A Go embedding based on `go-mrbvm` performs the same setup in `bundle.Options.Setup`
or `mrbvm.Options`:

1. create the VM state;
2. define or evaluate `$py2mrb_host_setup` before executing the program;
3. read each `.mrb` with `py2mrb.ReadMetadata`; if `requires=pylib` is present
   without `embedded=pylib`, execute the host's bundled `pylib.mrb` first;
4. the embedded runtime calls the host setup hook after defining
   `PyHostBridge`;
5. execute the compiled `.mrb` (and any precompiled module `.mrb` files before
   the program that imports them).

`examples/embedding/` contains a runnable Ruby-host example, and
`examples/precompiled-module/` demonstrates a precompiled Python module.

## Keep the macro boundary explicit

For application macros, prefer:

- a small, versioned host API instead of a large stdlib surface;
- immutable scalar/list/dict values at the boundary;
- explicit error conversion to Python exceptions;
- deterministic clocks and random sources supplied by the host;
- an allowlist plus execution limits in the VM.

These choices matter more than full CPython compatibility for a safe embedded
macro language.
