# Embedding py2mrb

The host application registers Python-visible modules before executing the
compiled macro. The runtime bridge is intentionally small:

- functions are Ruby `Proc`/`Method` values;
- keyword arguments arrive as a `Py::Dict` in the last positional slot;
- host exceptions become `RuntimeError` unless they are already py2mrb
  exceptions;
- `PyHostBridge.set_allowed_modules` restricts imports to an allowlist.

```sh
../../bin/py2mrb --runtime ../../runtime/pylib/pylib.mrb -o /tmp/app.mrb app.py
mruby -r host.rb /tmp/app.mrb
```

A Go embedding performs the same registration from its VM setup hook and can
read `PyHostBridge` through the VM's constant/method API.

For precompiled Python modules loaded into the same VM, see
`examples/precompiled-module/` and the "Precompiled Python modules" section of
`docs/embedding.md`.
