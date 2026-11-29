VALUE = 3

def greet(name):
    return "hello " + name

class Counter:
    def __init__(self):
        self.n = 0
    def bump(self):
        self.n += VALUE
        return self.n
