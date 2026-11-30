# Loaded by the embedding application before the compiled macro runs.
$py2mrb_host_setup = Proc.new do
  PyHostBridge.register("host", {
  "greet" => Proc.new do |name, kwargs|
    "hello " + Py.str(name) + Py.str(kwargs["suffix"] || "")
  end,
  "fail" => Proc.new { |message| raise message.to_s },
    "counter" => 1
  })

  # Only the host module and a small stdlib subset is visible to the macro.
  PyHostBridge.set_allowed_modules(["host", "sys", "math", "json"])
end
