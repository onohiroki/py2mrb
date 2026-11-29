xs = [1, 2, 3]
xs.append(4)
print(xs, xs[-1], xs[1:3])
t = (1, 2)
print(t, len(t))
d = {"a": 1, "b": 2}
print(d["a"], d.get("z", 9), list(d.keys()))
s = set([1, 2, 2, 3])
s.add(4)
print(s, len(s))
print([x * x for x in range(5)])
print({x: x + 1 for x in range(3)})
print({x % 3 for x in range(7)})
