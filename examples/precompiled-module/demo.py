VALUE = 1

def add(a, b=2):
    global VALUE
    VALUE += 1
    return a + b + VALUE

class Greeter:
    def __init__(self, name="world"):
        self.name = name

    def greet(self, prefix="hello"):
        return prefix + ", " + self.name
