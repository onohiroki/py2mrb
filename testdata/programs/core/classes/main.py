class Point:
    kind = "point"

    def __init__(self, x, y):
        self.x = x
        self.y = y

    def norm2(self):
        return self.x * self.x + self.y * self.y

    def __str__(self):
        return f"({self.x},{self.y})"

    def label(self):
        return "P"

class P3(Point):
    def __init__(self, x, y, z):
        super().__init__(x, y)
        self.z = z

    def label(self):
        return super().label() + "3"

p = P3(1, 2, 3)
print(p, p.norm2(), p.z, Point.kind, p.label())
