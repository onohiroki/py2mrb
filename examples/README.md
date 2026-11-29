# Examples

These programs are the target for the first milestones. Syntax checking works
now; code generation is in progress.

```sh
py2mrb -c examples/hello.py
```

Planned once M1/M2 land:

```sh
py2mrb -o hello.mrb examples/hello.py
gomruby -r runtime/pylib/pylib.mrb hello.mrb
```

| File | Exercises | Expected output |
| --- | --- | --- |
| `hello.py` | functions, f-strings, `for`, lists | `hello, alice` / `hello, bob` |
| `fizzbuzz.py` | `range`, `if`/`elif`/`else`, modulo, `print` | the usual FizzBuzz sequence 1–15 |

The same compiled `.mrb` should also run on mruby 4.0.0:

```sh
mruby -r pylib.mrb hello.mrb
```
