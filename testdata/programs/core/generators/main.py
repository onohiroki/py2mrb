def gen(n):
    for i in range(n):
        yield i * i

print(list(gen(4)))
print(sum(gen(3)))

g = gen(3)
print(next(g), next(g))

def sub():
    yield 1
    yield 2

def outer():
    yield 0
    yield from sub()

print(list(outer()))
print(list(x * x for x in range(4)))
