import host

print(host.greet("macro", suffix="!"))
print(host.counter)
try:
    host.fail("boom")
except RuntimeError as error:
    print("host error:", error)
