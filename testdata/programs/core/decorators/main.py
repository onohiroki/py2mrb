import math
from math import sqrt

print(math.sqrt(9), sqrt(16))

class C:
    @staticmethod
    def s(x):
        return x + 1

    @classmethod
    def c(cls, x):
        return x + 2

    @property
    def p(self):
        return 5

print(C.s(1), C.c(2), C().p)
