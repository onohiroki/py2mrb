class Ctx:
    def __init__(self, suppress):
        self.suppress = suppress

    def __enter__(self):
        print("enter")
        return 7

    def __exit__(self, typ, exc, tb):
        print("exit")
        return self.suppress

with Ctx(False) as x:
    print(x)

try:
    with Ctx(True):
        raise ValueError("x")
    print("ok")
except ValueError:
    print("bad")
