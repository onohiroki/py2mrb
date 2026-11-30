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
3. the embedded runtime calls it after defining `PyHostBridge`;
4. execute the compiled `.mrb`.

`examples/embedding/` contains a runnable Ruby-host example.

## Keep the macro boundary explicit

For application macros, prefer:

- a small, versioned host API instead of a large stdlib surface;
- immutable scalar/list/dict values at the boundary;
- explicit error conversion to Python exceptions;
- deterministic clocks and random sources supplied by the host;
- an allowlist plus execution limits in the VM.

These choices matter more than full CPython compatibility for a safe embedded
macro language.
