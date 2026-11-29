def classify(value):
    match value:
        case None:
            return "none"
        case 0:
            return "zero"
        case 1 | 2:
            return "small"
        case [a, b]:
            return a + b
        case {"x": x}:
            return x
        case n if n < 0:
            return "neg"
        case _:
            return "other"

for value in [None, 0, 2, [3, 4], {"x": 9}, -5, 99]:
    print(classify(value))
