# Python runtime support for py2mrb.
#
# This file is compiled with go-mrbc into pylib.mrb and loaded before a
# generated program:
#
#   gomruby -r pylib.mrb program.mrb
#   mruby   -r pylib.mrb program.mrb
#
# The helpers use Ruby only for mechanics. Python behavior is implemented
# here rather than delegated to Ruby operators.

module Py
  class Bool; end

  class BaseException < StandardError; end
  class Exception < BaseException; end
  class ArithmeticError < Exception; end
  class ZeroDivisionError < ArithmeticError; end
  class AssertionError < Exception; end
  class AttributeError < Exception; end
  class IndexError < Exception; end
  class KeyError < Exception; end
  class ImportError < Exception; end
  class NameError < Exception; end
  class NotImplementedError < Exception; end
  class OSError < Exception; end
  class RuntimeError < Exception; end
  class StopIteration < Exception; end
  class TypeError < Exception; end
  class ValueError < Exception; end

  class Slice
    attr_reader :start, :stop, :step

    def initialize(start, stop, step)
      @start = start
      @stop = stop
      @step = step
    end
  end

  class Tuple
    include Enumerable
    include Comparable

    def initialize(items)
      @items = items
    end

    def each(&block)
      @items.each(&block)
    end

    def [](index)
      @items[index]
    end

    def length
      @items.length
    end

    def to_a
      @items
    end

    def ==(other)
      other.is_a?(Py::Tuple) && @items == other.to_a
    end

    def eql?(other)
      self == other
    end

    def hash
      @items.hash
    end

    def <=>(other)
      @items <=> other.to_a
    end

    def to_s
      if @items.length == 1
        "(" + Py.repr(@items[0]) + ",)"
      else
        "(" + @items.map { |item| Py.repr(item) }.join(", ") + ")"
      end
    end

    def inspect
      to_s
    end
  end

  class View
    def initialize(kind, dict)
      @kind = kind
      @dict = dict
    end

    def to_a
      if @kind == :keys
        @dict.key_list
      elsif @kind == :values
        @dict.value_list
      else
        @dict.item_list
      end
    end

    def each(&block)
      to_a.each(&block)
    end

    def length
      to_a.length
    end

    def [](index)
      to_a[index]
    end

    def to_s
      label = @kind == :keys ? "dict_keys" : (@kind == :values ? "dict_values" : "dict_items")
      label + "(" + Py.list_repr(to_a) + ")"
    end

    def inspect
      to_s
    end
  end

  class Dict
    include Enumerable

    def initialize
      @values = {}
      @keys = []
    end

    def normalize(key)
      if key == true
        1
      elsif key == false
        0
      elsif key.is_a?(Float) && key == key.to_i
        key.to_i
      elsif key.is_a?(Py::Tuple)
        key.to_a
      else
        key
      end
    end

    def [](key)
      @values[normalize(key)]
    end

    def []=(key, value)
      normalized = normalize(key)
      unless @values.key?(normalized)
        @keys << key
      end
      @values[normalized] = value
    end

    def key?(key)
      @values.key?(normalize(key))
    end

    def delete(key)
      normalized = normalize(key)
      return nil unless @values.key?(normalized)
      value = @values.delete(normalized)
      @keys.delete(key)
      value
    end

    def keys
      Py::View.new(:keys, self)
    end

    def values
      Py::View.new(:values, self)
    end

    def items
      Py::View.new(:items, self)
    end

    def key_list
      @keys
    end

    def value_list
      @keys.map { |key| @values[normalize(key)] }
    end

    def item_list
      @keys.map { |key| Py.tuple([key, @values[normalize(key)]]) }
    end

    def clear
      @values = {}
      @keys = []
      nil
    end

    def copy
      out = Py::Dict.new
      @keys.each { |key| out[key] = @values[normalize(key)] }
      out
    end

    def each(&block)
      @keys.each(&block)
    end

    def length
      @values.length
    end

    def ==(other)
      return false unless other.is_a?(Py::Dict)
      return false unless length == other.length
      @keys.each do |key|
        return false unless other.key?(key)
        return false unless Py.eq(@values[normalize(key)], other[key])
      end
      true
    end

    def to_s
      parts = []
      @keys.each do |key|
        parts << (Py.repr(key) + ": " + Py.repr(@values[normalize(key)]))
      end
      "{" + parts.join(", ") + "}"
    end

    def inspect
      to_s
    end
  end

  class Set
    include Enumerable

    def initialize(items)
      @items = []
      items.each do |item|
        @items << item unless @items.include?(item)
      end
    end

    def each(&block)
      @items.each(&block)
    end

    def length
      @items.length
    end

    def include?(item)
      @items.include?(item)
    end

    def add(item)
      @items << item unless @items.include?(item)
      nil
    end

    def discard(item)
      @items.delete(item)
      nil
    end

    def remove(item)
      raise Py::KeyError, Py.repr(item) unless @items.include?(item)
      @items.delete(item)
      nil
    end

    def clear
      @items = []
      nil
    end

    def copy
      Py::Set.new(@items.dup)
    end

    def to_a
      @items
    end

    def ==(other)
      return false unless other.is_a?(Py::Set)
      return false unless length == other.length
      @items.each { |item| return false unless other.include?(item) }
      true
    end

    def union(other)
      result = copy
      other.each { |item| result.add(item) }
      result
    end

    def intersection(other)
      result = Py::Set.new([])
      @items.each { |item| result.add(item) if other.include?(item) }
      result
    end

    def difference(other)
      result = Py::Set.new([])
      @items.each { |item| result.add(item) unless other.include?(item) }
      result
    end

    def symmetric_difference(other)
      union(other).difference(intersection(other))
    end

    def to_s
      return "set()" if @items.empty?
      "{" + @items.map { |item| Py.repr(item) }.join(", ") + "}"
    end

    def inspect
      to_s
    end
  end

  class Range
    include Enumerable

    def initialize(first, last, step)
      @first = first
      @last = last
      @step = step
    end

    def length
      if @step > 0
        return 0 if @last <= @first
        (@last - @first + @step - 1) / @step
      else
        return 0 if @last >= @first
        (@first - @last + (-@step) - 1) / (-@step)
      end
    end

    def first
      @first
    end

    def last
      @last
    end

    def step
      @step
    end

    def [](index)
      index += length if index < 0
      return nil if index < 0 || index >= length
      @first + index * @step
    end

    def each
      value = @first
      if @step > 0
        while value < @last
          yield value
          value += @step
        end
      else
        while value > @last
          yield value
          value += @step
        end
      end
    end

    def to_s
      if @step == 1
        "range(" + @first.to_s + ", " + @last.to_s + ")"
      else
        "range(" + @first.to_s + ", " + @last.to_s + ", " + @step.to_s + ")"
      end
    end
  end

  RBMath = Math

  module Math
    def self.sqrt(x)
      RBMath.sqrt(x)
    end

    def self.sin(x)
      RBMath.sin(x)
    end

    def self.cos(x)
      RBMath.cos(x)
    end

    def self.tan(x)
      RBMath.tan(x)
    end

    def self.exp(x)
      RBMath.exp(x)
    end

    def self.log(x)
      RBMath.log(x)
    end

    def self.log10(x)
      RBMath.log10(x)
    end

    def self.floor(x)
      x.floor
    end

    def self.ceil(x)
      x.ceil
    end

    def self.fabs(x)
      x.abs.to_f
    end

    def self.pow(x, y)
      x ** y
    end

    def self.fmod(x, y)
      x % y
    end

    def self.atan(x)
      RBMath.atan(x)
    end

    def self.atan2(y, x)
      RBMath.atan2(y, x)
    end

    def self.asin(x)
      RBMath.asin(x)
    end

    def self.acos(x)
      RBMath.acos(x)
    end

    def self.pi
      3.141592653589793
    end

    def self.e
      2.718281828459045
    end

    def self.inf
      Float::INFINITY
    end

    def self.nan
      0.0 / 0.0
    end

    def self.isnan(x)
      x.is_a?(Float) && x.nan?
    end

    def self.isinf(x)
      x == Float::INFINITY || x == -Float::INFINITY
    end

    def self.trunc(x)
      x.to_i
    end

    def self.hypot(x, y)
      (x * x + y * y) ** 0.5
    end

    def self.degrees(x)
      x * 180.0 / pi
    end

    def self.radians(x)
      x * pi / 180.0
    end

    def self.gcd(a, b)
      a.gcd(b)
    end

    def self.factorial(n)
      return 1 if n <= 1
      result = 1
      i = 2
      while i <= n
        result *= i
        i += 1
      end
      result
    end
  end

  module Sys
    def self.exit(code = 0)
      Kernel.exit(code)
    end

    def self.argv
      Py.argv
    end

    def self.stdout
      STDOUT
    end

    def self.stderr
      STDERR
    end

    def self.stdin
      STDIN
    end

    def self.maxsize
      9223372036854775807
    end

    def self.implementation
      SysImplementation.new
    end

    def self.version
      "3.13.0 (py2mrb)"
    end

    def self.version_info
      Py.tuple([3, 13, 0, "final", 0])
    end

    def self.platform
      "py2mrb"
    end

    def self.byteorder
      "little"
    end

    def self.path
      []
    end

    def self.print_exception(exception)
      print(Py.str(exception) + "\n")
      nil
    end

    def self.settrace(function = nil)
      nil
    end

    def self.setprofile(function = nil)
      nil
    end
  end

  class SysImplementation
    def name
      "cpython"
    end

    def version
      Py.tuple([3, 13, 0, "final", 0])
    end

    def cache_tag
      "cpython-313"
    end

    def to_s
      "sys.implementation(name='cpython', version=(3, 13, 0, 'final', 0))"
    end
  end

  module GC
    def self.collect
      nil
    end

    def self.enable
      nil
    end

    def self.disable
      nil
    end

    def self.isenabled
      true
    end

    def self.mem_free
      1_000_000
    end

    def self.mem_alloc
      0
    end

    def self.threshold(*args)
      0
    end
  end

  module MicroPython
    def self.const(value)
      value
    end

    def self.native(function = nil)
      function
    end

    def self.viper(function = nil)
      function
    end

    def self.mem_info(*args)
      nil
    end

    def self.opt_level(level = nil)
      0
    end

    def self.alloc_emergency_exception_buf(*args)
      nil
    end

    def self.schedule(function, arg)
      function.call(arg)
      nil
    end

    def self.stack_use
      0
    end

    def self.heap_lock
      0
    end

    def self.heap_unlock
      0
    end

    def self.qstr_info(*args)
      nil
    end

    def self.kbd_intr(*args)
      nil
    end
  end

  class Namespace
  end

  module Types
    SimpleNamespace = Py::Namespace

    def self.ModuleType(name = "module")
      object = Py::Namespace.new
      object.instance_variable_set(:@__name__, name)
      object
    end
  end

  module Errno
    def self.EPERM
      1
    end

    def self.ENOENT
      2
    end

    def self.EIO
      5
    end

    def self.EACCES
      13
    end

    def self.EEXIST
      17
    end

    def self.EINVAL
      22
    end

    def self.ENOSPC
      28
    end

    def self.EAGAIN
      11
    end

    def self.EWOULDBLOCK
      11
    end

    def self.ETIMEDOUT
      110
    end

    def self.ECONNRESET
      104
    end

    def self.ENOTCONN
      107
    end

    def self.EADDRINUSE
      98
    end

    def self.ENOBUFS
      105
    end

    def self.errorcode
      values = Py::Dict.new
      values[1] = "EPERM"
      values[2] = "ENOENT"
      values[5] = "EIO"
      values[11] = "EAGAIN"
      values[13] = "EACCES"
      values[17] = "EEXIST"
      values[22] = "EINVAL"
      values[28] = "ENOSPC"
      values[98] = "EADDRINUSE"
      values[104] = "ECONNRESET"
      values[105] = "ENOBUFS"
      values[107] = "ENOTCONN"
      values[110] = "ETIMEDOUT"
      values
    end
  end

  module Binascii
    def self.hexlify(data)
      out = ""
      data.each_byte do |byte|
        high = byte / 16
        low = byte % 16
        out += "0123456789abcdef"[high, 1] + "0123456789abcdef"[low, 1]
      end
      out
    end

    def self.unhexlify(data)
      out = ""
      index = 0
      while index < data.length
        high = "0123456789abcdef".index(data[index, 1].downcase)
        low = "0123456789abcdef".index(data[index + 1, 1].downcase)
        raise Py::ValueError, "non-hexadecimal number found" if high.nil? || low.nil?
        out += (high * 16 + low).chr
        index += 2
      end
      out
    end

    def self.a2b_base64(data)
      raise Py::NotImplementedError, "a2b_base64 is not implemented yet"
    end

    def self.b2a_base64(data)
      raise Py::NotImplementedError, "b2a_base64 is not implemented yet"
    end
  end

  module IO
    class StringIO
      def initialize(initial = "")
        @value = initial.to_s
        @pos = 0
        @closed = false
      end

      def write(value)
        text = value.to_s
        before = @value[0, @pos].to_s
        after = @value[@pos, @value.length - @pos].to_s
        @value = before + text + after
        @pos += text.length
        text.length
      end

      def read(size = -1)
        if size.nil? || size < 0
          text = @value[@pos, @value.length - @pos].to_s
          @pos = @value.length
          text
        else
          text = @value[@pos, size].to_s
          @pos += text.length
          text
        end
      end

      def readline(size = -1)
        rest = @value[@pos, @value.length - @pos].to_s
        newline = rest.index("\n")
        if newline.nil?
          return read(size)
        end
        length = newline + 1
        length = size if size >= 0 && size < length
        text = rest[0, length]
        @pos += text.length
        text
      end

      def getvalue
        @value
      end

      def seek(position, whence = 0)
        if whence == 1
          @pos += position
        elsif whence == 2
          @pos = @value.length + position
        else
          @pos = position
        end
        0
      end

      def tell
        @pos
      end

      def close
        @closed = true
        nil
      end

      def closed?
        @closed
      end

      def flush
        nil
      end
    end

    class BytesIO < StringIO
    end
  end

  class Deque
    include Enumerable

    def initialize(initial = nil)
      @items = []
      if initial
        initial.each { |item| @items << item }
      end
    end

    def append(item)
      @items << item
      nil
    end

    def appendleft(item)
      @items.insert(0, item)
      nil
    end

    def pop
      @items.pop
    end

    def popleft
      @items.shift
    end

    def extend(items)
      items.each { |item| @items << item }
      nil
    end

    def extendleft(items)
      items.each { |item| @items.insert(0, item) }
      nil
    end

    def clear
      @items.clear
      nil
    end

    def length
      @items.length
    end

    def [](index)
      @items[index]
    end

    def []=(index, value)
      @items[index] = value
    end

    def each(&block)
      @items.each(&block)
    end

    def to_a
      @items.dup
    end

    def to_s
      "deque([" + @items.map { |item| Py.repr(item) }.join(", ") + "])"
    end

    def inspect
      to_s
    end
  end

  module Collections
    OrderedDict = Py::Dict

    def self.deque(initial = nil)
      Py::Deque.new(initial)
    end

    def self.namedtuple(name, fields)
      raise Py::NotImplementedError, "collections.namedtuple is not implemented yet"
    end
  end

  module ArrayModule
    class ArrayType
      include Enumerable

      def initialize(typecode, initial = nil)
        @typecode = typecode
        @items = []
        if initial.is_a?(Integer)
          index = 0
          while index < initial
            @items << 0
            index += 1
          end
        elsif initial
          initial.each { |item| @items << item }
        end
      end

      def append(item)
        @items << item
        nil
      end

      def extend(items)
        items.each { |item| @items << item }
        nil
      end

      def length
        @items.length
      end

      def [](index)
        @items[index]
      end

      def []=(index, value)
        @items[index] = value
      end

      def each(&block)
        @items.each(&block)
      end

      def to_a
        @items.dup
      end

      def tolist
        @items.dup
      end

      def tobytes
        out = ""
        @items.each { |item| out += item.chr }
        out
      end

      def typecode
        @typecode
      end

      def +(other)
        Py::ArrayModule::ArrayType.new(@typecode, @items + other.to_a)
      end

      def ==(other)
        other.is_a?(Py::ArrayModule::ArrayType) && @items == other.to_a
      end

      def to_s
        "array('" + @typecode.to_s + "', [" + @items.map { |item| Py.repr(item) }.join(", ") + "])"
      end

      def inspect
        to_s
      end
    end

    def self.array(typecode, initial = nil)
      ArrayType.new(typecode, initial)
    end
  end

  module Struct
    def self.pack(format, *values)
      raise Py::NotImplementedError, "struct.pack is not implemented yet"
    end

    def self.unpack(format, data)
      raise Py::NotImplementedError, "struct.unpack is not implemented yet"
    end

    def self.calcsize(format)
      raise Py::NotImplementedError, "struct.calcsize is not implemented yet"
    end
  end

  module Time
    def self.time
      ::Time.now.to_f
    end

    def self.time_ns
      (::Time.now.to_f * 1_000_000_000).to_i
    end

    def self.sleep(seconds)
      sleep(seconds)
      nil
    end

    def self.sleep_ms(milliseconds)
      sleep(milliseconds / 1000.0)
      nil
    end

    def self.sleep_us(microseconds)
      sleep(microseconds / 1_000_000.0)
      nil
    end

    def self.ticks_ms
      (::Time.now.to_f * 1000).to_i
    end

    def self.ticks_us
      (::Time.now.to_f * 1_000_000).to_i
    end

    def self.ticks_cpu
      (::Time.now.to_f * 1_000_000).to_i
    end

    def self.ticks_diff(a, b)
      a - b
    end

    def self.ticks_add(a, b)
      a + b
    end

    def self.localtime(seconds = nil)
      moment = seconds.nil? ? ::Time.now : ::Time.at(seconds)
      Py.tuple([moment.year, moment.month, moment.day, moment.hour,
                moment.min, moment.sec, (moment.wday + 6) % 7, moment.yday, -1])
    end

    def self.gmtime(seconds = nil)
      moment = seconds.nil? ? ::Time.now : ::Time.at(seconds)
      Py.tuple([moment.year, moment.month, moment.day, moment.hour,
                moment.min, moment.sec, (moment.wday + 6) % 7, moment.yday, 0])
    end

    def self.mktime(value)
      ::Time.local(value[0], value[1], value[2], value[3], value[4], value[5]).to_i
    end

    def self.strftime(format, seconds = nil)
      moment = seconds.nil? ? ::Time.now : ::Time.at(seconds)
      moment.strftime(format)
    end
  end

  module Builtins
    def self.abs(x)
      Py.abs(x)
    end

    def self.all(x)
      Py.all(x)
    end

    def self.any(x)
      Py.any(x)
    end

    def self.bin(x)
      Py.bin(x)
    end

    def self.bool(x = false)
      Py.bool(x)
    end

    def self.callable(x)
      Py.callable(x)
    end

    def self.chr(x)
      Py.chr(x)
    end

    def self.dict(x = nil)
      Py.dict(x)
    end

    def self.divmod(a, b)
      Py.divmod(a, b)
    end

    def self.enumerate(x, start = 0)
      Py.enumerate(x, start)
    end

    def self.filter(f, x)
      Py.filter(f, x)
    end

    def self.float(x = 0.0)
      Py.float(x)
    end

    def self.format(x, spec = "")
      Py.format(x, spec)
    end

    def self.getattr_default(object, name, default)
    begin
      getattr(object, name)
    rescue Py::AttributeError
      default
    end
  end

  def self.getattr(object, name, *default)
      if default.empty?
        Py.getattr(object, name)
      else
        Py.getattr_default(object, name, default[0])
      end
    end

    def self.hasattr(object, name)
      Py.hasattr(object, name)
    end

    def self.hash(x)
      Py.hash(x)
    end

    def self.hex(x)
      Py.hex(x)
    end

    def self.id(x)
      Py.id(x)
    end

    def self.int(x = 0)
      Py.int(x)
    end

    def self.isinstance(x, classes)
      Py.isinstance(x, classes)
    end

    def self.iter(x)
      Py.iter(x)
    end

    def self.len(x)
      Py.len(x)
    end

    def self.list(x = [])
      Py.list(x)
    end

    def self.map(f, *values)
      Py.map(f, *values)
    end

    def self.max(*args)
      Py.max(*args)
    end

    def self.min(*args)
      Py.min(*args)
    end

    def self.next(x, *default)
      if default.empty?
        Py.next(x)
      else
        Py.next(x, default[0])
      end
    end

    def self.oct(x)
      Py.oct(x)
    end

    def self.ord(x)
      Py.ord(x)
    end

    def self.pow(a, b)
      Py.pow(a, b)
    end

    def self.print(*args)
      Py.print_(*args)
    end

    def self.range(a = nil, b = nil, c = nil)
      Py.range(a, b, c)
    end

    def self.repr(x)
      Py.repr(x)
    end

    def self.reversed(x)
      Py.reversed(x)
    end

    def self.round(x, n = 0)
      Py.round(x, n)
    end

    def self.set(x = [])
      Py.set(x)
    end

    def self.setattr(object, name, value)
      Py.setattr(object, name, value)
    end

    def self.sorted(x, reverse = false)
      Py.sorted(x, reverse)
    end

    def self.str(x = "")
      Py.str(x)
    end

    def self.sum(x, start = 0)
      Py.sum(x, start)
    end

    def self.tuple(x = [])
      Py.tuple(x)
    end

    def self.type(x)
      Py.type(x)
    end

    def self.zip(*values)
      Py.zip(*values)
    end
  end

  @program_name = ""

  def self.set_program_name(name)
    @program_name = name
    nil
  end

  def self.argv
    [@program_name] + ARGV
  end

  def self.import_module(name)
    case name
    when "math"
      Py::Math
    when "sys"
      Py::Sys
    when "gc"
      Py::GC
    when "micropython"
      Py::MicroPython
    when "types"
      Py::Types
    when "errno"
      Py::Errno
    when "ubinascii", "binascii"
      Py::Binascii
    when "io"
      Py::IO
    when "collections"
      Py::Collections
    when "array"
      Py::ArrayModule
    when "struct"
      Py::Struct
    when "time"
      Py::Time
    when "builtins"
      Py::Builtins
    else
      raise Py::ImportError, "No module named '" + name + "'"
    end
  end

  def self.import_from(module_name, attr)
    if module_name == "array" && attr == "array"
      return Py::ArrayModule::ArrayType
    end
    if module_name == "collections" && attr == "deque"
      return Py::Deque
    end
    mod = import_module(module_name)
    if constant_export?(module_name, attr)
      begin
        return getattr(mod, attr)
      rescue Py::AttributeError
        raise Py::ImportError, "cannot import name '" + attr + "' from '" + module_name + "'"
      end
    end
    if mod.respond_to?(attr)
      return getmethod(mod, attr)
    end
    raise Py::ImportError, "cannot import name '" + attr + "' from '" + module_name + "'"
  end

  def self.constant_export?(module_name, attr)
    case module_name
    when "math"
      ["pi", "e", "inf", "nan", "tau"].include?(attr)
    when "sys"
      ["argv", "maxsize", "version", "version_info", "platform", "byteorder",
       "implementation", "path", "stdin", "stdout", "stderr"].include?(attr)
    when "errno"
      true
    when "io"
      ["StringIO", "BytesIO", "IOBase"].include?(attr)
    when "collections"
      ["OrderedDict", "deque"].include?(attr)
    when "types"
      attr == "SimpleNamespace"
    else
      false
    end
  end

  def self.truthy(value)
    return false if value.nil? || value == false
    if value.is_a?(Integer) || value.is_a?(Float)
      value != 0
    elsif value.is_a?(String)
      char_length(value) > 0
    elsif value.is_a?(Array) || value.is_a?(Hash) ||
          value.is_a?(Py::Dict) || value.is_a?(Py::Tuple) ||
          value.is_a?(Py::Set) || value.is_a?(Py::Range)
      value.length > 0
    elsif value.respond_to?(:__len__)
      len(value) != 0
    elsif value.respond_to?(:__bool__)
      value.__bool__ == true
    else
      true
    end
  end

  def self.num(value)
    if value == true
      1
    elsif value == false
      0
    else
      value
    end
  end

  def self.add(a, b)
    if a.is_a?(String) && b.is_a?(String)
      a + b
    elsif a.is_a?(Array) && b.is_a?(Array)
      a + b
    elsif a.is_a?(Py::ArrayModule::ArrayType) && b.is_a?(Py::ArrayModule::ArrayType)
      a + b
    else
      num(a) + num(b)
    end
  end

  def self.sub(a, b)
    return a.difference(b) if a.is_a?(Py::Set) && b.is_a?(Py::Set)
    num(a) - num(b)
  end

  def self.mul(a, b)
    if a.is_a?(String) && b.is_a?(Integer)
      a * b
    elsif a.is_a?(Array) && b.is_a?(Integer)
      a * b
    else
      num(a) * num(b)
    end
  end

  def self.div(a, b)
    x = num(a)
    y = num(b)
    raise Py::ZeroDivisionError, "division by zero" if y == 0
    x.to_f / y
  end

  def self.floordiv(a, b)
    x = num(a)
    y = num(b)
    raise Py::ZeroDivisionError, "integer division or modulo by zero" if y == 0
    if x.is_a?(Integer) && y.is_a?(Integer)
      x / y
    else
      (x / y).floor.to_f
    end
  end

  def self.mod(a, b)
    if a.is_a?(String)
      return format_percent(a, b)
    end
    x = num(a)
    y = num(b)
    raise Py::ZeroDivisionError, "integer division or modulo by zero" if y == 0
    x % y
  end

  def self.format_percent(format, values)
    if values.is_a?(Array) || values.is_a?(Py::Tuple)
      args = values.to_a
    else
      args = [values]
    end
    begin
      pipe = format
      pipe % args
    rescue
      out = format
      args.each do |value|
        out = out.sub("%s", str(value))
      end
      out
    end
  end

  def self.pow(a, b)
    num(a) ** num(b)
  end

  def self.neg(a)
    -num(a)
  rescue Py::Exception => error
    raise error
  rescue => error
    raise Py::TypeError, error.to_s
  end

  def self.pos(a)
    +num(a)
  end

  def self.invert(a)
    ~num(a)
  end

  def self.abs(a)
    num(a).abs
  end

  def self.lshift(a, b)
    num(a) << num(b)
  end

  def self.rshift(a, b)
    num(a) >> num(b)
  end

  def self.bitor(a, b)
    return a.union(b) if a.is_a?(Py::Set) && b.is_a?(Py::Set)
    num(a) | num(b)
  end

  def self.bitxor(a, b)
    return a.symmetric_difference(b) if a.is_a?(Py::Set) && b.is_a?(Py::Set)
    num(a) ^ num(b)
  end

  def self.bitand(a, b)
    return a.intersection(b) if a.is_a?(Py::Set) && b.is_a?(Py::Set)
    num(a) & num(b)
  end

  def self.eq(a, b)
    if numeric_pair?(a, b)
      return false if float_nan?(a) || float_nan?(b)
      return num(a) == num(b)
    end
    a == b
  end

  def self.ne(a, b)
    !eq(a, b)
  end

  def self.numeric_pair?(a, b)
    (a.is_a?(Integer) || a.is_a?(Float) || a == true || a == false) &&
      (b.is_a?(Integer) || b.is_a?(Float) || b == true || b == false)
  end

  def self.float_nan?(value)
    value.is_a?(Float) && value.nan?
  end

  def self.lt(a, b)
    if numeric_pair?(a, b)
      return false if float_nan?(a) || float_nan?(b)
      return num(a) < num(b)
    end
    a < b
  end

  def self.le(a, b)
    if numeric_pair?(a, b)
      return false if float_nan?(a) || float_nan?(b)
      return num(a) <= num(b)
    end
    a <= b
  end

  def self.gt(a, b)
    if numeric_pair?(a, b)
      return false if float_nan?(a) || float_nan?(b)
      return num(a) > num(b)
    end
    a > b
  end

  def self.ge(a, b)
    if numeric_pair?(a, b)
      return false if float_nan?(a) || float_nan?(b)
      return num(a) >= num(b)
    end
    a >= b
  end

  def self.is_(a, b)
    a.equal?(b)
  end

  def self.is_not(a, b)
    !a.equal?(b)
  end

  def self.is_sequence(value)
    value.is_a?(Array) || value.is_a?(String) || value.is_a?(Py::Tuple) || value.is_a?(Py::Range)
  end

  def self.is_mapping(value)
    value.is_a?(Py::Dict) || value.is_a?(Hash)
  end

  def self.contains(item, container)
    if container.is_a?(Py::Dict)
      container.key?(item)
    elsif container.is_a?(Py::Set)
      container.include?(item)
    elsif container.is_a?(String)
      container.include?(item)
    elsif container.is_a?(Array) || container.is_a?(Py::Tuple)
      container.to_a.include?(item)
    elsif container.is_a?(Enumerator)
      to_array(container).include?(item)
    else
      container.include?(item)
    end
  end

  def self.not_contains(item, container)
    !contains(item, container)
  end

  def self.not_(value)
    !truthy(value)
  end

  def self.len(value)
    if value.is_a?(Py::Dict) || value.is_a?(Py::Tuple) ||
       value.is_a?(Py::Set) || value.is_a?(Py::Range) ||
       value.is_a?(Py::View) ||
       value.is_a?(Array) || value.is_a?(Hash)
      value.length
    elsif value.is_a?(String)
      char_length(value)
    elsif value.respond_to?(:length)
      value.length
    else
      raise Py::TypeError, "object of type '" + class_name(value.class) + "' has no len()"
    end
  end

  def self.char_length(value)
    utf8_chars(value).length
  end

  def self.char_at(value, index)
    chars = utf8_chars(value)
    length = chars.length
    real = index
    real += length if real < 0
    raise Py::IndexError, "string index out of range" if real < 0 || real >= length
    chars[real]
  end

  def self.utf8_chars(value)
    result = []
    index = 0
    size = value.bytesize
    while index < size
      byte = value.getbyte(index)
      if byte < 0x80
        width = 1
      elsif byte < 0xE0
        width = 2
      elsif byte < 0xF0
        width = 3
      else
        width = 4
      end
      result << value.byteslice(index, width)
      index += width
    end
    result
  end

  def self.seq(value)
    if value.is_a?(Py::Dict)
      value.key_list
    elsif value.is_a?(Py::View)
      value.to_a
    elsif value.is_a?(Py::Set)
      value.to_a
    elsif value.is_a?(Hash)
      value.keys
    elsif value.is_a?(Enumerator)
      to_array(value)
    elsif value.is_a?(Array) || value.is_a?(String) || value.is_a?(Py::Tuple) || value.is_a?(Py::Range)
      value
    elsif value.respond_to?(:each)
      to_array(value)
    else
      value
    end
  end

  def self.to_array(value)
    if value.is_a?(Array)
      value
    elsif value.is_a?(String)
      utf8_chars(value)
    elsif value.is_a?(Py::Dict)
      value.key_list.dup
    elsif value.is_a?(Py::View)
      value.to_a
    elsif value.is_a?(Py::Set)
      value.to_a.dup
    elsif value.is_a?(Py::Tuple)
      value.to_a.dup
    elsif value.is_a?(Hash)
      value.keys
    elsif value.is_a?(Enumerator)
      result = []
      begin
        loop do
          result << value.next
        end
      rescue ::StopIteration
      end
      result
    else
      result = []
      value.each { |item| result << item }
      result
    end
  end

  def self.slice(start, stop, step)
    Py::Slice.new(start, stop, step)
  end

  def self.slice_range(value, sl)
    n = value.length
    step = sl.step.nil? ? 1 : sl.step
    raise Py::ValueError, "slice step cannot be zero" if step == 0
    if step > 0
      start = sl.start.nil? ? 0 : sl.start
      stop = sl.stop.nil? ? n : sl.stop
      start += n if start < 0
      stop += n if stop < 0
      start = 0 if start < 0
      stop = 0 if stop < 0
      start = n if start > n
      stop = n if stop > n
    else
      start = sl.start.nil? ? n - 1 : sl.start
      stop = sl.stop.nil? ? -1 : sl.stop
      start += n if start < 0
      stop += n if stop < 0 && !sl.stop.nil?
      start = n - 1 if start >= n
      start = -1 if start < -1
    end
    Py::Range.new(value.first + start * value.step,
                  value.first + stop * value.step,
                  value.step * step)
  end

  def self.getslice(value, sl)
    return slice_range(value, sl) if value.is_a?(Py::Range)
    length = len(value)
    step = sl.step.nil? ? 1 : sl.step
    raise Py::ValueError, "slice step cannot be zero" if step == 0

    if step > 0
      start = sl.start.nil? ? 0 : sl.start
      stop = sl.stop.nil? ? length : sl.stop
      start += length if start < 0
      stop += length if stop < 0
      start = 0 if start < 0
      stop = 0 if stop < 0
      start = length if start > length
      stop = length if stop > length
    else
      start = sl.start.nil? ? length - 1 : sl.start
      stop = sl.stop.nil? ? -1 : sl.stop
      start += length if start < 0
      stop += length if stop < 0 && !sl.stop.nil?
      start = length - 1 if start >= length
      start = -1 if start < -1
    end

    result = []
    index = start
    if step > 0
      while index < stop
        result << getitem(value, index)
        index += step
      end
    else
      while index > stop
        result << getitem(value, index)
        index += step
      end
    end
    if value.is_a?(String)
      result.join
    else
      result
    end
  end

  def self.getitem(value, index)
    if index.is_a?(Py::Slice)
      return getslice(value, index)
    end
    if value.is_a?(Py::Dict)
      raise Py::KeyError, repr(index) unless value.key?(index)
      return value[index]
    end
    if value.is_a?(Py::Set)
      raise Py::TypeError, "'Py::Set' object is not subscriptable"
    end
    if value.is_a?(Py::Range)
      if index.is_a?(Py::Slice)
        return slice_range(value, index)
      end
      length = value.length
      real = index
      real += length if real < 0
      raise Py::IndexError, "range object index out of range" if real < 0 || real >= length
      return value.first + real * value.step
    end
    if value.is_a?(Array) || value.is_a?(Py::Tuple)
      length = value.length
      real = index
      real += length if real < 0
      if real < 0 || real >= length
        raise Py::IndexError, "index out of range"
      end
      return value[real]
    end
    if value.is_a?(String)
      return char_at(value, index)
    end
    value[index]
  end

  def self.setitem(value, index, item)
    if index.is_a?(Py::Slice)
      return setslice(value, index, item)
    end
    if value.is_a?(Py::Dict)
      value[index] = item
      return item
    end
    if value.is_a?(String)
      raise Py::TypeError, "'str' object does not support item assignment"
    end
    if value.is_a?(Array)
      length = value.length
      real = index
      real += length if real < 0
      if real < 0 || real >= length
        raise Py::IndexError, "index out of range"
      end
      value[real] = item
      return item
    end
    raise Py::TypeError, "object does not support item assignment"
  end

  def self.setslice(value, sl, items)
    if value.is_a?(Array)
      start = sl.start.nil? ? 0 : sl.start
      stop = sl.stop.nil? ? value.length : sl.stop
      start += value.length if start < 0
      stop += value.length if stop < 0
      value[start, stop - start] = items
      return items
    end
    raise Py::TypeError, "object does not support slice assignment"
  end

  def self.delitem(value, index)
    if value.is_a?(Py::Dict)
      return value.delete(index)
    end
    if value.is_a?(Array)
      real = index
      real += value.length if real < 0
      raise Py::IndexError, "index out of range" if real < 0 || real >= value.length
      return value.delete_at(real)
    end
    raise Py::TypeError, "object does not support item deletion"
  end

  def self.dict(hash = nil)
    out = Py::Dict.new
    if hash.is_a?(Py::Dict)
      hash.each { |key| out[key] = hash[key] }
    elsif hash.is_a?(Hash)
      hash.each { |key, value| out[key] = value }
    end
    out
  end

  def self.tuple(items = [])
    return items if items.is_a?(Py::Tuple)
    Py::Tuple.new(items)
  end

  def self.set(items = [])
    return items if items.is_a?(Py::Set)
    Py::Set.new(items)
  end

  def self.range(a = nil, b = nil, c = nil)
    if b.nil? && c.nil?
      return Py::Range.new(0, a, 1)
    elsif c.nil?
      return Py::Range.new(a, b, 1)
    else
      raise Py::ValueError, "range() arg 3 must not be zero" if c == 0
      return Py::Range.new(a, b, c)
    end
  end

  def self.int(value = 0)
    if value.nil?
      0
    elsif value == true
      1
    elsif value == false
      0
    else
      value.to_i
    end
  end

  def self.int_from_str(text)
    text.to_i
  end

  def self.float(value = 0.0)
    if value == "inf" || value == "+inf"
      Float::INFINITY
    elsif value == "-inf"
      -Float::INFINITY
    elsif value == "nan" || value == "+nan" || value == "-nan"
      0.0 / 0.0
    else
      value.to_f
    end
  end

  def self.bool(value = false)
    truthy(value)
  end

  def self.list(value = [])
    if value.is_a?(Array)
      value.dup
    else
      to_array(value).dup
    end
  end

  def self.float_str(value)
    return "nan" if value.nan?
    return "inf" if value == Float::INFINITY
    return "-inf" if value == -Float::INFINITY
    text = value.to_s
    if text.include?("e") && text.include?(".0e")
      text = text.gsub(".0e", "e")
    end
    text += ".0" unless text.include?(".") || text.include?("e") || text.include?("n") || text.include?("i")
    text
  end

  def self.list_repr(value)
    "[" + value.map { |item| repr(item) }.join(", ") + "]"
  end

  def self.class_name(cls)
    return "bool" if cls == Py::Bool
    return "int" if cls == Integer
    return "float" if cls == Float
    return "str" if cls == String
    return "list" if cls == Array
    return "dict" if cls == Py::Dict
    return "tuple" if cls == Py::Tuple
    return "set" if cls == Py::Set
    return "NoneType" if cls == NilClass
    if cls.is_a?(Class) && cls.ancestors.include?(Py::BaseException)
      return cls.to_s
    end
    cls.to_s
  end

  def self.str(value = "")
    if value.nil?
      "None"
    elsif value == true
      "True"
    elsif value == false
      "False"
    elsif value.is_a?(String)
      value
    elsif value.is_a?(Float)
      float_str(value)
    elsif value.is_a?(Array)
      list_repr(value)
    elsif value.is_a?(Class)
      "<class '" + class_name(value) + "'>"
    else
      value.to_s
    end
  end

  def self.repr(value)
    if value.is_a?(String)
      "'" + value.gsub("\\", "\\\\").gsub("'", "\\'").gsub("\n", "\\n") + "'"
    elsif value.nil?
      "None"
    elsif value == true
      "True"
    elsif value == false
      "False"
    elsif value.is_a?(Array)
      list_repr(value)
    else
      value.inspect
    end
  end

  def self.ascii(value)
    repr(value)
  end

  def self.concat_all(parts)
    out = ""
    parts.each { |part| out += part }
    out
  end

  def self.fixed_float(value, precision)
    scale = 10 ** precision
    scaled = (value.to_f * scale).round
    sign = scaled < 0 ? "-" : ""
    whole = scaled.abs / scale
    frac = scaled.abs % scale
    frac_text = frac.to_s
    frac_text = "0" * (precision - frac_text.length) + frac_text if frac_text.length < precision
    sign + whole.to_s + "." + frac_text
  end

  def self.format_value(value, spec)
    return str(value) if spec.nil? || spec == ""
    if spec.end_with?("#x")
      return "0x" + value.to_i.to_s(16)
    elsif spec.end_with?("#X")
      return "0X" + value.to_i.to_s(16).upcase
    elsif spec.end_with?("#o")
      return "0o" + value.to_i.to_s(8)
    elsif spec.end_with?("#b")
      return "0b" + value.to_i.to_s(2)
    end
    if spec.length > 2 && spec[0, 1] == "0"
      type = spec[spec.length - 1, 1]
      width = spec[1, spec.length - 2].to_i
      text = ""
      if type == "d" || type == "i"
        text = value.to_i.to_s
      elsif type == "x"
        text = value.to_i.to_s(16)
      elsif type == "X"
        text = value.to_i.to_s(16).upcase
      elsif type == "o"
        text = value.to_i.to_s(8)
      elsif type == "b"
        text = value.to_i.to_s(2)
      else
        return str(value)
      end
      while text.length < width
        text = "0" + text
      end
      return text
    end
    if spec.include?(".")
      precision = spec.split(".")[1].to_i
      return fixed_float(value, precision)
    elsif spec == "d" || spec == "i"
      return value.to_i.to_s
    elsif spec == "f"
      return fixed_float(value, 6)
    elsif spec == "s"
      return str(value)
    elsif spec == "x"
      return value.to_i.to_s(16)
    elsif spec == "X"
      return value.to_i.to_s(16).upcase
    elsif spec == "o"
      return value.to_i.to_s(8)
    elsif spec == "b"
      return value.to_i.to_s(2)
    end
    str(value)
  end

  def self.print_(*args)
    out = ""
    args.each_with_index do |value, index|
      out += " " if index > 0
      out += str(value)
    end
    print(out + "\n")
    nil
  end

  def self.arg_append(array, value)
    array << value
    nil
  end

  def self.arg_extend(array, value)
    value.each { |item| array << item }
    nil
  end

  def self.call_builtin(name, args, kwargs)
    if name == "print"
      sep = kwargs.key?("sep") ? str(kwargs["sep"]) : " "
      ending = kwargs.key?("end") ? str(kwargs["end"]) : "\n"
      out = ""
      args.each_with_index do |value, index|
        out += sep if index > 0
        out += str(value)
      end
      print(out + ending)
      return nil
    end
    if name == "sorted"
      value = args[0]
      items = value.to_a
      if kwargs.key?("key")
        key = kwargs["key"]
        items = items.sort_by { |item| call(key, [item]) }
      else
        items = items.sort
      end
      items.reverse! if kwargs.key?("reverse") && truthy(kwargs["reverse"])
      return items
    end
    if name == "enumerate"
      start = kwargs.key?("start") ? kwargs["start"] : 0
      return enumerate(args[0], start)
    end
    if name == "sum"
      start = kwargs.key?("start") ? kwargs["start"] : 0
      return sum(args[0], start)
    end
    if name == "min" || name == "max"
      values = args.length == 1 ? args[0].to_a : args
      if kwargs.key?("key")
        key = kwargs["key"]
        mapped = values.map { |item| [call(key, [item]), item] }
        chosen = name == "min" ? mapped.min : mapped.max
        return chosen[1]
      end
      if values.empty? && kwargs.key?("default")
        return kwargs["default"]
      end
      return name == "min" ? values.min : values.max
    end
    if name == "round"
      ndigits = kwargs.key?("ndigits") ? kwargs["ndigits"] : 0
      return round(args[0], ndigits)
    end
    if name == "int"
      if kwargs.key?("base")
        return args[0].to_i(kwargs["base"])
      end
    end
    dispatch = name == "print" ? "print_" : name
    send(dispatch, *args)
  end

  def self.assertion(message)
    raise Py::AssertionError, message.nil? ? "assertion failed" : str(message)
  end

  def self.raise_(exception)
    if exception.is_a?(Class) || exception.is_a?(Exception)
      raise exception
    end
    raise Py::Exception, str(exception)
  end

  def self.reraise
    raise
  end

  def self.constant_name?(name)
    return false if name.length == 0
    code = name[0].ord
    code >= 65 && code <= 90
  end

  def self.getattr(object, name, *default)
    begin
      getattr_required(object, name)
    rescue Py::AttributeError => error
      return default[0] unless default.empty?
      raise error
    end
  end

  def self.getattr_required(object, name)
    if !object.is_a?(Module)
      deleted = ("@__py_deleted_" + name).to_sym
      raise Py::AttributeError, "attribute '" + name + "' was deleted" if object.instance_variable_defined?(deleted)
      property = "__py_property_" + name
      return object.send(property) if object.respond_to?(property)
    end
    variable = ("@" + name).to_sym
    if !object.is_a?(Module) && object.instance_variable_defined?(variable)
      return object.instance_variable_get(variable)
    end
    if object.respond_to?(name)
      method = object.method(name)
      if object.is_a?(Module)
        return method if method.arity != 0
        return object.send(name)
      end
      return method
    end
    if object.respond_to?("__getattr__")
      return object.send("__getattr__", name)
    end
    if object.is_a?(Module)
      variable = ("@" + name).to_sym
      if object.instance_variable_defined?(variable)
        object.instance_variable_get(variable)
      elsif constant_name?(name) && object.const_defined?(name)
        object.const_get(name)
      else
        raise Py::AttributeError, "'" + class_name(object) + "' object has no attribute '" + name + "'"
      end
    else
      klass = object.class
      variable = ("@" + name).to_sym
      if object.instance_variable_defined?(variable)
        object.instance_variable_get(variable)
      elsif klass.instance_variable_defined?(variable)
        klass.instance_variable_get(variable)
      elsif constant_name?(name) && klass.const_defined?(name)
        klass.const_get(name)
      else
        raise Py::AttributeError, "'" + class_name(klass) + "' object has no attribute '" + name + "'"
      end
    end
  end

  def self.enter(object)
    object.send("__enter__")
  end

  def self.exit(object, exception)
    if exception.nil?
      object.send("__exit__", nil, nil, nil)
    else
      object.send("__exit__", exception.class, exception, nil)
    end
  end

  def self.setattr(object, name, value)
    if object.is_a?(Method)
      raise Py::AttributeError, "'method' object has no attribute '" + name + "'"
    end
    deleted = ("@__py_deleted_" + name).to_sym
    if object.instance_variable_defined?(deleted)
      object.remove_instance_variable(deleted)
    end
    setter = name + "="
    if object.respond_to?(setter)
      object.send(setter, value)
    else
      object.instance_variable_set(("@" + name).to_sym, value)
    end
    value
  end

  def self.hasattr(object, name)
    return true if object.respond_to?(name)
    variable = ("@" + name).to_sym
    return true if object.instance_variable_defined?(variable)
    if object.is_a?(Module)
      return constant_name?(name) && object.const_defined?(name)
    end
    object.class.instance_variable_defined?(variable) ||
      (constant_name?(name) && object.class.const_defined?(name))
  end

  def self.delattr(object, name)
    variable = ("@" + name).to_sym
    deleted = ("@__py_deleted_" + name).to_sym
    if object.instance_variable_defined?(variable) || object.respond_to?(name)
      object.remove_instance_variable(variable) if object.instance_variable_defined?(variable)
      object.instance_variable_set(deleted, true)
      return nil
    end
    if object.is_a?(Module) && constant_name?(name) && object.const_defined?(name)
      object.send(:remove_const, name)
      return nil
    end
    raise Py::AttributeError, "'" + class_name(object.class) + "' object has no attribute '" + name + "'"
  end

  def self.getmethod(object, name)
    object.method(name)
  end

  def self.yield_value(yielder, value)
    yielder.yield(value)
  end

  def self.yield_from(yielder, value)
    value.each { |item| yielder.yield(item) }
    nil
  end

  def self.next(value, *default)
    begin
      value.next
    rescue => error
      if error.is_a?(Py::StopIteration) || error.class.to_s == "StopIteration"
        return default[0] unless default.empty?
        raise Py::StopIteration, "StopIteration"
      end
      raise error
    end
  end

  def self.iterator(value)
    return value if value.is_a?(Enumerator)
    to_array(value).each
  end

  def self.iter(value)
    iterator(value)
  end

  def self.input(prompt = "")
    print(prompt) unless prompt.nil? || prompt == ""
    line = gets
    line.nil? ? "" : line.chomp
  end

  def self.open(path, mode = "r")
    raise Py::OSError, "file access is not available in this runtime"
  end

  def self.dir(value)
    if value.respond_to?(:methods)
      value.methods.map { |name| name.to_s }
    else
      []
    end
  end

  def self.object
    Object.new
  end

  def self.call(callable, args)
    return callable.new(*args) if callable.is_a?(Class)
    callable.call(*args)
  end

  def self.call_star(callable, args)
    return callable.new(*args) if callable.is_a?(Class)
    callable.call(*args)
  end

  def self.call_method_kw(object, name, args, kwargs)
    if object.is_a?(Array) && name == "sort"
      reverse = kwargs.key?("reverse") ? truthy(kwargs["reverse"]) : false
      if kwargs.key?("key")
        key = kwargs["key"]
        object.sort_by! { |item| call(key, [item]) }
      else
        object.sort!
      end
      object.reverse! if reverse
      return nil
    end
    if object.is_a?(String) && name == "split"
      separator = kwargs.key?("sep") ? kwargs["sep"] : nil
      maxsplit = kwargs.key?("maxsplit") ? kwargs["maxsplit"] : -1
      base = separator.nil? ? object.split : object.split(separator)
      if maxsplit >= 0
        head = base[0, maxsplit]
        tail = base[maxsplit..-1]
        return head + [tail.join(separator.nil? ? " " : separator)]
      end
      return base
    end
    if object.is_a?(Py::Dict) && name == "get"
      key = args[0]
      return object[key] if object.key?(key)
      return kwargs.key?("default") ? kwargs["default"] : nil
    end
    if object.is_a?(Py::Dict) && name == "pop"
      key = args[0]
      return object.delete(key) if object.key?(key)
      return kwargs["default"] if kwargs.key?("default")
      raise Py::KeyError, Py.repr(key)
    end
    return call_method(object, name, *args) if kwargs.length == 0
    object.send(name, *args)
  end

  def self.call_method(object, name, *args)
    if object.is_a?(Module) && constant_name?(name) && object.const_defined?(name)
      return call(object.const_get(name), args)
    end
    if object.is_a?(String)
      return string_method(object, name, args)
    elsif object.is_a?(Array)
      return list_method(object, name, args)
    elsif object.is_a?(Py::Dict)
      return dict_method(object, name, args)
    elsif object.is_a?(Py::Tuple)
      return tuple_method(object, name, args)
    elsif object.is_a?(Py::Set)
      return set_method(object, name, args)
    end
    object.send(name, *args)
  end

  def self.string_method(value, name, args)
    case name
    when "upper"
      value.upcase
    when "lower"
      value.downcase
    when "strip"
      value.strip
    when "lstrip"
      value.lstrip
    when "rstrip"
      value.rstrip
    when "split"
      args.empty? ? value.split : value.split(args[0])
    when "rsplit"
      args.empty? ? value.split : value.split(args[0])
    when "splitlines"
      value.split("\n")
    when "join"
      args[0].map { |item| str(item) }.join(value)
    when "startswith"
      value.start_with?(args[0])
    when "endswith"
      value.end_with?(args[0])
    when "find"
      value.index(args[0]).nil? ? -1 : value.index(args[0])
    when "rfind"
      value.rindex(args[0]).nil? ? -1 : value.rindex(args[0])
    when "index"
      index = value.index(args[0])
      raise Py::ValueError, "substring not found" if index.nil?
      index
    when "count"
      needle = args[0]
      count = 0
      index = 0
      while index <= value.length - needle.length
        if value[index, needle.length] == needle
          count += 1
          index += needle.length
        else
          index += 1
        end
      end
      count
    when "replace"
      value.gsub(args[0], args[1])
    when "isdigit"
      all_chars(value, "digit")
    when "isalpha"
      all_chars(value, "alpha")
    when "isalnum"
      all_chars(value, "alnum")
    when "isspace"
      all_chars(value, "space")
    when "title"
      value.split(" ").map { |part| part.capitalize }.join(" ")
    when "capitalize"
      value.capitalize
    when "zfill"
      value.rjust(args[0], "0")
    when "format"
      format_string(value, args)
    else
      value.send(name, *args)
    end
  end

  def self.format_string(format, args)
    out = format
    index = 0
    while out.include?("{}")
      break if index >= args.length
      out = out.sub("{}", str(args[index]))
      index += 1
    end
    index = 0
    while index < args.length
      token = "{" + index.to_s + "}"
      while out.include?(token)
        out = out.sub(token, str(args[index]))
      end
      index += 1
    end
    out
  end

  def self.all_chars(value, kind)
    return false if value.length == 0
    value.each_char do |ch|
      code = ch.ord
      if kind == "digit"
        return false unless code >= 48 && code <= 57
      elsif kind == "alpha"
        return false unless (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
      elsif kind == "alnum"
        return false unless (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
      elsif kind == "space"
        return false unless code == 32 || (code >= 9 && code <= 13)
      end
    end
    true
  end

  def self.list_method(value, name, args)
    case name
    when "append"
      value << args[0]
      nil
    when "extend"
      value.concat(args[0])
      nil
    when "insert"
      value.insert(args[0], args[1])
      nil
    when "pop"
      index = args.empty? ? value.length - 1 : args[0]
      raise Py::IndexError, "pop index out of range" if value.empty?
      value.delete_at(index)
    when "remove"
      value.delete(args[0])
      nil
    when "index"
      index = value.index(args[0])
      raise Py::ValueError, "value is not in list" if index.nil?
      index
    when "count"
      value.count(args[0])
    when "reverse"
      value.reverse!
      nil
    when "sort"
      value.sort!
      nil
    when "clear"
      value.clear
      nil
    when "copy"
      value.dup
    else
      value.send(name, *args)
    end
  end

  def self.dict_method(value, name, args)
    case name
    when "get"
      key = args[0]
      default = args.length > 1 ? args[1] : nil
      value.key?(key) ? value[key] : default
    when "keys"
      value.keys
    when "values"
      value.values
    when "items"
      value.items
    when "update"
      args[0].each { |key| value[key] = args[0][key] } if args[0].is_a?(Py::Dict)
      args[0].each { |key, item| value[key] = item } if args[0].is_a?(Hash)
      nil
    when "pop"
      key = args[0]
      raise Py::KeyError, repr(key) unless value.key?(key)
      item = value[key]
      value.delete(key)
      item
    when "clear"
      value.clear
    when "copy"
      value.copy
    else
      value.send(name, *args)
    end
  end

  def self.tuple_method(value, name, args)
    case name
    when "count"
      value.to_a.count(args[0])
    when "index"
      index = value.to_a.index(args[0])
      raise Py::ValueError, "tuple.index(x): x not in tuple" if index.nil?
      index
    else
      value.send(name, *args)
    end
  end

  def self.set_method(value, name, args)
    case name
    when "add"
      value.add(args[0])
    when "discard"
      value.discard(args[0])
    when "remove"
      value.remove(args[0])
    when "clear"
      value.clear
    when "copy"
      value.copy
    else
      value.send(name, *args)
    end
  end

  def self.sorted(value, reverse = false)
    result = to_array(value).sort
    result.reverse! if reverse
    result
  end

  def self.reversed(value)
    to_array(value).reverse.each
  end

  def self.any(value)
    value.each do |item|
      return true if truthy(item)
    end
    false
  end

  def self.all(value)
    value.each do |item|
      return false unless truthy(item)
    end
    true
  end

  def self.divmod(a, b)
    unless numeric_pair?(a, b)
      raise Py::TypeError, "unsupported operand type(s) for divmod"
    end
    Py.tuple([floordiv(a, b), mod(a, b)])
  end

  def self.round(value, ndigits = 0)
    if ndigits.nil? || ndigits == 0
      return value.round if value.is_a?(Integer)
      floor = value.floor
      diff = value - floor
      if diff < 0.5
        return floor
      elsif diff > 0.5
        return floor + 1
      else
        return floor % 2 == 0 ? floor : floor + 1
      end
    end
    if ndigits < 0
      scale = 10 ** (-ndigits)
      return round(value.to_f / scale, 0) * scale
    end
    scale = 10 ** ndigits
    round(value.to_f * scale, 0) / scale.to_f
  end

  def self.chr(value)
    value.chr
  rescue RangeError
    raise Py::ValueError, "chr() arg not in range(0x110000)"
  end

  def self.ord(value)
    value.ord
  end

  def self.hex(value)
    number = value.to_i
    return "-0x" + (-number).to_s(16) if number < 0
    "0x" + number.to_s(16)
  end

  def self.oct(value)
    number = value.to_i
    return "-0o" + (-number).to_s(8) if number < 0
    "0o" + number.to_s(8)
  end

  def self.bin(value)
    number = value.to_i
    return "-0b" + (-number).to_s(2) if number < 0
    "0b" + number.to_s(2)
  end

  def self.callable(value)
    value.is_a?(Class) || value.respond_to?(:call)
  end

  def self.isinstance(value, classes)
    if classes.is_a?(Array) || classes.is_a?(Py::Tuple)
      classes.to_a.each do |cls|
        return true if isinstance(value, cls)
      end
      return false
    end
    if classes == Py::Tuple
      return value.is_a?(Py::Tuple)
    end
    if classes == Py::Bool
      return value == true || value == false
    end
    if classes == Integer
      return value.is_a?(Integer) || value == true || value == false
    end
    if classes == Float
      return value.is_a?(Float)
    end
    if classes == String
      return value.is_a?(String)
    end
    if classes == Array
      return value.is_a?(Array)
    end
    if classes == Py::Dict
      return value.is_a?(Py::Dict)
    end
    value.is_a?(classes)
  end

  def self.issubclass(value, classes)
    if classes.is_a?(Array) || classes.is_a?(Py::Tuple)
      classes.to_a.each do |cls|
        return true if issubclass(value, cls)
      end
      return false
    end
    unless value.is_a?(Class) && classes.is_a?(Class)
      raise Py::TypeError, "issubclass() arg 1 must be a class"
    end
    (value <= classes) ? true : false
  end

  def self.hash(value)
    if value.is_a?(Method)
      return value.receiver.object_id ^ value.name.hash
    end
    value.hash
  end

  def self.id(value)
    value.object_id
  end

  def self.type(value)
    value.class
  end

  def self.format(value, spec)
    format_value(value, spec)
  end

  def self.sum(value, start = 0)
    total = start
    value.each { |item| total += item }
    total
  end

  def self.min(*args)
    values = args.length == 1 ? to_array(args[0]) : args
    raise Py::ValueError, "min() arg is an empty sequence" if values.empty?
    values.min
  end

  def self.max(*args)
    values = args.length == 1 ? to_array(args[0]) : args
    raise Py::ValueError, "max() arg is an empty sequence" if values.empty?
    values.max
  end

  def self.enumerate(value, start = 0)
    result = []
    index = start
    value.each do |item|
      result << Py.tuple([index, item])
      index += 1
    end
    result.each
  end

  def self.zip(*values)
    result = []
    arrays = values.map { |value| to_array(value) }
    length = arrays.map { |value| value.length }.min
    index = 0
    while index < length
      row = []
      arrays.each { |value| row << value[index] }
      result << Py.tuple(row)
      index += 1
    end
    result.each
  end

  def self.map(function, *values)
    result = []
    if values.length == 1
      values[0].each { |item| result << call(function, [item]) }
    else
      zip(*values).each { |row| result << call(function, row.to_a) }
    end
    result.each
  end

  def self.filter(function, value)
    result = []
    value.each do |item|
      keep = function.nil? ? truthy(item) : truthy(call(function, [item]))
      result << item if keep
    end
    result.each
  end
end
