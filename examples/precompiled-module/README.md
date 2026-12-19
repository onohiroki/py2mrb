# Precompiled Python module example

Compile `demo.py` as an importable module and `app.py` as a program that imports
it at run time. The module `.mrb` embeds the runtime, so preloading it with
`-r` lets the program use `-no-runtime`.

```sh
../../bin/py2mrb -m demo -o /tmp/demo.mrb demo.py
../../bin/py2mrb -no-runtime -o /tmp/app.mrb app.py
gomruby -r /tmp/demo.mrb /tmp/app.mrb
```

Alternatively, with a host-provided runtime:

```sh
../../bin/py2mrb -m demo -no-runtime -o /tmp/demo.mrb demo.py
../../bin/py2mrb -no-runtime -o /tmp/app.mrb app.py
gomruby -r ../../runtime/pylib/pylib.mrb -r /tmp/demo.mrb /tmp/app.mrb
```

Expected output:

```text
demo 1
32 2
hi, macro
100 103
```
