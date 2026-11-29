import helper
from helper import greet, Counter, VALUE

print(helper.greet("a"), greet("b"))
c = Counter()
print(c.bump(), c.bump(), helper.VALUE, VALUE)
helper.VALUE = 5
print(helper.VALUE, c.bump())
