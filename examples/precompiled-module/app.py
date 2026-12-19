import demo
from demo import Greeter, add

print(demo.__name__, demo.VALUE)
print(add(10, b=20), demo.VALUE)
print(Greeter(name="macro").greet(prefix="hi"))
demo.VALUE = 100
print(demo.VALUE, demo.add(0))
