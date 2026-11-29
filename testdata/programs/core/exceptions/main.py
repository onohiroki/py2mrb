def div(a, b):
    try:
        return a // b
    except ZeroDivisionError:
        return "zero"
    finally:
        print("done")

print(div(6, 3), div(1, 0))

try:
    raise ValueError("bad")
except ValueError as e:
    print("caught", e)
else:
    print("no")
