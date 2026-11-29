# Loaded by the embedding application before the compiled macro runs.
PyHostBridge.register("host", {
  "greet" => Proc.new do |name, kwargs|
    "hello " + Py.str(name) + Py.str(kwargs["suffix"] || "")
  end,
  "fail" => Proc.new { |message| raise message.to_s },
  "counter" => 1
})

# Only the host module and a small stdlib subset are visible to the macro.
PyHostBridge.set_allowed_modules(["host", "sys", "math", "json"])
