def fib(n):
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

print(fib(10))

def add(a, b=10):
    return a + b

print(add(1), add(1, 2), add(b=5, a=2))

def collect(*args):
    return sum(args)

print(collect(1, 2, 3))
