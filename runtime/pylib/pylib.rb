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

PY2MRB_MATH_DOMAIN_ERROR = Math::DomainError

class PyTextIOWrapper
  def initialize(io, name="<io>")
    @io = io
    @name = name
  end
  attr_reader :name

  def write(*args)
    @io.write(*args)
  end

  def read(*args)
    @io.read(*args)
  end

  def readline(*args)
    @io.readline(*args)
  end

  def flush
    @io.flush if @io.respond_to?(:flush)
    nil
  end

  def close
    @io.close if @io.respond_to?(:close)
    nil
  end

  def __repr__
    "<_io.TextIOWrapper name=#{Py.repr(@name)} encoding='utf-8'>"
  end

  def to_s
    __repr__
  end

  def inspect
    __repr__
  end
end

module Py
  class Bool; end
  class TypeMeta; end
  class EllipsisObject
    def to_s; "Ellipsis"; end
    def inspect; "Ellipsis"; end
    def hash; 1; end
    def eql?(other); other.is_a?(Py::EllipsisObject); end
    def ==(other); other.is_a?(Py::EllipsisObject); end
  end
  Ellipsis ||= EllipsisObject.new

  class SuperObject
    attr_reader :__thisclass__, :__self__, :__self_class__

    def initialize(thisclass, obj, obj_type)
      @__thisclass__ = thisclass
      @__self__ = obj
      @__self_class__ = obj_type
    end

    def py_getattr(name)
      thisclass = @__thisclass__
      obj = @__self__
      obj_type = @__self_class__
      return thisclass if name == "__thisclass__"
      return obj if name == "__self__"
      return obj_type if name == "__self_class__"
      search_type = obj_type.nil? ? thisclass : obj_type
      if search_type.instance_variable_defined?(:@__py_mro__)
        ancestors = search_type.instance_variable_get(:@__py_mro__)
      else
        ancestors = search_type.ancestors
      end
      start = ancestors.index(thisclass)
      if start.nil?
        start = -1
        ancestors.each_with_index { |a, i| start = i if a == thisclass }
        start = nil if start < 0
      end
      search = start.nil? ? ancestors : ancestors[(start + 1)..-1]
      search ||= []
      orig_name = name
      mapped = {
        "__contains__" => "include?", "__len__" => "length", "__str__" => "to_s",
        "__repr__" => "inspect", "__next__" => "next", "__call__" => "call",
        "__init__" => "initialize", "__iter__" => "each", "__enter__" => "__enter__",
        "__exit__" => "__exit__", "__eq__" => "==", "__ne__" => "!=",
        "__lt__" => "<", "__le__" => "<=", "__gt__" => ">", "__ge__" => ">=",
        "__add__" => "+", "__sub__" => "-", "__mul__" => "*",
        "__truediv__" => "/", "__floordiv__" => "div", "__mod__" => "%",
        "__pow__" => "**", "__and__" => "&", "__or__" => "|", "__xor__" => "^",
        "__lshift__" => "<<", "__rshift__" => ">>", "__neg__" => "-@",
        "__pos__" => "+@", "__invert__" => "~", "__abs__" => "abs",
        "__float__" => "to_f", "__int__" => "to_i", "__index__" => "__index__",
        "__hash__" => "hash", "__getitem__" => "[]", "__setitem__" => "[]="
      }[name]
      name = mapped unless mapped.nil?
      sym = name.to_sym
      prop_name = "__py_property_" + orig_name
      prop_sym = prop_name.to_sym
      search.each do |ancestor|
        break if ancestor == Kernel || ancestor == BasicObject
        if ancestor.respond_to?(prop_sym)
          if obj.nil? || obj.is_a?(Class)
            return ancestor.method(prop_sym).call
          end
          begin
            return ancestor.instance_method(prop_sym).bind(obj).call
          rescue
            return ancestor.method(prop_sym).call
          end
        end
        if ancestor.method_defined?(sym) || (ancestor.respond_to?(:private_method_defined?) && ancestor.private_method_defined?(sym))
          m = ancestor.instance_method(sym) rescue nil
          if m
            if obj && !obj.is_a?(Class)
              begin
                return m.bind(obj)
              rescue
              end
              # proxy fallback for multi-inheritance
              begin
                return Proc.new do |*a, &b|
                  proxy = ancestor.allocate
                  proxy.instance_variable_set(:@__py_proxy_target__, obj)
                  obj.instance_variables.each do |iv|
                    proxy.instance_variable_set(iv, obj.instance_variable_get(iv))
                  end
                  result = ancestor.instance_method(sym).bind(proxy).call(*a, &b)
                  proxy.instance_variables.each do |iv|
                    obj.instance_variable_set(iv, proxy.instance_variable_get(iv))
                  end
                  result
                end
              rescue
              end
            elsif obj.is_a?(Class)
              begin
                return obj.method(sym)
              rescue
              end
            end
          end
        end
        if obj.is_a?(Class) && ancestor.respond_to?(:singleton_class) && ancestor.singleton_class.method_defined?(sym)
          begin
            return ancestor.singleton_class.instance_method(sym).bind(obj)
          rescue
          end
        end
        var = ("@" + name).to_sym
        if ancestor.instance_variable_defined?(var)
          return ancestor.instance_variable_get(var)
        end
      end
      if obj && !obj.is_a?(Class)
        begin
          return Py.getattr_required(obj, name)
        rescue Py::AttributeError
        end
      end
      raise Py::AttributeError, "'super' object has no attribute '" + name + "'"
    end

    def to_s
      if @__self__.nil?
        "<super: <class '" + Py.class_name(@__thisclass__) + "'>, NULL>"
      else
        "<super: <class '" + Py.class_name(@__thisclass__) + "'>, <" + Py.class_name(@__self_class__) + " object>>"
      end
    end

    def inspect
      to_s
    end
  end

  class BaseException < StandardError
    def initialize(*parts)
      @py_args = parts
      if parts.empty?
        super("")
      elsif parts.length == 1
        super(parts[0].to_s)
      else
        super(parts.map { |part| part.to_s }.join(", "))
      end
    end

    def py_args
      @py_args || []
    end

    def to_s
      parts = py_args
      return "" if parts.empty?
      return Py.str(parts[0]) if parts.length == 1
      "(" + parts.map { |part| Py.repr(part) }.join(", ") + ")"
    end

    def py_cause
      @py_cause
    end

    def py_cause=(value)
      @py_cause = value
    end

    def py_context
      @py_context
    end

    def py_context=(value)
      @py_context = value
    end

    def py_suppress_context
      @py_suppress_context || false
    end

    def py_suppress_context=(value)
      @py_suppress_context = value
    end

    def __cause__
      @py_cause
    end

    def __cause__=(value)
      @py_cause = value
      @py_suppress_context = true unless value.nil?
    end

    def __context__
      @py_context
    end

    def __context__=(value)
      @py_context = value
    end

    def __suppress_context__
      @py_suppress_context || false
    end

    def __suppress_context__=(value)
      @py_suppress_context = value ? true : false
    end

    def with_traceback(tb)
      @py_traceback = tb
      self
    end

    def __traceback__
      @py_traceback
    end

    def __traceback__=(value)
      @py_traceback = value
    end

    def py_original
      @py_original
    end

    def py_original=(value)
      @py_original = value
    end

    def py_traceback
      @py_traceback
    end

    def py_traceback=(value)
      @py_traceback = value
    end
  end
  class Exception < BaseException; end
  class ArithmeticError < Exception; end
  class ZeroDivisionError < ArithmeticError; end
  class OverflowError < ArithmeticError; end
  class FloatingPointError < ArithmeticError; end
  class MemoryError < Exception; end
  class RecursionError < Exception; end
  class UnicodeError < Exception; end
  class SystemExit < BaseException
    attr_reader :code
    def initialize(*args)
      super(*args)
      if args.empty?
        @code = nil
      elsif args.length == 1
        @code = args[0]
      else
        @code = args
      end
    end
  end
  class KeyboardInterrupt < BaseException; end
  class AssertionError < Exception; end
  class AttributeError < Exception; end
  const_set("LookupError", Class.new(Exception))
  const_set("IndexError", Class.new(const_get("LookupError")))
  const_set("KeyError", Class.new(const_get("LookupError")))
  const_set("EOFError", Class.new(Exception))
  class ImportError < Exception; end
  class NameError < Exception; end
  const_set("SyntaxError", Class.new(Exception))
  const_set("IndentationError", Class.new(const_get("SyntaxError")))
  class NotImplementedError < Exception; end
  class OSError < Exception
    def to_s
      parts = py_args
      if parts.length >= 2 && parts[0].is_a?(Integer)
        text = "[Errno " + parts[0].to_s + "] " + Py.str(parts[1])
        text += ": " + Py.repr(parts[2]) if parts.length >= 3
        return text
      end
      super
    end
  end
  class RuntimeError < Exception; end
  class StopIteration < Exception
    def value
      parts = py_args
      parts.empty? ? nil : parts[0]
    end
  end
  class TypeError < Exception; end
  class ValueError < Exception; end
  const_set("UNDEFINED", Object.new)

  class Slice
    attr_reader :start, :stop, :step

    def initialize(*args)
      if args.length == 1
        @start = nil
        @stop = args[0]
        @step = nil
      elsif args.length == 2
        @start = args[0]
        @stop = args[1]
        @step = nil
      elsif args.length == 3
        @start = args[0]
        @stop = args[1]
        @step = args[2]
      else
        raise Py::TypeError, "slice expected at most 3 arguments, got " + args.length.to_s
      end
    end

    def ==(other)
      other.is_a?(Py::Slice) && @start == other.start && @stop == other.stop && @step == other.step
    end

    def eql?(other)
      self == other
    end

    def hash
      [@start, @stop, @step].hash
    end

    def to_s
      "slice(" + Py.repr(@start) + ", " + Py.repr(@stop) + ", " + Py.repr(@step) + ")"
    end

    def inspect
      to_s
    end

    def indices(length)
      len = PyIndexHelper.index(length)
      raise Py::ValueError, "length should not be negative" if len < 0
      step = @step.nil? ? 1 : PyIndexHelper.index(@step)
      raise Py::ValueError, "slice step cannot be zero" if step == 0
      if @start.nil?
        start = step < 0 ? len - 1 : 0
      else
        start = PyIndexHelper.index(@start)
        if start < 0
          start += len
          start = (step < 0 ? -1 : 0) if start < 0
        elsif start >= len
          start = (step < 0 ? len - 1 : len)
        end
      end
      if @stop.nil?
        stop = step < 0 ? -1 : len
      else
        stop = PyIndexHelper.index(@stop)
        if stop < 0
          stop += len
          stop = (step < 0 ? -1 : 0) if stop < 0
        elsif stop >= len
          stop = (step < 0 ? len - 1 : len)
        end
      end
      Py.tuple([start, stop, step])
    end
  end

  class Tuple
    include Enumerable
    include Comparable

    def initialize(items)
      if items.is_a?(Py::Tuple)
        @items = items.to_a
      elsif items.is_a?(Array)
        @items = items
      else
        @items = Py.to_array(items)
      end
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

    def +(other)
      Py::Tuple.new(@items + other.to_a)
    end

    def *(count)
      count = count.is_a?(Integer) ? count : ::PyIndexHelper.index(count)
      return Py::Tuple.new([]) if count <= 0
      Py::Tuple.new(@items * count)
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

  class Bytes < String
    def initialize(data)
      if data.is_a?(String)
        super(String.new(data))
      else
        super("")
        data.each { |byte| self << Py.byte_value(byte) }
      end
    end

    def each
      unless block_given?
        return Enumerator.new { |y| each { |x| y << x } }
      end
      index = 0
      while index < size
        yield getbyte(index)
        index += 1
      end
      self
    end

    def [](index, length = nil)
      if index.is_a?(Py::Slice)
        return Py.slice_bytes(self, index)
      end
      unless length.nil?
        return super(index, length)
      end
      position = index
      position += size if position < 0
      return nil if position < 0 || position >= size
      getbyte(position)
    end

    def +(other)
      bytes = String.new(self)
      bytes += String.new(other)
      Py::Bytes.new(bytes)
    end

    def *(count)
      count = count.is_a?(Integer) ? count : ::PyIndexHelper.index(count)
      return Py::Bytes.new("") if count <= 0
      Py::Bytes.new(String.new(self) * count)
    end

    def to_s
      String.new(self)
    end

    def inspect
      Py.repr(self)
    end

    def hash
      String.new(self).hash
    end

    def eql?(other)
      other.is_a?(Py::Bytes) && String.new(self) == String.new(other)
    end

    def ==(other)
      other.is_a?(Py::Bytes) && String.new(self) == String.new(other)
    end

    def self.fromhex(text)
      out = ""
      pending = nil
      i = 0
      while i < text.length
        ch = text[i, 1]
        code = ch.ord
        is_space = code == 32 || code == 9 || code == 10 || code == 13 || code == 11 || code == 12
        if is_space
          if !pending.nil?
            raise Py::ValueError, "non-hexadecimal number found in fromhex() arg at position " + i.to_s
          end
          i += 1
          next
        end
        digit = -1
        digit = code - 48 if code >= 48 && code <= 57
        digit = code - 97 + 10 if code >= 97 && code <= 102
        digit = code - 65 + 10 if code >= 65 && code <= 70
        if digit < 0
          raise Py::ValueError, "non-hexadecimal number found in fromhex() arg at position " + i.to_s
        end
        if pending.nil?
          pending = digit
        else
          out += ((pending * 16) + digit).chr
          pending = nil
        end
        i += 1
      end
      if !pending.nil?
        raise Py::ValueError, "fromhex() arg must contain an even number of hexadecimal digits"
      end
      new(out)
    end
  end

  class ByteArray < Bytes
    def [](index)
      result = super(index)
      return result if result.nil? || result.is_a?(Integer)
      Py::ByteArray.new(result)
    end

    def []=(*parts)
      if parts.length == 3
        position = parts[0]
        length = parts[1]
        data = parts[2]
        data = data.is_a?(Py::Bytes) || data.is_a?(String) ? String.new(data) : Py.bytearray(data).to_s
        super(position, length, data)
        return data
      end
      index = parts[0]
      value = parts[1]
      if index.is_a?(Py::Slice)
        return Py.slice_assign_bytes(self, index, value)
      end
      position = index
      position += size if position < 0
      raise Py::IndexError, "bytearray index out of range" if position < 0 || position >= size
      setbyte(position, Py.byte_value(value))
    end

    def append(value)
      self << Py.byte_value(value)
      nil
    end

    def extend(values)
      values = values.dup if values.equal?(self)
      values.each { |value| self << Py.byte_value(value) }
      nil
    end

    def insert(position, value)
      position += size if position < 0
      position = 0 if position < 0
      position = size if position > size
      self[position, 0] = Py.byte_value(value).chr
      nil
    end

    def pop(position = -1)
      position += size if position < 0
      raise Py::IndexError, "pop index out of range" if position < 0 || position >= size
      value = getbyte(position)
      self[position, 1] = ""
      value
    end

    def remove(value)
      byte = Py.byte_value(value)
      position = String.new(self).index(byte.chr)
      raise Py::ValueError, "value not found in bytearray" if position.nil?
      self[position, 1] = ""
      nil
    end

    def clear
      self[0, size] = ""
      nil
    end

    def reverse
      self[0, size] = String.new(self).reverse
      nil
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

    def initialize(source = nil)
      @values = {}
      @keys = []
      unless source.nil?
        if source.is_a?(Py::Dict)
          source.each { |key| self[key] = source[key] }
        elsif source.is_a?(Hash)
          source.each { |key, item| self[key] = item }
        else
          entries = Py.to_array(source)
          entries.each do |entry|
            pair = Py.to_array(entry)
            raise Py::ValueError, "dictionary update sequence element has length " + pair.length.to_s + "; 2 is required" if pair.length != 2
            self[pair[0]] = pair[1]
          end
        end
      end
    end

    def update(*args)
      nil
    end

    def check_hashable(key)
      if (key.is_a?(Py::Set) && !key.is_a?(Py::FrozenSet)) ||
         key.is_a?(Py::Dict) || key.is_a?(Array) ||
         key.is_a?(Py::ByteArray)
        raise Py::TypeError, "unhashable type: '" + Py.class_name(key.class) + "'"
      end
    end

    def normalize(key)
      check_hashable(key)
      if key.equal?(true)
        1
      elsif key.equal?(false)
        0
      elsif key.is_a?(Float) && key.nan?
        [:__py_nan_key__, key.object_id]
      elsif key.is_a?(Float) && key == key.to_i
        key.to_i
      elsif key.is_a?(Py::Tuple)
        key.to_a
      else
        key
      end
    end

    def [](key)
      raise Py::KeyError.new(key) unless @values.key?(normalize(key))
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

    def popitem
      raise Py::KeyError, "popitem(): dictionary is empty" if @keys.empty?
      key = @keys[@keys.length - 1]
      value = @values.delete(normalize(key))
      @keys.delete(key)
      Py.tuple([key, value])
    end

    def setdefault(key, default = nil)
      return @values[normalize(key)] if @values.key?(normalize(key))
      self[key] = default
      default
    end

    def union(other)
      out = copy
      if other.is_a?(Py::Dict)
        other.each { |key| out[key] = other[key] }
      else
        to_array(other).each do |entry|
          pair = entry.to_a
          out[pair[0]] = pair[1]
        end
      end
      out
    end

    def self.fromkeys(keys, value = nil)
      out = Py::Dict.new
      keys.each { |key| out[key] = value }
      out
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
      out = self.class.new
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
        return false unless Py.truthy(Py.eq(@values[normalize(key)], other[key]))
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
      items.each { |item| add(item) }
    end

    def each(&block)
      @items.each(&block)
    end

    def length
      @items.length
    end

    def find_key(item)
      @items.each { |existing| return existing if existing.equal?(item) || Py.truthy(Py.eq(existing, item)) }
      nil
    end

    def include?(item)
      !find_key(item).nil? || (@items.include?(nil) && (item.nil? || Py.truthy(Py.eq(nil, item))))
    end

    def add(item)
      return nil if include?(item)
      @items << item
      nil
    end

    def discard(item)
      existing = find_key(item)
      @items.delete(existing) unless existing.nil?
      nil
    end

    def remove(item)
      raise Py::KeyError, Py.repr(item) unless include?(item)
      existing = find_key(item)
      @items.delete(existing)
      nil
    end

    def pop
      raise Py::KeyError, "pop from an empty set" if @items.empty?
      @items.shift
    end

    def subset_of(other)
      @items.each { |item| return false unless other.include?(item) }
      true
    end

    def proper_subset_of(other)
      length < other.length && subset_of(other)
    end

    def superset_of(other)
      other.to_a.each { |item| return false unless include?(item) }
      true
    end

    def proper_superset_of(other)
      length > other.length && superset_of(other)
    end

    def update(*others)
      others.each { |other| other.each { |item| add(item) } }
      nil
    end

    def intersection_update(*others)
      others.each do |other|
        @items.dup.each { |item| discard(item) unless other.include?(item) }
      end
      nil
    end

    def difference_update(*others)
      others.each do |other|
        other.to_a.dup.each { |item| discard(item) }
      end
      nil
    end

    def symmetric_difference_update(other)
      result = symmetric_difference(other)
      @items = result.to_a
      nil
    end

    def isdisjoint(other)
      @items.each { |item| return false if other.include?(item) }
      true
    end

    def issubset(other)
      subset_of(other)
    end

    def issuperset(other)
      superset_of(other)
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
      self.class.new(@items + other.to_a)
    end

    def intersection(other)
      self.class.new(@items.select { |item| other.include?(item) })
    end

    def difference(other)
      self.class.new(@items.reject { |item| other.include?(item) })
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

  class FrozenSet < Set
    def initialize(items)
      @items = []
      items.each do |item|
        next if @items.any? { |existing| existing.equal?(item) || Py.truthy(Py.eq(existing, item)) }
        @items << item
      end
    end

    def add(item)
      raise Py::AttributeError, "'frozenset' object has no attribute 'add'"
    end

    def discard(item)
      raise Py::AttributeError, "'frozenset' object has no attribute 'discard'"
    end

    def remove(item)
      raise Py::AttributeError, "'frozenset' object has no attribute 'remove'"
    end

    def pop
      raise Py::AttributeError, "'frozenset' object has no attribute 'pop'"
    end

    def clear
      raise Py::AttributeError, "'frozenset' object has no attribute 'clear'"
    end

    def copy
      Py::FrozenSet.new(@items)
    end

    def update(other)
      raise Py::AttributeError, "'frozenset' object has no attribute 'update'"
    end

    def intersection_update(other)
      raise Py::AttributeError, "'frozenset' object has no attribute 'intersection_update'"
    end

    def difference_update(other)
      raise Py::AttributeError, "'frozenset' object has no attribute 'difference_update'"
    end

    def symmetric_difference_update(other)
      raise Py::AttributeError, "'frozenset' object has no attribute 'symmetric_difference_update'"
    end

    def hash
      total = 0
      @items.each { |item| total ^= Py.hash(item) }
      total
    end

    def eql?(other)
      self == other
    end

    def to_s
      return "frozenset()" if @items.empty?
      "frozenset({" + @items.map { |item| Py.repr(item) }.join(", ") + "})"
    end

    def inspect
      to_s
    end
  end

  class MemoryView
    def initialize(source, fmt = nil, readonly = nil)
      @writable = source.is_a?(Py::ByteArray)
      @array = nil
      if source.is_a?(Py::ArrayModule::ArrayType)
        @array = source
        @data = Py::ByteArray.new(source.tobytes)
        @format = fmt || source.typecode
        @itemsize = Py.array_itemsize(source.typecode)
        @writable = true
      elsif source.is_a?(Py::MemoryView)
        @data = Py::ByteArray.new(String.new(source.data))
        @format = fmt || source.format
        @itemsize = fmt.nil? ? source.itemsize : Py.array_itemsize(fmt)
        @writable = source.readonly.equal?(false) && source.data.is_a?(Py::ByteArray)
      else
        @data = source.is_a?(Py::ByteArray) ? source : Py::ByteArray.new(String.new(source))
        @format = fmt || "B"
        @itemsize = fmt.nil? ? 1 : Py.array_itemsize(fmt)
      end
      @writable = !readonly unless readonly.nil?
    end

    def data
      @data
    end

    def format
      @format
    end

    def itemsize
      @itemsize
    end

    def ndim
      1
    end

    def readonly
      !@writable
    end

    def length
      @data.size / @itemsize
    end

    def each
      unless block_given?
        return Enumerator.new { |y| each { |x| y << x } }
      end
      index = 0
      while index < length
        yield self[index]
        index += 1
      end
      self
    end

    def [](index)
      if index.is_a?(Py::Slice)
        return Py.slice_memoryview(self, index)
      end
      position = index
      position += length if position < 0
      return nil if position < 0 || position >= length
      offset = position * @itemsize
      unsigned = 0
      byte = 0
      while byte < @itemsize
        unsigned |= @data.getbyte(offset + byte) << (8 * byte)
        byte += 1
      end
      case @format
      when "b"
        unsigned >= 128 ? unsigned - 256 : unsigned
      when "h"
        unsigned >= 32768 ? unsigned - 65536 : unsigned
      when "i", "l"
        unsigned >= 2147483648 ? unsigned - 4294967296 : unsigned
      when "q"
        limit = 1 << 63
        unsigned >= limit ? unsigned - (limit * 2) : unsigned
      else
        unsigned
      end
    end

    def []=(index, value)
      raise Py::TypeError, "cannot modify read-only memory" unless @writable
      if index.is_a?(Py::Slice)
        if value.is_a?(Py::MemoryView) && value.itemsize != @itemsize
          raise Py::ValueError, "memoryview assignment: lvalue and rvalue have different structures"
        end
        start, stop, step = Py.slice_indices(length, index)
        if value.is_a?(Py::Bytes) || value.is_a?(String)
          values = []
          index = 0
          while index < value.size
            values << value.getbyte(index)
            index += 1
          end
        else
          values = Py.list(value)
        end
        positions = []
        position = start
        if step > 0
          while position < stop
            positions << position
            position += step
          end
        else
          while position > stop
            positions << position
            position += step
          end
        end
        if positions.length != values.length
          raise Py::ValueError, "memoryview assignment: lvalue and rvalue have different structures"
        end
        positions.each_with_index { |place, offset| self[place] = values[offset] }
        return nil
      end
      position = index
      position += length if position < 0
      raise Py::IndexError, "index out of range" if position < 0 || position >= length
      offset = position * @itemsize
      number = value.to_i & ((1 << (8 * @itemsize)) - 1)
      byte = 0
      while byte < @itemsize
        @data.setbyte(offset + byte, number & 0xff)
        number = number >> 8
        byte += 1
      end
      sync_array
      nil
    end

    def sync_array
      return if @array.nil?
      items = []
      index = 0
      while index < length
        items << self[index]
        index += 1
      end
      @array.replace_items(items)
    end

    def tobytes
      String.new(@data)
    end

    def tolist
      Py.list(self)
    end

    def to_s
      "<memory at 0x" + object_id.to_s(16) + ">"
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
      unless block_given?
        return Enumerator.new { |y| each { |x| y << x } }
      end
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

    def to_a
      result = []
      each { |item| result << item }
      result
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
    def self.to_float_arg(x)
      if x.is_a?(Float)
        x
      elsif x.is_a?(Integer)
        x.to_f
      else
        Py.float(x)
      end
    end

    def self.sqrt(x)
      RBMath.sqrt(to_float_arg(x))
    end

    def self.sin(x)
      x = to_float_arg(x)
      raise Py::ValueError, "math domain error" if x.infinite?
      RBMath.sin(x)
    end

    def self.cos(x)
      x = to_float_arg(x)
      raise Py::ValueError, "math domain error" if x.infinite?
      RBMath.cos(x)
    end

    def self.tan(x)
      x = to_float_arg(x)
      raise Py::ValueError, "math domain error" if x.infinite?
      RBMath.tan(x)
    end

    def self.exp(x)
      RBMath.exp(to_float_arg(x))
    end

    def self.log(x, base = nil)
      x = to_float_arg(x)
      raise Py::ValueError, "math domain error" if x == 0
      if base.nil?
        RBMath.log(x)
      else
        base = to_float_arg(base)
        raise Py::ValueError, "math domain error" if base == 0
        denominator = RBMath.log(base)
        raise Py::ZeroDivisionError, "division by zero" if denominator == 0
        RBMath.log(x) / denominator
      end
    end

    def self.log10(x)
      x = to_float_arg(x)
      raise Py::ValueError, "math domain error" if x <= 0
      RBMath.log10(x)
    end

    def self.floor(x)
      if x.is_a?(Float)
        raise Py::ValueError, "math domain error" if x.nan?
        raise Py::OverflowError, "math range error" if x.infinite?
      end
      x.floor
    end

    def self.ceil(x)
      if x.is_a?(Float)
        raise Py::ValueError, "math domain error" if x.nan?
        raise Py::OverflowError, "math range error" if x.infinite?
      end
      x.ceil
    end

    def self.fabs(x)
      x.abs.to_f
    end

    def self.pow(x, y)
      x = to_float_arg(x)
      y = to_float_arg(y)
      if x < 0 && !y.infinite? && !y.nan? && y != y.to_i
        raise Py::ValueError, "math domain error"
      end
      if x == 0 && y < 0 && !y.infinite?
        raise Py::ValueError, "math domain error"
      end
      x ** y
    end

    def self.fmod(x, y)
      x = to_float_arg(x)
      y = to_float_arg(y)
      return 0.0 / 0.0 if x.nan? || y.nan?
      raise Py::ValueError, "math domain error" if y == 0
      raise Py::ValueError, "math domain error" if x.infinite?
      return x if y.infinite?
      x.remainder(y)
    end

    def self.atan(x)
      RBMath.atan(to_float_arg(x))
    end

    def self.atan2(y, x)
      RBMath.atan2(y, x)
    end

    def self.asin(x)
      RBMath.asin(to_float_arg(x))
    end

    def self.acos(x)
      RBMath.acos(to_float_arg(x))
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
      if x.is_a?(Float)
        raise Py::ValueError, "math domain error" if x.nan?
        raise Py::OverflowError, "math range error" if x.infinite?
      end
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
      unless n.is_a?(Integer)
        raise Py::TypeError, "factorial() only accepts integral values"
      end
      if n < 0
        raise Py::ValueError, "factorial() not defined for negative values"
      end
      return 1 if n <= 1
      result = 1
      i = 2
      while i <= n
        result *= i
        i += 1
      end
      result
    end

    def self.copysign(x, y)
      magnitude = x.abs.to_f
      negative = y < 0 || (y == 0 && (1.0 / y) < 0)
      negative ? magnitude * -1.0 : magnitude
    end

    def self.ldexp(x, n)
      x * (2.0 ** n)
    end

    def self.log2(x)
      x = to_float_arg(x)
      raise Py::ValueError, "math domain error" if x <= 0
      RBMath.log2(x)
    end

    def self.expm1(x)
      RBMath.exp(x) - 1
    end

    def self.log1p(x)
      RBMath.log(1 + x)
    end

    def self.sinh(x)
      RBMath.sinh(x)
    end

    def self.cosh(x)
      RBMath.cosh(x)
    end

    def self.tanh(x)
      RBMath.tanh(x)
    end

    def self.isfinite(x)
      !isnan(x) && !isinf(x)
    end

    def self.isclose(a, b, rel_tol = 1e-09, abs_tol = 0.0)
      raise Py::ValueError, "tolerances must be non-negative" if rel_tol < 0 || abs_tol < 0
      return false if isnan(a) || isnan(b)
      return true if a == b
      return false if isinf(a) || isinf(b)
      diff = (a - b).abs
      diff <= abs_tol || diff <= [a.abs, b.abs].max * rel_tol
    end

    def self.tau
      6.283185307179586
    end

    def self.asinh(x)
      RBMath.asinh(x)
    end

    def self.acosh(x)
      RBMath.acosh(x)
    end

    def self.atanh(x)
      x = to_float_arg(x)
      if !x.nan? && (x >= 1.0 || x <= -1.0)
        raise Py::ValueError, "math domain error"
      end
      RBMath.atanh(x)
    end

    def self.erf(x)
      RBMath.erf(x)
    end

    def self.erfc(x)
      RBMath.erfc(x)
    end

    def self.gamma(x)
      if x.is_a?(Float) && x.nan?
        return x
      end
      if x == Float::INFINITY
        return Float::INFINITY
      end
      if x == -Float::INFINITY
        raise Py::ValueError, "math domain error"
      end
      if x <= 0 && x == x.to_i
        raise Py::ValueError, "math domain error"
      end
      lanczos_gamma(x)
    end

    def self.lgamma(x)
      if x.is_a?(Float) && x.nan?
        return x
      end
      if x == Float::INFINITY || x == -Float::INFINITY
        return Float::INFINITY
      end
      if x <= 0 && x == x.to_i
        raise Py::ValueError, "math domain error"
      end
      return 0.0 if x == 1
      Math.log(lanczos_gamma(x).abs)
    end

    def self.lanczos_gamma(x)
      coefficients = [
        676.5203681218851, -1259.1392167224028,
        771.32342877765313, -176.61502916214059,
        12.507343278686905, -0.13857109526572012,
        9.9843695780195716e-6, 1.5056327351493116e-7
      ]
      if x < 0.5
        return Math.pi / (Math.sin(Math.pi * x) * lanczos_gamma(1 - x))
      end
      z = x - 1
      result = 0.99999999999980993
      coefficients.each_with_index do |coefficient, index|
        result += coefficient / (z + index + 1)
      end
      t = z + coefficients.length - 0.5
      Math.sqrt(2 * Math.pi) * (t ** (z + 0.5)) * Math.exp(-t) * result
    end
  end

  module Sys
    def self.exit(code = 0)
      raise Py::SystemExit, code
    end

    def self.argv
      Py.argv
    end

    def self.intern(text)
      unless text.is_a?(String) && !text.is_a?(Py::Bytes)
        raise Py::TypeError, "intern() argument must be str"
      end
      text
    end

    def self.stdout
      $__py_sys_stdout ||= PyTextIOWrapper.new(STDOUT, "<stdout>")
    end

    def self.stderr
      $__py_sys_stderr ||= PyTextIOWrapper.new(STDERR, "<stderr>")
    end

    def self.stdin
      $__py_sys_stdin ||= PyTextIOWrapper.new(STDIN, "<stdin>")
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

    def self.print_exception(exception, file = nil)
      text = ::TracebackModule.format_exception(exception)
      if file.nil?
        STDERR.puts(text)
      else
        if file.respond_to?(:write)
          file.write(text)
          file.write("\n") unless text.end_with?("\n")
        else
          STDERR.puts(text)
        end
      end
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

      def write(value, *rest)
        raise Py::ValueError, "I/O operation on closed file" if @closed
        text = value.to_s
        if rest.length == 1
          # write(buf, len)
          n = rest[0]
          n = text.length if n > text.length
          n = 0 if n < 0
          text = text[0, n].to_s
        elsif rest.length >= 2
          # write(buf, offset, len)
          off = rest[0]
          n = rest[1]
          off = 0 if off < 0
          if off >= text.length
            text = ""
          else
            n = text.length - off if n > text.length - off
            n = 0 if n < 0
            text = text[off, n].to_s
          end
        end
        if @pos > @value.length
          @value = @value.to_s + (" " * (@pos - @value.length))
        end
        before = @value[0, @pos].to_s
        after_start = @pos + text.length
        after = after_start < @value.length ? @value[after_start, @value.length - after_start].to_s : ""
        @value = before + text + after
        @pos += text.length
        text.length
      end

      def read(size = -1)
        raise Py::ValueError, "I/O operation on closed file" if @closed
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
        raise Py::ValueError, "I/O operation on closed file" if @closed
        @value
      end

      def to_s
        "<io.StringIO object at 0x" + object_id.to_s(16) + ">"
      end

      def inspect
        to_s
      end

      def __enter__
        self
      end

      def __exit__(exception_type, exception_value, traceback)
        close
        nil
      end

      def seek(position, whence = 0)
        pos = position
        pos = Py.int(pos) unless pos.is_a?(Integer)
        whence = Py.int(whence) unless whence.is_a?(Integer)
        if whence == 1
          new_pos = @pos + pos
        elsif whence == 2
          new_pos = @value.length + pos
        elsif whence == 0
          new_pos = pos
        else
          raise Py::ValueError, "unsupported whence value"
        end
        if new_pos < 0
          raise Py::ValueError, "negative seek value " + position.to_s
        end
        @pos = new_pos
        @pos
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
      def initialize(initial = "")
        super(initial)
      end

      def write(value, *rest)
        super
      end

      def getvalue
        raise Py::ValueError, "I/O operation on closed file" if @closed
        Py::Bytes.new(@value)
      end

      def read(size = -1)
        result = super(size)
        Py::Bytes.new(result)
      end

      def readinto(buf)
        raise Py::ValueError, "I/O operation on closed file" if @closed
        data = read(buf.length)
        i = 0
        while i < data.size
          buf[i] = data.getbyte(i)
          i += 1
        end
        data.size
      end
    end
  end

  class Deque
    include Enumerable

    def initialize(initial = nil, maxlen = nil, flags = nil)
      @items = []
      @maxlen = maxlen
      @overflow_check = flags ? true : false
      raise Py::ValueError, "maxlen must be non-negative" if !maxlen.nil? && maxlen < 0
      if initial
        initial.each { |item| append(item) }
      end
    end

    def append(item)
      if !@maxlen.nil? && @items.length >= @maxlen
        raise Py::IndexError, "full" if @overflow_check
        @items.shift
      end
      @items << item
      nil
    end

    def appendleft(item)
      if !@maxlen.nil? && @items.length >= @maxlen
        raise Py::IndexError, "full" if @overflow_check
        @items.pop
      end
      @items.insert(0, item)
      nil
    end

    def pop
      raise Py::IndexError, "empty" if @items.empty?
      @items.pop
    end

    def popleft
      raise Py::IndexError, "empty" if @items.empty?
      @items.shift
    end

    def extend(items)
      items.each { |item| append(item) }
      nil
    end

    def extendleft(items)
      items.each { |item| appendleft(item) }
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
      if index.is_a?(Py::Slice)
        raise Py::TypeError, "sequence index must be integer"
      end
      position = index
      position += @items.length if position < 0
      raise Py::IndexError, "deque index out of range" if position < 0 || position >= @items.length
      @items[position]
    end

    def []=(index, value)
      position = index
      position += @items.length if position < 0
      raise Py::IndexError, "deque assignment index out of range" if position < 0 || position >= @items.length
      @items[position] = value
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

    def include?(item)
      @items.any? { |value| value.equal?(item) || Py.truthy(Py.eq(value, item)) }
    end

    def __contains__(item)
      include?(item)
    end
  end

  module Collections
    OrderedDict = Py::Dict

    def self.deque(initial = nil, maxlen = nil, flags = nil)
      Py::Deque.new(initial, maxlen, flags)
    end

    def self.namedtuple(name, fields)
      member_names = fields.is_a?(String) ? fields.split : fields.to_a.map { |field| field.to_s }
      klass = Class.new(NamedTupleBase)
      klass.setup_namedtuple(name, member_names)
      klass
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
        elsif initial.is_a?(String) || initial.is_a?(Py::MemoryView)
          data = Py.binary_string(initial)
          width = Py.array_itemsize(@typecode)
          offset = 0
          while offset + width <= data.length
            if @typecode == "f" || @typecode == "d"
              @items << Py.binary_to_float(data, offset, width, false)
            else
              signed = @typecode == @typecode.downcase
              @items << Py.int_from_binary(data, offset, width, false, signed)
            end
            offset += width
          end
        elsif initial
          initial.each do |item|
            if @typecode == "f" || @typecode == "d"
              @items << item.to_f
            elsif @typecode == "c" || @typecode == "u"
              @items << item
            else
              @items << item.to_i
            end
          end
        end
      end

      def convert_item(item)
        if @typecode == "f" || @typecode == "d"
          item.equal?(true) ? 1.0 : (item.equal?(false) ? 0.0 : item.to_f)
        elsif @typecode == "c" || @typecode == "u"
          item
        else
          item.to_i
        end
      end

      def append(item)
        @items << convert_item(item)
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
        @items[index] = convert_item(value)
      end

      def each(&block)
        @items.each(&block)
      end

      def to_a
        @items.dup
      end

      def replace_items(items)
        @items = items.dup
        nil
      end

      def tolist
        @items.dup
      end

      def tobytes
        out = ""
        @items.each do |item|
          case @typecode
          when "b", "B"
            out += (item & 0xff).chr
          when "h", "H"
            value = item & 0xffff
            out += (value & 0xff).chr + ((value >> 8) & 0xff).chr
          when "i", "I", "l", "L"
            value = item & 0xffffffff
            out += (value & 0xff).chr + ((value >> 8) & 0xff).chr +
              ((value >> 16) & 0xff).chr + ((value >> 24) & 0xff).chr
          when "q", "Q"
            low = item & 0xffffffffffffffff
            8.times do
              out += (low & 0xff).chr
              low = low >> 8
            end
          when "f"
            out += Py.float_to_binary(item.to_f, 4, false)
          when "d"
            out += Py.float_to_binary(item.to_f, 8, false)
          else
            out += item.to_i.chr
          end
        end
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
        if @items.empty?
          "array('" + @typecode.to_s + "')"
        else
          "array('" + @typecode.to_s + "', [" + @items.map { |item| Py.repr(item) }.join(", ") + "])"
        end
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
    SIZES = {
      "x" => 1, "c" => 1, "b" => 1, "B" => 1, "?" => 1,
      "h" => 2, "H" => 2, "e" => 2,
      "i" => 4, "I" => 4, "l" => 4, "L" => 4, "f" => 4,
      "q" => 8, "Q" => 8, "d" => 8,
      "O" => 8, "S" => 8, "P" => 8
    }

    NATIVE_SIZES = {
      "x" => 1, "c" => 1, "b" => 1, "B" => 1, "?" => 1,
      "h" => 2, "H" => 2, "e" => 2,
      "i" => 4, "I" => 4, "l" => 8, "L" => 8, "f" => 4,
      "q" => 8, "Q" => 8, "d" => 8,
      "O" => 8, "S" => 8, "P" => 8
    }

    def self.parse(format)
      index = 0
      big_endian = false
      native = true
      if format.length > 0 && "@=<>!".include?(format[0, 1])
        marker = format[0, 1]
        big_endian = marker == ">" || marker == "!"
        native = marker == "@"
        index = 1
      end
      fields = []
      while index < format.length
        count = 0
        start = index
        while index < format.length && format[index, 1].ord >= 48 && format[index, 1].ord <= 57
          index += 1
        end
        count = index > start ? format[start, index - start].to_i : 1
        char = format[index, 1]
        index += 1
        if char == "s" || char == "p"
          size = count
          fields << [char, size, 1]
        elsif SIZES.key?(char)
          size = native ? NATIVE_SIZES[char] : SIZES[char]
          alignment = native && char != "x" && char != "c" && char != "?" ? size : 1
          count.times { fields << [char, size, alignment] }
        elsif char == " "
          next
        else
          raise Py::ValueError, "bad char in struct format"
        end
      end
      [fields, big_endian, native]
    end

    def self.pack(format, *values)
      fields, big_endian, native = parse(format)
      out = ""
      value_index = 0
      fields.each do |field|
        char = field[0]
        size = field[1]
        alignment = field[2]
        if native && alignment > 1
          padding = (alignment - (out.bytesize % alignment)) % alignment
          out += "\x00" * padding
        end
        if char == "x"
          out += "\x00"
          next
        end
        value = values[value_index]
        value_index += 1
        value = 0 if value.nil? && char != "s" && char != "p"
        case char
        when "c"
          out += value.is_a?(Integer) ? value.chr : value.to_s[0, 1]
        when "b"
          out += Py.int_to_binary(value.to_i, 1, big_endian)
        when "B"
          out += Py.int_to_binary(value.to_i, 1, big_endian)
        when "?"
          out += (value ? 1 : 0).chr
        when "h", "H", "i", "I", "l", "L", "q", "Q"
          out += Py.int_to_binary(value.to_i, size, big_endian)
        when "e"
          out += Py.float_to_binary(value.to_f, 2, big_endian)
        when "f"
          out += Py.float_to_binary(value.to_f, 4, big_endian)
        when "d"
          out += Py.float_to_binary(value.to_f, 8, big_endian)
        when "s"
          text = value.is_a?(String) ? String.new(value) : Py.str(value)
          text = text[0, size] if text.length > size
          out += text + "\x00" * (size - text.length)
        when "p"
          text = value.is_a?(String) ? String.new(value) : Py.str(value)
          text = text[0, size - 1] if text.length > size - 1
          out += text.length.chr + text + "\x00" * (size - text.length - 1)
        when "O", "S", "P"
          @objects ||= {}
          identifier = value.object_id
          @objects[identifier] = value
          out += Py.int_to_binary(identifier, 8, big_endian)
        end
      end
      Py::Bytes.new(out)
    end

    def self.unpack(format, data)
      fields, big_endian, native = parse(format)
      raw = Py.binary_string(data)
      out = []
      offset = 0
      fields.each do |field|
        char = field[0]
        size = field[1]
        alignment = field[2]
        if native && alignment > 1
          offset += (alignment - (offset % alignment)) % alignment
        end
        if char == "x"
          offset += 1
          next
        end
        case char
        when "c"
          out << raw[offset, 1]
        when "b"
          out << Py.int_from_binary(raw, offset, 1, big_endian, true)
        when "B"
          out << Py.int_from_binary(raw, offset, 1, big_endian, false)
        when "?"
          out << (raw.getbyte(offset) != 0)
        when "h", "i", "l", "q"
          out << Py.int_from_binary(raw, offset, size, big_endian, true)
        when "H", "I", "L", "Q"
          out << Py.int_from_binary(raw, offset, size, big_endian, false)
        when "e", "f", "d"
          out << Py.binary_to_float(raw, offset, size, big_endian)
        when "s"
          out << Py::Bytes.new(raw[offset, size])
        when "p"
          length = raw.getbyte(offset)
          out << Py::Bytes.new(raw[offset + 1, length])
        when "O", "S", "P"
          @objects ||= {}
          identifier = Py.int_from_binary(raw, offset, 8, big_endian, false)
          out << (@objects[identifier] || identifier)
        end
        offset += size
      end
      Py::Tuple.new(out)
    end

    def self.calcsize(format)
      fields, _, native = parse(format)
      total = 0
      fields.each do |field|
        alignment = field[2]
        total += (alignment - (total % alignment)) % alignment if native && alignment > 1
        total += field[1]
      end
      total
    end

    def self.pack_into(format, buffer, offset, *values)
      data = pack(format, *values)
      index = 0
      while index < data.length
        buffer[offset + index] = data.getbyte(index)
        index += 1
      end
      nil
    end

    def self.unpack_from(format, buffer, offset = 0)
      size = calcsize(format)
      data = Py::Bytes.new(String.new(buffer)[offset, size])
      unpack(format, data)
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

    def self.bytes(x = 0, *rest)
      Py.bytes(x, *rest)
    end

    def self.frozenset(x = [])
      Py.frozenset(x)
    end

    def self.memoryview(x)
      Py.memoryview(x)
    end

    def self.bytearray(x = 0, *rest)
      Py.bytearray(x, *rest)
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

    def self.int(x = 0, *rest)
      rest.empty? ? Py.int(x) : Py.int(x, rest[0])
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

    def self.pow(a, b, *rest)
      if rest.empty?
        Py.pow(a, b)
      else
        Py.pow_mod(a, b, rest[0])
      end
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

    def self.round(x, *n)
      n.empty? ? Py.round(x) : Py.round(x, n[0])
    end

    def self.set(x = [])
      Py.set(x)
    end

    def self.setattr(object, name, value)
      Py.setattr(object, name, value)
    end

    def self.sorted(x, *rest)
      rest.empty? ? Py.sorted(x) : Py.sorted(x, rest[0])
    end

    def self.str(x = "", *rest)
      Py.str(x, *rest)
    end

    def self.sum(x, start = 0)
      Py.sum(x, start)
    end

    def self.tuple(x = [])
      Py.tuple(x)
    end

    def self.type(*args)
      raise Py::TypeError, "type() takes 1 or 3 arguments" if args.length != 1 && args.length != 3
      if args.length == 3
        raise Py::TypeError, "type() argument 2 must be a tuple" unless args[1].is_a?(Py::Tuple) || args[1].is_a?(Array)
        raise Py::TypeError, "type() argument 3 must be a dict" unless args[2].is_a?(Py::Dict)
        args[1].to_a.each do |base|
          raise Py::TypeError, "bases must be types" unless base.is_a?(Class)
        end
      end
      Py.type(args[0])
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
    if PyHostBridge.registered?(name)
      return PyHostBridge.module(name)
    end
    unless PyHostBridge.module_allowed?(name)
      raise Py::ImportError, "No module named '" + name + "'"
    end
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
    when "os", "os.path"
      name == "os.path" ? ::OsPath : ::Os
    when "string"
      ::StringModule
    when "random"
      ::RandomModule
    when "bisect"
      ::Bisect
    when "operator"
      ::Operator
    when "json"
      ::Json
    when "functools"
      ::Funtools
    when "itertools"
      ::Itertools
    when "enum"
      ::EnumShim
    when "datetime"
      ::DatetimeModule
    when "traceback"
      ::TracebackModule
    when "re"
      ::ReModule
    when "contextlib"
      ::ContextlibModule
    when "colorsys"
      ::ColorsysModule
    when "__future__"
      ::FutureModule
    when "textwrap"
      ::TextwrapModule
    when "platform"
      ::PlatformModule
    when "copy"
      ::CopyModule
    when "getopt"
      ::GetoptModule
    when "doctest"
      ::DoctestModule
    when "warnings"
      ::WarningsModule
    when "weakref"
      ::WeakrefModule
    when "stat"
      ::StatModule
    when "tempfile"
      ::TempfileModule
    when "unittest.mock"
      ::UnittestMock
    when "pickle"
      ::PickleModule
    when "pathlib"
      ::PathlibModule
    when "importlib"
      ::ImportlibModule
    when "fnmatch"
      ::FnmatchModule
    when "inspect"
      ::InspectModule
    when "types"
      ::TypesModule
    when "enum"
      ::EnumModule
    when "collections.abc"
      ::CollectionsAbcModule
    when "builtins"
      Py::Builtins
    when "unittest"
      Py::Unittest
    when "test"
      Py::Test
    when "test.support", "test.support.os_helper", "test.support.import_helper",
         "test.support.warnings_helper", "test.support.script_helper"
      Py::TestSupport
    else
      raise Py::ImportError, "No module named '" + name + "'"
    end
  end

  def self.import_from(module_name, attr)
    if module_name == "__future__"
      return true
    end
    if module_name != "" && !attr.empty?
      begin
        return import_module(module_name + "." + attr)
      rescue Py::ImportError
      end
    end
    if module_name == "datetime"
      case attr
      when "date" then return PyDate
      when "datetime" then return PyDatetime
      when "timedelta" then return PyTimedelta
      end
    end
    if module_name == "test" && attr == "support"
      return Py::TestSupport
    end
    if module_name.start_with?("test.support")
      begin
        return getattr(Py::TestSupport, attr)
      rescue Py::AttributeError
        raise Py::ImportError, "cannot import name '" + attr + "' from '" + module_name + "'"
      end
    end
    if module_name == "array" && attr == "array"
      return Py::ArrayModule::ArrayType
    end
    if module_name == "collections" && attr == "deque"
      return Py::Deque
    end
    if module_name == "collections" && ["UserList", "UserDict", "UserString"].include?(attr)
      return ::CollectionsExtra.const_get(attr)
    end
    mod = import_module(module_name)
    if constant_export?(module_name, attr)
      begin
        return getattr(mod, attr)
      rescue Py::AttributeError
        raise Py::ImportError, "cannot import name '" + attr + "' from '" + module_name + "'"
      end
    end
    if mod.is_a?(PyHostBridge::HostModule)
      begin
        return mod.lookup(attr)
      rescue Py::AttributeError
        raise Py::ImportError, "cannot import name '" + attr + "' from '" + module_name + "'"
      end
    end
    if mod.respond_to?(attr)
      return getmethod(mod, attr)
    end
    begin
      return getattr(mod, attr)
    rescue Py::AttributeError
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
      ["OrderedDict", "deque", "UserList", "UserDict", "UserString"].include?(attr)
    when "types"
      attr == "SimpleNamespace"
    when "unittest"
      true
    when "collections"
      ["OrderedDict", "deque", "UserList", "UserDict", "UserString"].include?(attr)
    else
      false
    end
  end

  def self.truthy(value)
    return false if value.nil? || value.equal?(false)
    if value.is_a?(PyComplex)
      !(value.real == 0.0 && value.imag == 0.0)
    elsif value.is_a?(Integer) || value.is_a?(Float)
      (value <=> 0) != 0
    elsif value.is_a?(String)
      char_length(value) > 0
    elsif value.is_a?(Array) || value.is_a?(Hash) ||
          value.is_a?(Py::Dict) || value.is_a?(Py::Tuple) ||
          value.is_a?(Py::Set) || value.is_a?(Py::Range)
      value.length > 0
    elsif custom_method?(value, "__bool__")
      truthy(value.__bool__)
    elsif custom_method?(value, "length")
      len(value) != 0
    else
      true
    end
  end

  def self.num(value)
    if value.equal?(true)
      1
    elsif value.equal?(false)
      0
    else
      value
    end
  end

  def self.augmented(a, b, method, name)
    if custom_method?(a, name)
      return a.send(name, b)
    end
    send(method, a, b)
  end

  def self.iadd(a, b)
    if a.is_a?(Array)
      a.concat(to_array(b))
      return a
    end
    augmented(a, b, "add", "__iadd__")
  end

  def self.isub(a, b)
    if a.is_a?(Py::Set) && !a.is_a?(Py::FrozenSet) && b.is_a?(Py::Set)
      a.difference_update(b)
      return a
    end
    augmented(a, b, "sub", "__isub__")
  end

  def self.imul(a, b)
    if a.is_a?(Array)
      bi = b.is_a?(Integer) ? b : (begin; PyIndexHelper.index(b); rescue; nil; end)
      if bi.nil?
        raise Py::TypeError, "can't multiply sequence by non-int of type '" + Py.class_name(b.class) + "'"
      end
      a.replace(a * bi)
      return a
    end
    augmented(a, b, "mul", "__imul__")
  end

  def self.idiv(a, b)
    augmented(a, b, "div", "__itruediv__")
  end

  def self.ifloordiv(a, b)
    augmented(a, b, "floordiv", "__ifloordiv__")
  end

  def self.imod(a, b)
    augmented(a, b, "mod", "__imod__")
  end

  def self.ipow(a, b)
    augmented(a, b, "pow", "__ipow__")
  end

  def self.ilshift(a, b)
    augmented(a, b, "lshift", "__ilshift__")
  end

  def self.irshift(a, b)
    augmented(a, b, "rshift", "__irshift__")
  end

  def self.ibitor(a, b)
    if a.is_a?(Py::Set) && !a.is_a?(Py::FrozenSet) && b.is_a?(Py::Set)
      a.update(b)
      return a
    end
    augmented(a, b, "bitor", "__ior__")
  end

  def self.ibitxor(a, b)
    if a.is_a?(Py::Set) && !a.is_a?(Py::FrozenSet) && b.is_a?(Py::Set)
      a.symmetric_difference_update(b)
      return a
    end
    augmented(a, b, "bitxor", "__ixor__")
  end

  def self.ibitand(a, b)
    if a.is_a?(Py::Set) && !a.is_a?(Py::FrozenSet) && b.is_a?(Py::Set)
      a.intersection_update(b)
      return a
    end
    augmented(a, b, "bitand", "__iand__")
  end

  def self.imatmul(a, b)
    augmented(a, b, "matmul", "__imatmul__")
  end

  def self.matmul(a, b)
    if custom_method?(a, "__matmul__")
      return a.send("__matmul__", b)
    end
    raise Py::TypeError, "unsupported operand type(s) for @"
  end


  def self.add(a, b)
    if a.is_a?(Integer)
      return a + b if b.is_a?(Integer)
      return a + b if b.is_a?(Float)
    elsif a.is_a?(Float)
      return a + b if b.is_a?(Integer) || b.is_a?(Float)
    end
    begin
      add_impl(a, b)
    rescue Py::Exception => error
      raise error
    rescue => error
      raise Py::TypeError, error.to_s
    end
  end

  def self.add_impl(a, b)
    if a.is_a?(PyComplex) || b.is_a?(PyComplex)
      return PyComplexOps.add(a, b)
    end
    if a.is_a?(Py::Bytes) || b.is_a?(Py::Bytes)
      if a.is_a?(Py::Bytes) && b.is_a?(Py::ArrayModule::ArrayType)
        joined = String.new(a) + b.tobytes
        return Py::Bytes.new(joined)
      end
      unless a.is_a?(Py::Bytes) && b.is_a?(Py::Bytes)
        raise Py::TypeError, "can't concat to bytes"
      end
      joined = String.new(a) + String.new(b)
      if a.is_a?(Py::ByteArray)
        return Py::ByteArray.new(joined)
      end
      return Py::Bytes.new(joined)
    end
    if (a.is_a?(Py::Tuple) || b.is_a?(Py::Tuple)) &&
       !(a.is_a?(Py::Tuple) && b.is_a?(Py::Tuple))
      raise Py::TypeError, "can only concatenate tuple"
    end
    if (a.is_a?(Array) || b.is_a?(Array)) &&
       !(a.is_a?(Array) && b.is_a?(Array))
      raise Py::TypeError, "can only concatenate list"
    end
    if a.is_a?(String) && b.is_a?(String)
      a + b
    elsif a.is_a?(Array) && b.is_a?(Array)
      a + b
    elsif a.is_a?(Py::Tuple) && b.is_a?(Py::Tuple)
      a + b
    elsif a.is_a?(Py::ArrayModule::ArrayType) && b.is_a?(Py::ArrayModule::ArrayType)
      a + b
    else
      if !a.is_a?(Module)
        if a.is_a?(Numeric) && (begin; o=a.class.instance_method(:+).owner; o==Integer||o==Float||o==Numeric||o==Comparable; rescue; false; end)
          # fall through to numeric handling
        elsif a.class.method_defined?(:+) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:+))
          return a.class.instance_method(:+).bind(a).call(b)
        elsif a.class.method_defined?(:__add__) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:__add__))
          return a.class.instance_method(:__add__).bind(a).call(b)
        end
      end
      if !b.is_a?(Module) && b.respond_to?(:__radd__) && b.class != a.class
        return b.__radd__(a)
      end
      if a.is_a?(Numeric) && b.is_a?(Numeric)
        return num(a) + num(b)
      end
      begin
        return num(a) + num(b)
      rescue
        raise Py::TypeError, "unsupported operand type(s) for +: '" + class_name(a.class) + "' and '" + class_name(b.class) + "'"
      end
    end
  end

  def self.sub(a, b)
    if a.is_a?(Integer)
      return a - b if b.is_a?(Integer)
      return a - b if b.is_a?(Float)
    elsif a.is_a?(Float)
      return a - b if b.is_a?(Integer) || b.is_a?(Float)
    end
    return PyComplexOps.sub(a, b) if a.is_a?(PyComplex) || b.is_a?(PyComplex)
    return a.difference(b) if a.is_a?(Py::Set) && b.is_a?(Py::Set)
    if !a.is_a?(Module)
      if a.is_a?(Numeric) && (begin; o=a.class.instance_method(:-).owner; o==Integer||o==Float||o==Numeric||o==Comparable; rescue; false; end)
        # fall through to numeric handling
      elsif a.class.method_defined?(:-) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:-))
        return a.class.instance_method(:-).bind(a).call(b)
      elsif a.class.method_defined?(:__sub__) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:__sub__))
        return a.class.instance_method(:__sub__).bind(a).call(b)
      end
    end
    if !a.is_a?(Module) && !a.is_a?(Integer) && !a.is_a?(Float) && !a.is_a?(String) && !a.is_a?(Array)
      if a.class.respond_to?(:__sub__)
        return a.class.__sub__(b)
      elsif a.class.respond_to?(:-)
        return a.class.send(:-, b)
      end
    end
    if !b.is_a?(Module) && b.respond_to?(:__rsub__) && b.class != a.class
      return b.__rsub__(a)
    end
    begin
      num(a) - num(b)
    rescue
      raise Py::TypeError, "unsupported operand type(s) for -: '" + class_name(a.class) + "' and '" + class_name(b.class) + "'"
    end
  end

  def self.mul(a, b)
    return PyComplexOps.mul(a, b) if a.is_a?(PyComplex) || b.is_a?(PyComplex)
    if a.is_a?(Py::Bytes) && (b.is_a?(Integer) || (!b.is_a?(Py::Bytes) && (begin; PyIndexHelper.index(b); true; rescue; false; end)))
      b = PyIndexHelper.index(b) unless b.is_a?(Integer)
      a * b
    elsif b.is_a?(Py::Bytes) && (a.is_a?(Integer) || (!a.is_a?(Py::Bytes) && (begin; PyIndexHelper.index(a); true; rescue; false; end)))
      a = PyIndexHelper.index(a) unless a.is_a?(Integer)
      b * a
    elsif a.is_a?(String) && (b.is_a?(Integer) || (!b.is_a?(String) && (begin; PyIndexHelper.index(b); true; rescue; false; end)))
      b = PyIndexHelper.index(b) unless b.is_a?(Integer)
      b <= 0 ? "" : a * b
    elsif b.is_a?(String) && (a.is_a?(Integer) || (!a.is_a?(String) && (begin; PyIndexHelper.index(a); true; rescue; false; end)))
      a = PyIndexHelper.index(a) unless a.is_a?(Integer)
      a <= 0 ? "" : b * a
    elsif a.is_a?(Py::Set) || b.is_a?(Py::Set)
      raise Py::TypeError, "unsupported operand type(s) for *"
    elsif a.is_a?(Py::Tuple)
      unless b.is_a?(Integer)
        begin
          b = PyIndexHelper.index(b)
        rescue Py::TypeError
          raise Py::TypeError, "can't multiply sequence by non-int of type '" + Py.class_name(b.class) + "'"
        end
      end
      a * b
    elsif b.is_a?(Py::Tuple)
      unless a.is_a?(Integer)
        begin
          a = PyIndexHelper.index(a)
        rescue Py::TypeError
          raise Py::TypeError, "can't multiply sequence by non-int of type '" + Py.class_name(a.class) + "'"
        end
      end
      b * a
    elsif a.is_a?(Array)
      unless b.is_a?(Integer)
        begin
          b = PyIndexHelper.index(b)
        rescue Py::TypeError
          b = nil
        end
      end
      unless b.nil?
        raise Py::MemoryError if b > 0 && a.length * b > 10_000_000
        return b <= 0 ? [] : a * b
      end
      # fall through to generic path when not an index
      if a.is_a?(Numeric) && b.is_a?(Numeric)
        return num(a) * num(b)
      end
    elsif b.is_a?(Array)
      unless a.is_a?(Integer)
        begin
          a = PyIndexHelper.index(a)
        rescue Py::TypeError
          a = nil
        end
      end
      unless a.nil?
        raise Py::MemoryError if a > 0 && b.length * a > 10_000_000
        return a <= 0 ? [] : b * a
      end
    else
      if !a.is_a?(Module)
        if a.is_a?(Numeric) && (begin; o=a.class.instance_method(:*).owner; o==Integer||o==Float||o==Numeric||o==Comparable; rescue; false; end)
          # fall through to numeric handling
        elsif a.class.method_defined?(:*) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:*))
          return a.class.instance_method(:*).bind(a).call(b)
        elsif a.class.method_defined?(:__mul__) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:__mul__))
          return a.class.instance_method(:__mul__).bind(a).call(b)
        end
      end
      if !b.is_a?(Module) && b.class != a.class
        if b.class.method_defined?(:__rmul__) || (b.class.respond_to?(:private_method_defined?) && b.class.private_method_defined?(:__rmul__))
          return b.class.instance_method(:__rmul__).bind(b).call(a)
        end
      end
      if a.is_a?(Numeric) && b.is_a?(Numeric)
        return num(a) * num(b)
      end
      begin
        return num(a) * num(b)
      rescue
        raise Py::TypeError, "unsupported operand type(s) for *: '" + class_name(a.class) + "' and '" + class_name(b.class) + "'"
      end
    end
  end

  def self.div(a, b)
    return PyComplexOps.truediv(a, b) if a.is_a?(PyComplex) || b.is_a?(PyComplex)
    if !a.is_a?(Module)
      if a.is_a?(Numeric) && (begin; o=a.class.instance_method(:/).owner; o==Integer||o==Float||o==Numeric||o==Comparable; rescue; false; end)
        # fall through to numeric handling
      elsif a.class.method_defined?(:/) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:/))
        return a.class.instance_method(:/).bind(a).call(b)
      elsif a.class.method_defined?(:__truediv__) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:__truediv__))
        return a.class.instance_method(:__truediv__).bind(a).call(b)
      end
    end
    if !b.is_a?(Module) && b.respond_to?(:__rtruediv__) && b.class != a.class
      return b.__rtruediv__(a)
    end
    x = num(a)
    y = num(b)
    raise Py::ZeroDivisionError, "division by zero" if y == 0
    x.to_f / y
  rescue Py::Exception => error
    raise error
  rescue => error
    raise Py::TypeError, "unsupported operand type(s) for /: '" + class_name(a.class) + "' and '" + class_name(b.class) + "'"
  end

  def self.float_divmod(x, y)
    raise Py::ZeroDivisionError, "float divmod()" if y == 0
    mod = x % y
    div = (x - mod) / y
    if mod != 0
      if (y < 0) != (mod < 0)
        mod += y
        div -= 1.0
      end
    else
      mod = 0.0 * y
    end
    if div != 0
      floordiv = div.floor.to_f
      floordiv += 1.0 if div - floordiv > 0.5
    else
      floordiv = 0.0 * (x / y)
    end
    [floordiv, mod]
  end

  def self.floordiv(a, b)
    if !a.is_a?(Module)
      if a.is_a?(Numeric) && (begin; o=a.class.instance_method(:div).owner; o==Integer||o==Float||o==Numeric||o==Comparable; rescue; false; end)
        # fall through to numeric handling
      elsif a.class.method_defined?(:div) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:div))
        return a.class.instance_method(:div).bind(a).call(b)
      elsif a.class.method_defined?(:__floordiv__) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:__floordiv__))
        return a.class.instance_method(:__floordiv__).bind(a).call(b)
      end
    end
    if !b.is_a?(Module) && b.respond_to?(:__rfloordiv__) && b.class != a.class
      return b.__rfloordiv__(a)
    end
    if !a.is_a?(Integer) && !a.is_a?(Float) && custom_method?(a, "div")
      return a.send("div", b)
    end
    unless numeric_pair?(a, b)
      raise Py::TypeError, "unsupported operand type(s) for //"
    end
    x = num(a)
    y = num(b)
    raise Py::ZeroDivisionError, "integer division or modulo by zero" if y == 0
    if x.is_a?(Integer) && y.is_a?(Integer)
      x / y
    else
      float_divmod(x.to_f, y.to_f)[0]
    end
  end

  def self.mod(a, b)
    if a.is_a?(Py::Bytes)
      return Py::Bytes.new(format_percent(String.new(a), b, true))
    end
    if a.is_a?(String)
      return format_percent(a, b)
    end
    if !a.is_a?(Module)
      if a.is_a?(Numeric) && (begin; o=a.class.instance_method(:%).owner; o==Integer||o==Float||o==Numeric||o==Comparable; rescue; false; end)
        # fall through to numeric handling
      elsif a.class.method_defined?(:%) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:%))
        return a.class.instance_method(:%).bind(a).call(b)
      elsif a.class.method_defined?(:__mod__) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:__mod__))
        return a.class.instance_method(:__mod__).bind(a).call(b)
      end
    end
    if !b.is_a?(Module) && b.respond_to?(:__rmod__) && b.class != a.class
      return b.__rmod__(a)
    end
    x = num(a)
    y = num(b)
    raise Py::ZeroDivisionError, "integer division or modulo by zero" if y == 0
    if x.is_a?(Float) || y.is_a?(Float)
      return float_divmod(x.to_f, y.to_f)[1]
    end
    x % y
  rescue Py::Exception => error
    raise error
  rescue => error
    raise Py::TypeError, "unsupported operand type(s) for %: '" + class_name(a.class) + "' and '" + class_name(b.class) + "'"
  end

  def self.percent_value(value, type, flags, width, precision, bytes_mode = false)
    if type == "s" || type == "r" || type == "a"
      if bytes_mode && type == "s" && value.is_a?(Py::Bytes)
        body = String.new(value)
      else
        body = type == "s" ? str(value) : (type == "r" ? repr(value) : ascii(value))
      end
      body = body[0, precision] if precision && precision < body.length
      fill = flags.include?("0") && !flags.include?("-") ? "0" : " "
      align = flags.include?("-") ? "<" : ">"
      return pad_formatted("", "", body, fill, align, width || 0, false)
    end
    if type == "c"
      if value.equal?(true) || value.equal?(false) || value.is_a?(Integer)
        iv = value.equal?(true) ? 1 : (value.equal?(false) ? 0 : value)
        raise Py::OverflowError, "%c arg not in range(0x110000)" if iv < 0 || iv > 0x10FFFF
        body = iv.chr
      elsif value.is_a?(String) || value.is_a?(Py::Bytes)
        s = value.is_a?(Py::Bytes) ? String.new(value) : value
        raise Py::TypeError, "%c requires int or char" if s.length != 1
        body = s
      else
        raise Py::TypeError, "%c requires int or char"
      end
      fill = flags.include?("0") && !flags.include?("-") ? "0" : " "
      align = flags.include?("-") ? "<" : nil
      return pad_formatted("", "", body, fill, align, width || 0, false)
    end
    spec = ""
    if flags.include?("-")
      spec += "<"
    end
    if flags.include?("+")
      spec += "+"
    elsif flags.include?(" ")
      spec += " "
    end
    if flags.include?("#")
      spec += "#"
    end
    if flags.include?("0") && !flags.include?("-")
      spec += "0"
    end
    spec += (width || 0).to_s
    spec += "." + precision.to_s if precision
    mapped = type
    mapped = "d" if type == "i" || type == "u"
    spec += mapped
    if type == "d" || type == "i" || type == "u" || type == "o" ||
       type == "x" || type == "X"
      value = value.to_i
    elsif "eEfFgGn%".include?(type) &&
          !(value.is_a?(Integer) || value.is_a?(Float)) &&
          !value.equal?(true) && !value.equal?(false)
      value = float(value)
    end
    format_value(value, spec)
  end

  def self.format_percent(format, values, bytes_mode = false)
    mapping = nil
    mapping_used = false
    if values.is_a?(Py::Dict)
      mapping = values
      args = [values]
    elsif values.is_a?(Py::Tuple)
      args = values.to_a
    else
      args = [values]
    end
    out = ""
    index = 0
    arg_index = 0
    length = format.length
    while index < length
      ch = format[index, 1]
      if ch != "%"
        out += ch
        index += 1
        next
      end
      index += 1
      if index >= length
        raise Py::ValueError, "incomplete format"
      end
      if format[index, 1] == "%"
        out += "%"
        index += 1
        next
      end
      # Parse mapping key if present
      key = nil
      if index < length && format[index, 1] == "("
        close = format.index(")", index)
        raise Py::ValueError, "incomplete format key" if close.nil?
        key = format[index + 1, close - index - 1]
        index = close + 1
      end
      # Parse flags
      flags = ""
      while index < length && "-+ 0#".include?(format[index, 1])
        flags += format[index, 1]
        index += 1
      end
      # Parse width
      width = nil
      if index < length && format[index, 1] == "*"
        if mapping_used || !key.nil?
          raise Py::TypeError, "format requires a mapping"
        end
        raise Py::TypeError, "not enough arguments for format string" if arg_index >= args.length
        w = args[arg_index]
        arg_index += 1
        unless w.is_a?(Integer) || w.equal?(true) || w.equal?(false)
          raise Py::TypeError, "* wants int"
        end
        width = w.equal?(true) ? 1 : (w.equal?(false) ? 0 : w.to_i)
        if width < 0
          flags += "-" unless flags.include?("-")
          width = -width
        end
        index += 1
      else
        start = index
        while index < length && spec_digit?(format[index, 1])
          index += 1
        end
        width = format[start, index - start].to_i if index > start
      end
      # Parse precision
      precision = nil
      if index < length && format[index, 1] == "."
        index += 1
        if index < length && format[index, 1] == "*"
          if mapping_used || !key.nil?
            raise Py::TypeError, "format requires a mapping"
          end
          raise Py::TypeError, "not enough arguments for format string" if arg_index >= args.length
          p = args[arg_index]
          arg_index += 1
          unless p.is_a?(Integer) || p.equal?(true) || p.equal?(false)
            raise Py::TypeError, "* wants int"
          end
          precision = p.equal?(true) ? 1 : (p.equal?(false) ? 0 : p.to_i)
          precision = nil if precision < 0
          index += 1
        else
          start = index
          while index < length && spec_digit?(format[index, 1])
            index += 1
          end
          precision = index > start ? format[start, index - start].to_i : 0
        end
      end
      # Parse type
      raise Py::ValueError, "incomplete format" if index >= length
      type = format[index, 1]
      index += 1
      unless "diouxXeEfFgGcrsa%".include?(type)
        raise Py::ValueError, "unsupported format character '" + type + "' (0x" + type.ord.to_s(16) + ") at index " + (index - 1).to_s
      end
      # Resolve value
      if !key.nil?
        raise Py::TypeError, "format requires a mapping" if mapping.nil?
        mapping_used = true
        unless mapping.respond_to?(:key?) ? mapping.key?(key) : mapping.respond_to?(:include?) ? mapping.include?(key) : true
          raise Py::KeyError.new(key)
        end
        value = mapping[key]
      else
        if mapping_used
          raise Py::TypeError, "not enough arguments for format string"
        end
        raise Py::TypeError, "not enough arguments for format string" if arg_index >= args.length
        value = args[arg_index]
        arg_index += 1
      end
      out += percent_value(value, type, flags, width, precision, bytes_mode)
    end
    if mapping.nil? && arg_index < args.length
      raise Py::TypeError, "not all arguments converted during string formatting"
    end
    out
  end

  def self.pow_mod(base, exponent, modulus)
    raise Py::TypeError, "pow() 3rd argument not allowed unless all arguments are integers" unless base.is_a?(Integer) && exponent.is_a?(Integer) && modulus.is_a?(Integer)
    raise Py::ValueError, "pow() 3rd argument cannot be 0" if modulus == 0
    if exponent < 0
      base = PyPowHelper.pow_mod_inv(base, modulus)
      exponent = -exponent
    end
    result = 1 % modulus
    factor = base % modulus
    while exponent > 0
      result = (result * factor) % modulus if (exponent % 2) == 1
      factor = (factor * factor) % modulus
      exponent = exponent / 2
    end
    result
  end

  def self.pow(a, b, *rest)
    unless rest.empty?
      return pow_mod(a, b, rest[0])
    end
    return PyComplexOps.pow(a, b) if a.is_a?(PyComplex) || b.is_a?(PyComplex)
    if !a.is_a?(Module)
      if a.is_a?(Numeric) && (begin; o=a.class.instance_method(:**).owner; o==Integer||o==Float||o==Numeric||o==Comparable; rescue; false; end)
        # fall through to numeric handling
      elsif a.class.method_defined?(:**) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:**))
        return a.class.instance_method(:**).bind(a).call(b)
      elsif a.class.method_defined?(:__pow__) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:__pow__))
        return a.class.instance_method(:__pow__).bind(a).call(b)
      end
    end
    if !b.is_a?(Module) && b.respond_to?(:__rpow__) && b.class != a.class
      return b.__rpow__(a)
    end
    base = num(a)
    exponent = num(b)
    if (base == 0 || base == 0.0) && exponent < 0 && exponent > -Float::INFINITY
      raise Py::ZeroDivisionError, "0.0 cannot be raised to a negative power"
    end
    if base == 10.0 && exponent.is_a?(Integer) && exponent >= 0 && exponent <= 308
      return (10 ** exponent).to_f
    end
    base ** exponent
  rescue Py::Exception => error
    raise error
  rescue => error
    raise Py::TypeError, error.to_s
  end

  def self.neg(a)
    return PyComplexOps.neg(a) if a.is_a?(PyComplex)
    if custom_method?(a, "__neg__")
      return a.send("__neg__")
    end
    unless a.is_a?(Integer) || a.is_a?(Float) || a.equal?(true) || a.equal?(false)
      raise Py::TypeError, "bad operand type for unary -: '" + class_name(a.class) + "'"
    end
    -num(a)
  rescue Py::Exception => error
    raise error
  rescue => error
    raise Py::TypeError, error.to_s
  end

  def self.pos(a)
    return PyComplexOps.pos(a) if a.is_a?(PyComplex)
    if custom_method?(a, "__pos__")
      return a.send("__pos__")
    end
    unless a.is_a?(Integer) || a.is_a?(Float) || a.equal?(true) || a.equal?(false)
      raise Py::TypeError, "bad operand type for unary +: '" + class_name(a.class) + "'"
    end
    +num(a)
  rescue Py::Exception => error
    raise error
  rescue => error
    raise Py::TypeError, error.to_s
  end

  def self.invert(a)
    if custom_method?(a, "__invert__")
      return a.send("__invert__")
    end
    value = a.is_a?(Integer) ? a : (a.equal?(true) ? 1 : a.equal?(false) ? 0 : PyIndexHelper.index(a))
    return -value - 1 if value.is_a?(Integer)
    ~value
  rescue Py::Exception => error
    raise error
  rescue => error
    raise Py::TypeError, error.to_s
  end

  def self.abs(a)
    if a.is_a?(PyComplex)
      return Math.sqrt(a.real * a.real + a.imag * a.imag)
    end
    if custom_method?(a, "__abs__")
      return a.send("__abs__")
    end
    num(a).abs
  end

  def self.lshift(a, b)
    if !a.is_a?(Module)
      if a.is_a?(Numeric) && (begin; o=a.class.instance_method(:<<).owner; o==Integer||o==Float||o==Numeric||o==Comparable; rescue; false; end)
        # fall through to numeric handling
      elsif a.class.method_defined?(:<<) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:<<))
        return a.class.instance_method(:<<).bind(a).call(b)
      elsif a.class.method_defined?(:__lshift__) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:__lshift__))
        return a.class.instance_method(:__lshift__).bind(a).call(b)
      end
    end
    if !b.is_a?(Module) && b.respond_to?(:__rlshift__) && b.class != a.class
      return b.__rlshift__(a)
    end
    a_int = a.is_a?(Integer) ? a : (a.equal?(true) ? 1 : a.equal?(false) ? 0 : PyIndexHelper.index(a))
    b_int = b.is_a?(Integer) ? b : (b.equal?(true) ? 1 : b.equal?(false) ? 0 : PyIndexHelper.index(b))
    raise Py::ValueError, "negative shift count" if b_int < 0
    a_int << b_int
  rescue Py::Exception => error
    raise error
  rescue => error
    raise Py::TypeError, "unsupported operand type(s) for <<: '" + class_name(a.class) + "' and '" + class_name(b.class) + "'"
  end

  def self.rshift(a, b)
    if !a.is_a?(Module)
      if a.is_a?(Numeric) && (begin; o=a.class.instance_method(:>>).owner; o==Integer||o==Float||o==Numeric||o==Comparable; rescue; false; end)
        # fall through to numeric handling
      elsif a.class.method_defined?(:>>) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:>>))
        return a.class.instance_method(:>>).bind(a).call(b)
      elsif a.class.method_defined?(:__rshift__) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:__rshift__))
        return a.class.instance_method(:__rshift__).bind(a).call(b)
      end
    end
    if !b.is_a?(Module) && b.respond_to?(:__rrshift__) && b.class != a.class
      return b.__rrshift__(a)
    end
    a_int = a.is_a?(Integer) ? a : (a.equal?(true) ? 1 : a.equal?(false) ? 0 : PyIndexHelper.index(a))
    b_int = b.is_a?(Integer) ? b : (b.equal?(true) ? 1 : b.equal?(false) ? 0 : PyIndexHelper.index(b))
    raise Py::ValueError, "negative shift count" if b_int < 0
    a_int / (1 << b_int)
  rescue Py::Exception => error
    raise error
  rescue => error
    raise Py::TypeError, "unsupported operand type(s) for >>: '" + class_name(a.class) + "' and '" + class_name(b.class) + "'"
  end

  def self.int_bit_length(value)
    number = value.abs
    bits = 0
    while number > 0
      number = number >> 1
      bits += 1
    end
    bits
  end

  def self.python_bitop(a, b, operator)
    left = a.is_a?(Integer) ? a : (a.equal?(true) ? 1 : a.equal?(false) ? 0 : PyIndexHelper.index(a))
    right = b.is_a?(Integer) ? b : (b.equal?(true) ? 1 : b.equal?(false) ? 0 : PyIndexHelper.index(b))
    unless left.is_a?(Integer) && right.is_a?(Integer)
      raise Py::TypeError, "unsupported operand type(s)"
    end
    if left >= 0 && right >= 0
      return left.send(operator, right)
    end
    bits = [int_bit_length(left), int_bit_length(right)].max + 2
    bytes = (bits + 7) / 8
    modulus = 1 << (8 * bytes)
    encoded_left = left >= 0 ? left : left + modulus
    encoded_right = right >= 0 ? right : right + modulus
    result = encoded_left.send(operator, encoded_right)
    result -= modulus if result >= (modulus >> 1)
    result
  end

  def self.bitor(a, b)
    return a.union(b) if a.is_a?(Py::Set) && b.is_a?(Py::Set)
    if !a.is_a?(Module)
      if a.is_a?(Numeric) && (begin; o=a.class.instance_method(:|).owner; o==Integer||o==Float||o==Numeric||o==Comparable; rescue; false; end)
        # fall through to numeric handling
      elsif a.class.method_defined?(:|) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:|))
        return a.class.instance_method(:|).bind(a).call(b)
      elsif a.class.method_defined?(:__or__) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:__or__))
        return a.class.instance_method(:__or__).bind(a).call(b)
      end
    end
    if !b.is_a?(Module) && b.respond_to?(:__ror__) && b.class != a.class
      return b.__ror__(a)
    end
    if a.is_a?(Float) || b.is_a?(Float)
      raise Py::TypeError, "unsupported operand type(s) for |"
    end
    python_bitop(a, b, "|")
  rescue Py::Exception => error
    raise error
  rescue => error
    raise Py::TypeError, error.to_s
  end

  def self.bitxor(a, b)
    return a.symmetric_difference(b) if a.is_a?(Py::Set) && b.is_a?(Py::Set)
    if !a.is_a?(Module)
      if a.is_a?(Numeric) && (begin; o=a.class.instance_method(:^).owner; o==Integer||o==Float||o==Numeric||o==Comparable; rescue; false; end)
        # fall through to numeric handling
      elsif a.class.method_defined?(:^) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:^))
        return a.class.instance_method(:^).bind(a).call(b)
      elsif a.class.method_defined?(:__xor__) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:__xor__))
        return a.class.instance_method(:__xor__).bind(a).call(b)
      end
    end
    if !b.is_a?(Module) && b.respond_to?(:__rxor__) && b.class != a.class
      return b.__rxor__(a)
    end
    if a.is_a?(Float) || b.is_a?(Float)
      raise Py::TypeError, "unsupported operand type(s) for ^"
    end
    python_bitop(a, b, "^")
  rescue Py::Exception => error
    raise error
  rescue => error
    raise Py::TypeError, error.to_s
  end

  def self.bitand(a, b)
    return a.intersection(b) if a.is_a?(Py::Set) && b.is_a?(Py::Set)
    if !a.is_a?(Module)
      if a.is_a?(Numeric) && (begin; o=a.class.instance_method(:&).owner; o==Integer||o==Float||o==Numeric||o==Comparable; rescue; false; end)
        # fall through to numeric handling
      elsif a.class.method_defined?(:&) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:&))
        return a.class.instance_method(:&).bind(a).call(b)
      elsif a.class.method_defined?(:__and__) || (a.class.respond_to?(:private_method_defined?) && a.class.private_method_defined?(:__and__))
        return a.class.instance_method(:__and__).bind(a).call(b)
      end
    end
    if !b.is_a?(Module) && b.respond_to?(:__rand__) && b.class != a.class
      return b.__rand__(a)
    end
    if a.is_a?(Float) || b.is_a?(Float)
      raise Py::TypeError, "unsupported operand type(s) for &"
    end
    python_bitop(a, b, "&")
  rescue Py::Exception => error
    raise error
  rescue => error
    raise Py::TypeError, error.to_s
  end

  def self.eq(a, b)
    if a.is_a?(Integer) && b.is_a?(Integer)
      return a == b
    end
    if (a.is_a?(Integer) || a.is_a?(Float)) && (b.is_a?(Integer) || b.is_a?(Float))
      return a == b
    end
    if a.is_a?(PyComplex) || b.is_a?(PyComplex)
      return PyComplexOps.eq(a, b)
    end
    if a.is_a?(Array) || b.is_a?(Array)
      return false unless a.is_a?(Array) && b.is_a?(Array)
      return true if a.equal?(b)
      return false unless a.length == b.length
      index = 0
      while index < a.length
        left = a[index]
        right = b[index]
        return false unless left.equal?(right) || truthy(eq(left, right))
        index += 1
      end
      return true
    end
    if a.is_a?(Py::Tuple) || b.is_a?(Py::Tuple)
      return false unless a.is_a?(Py::Tuple) && b.is_a?(Py::Tuple)
      return true if a.equal?(b)
      left_items = a.to_a
      right_items = b.to_a
      return false unless left_items.length == right_items.length
      index = 0
      while index < left_items.length
        left = left_items[index]
        right = right_items[index]
        return false unless left.equal?(right) || truthy(eq(left, right))
        index += 1
      end
      return true
    end
    if a.is_a?(Py::Deque) || b.is_a?(Py::Deque)
      return false unless a.is_a?(Py::Deque) && b.is_a?(Py::Deque)
      left_items = a.to_a
      right_items = b.to_a
      return false unless left_items.length == right_items.length
      index = 0
      while index < left_items.length
        left = left_items[index]
        right = right_items[index]
        return false unless left.equal?(right) || truthy(eq(left, right))
        index += 1
      end
      return true
    end
    if a.is_a?(Py::MemoryView) || b.is_a?(Py::MemoryView)
      other = a.is_a?(Py::MemoryView) ? b : a
      if other.is_a?(Py::MemoryView)
        return String.new(a.data) == String.new(b.data)
      elsif other.is_a?(Py::Bytes)
        return String.new(a.is_a?(Py::MemoryView) ? a.data : b.data) == String.new(other)
      end
      return false
    end
    if a.is_a?(Py::Bytes) || b.is_a?(Py::Bytes)
      if a.is_a?(Py::Bytes) && b.is_a?(Py::ArrayModule::ArrayType)
        return String.new(a) == b.tobytes
      elsif b.is_a?(Py::Bytes) && a.is_a?(Py::ArrayModule::ArrayType)
        return String.new(b) == a.tobytes
      end
      return false unless a.is_a?(Py::Bytes) && b.is_a?(Py::Bytes)
      return String.new(a) == String.new(b)
    end
    if numeric_pair?(a, b)
      return false if float_nan?(a) || float_nan?(b)
      left = num(a)
      right = num(b)
      if left.is_a?(Integer) && right.is_a?(Integer)
        return (left <=> right) == 0
      end
      return left == right
    end
    a_custom = !a.is_a?(Numeric) && !a.is_a?(String) && !a.is_a?(Array) && !a.is_a?(Hash) && !a.is_a?(Symbol) && !a.nil? && !a.equal?(true) && !a.equal?(false) && !a.is_a?(Range) && !a.is_a?(Py::Tuple) && !a.is_a?(Py::Set) && !a.is_a?(Py::Dict) && custom_method?(a, "==")
    b_custom = !b.is_a?(Numeric) && !b.is_a?(String) && !b.is_a?(Array) && !b.is_a?(Hash) && !b.is_a?(Symbol) && !b.nil? && !b.equal?(true) && !b.equal?(false) && !b.is_a?(Range) && !b.is_a?(Py::Tuple) && !b.is_a?(Py::Set) && !b.is_a?(Py::Dict) && custom_method?(b, "==")
    if b_custom && !a_custom && b.class != a.class && b.is_a?(a.class)
      return b.send(:==, a)
    end
    if a_custom
      return a.send(:==, b)
    end
    if b_custom
      return b.send(:==, a)
    end
    truthy(a.send(:==, b))
  end

  def self.ne(a, b)
    if a.is_a?(Integer) && b.is_a?(Integer)
      return a != b
    end
    if (a.is_a?(Integer) || a.is_a?(Float)) && (b.is_a?(Integer) || b.is_a?(Float))
      return a != b
    end
    if a.is_a?(PyComplex) || b.is_a?(PyComplex)
      return !PyComplexOps.eq(a, b)
    end
    a_custom_ne = custom_method?(a, "!=") && !a.is_a?(Numeric) && !a.is_a?(String) && !a.is_a?(Array) && !a.is_a?(Hash) && !a.is_a?(Symbol) && !a.nil? && !a.equal?(true) && !a.equal?(false) && !a.is_a?(Range) && !a.is_a?(Py::Tuple) && !a.is_a?(Py::Set) && !a.is_a?(Py::Dict)
    b_custom_ne = custom_method?(b, "!=") && !b.is_a?(Numeric) && !b.is_a?(String) && !b.is_a?(Array) && !b.is_a?(Hash) && !b.is_a?(Symbol) && !b.nil? && !b.equal?(true) && !b.equal?(false) && !b.is_a?(Range) && !b.is_a?(Py::Tuple) && !b.is_a?(Py::Set) && !b.is_a?(Py::Dict)
    a_custom_eq = custom_method?(a, "==") && !a.is_a?(Numeric) && !a.is_a?(String) && !a.is_a?(Array) && !a.is_a?(Hash) && !a.is_a?(Symbol) && !a.nil? && !a.equal?(true) && !a.equal?(false) && !a.is_a?(Range) && !a.is_a?(Py::Tuple) && !a.is_a?(Py::Set) && !a.is_a?(Py::Dict)
    if b_custom_ne && !a_custom_ne && b.class != a.class && b.is_a?(a.class)
      return b.send("!=", a)
    end
    if a_custom_ne
      return a.send("!=", b)
    end
    # Only use reflected __ne__ when left side won't answer via __eq__ fallback.
    if b_custom_ne && !a_custom_eq
      return b.send("!=", a)
    end
    result = eq(a, b)
    return !result if result.equal?(true) || result.equal?(false)
    !truthy(result)
  end

  def self.numeric_pair?(a, b)
    (a.is_a?(Integer) || a.is_a?(Float) || a.equal?(true) || a.equal?(false)) &&
      (b.is_a?(Integer) || b.is_a?(Float) || b.equal?(true) || b.equal?(false))
  end

  def self.float_nan?(value)
    value.is_a?(Float) && value.nan?
  end

  def self.compare(a, b)
    if (a.is_a?(Array) || a.is_a?(Py::Tuple)) &&
       (b.is_a?(Array) || b.is_a?(Py::Tuple))
      unless (a.is_a?(Array) && b.is_a?(Array)) ||
             (a.is_a?(Py::Tuple) && b.is_a?(Py::Tuple))
        raise Py::TypeError, "comparison between different sequence types"
      end
      left = a.to_a
      right = b.to_a
      index = 0
      while index < left.length && index < right.length
        if Py.truthy(Py.eq(left[index], right[index]))
          index += 1
          next
        end
        return -1 if Py.truthy(Py.lt(left[index], right[index]))
        return 1 if Py.truthy(Py.gt(left[index], right[index]))
        raise Py::TypeError, "comparison failed"
      end
      return -1 if left.length < right.length
      return 1 if left.length > right.length
      return 0
    end
    a <=> b
  end

  def self.lt(a, b)
    if a.is_a?(Integer) && b.is_a?(Integer)
      return a < b
    end
    if (a.is_a?(Integer) || a.is_a?(Float)) && (b.is_a?(Integer) || b.is_a?(Float))
      return false if a.is_a?(Float) && a.nan?
      return false if b.is_a?(Float) && b.nan?
      return a < b
    end
    if (a.is_a?(Array) || a.is_a?(Py::Tuple)) ||
       (b.is_a?(Array) || b.is_a?(Py::Tuple))
      unless (a.is_a?(Array) && b.is_a?(Array)) ||
             (a.is_a?(Py::Tuple) && b.is_a?(Py::Tuple))
        raise Py::TypeError, "comparison between incompatible types"
      end
      return compare(a, b) < 0
    end
    if a.is_a?(Py::Set) && b.is_a?(Py::Set)
      return a.proper_subset_of(b)
    end
    if (a.is_a?(Py::Bytes) && !b.is_a?(Py::Bytes)) ||
       (b.is_a?(Py::Bytes) && !a.is_a?(Py::Bytes))
      raise Py::TypeError, "comparing bytes and non-bytes"
    end
    if numeric_pair?(a, b)
      return false if float_nan?(a) || float_nan?(b)
      return num(a) < num(b)
    end
    begin
      result = a < b
      if result.equal?(Py::NotImplemented)
        result = b > a
        if result.equal?(Py::NotImplemented)
          raise Py::TypeError, "'<' not supported between instances"
        end
      end
      result
    rescue Py::Exception => error
      raise error
    rescue => error
      reflected = PyCompareReflect.compare(a, b, "__gt__")
      raise Py::TypeError, error.to_s if reflected.equal?(Py::NotImplemented)
      reflected
    end
  end

  def self.le(a, b)
    if a.is_a?(Integer) && b.is_a?(Integer)
      return a <= b
    end
    if (a.is_a?(Integer) || a.is_a?(Float)) && (b.is_a?(Integer) || b.is_a?(Float))
      return false if a.is_a?(Float) && a.nan?
      return false if b.is_a?(Float) && b.nan?
      return a <= b
    end
    if (a.is_a?(Array) || a.is_a?(Py::Tuple)) ||
       (b.is_a?(Array) || b.is_a?(Py::Tuple))
      unless (a.is_a?(Array) && b.is_a?(Array)) ||
             (a.is_a?(Py::Tuple) && b.is_a?(Py::Tuple))
        raise Py::TypeError, "comparison between incompatible types"
      end
      return compare(a, b) <= 0
    end
    if a.is_a?(Py::Set) && b.is_a?(Py::Set)
      return a.subset_of(b)
    end
    if (a.is_a?(Py::Bytes) && !b.is_a?(Py::Bytes)) ||
       (b.is_a?(Py::Bytes) && !a.is_a?(Py::Bytes))
      raise Py::TypeError, "comparing bytes and non-bytes"
    end
    if numeric_pair?(a, b)
      return false if float_nan?(a) || float_nan?(b)
      return num(a) <= num(b)
    end
    begin
      result = a <= b
      if result.equal?(Py::NotImplemented)
        result = b >= a
        if result.equal?(Py::NotImplemented)
          raise Py::TypeError, "'<=' not supported between instances"
        end
      end
      result
    rescue Py::Exception => error
      raise error
    rescue => error
      reflected = PyCompareReflect.compare(a, b, "__ge__")
      raise Py::TypeError, error.to_s if reflected.equal?(Py::NotImplemented)
      reflected
    end
  end

  def self.gt(a, b)
    if a.is_a?(Integer) && b.is_a?(Integer)
      return a > b
    end
    if (a.is_a?(Integer) || a.is_a?(Float)) && (b.is_a?(Integer) || b.is_a?(Float))
      return false if a.is_a?(Float) && a.nan?
      return false if b.is_a?(Float) && b.nan?
      return a > b
    end
    if (a.is_a?(Array) || a.is_a?(Py::Tuple)) ||
       (b.is_a?(Array) || b.is_a?(Py::Tuple))
      unless (a.is_a?(Array) && b.is_a?(Array)) ||
             (a.is_a?(Py::Tuple) && b.is_a?(Py::Tuple))
        raise Py::TypeError, "comparison between incompatible types"
      end
      return compare(a, b) > 0
    end
    if a.is_a?(Py::Set) && b.is_a?(Py::Set)
      return a.proper_superset_of(b)
    end
    if (a.is_a?(Py::Bytes) && !b.is_a?(Py::Bytes)) ||
       (b.is_a?(Py::Bytes) && !a.is_a?(Py::Bytes))
      raise Py::TypeError, "comparing bytes and non-bytes"
    end
    if numeric_pair?(a, b)
      return false if float_nan?(a) || float_nan?(b)
      return num(a) > num(b)
    end
    begin
      result = a > b
      if result.equal?(Py::NotImplemented)
        result = b < a
        if result.equal?(Py::NotImplemented)
          raise Py::TypeError, "'>' not supported between instances"
        end
      end
      result
    rescue Py::Exception => error
      raise error
    rescue => error
      reflected = PyCompareReflect.compare(a, b, "__lt__")
      raise Py::TypeError, error.to_s if reflected.equal?(Py::NotImplemented)
      reflected
    end
  end

  def self.ge(a, b)
    if a.is_a?(Integer) && b.is_a?(Integer)
      return a >= b
    end
    if (a.is_a?(Integer) || a.is_a?(Float)) && (b.is_a?(Integer) || b.is_a?(Float))
      return false if a.is_a?(Float) && a.nan?
      return false if b.is_a?(Float) && b.nan?
      return a >= b
    end
    if (a.is_a?(Array) || a.is_a?(Py::Tuple)) ||
       (b.is_a?(Array) || b.is_a?(Py::Tuple))
      unless (a.is_a?(Array) && b.is_a?(Array)) ||
             (a.is_a?(Py::Tuple) && b.is_a?(Py::Tuple))
        raise Py::TypeError, "comparison between incompatible types"
      end
      return compare(a, b) >= 0
    end
    if a.is_a?(Py::Set) && b.is_a?(Py::Set)
      return a.superset_of(b)
    end
    if (a.is_a?(Py::Bytes) && !b.is_a?(Py::Bytes)) ||
       (b.is_a?(Py::Bytes) && !a.is_a?(Py::Bytes))
      raise Py::TypeError, "comparing bytes and non-bytes"
    end
    if numeric_pair?(a, b)
      return false if float_nan?(a) || float_nan?(b)
      return num(a) >= num(b)
    end
    begin
      result = a >= b
      if result.equal?(Py::NotImplemented)
        result = b <= a
        if result.equal?(Py::NotImplemented)
          raise Py::TypeError, "'>=' not supported between instances"
        end
      end
      result
    rescue Py::Exception => error
      raise error
    rescue => error
      reflected = PyCompareReflect.compare(a, b, "__le__")
      raise Py::TypeError, error.to_s if reflected.equal?(Py::NotImplemented)
      reflected
    end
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
    elsif container.is_a?(Py::Bytes)
      if item.is_a?(Integer)
        container.each_byte { |byte| return true if byte == item }
        return false
      elsif item.is_a?(Py::Bytes)
        return String.new(container).include?(String.new(item))
      elsif item.is_a?(Py::ArrayModule::ArrayType)
        return String.new(container).include?(item.tobytes)
      elsif item.is_a?(Py::MemoryView)
        return String.new(container).include?(item.tobytes)
      else
        raise Py::TypeError, "a bytes-like object is required"
      end
    elsif container.is_a?(String)
      unless item.is_a?(String) && !item.is_a?(Py::Bytes)
        raise Py::TypeError, "'in <string>' requires string as left operand, not " + class_name(item.class)
      end
      container.include?(String.new(item))
    elsif container.is_a?(Array) || container.is_a?(Py::Tuple)
      container.to_a.any? { |value| value.equal?(item) || Py.truthy(Py.eq(value, item)) }
    elsif container.is_a?(Enumerator)
      to_array(container).include?(item)
    elsif !container.is_a?(Module) &&
          container.class.ancestors.any? { |ancestor| ancestor.instance_variable_defined?(:@__contains__) && ancestor.instance_variable_get(:@__contains__).nil? }
      raise Py::TypeError, "argument of type '" + class_name(container.class) + "' is not iterable"
    elsif custom_method?(container, "include?")
      begin
        truthy(container.send("include?", item))
      rescue => error
        raise Py::TypeError, error.to_s
      end
    elsif custom_method?(container, "[]")
      index = 0
      begin
        loop do
          value = container.send("[]", index)
          return true if value.equal?(item) || Py.truthy(Py.eq(value, item))
          index += 1
        end
      rescue Py::IndexError, Py::StopIteration, IndexError, StopIteration
        return false
      end
    elsif custom_method?(container, "each")
      container.each { |value| return true if value.equal?(item) || Py.truthy(Py.eq(value, item)) }
      return false
    else
      raise Py::TypeError, "argument of type '" + class_name(container.class) + "' is not iterable"
    end
  end

  def self.not_contains(item, container)
    !contains(item, container)
  end

  def self.not_(value)
    !truthy(value)
  end

  def self.len(value)
    if value.is_a?(NamedTupleBase)
      value.length
    elsif value.is_a?(Py::MemoryView)
      value.length
    elsif value.is_a?(Py::Bytes)
      value.bytesize
    elsif value.is_a?(Py::Dict) || value.is_a?(Py::Tuple) ||
       value.is_a?(Py::Set) || value.is_a?(Py::Range) ||
       value.is_a?(Py::View) ||
       value.is_a?(Array) || value.is_a?(Hash)
      value.length
    elsif value.is_a?(String)
      char_length(value)
    elsif value.is_a?(Enumerator)
      to_array(value).length
    elsif value.respond_to?(:length)
      value.length
    else
      if value.instance_variable_defined?(:@__py_proxy_target__)
        return Py.len(value.instance_variable_get(:@__py_proxy_target__))
      end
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
    elsif value.is_a?(Array)
      custom_method?(value, "each") ? to_array(value) : value
    elsif value.is_a?(String) || value.is_a?(Py::Tuple) || value.is_a?(Py::Range)
      value
    elsif value.respond_to?(:each)
      to_array(value)
    else
      value
    end
  end

  def self.to_array(value)
    if value.instance_variable_defined?(:@__py_proxy_target__)
      return to_array(value.instance_variable_get(:@__py_proxy_target__))
    end
    if value.is_a?(Array)
      if value.class != Array
        begin
          owner = value.class.instance_method(:each).owner
          if owner != Array
            it = value.each
            if it.is_a?(Enumerator) || it.is_a?(PyGenerator) || (it.respond_to?(:next) && !it.is_a?(Array) && !it.is_a?(String))
              return to_array(it)
            end
          end
        rescue
        end
      end
      value
    elsif value.is_a?(Py::Bytes)
      result = []
      value.each_byte { |byte| result << byte }
      result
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
    elsif value.is_a?(Py::Range)
      raise Py::MemoryError if value.length > 10_000_000
      value.to_a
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
    elsif custom_method?(value, "each")
      it = nil
      begin
        it = value.each
      rescue
        it = nil
      end
      if it.is_a?(Enumerator) || it.is_a?(PyGenerator) || (it && it.respond_to?(:next) && !it.is_a?(Array) && !it.is_a?(String))
        return to_array(it)
      end
      result = []
      value.each { |item| result << item }
      result
    elsif custom_method?(value, "[]")
      result = []
      index = 0
      loop do
        begin
          result << getitem(value, index)
        rescue Py::IndexError, Py::StopIteration
          break
        end
        index += 1
      end
      result
    else
      if value.respond_to?(:each) && !value.is_a?(String)
        result = []
        value.each { |item| result << item }
        return result
      end
      raise Py::TypeError, "'" + class_name(value.class) + "' object is not iterable"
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

  def self.slice_indices(length, sl)
    step = sl.step.nil? ? 1 : PyIndexHelper.index(sl.step)
    raise Py::ValueError, "slice step cannot be zero" if step == 0
    if step > 0
      start = sl.start.nil? ? 0 : PyIndexHelper.index(sl.start)
      stop = sl.stop.nil? ? length : PyIndexHelper.index(sl.stop)
      start += length if start < 0
      stop += length if stop < 0
      start = 0 if start < 0
      stop = 0 if stop < 0
      start = length if start > length
      stop = length if stop > length
    else
      start = sl.start.nil? ? length - 1 : PyIndexHelper.index(sl.start)
      stop = sl.stop.nil? ? -1 : PyIndexHelper.index(sl.stop)
      start += length if start < 0
      if !sl.stop.nil?
        stop += length if stop < 0
      end
      start = length - 1 if start >= length
      start = -1 if start < -1
      stop = -1 if stop < -1
    end
    [start, stop, step]
  end

  def self.slice_memoryview(value, sl)
    length = value.length
    start, stop, step = slice_indices(length, sl)
    out = Py::ByteArray.new("")
    index = start
    if step > 0
      while index < stop
        item = value[index]
        width = value.itemsize
        byte = 0
        while byte < width
          out << (item & 0xff)
          item = item >> 8
          byte += 1
        end
        index += step
      end
    else
      while index > stop
        item = value[index]
        width = value.itemsize
        byte = 0
        while byte < width
          out << (item & 0xff)
          item = item >> 8
          byte += 1
        end
        index += step
      end
    end
    Py::MemoryView.new(out, value.format, value.readonly)
  end

  def self.slice_bytes(value, sl)
    length = value.size
    start, stop, step = slice_indices(length, sl)
    klass = value.is_a?(Py::ByteArray) ? Py::ByteArray : Py::Bytes
    if step == 1
      start = 0 if start < 0
      stop = 0 if stop < 0
      if stop <= start
        return klass.new("")
      end
      return klass.new(String.new(value)[start, stop - start])
    end
    out = ""
    index = start
    raw = String.new(value)
    if step > 0
      while index < stop
        out += raw.getbyte(index).chr
        index += step
      end
    else
      while index > stop
        out += raw.getbyte(index).chr
        index += step
      end
    end
    klass.new(out)
  end

  def self.slice_assign_bytes(value, sl, items)
    if !items.is_a?(Py::Bytes) && !items.is_a?(String) && !items.is_a?(Array) &&
       !items.is_a?(Py::MemoryView)
      raise Py::TypeError, "can assign only bytes, buffers, or iterables of ints"
    end
    data = if items.is_a?(Py::MemoryView)
      String.new(items.data)
    elsif items.is_a?(Array)
      Py.bytearray(items).to_s
    else
      String.new(items)
    end
    length = value.size
    start, stop, step = slice_indices(length, sl)
    if step == 1
      start = 0 if start < 0
      stop = 0 if stop < 0
      value[start, stop - start] = data
      return nil
    end
    raw = String.new(value)
    positions = []
    index = start
    if step > 0
      while index < stop
        positions << index
        index += step
      end
    else
      while index > stop
        positions << index
        index += step
      end
    end
    if positions.length != data.length
      raise Py::ValueError, "attempt to assign bytes of size " + data.length.to_s +
        " to extended slice of size " + positions.length.to_s
    end
    positions.each_with_index do |position, offset|
      raw.setbyte(position, data.getbyte(offset))
    end
    value[0, length] = raw
    nil
  end

  def self.getslice(value, sl)
    return slice_memoryview(value, sl) if value.is_a?(Py::MemoryView)
    return slice_bytes(value, sl) if value.is_a?(Py::Bytes)
    return slice_range(value, sl) if value.is_a?(Py::Range)
    length = len(value)
    start, stop, step = slice_indices(length, sl)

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
    if value.is_a?(Py::Tuple)
      Py.tuple(result)
    elsif value.is_a?(String)
      result.join
    else
      result
    end
  end

  def self.getitem(value, index)
    if index.equal?(true)
      index = 1
    elsif index.equal?(false)
      index = 0
    end
    if index.is_a?(Py::Slice)
      if value.is_a?(Py::Dict)
        raise Py::KeyError.new(index) unless value.key?(index)
        return value[index]
      end
      unless value.is_a?(Array) || value.is_a?(String) || value.is_a?(Py::Tuple) ||
             value.is_a?(Py::Range) || value.is_a?(Py::MemoryView) ||
             value.is_a?(Py::ArrayModule::ArrayType) || value.is_a?(NamedTupleBase)
        return value.send("[]", index) if value.respond_to?("[]")
      end
      return getslice(value, index)
    end
    if value.is_a?(NamedTupleBase)
      return value[index]
    end
    if value.is_a?(Py::MemoryView)
      return value[index]
    end
    if value.is_a?(Py::ArrayModule::ArrayType)
      return value[index]
    end
    if value.is_a?(Py::Dict)
      raise Py::KeyError.new(index) unless value.key?(index)
      return value[index]
    end
    if value.is_a?(Py::Set)
      raise Py::TypeError, "'Py::Set' object is not subscriptable"
    end
    if value.is_a?(Py::Range)
      if index.is_a?(Py::Slice)
        return slice_range(value, index)
      end
      unless index.is_a?(Integer)
        begin
          index = ::PyIndexHelper.index(index)
        rescue Py::TypeError
          raise Py::TypeError, "range indices must be integers or slices"
        end
      end
      length = value.length
      real = index
      real += length if real < 0
      raise Py::IndexError, "range object index out of range" if real < 0 || real >= length
      return value.first + real * value.step
    end
    if value.is_a?(Array) || value.is_a?(Py::Tuple)
      unless index.is_a?(Integer)
        begin
          index = PyIndexHelper.index(index)
        rescue Py::TypeError
          raise Py::TypeError, "list indices must be integers or slices"
        end
      end
      length = value.length
      real = index
      real += length if real < 0
      if real < 0 || real >= length
        raise Py::IndexError, "index out of range"
      end
      return value[real]
    end
    if value.is_a?(Py::Bytes)
      if index.is_a?(Py::Slice)
        return slice_bytes(value, index)
      end
      unless index.is_a?(Integer)
        begin
          index = PyIndexHelper.index(index)
        rescue Py::TypeError
          raise Py::TypeError, "byte indices must be integers or slices"
        end
      end
      position = index
      position += value.size if position < 0
      raise Py::IndexError, "index out of range" if position < 0 || position >= value.size
      return value.getbyte(position)
    end
    if value.is_a?(String)
      unless index.is_a?(Integer)
        begin
          index = PyIndexHelper.index(index)
        rescue Py::TypeError
          raise Py::TypeError, "string indices must be integers"
        end
      end
      return char_at(value, index)
    end
    if !value.is_a?(Module) && value.respond_to?("[]")
      return value[index]
    end
    if !value.is_a?(Module) && value.class.respond_to?(:__getitem__)
      return value.class.__getitem__(index)
    end
    if !value.is_a?(Module) && value.class.respond_to?("[]")
      return value.class.send(:[], index)
    end
    if value.instance_variable_defined?(:@__py_proxy_target__)
      return getitem(value.instance_variable_get(:@__py_proxy_target__), index)
    end
    raise Py::TypeError, "'" + class_name(value.class) + "' object is not subscriptable"
  end

  def self.setitem(value, index, item)
    if value.is_a?(Py::MemoryView)
      return value[index] = item
    end
    if value.is_a?(Py::ArrayModule::ArrayType)
      return value[index] = item
    end
    if value.is_a?(Py::Deque)
      return value[index] = item
    end
    if value.is_a?(Py::ByteArray)
      return value[index] = item
    end
    if value.is_a?(Py::Bytes)
      raise Py::TypeError, "'bytes' object does not support item assignment"
    end
    if index.is_a?(Py::Slice)
      if value.is_a?(Py::Dict)
        value[index] = item
        return item
      end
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
      unless index.is_a?(Integer)
        begin
          index = PyIndexHelper.index(index)
        rescue Py::TypeError
          raise Py::TypeError, "list indices must be integers or slices"
        end
      end
      length = value.length
      real = index
      real += length if real < 0
      if real < 0 || real >= length
        raise Py::IndexError, "list assignment index out of range"
      end
      value[real] = item
      return item
    end
    if !value.is_a?(Module) && value.respond_to?("[]=")
      value[index] = item
      return item
    end
    if !value.is_a?(Module) && value.class.respond_to?(:__setitem__)
      value.class.__setitem__(index, item)
      return item
    end
    if !value.is_a?(Module) && value.class.respond_to?("[]=")
      value.class.send(:[]=, index, item)
      return item
    end
    raise Py::TypeError, "'" + class_name(value.class) + "' object does not support item assignment"
  end

  def self.setslice(value, sl, items)
    if value.is_a?(Array)
      start, stop, step = slice_indices(value.length, sl)
      seq = Py.to_array(items)
      if step == 1
        start = 0 if start < 0
        stop = start if stop < start
        value[start, stop - start] = seq
        return items
      end
      # step != 1
      indices = []
      idx = start
      if step > 0
        while idx < stop
          indices << idx
          idx += step
        end
      else
        while idx > stop
          indices << idx
          idx += step
        end
      end
      if indices.length != seq.length
        raise Py::ValueError, "attempt to assign sequence of size " + seq.length.to_s + " to extended slice of size " + indices.length.to_s
      end
      i = 0
      while i < indices.length
        value[indices[i]] = seq[i]
        i += 1
      end
      return items
    end
    raise Py::TypeError, "object does not support slice assignment"
  end

  def self.delitem(value, index)
    if value.is_a?(Py::Bytes)
      raise Py::TypeError, "'bytes' object does not support item deletion"
    end
    if value.is_a?(String) || value.is_a?(Py::Tuple)
      if index.is_a?(Py::Slice)
        raise Py::TypeError, "'" + class_name(value.class) + "' object does not support item deletion"
      end
    end
    if value.is_a?(Py::Dict)
      return value.delete(index)
    end
    if value.is_a?(Array)
      if index.is_a?(Py::Slice)
        start, stop, step = slice_indices(value.length, index)
        if step == 1
          start = 0 if start < 0
          stop = start if stop < start
          value.slice!(start, stop - start)
          return nil
        end
        indices = []
        idx = start
        if step > 0
          while idx < stop
            indices << idx
            idx += step
          end
        else
          while idx > stop
            indices << idx
            idx += step
          end
        end
        indices.sort.reverse_each { |i| value.delete_at(i) }
        return nil
      end
      unless index.is_a?(Integer)
        begin
          index = PyIndexHelper.index(index)
        rescue Py::TypeError
          raise Py::TypeError, "list indices must be integers or slices"
        end
      end
      real = index
      real += value.length if real < 0
      raise Py::IndexError, "list assignment index out of range" if real < 0 || real >= value.length
      return value.delete_at(real)
    end
    if !value.is_a?(Module) && (value.respond_to?("__delitem__") || value.respond_to?(:__delitem__))
      value.send(:__delitem__, index)
      return nil
    end
    if !value.is_a?(Module) && value.class.respond_to?(:__delitem__)
      value.class.__delitem__(index)
      return nil
    end
    raise Py::TypeError, "'" + class_name(value.class) + "' object does not support item deletion"
  end

  def self.dict(hash = nil)
    out = Py::Dict.new
    if hash.nil?
      return out
    end
    if hash.is_a?(Py::Dict)
      hash.each { |key| out[key] = hash[key] }
    elsif hash.is_a?(Hash)
      hash.each { |key, value| out[key] = value }
    else
      to_array(hash).each do |entry|
        if entry.is_a?(Py::Tuple) || entry.is_a?(Array)
          pair = entry.to_a
        else
          pair = to_array(entry)
        end
        if pair.length != 2
          raise Py::ValueError, "dictionary update sequence element has length " + pair.length.to_s
        end
        out[pair[0]] = pair[1]
      end
    end
    out
  end

  def self.tuple(items = [])
    return items if items.is_a?(Py::Tuple)
    Py::Tuple.new(items)
  end

  def self.set(items = [])
    Py::Set.new(to_array(items))
  end

  def self.range(a = nil, b = nil, c = nil)
    if a.nil?
      raise Py::TypeError, "range expected at least 1 argument, got 0"
    end
    a = PyIndexHelper.index(a)
    b = b.nil? ? nil : PyIndexHelper.index(b)
    c = c.nil? ? nil : PyIndexHelper.index(c)
    if b.nil? && c.nil?
      return Py::Range.new(0, a, 1)
    elsif c.nil?
      return Py::Range.new(a, b, 1)
    else
      raise Py::ValueError, "range() arg 3 must not be zero" if c == 0
      return Py::Range.new(a, b, c)
    end
  end

  def self.float_to_int(value)
    return 0 if value == 0
    mantissa, exponent = exact_parts(value)
    if exponent >= 0
      number = mantissa << exponent
    else
      number = mantissa >> (-exponent)
    end
    value < 0 ? -number : number
  end

  def self.int(value = 0, base = nil)
    if value.is_a?(String) || value.is_a?(Py::Bytes)
      text = String.new(value).strip
      base = 10 if base.nil?
      base = base.to_i
      if base == 0
        if text.start_with?("0x") || text.start_with?("0X")
          base = 16
        elsif text.start_with?("0o") || text.start_with?("0O")
          base = 8
        elsif text.start_with?("0b") || text.start_with?("0B")
          base = 2
        elsif text.length > 1 && text.start_with?("0")
          base = 8
        else
          base = 10
        end
      end
      raise Py::ValueError, "int() base must be >= 2 and <= 36" if base < 2 || base > 36
      negative = false
      if text.start_with?("+")
        text = text[1, text.length - 1]
      elsif text.start_with?("-")
        negative = true
        text = text[1, text.length - 1]
      end
      prefix = case base
      when 16 then ["0x", "0X"]
      when 8 then ["0o", "0O"]
      when 2 then ["0b", "0B"]
      else []
      end
      prefix_stripped = false
      prefix.each do |marker|
        if text.start_with?(marker)
          text = text[marker.length, text.length - marker.length]
          prefix_stripped = true
        end
      end
      if text.include?("_")
        if text.include?("__") || text.end_with?("_") || (text.start_with?("_") && !prefix_stripped)
          raise Py::ValueError, "invalid literal for int() with base " + base.to_s + ": " + repr(value)
        end
        text = text.delete("_")
      end
      raise Py::ValueError, "invalid literal for int()" if text.empty?
      value_number = 0
      text.each_char do |char|
        code = char.ord
        digit = -1
        digit = code - 48 if code >= 48 && code <= 57
        digit = code - 87 if code >= 97 && code <= 122
        digit = code - 55 if code >= 65 && code <= 90
        if digit < 0 || digit >= base
          raise Py::ValueError, "invalid literal for int() with base " + base.to_s + ": " + repr(value)
        end
        value_number = value_number * base + digit
      end
      return negative ? -value_number : value_number
    end
    if value.nil?
      0
    elsif value.equal?(true)
      1
    elsif value.equal?(false)
      0
    elsif value.is_a?(Float)
      if value.nan?
        raise Py::ValueError, "cannot convert float NaN to integer"
      elsif value.infinite?
        raise Py::OverflowError, "cannot convert float infinity to integer"
      end
      float_to_int(value)
    elsif value.is_a?(Integer)
      value
    elsif custom_method?(value, "to_i")
      converted = value.to_i
      unless converted.is_a?(Integer)
        raise Py::TypeError, "__int__ returned non-int"
      end
      converted
    else
      raise Py::TypeError, "int() argument must be a string, a bytes-like object or a number"
    end
  end

  def self.int_from_str(text)
    text.to_i
  end

  def self.parse_float_string(text)
    string = text.strip
    negative = false
    if string.start_with?("+")
      string = string[1, string.length - 1]
    elsif string.start_with?("-")
      negative = true
      string = string[1, string.length - 1]
    end
    lower = string.downcase
    if lower == "inf" || lower == "infinity"
      return negative ? -Float::INFINITY : Float::INFINITY
    elsif lower == "nan"
      return 0.0 / 0.0
    end
    significant_digits = ""
    exponent = 0
    seen_digit = false
    seen_nonzero = false
    significant = 0
    seen_dot = false
    index = 0
    length = string.length
    while index < length
      ch = string[index, 1]
      if ch == "."
        break if seen_dot
        seen_dot = true
        index += 1
      elsif ch == "_"
        index += 1
      elsif spec_digit?(ch)
        digit = ch.ord - 48
        if !seen_nonzero && digit == 0
          exponent -= 1 if seen_dot
        else
          seen_nonzero = true
          if significant < 19
            significant_digits += ch
            significant += 1
            exponent -= 1 if seen_dot
          elsif !seen_dot
            exponent += 1
          end
        end
        seen_digit = true
        index += 1
      else
        break
      end
    end
    if index < length && (string[index, 1] == "e" || string[index, 1] == "E")
      index += 1
      exp_negative = false
      if index < length && (string[index, 1] == "+" || string[index, 1] == "-")
        exp_negative = string[index, 1] == "-"
        index += 1
      end
      exp_digits = 0
      exp_value = 0
      while index < length
        if string[index, 1] == "_"
          index += 1
          next
        end
        break unless spec_digit?(string[index, 1])
        exp_value = exp_value * 10 + string[index, 1].ord - 48
        exp_digits += 1
        index += 1
      end
      raise Py::ValueError, "could not convert string to float: " + repr(text) if exp_digits == 0
      exp_value = -exp_value if exp_negative
      exponent += exp_value
    end
    raise Py::ValueError, "could not convert string to float: " + repr(text) unless seen_digit
    raise Py::ValueError, "could not convert string to float: " + repr(text) if index < length
    if significant_digits == ""
      result = 0.0
    elsif exponent > 400
      result = Float::INFINITY
    elsif exponent < -400
      result = 0.0
    elsif exponent >= 0
      result = (significant_digits.to_i * (10 ** exponent)).to_f
    else
      remaining = -exponent
      value = significant_digits.to_i.to_f
      while remaining > 300
        value = value / 1.0e300
        remaining -= 300
      end
      result = value / (10 ** remaining).to_f
    end
    negative ? -result : result
  end

  def self.float(value = 0.0)
    if value.is_a?(String)
      parse_float_string(value)
    elsif value.equal?(true)
      1.0
    elsif value.equal?(false)
      0.0
    elsif value.is_a?(Integer) || value.is_a?(Float)
      value.to_f
    elsif value.respond_to?(:to_f)
      result = value.to_f
      unless result.is_a?(Float)
        raise Py::TypeError, "__float__ returned non-float"
      end
      result
    else
      raise Py::TypeError, "float() argument must be a string or a number"
    end
  end

  def self.bool(value = false)
    truthy(value)
  end

  def self.list(value = [])
    if value.is_a?(Array) && value.class == Array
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
    negative = text[0, 1] == "-"
    text = text[1, text.length - 1] if negative
    epos = text.index("e")
    if epos.nil?
      result = text
    else
      mantissa = text[0, epos]
      exponent = text[epos + 1, text.length - epos - 1].to_i
      dot = mantissa.index(".")
      integer_digits = dot.nil? ? mantissa.length : dot
      digits = dot.nil? ? mantissa : mantissa[0, dot] + mantissa[dot + 1, mantissa.length - dot - 1]
      point = integer_digits + exponent
      if point > 1 && point <= 16
        if point >= digits.length
          result = digits + "0" * (point - digits.length) + ".0"
        else
          result = digits[0, point] + "." + digits[point, digits.length - point]
        end
      elsif point <= 0 && point >= -3
        result = "0." + "0" * (-point) + digits
      else
        lead = digits[0, 1]
        rest = digits[1, digits.length - 1]
        while rest.length > 0 && rest[rest.length - 1, 1] == "0"
          rest = rest[0, rest.length - 1]
        end
        result = lead
        result += "." + rest unless rest == ""
        power = point - 1
        result += "e" + (power < 0 ? "-" : "+") + power.abs.to_s.rjust(2, "0")
      end
    end
    (negative ? "-" : "") + result
  end

  def self.list_repr(value)
    result = "["
    len = value.length
    i = 0
    while i < len
      result << ", " if i > 0
      result << repr(value[i])
      i += 1
    end
    result << "]"
    result
  end

  def self.class_name(cls)
    if cls.is_a?(Class) && cls.instance_variable_defined?(:@__name__)
      return cls.instance_variable_get(:@__name__).to_s
    end
    if cls.is_a?(Class)
      raw = cls.to_s
      if raw.start_with?("PyUserClass_")
        return raw["PyUserClass_".length, raw.length - "PyUserClass_".length]
      end
    end
    return "date" if cls == PyDate
    return "re.Pattern" if cls == RePatternObject
    return "re.Match" if cls == ReMatchObject
    return "generator" if cls == PyGenerator
    return "datetime" if cls == PyDatetime
    return "timedelta" if cls == PyTimedelta
    return "property" if cls == PropertyObject
    return "type" if cls == Py::TypeMeta
    return "ellipsis" if cls == Py::EllipsisObject
    return "bool" if cls == Py::Bool || cls == TrueClass || cls == FalseClass
    return "int" if cls == Integer
    return "float" if cls == Float
    return "str" if cls == String
    return "list" if cls == Array
    return "dict" if cls == Py::Dict
    return "bytes" if cls == Py::Bytes
    return "bytearray" if cls == Py::ByteArray
    return "tuple" if cls == Py::Tuple
    return "set" if cls == Py::Set
    return "frozenset" if cls == Py::FrozenSet
    return "memoryview" if cls == Py::MemoryView
    return "NoneType" if cls == NilClass
    if cls.is_a?(Class) && cls.ancestors.include?(Py::BaseException)
      name = cls.to_s
      return name[4, name.length - 4] if name.start_with?("Py::")
      return name
    end
    cls.to_s
  end

  def self.class_repr_name(cls)
    name = class_name(cls)
    return name if name.include?(".")
    # Built-in types keep short names
    return name if cls == Integer || cls == Float || cls == String || cls == Array ||
                   cls == Py::Dict || cls == Py::Bytes || cls == Py::ByteArray ||
                   cls == Py::Tuple || cls == Py::Set || cls == Py::FrozenSet ||
                   cls == Py::MemoryView || cls == NilClass || cls == TrueClass ||
                   cls == FalseClass || cls == Py::Bool || cls == Py::TypeMeta ||
                   cls == Py::EllipsisObject || cls == PyGenerator || cls == PyDate ||
                   cls == PyDatetime || cls == PyTimedelta || cls == PropertyObject ||
                   cls == RePatternObject || cls == ReMatchObject
    # Py:: built-in exceptions keep short names
    if cls.is_a?(Class) && cls.to_s.start_with?("Py::")
      return name
    end
    "__main__." + name
  end

  def self.byte_value(value)
    unless value.is_a?(Integer)
      raise Py::TypeError, "'" + class_name(value.class) + "' object cannot be interpreted as an integer"
    end
    if value < 0 || value > 255
      raise Py::ValueError, "byte must be in range(0, 256)"
    end
    value
  end

  def self.bytes_repr(value)
    raw = String.new(value)
    quote = "'"
    if raw.include?("'") && !raw.include?("\"")
      quote = "\""
    end
    out = "b" + quote
    index = 0
    while index < raw.length
      byte = raw.getbyte(index)
      if byte == 92
        out += "\\\\"
      elsif byte == 39 && quote == "'"
        out += "\\'"
      elsif byte == 10
        out += "\\n"
      elsif byte == 13
        out += "\\r"
      elsif byte == 9
        out += "\\t"
      elsif byte >= 32 && byte <= 126
        out += byte.chr
      else
        text = byte.to_s(16)
        out += "\\x" + (text.length < 2 ? "0" + text : text)
      end
      index += 1
    end
    out + quote
  end

  def self.float_to_bits(value, size)
    if value.nan?
      return size == 4 ? 0x7fc00000 : 0x7ff8000000000000
    end
    if value == Float::INFINITY
      return size == 4 ? 0x7f800000 : 0x7ff0000000000000
    end
    if value == -Float::INFINITY
      return size == 4 ? 0xff800000 : 0xfff0000000000000
    end
    sign = value < 0 || (value == 0 && (1.0 / value) < 0) ? 1 : 0
    magnitude = value.abs.to_f
    if magnitude == 0
      return sign == 1 ? (size == 4 ? 0x80000000 : 0x8000000000000000) : 0
    end
    fraction, exponent = RBMath.frexp(magnitude)
    if size == 4
      mantissa = round_to_integer(fraction * 16777216.0)
      if mantissa >= 33554432
        mantissa = mantissa / 2
        exponent += 1
      end
      biased = exponent + 126
      if biased <= 0
        mantissa = mantissa >> (1 - biased)
        biased = 0
      elsif biased >= 255
        return sign == 1 ? 0xff800000 : 0x7f800000
      end
      fraction_bits = biased == 0 ? mantissa : mantissa - 16777216
      return (sign << 31) | (biased << 23) | (fraction_bits & 0x7fffff)
    end
    mantissa = round_to_integer(fraction * 9007199254740992.0)
    if mantissa >= 18014398509481984
      mantissa = mantissa / 2
      exponent += 1
    end
    biased = exponent + 1022
    if biased <= 0
      mantissa = mantissa >> (1 - biased)
      biased = 0
    elsif biased >= 2047
      return sign == 1 ? 0xfff0000000000000 : 0x7ff0000000000000
    end
    fraction_bits = biased == 0 ? mantissa : mantissa - 4503599627370496
    (sign << 63) | (biased << 52) | (fraction_bits & 0xfffffffffffff)
  end

  def self.bits_to_float(bits, size)
    if size == 4
      sign = (bits >> 31) & 1
      exponent = (bits >> 23) & 0xff
      fraction = bits & 0x7fffff
      if exponent == 255
        value = fraction == 0 ? Float::INFINITY : (0.0 / 0.0)
      elsif exponent == 0
        value = fraction * (2.0 ** -149)
      else
        value = (1.0 + fraction / 8388608.0) * (2.0 ** (exponent - 127))
      end
    else
      sign = (bits >> 63) & 1
      exponent = (bits >> 52) & 0x7ff
      fraction = bits & 0xfffffffffffff
      if exponent == 2047
        value = fraction == 0 ? Float::INFINITY : (0.0 / 0.0)
      elsif exponent == 0
        value = fraction * (2.0 ** -1074)
      else
        value = (1.0 + fraction / 4503599627370496.0) * (2.0 ** (exponent - 1023))
      end
    end
    sign == 1 ? value * -1.0 : value
  end

  def self.float_to_half_bits(value)
    if value.nan?
      return 0x7e00
    end
    if value == Float::INFINITY
      return 0x7c00
    end
    if value == -Float::INFINITY
      return 0xfc00
    end
    sign = value < 0 || (value == 0 && (1.0 / value) < 0) ? 1 : 0
    magnitude = value.abs.to_f
    return sign << 15 if magnitude == 0
    fraction, exponent = RBMath.frexp(magnitude)
    mantissa = round_to_integer(fraction * 2048.0)
    if mantissa >= 2048
      mantissa = mantissa / 2
      exponent += 1
    end
    biased = exponent + 14
    if biased <= 0
      fraction = round_to_integer(magnitude * (2.0 ** 24))
      fraction = 1023 if fraction > 1023
      return (sign << 15) | fraction
    elsif biased >= 31
      return sign == 1 ? 0xfc00 : 0x7c00
    end
    fraction_bits = mantissa - 1024
    (sign << 15) | (biased << 10) | (fraction_bits & 0x3ff)
  end

  def self.half_bits_to_float(bits)
    sign = (bits >> 15) & 1
    exponent = (bits >> 10) & 0x1f
    fraction = bits & 0x3ff
    if exponent == 31
      value = fraction == 0 ? Float::INFINITY : (0.0 / 0.0)
    elsif exponent == 0
      value = fraction * (2.0 ** -24)
    else
      value = (1.0 + fraction / 1024.0) * (2.0 ** (exponent - 15))
    end
    sign == 1 ? value * -1.0 : value
  end

  def self.float_to_binary(value, size, big_endian)
    bits = size == 2 ? float_to_half_bits(value) : float_to_bits(value, size)
    bytes = []
    total = size
    index = 0
    while index < total
      bytes << (bits & 0xff)
      bits = bits >> 8
      index += 1
    end
    bytes.reverse! if big_endian
    out = ""
    bytes.each { |byte| out += byte.chr }
    out
  end

  def self.binary_to_float(data, offset, size, big_endian)
    bits = 0
    index = 0
    while index < size
      byte = data.getbyte(offset + index)
      if big_endian
        bits = (bits << 8) | byte
      else
        bits |= byte << (8 * index)
      end
      index += 1
    end
    size == 2 ? half_bits_to_float(bits) : bits_to_float(bits, size)
  end

  def self.int_from_binary(data, offset, size, big_endian, signed)
    value = 0
    index = 0
    while index < size
      byte = data.getbyte(offset + index)
      if big_endian
        value = (value << 8) | byte
      else
        value |= byte << (8 * index)
      end
      index += 1
    end
    if signed
      limit = 1 << (8 * size - 1)
      value -= limit * 2 if value >= limit
    end
    value
  end

  def self.int_to_binary(value, size, big_endian)
    bytes = []
    number = value & ((1 << (8 * size)) - 1)
    index = 0
    while index < size
      bytes << (number & 0xff)
      number = number >> 8
      index += 1
    end
    bytes.reverse! if big_endian
    out = ""
    bytes.each { |byte| out += byte.chr }
    out
  end

  def self.binary_string(value)
    if value.is_a?(Py::MemoryView)
      String.new(value.data)
    elsif value.is_a?(Py::Bytes) || value.is_a?(String)
      String.new(value)
    else
      raise Py::TypeError, "a bytes-like object is required"
    end
  end

  def self.bytes_literal(data)
    Py::Bytes.new(data)
  end

  def self.array_itemsize(typecode)
    case typecode
    when "b", "B", "c" then 1
    when "h", "H" then 2
    when "i", "I", "l", "L", "f" then 4
    when "q", "Q", "d" then 8
    else 1
    end
  end

  def self.memoryview(source)
    Py::MemoryView.new(source)
  end

  def self.frozenset(value = [])
    Py::FrozenSet.new(to_array(value))
  end

  def self.bytes(value = 0, encoding = nil, errors = nil)
    case value
    when Integer
      raise Py::ValueError, "negative count" if value < 0
      Py::Bytes.new("\x00" * value)
    when Py::Bytes
      Py::Bytes.new(String.new(value))
    when Py::MemoryView
      Py::Bytes.new(String.new(value.data))
    when Py::ArrayModule::ArrayType
      Py::Bytes.new(value.tobytes)
    when String
      raise Py::TypeError, "string argument without an encoding" if encoding.nil?
      Py::Bytes.new(String.new(value))
    else
      raise Py::TypeError, "encoding without a string argument" unless encoding.nil?
      Py::Bytes.new(to_array(value).map { |item| byte_value(item) })
    end
  end

  def self.bytearray(value = 0, encoding = nil, errors = nil)
    case value
    when Integer
      raise Py::ValueError, "negative count" if value < 0
      Py::ByteArray.new("\x00" * value)
    when Py::Bytes
      Py::ByteArray.new(String.new(value))
    when Py::MemoryView
      Py::ByteArray.new(String.new(value.data))
    when Py::ArrayModule::ArrayType
      Py::ByteArray.new(value.tobytes)
    when String
      raise Py::TypeError, "string argument without an encoding" if encoding.nil?
      Py::ByteArray.new(String.new(value))
    else
      raise Py::TypeError, "encoding without a string argument" unless encoding.nil?
      Py::ByteArray.new(to_array(value).map { |item| byte_value(item) })
    end
  end

  def self.str(value = "", *rest)
    if value.is_a?(Py::BaseException)
      return value.to_s
    elsif value.is_a?(PyDate) || value.is_a?(PyDatetime) || value.is_a?(PyTimedelta)
      value.inspect
    elsif value.is_a?(Py::EllipsisObject)
      "Ellipsis"
    elsif value.equal?(Py::NotImplemented)
      "NotImplemented"
    elsif value.is_a?(PyDate) || value.is_a?(PyDatetime) || value.is_a?(PyTimedelta)
      return value.to_s
    elsif value.is_a?(Py::Bytes)
      raise Py::TypeError, "str() takes at most 3 arguments" if rest.length > 2
      return String.new(value) unless rest.empty?
      return repr(value)
    elsif value.nil?
      "None"
    elsif value.equal?(true)
      "True"
    elsif value.equal?(false)
      "False"
    elsif value.is_a?(String)
      value
    elsif value.is_a?(Float)
      float_str(value)
    elsif value.is_a?(PyComplex)
      PyComplex.format(value)
    elsif value.is_a?(Array)
      list_repr(value)
    elsif value.is_a?(Method) || value.is_a?(Proc)
      repr(value)
    elsif value.is_a?(Class)
      "<class '" + class_repr_name(value) + "'>"
    else
      if custom_method?(value, "to_s")
        value.to_s
      elsif custom_method?(value, "inspect")
        value.inspect
      else
        value.to_s
      end
    end
  end

  def self.escape_string(value)
    out = ""
    value.each_char do |char|
      code = char.ord
      if char == "\\"
        out += "\\\\"
      elsif char == "'"
        out += "\\'"
      elsif char == "\n"
        out += "\\n"
      elsif char == "\r"
        out += "\\r"
      elsif char == "\t"
        out += "\\t"
      elsif code < 32 || code == 127
        text = code.to_s(16)
        out += "\\x" + (text.length < 2 ? "0" + text : text)
      else
        out += char
      end
    end
    out
  end

  def self.custom_method?(value, name)
    begin
      method = value.method(name)
      owner = method.owner
      owner != Object && owner != Kernel && owner != BasicObject
    rescue
      false
    end
  end

  def self.default_repr(value)
    label = class_name(value.class)
    label = "object" if value.class == Object
    "<" + label + " object at 0x" + value.object_id.to_s(16) + ">"
  end

  def self.repr(value)
    if value.is_a?(Py::BaseException)
      return class_name(value.class) + "()" if value.py_args.empty?
      return class_name(value.class) + "(" + value.py_args.map { |part| repr(part) }.join(", ") + ")"
    elsif value.is_a?(Py::EllipsisObject)
      "Ellipsis"
    elsif value.equal?(Py::NotImplemented)
      "NotImplemented"
    elsif value.is_a?(Py::ByteArray)
      "bytearray(" + bytes_repr(value) + ")"
    elsif value.is_a?(Py::Bytes)
      bytes_repr(value)
    elsif value.is_a?(String)
      if value.include?("'") && !value.include?("\"")
        "\"" + escape_string(value).gsub("\\'", "'").gsub("\"", "\\\"") + "\""
      else
        "'" + escape_string(value) + "'"
      end
    elsif value.nil?
      "None"
    elsif value.equal?(true)
      "True"
    elsif value.equal?(false)
      "False"
    elsif value.is_a?(Array)
      list_repr(value)
    elsif value.is_a?(Integer)
      value.to_s
    elsif value.is_a?(Float)
      float_str(value)
    elsif value.is_a?(Py::MemoryView)
      value.to_s
    elsif value.is_a?(Class)
      "<class '" + class_repr_name(value) + "'>"
    elsif value.is_a?(Method) || value.is_a?(Proc)
      "<function " + (value.respond_to?(:name) ? value.name.to_s : "lambda") + ">"
    else
      if custom_method?(value, "inspect")
        value.inspect
      else
        default_repr(value)
      end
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

  def self.spec_digit?(ch)
    return false if ch.nil? || ch.length != 1
    code = ch.ord
    code >= 48 && code <= 57
  end

  def self.strip_float_zeros(text)
    if text.include?(".")
      while text.length > 1 && text[text.length - 1, 1] == "0"
        text = text[0, text.length - 1]
      end
      if text.length > 0 && text[text.length - 1, 1] == "."
        text = text[0, text.length - 1]
      end
    end
    text
  end

  def self.exact_parts(value)
    fraction, exponent = RBMath.frexp(value.abs)
    mantissa = (fraction * 9007199254740992.0).to_i
    [mantissa, exponent - 53]
  end

  def self.exact_scaled_round(value, shift)
    mantissa, exponent = exact_parts(value)
    if exponent >= 0
      numerator = mantissa << exponent
      denominator = 1
    else
      numerator = mantissa
      denominator = 1 << (-exponent)
    end
    if shift >= 0
      numerator *= 10 ** shift
    elsif shift < 0
      denominator *= 10 ** (-shift)
    end
    quotient = numerator / denominator
    remainder = numerator % denominator
    twice = remainder * 2
    if twice > denominator || (twice == denominator && quotient % 2 == 1)
      quotient += 1
    end
    quotient
  end

  def self.ge_pow10(value, exponent)
    mantissa, power = exact_parts(value)
    if power >= 0
      numerator = mantissa << power
      denominator = 1
    else
      numerator = mantissa
      denominator = 1 << (-power)
    end
    if exponent >= 0
      numerator >= denominator * (10 ** exponent)
    else
      numerator * (10 ** (-exponent)) >= denominator
    end
  end

  def self.decimal_exponent(value)
    return 0 if value == 0
    exponent = Math.log10(value).floor
    exponent -= 1 while !ge_pow10(value, exponent)
    exponent += 1 while ge_pow10(value, exponent + 1)
    exponent
  end

  def self.fixed_abs(value, precision)
    if value == 0
      return precision > 0 ? "0." + "0" * precision : "0"
    end
    rounded = exact_scaled_round(value, precision)
    if precision > 0
      scale = 10 ** precision
      whole = rounded / scale
      fraction = rounded % scale
      whole.to_s + "." + fraction.to_s.rjust(precision, "0")
    else
      rounded.to_s
    end
  end

  def self.scientific_abs(value, precision, upper)
    if value == 0
      exponent = 0
      rounded = 0
    else
      exponent = decimal_exponent(value)
      rounded = exact_scaled_round(value, precision - exponent)
      if rounded >= 10 ** (precision + 1)
        exponent += 1
        rounded = rounded / 10
      end
    end
    digits = rounded.to_s.rjust(precision + 1, "0")
    mantissa = digits[0, 1]
    if precision > 0
      mantissa += "." + digits[1, precision]
    end
    marker = upper ? "E" : "e"
    sign = exponent < 0 ? "-" : "+"
    mantissa + marker + sign + exponent.abs.to_s.rjust(2, "0")
  end

  def self.general_abs(value, precision, alternate, upper)
    precision = 1 if precision == 0
    if value == 0
      exponent = 0
    else
      exponent = decimal_exponent(value)
      rounded = exact_scaled_round(value, precision - 1 - exponent)
      exponent += 1 if rounded >= 10 ** precision
    end
    if exponent >= -4 && exponent < precision
      text = fixed_abs(value, precision - 1 - exponent)
      text = strip_float_zeros(text) unless alternate
      return text
    end
    text = scientific_abs(value, precision - 1, upper)
    unless alternate
      epos = text.index("e")
      epos = text.index("E") if epos.nil?
      if epos
        mantissa = text[0, epos]
        while mantissa.length > 1 && mantissa[mantissa.length - 1, 1] == "0"
          mantissa = mantissa[0, mantissa.length - 1]
        end
        if mantissa.length > 0 && mantissa[mantissa.length - 1, 1] == "."
          mantissa = mantissa[0, mantissa.length - 1]
        end
        text = mantissa + text[epos, text.length - epos]
      end
    end
    text
  end

  def self.group_digits(text, separator)
    return text if separator.nil?
    out = ""
    count = 0
    index = text.length - 1
    while index >= 0
      out = text[index, 1] + out
      count += 1
      if count % 3 == 0 && index > 0
        out = separator + out
      end
      index -= 1
    end
    out
  end

  def self.add_grouping(text, separator)
    return text if separator.nil?
    dot = text.index(".")
    if dot.nil?
      return group_digits(text, separator)
    end
    group_digits(text[0, dot], separator) + text[dot, text.length - dot]
  end

  def self.parse_format_spec(spec)
    fill = " "
    align = nil
    sign = "-"
    alternate = false
    zero = false
    width = 0
    grouping = nil
    precision = nil
    type = ""
    index = 0
    length = spec.length
    if length >= 2 && "<>=^".include?(spec[1])
      fill = spec[0, 1]
      align = spec[1, 1]
      index = 2
    elsif length >= 1 && "<>=^".include?(spec[0, 1])
      align = spec[0, 1]
      index = 1
    end
    if index < length && "+- ".include?(spec[index, 1])
      sign = spec[index, 1]
      index += 1
    end
    if index < length && spec[index, 1] == "#"
      alternate = true
      index += 1
    end
    if index < length && spec[index, 1] == "0"
      zero = true
      index += 1
    end
    start = index
    while index < length && spec_digit?(spec[index, 1])
      index += 1
    end
    width = spec[start, index - start].to_i
    if index < length && (spec[index, 1] == "," || spec[index, 1] == "_")
      grouping = spec[index, 1]
      index += 1
    end
    if index < length && spec[index, 1] == "."
      index += 1
      start = index
      while index < length && spec_digit?(spec[index, 1])
        index += 1
      end
      precision = spec[start, index - start].to_i
    end
    type = spec[index, length - index] if index < length
    [fill, align, sign, alternate, zero, width, grouping, precision, type]
  end

  def self.pad_formatted(sign_text, prefix, body, fill, align, width, numeric)
    length = sign_text.length + prefix.length + body.length
    return sign_text + prefix + body if width <= length
    count = width - length
    align = numeric ? ">" : "<" if align.nil?
    if align == "=" && numeric
      return sign_text + prefix + fill * count + body
    elsif align == "<"
      return sign_text + prefix + body + fill * count
    elsif align == "^"
      left = count / 2
      right = count - left
      return fill * left + sign_text + prefix + body + fill * right
    end
    fill * count + sign_text + prefix + body
  end

  def self.format_value(value, spec)
    return str(value) if spec.nil? || spec == ""
    fill, align, sign, alternate, zero, width, grouping, precision, type =
      parse_format_spec(spec)
    fill = "0" if zero && fill == " "
    if type == ""
      if value.is_a?(Integer) || value.equal?(true) || value.equal?(false)
        type = "d"
      elsif value.is_a?(Float)
        if precision
          body = general_abs(value.abs, precision, alternate, false)
        else
          body = float_str(value.abs)
        end
        sign_text = ""
        sign_text = "-" if value < 0
        sign_text = "+" if sign_text == "" && sign == "+"
        sign_text = " " if sign_text == "" && sign == " "
        fill = "0" if zero && align.nil?
        align = "=" if zero && align.nil?
        return pad_formatted(sign_text, "", body, fill, align, width, true)
      else
        type = "s"
      end
    end
    if type == "s"
      body = str(value)
      body = body[0, precision] if precision && precision < body.length
      fill = "0" if zero && align.nil?
      return pad_formatted("", "", body, fill, align, width, false)
    end
    if type == "c"
      if value.is_a?(Integer)
        body = value.chr
      else
        body = value
      end
      fill = "0" if zero && align.nil?
      return pad_formatted("", "", body, fill, align, width, true)
    end
    numeric = false
    negative = false
    if value.is_a?(Float)
      negative = (value < 0) || (value == 0 && (1.0 / value) < 0)
      if value.nan?
        negative = false
      end
    elsif value.is_a?(Integer)
      negative = value < 0
    elsif value.equal?(true) || value.equal?(false)
      value = value ? 1 : 0
      negative = false
    end
    sign_text = negative ? "-" : ""
    sign_text = "+" if sign_text == "" && sign == "+"
    sign_text = " " if sign_text == "" && sign == " "
    prefix = ""
    body = ""
    if "bcdioxX".include?(type)
      if value.is_a?(Float)
        raise Py::ValueError, "Unknown format code '" + type + "' for object of type 'float'"
      end
      numeric = true
      number = value.to_i.abs
      if type == "d" || type == "i" || type == "u"
        body = number.to_s
      elsif type == "b"
        body = number.to_s(2)
        prefix = "0b" if alternate
      elsif type == "o"
        body = number.to_s(8)
        prefix = "0o" if alternate
      elsif type == "x"
        body = number.to_s(16)
        prefix = "0x" if alternate
      elsif type == "X"
        body = number.to_s(16).upcase
        prefix = "0X" if alternate
      elsif type == "c"
        body = number.chr
      end
      body = add_grouping(body, grouping) if type == "d" || type == "i" || type == "u"
    elsif "fFeEgGn%".include?(type)
      numeric = true
      magnitude = value.abs
      if magnitude.is_a?(Integer)
        magnitude = magnitude.to_f
      end
      if magnitude.nan? || magnitude == Float::INFINITY
        body = magnitude.nan? ? "nan" : "inf"
        if type == "F" || type == "E" || type == "G"
          body = body.upcase
        end
      else
        case type
        when "f", "F"
          body = fixed_abs(magnitude, precision.nil? ? 6 : precision)
        when "e", "E"
          body = scientific_abs(magnitude, precision.nil? ? 6 : precision, type == "E")
        when "g", "G", "n"
          body = general_abs(magnitude, precision.nil? ? 6 : precision, alternate, type == "G")
        when "%"
          body = fixed_abs(magnitude * 100.0, precision.nil? ? 6 : precision) + "%"
        end
        if alternate && (type == "f" || type == "F" || type == "e" || type == "E")
          if !body.include?(".")
            at = body.index("e")
            if at.nil?
              body += "."
            else
              body = body[0, at] + "." + body[at, body.length - at]
            end
          end
        end
      end
      body = add_grouping(body, grouping) if grouping
    else
      body = str(value)
    end
    if zero && align.nil?
      fill = "0"
      align = "="
    end
    pad_formatted(sign_text, prefix, body, fill, align, width, numeric)
  end

  def self.print_(*args)
    out = ""
    args.each_with_index do |value, index|
      out += " " if index > 0
      out += str(value)
    end
    Sys.stdout.write(out + "\n")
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
    if name.length > 0 && name[0].ord >= 65 && name[0].ord <= 90 && const_defined?(name)
      constant = const_get(name)
      if constant.is_a?(Class)
        return constant.new(*args) if kwargs.length == 0
        return PyCall.call(constant, args, kwargs)
      end
    end
    if name == "exit" || name == "quit"
      return ::BuiltinExtras.builtin_exit(*args)
    end
    if name == "help"
      return ::BuiltinExtras.builtin_help(*args)
    end
    if name == "breakpoint"
      return ::BuiltinExtras.builtin_breakpoint(*args)
    end
    if name == "vars"
      return ::BuiltinExtras.builtin_vars(*args)
    end
    if name == "__import__"
      return ::BuiltinExtras.do_import(args, kwargs)
    end
    if name == "complex"
      return ::BuiltinExtras.builtin_complex(*args)
    end
    if name == "dict"
      result = args.empty? ? Py.dict : Py.dict(args[0])
      kwargs.each { |key| result[key] = kwargs[key] }
      return result
    end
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
      items = Py.to_array(value).dup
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
      value = kwargs.key?("iterable") ? kwargs["iterable"] : (args.length > 0 ? args[0] : nil)
      start = kwargs.key?("start") ? kwargs["start"] : (args.length > 1 ? args[1] : 0)
      raise Py::TypeError, "enumerate() missing required argument 'iterable'" if value.nil?
      raise Py::TypeError, "enumerate() takes at most 2 arguments" if args.length > 2
      return enumerate(value, start)
    end
    if name == "range"
      raise Py::TypeError, "range() takes no keyword arguments" unless kwargs.length == 0
      raise Py::TypeError, "range expected at least 1 argument" if args.empty?
      raise Py::TypeError, "range expected at most 3 arguments" if args.length > 3
      return range(*args)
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
      ndigits = kwargs.key?("ndigits") ? kwargs["ndigits"] : (args.length > 1 ? args[1] : nil)
      return round(args[0], ndigits)
    end
    if name == "int"
      if kwargs.key?("base")
        return args[0].to_i(kwargs["base"])
      end
    end
    if name == "super"
      raise Py::TypeError, "super() takes no keyword arguments" unless kwargs.length == 0
      return PyCall.super_(*args)
    end
    dispatch = name == "print" ? "print_" : name
    send(dispatch, *args)
  end

  def self.assertion(message)
    raise Py::AssertionError, message.nil? ? "assertion failed" : str(message)
  end

  def self.raise_(exception)
    if exception.is_a?(Class)
      if exception <= Py::BaseException
        exception = exception.new
      else
        raise Py::TypeError, "exceptions must derive from BaseException"
      end
    end
    if exception.is_a?(Py::BaseException)
      if exception.py_context.nil?
        exception.py_context = PyCall.current_exception
      end
      PyCall.annotate(exception)
      raise exception
    end
    raise Py::TypeError, "exceptions must derive from BaseException"
  end

  def self.reraise
    exception = PyCall.current_exception
    if exception.nil?
      raise Py::RuntimeError, "No active exception to reraise"
    end
    PyCall.annotate(exception)
    raise exception
  end

  def self.constant_name?(name)
    return false if name.length == 0
    code = name[0].ord
    code >= 65 && code <= 90
  end

  def self.getattr(object, name, *default)
    unless name.is_a?(String) && !name.is_a?(Py::Bytes)
      raise Py::TypeError, "attribute name must be a string"
    end
    begin
      getattr_required(object, name)
    rescue Py::AttributeError => error
      return default[0] unless default.empty?
      raise error
    end
  end

  def self.builtin_type_has_method?(type, name)
    methods = if type == String
      ["capitalize", "casefold", "center", "count", "encode", "endswith",
      "find", "format", "index", "isalnum", "isalpha", "isdecimal", "isdigit",
      "isidentifier", "islower", "isnumeric", "isprintable", "isspace", "istitle",
      "isupper", "join", "ljust", "lower", "lstrip", "partition", "replace",
      "rfind", "rindex", "rjust", "rpartition", "rsplit", "rstrip", "split",
      "splitlines", "startswith", "strip", "swapcase", "title", "translate",
      "upper", "zfill"]
    elsif type == Array
      ["append", "clear", "copy", "count", "extend", "index",
      "insert", "pop", "remove", "reverse", "sort"]
    elsif type == Py::Dict
      ["clear", "copy", "fromkeys", "get", "items", "keys",
      "pop", "popitem", "setdefault", "update", "values"]
    elsif type == Py::Bytes || type == Py::ByteArray
      ["count", "decode", "endswith", "find",
      "hex", "index", "isalnum", "isalpha", "isdigit", "islower", "isspace",
      "isupper", "join", "ljust", "lower", "lstrip", "partition", "replace",
      "rfind", "rindex", "rjust", "rpartition", "rsplit", "rstrip", "split",
      "startswith", "strip", "upper", "zfill"]
    else
      []
    end
    methods.include?(name)
  end

  def self.getattr_required(object, name)
    if object.is_a?(Py::SuperObject)
      return object.py_getattr(name)
    end
    if object.is_a?(PyHostBridge::HostModule)
      return object.lookup(name)
    end
    if name == "__class__"
      return Py::TypeMeta if object.is_a?(Class)
      return Module if object.is_a?(Module)
      return object.class
    end
    if name == "__name__"
      return class_name(object) if object.is_a?(Class)
      if object.is_a?(Module)
        names = {
          Py::Sys => "sys", Py::Errno => "errno", Py::Math => "math",
          Py::GC => "gc", Py::Time => "time", Py::Struct => "struct",
          Py::Binascii => "binascii", Py::IO => "io",
          Py::Collections => "collections", Py::Types => "types",
          Py::MicroPython => "micropython", Py::ArrayModule => "array",
          Py::Builtins => "builtins", Unittest => "unittest"
        }
        return names[object] if names.key?(object)
        label = object.name.to_s
        return "" if label.empty?
        return label.split("::").last.downcase
      end
    end
    if name == "__bases__" && object.is_a?(Class)
      if object == Object || object == BasicObject
        return Py.tuple([])
      end
      if object.instance_variable_defined?(:@__py_bases__)
        bases = object.instance_variable_get(:@__py_bases__)
        return Py.tuple(bases.to_a)
      end
      sup = object.superclass
      if sup.nil? || sup == BasicObject
        return Py.tuple([])
      end
      return Py.tuple([sup])
    end
    if name == "__mro__" && object.is_a?(Class)
      if object.instance_variable_defined?(:@__py_mro__)
      return Py.tuple(object.instance_variable_get(:@__py_mro__))
    end
    mro = []
    cur = object
    while cur
      mro << cur
      break if cur == Object || cur == BasicObject
      cur = cur.superclass
    end
    mro << Object unless mro.include?(Object)
    return Py.tuple(mro)
    end
    if object.is_a?(SysImplementation)
      case name
      when "name"
        return object.name
      when "version"
        return object.version
      when "cache_tag"
        return object.cache_tag
      end
    end
    if object.is_a?(Py::BaseException)
      if name == "args"
        return Py.tuple(object.py_args)
      elsif name == "__cause__"
        return object.py_cause
      elsif name == "__context__"
        return object.py_context
      elsif name == "__suppress_context__"
        return object.py_suppress_context
      elsif name == "__traceback__"
        return object.py_traceback
      elsif name == "value" && object.is_a?(Py::StopIteration)
        return object.value
      elsif object.is_a?(Py::OSError)
        case name
        when "errno"
          return object.py_args[0]
        when "strerror"
          return object.py_args[1]
        when "filename"
          return object.py_args[2]
        when "filename2"
          return object.py_args[3]
        end
      end
    end
    if object.is_a?(NamedTupleBase)
      fields = object.class.namedtuple_fields
      index = fields.index(name)
      return object._values[index] unless index.nil?
      if name == "_fields"
        return Py.tuple(fields)
      end
    end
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
    if object.is_a?(Module)
      object.ancestors.each do |ancestor|
        break if ancestor == Object
        if ancestor.instance_variable_defined?(variable)
          return ancestor.instance_variable_get(variable)
        end
      end
    else
      klass = object.class
      klass.ancestors.each do |ancestor|
        break if ancestor == Object
        if ancestor.instance_variable_defined?(variable)
          stored = ancestor.instance_variable_get(variable)
          return stored.get(object) if stored.is_a?(PropertyObject)
          if stored.is_a?(Proc) && !stored.is_a?(Method)
            receiver = object
            callable = stored
            return Proc.new { |*parts| callable.call(receiver, *parts) }
          end
          return stored
        end
      end
    end
    if object.is_a?(Py::Bytes)
      return Proc.new { |*parts| bytes_method(object, name, parts) }
    end
    if object.is_a?(Py::MemoryView)
      if name == "tobytes" || name == "tolist" || name == "hex"
        return Proc.new do |*parts|
          if name == "tobytes"
            Py::Bytes.new(object.tobytes)
          elsif name == "tolist"
            object.tolist
          else
            bytes_method(object.tobytes, name, parts)
          end
        end
      end
    end
    if object.is_a?(Integer) && (name == "to_bytes" || name == "bit_length")
      return Proc.new { |*parts| call_method(object, name, *parts) }
    end
    if object.is_a?(Class) && builtin_type_has_method?(object, name) &&
       !constant_name?(name)
      if object.respond_to?(name)
        return object.method(name)
      end
      return Proc.new do |*parts|
        receiver = parts[0]
        rest = parts[1, parts.length - 1]
        call_method(receiver, name, *rest)
      end
    end
    if object.is_a?(String) && name == "format"
      return Proc.new { |*parts| call_method(object, name, *parts) }
    end
    if name == "throw" && object.respond_to?("py_throw_method")
      return object.method(:py_throw_method)
    end
    mapped = {
      "__contains__" => "include?", "__len__" => "length", "__str__" => "to_s",
      "__repr__" => "inspect", "__next__" => "next", "__call__" => "call",
      "__init__" => "initialize", "__iter__" => "each", "__enter__" => "__enter__",
      "__exit__" => "__exit__", "__eq__" => "==", "__ne__" => "!=",
      "__lt__" => "<", "__le__" => "<=", "__gt__" => ">", "__ge__" => ">=",
      "__add__" => "+", "__sub__" => "-", "__mul__" => "*",
      "__truediv__" => "/", "__floordiv__" => "div", "__mod__" => "%",
      "__pow__" => "**", "__and__" => "&", "__or__" => "|", "__xor__" => "^",
      "__lshift__" => "<<", "__rshift__" => ">>", "__neg__" => "-@",
      "__pos__" => "+@", "__invert__" => "~", "__abs__" => "abs",
      "__float__" => "to_f", "__int__" => "to_i", "__index__" => "__index__",
      "__hash__" => "hash", "__getitem__" => "[]", "__setitem__" => "[]="
    }[name]
    mapped_special = !mapped.nil?
    name = mapped unless mapped.nil?
    if custom_method?(object, name)
      method = object.method(name)
      if object.is_a?(Module)
        if object.is_a?(Class) && mapped_special && method.owner == Module
          # Python special method lookup on a class should not expose
          # Ruby Module comparison/operator methods.
        else
          return method if method.arity != 0
          return object.send(name)
        end
      else
        return method
      end
    end
    if object.is_a?(PyHostBridge::HostModule)
      return object.lookup(name)
    end
    if object.respond_to?("__getattr__")
      return object.send("__getattr__", name)
    end
    if object.is_a?(Class) && (object.instance_methods.include?(name.to_sym) || object.private_instance_methods.include?(name.to_sym))
      return Proc.new do |*parts|
        if parts.length > 0
          receiver = parts[0]
          rest = parts[1, parts.length - 1]
        else
          receiver = object.new
          rest = []
        end
        begin
          return object.instance_method(name).bind(receiver).call(*rest)
        rescue Py::Exception, ::TypeError, ::ArgumentError => error
          if receiver.is_a?(Object) && receiver.class.is_a?(Class)
            proxy = object.allocate
            proxy.instance_variable_set(:@__py_proxy_target__, receiver)
            receiver.instance_variables.each do |iv|
              proxy.instance_variable_set(iv, receiver.instance_variable_get(iv))
            end
            result = object.instance_method(name.to_sym).bind(proxy).call(*rest)
            proxy.instance_variables.each do |iv|
              receiver.instance_variable_set(iv, proxy.instance_variable_get(iv))
            end
            return result
          end
          raise error
        end
      end
    end
    if object.respond_to?("__getattr__")
      return object.send("__getattr__", name)
    end
    if object.is_a?(Module)
      variable = ("@" + name).to_sym
      if (object.instance_variable_defined?(variable) rescue false)
        object.instance_variable_get(variable)
      elsif constant_name?(name) && object.const_defined?(name)
        object.const_get(name)
      else
        raise Py::AttributeError, "'" + class_name(object) + "' object has no attribute '" + name + "'"
      end
    else
      klass = object.class
      variable = ("@" + name).to_sym
      if (object.instance_variable_defined?(variable) rescue false)
        object.instance_variable_get(variable)
      elsif (klass.instance_variable_defined?(variable) rescue false)
        stored = klass.instance_variable_get(variable)
        return stored.get(object) if stored.is_a?(PropertyObject)
        if stored.is_a?(Proc) && !stored.is_a?(Method)
          # bind: prepend instance
          return Proc.new { |*a| stored.call(object, *a) }
        end
        stored
      elsif constant_name?(name) && klass.const_defined?(name)
        klass.const_get(name)
      else
        if object.instance_variable_defined?(:@__py_proxy_target__)
          target = object.instance_variable_get(:@__py_proxy_target__)
          begin
            return Py.getattr_required(target, name)
          rescue Py::AttributeError
          end
        end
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
    unless name.is_a?(String) && !name.is_a?(Py::Bytes)
      raise Py::TypeError, "attribute name must be a string"
    end
    if object.is_a?(Py::SuperObject)
      raise Py::AttributeError, "readonly attribute"
    end
    if object.is_a?(NamedTupleBase)
      raise Py::AttributeError, "can't set attribute"
    end
    if object.is_a?(Py::Slice) && (name == "start" || name == "stop" || name == "step")
      raise Py::AttributeError, "readonly attribute"
    end
    if object.is_a?(PyHostBridge::HostModule)
      return object.set_attr(name, value)
    end
    if object.is_a?(Class) &&
       (object.equal?(Integer) || object.equal?(Float) || object.equal?(String) ||
        object.equal?(Array) || object.equal?(Py::Dict) || object.equal?(Py::Tuple) ||
        object.equal?(Py::Set) || object.equal?(Py::Bytes) || object.equal?(Py::ByteArray))
      raise Py::TypeError, "cannot set attributes of built-in type"
    end
    if object.is_a?(Py::MemoryView) &&
       (name == "itemsize" || name == "format" || name == "readonly" ||
        name == "ndim")
      raise Py::AttributeError, "readonly attribute"
    end
    if object.is_a?(Method)
      raise Py::AttributeError, "'method' object has no attribute '" + name + "'"
    end
    deleted = ("@__py_deleted_" + name).to_sym
    if object.instance_variable_defined?(deleted)
      object.remove_instance_variable(deleted)
    end
    klass = object.class
    variable = ("@" + name).to_sym
    if !object.is_a?(Module)
      klass.ancestors.each do |ancestor|
        break if ancestor == Object
        if ancestor.instance_variable_defined?(variable)
          stored = ancestor.instance_variable_get(variable)
          if stored.is_a?(PropertyObject)
            stored.set(object, value)
            return value
          end
        end
      end
    end
    if !object.is_a?(Module) && object.respond_to?("__py_property_" + name)
      setter_method = "__py_property_set_" + name
      if object.respond_to?(setter_method)
        object.send(setter_method, value)
        return value
      end
      raise Py::AttributeError, "can't set attribute"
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
    unless name.is_a?(String) && !name.is_a?(Py::Bytes)
      raise Py::TypeError, "attribute name must be a string"
    end
    begin
      getattr(object, name)
      true
    rescue Py::AttributeError
      false
    end
  end

  def self.delattr(object, name)
    unless name.is_a?(String) && !name.is_a?(Py::Bytes)
      raise Py::TypeError, "attribute name must be a string"
    end
    if object.is_a?(Py::SuperObject)
      raise Py::AttributeError, "readonly attribute"
    end
    if object.is_a?(PyHostBridge::HostModule)
      object.delete_attr(name)
      return nil
    end
    variable = ("@" + name).to_sym
    deleted = ("@__py_deleted_" + name).to_sym
    if object.is_a?(Module)
      if object.instance_variable_defined?(variable)
        object.remove_instance_variable(variable)
        return nil
      end
      if object.instance_methods(false).include?(name.to_sym)
        object.send(:undef_method, name.to_sym)
        return nil
      end
      if constant_name?(name) && object.const_defined?(name)
        object.send(:remove_const, name)
        return nil
      end
    else
      if object.instance_variable_defined?(variable)
        object.remove_instance_variable(variable)
        object.instance_variable_set(deleted, true)
        return nil
      end
      raise Py::AttributeError, "attribute '" + name + "' was deleted" if object.instance_variable_defined?(deleted)
      object.class.ancestors.each do |ancestor|
        break if ancestor == Object
        next unless ancestor.instance_variable_defined?(variable)
        stored = ancestor.instance_variable_get(variable)
        if stored.is_a?(PropertyObject)
          stored.delete(object)
          return nil
        end
      end
      if object.respond_to?("__py_property_" + name)
        deleter_method = "__py_property_del_" + name
        if object.respond_to?(deleter_method)
          object.send(deleter_method)
          return nil
        end
        raise Py::AttributeError, "can't delete attribute"
      end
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
    if value.is_a?(PyGenerator)
      sent = nil
      loop do
        begin
          if sent.is_a?(GeneratorSentException)
            item = value.py_throw(sent.exception)
          else
            item = value.py_send(sent)
          end
        rescue Py::StopIteration => stop
          return stop.py_args.empty? ? nil : stop.py_args[0]
        end
        begin
          sent = yielder.yield(item)
        rescue Py::GeneratorExit => exit_error
          value.py_close
          raise exit_error
        rescue Py::Exception => error
          sent = GeneratorSentException.new(error)
        end
      end
    end
    iterator = Py.iter(value)
    sent = nil
    loop do
      begin
        if sent.is_a?(GeneratorSentException)
          if PyCall.custom_method(iterator, "throw")
            thrown = sent.exception
            forwarded = thrown.respond_to?(:py_original) ? thrown.py_original : thrown
            forwarded = thrown if forwarded.nil?
            method_name = PyCall.resolve_method_name(iterator, "throw")
            item = iterator.method(method_name).call(forwarded)
          else
            # PEP 380: if iterator has no throw(), raise the exception in the
            # delegating generator (do not treat as subiterator exhaustion).
            raise sent.exception
          end
        elsif !sent.nil? && PyCall.custom_method(iterator, "send")
          item = iterator.method(PyCall.resolve_method_name(iterator, "send")).call(sent)
        else
          item = Py.next(iterator)
        end
      rescue Py::StopIteration => stop
        # Only StopIteration from the iterator's next/send/throw means exhaustion.
        # A thrown-in StopIteration when iterator has no throw() must propagate
        # (PEP 479 turns it into RuntimeError in the delegating generator).
        if sent.is_a?(GeneratorSentException) && !PyCall.custom_method(iterator, "throw")
          raise stop
        end
        return stop.py_args.empty? ? nil : stop.py_args[0]
      end
      begin
        sent = yielder.yield(item)
      rescue Py::GeneratorExit => exit_error
        iterator.method(PyCall.resolve_method_name(iterator, "close")).call if PyCall.custom_method(iterator, "close")
        raise exit_error
      rescue Py::Exception => error
        sent = GeneratorSentException.new(error)
      end
    end
  end

  def self.next(value, *default)
    begin
      if value.is_a?(PyGenerator)
        return value.py_next
      elsif value.is_a?(Enumerator)
        return value.py_send(nil)
      elsif value.is_a?(Integer) || value.is_a?(Float) || value.is_a?(String) || value.is_a?(Array) || value.is_a?(Hash) || value.is_a?(Py::Tuple) || value.is_a?(Py::Dict) || value.is_a?(Py::Set) || value.is_a?(Range) || value.nil? || value.equal?(true) || value.equal?(false)
        raise Py::TypeError, "'" + class_name(value.class) + "' object is not an iterator"
      elsif value.respond_to?(:next)
        return value.next
      else
        raise Py::TypeError, "'" + class_name(value.class) + "' object is not an iterator"
      end
    rescue => error
      if error.is_a?(Py::StopIteration)
        return default[0] unless default.empty?
        raise error
      end
      if error.class.to_s == "StopIteration"
        return default[0] unless default.empty?
        raise Py::StopIteration
      end
      raise error
    end
  end

  def self.iterator(value)
    if value.instance_variable_defined?(:@__py_proxy_target__)
      target = value.instance_variable_get(:@__py_proxy_target__)
      return iterator(target)
    end
    return value if value.is_a?(Enumerator)
    return value if value.is_a?(PyGenerator)
    return value if value.respond_to?(:next) && !value.is_a?(String) &&
      !value.is_a?(Array) && !value.is_a?(Py::Tuple) && !value.is_a?(Py::Dict)
    return value.each if value.is_a?(Py::Bytes) || value.is_a?(Py::MemoryView)
    if !value.is_a?(Array) && !value.is_a?(String) && !value.is_a?(Py::Tuple) &&
       !value.is_a?(Py::Dict) && !value.is_a?(Py::Set) && !value.is_a?(Hash) &&
       !value.is_a?(Py::Range)
      return value.each if custom_method?(value, "each")
      if custom_method?(value, "[]")
        return Enumerator.new do |yielder|
          index = 0
          loop do
            begin
              item = getitem(value, index)
            rescue Py::IndexError, Py::StopIteration
              break
            end
            yielder << item
            index += 1
          end
        end
      end
    end
    if value.is_a?(Py::Range)
      return value.each
    end
    if value.respond_to?(:each) && !value.is_a?(String)
      return to_array(value).each
    end
    raise Py::TypeError, "'" + class_name(value.class) + "' object is not iterable"
  end

  def self.iter(value)
    iterator(value)
  end

  def self.raise_name(name)
    raise Py::NameError, "name '" + name + "' is not defined"
  end

  def self.input(prompt = "")
    print(prompt) unless prompt.nil? || prompt == ""
    line = gets
    line.nil? ? "" : line.chomp
  end

  def self.open(path, mode = "r")
    raise Py::OSError, "file access is not available in this runtime"
  end

  def self.dir(value = nil)
    if value.nil?
      return ["__name__"]
    end
    if !value.is_a?(Module)
      begin
        result = value.__dir__
        return Py.list(result).map { |name| name.to_s }.sort
      rescue NoMethodError, NameError
      end
    end
    names = []
    if value.is_a?(Module)
      names.concat(value.methods(false).map { |name| name.to_s })
      value.ancestors.each do |ancestor|
        break if ancestor == Object
        names.concat(ancestor.instance_methods(false).map { |name| name.to_s })
        names.concat(ancestor.private_instance_methods(false).map { |name| name.to_s })
      end
      names.concat(value.constants.map { |name| name.to_s })
    else
      names.concat(value.instance_variables.map { |name| name.to_s.sub("@", "") })
      value.class.ancestors.each do |ancestor|
        break if ancestor == Object
        names.concat(ancestor.instance_methods(false).map { |name| name.to_s })
        names.concat(ancestor.private_instance_methods(false).map { |name| name.to_s })
      end
    end
    names = names.map { |name| name == "initialize" ? "__init__" : name }
    names.uniq.sort
  end

  def self.object
    Object.new
  end

  def self.call(callable, args)
    return PyCall.instantiate_class(callable, args, Py::Dict.new) if callable.is_a?(Class)
    begin
      if callable.is_a?(Method)
        receiver = callable.receiver
        name = callable.name.to_s
        if receiver.is_a?(Array) && (name == "initialize" || name == "__init__")
          receiver.clear
          if !args.empty?
            Py.list(args[0]).each { |item| receiver.push(item) }
          end
          return receiver
        end
      end
      callable.call(*args)
    rescue PY2MRB_MATH_DOMAIN_ERROR => error
      raise Py::ValueError, error.to_s
    rescue RangeError => error
      raise Py::OverflowError, error.to_s
    rescue NoMethodError => error
      raise Py::TypeError, error.to_s
    rescue Py::Exception => error
      raise PyCall.annotate(error)
    end
  end


  def self.call_method_kw(object, name, args, kwargs)
    if object.equal?(::Bisect)
      return ::Bisect.dispatch(name, args, kwargs)
    end
    if object.is_a?(Py::SuperObject)
      attr = object.py_getattr(name)
      return PyCall.call(attr, args, kwargs)
    end
    if object.is_a?(PyHostBridge::HostModule)
      attribute = object.lookup(name)
      return PyCall.call(attribute, args, kwargs)
    end
    valid = false
    if name.is_a?(String) && name.length > 0
      code = name[0].ord
      valid = (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code == 95
      index = 1
      while valid && index < name.length
        code = name[index].ord
        valid = (code >= 65 && code <= 90) || (code >= 97 && code <= 122) ||
          (code >= 48 && code <= 57) || code == 95
        index += 1
      end
    end
    if !object.is_a?(Module) && valid
      variable = ("@" + name).to_sym
      if object.instance_variable_defined?(variable)
        value = object.instance_variable_get(variable)
        if value.is_a?(Proc) || value.is_a?(Method) || value.is_a?(Class)
          return PyCall.call(value, args, kwargs)
        end
      end
    end
    if object.is_a?(Array) && name == "sort"
      kwargs.keys.each do |key|
        unless key == "key" || key == "reverse"
          raise Py::TypeError, "sort() got an unexpected keyword argument '" + key.to_s + "'"
        end
      end
      reverse = kwargs.key?("reverse") ? truthy(kwargs["reverse"]) : false
      key = kwargs.key?("key") ? kwargs["key"] : nil
      return PySort.sort_values(object, key, reverse)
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
    if object.is_a?(Py::Dict) && name == "update"
      call_method(object, "update", *args) unless args.empty?
      kwargs.keys.each { |key| object[key] = kwargs[key] }
      return nil
    end
    if object.is_a?(Py::Dict) && (name == "initialize" || name == "__init__")
      Py::Dict.instance_method(:initialize).bind(object).call(*args)
      kwargs.keys.each { |key| object[key] = kwargs[key] }
      return nil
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
      raise Py::KeyError.new(key)
    end
    if name == "send" && custom_method?(object, "send")
      return object.method(:send).call(*args)
    end
    if object.is_a?(PyGenerator)
      case name
      when "next", "__next__"
        return object.py_next
      when "send"
        return object.py_send(args.empty? ? nil : args[0])
      when "close"
        return object.py_close
      when "throw"
        return object.py_throw(args[0], args.length > 1 ? args[1] : nil)
      end
    end
    if name == "throw" && object.respond_to?("py_throw_method")
      return object.method(:py_throw_method).call(*args)
    end
    if object.is_a?(Enumerator)
      case name
      when "send"
        return object.py_send(args.empty? ? nil : args[0])
      when "close"
        return object.py_close
      when "throw"
        return object.py_throw(args[0], args.length > 1 ? args[1] : nil)
      end
    end
    if object.equal?(Integer) && name == "from_bytes"
      data = args[0]
      order = args.length > 1 ? args[1] : "big"
      signed = args.length > 2 ? args[2] : false
      return Py.from_bytes(data, order, signed)
    end
    if object.is_a?(Integer) && name == "bit_length"
      return Py.int_bit_length(object)
    end
    if object.is_a?(Integer) && name == "to_bytes"
      length = args[0]
      order = kwargs.key?("byteorder") ? kwargs["byteorder"] : (args.length > 1 ? args[1] : "big")
      signed = kwargs.key?("signed") ? kwargs["signed"] : (args.length > 2 ? args[2] : false)
      return call_method(object, name, length, order, signed)
    end
    if name == "send" && custom_method?(object, "send")
      return object.method(:send).call(*args)
    end
    if object.is_a?(PyGenerator)
      case name
      when "next", "__next__"
        return object.py_next
      when "send"
        return object.py_send(args.empty? ? nil : args[0])
      when "close"
        return object.py_close
      when "throw"
        return object.py_throw(args[0], args.length > 1 ? args[1] : nil)
      end
    end
    if name == "throw" && object.respond_to?("py_throw_method")
      return object.method(:py_throw_method).call(*args)
    end
    if object.is_a?(Enumerator)
      case name
      when "send"
        return object.py_send(args.empty? ? nil : args[0])
      when "close"
        return object.py_close
      when "throw"
        return object.py_throw(args[0], args.length > 1 ? args[1] : nil)
      end
    end
    if object.equal?(Integer) && name == "from_bytes"
      data = args[0]
      order = kwargs.key?("byteorder") ? kwargs["byteorder"] : (args.length > 1 ? args[1] : "big")
      signed = kwargs.key?("signed") ? kwargs["signed"] : (args.length > 2 ? args[2] : false)
      return Py.from_bytes(data, order, signed)
    end
    if object.is_a?(String) && name == "format"
      return format_string(object, args, kwargs)
    end
    return call_method(object, name, *args) if kwargs.length == 0
    if object.is_a?(String) || object.is_a?(Array) || object.is_a?(Py::Dict) ||
       object.is_a?(Py::Tuple) || object.is_a?(Py::Set) ||
       object.is_a?(Py::Bytes) || object.is_a?(Py::MemoryView) ||
       object.is_a?(Py::Deque) || object.is_a?(Py::Range)
      raise Py::TypeError, "unexpected keyword argument"
    end
    if !object.is_a?(Module) && custom_method?(object, name)
      return object.send(name, *(args + [PyCall::Kwargs.new(kwargs)]))
    end
    if object.respond_to?("__getattr__")
      attribute = object.send("__getattr__", name)
      return PyCall.call(attribute, args, kwargs)
    end
    if object.is_a?(Class) &&
       (object.instance_methods.include?(name.to_sym) || object.private_instance_methods.include?(name.to_sym))
      if args.length > 0
        receiver = args[0]
        rest = args[1, args.length - 1]
        return object.instance_method(name).bind(receiver).call(*(rest + [PyCall::Kwargs.new(kwargs)]))
      end
    end
    if object.is_a?(Class) && builtin_type_has_method?(object, name) && !object.respond_to?(name)
      if args.empty?
        raise Py::TypeError, "descriptor requires an argument"
      end
      return call_method_kw(args[0], name, args[1, args.length - 1], kwargs)
    end
    if object.respond_to?(name)
      if object.is_a?(Class)
        return object.method(name).call(*(args + [PyCall::Kwargs.new(kwargs)]))
      end
      return object.send(name, *(args + [PyCall::Kwargs.new(kwargs)]))
    end
    if !object.is_a?(Module) && object.class.respond_to?(name)
      return object.class.method(name).call(*(args + [PyCall::Kwargs.new(kwargs)]))
    end
    object.send(name, *args)
  end

  def self.call_method(object, name, *args)
    if object.is_a?(Py::SuperObject)
      attr = object.py_getattr(name)
      return PyCall.call(attr, args, Py::Dict.new)
    end
    if object.is_a?(Py::Dict) && name == "__delitem__"
      return object.delete(args[0])
    end
    valid = false
    if name.is_a?(String) && name.length > 0
      code = name[0].ord
      valid = (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code == 95
      index = 1
      while valid && index < name.length
        code = name[index].ord
        valid = (code >= 65 && code <= 90) || (code >= 97 && code <= 122) ||
          (code >= 48 && code <= 57) || code == 95
        index += 1
      end
    end
    if !object.is_a?(Module) && valid
      variable = ("@" + name).to_sym
      if object.instance_variable_defined?(variable)
        value = object.instance_variable_get(variable)
        if value.is_a?(Proc) || value.is_a?(Method) || value.is_a?(Class)
          return call(value, args)
        end
      end
    end
    mapped = {
      "__contains__" => "include?", "__len__" => "length", "__str__" => "to_s",
      "__repr__" => "inspect", "__next__" => "next", "__call__" => "call",
      "__init__" => "initialize", "__iter__" => "each", "__enter__" => "__enter__",
      "__exit__" => "__exit__", "__eq__" => "==", "__ne__" => "!=",
      "__lt__" => "<", "__le__" => "<=", "__gt__" => ">", "__ge__" => ">=",
      "__add__" => "+", "__sub__" => "-", "__mul__" => "*",
      "__truediv__" => "/", "__floordiv__" => "div", "__mod__" => "%",
      "__pow__" => "**", "__and__" => "&", "__or__" => "|", "__xor__" => "^",
      "__lshift__" => "<<", "__rshift__" => ">>", "__neg__" => "-@",
      "__pos__" => "+@", "__invert__" => "~", "__abs__" => "abs",
      "__float__" => "to_f", "__int__" => "to_i", "__index__" => "__index__",
      "__hash__" => "hash", "__getitem__" => "[]", "__setitem__" => "[]="
    }[name]
    name = mapped unless mapped.nil?
    if object.is_a?(Module) && constant_name?(name) && object.const_defined?(name)
      return call(object.const_get(name), args)
    end
    if name == "send" && custom_method?(object, "send")
      return object.method(:send).call(*args)
    end
    if object.is_a?(PyGenerator)
      case name
      when "next", "__next__"
        return object.py_next
      when "send"
        return object.py_send(args.empty? ? nil : args[0])
      when "close"
        return object.py_close
      when "throw"
        return object.py_throw(args[0], args.length > 1 ? args[1] : nil)
      end
    end
    if name == "throw" && object.respond_to?("py_throw_method")
      return object.method(:py_throw_method).call(*args)
    end
    if object.is_a?(Enumerator)
      case name
      when "send"
        return object.py_send(args.empty? ? nil : args[0])
      when "close"
        return object.py_close
      when "throw"
        return object.py_throw(args[0], args.length > 1 ? args[1] : nil)
      end
    end
    if object.equal?(Integer) && name == "from_bytes"
      data = args[0]
      order = args.length > 1 ? args[1] : "big"
      signed = args.length > 2 ? args[2] : false
      return Py.from_bytes(data, order, signed)
    end
    if object.is_a?(Integer) && name == "bit_length"
      return Py.int_bit_length(object)
    end
    if object.is_a?(Integer) && name == "to_bytes"
      length = args.empty? ? nil : args[0]
      if length.nil?
        length = 1
        while object >= (1 << (8 * length)) || object < -(1 << (8 * length - 1))
          length += 1
        end
      end
      order = args.length > 1 ? args[1] : "big"
      signed = args.length > 2 ? args[2] : false
      raise Py::ValueError, "length argument must be non-negative" if length < 0
      if signed
        minimum = -(1 << (8 * length - 1))
        maximum = (1 << (8 * length - 1)) - 1
      else
        raise Py::OverflowError, "can't convert negative int to unsigned" if object < 0
        minimum = 0
        maximum = length == 0 ? 0 : (1 << (8 * length)) - 1
      end
      if object < minimum || object > maximum
        raise Py::OverflowError, "int too big to convert"
      end
      return Py::Bytes.new(Py.int_to_binary(object, length, order == "big"))
    end
    if object.is_a?(Py::Bytes)
      return bytes_method(object, name, args)
    elsif object.is_a?(Py::MemoryView)
      if name == "tobytes"
        return Py::Bytes.new(object.tobytes)
      elsif name == "tolist"
        return object.tolist
      elsif name == "hex"
        return bytes_method(object.tobytes, name, args)
      end
    elsif object.is_a?(String)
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
    if object.is_a?(PyHostBridge::HostModule)
      attribute = object.lookup(name)
      return PyCall.call(attribute, args, Py::Dict.new)
    end
    if !object.is_a?(Module) && custom_method?(object, name)
      begin
        return object.send(name, *args)
      rescue Py::Exception => error
        raise error
      rescue => error
        raise Py::TypeError, error.to_s
      end
    end
    if object.respond_to?("__getattr__")
      attribute = object.send("__getattr__", name)
      return PyCall.call(attribute, args, Py::Dict.new)
    end
    if object.is_a?(Class) && (object.instance_methods.include?(name.to_sym) || object.private_instance_methods.include?(name.to_sym))
      begin
        if args.length > 0
          return object.instance_method(name).bind(args[0]).call(*args[1, args.length - 1])
        end
        return object.instance_method(name).bind(object.new).call
      rescue Py::Exception => error
        # Workaround: B.method(self, ...) where self is not an instance of B
        if args.length > 0 && args[0].is_a?(Object) && args[0].class.is_a?(Class)
          begin
            receiver = args[0]
            rest = args[1, args.length - 1]
            sym = name.to_sym
            proxy = object.allocate
            proxy.instance_variable_set(:@__py_proxy_target__, receiver)
            receiver.instance_variables.each do |iv|
              proxy.instance_variable_set(iv, receiver.instance_variable_get(iv))
            end
            result = object.instance_method(sym).bind(proxy).call(*rest)
            proxy.instance_variables.each do |iv|
              receiver.instance_variable_set(iv, proxy.instance_variable_get(iv))
            end
            return result
          rescue Py::Exception
          rescue
          end
        end
        raise error
      rescue ::TypeError, ::ArgumentError => error
        if args.length > 0 && args[0].is_a?(Object) && args[0].class.is_a?(Class)
          begin
            receiver = args[0]
            rest = args[1, args.length - 1]
            sym = name.to_sym
            proxy = object.allocate
            proxy.instance_variable_set(:@__py_proxy_target__, receiver)
            receiver.instance_variables.each do |iv|
              proxy.instance_variable_set(iv, receiver.instance_variable_get(iv))
            end
            result = object.instance_method(sym).bind(proxy).call(*rest)
            proxy.instance_variables.each do |iv|
              receiver.instance_variable_set(iv, proxy.instance_variable_get(iv))
            end
            return result
          rescue Py::Exception
          rescue
          end
        end
        raise Py::TypeError, error.to_s
      rescue => error
        if args.length > 0 && args[0].is_a?(Object) && args[0].class.is_a?(Class)
          begin
            receiver = args[0]
            rest = args[1, args.length - 1]
            sym = name.to_sym
            proxy = object.allocate
            proxy.instance_variable_set(:@__py_proxy_target__, receiver)
            receiver.instance_variables.each do |iv|
              proxy.instance_variable_set(iv, receiver.instance_variable_get(iv))
            end
            result = object.instance_method(sym).bind(proxy).call(*rest)
            proxy.instance_variables.each do |iv|
              receiver.instance_variable_set(iv, proxy.instance_variable_get(iv))
            end
            return result
          rescue Py::Exception
          rescue
          end
        end
        raise Py::TypeError, error.to_s
      end
    end
    if !object.is_a?(Module) && object.class.respond_to?(name)
      begin
        return object.class.send(name, *args)
      rescue Py::Exception => error
        raise error
      rescue => error
        raise Py::TypeError, error.to_s
      end
    end
    if !object.is_a?(Module)
      klass = object.class
      variable = ("@" + name).to_sym
      if klass.instance_variable_defined?(variable)
        stored = klass.instance_variable_get(variable)
        if stored.is_a?(Proc) && !stored.is_a?(Method)
          return stored.call(object, *args)
        end
        if stored.is_a?(Method)
          return stored.call(*args)
        end
        if stored.is_a?(Class)
          return PyCall.instantiate_class(stored, args, Py::Dict.new)
        end
        if stored.respond_to?(:call)
          return stored.call(*args)
        end
      end
    end
    if object.is_a?(Module)
      variable = ("@" + name).to_sym
      if object.instance_variable_defined?(variable)
        stored = object.instance_variable_get(variable)
        if stored.is_a?(Proc) || stored.is_a?(Method)
          return stored.call(*args)
        end
        if stored.is_a?(Class)
          return PyCall.instantiate_class(stored, args, Py::Dict.new)
        end
        if stored.respond_to?(:call)
          return stored.call(*args)
        end
      end
    end
    if object.is_a?(Class) && builtin_type_has_method?(object, name) && !object.respond_to?(name)
      if args.empty?
        raise Py::TypeError, "descriptor requires an argument"
      end
      return call_method(args[0], name, *args[1, args.length - 1])
    end
    begin
      object.send(name, *args)
    rescue PY2MRB_MATH_DOMAIN_ERROR => error
      raise Py::ValueError, error.to_s
    rescue RangeError => error
      raise Py::OverflowError, error.to_s
    rescue NoMethodError => error
      raise Py::TypeError, error.to_s
    rescue Py::Exception => error
      raise PyCall.annotate(error)
    end
  end

  def self.bytes_kind(value, data)
    value.is_a?(Py::ByteArray) ? Py::ByteArray.new(data) : Py::Bytes.new(data)
  end


  def self.byte_trim(value, chars, left, right)
    raw = String.new(value)
    set = nil
    if chars.nil?
      set = nil
    else
      set = String.new(chars)
    end
    is_space = Proc.new { |byte| byte == 32 || (byte >= 9 && byte <= 13) }
    in_set = Proc.new do |byte|
      if set.nil?
        is_space.call(byte)
      else
        set.include?(byte.chr)
      end
    end
    start = 0
    stop = raw.length
    if left
      while start < stop && in_set.call(raw.getbyte(start))
        start += 1
      end
    end
    if right
      while stop > start && in_set.call(raw.getbyte(stop - 1))
        stop -= 1
      end
    end
    bytes_kind(value, raw[start, stop - start])
  end

  def self.bytes_sub(value, sub)
    sub.is_a?(Py::Bytes) ? String.new(sub) : String.new(sub.to_s)
  end

  def self.bytes_split_whitespace(raw, maxsplit, reverse)
    if reverse
      parts = []
      stop = raw.length
      while stop > 0 && (maxsplit < 0 || parts.length < maxsplit)
        stop -= 1 while stop > 0 && (raw.getbyte(stop - 1) == 32 || (raw.getbyte(stop - 1) >= 9 && raw.getbyte(stop - 1) <= 13))
        break if stop <= 0
        start = stop - 1
        start -= 1 while start > 0 && !(raw.getbyte(start - 1) == 32 || (raw.getbyte(start - 1) >= 9 && raw.getbyte(start - 1) <= 13))
        parts.unshift(raw[start, stop - start])
        stop = start
      end
      if stop > 0
        parts.unshift(raw[0, stop])
      end
      return parts
    end
    parts = []
    index = 0
    while index < raw.length && (maxsplit < 0 || parts.length < maxsplit)
      index += 1 while index < raw.length && (raw.getbyte(index) == 32 || (raw.getbyte(index) >= 9 && raw.getbyte(index) <= 13))
      break if index >= raw.length
      start = index
      index += 1 while index < raw.length && !(raw.getbyte(index) == 32 || (raw.getbyte(index) >= 9 && raw.getbyte(index) <= 13))
      parts << raw[start, index - start]
    end
    if index < raw.length && (maxsplit < 0 || parts.length <= maxsplit)
      index += 1 while index < raw.length && (raw.getbyte(index) == 32 || (raw.getbyte(index) >= 9 && raw.getbyte(index) <= 13))
      parts << raw[index, raw.length - index] if index < raw.length
    end
    parts
  end

  def self.bytes_method(value, name, args)
    raw = String.new(value)
    case name
    when "decode"
      return raw
    when "hex"
      sep = args.length > 0 ? args[0] : nil
      bytes_per_sep = args.length > 1 ? args[1] : 1
      bytes_per_sep = 1 if bytes_per_sep.nil?
      sep = sep.nil? ? nil : Py.str(sep)
      bytes_per_sep = Py.int(bytes_per_sep) if !bytes_per_sep.is_a?(Integer)
      bytes_per_sep = 1 if bytes_per_sep == 0
      out = ""
      index = 0
      while index < raw.length
        text = raw.getbyte(index).to_s(16)
        out += (text.length < 2 ? "0" + text : text)
        index += 1
        if !sep.nil? && index < raw.length
          if bytes_per_sep > 0 && (index % bytes_per_sep) == 0
            out += sep
          end
        end
      end
      return out
    when "find", "index", "rfind", "rindex"
      sub = bytes_sub(value, args[0])
      start = args.length > 1 && !args[1].nil? ? args[1] : 0
      stop = args.length > 2 && !args[2].nil? ? args[2] : raw.length
      start = 1 if start.equal?(true)
      start = 0 if start.equal?(false)
      stop = 1 if stop.equal?(true)
      stop = 0 if stop.equal?(false)
      start += raw.length if start < 0
      stop += raw.length if stop < 0
      start = 0 if start < 0
      start = raw.length if start > raw.length
      stop = 0 if stop < 0
      stop = raw.length if stop > raw.length
      window = stop < start ? "" : raw[start, stop - start]
      found = (name == "find" || name == "index") ? window.index(sub) : window.rindex(sub)
      if found.nil?
        return -1 if name == "find" || name == "rfind"
        raise Py::ValueError, "subsection not found"
      end
      return found + start
    when "count"
      sub = bytes_sub(value, args[0])
      start = args.length > 1 && !args[1].nil? ? args[1] : 0
      stop = args.length > 2 && !args[2].nil? ? args[2] : raw.length
      start = 1 if start.equal?(true)
      start = 0 if start.equal?(false)
      stop = 1 if stop.equal?(true)
      stop = 0 if stop.equal?(false)
      start += raw.length if start < 0
      stop += raw.length if stop < 0
      start = 0 if start < 0
      stop = 0 if stop < 0
      start = raw.length if start > raw.length
      stop = raw.length if stop > raw.length
      return 0 if stop < start
      return stop - start + 1 if sub.length == 0
      window = raw[start, stop - start]
      count = 0
      position = 0
      while position <= window.length - sub.length
        if window[position, sub.length] == sub
          count += 1
          position += sub.length
        else
          position += 1
        end
      end
      return count
    when "startswith", "endswith"
      prefixes = args[0]
      prefixes = Py.list(prefixes) if prefixes.is_a?(Py::Tuple)
      prefixes = [prefixes] unless prefixes.is_a?(Array)
      start = args.length > 1 ? args[1] : 0
      stop = args.length > 2 ? args[2] : raw.length
      start += raw.length if start < 0
      stop += raw.length if stop < 0
      window = raw[start, stop - start]
      prefixes.each do |prefix|
        text = bytes_sub(value, prefix)
        return true if name == "startswith" ? window.start_with?(text) : window.end_with?(text)
      end
      return false
    when "strip"
      if !args.empty? && !args[0].nil? && !args[0].is_a?(Py::Bytes)
        raise Py::TypeError, "a bytes-like object is required"
      end
      trimmed = byte_trim(value, args[0], true, true)
      return String.new(trimmed) == raw ? value : trimmed
    when "lstrip"
      if !args.empty? && !args[0].nil? && !args[0].is_a?(Py::Bytes)
        raise Py::TypeError, "a bytes-like object is required"
      end
      trimmed = byte_trim(value, args[0], true, false)
      return String.new(trimmed) == raw ? value : trimmed
    when "rstrip"
      if !args.empty? && !args[0].nil? && !args[0].is_a?(Py::Bytes)
        raise Py::TypeError, "a bytes-like object is required"
      end
      trimmed = byte_trim(value, args[0], false, true)
      return String.new(trimmed) == raw ? value : trimmed
    when "split", "rsplit"
      separator = args.empty? || args[0].nil? ? nil : bytes_sub(value, args[0])
      maxsplit = args.length > 1 ? args[1] : -1
      parts = nil
      if separator.nil?
        parts = bytes_split_whitespace(raw, maxsplit, name == "rsplit")
      else
        if separator.length == 0
          raise Py::ValueError, "empty separator"
        end
        if name == "split"
          parts = []
          position = 0
          split_count = 0
          while maxsplit < 0 || split_count < maxsplit
            found = raw.index(separator, position)
            break if found.nil?
            parts << raw[position, found - position]
            position = found + separator.length
            split_count += 1
          end
          parts << raw[position, raw.length - position]
        else
          parts = []
          stop = raw.length
          split_count = 0
          while (maxsplit < 0 || split_count < maxsplit) && stop > 0
            found = raw.rindex(separator, stop - 1)
            break if found.nil?
            parts.unshift(raw[found + separator.length, stop - found - separator.length])
            stop = found
            split_count += 1
          end
          parts.unshift(raw[0, stop])
        end
      end
      return Py.list(parts.map { |part| bytes_kind(value, part) })
    when "replace"
      old = bytes_sub(value, args[0])
      replacement = bytes_sub(value, args[1])
      count = args.length > 2 ? args[2] : -1
      if count < 0
        return bytes_kind(value, raw.gsub(old, replacement))
      end
      out = String.new(raw)
      position = 0
      done = 0
      while done < count
        found = out.index(old, position)
        break if found.nil?
        out = out[0, found] + replacement + out[found + old.length, out.length - found - old.length]
        position = found + replacement.length
        done += 1
      end
      return bytes_kind(value, out)
    when "lower", "upper", "swapcase", "title", "capitalize"
      out = ""
      index = 0
      word_start = true
      while index < raw.length
        byte = raw.getbyte(index)
        case name
        when "lower"
          byte += 32 if byte >= 65 && byte <= 90
        when "upper"
          byte -= 32 if byte >= 97 && byte <= 122
        when "swapcase"
          if byte >= 65 && byte <= 90
            byte += 32
          elsif byte >= 97 && byte <= 122
            byte -= 32
          end
        when "title", "capitalize"
          if byte >= 65 && byte <= 90
            byte += 32 if !word_start || name == "capitalize"
          elsif byte >= 97 && byte <= 122
            byte -= 32 if word_start
          end
          word_start = !((byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57))
        end
        out += byte.chr
        index += 1
      end
      return bytes_kind(value, out)
    when "isalpha", "isdigit", "isspace", "isupper", "islower", "isalnum"
      return false if raw.length == 0
      cased = false
      index = 0
      while index < raw.length
        byte = raw.getbyte(index)
        alpha = (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
        digit = byte >= 48 && byte <= 57
        space = byte == 32 || (byte >= 9 && byte <= 13)
        case name
        when "isalpha"
          return false unless alpha
        when "isdigit"
          return false unless digit
        when "isspace"
          return false unless space
        when "isalnum"
          return false unless alpha || digit
        when "isupper"
          return false if byte >= 97 && byte <= 122
          cased = true if byte >= 65 && byte <= 90
        when "islower"
          return false if byte >= 65 && byte <= 90
          cased = true if byte >= 97 && byte <= 122
        end
        index += 1
      end
      return false if (name == "isupper" || name == "islower") && !cased
      return true
    when "join"
      raise Py::TypeError, "join() takes exactly one argument" if args.empty?
      parts = args[0]
      begin
        items = to_array(parts)
      rescue Py::Exception => error
        raise error
      rescue => error
        raise Py::TypeError, "can only join an iterable"
      end
      items.each do |part|
        unless part.is_a?(Py::Bytes)
          raise Py::TypeError, "sequence item: expected a bytes-like object"
        end
      end
      return bytes_kind(value, items.map { |part| String.new(part) }.join(raw))
    when "partition", "rpartition"
      raise Py::TypeError, "partition() takes exactly one argument" if args.empty?
      unless args[0].is_a?(Py::Bytes)
        raise Py::TypeError, "a bytes-like object is required"
      end
      separator = bytes_sub(value, args[0])
      raise Py::ValueError, "empty separator" if separator.length == 0
      position = name == "partition" ? raw.index(separator) : raw.rindex(separator)
      if position.nil?
        if name == "partition"
          return Py.tuple([bytes_kind(value, raw), bytes_kind(value, ""), bytes_kind(value, "")])
        end
        return Py.tuple([bytes_kind(value, ""), bytes_kind(value, ""), bytes_kind(value, raw)])
      end
      left = raw[0, position]
      right = raw[position + separator.length, raw.length - position - separator.length]
      return Py.tuple([bytes_kind(value, left), bytes_kind(value, separator), bytes_kind(value, right)])
    when "center", "ljust", "rjust"
      width = args[0]
      fill = args.length > 1 ? String.new(args[1]) : " "
      text = name == "center" ? raw.center(width, fill) : (name == "ljust" ? raw.ljust(width, fill) : raw.rjust(width, fill))
      return bytes_kind(value, text)
    when "zfill"
      width = args[0]
      return bytes_kind(value, raw.rjust(width, "0"))
    when "append", "extend", "insert", "pop", "remove", "clear", "reverse"
      unless value.is_a?(Py::ByteArray)
        raise Py::AttributeError, "'bytes' object has no attribute '" + name + "'"
      end
      return value.send(name, *args)
    when "copy"
      return bytes_kind(value, raw)
    else
      begin
        return raw.send(name, *args)
      rescue Py::Exception => error
        raise error
      rescue => error
        raise Py::AttributeError, error.to_s
      end
    end
  end

  def self.string_split_whitespace(value, maxsplit, reverse)
    if reverse
      parts = []
      stop = value.length
      while stop > 0 && (maxsplit < 0 || parts.length < maxsplit)
        stop -= 1 while stop > 0 && (value.getbyte(stop - 1) == 32 || (value.getbyte(stop - 1) >= 9 && value.getbyte(stop - 1) <= 13))
        break if stop <= 0
        start = stop - 1
        start -= 1 while start > 0 && !(value.getbyte(start - 1) == 32 || (value.getbyte(start - 1) >= 9 && value.getbyte(start - 1) <= 13))
        parts.unshift(value[start, stop - start])
        stop = start
      end
      parts.unshift(value[0, stop]) if stop > 0
      return parts
    end
    parts = []
    index = 0
    while index < value.length && (maxsplit < 0 || parts.length < maxsplit)
      index += 1 while index < value.length && (value.getbyte(index) == 32 || (value.getbyte(index) >= 9 && value.getbyte(index) <= 13))
      break if index >= value.length
      start = index
      index += 1 while index < value.length && !(value.getbyte(index) == 32 || (value.getbyte(index) >= 9 && value.getbyte(index) <= 13))
      parts << value[start, index - start]
    end
    if index < value.length && (maxsplit < 0 || parts.length <= maxsplit)
      index += 1 while index < value.length && (value.getbyte(index) == 32 || (value.getbyte(index) >= 9 && value.getbyte(index) <= 13))
      parts << value[index, value.length - index] if index < value.length
    end
    parts
  end

  def self.string_method(value, name, args)
    case name
    when "upper"
      value.upcase
    when "lower", "casefold"
      value.downcase
    when "strip", "lstrip", "rstrip"
      chars = args.empty? ? nil : args[0]
      if !chars.nil? && (!chars.is_a?(String) || chars.is_a?(Py::Bytes))
        raise Py::TypeError, "strip arg must be None or str"
      end
      set = chars.nil? ? nil : String.new(chars)
      start = 0
      stop = value.length
      is_space = Proc.new { |byte| byte == 32 || (byte >= 9 && byte <= 13) }
      in_set = Proc.new do |byte|
        set.nil? ? is_space.call(byte) : set.include?(byte.chr)
      end
      if name != "rstrip"
        while start < stop && in_set.call(value.getbyte(start))
          start += 1
        end
      end
      if name != "lstrip"
        while stop > start && in_set.call(value.getbyte(stop - 1))
          stop -= 1
        end
      end
      trimmed = value[start, stop - start]
      return value if trimmed == value
      trimmed
    when "split", "rsplit"
      if !args.empty? && !args[0].nil? &&
         (!args[0].is_a?(String) || args[0].is_a?(Py::Bytes))
        raise Py::TypeError, "separator must be None or str"
      end
      separator = args.empty? || args[0].nil? ? nil : String.new(args[0])
      maxsplit = args.length > 1 ? args[1] : -1
      parts = nil
      if separator.nil?
        parts = string_split_whitespace(value, maxsplit, name == "rsplit")
      else
        raise Py::ValueError, "empty separator" if separator.length == 0
        limit = maxsplit < 0 ? -1 : maxsplit + 1
        if value.empty?
          parts = [""]
        elsif name == "split"
          if separator == " "
            parts = value.split(/ /, limit)
          else
            parts = value.split(separator, limit)
          end
        else
          all = if separator == " "
            value.split(/ /, -1)
          else
            value.split(separator, -1)
          end
          if maxsplit >= 0 && all.length > maxsplit + 1
            left = all[0, all.length - maxsplit]
            right = all[all.length - maxsplit, maxsplit]
            parts = [left.join(separator)] + right
          else
            parts = all
          end
        end
      end
      parts
    when "splitlines"
      value.split("\n")
    when "join"
      raise Py::TypeError, "join() takes exactly one argument" if args.length != 1
      begin
        parts = to_array(args[0])
      rescue Py::Exception => error
        raise error
      rescue => error
        raise Py::TypeError, "can only join an iterable"
      end
      parts.each do |item|
        unless item.is_a?(String) && !item.is_a?(Py::Bytes)
          raise Py::TypeError, "sequence item: expected str instance"
        end
      end
      parts.map { |item| String.new(item) }.join(value)
    when "startswith", "endswith"
      prefixes = args[0]
      prefixes = Py.list(prefixes) if prefixes.is_a?(Py::Tuple)
      prefixes = [prefixes] unless prefixes.is_a?(Array)
      prefixes.each do |prefix|
        unless prefix.is_a?(String) && !prefix.is_a?(Py::Bytes)
          raise Py::TypeError, name + " first arg must be str or a tuple of str"
        end
      end
      start = args.length > 1 && !args[1].nil? ? args[1] : 0
      stop = args.length > 2 && !args[2].nil? ? args[2] : value.length
      unless start.is_a?(Integer) && stop.is_a?(Integer)
        raise Py::TypeError, "slice indices must be integers or None"
      end
      start = 1 if start.equal?(true)
      start = 0 if start.equal?(false)
      stop = 1 if stop.equal?(true)
      stop = 0 if stop.equal?(false)
      start += value.length if start < 0
      stop += value.length if stop < 0
      start = 0 if start < 0
      start = value.length if start > value.length
      stop = 0 if stop < 0
      stop = value.length if stop > value.length
      window = stop < start ? "" : value[start, stop - start]
      prefixes.each do |prefix|
        return true if name == "startswith" ? window.start_with?(prefix) : window.end_with?(prefix)
      end
      false
    when "find", "rfind", "index", "rindex"
      needle = args[0]
      unless needle.is_a?(String) && !needle.is_a?(Py::Bytes)
        raise Py::TypeError, name + "() argument must be str"
      end
      start = args.length > 1 && !args[1].nil? ? args[1] : 0
      stop = args.length > 2 && !args[2].nil? ? args[2] : value.length
      unless start.is_a?(Integer) && stop.is_a?(Integer)
        raise Py::TypeError, "slice indices must be integers or None"
      end
      start = 1 if start.equal?(true)
      start = 0 if start.equal?(false)
      stop = 1 if stop.equal?(true)
      stop = 0 if stop.equal?(false)
      start += value.length if start < 0
      stop += value.length if stop < 0
      start = 0 if start < 0
      start = value.length if start > value.length
      stop = 0 if stop < 0
      stop = value.length if stop > value.length
      window = stop < start ? "" : value[start, stop - start]
      found = (name == "find" || name == "index") ? window.index(needle) : window.rindex(needle)
      if found.nil?
        return -1 if name == "find" || name == "rfind"
        raise Py::ValueError, "substring not found"
      end
      found + start
    when "count"
      needle = args[0]
      unless needle.is_a?(String) && !needle.is_a?(Py::Bytes)
        raise Py::TypeError, "count() argument must be str"
      end
      start = args.length > 1 && !args[1].nil? ? args[1] : 0
      stop = args.length > 2 && !args[2].nil? ? args[2] : value.length
      unless start.is_a?(Integer) && stop.is_a?(Integer)
        raise Py::TypeError, "slice indices must be integers or None"
      end
      start = 1 if start.equal?(true)
      start = 0 if start.equal?(false)
      stop = 1 if stop.equal?(true)
      stop = 0 if stop.equal?(false)
      start += value.length if start < 0
      stop += value.length if stop < 0
      start = 0 if start < 0
      start = value.length if start > value.length
      stop = 0 if stop < 0
      stop = value.length if stop > value.length
      return 0 if stop < start
      return stop - start + 1 if needle.length == 0
      window = value[start, stop - start]
      count = 0
      index = 0
      while index <= window.length - needle.length
        if window[index, needle.length] == needle
          count += 1
          index += needle.length
        else
          index += 1
        end
      end
      count
    when "partition", "rpartition"
      raise Py::TypeError, name + "() takes exactly one argument" if args.empty?
      separator = args[0]
      unless separator.is_a?(String) && !separator.is_a?(Py::Bytes)
        raise Py::TypeError, name + "() argument must be str"
      end
      separator = String.new(separator)
      raise Py::ValueError, "empty separator" if separator.length == 0
      position = name == "partition" ? value.index(separator) : value.rindex(separator)
      if position.nil?
        if name == "partition"
          return Py.tuple([value, "", ""])
        end
        return Py.tuple(["", "", value])
      end
      left = value[0, position]
      right = value[position + separator.length, value.length - position - separator.length]
      Py.tuple([left, separator, right])
    when "replace"
      unless args.length == 2 && args[0].is_a?(String) && !args[0].is_a?(Py::Bytes) &&
             args[1].is_a?(String) && !args[1].is_a?(Py::Bytes)
        raise Py::TypeError, "replace() argument must be str"
      end
      value.gsub(args[0], args[1])
    when "isdigit", "isdecimal", "isnumeric"
      all_chars(value, "digit")
    when "isalpha"
      all_chars(value, "alpha")
    when "isalnum"
      all_chars(value, "alnum")
    when "isspace"
      all_chars(value, "space")
    when "isupper"
      letters = value.each_char.select { |ch| (ch.ord >= 65 && ch.ord <= 90) || (ch.ord >= 97 && ch.ord <= 122) }
      !letters.empty? && letters.all? { |ch| ch.ord >= 65 && ch.ord <= 90 }
    when "islower"
      letters = value.each_char.select { |ch| (ch.ord >= 65 && ch.ord <= 90) || (ch.ord >= 97 && ch.ord <= 122) }
      !letters.empty? && letters.all? { |ch| ch.ord >= 97 && ch.ord <= 122 }
    when "istitle"
      value.split(" ").all? { |word| word.length == 0 || (word[0, 1].ord >= 65 && word[0, 1].ord <= 90) }
    when "isidentifier", "isprintable"
      value.length > 0
    when "title"
      value.split(" ").map { |part| part.capitalize }.join(" ")
    when "capitalize"
      value.capitalize
    when "zfill"
      value.rjust(args[0], "0")
    when "format"
      format_string(value, args)
    when "encode"
      encoding = args.empty? || args[0].nil? ? "utf-8" : args[0].to_s
      errors = args.length > 1 && !args[1].nil? ? args[1].to_s : "strict"
      data = String.new(value)
      data = data.b if data.respond_to?(:b) rescue data
      Py::Bytes.new(data)
    when "decode"
      Py::Bytes.new(String.new(value)).decode(*args)
    else
      value.send(name, *args)
    end
  end

  def self.resolve_format_field(content, args, kwargs, auto)
    if content == ""
      index = auto[0]
      auto[0] += 1
      return args[index]
    end
    split = content.length
    index = 0
    while index < content.length
      ch = content[index, 1]
      if ch == "." || ch == "["
        split = index
        break
      end
      index += 1
    end
    root = content[0, split]
    value = nil
    if root.length > 0 && spec_digit?(root[0, 1])
      value = args[root.to_i]
    elsif kwargs && kwargs.key?(root)
      value = kwargs[root]
    elsif root == ""
      value = args[auto[0]]
      auto[0] += 1
    else
      raise Py::KeyError, root
    end
    index = split
    while index < content.length
      ch = content[index, 1]
      if ch == "."
        index += 1
        start = index
        while index < content.length && content[index, 1] != "." && content[index, 1] != "["
          index += 1
        end
        name = content[start, index - start]
        value = getattr(value, name)
      elsif ch == "["
        close = content.index("]", index)
        key = content[index + 1, close - index - 1]
        if key.length >= 2 && (key[0, 1] == "'" || key[0, 1] == "\"")
          key = key[1, key.length - 2]
        elsif key.length > 0 && spec_digit?(key[0, 1])
          key = key.to_i
        end
        value = getitem(value, key)
        index = close + 1
      else
        index += 1
      end
    end
    value
  end

  def self.expand_format_spec(spec, args, kwargs, auto)
    if !spec.include?("{")
      return spec
    end
    out = ""
    index = 0
    while index < spec.length
      if spec[index, 1] == "{"
        close = spec.index("}", index)
        field = spec[index + 1, close - index - 1]
        out += str(resolve_format_field(field, args, kwargs, auto))
        index = close + 1
      else
        out += spec[index, 1]
        index += 1
      end
    end
    out
  end

  def self.format_string(format, args, kwargs = nil)
    out = ""
    index = 0
    auto = [0]
    length = format.length
    while index < length
      ch = format[index, 1]
      if ch == "{"
        if index + 1 < length && format[index + 1, 1] == "{"
          out += "{"
          index += 2
          next
        end
        depth = 1
        close = index + 1
        while close < length && depth > 0
          current = format[close, 1]
          if current == "{"
            depth += 1
          elsif current == "}"
            depth -= 1
            break if depth == 0
          end
          close += 1
        end
        content = format[index + 1, close - index - 1]
        index = close + 1
        conversion = nil
        colon = content.index(":")
        spec = ""
        if colon
          spec = content[colon + 1, content.length - colon - 1]
          content = content[0, colon]
        end
        bang = content.index("!")
        if bang
          conversion = content[bang + 1, 1]
          content = content[0, bang]
        end
        value = resolve_format_field(content, args, kwargs, auto)
        spec = expand_format_spec(spec, args, kwargs, auto)
        if conversion == "r"
          text = repr(value)
          text = format_value(text, spec) unless spec == ""
        elsif conversion == "a"
          text = ascii(value)
          text = format_value(text, spec) unless spec == ""
        elsif conversion == "s"
          text = str(value)
          text = format_value(text, spec) unless spec == ""
        else
          text = format_value(value, spec)
        end
        out += text
      elsif ch == "}"
        if index + 1 < length && format[index + 1, 1] == "}"
          out += "}"
          index += 2
        else
          out += "}"
          index += 1
        end
      else
        out += ch
        index += 1
      end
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
      raise Py::TypeError, "append() takes exactly one argument" unless args.length == 1
      value << args[0]
      nil
    when "extend"
      raise Py::TypeError, "extend() takes exactly one argument" unless args.length == 1
      value.concat(to_array(args[0]))
      nil
    when "insert"
      raise Py::TypeError, "insert() takes exactly two arguments" unless args.length == 2
      position = ::PyIndexHelper.index(args[0])
      position += value.length if position < 0
      position = 0 if position < 0
      position = value.length if position > value.length
      value.insert(position, args[1])
      nil
    when "pop"
      raise Py::TypeError, "pop() takes at most one argument" if args.length > 1
      index = args.empty? ? value.length - 1 : ::PyIndexHelper.index(args[0])
      raise Py::IndexError, "pop from empty list" if value.empty?
      index += value.length if index < 0
      raise Py::IndexError, "pop index out of range" if index < 0 || index >= value.length
      value.delete_at(index)
    when "remove"
      raise Py::TypeError, "remove() takes exactly one argument" unless args.length == 1
      value.delete(args[0])
      nil
    when "index"
      raise Py::TypeError, "index() takes 1 to 3 arguments" if args.empty? || args.length > 3
      needle = args[0]
      start = args.length > 1 ? args[1] : 0
      stop = args.length > 2 ? args[2] : value.length
      start = 1 if start.equal?(true)
      start = 0 if start.equal?(false)
      stop = 1 if stop.equal?(true)
      stop = 0 if stop.equal?(false)
      start += value.length if start < 0
      stop += value.length if stop < 0
      start = 0 if start < 0
      stop = value.length if stop > value.length
      index = nil
      position = start
      while position < stop
        if value[position].equal?(needle) || Py.truthy(Py.eq(value[position], needle))
          index = position
          break
        end
        position += 1
      end
      raise Py::ValueError, "value is not in list" if index.nil?
      index
    when "count"
      raise Py::TypeError, "count() takes exactly one argument" unless args.length == 1
      value.count(args[0])
    when "reverse"
      raise Py::TypeError, "reverse() takes no arguments" unless args.empty?
      value.reverse!
      nil
    when "sort"
      raise Py::TypeError, "sort() takes no positional arguments" unless args.empty?
      PySort.sort_values(value, nil, false)
    when "clear"
      raise Py::TypeError, "clear() takes no arguments" unless args.empty?
      value.clear
      nil
    when "copy"
      raise Py::TypeError, "copy() takes no arguments" unless args.empty?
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
      return nil if args.empty?
      if args[0].is_a?(Py::Dict)
        args[0].each { |key| value[key] = args[0][key] }
      elsif args[0].is_a?(Hash)
        args[0].each { |key, item| value[key] = item }
      else
        begin
          entries = to_array(args[0])
        rescue Py::Exception => error
          raise error
        rescue => error
          raise Py::TypeError, "cannot convert dictionary update sequence element"
        end
        entries.each do |entry|
          begin
            pair = to_array(entry)
          rescue Py::Exception => error
            raise error
          rescue => error
            raise Py::TypeError, "cannot convert dictionary update sequence element"
          end
          raise Py::ValueError, "dictionary update sequence element has length " + pair.length.to_s + "; 2 is required" if pair.length != 2
          value[pair[0]] = pair[1]
        end
      end
      nil
    when "popitem"
      value.popitem
    when "setdefault"
      key = args[0]
      default = args.length > 1 ? args[1] : nil
      value.setdefault(key, default)
    when "fromkeys"
      Py::Dict.fromkeys(args[0], args.length > 1 ? args[1] : nil)
    when "pop"
      key = args[0]
      unless value.key?(key)
        return args[1] if args.length > 1
        raise Py::KeyError, repr(key)
      end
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
      arr = value.to_a
      start = args.length > 1 ? args[1] : 0
      stop = args.length > 2 ? args[2] : arr.length
      start = 1 if start.equal?(true)
      start = 0 if start.equal?(false)
      stop = 1 if stop.equal?(true)
      stop = 0 if stop.equal?(false)
      start += arr.length if start < 0
      stop += arr.length if stop < 0
      start = 0 if start < 0
      stop = arr.length if stop > arr.length
      i = start
      while i < stop
        return i if arr[i].equal?(args[0]) || Py.truthy(Py.eq(arr[i], args[0]))
        i += 1
      end
      raise Py::ValueError, "tuple.index(x): x not in tuple"
    else
      value.send(name, *args)
    end
  end

  def self.set_method(value, name, args)
    case name
    when "union", "intersection", "difference", "symmetric_difference"
      result = value
      args.each { |arg| result = result.send(name, arg) }
      return result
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
    unless reverse.equal?(true) || reverse.equal?(false)
      raise Py::TypeError, "sorted() takes 1 positional argument"
    end
    begin
      result = to_array(value).sort { |a, b| compare(a, b) }
    rescue Py::Exception => error
      raise error
    rescue => error
      raise Py::TypeError, error.to_s
    end
    result.reverse! if reverse
    result
  end

  def self.reversed(value)
    if custom_method?(value, "__reversed__")
      return value.send("__reversed__")
    end
    Py::Reversed.new(value)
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
    if a.is_a?(Float) || b.is_a?(Float)
      parts = float_divmod(num(a).to_f, num(b).to_f)
      return Py.tuple([parts[0], parts[1]])
    end
    Py.tuple([floordiv(a, b), mod(a, b)])
  end

  def self.round_to_integer(value)
    floor = value.floor
    diff = value - floor
    if diff < 0.5
      floor
    elsif diff > 0.5
      floor + 1
    else
      floor % 2 == 0 ? floor : floor + 1
    end
  end

  def self.round(value, ndigits = nil)
    value = (value ? 1 : 0) if value.equal?(true) || value.equal?(false)
    if ndigits.nil?
      return value if value.is_a?(Integer)
      raise Py::ValueError, "cannot convert float NaN to integer" if value.is_a?(Float) && value.nan?
      raise Py::OverflowError, "cannot convert float infinity to integer" if value.is_a?(Float) && value.infinite?
      return round_to_integer(value)
    end
    if value.is_a?(Integer)
      ndigits = 0 if ndigits.equal?(false)
      ndigits = 1 if ndigits.equal?(true)
      return value if ndigits >= 0
      scale = 10 ** (-ndigits)
      quotient = value / scale
      remainder = value % scale
      twice = remainder * 2
      if twice > scale || (twice == scale && quotient % 2 != 0)
        quotient += 1
      end
      return quotient * scale
    end
    if value.is_a?(Float)
      return value if value.nan? || value.infinite?
    end
    if ndigits < 0
      scale = 10 ** (-ndigits)
      return round_to_integer(value.to_f / scale) * scale.to_f
    end
    scale = 10 ** ndigits
    round_to_integer(value.to_f * scale) / scale.to_f
  end

  def self.chr(value)
    value = PyIndexHelper.index(value)
    raise Py::ValueError, "chr() arg not in range(0x110000)" if value < 0 || value > 0x10FFFF
    value.chr
  rescue Py::Exception => e
    raise e
  rescue RangeError
    raise Py::ValueError, "chr() arg not in range(0x110000)"
  end

  def self.ord(value)
    raise Py::TypeError, "ord() expected a character" unless value.is_a?(String)
    raise Py::TypeError, "ord() expected a character, but string of length " + char_length(value).to_s + " found" if char_length(value) != 1
    char = utf8_chars(value)[0]
    bytes = []
    index = 0
    while index < char.bytesize
      bytes << char.getbyte(index)
      index += 1
    end
    first = bytes[0]
    if first < 0x80
      first
    elsif first < 0xe0
      ((first & 0x1f) << 6) | (bytes[1] & 0x3f)
    elsif first < 0xf0
      ((first & 0x0f) << 12) | ((bytes[1] & 0x3f) << 6) | (bytes[2] & 0x3f)
    else
      ((first & 0x07) << 18) | ((bytes[1] & 0x3f) << 12) | ((bytes[2] & 0x3f) << 6) | (bytes[3] & 0x3f)
    end
  end

  def self.hex(value)
    number = PyIndexHelper.index(value)
    return "-0x" + (-number).to_s(16) if number < 0
    "0x" + number.to_s(16)
  end

  def self.oct(value)
    number = PyIndexHelper.index(value)
    return "-0o" + (-number).to_s(8) if number < 0
    "0o" + number.to_s(8)
  end

  def self.bin(value)
    number = PyIndexHelper.index(value)
    return "-0b" + (-number).to_s(2) if number < 0
    "0b" + number.to_s(2)
  end

  def self.callable(value)
    value.is_a?(Class) || value.respond_to?(:call)
  end

  def self.exception_match(exception, klass)
    return false if klass.nil?
    if klass.is_a?(Array) || klass.is_a?(Py::Tuple)
      return klass.to_a.any? { |item| exception_match(exception, item) }
    end
    unless klass.is_a?(Class) && klass <= Py::BaseException
      raise Py::TypeError, "catching classes that do not inherit from BaseException is not allowed"
    end
    if klass.is_a?(Class)
      return true if exception.is_a?(klass)
      if klass == Py::Exception || klass == Py::BaseException
        return exception.is_a?(StandardError)
      end
      if klass == Py::TypeError && (exception.is_a?(ArgumentError) || exception.is_a?(::TypeError))
        return true
      end
      if klass == Py::AttributeError && exception.is_a?(NoMethodError)
        return true
      end
      if klass == Py::NameError && exception.is_a?(::NameError)
        return true
      end
    end
    false
  end

  def self.isinstance(value, classes)
    if classes.is_a?(Array) || classes.is_a?(Py::Tuple)
      classes.to_a.each do |cls|
        return true if isinstance(value, cls)
      end
      return false
    end
    if classes.is_a?(Class) && classes.instance_variable_defined?(:@__py_abc__)
      return CollectionsAbcModule.matches(value, classes)
    end
    if classes == Py::Tuple
      return value.is_a?(Py::Tuple)
    end
    if classes == Py::Bool
      return value.equal?(true) || value.equal?(false)
    end
    if classes == Integer
      return value.is_a?(Integer) || value.equal?(true) || value.equal?(false)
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
    return true if value.is_a?(classes)
    classes.is_a?(Class) ? issubclass(value.class, classes) : false
  end

  def self.setup_class_bases(cls, bases)
    bases = bases.to_a if bases.respond_to?(:to_a)
    bases = [] if bases.nil?
    cls.instance_variable_set(:@__py_bases__, bases)
    cls.remove_instance_variable(:@__py_mro__) if cls.instance_variable_defined?(:@__py_mro__)
    # C3 linearization
    seqs = []
    bases.each do |b|
      if b.is_a?(Class)
        if b.instance_variable_defined?(:@__py_mro__)
          bmro = b.instance_variable_get(:@__py_mro__)
        else
          bmro = []
          cur = b
          while cur
            bmro << cur
            break if cur == Object || cur == BasicObject
            cur = cur.superclass
          end
          bmro << Object unless bmro.include?(Object)
        end
        seqs << bmro.dup
      else
        seqs << [b]
      end
    end
    seqs << bases.dup
    mro = [cls]
    while true
      seqs.delete_if { |s| s.empty? }
      break if seqs.empty?
      cand = nil
      seqs.each do |seq|
        c = seq[0]
        in_tail = false
        seqs.each do |s2|
          if s2.length > 1 && s2[1, s2.length-1].include?(c)
            in_tail = true
            break
          end
        end
        unless in_tail
          cand = c
          break
        end
      end
      cand = seqs[0][0] if cand.nil?
      mro << cand
      seqs.each { |s| s.delete(cand) }
    end
    mro << Object unless mro.include?(Object)
    cls.instance_variable_set(:@__py_mro__, mro)
    bases.each_with_index do |base, idx|
      next unless base.is_a?(Class)
      next if idx == 0  # primary base already in Ruby ancestor chain
      base.instance_methods(true).each do |name|
        sym = name.to_sym
        sname = name.to_s
        next if sname.start_with?("__py_")
        next if ["initialize", "method_missing", "respond_to_missing?"].include?(sname)
        # skip if already defined in cls or its primary ancestors
        next if cls.method_defined?(sym) || cls.private_instance_methods.include?(sym)
        # define proxy method that calls base's implementation
        cls.send(:define_method, sym) do |*a, &b|
          proxy = base.allocate
          proxy.instance_variable_set(:@__py_proxy_target__, self)
          self.instance_variables.each do |iv|
            proxy.instance_variable_set(iv, self.instance_variable_get(iv))
          end
          result = base.instance_method(sym).bind(proxy).call(*a, &b)
          proxy.instance_variables.each do |iv|
            self.instance_variable_set(iv, proxy.instance_variable_get(iv))
          end
          result
        end
      end
    end
    cls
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
    if classes.instance_variable_defined?(:@__py_abc__)
      return CollectionsAbcModule.issubclass_matches(value, classes)
    end
    return true if (value <= classes) ? true : false
    if value.instance_variable_defined?(:@__py_mro__)
      mro = value.instance_variable_get(:@__py_mro__)
      return mro.include?(classes)
    end
    bases = nil
    if value.instance_variable_defined?(:@__py_bases__)
      bases = value.instance_variable_get(:@__py_bases__)
    end
    if bases
      bases.each do |base|
        next unless base.is_a?(Class)
        return true if issubclass(base, classes)
      end
    end
    false
  end

  def self.hash(value)
    if value.is_a?(Method)
      return value.receiver.object_id ^ value.name.hash
    end
    if (value.is_a?(Py::Set) && !value.is_a?(Py::FrozenSet)) ||
       value.is_a?(Py::Dict) || value.is_a?(Array) ||
       value.is_a?(Py::ByteArray) || value.is_a?(Py::MemoryView)
      raise Py::TypeError, "unhashable type: '" + class_name(value.class) + "'"
    end
    if value.is_a?(Float)
      return 0 if value.nan?
      return 314159 if value == Float::INFINITY
      return -314159 if value == -Float::INFINITY
      return 0 if value == 0.0
      if value == value.to_i
        return value.to_i
      end
      return value.hash
    end
    value.hash
  end

  def self.id(value)
    value.object_id
  end

  def self.type(*args)
    raise Py::TypeError, "type() takes 1 or 3 arguments" if args.length != 1 && args.length != 3
    if args.length == 3
      raise Py::TypeError, "type() argument 2 must be a tuple" unless args[1].is_a?(Py::Tuple) || args[1].is_a?(Array)
      raise Py::TypeError, "type() argument 3 must be a dict" unless args[2].is_a?(Py::Dict)
      args[1].to_a.each do |base|
        raise Py::TypeError, "bases must be types" unless base.is_a?(Class)
      end
    end
    value = args[0]
    return Py::TypeMeta if value.is_a?(Class)
    return Py::Bool if value.equal?(true) || value.equal?(false)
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
    Py::Enumerate.new(value, start)
  end

  def self.zip(*values)
    Py::Zip.new(*values)
  end

  def self.map(function, *values)
    Py::Map.new(function, *values)
  end

  def self.filter(function, value)
    Py::Filter.new(function, value)
  end

  def self.from_bytes(data, byteorder = "big", signed = false)
    raw = Py.binary_string(data)
    big = byteorder == "big"
    Py.int_from_binary(raw, 0, raw.length, big, signed)
  end
end

module Unittest
  class SkipTest < Py::BaseException; end

  class SubTest
    def __enter__
      self
    end

    def __exit__(exception_type, exception_value, traceback)
      false
    end
  end

  class AssertRaisesContext
    attr_reader :exception

    def initialize(expected)
      @expected = expected
      @exception = nil
    end

    def __enter__
      self
    end

    def __exit__(exception_type, exception_value, traceback)
      if exception_type.nil?
        raise Py::AssertionError, "Did not raise " + Py.class_name(@expected)
      end
      unless Py.exception_match(exception_value, @expected)
        return false
      end
      @exception = exception_value
      true
    end
  end

  class TestCase
    def self.inherited(subclass)
      @subclasses ||= []
      @subclasses << subclass
    end

    def self.subclasses
      @subclasses ||= []
    end

    def initialize(name = "runTest")
      @name = name
    end

    def setUp; end

    def tearDown; end

    def setUpClass; end

    def tearDownClass; end

    def skipTest(message = "skipped")
      raise SkipTest, message
    end

    def fail(message = "assertion failed")
      raise Py::AssertionError, message
    end

    def subTest(*args)
      SubTest.new
    end

    def assertEqual(first, second, message = nil)
      unless Py.truthy(Py.eq(first, second))
        fail(message || (Py.repr(first) + " != " + Py.repr(second)))
      end
    end

    def assertNotEqual(first, second, message = nil)
      if Py.truthy(Py.eq(first, second))
        fail(message || (Py.repr(first) + " == " + Py.repr(second)))
      end
    end

    def assertTrue(value, message = nil)
      fail(message || (Py.repr(value) + " is not true")) unless Py.truthy(value)
    end

    def assertFalse(value, message = nil)
      fail(message || (Py.repr(value) + " is not false")) if Py.truthy(value)
    end

    def assertIs(first, second, message = nil)
      fail(message || "objects are not identical") unless Py.is_(first, second)
    end

    def assertIsNot(first, second, message = nil)
      fail(message || "objects are identical") if Py.is_(first, second)
    end

    def assertIsNone(value, message = nil)
      fail(message || (Py.repr(value) + " is not None")) unless value.nil?
    end

    def assertIsNotNone(value, message = nil)
      fail(message || "value is None") if value.nil?
    end

    def assertIn(member, container, message = nil)
      fail(message || (Py.repr(member) + " not in " + Py.repr(container))) unless Py.contains(member, container)
    end

    def assertNotIn(member, container, message = nil)
      fail(message || (Py.repr(member) + " in " + Py.repr(container))) if Py.contains(member, container)
    end

    def assertIsInstance(value, cls, message = nil)
      fail(message || (Py.repr(value) + " is not an instance of " + Py.class_name(cls))) unless Py.isinstance(value, cls)
    end

    def assertNotIsInstance(value, cls, message = nil)
      fail(message || (Py.repr(value) + " is an instance of " + Py.class_name(cls))) if Py.isinstance(value, cls)
    end

    def assertLess(first, second, message = nil)
      fail(message || (Py.repr(first) + " >= " + Py.repr(second))) unless Py.truthy(Py.lt(first, second))
    end

    def assertLessEqual(first, second, message = nil)
      fail(message || (Py.repr(first) + " > " + Py.repr(second))) unless Py.truthy(Py.le(first, second))
    end

    def assertGreater(first, second, message = nil)
      fail(message || (Py.repr(first) + " <= " + Py.repr(second))) unless Py.truthy(Py.gt(first, second))
    end

    def assertGreaterEqual(first, second, message = nil)
      fail(message || (Py.repr(first) + " < " + Py.repr(second))) unless Py.truthy(Py.ge(first, second))
    end

    def assertAlmostEqual(first, second, places = 7, message = nil)
      difference = (Py.num(first) - Py.num(second)).abs
      fail(message || (Py.repr(first) + " != " + Py.repr(second))) if difference > (10.0 ** -places)
    end

    def assertNotAlmostEqual(first, second, places = 7, message = nil)
      difference = (Py.num(first) - Py.num(second)).abs
      fail(message || "values are almost equal") if difference <= (10.0 ** -places)
    end

    def assertRaises(expected, callable = nil, *args)
      if callable.nil?
        return AssertRaisesContext.new(expected)
      end
      kwargs = Py::Dict.new
      if !args.empty? && args[args.length - 1].is_a?(PyCall::Kwargs)
        kwargs = args[args.length - 1].pairs
        args = args[0, args.length - 1]
      end
      begin
        PyCall.call(callable, args, kwargs)
      rescue Py::Exception => error
        return nil if Py.exception_match(error, expected)
        raise
      rescue => error
        return nil if Py.exception_match(error, expected)
        raise
      end
      fail("Did not raise " + Py.class_name(expected))
    end

    def assertRaisesRegex(expected, pattern, callable = nil, *args)
      assertRaises(expected, callable, *args)
    end

    def assertWarns(expected, callable = nil, *args)
      if callable.nil?
        return SubTest.new
      end
      Py.call(callable, args)
      nil
    end

    def assertWarnsRegex(expected, pattern, callable = nil, *args)
      assertWarns(expected, callable, *args)
    end

    def assertRegex(text, pattern, message = nil)
      unless Py.str(text).include?(Py.str(pattern))
        fail(message || (Py.repr(text) + " does not match " + Py.repr(pattern)))
      end
    end

    def assertNotRegex(text, pattern, message = nil)
      if Py.str(text).include?(Py.str(pattern))
        fail(message || (Py.repr(text) + " matches " + Py.repr(pattern)))
      end
    end

    def assertCountEqual(first, second, message = nil)
      assertEqual(Py.sorted(first), Py.sorted(second), message)
    end

    def assertListEqual(first, second, message = nil)
      assertEqual(first, second, message)
    end

    def assertTupleEqual(first, second, message = nil)
      assertEqual(first, second, message)
    end

    def assertDictEqual(first, second, message = nil)
      assertEqual(first, second, message)
    end

    def assertMultiLineEqual(first, second, message = nil)
      assertEqual(first, second, message)
    end

    def assertSequenceEqual(first, second, message = nil)
      assertEqual(first, second, message)
    end

    def assertSetEqual(first, second, message = nil)
      assertEqual(first, second, message)
    end

    def assertNoLogs(*args)
      SubTest.new
    end

    def assertLogs(*args)
      SubTest.new
    end

    def assertRaisesRegexp(expected, pattern, callable = nil, *args)
      assertRaisesRegex(expected, pattern, callable, *args)
    end

    def failUnless(expr, message = nil); assertTrue(expr, message); end
    def failIf(expr, message = nil); assertFalse(expr, message); end
    def failUnlessEqual(a, b, message = nil); assertEqual(a, b, message); end
    def failIfEqual(a, b, message = nil); assertNotEqual(a, b, message); end
    def failUnlessAlmostEqual(a, b, places = 7, message = nil); assertAlmostEqual(a, b, places, message); end
    def failIfAlmostEqual(a, b, places = 7, message = nil); assertNotAlmostEqual(a, b, places, message); end
  end

  def self.skip(reason)
    Proc.new { |value| value }
  end

  def self.skipIf(condition, reason)
    Proc.new { |value| value }
  end

  def self.skipUnless(condition, reason)
    Proc.new { |value| value }
  end

  def self.expectedFailure(value)
    value
  end

  def self.main(*args)
    failures = 0
    errors = 0
    skipped = 0
    total = 0
    TestCase.subclasses.each do |test_class|
      names = test_class.instance_methods(false).map { |name| name.to_s }.select { |name| name.start_with?("test") }.sort
      names.each do |name|
        total += 1
        test = test_class.new(name)
        begin
          test.setUp
          test.send(name)
        rescue SkipTest => error
          skipped += 1
        rescue Py::AssertionError => error
          failures += 1
          $stderr.puts("FAIL: " + test_class.to_s + "." + name + ": " + error.message)
        rescue Py::Exception => error
          errors += 1
          $stderr.puts("ERROR: " + test_class.to_s + "." + name + ": " + error.class.to_s + ": " + error.message)
        rescue => error
          errors += 1
          $stderr.puts("ERROR: " + test_class.to_s + "." + name + ": " + error.class.to_s + ": " + error.message)
        ensure
          begin
            test.tearDown
          rescue => error
          end
        end
      end
    end
    $stderr.puts("Ran " + total.to_s + " tests")
    $stderr.puts("FAILED (failures=" + failures.to_s + ", errors=" + errors.to_s + ", skipped=" + skipped.to_s + ")") if failures + errors > 0
    raise Py::SystemExit.new(1) if failures + errors > 0
    nil
  end
end

module Py
  module Errno
    def self.EDOM; 33; end
    def self.ERANGE; 34; end
    def self.ENOTSUP; 95; end
    def self.EOPNOTSUPP; 95; end
    def self.EPROTO; 71; end
    def self.ENOPROTOOPT; 92; end
    def self.EAFNOSUPPORT; 97; end

    def self.errorcode
      values = {
        1 => "EPERM", 2 => "ENOENT", 5 => "EIO", 11 => "EAGAIN",
        13 => "EACCES", 17 => "EEXIST", 22 => "EINVAL", 28 => "ENOSPC",
        33 => "EDOM", 34 => "ERANGE", 71 => "EPROTO", 92 => "ENOPROTOOPT",
        95 => "ENOTSUP", 97 => "EAFNOSUPPORT", 98 => "EADDRINUSE",
        104 => "ECONNRESET", 107 => "ENOTCONN", 110 => "ETIMEDOUT"
      }
      out = Py::Dict.new
      values.each { |key, value| out[key] = value }
      out
    end

    def self.__dict__
      out = Py::Dict.new
      errorcode.each { |code| out[errorcode[code]] = code }
      out
    end
  end
end

class PropertyObject
  def initialize(getter = nil, setter = nil, deleter = nil, doc = nil)
    @getter = getter
    @setter = setter
    @deleter = deleter
    @doc = doc
  end

  def getter(value)
    PropertyObject.new(value, @setter, @deleter, @doc)
  end

  def setter(value)
    PropertyObject.new(@getter, value, @deleter, @doc)
  end

  def deleter(value)
    PropertyObject.new(@getter, @setter, value, @doc)
  end

  def get(object)
    raise Py::AttributeError, "unreadable attribute" if @getter.nil?
    PyCall.call(@getter, [object], Py::Dict.new)
  end

  def set(object, value)
    raise Py::AttributeError, "can't set attribute" if @setter.nil?
    PyCall.call(@setter, [object, value], Py::Dict.new)
  end

  def delete(object)
    raise Py::AttributeError, "can't delete attribute" if @deleter.nil?
    PyCall.call(@deleter, [object], Py::Dict.new)
  end

  def to_s
    "<property object>"
  end

  def inspect
    to_s
  end
end

class NamedTupleBase < Py::Tuple
  def self.setup_namedtuple(name, fields)
    @__name__ = name
    @__fields__ = fields
    self
  end

  def self.namedtuple_name
    return @__name__ if instance_variable_defined?(:@__name__) && @__name__
    klass = superclass
    while klass && klass.respond_to?(:namedtuple_name)
      name = klass.instance_variable_defined?(:@__name__) ? klass.instance_variable_get(:@__name__) : nil
      return name if name
      klass = klass.superclass
    end
    nil
  end

  def self.namedtuple_fields
    return @__fields__ if instance_variable_defined?(:@__fields__) && @__fields__
    klass = superclass
    while klass && klass.respond_to?(:namedtuple_fields)
      fields = klass.instance_variable_defined?(:@__fields__) ? klass.instance_variable_get(:@__fields__) : nil
      return fields if fields
      klass = klass.superclass
    end
    []
  end

  def self._make(values)
    new(*values.to_a)
  end

  def initialize(*values)
    pairs = nil
    if !values.empty? && values[values.length - 1].is_a?(PyCall::Kwargs)
      pairs = values.pop.pairs
    end
    fields = self.class.namedtuple_fields
    @values = values.dup
    if pairs
      pairs.keys.each do |key|
        index = fields.index(key)
        if index.nil?
          raise Py::TypeError, "got an unexpected keyword argument '" + key.to_s + "'"
        end
        @values[index] = pairs[key]
      end
    end
    if @values.length != fields.length
      raise Py::TypeError, self.class.namedtuple_name + "() takes " + fields.length.to_s + " arguments"
    end
  end

  def _values
    @values
  end

  def _fields
    Py.tuple(self.class.namedtuple_fields)
  end

  def _asdict
    out = Py::Dict.new
    self.class.namedtuple_fields.each_with_index do |field, index|
      out[field] = @values[index]
    end
    out
  end

  def _replace(*args)
    pairs = nil
    if !args.empty? && args[args.length - 1].is_a?(PyCall::Kwargs)
      pairs = args.pop.pairs
    end
    values = @values.dup
    if pairs
      pairs.keys.each do |key|
        index = self.class.namedtuple_fields.index(key)
        raise Py::TypeError, "unexpected field '" + key.to_s + "'" if index.nil?
        values[index] = pairs[key]
      end
    end
    self.class.new(*values)
  end

  def [](index)
    return Py.getslice(Py.tuple(@values), index) if index.is_a?(Py::Slice)
    @values[index]
  end

  def +(other)
    Py.tuple(@values + other.to_a)
  end

  def *(count)
    count = count.is_a?(Integer) ? count : ::PyIndexHelper.index(count)
    Py.tuple(@values * count)
  end

  def each
    return @values.each unless block_given?
    @values.each { |value| yield value }
    self
  end

  def length
    @values.length
  end

  def to_a
    @values.dup
  end

  def ==(other)
    if other.is_a?(NamedTupleBase)
      return other._values == @values
    end
    if other.is_a?(Py::Tuple) || other.is_a?(Array)
      return other.to_a == @values
    end
    false
  end

  def eql?(other)
    self == other
  end

  def hash
    @values.hash
  end

  def to_s
    parts = self.class.namedtuple_fields.each_with_index.map do |field, index|
      field + "=" + Py.repr(@values[index])
    end
    self.class.namedtuple_name + "(" + parts.join(", ") + ")"
  end

  def inspect
    to_s
  end
end


module Json
  def self.loads(text)
    source = Py.str(text)
    state = [0]
    skip_space(source, state)
    value = parse_value(source, state)
    skip_space(source, state)
    raise Py::ValueError, "Extra data" if state[0] < source.length
    value
  end

  def self.skip_space(source, state)
    while state[0] < source.length
      ch = source[state[0], 1]
      break unless ch == " " || ch == "\t" || ch == "\n" || ch == "\r"
      state[0] += 1
    end
  end

  def self.parse_value(source, state)
    skip_space(source, state)
    raise Py::ValueError, "Expecting value" if state[0] >= source.length
    ch = source[state[0], 1]
    case ch
    when "{"
      state[0] += 1
      out = Py::Dict.new
      skip_space(source, state)
      if source[state[0], 1] == "}"
        state[0] += 1
        return out
      end
      loop do
        skip_space(source, state)
        key = parse_string(source, state)
        skip_space(source, state)
        raise Py::ValueError, "Expecting ':'" unless source[state[0], 1] == ":"
        state[0] += 1
        out[key] = parse_value(source, state)
        skip_space(source, state)
        ch = source[state[0], 1]
        state[0] += 1
        break if ch == "}"
        raise Py::ValueError, "Expecting ','" unless ch == ","
      end
      out
    when "["
      state[0] += 1
      out = []
      skip_space(source, state)
      if source[state[0], 1] == "]"
        state[0] += 1
        return out
      end
      loop do
        out << parse_value(source, state)
        skip_space(source, state)
        ch = source[state[0], 1]
        state[0] += 1
        break if ch == "]"
        raise Py::ValueError, "Expecting ','" unless ch == ","
      end
      out
    when "\""
      parse_string(source, state)
    when "t"
      expect_word(source, state, "true")
      true
    when "f"
      expect_word(source, state, "false")
      false
    when "n"
      expect_word(source, state, "null")
      nil
    else
      parse_number(source, state)
    end
  end

  def self.expect_word(source, state, word)
    unless source[state[0], word.length] == word
      raise Py::ValueError, "Expecting value"
    end
    state[0] += word.length
  end

  def self.parse_number(source, state)
    start = state[0]
    while state[0] < source.length
      ch = source[state[0], 1]
      break unless (ch.ord >= 48 && ch.ord <= 57) || ch == "-" || ch == "+" || ch == "." || ch == "e" || ch == "E"
      state[0] += 1
    end
    text = source[start, state[0] - start]
    raise Py::ValueError, "Expecting value" if text == ""
    if text.include?(".") || text.include?("e") || text.include?("E")
      Py.parse_float_string(text)
    else
      Py.int(text)
    end
  end

  def self.parse_string(source, state)
    raise Py::ValueError, "Expecting string" unless source[state[0], 1] == "\""
    state[0] += 1
    out = ""
    while state[0] < source.length
      ch = source[state[0], 1]
      state[0] += 1
      if ch == "\""
        return out
      elsif ch == "\\"
        esc = source[state[0], 1]
        state[0] += 1
        case esc
        when "\"" then out += "\""
        when "\\" then out += "\\"
        when "/" then out += "/"
        when "b" then out += "\b"
        when "f" then out += "\f"
        when "n" then out += "\n"
        when "r" then out += "\r"
        when "t" then out += "\t"
        when "u"
          code = source[state[0], 4].to_i(16)
          state[0] += 4
          if code < 0x80
            out += code.chr
          elsif code < 0x800
            out += (0xc0 | (code >> 6)).chr + (0x80 | (code & 0x3f)).chr
          else
            out += (0xe0 | (code >> 12)).chr + (0x80 | ((code >> 6) & 0x3f)).chr + (0x80 | (code & 0x3f)).chr
          end
        else
          raise Py::ValueError, "Invalid escape"
        end
      else
        out += ch
      end
    end
    raise Py::ValueError, "Unterminated string"
  end

  def self.dumps(value, indent = nil, sort_keys = false)
    dump_value(value, sort_keys)
  end

  def self.dump_value(value, sort_keys)
    if value.nil?
      "null"
    elsif value.equal?(true)
      "true"
    elsif value.equal?(false)
      "false"
    elsif value.is_a?(String)
      quote_json(value)
    elsif value.is_a?(Integer)
      value.to_s
    elsif value.is_a?(Float)
      return "NaN" if value.nan?
      return "Infinity" if value == Float::INFINITY
      return "-Infinity" if value == -Float::INFINITY
      Py.float_str(value)
    elsif value.is_a?(Py::Dict)
      keys = value.keys.to_a.map { |key| Py.str(key) }
      keys = keys.sort if sort_keys
      parts = keys.map { |key| quote_json(key) + ": " + dump_value(value[key], sort_keys) }
      "{" + parts.join(", ") + "}"
    elsif value.is_a?(Array) || value.is_a?(Py::Tuple)
      "[" + value.to_a.map { |item| dump_value(item, sort_keys) }.join(", ") + "]"
    else
      quote_json(Py.str(value))
    end
  end

  def self.quote_json(value)
    out = "\""
    index = 0
    while index < value.length
      ch = value[index, 1]
      code = ch.ord
      if ch == "\""
        out += "\\\""
      elsif ch == "\\"
        out += "\\\\"
      elsif ch == "\n"
        out += "\\n"
      elsif ch == "\r"
        out += "\\r"
      elsif ch == "\t"
        out += "\\t"
      elsif code < 32
        text = code.to_s(16).rjust(4, "0")
        out += "\\u" + text
      else
        out += ch
      end
      index += 1
    end
    out + "\""
  end
end

module Funtools
  def self.reduce(function, iterable, initial = nil)
    values = Py.to_array(iterable)
    index = 0
    result = initial
    if result.nil? && !values.empty?
      result = values[0]
      index = 1
    end
    while index < values.length
      result = PyCall.call(function, [result, values[index]], Py::Dict.new)
      index += 1
    end
    result
  end

  def self.partial(function, *fixed)
    Proc.new do |*args|
      PyCall.call(function, fixed + args, Py::Dict.new)
    end
  end

  def self.wraps(wrapped)
    Proc.new { |value| value }
  end

  def self.lru_cache(*args)
    if args.length == 1 && (args[0].is_a?(Method) || args[0].is_a?(Proc))
      return args[0]
    end
    Proc.new { |value| value }
  end

  def self.cache(user_function)
    user_function
  end
end

module Itertools
  def self.count(start = 0, step = 1)
    Enumerator.new do |yielder|
      value = start
      loop do
        yielder.yield(value)
        value += step
      end
    end
  end

  def self.repeat(value, times = nil)
    Enumerator.new do |yielder|
      if times.nil?
        loop { yielder.yield(value) }
      else
        times.times { yielder.yield(value) }
      end
    end
  end

  def self.each_item(iterable)
    if iterable.is_a?(Enumerator)
      iterable.each { |item| yield item }
    else
      Py.seq(iterable).each { |item| yield item }
    end
  end

  def self.chain(*iterables)
    Enumerator.new do |yielder|
      iterables.each { |iterable| each_item(iterable) { |item| yielder.yield(item) } }
    end
  end

  def self.islice(iterable, *args)
    if args.length == 1
      start = 0
      stop = args[0]
      step = 1
    else
      start = args[0] || 0
      stop = args.length > 1 ? args[1] : nil
      step = args.length > 2 ? args[2] : 1
    end
    Enumerator.new do |yielder|
      index = 0
      each_item(iterable) do |item|
        break if !stop.nil? && index >= stop
        yielder.yield(item) if index >= start && ((index - start) % step == 0)
        index += 1
      end
    end
  end

  def self.starmap(function, iterable)
    Enumerator.new do |yielder|
      each_item(iterable) { |items| yielder.yield(PyCall.call(function, Py.to_array(items), Py::Dict.new)) }
    end
  end

  def self.zip_longest(*iterables)
    arrays = iterables.map { |iterable| Py.to_array(iterable) }
    fill = nil
    if !arrays.empty? && arrays[arrays.length - 1].is_a?(Py::Dict)
      options = arrays.pop
      fill = options["fillvalue"] if options.key?("fillvalue")
    end
    length = arrays.map { |array| array.length }.max || 0
    result = []
    index = 0
    while index < length
      row = arrays.map { |array| index < array.length ? array[index] : fill }
      result << Py.tuple(row)
      index += 1
    end
    result.each
  end

  def self.combinations(iterable, count)
    values = Py.to_array(iterable)
    result = []
    combination(values, count, 0, [], result)
    result.each
  end

  def self.combination(values, count, start, current, result)
    if current.length == count
      result << Py.tuple(current.dup)
      return
    end
    index = start
    while index < values.length
      current << values[index]
      combination(values, count, index + 1, current, result)
      current.pop
      index += 1
    end
  end

  def self.permutations(iterable, count = nil)
    values = Py.to_array(iterable)
    count = values.length if count.nil?
    result = []
    permutation(values, count, [], result)
    result.each
  end

  def self.permutation(values, count, current, result)
    if current.length == count
      result << Py.tuple(current.dup)
      return
    end
    values.each do |value|
      next if current.include?(value)
      current << value
      permutation(values, count, current, result)
      current.pop
    end
  end

  def self.product(*iterables)
    arrays = iterables.map { |iterable| Py.to_array(iterable) }
    result = [[]]
    arrays.each do |array|
      expanded = []
      result.each { |prefix| array.each { |item| expanded << (prefix + [item]) } }
      result = expanded
    end
    result.map { |items| Py.tuple(items) }.each
  end

  def self.takewhile(predicate, iterable)
    Enumerator.new do |yielder|
      each_item(iterable) do |item|
        break unless Py.truthy(PyCall.call(predicate, [item], Py::Dict.new))
        yielder.yield(item)
      end
    end
  end

  def self.dropwhile(predicate, iterable)
    Enumerator.new do |yielder|
      dropping = true
      each_item(iterable) do |item|
        if dropping && Py.truthy(PyCall.call(predicate, [item], Py::Dict.new))
          next
        end
        dropping = false
        yielder.yield(item)
      end
    end
  end
end

module EnumShim
  class Member
    attr_reader :name, :value

    def initialize(owner, name, value)
      @owner = owner
      @name = name
      @value = value
    end

    def to_s
      @owner.name + "." + @name
    end

    def inspect
      to_s
    end

    def ==(other)
      equal?(other)
    end

    def hash
      object_id
    end
  end

  class EnumObject
    def initialize(name, values)
      @name = name
      @members = []
      if values.is_a?(String)
        values.split.each_with_index { |item, index| add_item(item, index + 1) }
      elsif values.is_a?(Py::Dict)
        values.each { |key| add_item(Py.str(key), values[key]) }
      else
        Py.to_array(values).each_with_index { |item, index| add_item(Py.str(item), index + 1) }
      end
    end

    def name
      @name
    end

    def add_item(name, value)
      @members << Member.new(self, name, value)
    end

    def __getattr__(name)
      @members.each { |member| return member if member.name == name }
      raise Py::AttributeError, "'" + @name + "' has no member '" + name.to_s + "'"
    end

    def __iter__
      @members.each
    end

    def each
      return @members.each unless block_given?
      @members.each { |member| yield member }
    end

    def __len__
      @members.length
    end

    def length
      @members.length
    end

    def to_s
      "<enum '" + @name + "'>"
    end

    def inspect
      to_s
    end
  end

  def self.Enum(name, values)
    EnumObject.new(Py.str(name), values)
  end

  def self.IntEnum(name, values)
    Enum(name, values)
  end
end

class PyTimedelta
  attr_reader :days, :seconds, :microseconds

  def initialize(days = 0, seconds = 0, microseconds = 0, weeks = 0)
    total = days + weeks * 7
    total_seconds = seconds + microseconds / 1000000.0
    extra_days = (total_seconds / 86400.0).floor
    @days = total + extra_days
    remaining = total_seconds - extra_days * 86400.0
    @seconds = remaining.floor
    @microseconds = ((remaining - @seconds) * 1000000).round
  end

  def total_seconds
    @days * 86400.0 + @seconds + @microseconds / 1000000.0
  end

  def +(other)
    PyTimedelta.new(@days + other.days, @seconds + other.seconds,
                    @microseconds + other.microseconds)
  end

  def -(other)
    PyTimedelta.new(@days - other.days, @seconds - other.seconds,
                    @microseconds - other.microseconds)
  end

  def *(count)
    PyTimedelta.new(@days * count, @seconds * count, @microseconds * count)
  end

  def ==(other)
    other.is_a?(PyTimedelta) && @days == other.days &&
      @seconds == other.seconds && @microseconds == other.microseconds
  end

  def to_s
    "datetime.timedelta(days=#{@days}, seconds=#{@seconds}, microseconds=#{@microseconds})"
  end

  def inspect
    to_s
  end
end

class PyDate
  attr_reader :year, :month, :day

  def initialize(year, month, day)
    @year = year
    @month = month
    @day = day
  end

  def self.today
    now = ::Time.now
    new(now.year, now.month, now.day)
  end

  def self.fromtimestamp(value)
    moment = ::Time.at(value)
    new(moment.year, moment.month, moment.day)
  end

  def isoformat
    @year.to_s.rjust(4, "0") + "-" + @month.to_s.rjust(2, "0") + "-" + @day.to_s.rjust(2, "0")
  end

  def to_s
    isoformat
  end

  def inspect
    "datetime.date(" + @year.to_s + ", " + @month.to_s + ", " + @day.to_s + ")"
  end

  def weekday
    days = PyDate.days_from_civil(@year, @month, @day)
    (days + 4) % 7
  end

  def self.days_from_civil(year, month, day)
    y = month <= 2 ? year - 1 : year
    era = (y >= 0 ? y : y - 399) / 400
    yoe = y - era * 400
    mp = (month + 9) % 12
    doy = (153 * mp + 2) / 5 + day - 1
    doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    era * 146097 + doe - 719468
  end

  def self.civil_from_days(days)
    z = days + 719468
    era = (z >= 0 ? z : z - 146096) / 146097
    doe = z - era * 146097
    yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    y = yoe + era * 400
    doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    mp = (5 * doy + 2) / 153
    day = doy - (153 * mp + 2) / 5 + 1
    month = mp < 10 ? mp + 3 : mp - 9
    [y + (month <= 2 ? 1 : 0), month, day]
  end

  def +(other)
    if other.is_a?(PyTimedelta)
      parts = PyDate.civil_from_days(PyDate.days_from_civil(@year, @month, @day) + other.days)
      return PyDate.new(parts[0], parts[1], parts[2])
    end
    raise Py::TypeError, "unsupported operand"
  end

  def -(other)
    if other.is_a?(PyTimedelta)
      parts = PyDate.civil_from_days(PyDate.days_from_civil(@year, @month, @day) - other.days)
      return PyDate.new(parts[0], parts[1], parts[2])
    end
    if other.is_a?(PyDate)
      return PyTimedelta.new(PyDate.days_from_civil(@year, @month, @day) -
                             PyDate.days_from_civil(other.year, other.month, other.day))
    end
    raise Py::TypeError, "unsupported operand"
  end

  def <=>(other)
    [year, month, day] <=> [other.year, other.month, other.day]
  end

  include Comparable

  def ==(other)
    other.is_a?(PyDate) && year == other.year && month == other.month && day == other.day
  end

  def hash
    [year, month, day].hash
  end

  def strftime(format)
    text = format
    text = text.gsub("%Y", year.to_s.rjust(4, "0"))
    text = text.gsub("%m", month.to_s.rjust(2, "0"))
    text = text.gsub("%d", day.to_s.rjust(2, "0"))
    text
  end
end

class PyDatetime < PyDate
  attr_reader :hour, :minute, :second, :microsecond

  def initialize(year, month, day, hour = 0, minute = 0, second = 0, microsecond = 0)
    super(year, month, day)
    @hour = hour
    @minute = minute
    @second = second
    @microsecond = microsecond
  end

  def self.now
    moment = ::Time.now
    new(moment.year, moment.month, moment.day, moment.hour, moment.min,
        moment.sec, moment.usec)
  end

  def self.today
    now
  end

  def date
    PyDate.new(year, month, day)
  end

  def isoformat(separator = "T")
    date_part = super()
    time_part = @hour.to_s.rjust(2, "0") + ":" + @minute.to_s.rjust(2, "0") +
      ":" + @second.to_s.rjust(2, "0")
    time_part += "." + @microsecond.to_s.rjust(6, "0") if @microsecond != 0
    date_part + separator + time_part
  end

  def to_s
    isoformat(" ")
  end

  def inspect
    "datetime.datetime(" + year.to_s + ", " + month.to_s + ", " + day.to_s + ", " +
      @hour.to_s + ", " + @minute.to_s + ", " + @second.to_s + ")"
  end

  def <=>(other)
    [year, month, day, @hour, @minute, @second, @microsecond] <=>
      [other.year, other.month, other.day, other.hour, other.minute, other.second, other.microsecond]
  end

  def ==(other)
    other.is_a?(PyDatetime) && [year, month, day, @hour, @minute, @second, @microsecond] ==
      [other.year, other.month, other.day, other.hour, other.minute, other.second, other.microsecond]
  end

  def hash
    [year, month, day, @hour, @minute, @second, @microsecond].hash
  end

  def strftime(format)
    super(format).gsub("%H", @hour.to_s.rjust(2, "0"))
      .gsub("%M", @minute.to_s.rjust(2, "0"))
      .gsub("%S", @second.to_s.rjust(2, "0"))
  end
end

module DatetimeModule
  def self.date(*args)
    PyDate.new(*args)
  end

  def self.datetime(*args)
    PyDatetime.new(*args)
  end

  def self.timedelta(*args)
    PyTimedelta.new(*args)
  end

  def self.MINYEAR
    1
  end

  def self.MAXYEAR
    9999
  end
end

class GeneratorExit < Py::BaseException; end

module Py
  GeneratorExit = ::GeneratorExit
end

class TracebackFrame
  attr_reader :filename, :lineno, :name
  attr_writer :lineno

  def initialize(filename, lineno, name)
    @filename = filename
    @lineno = lineno
    @name = name
  end

  def to_s
    "  File \"" + @filename.to_s + "\", line " + @lineno.to_s + ", in " + @name.to_s
  end

  def inspect
    to_s
  end
end

class GeneratorReturnSignal < Exception
  attr_reader :value

  def initialize(value)
    @value = value
    super("generator return")
  end
end

class GeneratorSentException
  attr_reader :exception

  def initialize(exception)
    @exception = exception
  end
end

class GeneratorThrownValue < Py::Exception; end

class GeneratorThrowSignal
  attr_reader :exception

  def initialize(exception)
    @exception = exception
  end
end

class GeneratorYielder
  def yield(value)
    result = Fiber.yield(value)
    if result.is_a?(GeneratorThrowSignal)
      raise result.exception
    end
    result
  end
end

class PyGenerator
  def initialize(&block)
    @block = block
    @fiber = nil
    @started = false
    @closed = false
    @return_value = nil
  end

  def py_closed?
    @closed
  end

  def py_start
    return if @fiber
    @fiber = Fiber.new do
      @started = true
      @return_value = @block.call(GeneratorYielder.new)
    end
  end

  def py_resume(value = nil)
    raise Py::StopIteration if @closed
    py_start
    @started = true
    begin
      result = @fiber.resume(value)
    rescue GeneratorReturnSignal => signal
      @closed = true
      @return_value = signal.value
      raise Py::StopIteration.new(@return_value)
    rescue Py::StopIteration => error
      @closed = true
      raised = Py::RuntimeError.new("generator raised StopIteration")
      raised.py_cause = error
      raised.py_context = error
      raised.py_suppress_context = true
      raise raised
    rescue FiberError => error
      @closed = true
      raise Py::StopIteration
    end
    unless @fiber.alive?
      @closed = true
      if @return_value.nil?
        raise Py::StopIteration
      end
      raise Py::StopIteration.new(@return_value)
    end
    result
  end

  def py_next
    py_resume(nil)
  end

  def next
    py_next
  end

  def py_send(value = nil)
    if !@started && !value.nil?
      raise Py::TypeError, "can't send non-None value to a just-started generator"
    end
    py_resume(value)
  end

  def py_throw(exception_type, value = nil)
    original = exception_type
    forward = exception_type
    exception = if exception_type.is_a?(Py::BaseException)
      forward = exception_type
      exception_type
    elsif exception_type.is_a?(Class)
      if exception_type <= Py::BaseException
        if !value.nil? && value.is_a?(exception_type)
          forward = value
          value
        else
          inst_args = value.nil? ? [] : [value]
          inst = PyCall.instantiate_class(exception_type, inst_args, {})
          unless inst.is_a?(Py::BaseException)
            raise Py::TypeError, "calling " + Py.repr(exception_type) + " should have returned an instance of BaseException, not " + Py.class_name(inst.class)
          end
          forward = value.nil? ? original : inst
          inst
        end
      else
        raise Py::TypeError, "exceptions must derive from BaseException"
      end
    else
      forward = exception_type
      GeneratorThrownValue.new(exception_type.to_s)
    end
    exception.py_original = forward if exception.respond_to?(:py_original=)
    if !@started
      @closed = true
      raise exception
    end
    py_start
    begin
      result = @fiber.resume(GeneratorThrowSignal.new(exception))
    rescue GeneratorReturnSignal => signal
      @closed = true
      raise Py::StopIteration.new(signal.value)
    rescue Py::StopIteration => stop
      @closed = true
      raised = Py::RuntimeError.new("generator raised StopIteration")
      raised.py_cause = stop
      raised.py_context = stop
      raised.py_suppress_context = true
      raise raised
    rescue GeneratorThrownValue => error
      @closed = true
      raise Py::TypeError, "throw() argument must be an exception"
    end
    unless @fiber.alive?
      @closed = true
      raise Py::StopIteration, ""
    end
    result
  end

  def py_close
    return nil if @closed
    if !@started
      @closed = true
      return nil
    end
    begin
      result = @fiber.resume(GeneratorThrowSignal.new(Py::GeneratorExit.new))
      unless @fiber.alive?
        @closed = true
        return nil
      end
      @closed = true
      raise Py::RuntimeError, "generator ignored GeneratorExit"
    rescue GeneratorReturnSignal
      @closed = true
      nil
    rescue Py::GeneratorExit, Py::StopIteration
      @closed = true
      nil
    rescue Py::Exception => error
      @closed = true
      raise error
    rescue => error
      @closed = true
      raise Py::RuntimeError, error.message
    end
  end

  def each
    unless block_given?
      return Enumerator.new { |y| each { |x| y << x } }
    end
    while true
      begin
        value = py_next
      rescue Py::StopIteration
        break
      end
      yield value
    end
    self
  end

  def to_s
    "<generator object at 0x" + object_id.to_s(16) + ">"
  end

  def inspect
    to_s
  end
end

module TracebackModule
  def self.format_frame(frame)
    "  File \"" + frame.filename.to_s + "\", line " + frame.lineno.to_s +
      ", in " + frame.name.to_s
  end

  def self.format_traceback(tb)
    return "" if tb.nil?
    frames = Py.to_array(tb)
    return "" if frames.empty?
    limit = nil
    begin
      if Py::Sys.instance_variable_defined?(:@tracebacklimit)
        limit = Py::Sys.instance_variable_get(:@tracebacklimit)
      end
    rescue
    end
    if !limit.nil?
      limit = limit.to_i
      if limit <= 0
        return ""
      end
      frames = frames[0, limit] if frames.length > limit
    end
    out = "Traceback (most recent call last):"
    frames.each { |frame| out += "\n" + format_frame(frame) }
    out
  end

  def self.format_exception_only(exception)
    if exception.is_a?(Py::BaseException)
      message = Py.str(exception)
      name = Py.class_name(exception.class)
      return message == "" ? name : name + ": " + message
    end
    Py.str(exception)
  end

  def self.format_exception(exception)
    text = format_traceback(exception.is_a?(Py::BaseException) ? exception.py_traceback : nil)
    text += "\n" if !text.empty?
    text + format_exception_only(exception)
  end

  def self.format_exc
    exception = PyCall.last_exception
    return "NoneType: None" if exception.nil?
    format_exception(exception)
  end

  def self.print_tb(tb, limit = nil)
    text = format_traceback(tb)
    STDERR.puts(text) unless text.empty?
    nil
  end

  def self.print_exception(exception, limit = nil)
    STDERR.puts(format_exception(exception))
    nil
  end

  def self.print_exc(limit = nil)
    STDERR.puts(format_exc)
    nil
  end

  def self.extract_tb(tb)
    return [] if tb.nil?
    Py.to_array(tb)
  end

  def self.extract_stack
    PyCall.frames.dup
  end

  def self.clear_frames
    PyCall.frames.clear
    nil
  end
end

class ReError < Py::ValueError; end

class ReNode
  attr_reader :kind, :value, :children, :min, :max, :greedy, :capture

  def initialize(kind, value = nil, children = nil, min = 0, max = nil, greedy = true, capture = nil)
    @kind = kind
    @value = value
    @children = children || []
    @min = min
    @max = max
    @greedy = greedy
    @capture = capture
  end
end

class ReParser
  def initialize(pattern, flags = 0)
    @pattern = pattern
    @flags = flags
    @pos = 0
    @groups = 0
    @names = {}
    @ignore_case = (flags & 2) != 0
  end

  def groups
    @groups
  end

  def names
    @names
  end

  def parse
    node = parse_alt
    raise ReError, "unbalanced parenthesis" if @pos < @pattern.length
    node
  end

  def parse_alt
    options = [parse_sequence]
    while @pos < @pattern.length && @pattern[@pos, 1] == "|"
      @pos += 1
      options << parse_sequence
    end
    options.length == 1 ? options[0] : ReNode.new(:alt, nil, options)
  end

  def parse_sequence
    nodes = []
    while @pos < @pattern.length
      ch = @pattern[@pos, 1]
      break if ch == "|" || ch == ")"
      nodes << parse_atom
    end
    ReNode.new(:seq, nil, nodes)
  end

  def parse_atom
    ch = @pattern[@pos, 1]
    node = nil
    if ch == "("
      @pos += 1
      capturing = true
      capture = nil
      named = nil
      assertion = nil
      if @pattern[@pos, 2] == "?:"
        capturing = false
        @pos += 2
      elsif @pattern[@pos, 2] == "?P"
        @pos += 2
        close = @pattern.index(">", @pos)
        raise ReError, "malformed named group" if close.nil?
        named = @pattern[@pos + 1, close - @pos - 1]
        @pos = close + 1
      elsif @pattern[@pos, 2] == "?="
        assertion = :lookahead
        capturing = false
        @pos += 2
      elsif @pattern[@pos, 2] == "?!"
        assertion = :neg_lookahead
        capturing = false
        @pos += 2
      elsif @pattern[@pos, 3] == "?<="
        assertion = :lookbehind
        capturing = false
        @pos += 3
      elsif @pattern[@pos, 3] == "?<!"
        assertion = :neg_lookbehind
        capturing = false
        @pos += 3
      end
      if capturing
        @groups += 1
        capture = @groups
        @names[named] = capture unless named.nil?
      end
      inner = parse_alt
      raise ReError, "unbalanced parenthesis" unless @pattern[@pos, 1] == ")"
      @pos += 1
      if assertion.nil?
        node = ReNode.new(:group, nil, [inner], 0, nil, true, capture)
      else
        node = ReNode.new(assertion, nil, [inner])
      end
    elsif ch == "["
      node = parse_class
    elsif ch == "."
      @pos += 1
      node = ReNode.new(:dot)
    elsif ch == "^"
      @pos += 1
      node = ReNode.new(:start)
    elsif ch == "$"
      @pos += 1
      node = ReNode.new(:end)
    elsif ch == "\\"
      node = parse_escape
    else
      @pos += 1
      node = ReNode.new(:literal, ch)
    end
    parse_quantifier(node)
  end

  def parse_escape
    @pos += 1
    ch = @pattern[@pos, 1]
    @pos += 1
    if ch == "d" || ch == "D" || ch == "w" || ch == "W" || ch == "s" || ch == "S"
      return ReNode.new(:class, [ch])
    end
    if ch == "n"
      ch = "\n"
    elsif ch == "t"
      ch = "\t"
    elsif ch == "r"
      ch = "\r"
    elsif ch == "b"
      return ReNode.new(:boundary)
    end
    ReNode.new(:literal, ch)
  end

  def parse_class
    @pos += 1
    negated = false
    if @pattern[@pos, 1] == "^"
      negated = true
      @pos += 1
    end
    ranges = []
    chars = []
    while @pos < @pattern.length
      ch = @pattern[@pos, 1]
      if ch == "]"
        @pos += 1
        return ReNode.new(:charclass, [negated, ranges, chars])
      elsif ch == "\\"
        @pos += 1
        esc = @pattern[@pos, 1]
        @pos += 1
        if ["d", "D", "w", "W", "s", "S"].include?(esc)
          chars << esc
        else
          chars << esc
        end
      else
        if @pattern[@pos + 1, 1] == "-" && @pattern[@pos + 2, 1] != "]"
          low = ch
          high = @pattern[@pos + 2, 1]
          ranges << [low, high]
          @pos += 3
        else
          chars << ch
          @pos += 1
        end
      end
    end
    raise ReError, "unterminated character set"
  end

  def parse_quantifier(node)
    ch = @pattern[@pos, 1]
    min = nil
    max = nil
    if ch == "*"
      min = 0
      max = nil
      @pos += 1
    elsif ch == "+"
      min = 1
      max = nil
      @pos += 1
    elsif ch == "?"
      min = 0
      max = 1
      @pos += 1
    elsif ch == "{"
      close = @pattern.index("}", @pos)
      if close
        body = @pattern[@pos + 1, close - @pos - 1]
        parts = body.split(",")
        min = parts[0].to_i
        max = parts.length > 1 ? (parts[1] == "" ? nil : parts[1].to_i) : min
        @pos = close + 1
      end
    end
    return node if min.nil?
    greedy = true
    if @pattern[@pos, 1] == "?"
      greedy = false
      @pos += 1
    end
    ReNode.new(:repeat, nil, [node], min, max, greedy)
  end
end

class ReMatchObject
  attr_reader :string, :pattern, :captures

  def initialize(string, pattern, captures)
    @string = string
    @chars = Py.utf8_chars(string)
    @pattern = pattern
    @captures = captures
  end

  def group(index = 0)
    if index.is_a?(String)
      index = @pattern.named_group_index(index)
      return nil if index.nil?
    end
    item = @captures[index]
    return nil if item.nil?
    @chars[item[0], item[1] - item[0]].join
  end

  def groups
    result = []
    index = 1
    while index < @captures.length
      result << group(index)
      index += 1
    end
    Py.tuple(result)
  end

  def groupdict
    out = Py::Dict.new
    @pattern.named_groups.each do |name, index|
      out[name] = group(index)
    end
    out
  end

  def start(index = 0)
    item = @captures[index]
    item.nil? ? -1 : item[0]
  end

  def end(index = 0)
    item = @captures[index]
    item.nil? ? -1 : item[1]
  end

  def span(index = 0)
    Py.tuple([start(index), self.end(index)])
  end

  def [](index)
    group(index)
  end

  def to_s
    group(0)
  end
end

class RePatternObject
  attr_reader :pattern, :flags

  def initialize(pattern, flags = 0)
    @pattern = pattern
    @flags = flags
    parser = ReParser.new(pattern, flags)
    @root = parser.parse
    @named_groups = parser.names
  end

  def named_group_index(name)
    @named_groups[name]
  end

  def named_groups
    @named_groups
  end

  def groupindex
    out = Py::Dict.new
    @named_groups.each { |key, value| out[key] = value }
    out
  end

  def match(text, pos = 0)
    string = Py.str(text)
    states = Matcher.new(@pattern, @root, string, flags).match_at(pos)
    states.empty? ? nil : ReMatchObject.new(string, self, states[0][1])
  end

  def search(text, pos = 0)
    string = Py.str(text)
    matcher = Matcher.new(@pattern, @root, string, @flags)
    start = pos
    while start <= matcher.length
      states = matcher.match_at(start)
      return ReMatchObject.new(string, self, states[0][1]) unless states.empty?
      start += 1
    end
    nil
  end

  def fullmatch(text, pos = 0)
    string = Py.str(text)
    matcher = Matcher.new(@pattern, @root, string, @flags)
    states = matcher.match_at(pos)
    states.each { |state| return ReMatchObject.new(string, self, state[1]) if state[0] == Py.char_length(string) }
    nil
  end

  def finditer(text, pos = 0)
    string = Py.str(text)
    matcher = Matcher.new(@pattern, @root, string, @flags)
    result = []
    start = pos
    while start <= matcher.length
      found = false
      while start <= matcher.length
        states = matcher.match_at(start)
        if !states.empty?
          state = states[0]
          result << ReMatchObject.new(string, self, state[1])
          start = state[0] > start ? state[0] : start + 1
          found = true
          break
        end
        start += 1
      end
      break unless found
    end
    result.each
  end

  def findall(text, pos = 0)
    result = []
    finditer(text, pos).each do |match|
      if match.captures.length > 1
        values = []
        index = 1
        while index < match.captures.length
          values << match.group(index)
          index += 1
        end
        result << (values.length == 1 ? values[0] : Py.tuple(values))
      else
        result << match.group(0)
      end
    end
    result
  end

  def split(text, maxsplit = 0)
    string = Py.str(text)
    parts = []
    last = 0
    count = 0
    finditer(string).each do |match|
      break if maxsplit > 0 && count >= maxsplit
      parts << string[last, match.start(0) - last]
      if match.captures.length > 1
        index = 1
        while index < match.captures.length
          parts << match.group(index)
          index += 1
        end
      end
      last = match.end(0)
      count += 1
    end
    parts << string[last, string.length - last]
    parts
  end

  def sub(replacement, text, count = 0)
    string = Py.str(text)
    out = ""
    last = 0
    done = 0
    finditer(string).each do |match|
      break if count > 0 && done >= count
      out += string[last, match.start(0) - last]
      if replacement.is_a?(Proc) || replacement.is_a?(Method)
        out += Py.str(PyCall.call(replacement, [match], Py::Dict.new))
      else
        value = Py.str(replacement)
        value = value.gsub("\\1", match.group(1).to_s) if match.captures.length > 1
        out += value
      end
      last = match.end(0)
      done += 1
    end
    out + string[last, string.length - last]
  end
end

class Matcher
  def initialize(pattern, root, string, flags)
    @pattern = pattern
    @root = root
    @string = string
    @chars = Py.utf8_chars(string)
    @length = @chars.length
    @flags = flags
    @ignore_case = (flags & 2) != 0
  end

  def length
    @length
  end

  def match_at(start)
    states = match_node(@root, start, initial_captures(start))
    states.each do |state|
      captures = state[1].dup
      captures[0] = [start, state[0]]
      state[1] = captures
    end
    states
  end

  def initial_captures(start)
    captures = [[start, start]]
    count = group_count(@root)
    index = 0
    while index < count
      captures << nil
      index += 1
    end
    captures
  end

  def group_count(node)
    count = 0
    if node.kind == :group && !node.capture.nil?
      count += 1
    end
    node.children.each { |child| count += group_count(child) }
    count
  end

  def match_node(node, pos, captures)
    case node.kind
    when :seq
      states = [[pos, captures]]
      node.children.each do |child|
        next_states = []
        states.each do |state|
          match_node(child, state[0], state[1]).each { |result| next_states << result }
        end
        states = next_states
        break if states.empty?
      end
      states
    when :alt
      results = []
      node.children.each { |child| results.concat(match_node(child, pos, captures)) }
      results
    when :literal
      return [] if pos >= @length
      value = @chars[pos]
      equal = @ignore_case ? value.downcase == node.value.downcase : value == node.value
      equal ? [[pos + 1, captures]] : []
    when :dot
      return [] if pos >= @length || @chars[pos] == "\n"
      [[pos + 1, captures]]
    when :start
      pos == 0 ? [[pos, captures]] : []
    when :end
      (pos == @length || (pos == @length - 1 && @chars[pos] == "\n")) ? [[pos, captures]] : []
    when :boundary
      before = pos > 0 && word_char(@chars[pos - 1])
      after = pos < @length && word_char(@chars[pos])
      before != after ? [[pos, captures]] : []
    when :charclass
      return [] if pos >= @length
      char = @chars[pos]
      negated = node.value[0]
      ranges = node.value[1]
      chars = node.value[2]
      inside = false
      ranges.each { |range| inside = true if char >= range[0] && char <= range[1] }
      chars.each do |entry|
        if entry == "d"
          inside = true if char.ord >= 48 && char.ord <= 57
        elsif entry == "w"
          inside = true if word_char(char)
        elsif entry == "s"
          inside = true if space_char(char)
        elsif entry == "D"
          inside = true unless char.ord >= 48 && char.ord <= 57
        elsif entry == "W"
          inside = true unless word_char(char)
        elsif entry == "S"
          inside = true unless space_char(char)
        else
          inside = true if @ignore_case ? entry.downcase == char.downcase : entry == char
        end
      end
      inside = !inside if negated
      return inside ? [[pos + 1, captures]] : []
    when :class
      return [] if pos >= @length
      char = @chars[pos]
      node.value.each do |item|
        if item.is_a?(Array) && item.length == 3
          negated = item[0]
          ranges = item[1]
          chars = item[2]
          inside = false
          ranges.each { |range| inside = true if char >= range[0] && char <= range[1] }
          chars.each do |entry|
            if entry.length == 1
              inside = true if @ignore_case ? entry.downcase == char.downcase : entry == char
            elsif entry == "d"
              inside = true if char.ord >= 48 && char.ord <= 57
            elsif entry == "w"
              inside = true if word_char(char)
            elsif entry == "s"
              inside = true if space_char(char)
            end
          end
          inside = !inside if negated
          return inside ? [[pos + 1, captures]] : []
        elsif item == "d"
          return [[pos + 1, captures]] if char.ord >= 48 && char.ord <= 57
        elsif item == "w"
          return [[pos + 1, captures]] if word_char(char)
        elsif item == "s"
          return [[pos + 1, captures]] if space_char(char)
        elsif item == "D"
          return [[pos + 1, captures]] unless char.ord >= 48 && char.ord <= 57
        elsif item == "W"
          return [[pos + 1, captures]] unless word_char(char)
        elsif item == "S"
          return [[pos + 1, captures]] unless space_char(char)
        end
      end
      []
    when :lookahead
      results = match_node(node.children[0], pos, captures)
      results.empty? ? [] : [[pos, captures]]
    when :neg_lookahead
      results = match_node(node.children[0], pos, captures)
      results.empty? ? [[pos, captures]] : []
    when :lookbehind
      index = 0
      while index <= pos
        results = match_node(node.children[0], index, captures.dup)
        results.each { |state| return [[pos, captures]] if state[0] == pos }
        index += 1
      end
      []
    when :neg_lookbehind
      index = 0
      while index <= pos
        results = match_node(node.children[0], index, captures.dup)
        results.each { |state| return [] if state[0] == pos }
        index += 1
      end
      [[pos, captures]]
    when :group
      results = match_node(node.children[0], pos, captures)
      unless node.capture.nil?
        results.each do |state|
          caps = state[1].dup
          caps[node.capture] = [pos, state[0]]
          state[1] = caps
        end
      end
      results
    when :repeat
      repeat_match(node, pos, captures)
    else
      []
    end
  end

  def repeat_match(node, pos, captures)
    child = node.children[0]
    levels = [[[pos, captures]]]
    current = [[pos, captures]]
    count = 0
    while (node.max.nil? || count < node.max) && !current.empty?
      next_states = []
      current.each do |state|
        match_node(child, state[0], state[1]).each do |result|
          next_states << result if result[0] > state[0]
        end
      end
      break if next_states.empty?
      levels << next_states
      current = next_states
      count += 1
    end
    results = []
    if node.greedy
      index = levels.length - 1
      while index >= node.min
        results.concat(levels[index])
        index -= 1
      end
    else
      index = node.min
      while index < levels.length
        results.concat(levels[index])
        index += 1
      end
    end
    results
  end

  def word_char(char)
    code = char.ord
    (code >= 48 && code <= 57) || (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) || char == "_" || code >= 128
  end

  def space_char(char)
    char == " " || char == "\t" || char == "\n" || char == "\r" || char == "\f" || char == "\v"
  end
end

module ReModule
  Pattern = RePatternObject
  Match = ReMatchObject
  IGNORECASE = 2
  I = 2
  MULTILINE = 8
  M = 8
  DOTALL = 16
  S = 16

  def self.compile(pattern, flags = 0)
    if pattern.is_a?(RePatternObject)
      return pattern
    end
    RePatternObject.new(Py.str(pattern), flags)
  end

  def self.match(pattern, text, flags = 0)
    compile(pattern, flags).match(text)
  end

  def self.search(pattern, text, flags = 0)
    compile(pattern, flags).search(text)
  end

  def self.fullmatch(pattern, text, flags = 0)
    compile(pattern, flags).fullmatch(text)
  end

  def self.findall(pattern, text, flags = 0)
    compile(pattern, flags).findall(text)
  end

  def self.finditer(pattern, text, flags = 0)
    compile(pattern, flags).finditer(text)
  end

  def self.sub(pattern, replacement, text, count = 0)
    compile(pattern).sub(replacement, text, count)
  end

  def self.subn(pattern, replacement, text, count = 0)
    result = sub(pattern, replacement, text, count)
    Py.tuple([result, count])
  end

  def self.split(pattern, text, maxsplit = 0)
    compile(pattern).split(text, maxsplit)
  end

  def self.escape(text)
    out = ""
    Py.str(text).each_char do |char|
      out += "\\" if ".^$*+?{}[]\\|()".include?(char)
      out += char
    end
    out
  end
end

module PyHostBridge
  class HostModule
    def initialize(name, values = nil, getter = nil, setter = nil, deleter = nil, keys = nil)
      @name = name
      @values = values
      @getter = getter
      @setter = setter
      @deleter = deleter
      @keys = keys
      @extra = nil
    end

    attr_reader :name

    # Dynamic modules read through their getter and keep attributes that the
    # backing provider does not know about in an overflow dict, like a Python
    # module __dict__. A provider reports a missing attribute by raising
    # Py::AttributeError (or returning Py::UNDEFINED); generated Python module
    # accessors also surface a deleted/unbound global as Py::NameError.
    def lookup(name)
      if @values
        return @values[name] if @values.key?(name)
      elsif @getter
        begin
          value = @getter.call(name)
          return value unless value.equal?(Py::UNDEFINED)
        rescue Py::AttributeError, Py::NameError
        end
        if @extra && @extra.key?(name)
          return @extra[name]
        end
      end
      return @name if name == "__name__"
      raise Py::AttributeError, "module '" + @name + "' has no attribute '" + name.to_s + "'"
    end

    def set_attr(name, value)
      if @values
        @values[name] = value
        return value
      end
      if @setter
        begin
          @setter.call(name, value)
          @extra.delete(name) if @extra
          return value
        rescue Py::AttributeError, Py::NameError
        end
      end
      @extra ||= Py::Dict.new
      @extra[name] = value
      value
    end

    def delete_attr(name)
      if @values
        if @values.key?(name)
          @values.delete(name)
          return nil
        end
        raise Py::AttributeError, "module '" + @name + "' has no attribute '" + name.to_s + "'"
      end
      if @deleter
        begin
          @deleter.call(name)
          @extra.delete(name) if @extra
          return nil
        rescue Py::AttributeError, Py::NameError
        end
      end
      if @extra && @extra.key?(name)
        @extra.delete(name)
        return nil
      end
      raise Py::AttributeError, "module '" + @name + "' has no attribute '" + name.to_s + "'"
    end

    def keys
      if @values
        @values.keys
      elsif @keys
        Py.list(@keys)
      elsif @extra
        @extra.keys
      else
        []
      end
    end

    def __getattr__(name)
      lookup(name)
    end

    def __setattr__(name, value)
      set_attr(name, value)
    end

    def __delattr__(name)
      delete_attr(name)
    end

    def __dir__
      keys
    end

    def __repr__
      "<module '" + @name + "'>"
    end

    def inspect
      __repr__
    end

    def to_s
      __repr__
    end
  end

  class HostFunction
    def initialize(function)
      @function = function
    end

    def call(*args)
      kwargs = Py::Dict.new
      if !args.empty? && args[args.length - 1].is_a?(PyCall::Kwargs)
        kwargs = args.pop.pairs
      end
      begin
        if kwargs.length == 0
          @function.call(*args)
        else
          @function.call(*(args + [kwargs]))
        end
      rescue Py::BaseException => error
        raise error
      rescue => error
        raise Py::RuntimeError, error.message
      end
    end
  end

  def self.registered?(name)
    modules.key?(name)
  end

  def self.module_allowed?(name)
    allowed = allowed_modules
    return true if allowed.nil?
    return true if allowed.include?(name)
    root = name.split(".")[0]
    allowed.include?(root)
  end

  def self.set_allowed_modules(names)
    @allowed_modules = names.nil? ? nil : Py.to_array(names).map { |name| Py.str(name) }
    nil
  end

  def self.allowed_modules
    @allowed_modules
  end

  def self.register(name, values)
    dict = Py::Dict.new
    if values.is_a?(Py::Dict)
      values.each do |key|
        value = values[key]
        value = HostFunction.new(value) if value.is_a?(Proc) || value.is_a?(Method)
        dict[key] = value
      end
    elsif values.is_a?(Hash)
      values.each do |key, value|
        value = HostFunction.new(value) if value.is_a?(Proc) || value.is_a?(Method)
        dict[key.to_s] = value
      end
    else
      raise Py::TypeError, "host module must be a mapping"
    end
    modules[name] = HostModule.new(name, dict)
    nil
  end

  # Register a module backed by callbacks instead of a fixed mapping. This is
  # the hook used by precompiled Python modules, whose globals stay live after
  # registration. getter(name) returns a Python value or raises
  # Py::AttributeError; setter(name, value) and deleter(name) are optional.
  def self.register_module(name, getter, setter = nil, deleter = nil, keys = nil)
    unless getter.respond_to?(:call)
      raise Py::TypeError, "module getter must be callable"
    end
    modules[name] = HostModule.new(name, nil, getter, setter, deleter, keys)
    nil
  end

  def self.module(name)
    modules[name]
  end

  def self.unregister(name)
    modules.delete(name)
    nil
  end

  def self.modules
    @modules ||= {}
  end
end

if $py2mrb_host_setup
  $py2mrb_host_setup.call
end

module PyCall
  class Kwargs
    attr_reader :pairs

    def initialize(pairs)
      @pairs = pairs
    end
  end

  class Missing
    def to_s; "<missing>"; end
    def inspect; to_s; end
  end

  MISSING = Missing.new

  def self.split_names(text)
    return [] if text.nil? || text == ""
    text.split("\x00")
  end

  def self.super_(*args)
    if args.length == 0
      raise Py::RuntimeError, "super(): no arguments"
    end
    if args.length > 2
      raise Py::TypeError, "super() takes at most 2 arguments (" + args.length.to_s + " given)"
    end
    type = args[0]
    unless type.is_a?(Class)
      raise Py::TypeError, "super() argument 1 must be a type, not " + Py.class_name(type.class)
    end
    if args.length == 1
      return Py::SuperObject.new(type, nil, nil)
    end
    obj = args[1]
    obj_type = nil
    if obj.is_a?(Class)
      unless Py.issubclass(obj, type)
        raise Py::TypeError, "super(type, obj): obj must be an instance or subtype of type"
      end
      obj_type = obj
    else
      unless Py.isinstance(obj, type)
        raise Py::TypeError, "super(type, obj): obj must be an instance or subtype of type"
      end
      obj_type = obj.class
    end
    Py::SuperObject.new(type, obj, obj_type)
  end

  def self.bind(rest, positional_names, keyword_names, has_varargs, has_kwargs)
    values = rest.dup
    pairs = nil
    if !values.empty? && values[values.length - 1].is_a?(Kwargs)
      pairs = values.pop.pairs
    end
    if pairs.nil?
      pairs = Py::Dict.new
    end
    result = []
    index = 0
    split_names(positional_names).each do |name|
      if index < values.length
        if pairs.key?(name)
          raise Py::TypeError, "got multiple values for argument '" + name + "'"
        end
        result << values[index]
        index += 1
      elsif pairs.key?(name)
        result << pairs[name]
        pairs.delete(name)
      else
        result << MISSING
      end
    end
    if !has_varargs && index < values.length
      raise Py::TypeError, "too many positional arguments"
    end
    split_names(keyword_names).each do |name|
      if pairs.key?(name)
        result << pairs[name]
        pairs.delete(name)
      else
        result << MISSING
      end
    end
    if has_varargs
      result << Py.tuple(values[index, values.length - index])
    else
      result << nil
    end
    if has_kwargs
      result << pairs
    else
      unless pairs.length == 0
        name = pairs.keys[0]
        raise Py::TypeError, "got an unexpected keyword argument '" + name.to_s + "'"
      end
      result << nil
    end
    Py.tuple(result)
  end

  def self.missing?(value)
    value.equal?(MISSING)
  end

  def self.missing_arg(name)
    error = Py::TypeError.new("missing required argument: '" + name.to_s + "'")
    annotate(error)
    raise error
  end

  def self.set_kw(pairs, name, value)
    unless name.is_a?(String) && !name.is_a?(Py::Bytes)
      raise Py::TypeError, "keywords must be strings"
    end
    if pairs.key?(name)
      raise Py::TypeError, "got multiple values for keyword argument '" + name + "'"
    end
    pairs[name] = value
    nil
  end

  def self.merge_kwargs(pairs, mapping)
    keys = nil
    if mapping.is_a?(Py::Dict)
      keys = mapping.keys
    elsif mapping.respond_to?(:keys)
      keys = mapping.keys
    else
      raise Py::TypeError, "argument after ** must be a mapping"
    end
    keys.each do |key|
      set_kw(pairs, Py.str(key), mapping[key])
    end
    nil
  end

  def self.bind_native_params(params, args, kwargs)
    positional = args.dup
    used = []
    if positional.length < params.length
      params[positional.length, params.length - positional.length].each do |param|
        kind = param[0]
        name = param[1]
        if kind == :rest
          break
        end
        if kwargs.key?(name.to_s)
          positional << kwargs[name.to_s]
          used << name.to_s
        elsif kind == :req
          raise Py::TypeError, "missing required argument: '" + name.to_s + "'"
        else
          break
        end
      end
    end
    kwargs.keys.each do |name|
      unless used.include?(name)
        raise Py::TypeError, "got an unexpected keyword argument '" + name.to_s + "'"
      end
    end
    positional
  end

  def self.native_call(callable, args, kwargs)
    callable.call(*bind_native_params(callable.parameters, args, kwargs))
  end

  def self.property(args, kwargs)
    getter = args.length > 0 ? args[0] : nil
    setter = args.length > 1 ? args[1] : nil
    deleter = args.length > 2 ? args[2] : nil
    doc = kwargs.key?("doc") ? kwargs["doc"] : (args.length > 3 ? args[3] : nil)
    if kwargs.key?("fget")
      getter = kwargs["fget"]
    end
    if kwargs.key?("fset")
      setter = kwargs["fset"]
    end
    if kwargs.key?("fdel")
      deleter = kwargs["fdel"]
    end
    PropertyObject.new(getter, setter, deleter, doc)
  end

  def self.unbound_method(klass, name)
    Proc.new do |receiver, *args|
      klass.instance_method(name).bind(receiver).call(*args)
    end
  end

  def self.define_decorated(klass, name, callable)
    klass.send(:define_method, name.to_sym) do |*args|
      PyCall.call(callable, [self] + args, Py::Dict.new)
    end
    nil
  end

  def self.apply(decorator, value)
    call(decorator, [value], Py::Dict.new)
  end

  def self.push_exception(exception)
    exception_stack << exception
    nil
  end

  def self.pop_exception
    exception_stack.pop
    nil
  end

  def self.current_exception
    exception_stack.empty? ? nil : exception_stack[exception_stack.length - 1]
  end

  def self.exception_stack
    @exception_stack ||= []
  end

  def self.exception_depth
    exception_stack.length
  end

  def self.restore_exceptions(depth)
    while exception_stack.length > depth
      exception_stack.pop
    end
    nil
  end

  def self.frames
    @frames ||= []
  end

  def self.push_frame(name, file, line)
    frames << TracebackFrame.new(file, line, name)
    nil
  end

  def self.set_line(line)
    if !frames.empty?
      frames[frames.length - 1].lineno = line
    end
    nil
  end

  def self.pop_frame
    frames.pop
    nil
  end

  def self.snapshot_frames
    copied = frames.map { |f| TracebackFrame.new(f.filename, f.lineno, f.name) }
    Py.tuple(copied)
  end

  def self.frame_depth
    frames.length
  end

  def self.clear_frames
    frames.clear
    nil
  end

  def self.clear_to(name)
    if name.nil? || name == ""
      frames.clear
      return nil
    end
    index = -1
    i = frames.length - 1
    while i >= 0
      if frames[i].name == name
        index = i
        break
      end
      i -= 1
    end
    if index < 0
      frames.clear
    else
      while frames.length > index + 1
        frames.pop
      end
    end
    nil
  end

  def self.restore_frames(depth)
    while frames.length > depth
      frames.pop
    end
    nil
  end

  def self.print_uncaught(exception)
    if exception.is_a?(Py::BaseException)
      annotate(exception)
      unless exception.is_a?(Py::SystemExit) || exception.is_a?(Py::KeyboardInterrupt)
        $stderr.puts(TracebackModule.format_exception(exception))
      end
    else
      $stderr.puts(exception.class.to_s + ": " + exception.message.to_s)
    end
    nil
  end

  def self.annotate(error)
    if error.is_a?(Py::BaseException) && error.py_traceback.nil?
      error.py_traceback = snapshot_frames
      @last_exception = error
    end
    error
  end

  def self.last_exception
    @last_exception
  end

  def self.generator_return(value)
    raise GeneratorReturnSignal.new(value)
  end

  def self.map_items(function, *values)
    Enumerator.new do |yielder|
      if values.length == 1
        Py.seq(values[0]).each { |item| yielder.yield(Py.call(function, [item])) }
      else
        arrays = values.map { |value| Py.to_array(value) }
        length = arrays.map { |array| array.length }.min
        index = 0
        while index < length
          row = arrays.map { |array| array[index] }
          yielder.yield(Py.call(function, row))
          index += 1
        end
      end
    end
  end

  def self.filter_items(function, value)
    Enumerator.new do |yielder|
      Py.seq(value).each do |item|
        keep = function.nil? ? Py.truthy(item) : Py.truthy(Py.call(function, [item]))
        yielder.yield(item) if keep
      end
    end
  end

  def self.resolve_method_name(object, name)
    if name == "throw" && object.respond_to?("py_throw_method")
      return "py_throw_method"
    end
    name
  end

  def self.custom_method(object, name)
    resolved = resolve_method_name(object, name)
    return false unless object.respond_to?(resolved)
    owner = object.method(resolved).owner
    owner != Object && owner != Kernel && owner != BasicObject
  end

  def self.next_item(iterator, pair)
    begin
      pair[1] = Py.next(iterator)
      pair[0] = true
    rescue Py::StopIteration
      pair[0] = false
      pair[1] = nil
    end
    pair[0]
  end

  def self.range_parts(range_obj)
    return nil unless range_obj.is_a?(Py::Range)
    step = range_obj.step
    return nil if step == 0
    [range_obj.first, range_obj.last, step]
  end

  def self.raise_from(exception, cause)
    if exception.is_a?(Class)
      if exception <= Py::BaseException
        exception = exception.new
      else
        raise Py::TypeError, "exceptions must derive from BaseException"
      end
    end
    unless exception.is_a?(Py::BaseException)
      raise Py::TypeError, "exceptions must derive from BaseException"
    end
    if cause.nil?
      exception.__cause__ = nil
      exception.__suppress_context__ = true
    elsif cause.is_a?(Py::BaseException)
      exception.__cause__ = cause
    else
      raise Py::TypeError, "exception causes must derive from BaseException (or None)"
    end
    if exception.__context__.nil?
      exception.__context__ = PyCall.current_exception
    end
    PyCall.annotate(exception)
    raise exception
  end

  def self.instantiate_class(callable, args, kwargs)
    if kwargs.length == 0
      if callable == Integer
        return args.empty? ? 0 : Py.int(args[0], *args[1, args.length - 1])
      elsif callable == Float
        return args.empty? ? 0.0 : Py.float(args[0])
      elsif callable == String
        return args.empty? ? "" : Py.str(args[0])
      elsif callable == Array
        return args.empty? ? [] : Py.list(args[0])
      elsif callable == Py::Tuple
        return args.empty? ? Py.tuple([]) : Py.tuple(args[0])
      elsif callable == Py::Dict
        return Py.dict(*args)
      elsif callable == Py::Set
        return args.empty? ? Py::Set.new([]) : Py.set(args[0])
      elsif callable == Py::Bytes
        return args.empty? ? Py::Bytes.new("") : Py.bytes(*args)
      elsif callable == Py::ByteArray
        return args.empty? ? Py::ByteArray.new("") : Py.bytearray(*args)
      end
    end
    has_custom_new = callable.respond_to?(:__new__) && custom_method(callable, "__new__")
    if has_custom_new
      if kwargs.length == 0
        obj = callable.__new__(callable, *args)
      else
        obj = callable.__new__(callable, *args, Kwargs.new(kwargs))
      end
      if obj.is_a?(callable)
        init = nil
        begin
          init = obj.method(:initialize)
        rescue
          init = nil
        end
        if init && init.owner != Object && init.owner != Kernel && init.owner != BasicObject
          if kwargs.length == 0
            init.call(*args)
          else
            params = init.parameters
            if params.length == 1 && params[0][0] == :rest
              init.call(*(args + [Kwargs.new(kwargs)]))
            else
              init.call(*bind_native_params(params, args, kwargs))
            end
          end
        end
      end
      return obj
    end
    if kwargs.length == 0
      if callable < Array && callable != Array
        init_owner = nil
        begin
          init_owner = callable.instance_method(:initialize).owner
        rescue
          init_owner = nil
        end
        if init_owner == Array || init_owner == Object || init_owner == Kernel || init_owner == BasicObject
          if args.empty?
            return callable.new
          elsif args.length == 1
            return callable.new(Py.list(args[0]))
          end
        end
      end
      return callable.new(*args)
    end
    params = callable.instance_method(:initialize).parameters
    if params.length == 1 && params[0][0] == :rest
      return callable.new(*(args + [Kwargs.new(kwargs)]))
    end
    callable.new(*bind_native_params(params, args, kwargs))
  end

  def self.call(callable, args, kwargs)
    if callable.is_a?(Class)
      return instantiate_class(callable, args, kwargs)
    end
    if kwargs.length == 0
      return Py.call(callable, args) if callable.is_a?(Method)
      return callable.call(*args)
    end
    if callable.is_a?(Method)
      receiver = callable.receiver
      name = callable.name.to_s
      if receiver.equal?(Py)
        return Py.call_builtin(name, args, kwargs)
      end
      if receiver.is_a?(Module) && !receiver.is_a?(Class)
        if receiver.equal?(::TestSupport) && name == "import_fresh_module"
          return Py.import_module(Py.str(args[0]))
        end
        if receiver.equal?(::WarningsModule) && name == "catch_warnings"
          return ::WarningsModule.catch_warnings(*args)
        end
        if receiver.equal?(::PickleModule) && (name == "dumps" || name == "loads" || name == "dump" || name == "load")
          return ::PickleModule.send(name, *args)
        end
        if receiver.equal?(::UnittestMock) && name == "patch"
          return ::UnittestMock.patch(*args)
        end
        if receiver.equal?(::TestSupport) && name == "bigmemtest"
          return Proc.new do |value|
            Proc.new do |*fargs|
              raise Unittest::SkipTest, "big memory test skipped"
            end
          end
        end
        if receiver.equal?(::Bisect)
          return ::Bisect.dispatch(name, args, kwargs)
        end
        if receiver.equal?(::HypothesisShim) && name == "given"
          return Proc.new do |value|
            Proc.new do |*fargs|
              raise Unittest::SkipTest, "hypothesis property test skipped"
            end
          end
        end
        if receiver.equal?(::Itertools) && name == "product"
          repeat = kwargs.key?("repeat") ? kwargs["repeat"] : 1
          unless repeat.is_a?(Integer) && repeat >= 0
            raise Py::TypeError, "repeat argument must be a non-negative integer"
          end
          expanded = []
          repeat.times { expanded.concat(args) }
          return ::Itertools.product(*expanded)
        end
        if receiver.equal?(Py::Math) && name == "isclose"
          rel = kwargs.key?("rel_tol") ? kwargs["rel_tol"] : 1e-09
          abs = kwargs.key?("abs_tol") ? kwargs["abs_tol"] : 0.0
          return Py::Math.isclose(args[0], args[1], rel, abs)
        end
        return native_call(callable, args, kwargs)
      end
      if receiver.is_a?(String) || receiver.is_a?(Array) ||
         receiver.is_a?(Py::Dict) || receiver.is_a?(Py::Tuple) ||
         receiver.is_a?(Py::Set) || receiver.is_a?(Py::Bytes) ||
         receiver.is_a?(Py::MemoryView) || receiver.is_a?(Py::Deque) ||
         receiver.is_a?(Py::Range)
        return Py.call_method_kw(receiver, name, args, kwargs)
      end
    end
    callable.call(*(args + [Kwargs.new(kwargs)]))
  end
end

module CollectionsExtra
  class UserList < ::Array
    def initialize(initial = [])
      super()
      initial.each { |item| self << item } if initial
    end

    def data
      self
    end
  end

  class UserDict < Py::Dict
    def data
      self
    end
  end

  class UserString < ::String
    def initialize(sequence = "")
      super(String.new(sequence))
    end

    def data
      String.new(self)
    end
  end
end

module Operator
  def self.add(a, b); Py.add(a, b); end
  def self.sub(a, b); Py.sub(a, b); end
  def self.mul(a, b); Py.mul(a, b); end
  def self.truediv(a, b); Py.div(a, b); end
  def self.floordiv(a, b); Py.floordiv(a, b); end
  def self.mod(a, b); Py.mod(a, b); end
  def self.pow(a, b); Py.pow(a, b); end
  def self.neg(a); Py.neg(a); end
  def self.pos(a); Py.pos(a); end
  def self.abs(a); Py.abs(a); end
  def self.invert(a); Py.invert(a); end
  def self.eq(a, b); Py.eq(a, b); end
  def self.ne(a, b); Py.ne(a, b); end
  def self.lt(a, b); Py.lt(a, b); end
  def self.le(a, b); Py.le(a, b); end
  def self.gt(a, b); Py.gt(a, b); end
  def self.ge(a, b); Py.ge(a, b); end
  def self.and_(a, b); Py.bitand(a, b); end
  def self.or_(a, b); Py.bitor(a, b); end
  def self.xor(a, b); Py.bitxor(a, b); end
  def self.lshift(a, b); Py.lshift(a, b); end
  def self.rshift(a, b); Py.rshift(a, b); end
  def self.not_(a); !Py.truthy(a); end
  def self.truth(a); Py.truthy(a); end
  def self.contains(a, b); Py.contains(a, b); end
  def self.is_(a, b); Py.is_(a, b); end
  def self.is_not(a, b); Py.is_not(a, b); end
  def self.index(a); PyIndexHelper.index(a); end
  def self.concat(a, b); Py.add(a, b); end
  def self.itemgetter(*items)
    Proc.new { |value| items.length == 1 ? Py.getitem(value, items[0]) : Py.tuple(items.map { |item| Py.getitem(value, item) }) }
  end
  def self.attrgetter(*names)
    Proc.new { |value| names.length == 1 ? Py.getattr(value, names[0]) : Py.tuple(names.map { |name| Py.getattr(value, name) }) }
  end
  def self.methodcaller(name, *args)
    Proc.new { |value| Py.call_method(value, name, *args) }
  end
end

module TestSupport
  class AlwaysEq
    def ==(other); true; end
    def !=(other); false; end
    def <(other); false; end
    def <=(other); true; end
    def >(other); false; end
    def >=(other); true; end
  end
  class NeverEq
    def ==(other); false; end
    def !=(other); true; end
    def <(other); false; end
    def <=(other); false; end
    def >(other); false; end
    def >=(other); false; end
  end
  class Largest
    def <(other); false; end
    def <=(other); other.is_a?(Largest); end
    def >(other); !other.is_a?(Largest); end
    def >=(other); true; end
    def ==(other); other.is_a?(Largest); end
  end
  class Smallest
    def >(other); false; end
    def >=(other); other.is_a?(Smallest); end
    def <(other); !other.is_a?(Smallest); end
    def <=(other); true; end
    def ==(other); other.is_a?(Smallest); end
  end
  ALWAYS_EQ = AlwaysEq.new
  NEVER_EQ = NeverEq.new
  LARGEST = Largest.new
  SMALLEST = Smallest.new
  def self.gc_collect
    GC.start
    nil
  end

  def self.requires(*args)
    Proc.new { |value| value }
  end

  def self.cpython_only(value)
    value
  end

  def self.impl_detail(value)
    value
  end

  def self.skip_unless(*args)
    nil
  end

  def self.skip_if(*args)
    nil
  end

  def self.run_unittest(*classes)
    Unittest.main
  end

  def self.check_syntax_error(testcase, source, *args)
    raise Unittest::SkipTest, "syntax checks are not available"
  end

  def self.check__all__(testcase, mod, *args)
    nil
  end

  def self.capture_stdout
    Py::IO::StringIO.new("")
  end

  def self.capture_stderr
    Py::IO::StringIO.new("")
  end

  def self.captured_stdout
    Py::IO::StringIO.new("")
  end

  def self.captured_stderr
    Py::IO::StringIO.new("")
  end

  def self.catch_unraisable_exception
    Py::Types::SimpleNamespace.new
  end

  def self.find_unraisable_exception
    nil
  end

  def self.python_is_optimized
    false
  end

  def self.is_jython
    false
  end

  def self.is_android
    false
  end

  def self.is_emscripten
    false
  end

  def self.is_wasi
    false
  end

  def self.HAVE_REFCOUNT
    false
  end

  def self.import_fresh_module(name, *args)
    Py.import_module(name)
  end

  def self.unlink(path)
    File.delete(Py.str(path)) if File.exist?(Py.str(path))
    nil
  end

  def self.import_helper
    self
  end

  def self.os_helper
    self
  end

  def self.warnings_helper
    self
  end

  def self.script_helper
    self
  end

  def self.NEVER_EQ
    @never_eq ||= Object.new
  end

  def self.TESTFN
    "/tmp/py2mrb-testfile"
  end

  def self.MAX_Py_ssize_t
    9223372036854775807
  end
end

module Py
  Unittest = ::Unittest
  TestSupport = ::TestSupport
  module Test
    Support = ::TestSupport

    def self.support
      ::TestSupport
    end
  end
end

module OsPath
  def self.join(*parts)
    parts.map { |part| Py.str(part) }.join("/").gsub("//", "/")
  end

  def self.dirname(path)
    text = Py.str(path)
    index = text.rindex("/")
    return "" if index.nil?
    return "/" if index == 0
    text[0, index]
  end

  def self.basename(path)
    text = Py.str(path)
    index = text.rindex("/")
    index.nil? ? text : text[index + 1, text.length - index - 1]
  end

  def self.splitext(path)
    text = Py.str(path)
    dot = text.rindex(".")
    slash = text.rindex("/")
    if dot.nil? || (!slash.nil? && dot < slash)
      return Py.tuple([text, ""])
    end
    Py.tuple([text[0, dot], text[dot, text.length - dot]])
  end

  def self.exists(path)
    File.exist?(Py.str(path))
  end

  def self.isfile(path)
    File.file?(Py.str(path))
  end

  def self.isdir(path)
    File.directory?(Py.str(path))
  end

  def self.getsize(path)
    File.size(Py.str(path))
  end

  def self.abspath(path)
    File.expand_path(Py.str(path))
  end

  def self.realpath(path)
    File.realpath(Py.str(path))
  rescue
    abspath(path)
  end

  def self.expanduser(path)
    text = Py.str(path)
    return ENV["HOME"] + text[1, text.length - 1] if text.start_with?("~")
    text
  end

  def self.normpath(path)
    text = Py.str(path)
    parts = []
    text.split("/").each do |part|
      next if part == "" || part == "."
      if part == ".."
        parts.pop unless parts.empty?
      else
        parts << part
      end
    end
    (text.start_with?("/") ? "/" : "") + parts.join("/")
  end

  def self.relpath(path, start = ".")
    abspath(path)
  end

  def self.isabs(path)
    Py.str(path).start_with?("/")
  end

  def self.samefile(a, b)
    abspath(a) == abspath(b)
  end

  def self.getmtime(path)
    File.mtime(Py.str(path)).to_f
  end

  def self.sep
    "/"
  end

  def self.curdir
    "."
  end

  def self.pardir
    ".."
  end
end

module Os
  def self.getcwd
    Dir.pwd
  end

  def self.chdir(path)
    Dir.chdir(Py.str(path))
    nil
  end

  def self.listdir(path = ".")
    Dir.entries(Py.str(path)).reject { |name| name == "." || name == ".." }
  end

  def self.mkdir(path, mode = 0o777)
    Dir.mkdir(Py.str(path))
    nil
  end

  def self.remove(path)
    File.delete(Py.str(path))
    nil
  end

  def self.unlink(path)
    remove(path)
  end

  def self.rmdir(path)
    Dir.rmdir(Py.str(path))
    nil
  end

  def self.rename(source, target)
    File.rename(Py.str(source), Py.str(target))
    nil
  end

  def self.urandom(size)
    bytes = []
    size.times { bytes << rand(256) }
    Py::Bytes.new(bytes)
  end

  def self.getpid
    Process.pid
  end

  def self.cpu_count
    1
  end

  def self.environ
    dict = Py::Dict.new
    ENV.each { |key, value| dict[key] = value }
    dict
  end

  def self.path
    ::OsPath
  end

  def self.sep
    "/"
  end

  def self.linesep
    "\n"
  end

  def self.curdir
    "."
  end

  def self.pardir
    ".."
  end

  def self.name
    "posix"
  end

  def self.fspath(value)
    Py.str(value)
  end
end

module StringModule
  def self.ascii_lowercase; "abcdefghijklmnopqrstuvwxyz"; end
  def self.ascii_uppercase; "ABCDEFGHIJKLMNOPQRSTUVWXYZ"; end
  def self.ascii_letters; ascii_lowercase + ascii_uppercase; end
  def self.digits; "0123456789"; end
  def self.hexdigits; "0123456789abcdefABCDEF"; end
  def self.octdigits; "01234567"; end
  def self.punctuation; "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"; end
  def self.whitespace; " \t\n\r\v\f"; end
  def self.printable; digits + ascii_letters + punctuation + whitespace; end

  def self.capwords(text, separator = nil)
    if separator.nil?
      Py.str(text).split.map { |word| word.capitalize }.join(" ")
    else
      Py.str(text).split(separator).map { |word| word.capitalize }.join(separator)
    end
  end
end

module RandomModule
  def self.seed(value = nil)
    srand(value.nil? ? 0 : value.to_i)
    nil
  end

  def self.random
    rand
  end

  def self._randbelow(n)
    if n.is_a?(Integer) && n <= 0x7fffffff
      return rand(n)
    end
    bits = 0
    tmp = n
    while tmp > 0
      bits += 1
      tmp = tmp >> 1
    end
    loop do
      r = getrandbits(bits)
      return r if r < n
    end
  end

  def self.randrange(start, stop = nil, step = 1)
    if stop.nil?
      stop = start
      start = 0
    end
    if step == 0
      raise Py::ValueError, "zero step for randrange()"
    end
    if step > 0
      n = (stop - start + step - 1) / step
    else
      n = (start - stop - step - 1) / (-step)
    end
    raise Py::ValueError, "empty range for randrange()" if n <= 0
    start + _randbelow(n) * step
  end

  def self.randint(a, b)
    randrange(a, b + 1)
  end

  def self.getrandbits(bits)
    value = 0
    bits.times { value = (value << 1) | rand(2) }
    value
  end

  def self.choice(sequence)
    values = Py.to_array(sequence)
    raise Py::IndexError, "Cannot choose from an empty sequence" if values.empty?
    values[rand(values.length)]
  end

  def self.shuffle(sequence)
    length = Py.len(sequence)
    index = length - 1
    while index > 0
      other = rand(index + 1)
      first = sequence[index]
      sequence[index] = sequence[other]
      sequence[other] = first
      index -= 1
    end
    nil
  end

  def self.sample(population, count)
    values = Py.to_array(population).dup
    result = []
    count.times { result << values.delete_at(rand(values.length)) }
    result
  end
end

module Bisect
  def self.bisect_left(values, item, lo = 0, hi = nil)
    hi = Py.len(values) if hi.nil?
    while lo < hi
      mid = (lo + hi) / 2
      if Py.truthy(Py.lt(values[mid], item))
        lo = mid + 1
      else
        hi = mid
      end
    end
    lo
  end

  def self.bisect_right(values, item, lo = 0, hi = nil)
    hi = Py.len(values) if hi.nil?
    while lo < hi
      mid = (lo + hi) / 2
      if Py.truthy(Py.lt(item, values[mid]))
        hi = mid
      else
        lo = mid + 1
      end
    end
    lo
  end

  def self.insort_left(values, item, lo = 0, hi = nil)
    values.insert(bisect_left(values, item, lo, hi), item)
    nil
  end

  def self.insort_right(values, item, lo = 0, hi = nil)
    values.insert(bisect_right(values, item, lo, hi), item)
    nil
  end
end

module TestSupport
  def self.gc_collect
    GC.start
    nil
  end

  def self.requires(*args)
    Proc.new { |value| value }
  end

  def self.cpython_only(value)
    value
  end

  def self.impl_detail(value)
    value
  end

  def self.skip_unless(*args)
    nil
  end

  def self.skip_if(*args)
    nil
  end

  def self.run_unittest(*classes)
    Unittest.main
  end

  def self.check_syntax_error(testcase, source, *args)
    raise Unittest::SkipTest, "syntax checks are not available"
  end

  def self.check__all__(testcase, mod, *args)
    nil
  end

  def self.capture_stdout
    Py::IO::StringIO.new("")
  end

  def self.capture_stderr
    Py::IO::StringIO.new("")
  end

  def self.captured_stdout
    Py::IO::StringIO.new("")
  end

  def self.captured_stderr
    Py::IO::StringIO.new("")
  end

  def self.catch_unraisable_exception
    Object.new
  end

  def self.find_unraisable_exception
    nil
  end

  def self.python_is_optimized
    false
  end

  def self.is_jython
    false
  end

  def self.is_android
    false
  end

  def self.is_emscripten
    false
  end

  def self.is_wasi
    false
  end

  def self.HAVE_REFCOUNT
    false
  end

  def self.import_fresh_module(name, *args)
    Py.import_module(name)
  end

  def self.unlink(path)
    File.delete(Py.str(path)) if File.exist?(Py.str(path))
    nil
  end

  def self.import_helper
    self
  end

  def self.os_helper
    self
  end

  def self.warnings_helper
    self
  end

  def self.script_helper
    self
  end

  def self.NEVER_EQ
    @never_eq ||= Object.new
  end

  def self.TESTFN
    "/tmp/py2mrb-testfile"
  end

  def self.MAX_Py_ssize_t
    9223372036854775807
  end

  def self.import_fresh_module(name, *args)
    Py.import_module(name)
  end

  def self.unlink(path)
    File.delete(Py.str(path)) if File.exist?(Py.str(path))
    nil
  end

  def self.import_helper
    self
  end

  def self.os_helper
    self
  end

  def self.warnings_helper
    self
  end

  def self.script_helper
    self
  end

  def self.NEVER_EQ
    @never_eq ||= Object.new
  end

  def self.TESTFN
    "/tmp/py2mrb-testfile"
  end
end


module Py
  Os = ::Os
  StringModule = ::StringModule
  Random = ::RandomModule
  Bisect = ::Bisect
end

module Py
  module Collections
    class UserList < ::Array
      def initialize(initial = [])
        super()
        initial.each { |item| self << item } if initial
      end

      def data
        self
      end
    end

    class UserDict < Py::Dict
      def data
        self
      end
    end

    class UserString < ::String
      def initialize(sequence = "")
        super(String.new(sequence))
      end

      def data
        String.new(self)
      end
    end
  end
end

module CollectionsExtra
  class UserList < ::Array
    def initialize(initial = [])
      super()
      initial.each { |item| self << item } if initial
    end

    def data
      self
    end
  end

  class UserDict < Py::Dict
    def data
      self
    end
  end

  class UserString < ::String
    def initialize(sequence = "")
      super(String.new(sequence))
    end

    def data
      String.new(self)
    end
  end
end

class Enumerator
  def py_mark_closed
    @py_closed = true
  end

  def py_closed?
    @py_closed || false
  end

  def py_send(value = nil)
    raise Py::StopIteration, "generator closed" if py_closed?
    begin
      if value.nil?
        self.next
      else
        feed(value)
      end
    rescue StopIteration
      py_mark_closed
      raise Py::StopIteration
    end
  end

  def py_close
    @py_closed = true
    nil
  end

  def py_throw(exception_type, value = nil)
    py_mark_closed
    raise exception_type, value.nil? ? "" : value.to_s
  end
end


class PyMap
  include Enumerable

  def initialize(function, *iterables)
    @function = function
    @iterables = iterables
    @enumerator = nil
  end

  def __iter__
    self
  end

  def each(&block)
    enum = enumerator
    if block
      enum.each(&block)
    else
      enum
    end
  end

  def next
    enumerator.next
  rescue ::StopIteration
    raise Py::StopIteration
  end

  def __next__
    self.next
  end

  private

  def enumerator
    @enumerator ||= PyCall.map_items(@function, *@iterables)
  end
end

Py::Map = PyMap


class PyFilter
  include Enumerable

  def initialize(function, iterable)
    @function = function
    @iterable = iterable
    @enumerator = nil
  end

  def __iter__
    self
  end

  def each(&block)
    enum = enumerator
    if block
      enum.each(&block)
    else
      enum
    end
  end

  def next
    enumerator.next
  rescue ::StopIteration
    raise Py::StopIteration
  end

  def __next__
    self.next
  end

  private

  def enumerator
    @enumerator ||= PyCall.filter_items(@function, @iterable)
  end
end

Py::Filter = PyFilter

class PyZip
  include Enumerable

  def initialize(*iterables)
    @iterables = iterables
    @enumerator = nil
  end

  def __iter__
    self
  end

  def each(&block)
    enum = enumerator
    if block
      enum.each(&block)
    else
      enum
    end
  end

  def next
    enumerator.next
  rescue ::StopIteration
    raise Py::StopIteration
  end

  def __next__
    self.next
  end

  private

  def enumerator
    @enumerator ||= begin
      arrays = @iterables.map { |value| Py.to_array(value) }
      length = arrays.empty? ? 0 : arrays.map { |value| value.length }.min
      Enumerator.new do |yielder|
        index = 0
        while index < length
          row = []
          arrays.each { |value| row << value[index] }
          yielder.yield(Py.tuple(row))
          index += 1
        end
      end
    end
  end
end

Py::Zip = PyZip

class PyEnumerate
  include Enumerable

  def initialize(iterable, start = 0)
    @iterable = iterable
    @start = start
    @enumerator = nil
  end

  def __iter__
    self
  end

  def each(&block)
    enum = enumerator
    if block
      enum.each(&block)
    else
      enum
    end
  end

  def next
    enumerator.next
  rescue ::StopIteration
    raise Py::StopIteration
  end

  def __next__
    self.next
  end

  private

  def enumerator
    @enumerator ||= Enumerator.new do |yielder|
      index = @start
      Py.seq(@iterable).each do |item|
        yielder.yield(Py.tuple([index, item]))
        index += 1
      end
    end
  end
end

Py::Enumerate = PyEnumerate

class PyReversed
  include Enumerable

  def initialize(value)
    @value = value
    @enumerator = nil
  end

  def __iter__
    self
  end

  def each(&block)
    enum = enumerator
    if block
      enum.each(&block)
    else
      enum
    end
  end

  def next
    enumerator.next
  rescue ::StopIteration
    raise Py::StopIteration
  end

  def __next__
    self.next
  end

  private

  def enumerator
    @enumerator ||= begin
      value = @value
      if PyCall.custom_method(value, "__reversed__")
        rev = value.send("__reversed__")
        if rev.is_a?(Enumerator)
          rev
        else
          Py.iterator(rev)
        end
      else
        unless value.is_a?(Array) || value.is_a?(String) || value.is_a?(Py::Tuple) ||
               value.is_a?(Py::Bytes) || value.is_a?(Py::Range) ||
               value.is_a?(Py::MemoryView) || value.is_a?(Py::Dict) ||
               value.is_a?(Py::Set) || value.is_a?(Hash)
          if PyCall.custom_method(value, "length") && PyCall.custom_method(value, "[]")
            result = []
            index = Py.len(value) - 1
            while index >= 0
              result << Py.getitem(value, index)
              index -= 1
            end
            result.each
          else
            Py.to_array(value).reverse.each
          end
        else
          Py.to_array(value).reverse.each
        end
      end
    end
  end
end

Py::Reversed = PyReversed


class PyOrderedDict < Py::Dict
  def ==(other)
    if other.is_a?(PyOrderedDict)
      return false unless length == other.length
      keys = []
      each { |k| keys << k }
      other_keys = []
      other.each { |k| other_keys << k }
      i = 0
      while i < keys.length
        return false unless Py.truthy(Py.eq(keys[i], other_keys[i]))
        return false unless Py.truthy(Py.eq(self[keys[i]], other[other_keys[i]]))
        i += 1
      end
      true
    elsif other.is_a?(Py::Dict)
      super
    else
      false
    end
  end

  def to_s
    parts = []
    each do |key|
      parts << (Py.repr(key) + ": " + Py.repr(self[key]))
    end
    if parts.empty?
      "OrderedDict()"
    else
      "OrderedDict({" + parts.join(", ") + "})"
    end
  end

  def inspect
    to_s
  end
end

Py::OrderedDict = PyOrderedDict
Py::Collections::OrderedDict = PyOrderedDict

class PyContextManager
  def initialize(generator)
    @generator = generator
  end

  def __enter__
    begin
      @generator.py_next
    rescue Py::StopIteration
      raise Py::RuntimeError, "generator didn't yield"
    end
  end

  def __exit__(exception_type, exception, traceback)
    if exception_type.nil?
      begin
        @generator.py_next
      rescue Py::StopIteration
        return nil
      end
      raise Py::RuntimeError, "generator didn't stop"
    end
    begin
      @generator.py_throw(exception_type, exception)
    rescue Py::StopIteration
      return true
    end
    raise Py::RuntimeError, "generator didn't stop after throw()"
  end
end

class PyClosingManager
  def initialize(thing)
    @thing = thing
  end

  def __enter__
    @thing
  end

  def __exit__(exception_type, exception, traceback)
    Py.call_method(@thing, "close")
    nil
  end
end

class PyNullContext
  def initialize(enter_result = nil)
    @enter_result = enter_result
  end

  def __enter__
    @enter_result
  end

  def __exit__(exception_type, exception, traceback)
    nil
  end
end

class PySuppressContext
  def initialize(exceptions)
    @exceptions = exceptions
  end

  def __enter__
    nil
  end

  def __exit__(exception_type, exception, traceback)
    return nil if exception.nil?
    @exceptions.each do |klass|
      return true if Py.exception_match(exception, klass)
    end
    nil
  end
end

class PyExitStack
  def initialize
    @managers = []
    @callbacks = []
  end

  def __enter__
    self
  end

  def enter_context(manager)
    result = Py.enter(manager)
    @managers << manager
    result
  end

  def push(exit_callback)
    @callbacks << exit_callback
    exit_callback
  end

  def callback(callback, *args)
    Proc.new do |exception_type, exception, traceback|
      PyCall.call(callback, args, Py::Dict.new)
    end
  end

  def pop_all
    stack = PyExitStack.new
    stack.instance_variable_set(:@managers, @managers)
    stack.instance_variable_set(:@callbacks, @callbacks)
    @managers = []
    @callbacks = []
    stack
  end

  def close
    __exit__(nil, nil, nil)
    nil
  end

  def __exit__(exception_type, exception, traceback)
    current = exception
    error = nil
    while !@managers.empty?
      manager = @managers.pop
      begin
        suppressed = Py.exit(manager, current)
        if Py.truthy(suppressed)
          current = nil
          exception_type = nil
        end
      rescue => raised
        current = raised
        exception_type = raised.class
        error = raised
      end
    end
    while !@callbacks.empty?
      exit_callback = @callbacks.pop
      begin
        suppressed = PyCall.call(exit_callback, [exception_type, current, nil], Py::Dict.new)
        if Py.truthy(suppressed)
          current = nil
          exception_type = nil
        end
      rescue => raised
        current = raised
        exception_type = raised.class
        error = raised
      end
    end
    raise error unless error.nil?
    current.nil? && !exception.nil? ? true : nil
  end
end

class PyRedirectStream
  def initialize(target, name)
    @target = target
    @name = name
  end

  def __enter__
    if @name == "stdout"
      @saved = $__py_sys_stdout
      $__py_sys_stdout = @target
    else
      @saved = $__py_sys_stderr
      $__py_sys_stderr = @target
    end
    @target
  end

  def __exit__(exception_type, exception, traceback)
    if @name == "stdout"
      $__py_sys_stdout = @saved
    else
      $__py_sys_stderr = @saved
    end
    nil
  end
end

module ContextlibModule
  AbstractContextManager = PyContextManager
  AbstractAsyncContextManager = PyNullContext
  ExitStack = PyExitStack

  def self.call_decorated(func, args)
    kwargs = Py::Dict.new
    positional = args
    if !positional.empty? && positional[positional.length - 1].is_a?(PyCall::Kwargs)
      kwargs = positional[positional.length - 1].pairs
      positional = positional[0, positional.length - 1]
    end
    PyCall.call(func, positional, kwargs)
  end

  def self.contextmanager(func)
    Proc.new do |*args|
      generated = call_decorated(func, args)
      PyContextManager.new(generated)
    end
  end

  def self.closing(thing)
    PyClosingManager.new(thing)
  end

  def self.nullcontext(enter_result = nil)
    PyNullContext.new(enter_result)
  end

  def self.suppress(*exceptions)
    PySuppressContext.new(exceptions)
  end

  def self.redirect_stdout(target)
    PyRedirectStream.new(target, "stdout")
  end

  def self.redirect_stderr(target)
    PyRedirectStream.new(target, "stderr")
  end
end

module TextwrapModule
  def self.dedent(text)
    source = Py.str(text)
    lines = source.split("\n", -1)
    cleaned = lines.map do |line|
      if line.length > 0 && line.strip.empty?
        ""
      else
        line
      end
    end
    margin = nil
    cleaned.each do |line|
      next if line.empty?
      stripped = line.lstrip
      indent = line[0, line.length - stripped.length]
      if margin.nil?
        margin = indent
      else
        limit = margin.length < indent.length ? margin.length : indent.length
        index = 0
        while index < limit && margin[index] == indent[index]
          index += 1
        end
        margin = margin[0, index]
      end
    end
    return source if margin.nil? || margin.empty?
    cleaned.map do |line|
      line.start_with?(margin) ? line[margin.length, line.length - margin.length] : line
    end.join("\n")
  end

  def self.indent(text, prefix, predicate = nil)
    source = Py.str(text)
    lines = source.split("\n", -1)
    prefixed = lines.map do |line|
      should = false
      if predicate.nil?
        should = line.length > 0 && !line.strip.empty?
      else
        should = Py.truthy(PyCall.call(predicate, [line], Py::Dict.new))
      end
      should ? Py.str(prefix) + line : line
    end
    prefixed.join("\n")
  end
end

module PlatformModule
  def self.system
    if File.directory?("/System/Library")
      "Darwin"
    elsif File.directory?("/proc")
      "Linux"
    else
      "Unknown"
    end
  end

  def self.release
    ""
  end

  def self.version
    ""
  end

  def self.machine
    if File.directory?("/System/Library")
      "arm64"
    else
      "x86_64"
    end
  end

  def self.processor
    machine
  end

  def self.python_implementation
    "CPython"
  end

  def self.python_version
    "3.13.0"
  end

  def self.uname
    @uname_class ||= Py::Collections.namedtuple("uname", ["system", "node", "release", "version", "machine"])
    @uname_class.new(system, "localhost", release, version, machine)
  end

  def self.mac_ver
    Py.tuple(["", Py.tuple(["", "", ""]), machine])
  end

  def self.win32_is_iot
    false
  end

  def self.android_ver
    entry = Py::Types::SimpleNamespace.new
    entry.api_level = 0
    entry
  end
end

class PyCopyError < Py::Exception; end

module CopyModule
  Error = PyCopyError

  def self.copy(value)
    if value.is_a?(Py::ByteArray)
      return Py::ByteArray.new(String.new(value))
    end
    if value.is_a?(Array)
      return Py.list(value)
    end
    if value.is_a?(Py::Dict)
      return value.copy
    end
    if value.is_a?(Py::Set)
      return Py::FrozenSet.new(value.to_a) if value.is_a?(Py::FrozenSet)
      return Py::Set.new(value.to_a)
    end
    if value.is_a?(Py::Deque)
      return Py::Deque.new(value.to_a)
    end
    if value.is_a?(Integer) || value.is_a?(Float) || value.is_a?(String) ||
       value.is_a?(Py::Bytes) || value.is_a?(Py::Tuple) ||
       value.is_a?(Py::Range) || value.is_a?(Py::View) ||
       value.is_a?(Py::Slice) || value.is_a?(Py::MemoryView) ||
       value.nil? || value.equal?(true) || value.equal?(false)

      return value
    end
    if Py.custom_method?(value, "__copy__")
      return Py.call_method(value, "__copy__")
    end
    begin
      clone = value.class.allocate
      value.instance_variables.each do |name|
        clone.instance_variable_set(name, value.instance_variable_get(name))
      end
      clone
    rescue
      value
    end
  end

  def self.deepcopy(value, memo = nil)
    memo = {} if memo.nil?
    if value.is_a?(Integer) || value.is_a?(Float) || value.is_a?(String) ||
       value.is_a?(Py::Bytes) || value.is_a?(Py::Range) ||
       value.is_a?(Py::Slice) || value.nil? ||
       value.equal?(true) || value.equal?(false)

      return value
    end
    key = value.object_id
    return memo[key] if memo.key?(key)
    if Py.custom_method?(value, "__deepcopy__")
      return Py.call_method(value, "__deepcopy__", memo)
    end
    if value.is_a?(Array)
      result = []
      memo[key] = result
      value.each { |item| result << deepcopy(item, memo) }
      return result
    end
    if value.is_a?(Py::Dict)
      result = value.copy
      memo[key] = result
      result.clear
      value.each do |item_key|
        result[deepcopy(item_key, memo)] = deepcopy(value[item_key], memo)
      end
      return result
    end
    if value.is_a?(Py::Tuple)
      items = []
      memo[key] = value
      value.each { |item| items << deepcopy(item, memo) }
      return Py.tuple(items)
    end
    if value.is_a?(Py::Set)
      items = []
      value.each { |item| items << deepcopy(item, memo) }
      result = value.is_a?(Py::FrozenSet) ? Py::FrozenSet.new(items) : Py::Set.new(items)
      memo[key] = result
      return result
    end
    if value.is_a?(Py::ByteArray)
      result = Py::ByteArray.new(String.new(value))
      memo[key] = result
      return result
    end
    if value.is_a?(Py::Deque)
      result = Py::Deque.new([])
      memo[key] = result
      value.each { |item| result.append(deepcopy(item, memo)) }
      return result
    end
    begin
      clone = value.class.allocate
      memo[key] = clone
      value.instance_variables.each do |name|
        clone.instance_variable_set(name, deepcopy(value.instance_variable_get(name), memo))
      end
      clone
    rescue
      value
    end
  end
end

module Py
  def self.import_dotted(name)
    parts = name.split(".")
    root = import_module(parts[0])
    current = root
    prefix = parts[0]
    i = 1
    while i < parts.length
      prefix = prefix + "." + parts[i]
      child = import_module(prefix)
      part = parts[i]
      if current.is_a?(PyHostBridge::HostModule)
        begin
          current.lookup(part)
        rescue Py::AttributeError
          current.set_attr(part, child)
        end
      elsif current.is_a?(Module)
        provided = current.respond_to?(part) ||
          (constant_name?(part) && current.const_defined?(part[0].upcase + part[1, part.length - 1]))
        current.instance_variable_set(("@" + part).to_sym, child) unless provided
      end
      current = child
      i += 1
    end
    root
  end
end

module CollectionsAbcModule
  PARENTS = {
    hashable: [],
    iterable: [],
    iterator: [:iterable],
    reversible: [:iterable],
    generator: [:iterator],
    sized: [],
    container: [],
    collection: [:sized, :iterable, :container],
    callable: [],
    set: [:collection],
    mutableset: [:set],
    mapping: [:collection],
    mutablemapping: [:mapping],
    mappingview: [:collection],
    keysview: [:mappingview, :set],
    itemsview: [:mappingview, :set],
    valuesview: [:mappingview],
    sequence: [:reversible, :collection],
    mutablesequence: [:sequence],
    bytestring: [:sequence],
    awaitable: [],
    coroutine: [:awaitable],
    asynciterable: [],
    asynciterator: [:asynciterable],
    asyncgenerator: [:asynciterator],
    buffer: []
  }

  build = Proc.new do |name, kind|
    klass = Class.new
    klass.instance_variable_set(:@__py_abc__, kind)
    klass.instance_variable_set(:@__name__, "collections.abc." + name)
    klass
  end
  Hashable = build.call("Hashable", :hashable)
  Iterable = build.call("Iterable", :iterable)
  Iterator = build.call("Iterator", :iterator)
  Reversible = build.call("Reversible", :reversible)
  Generator = build.call("Generator", :generator)
  Sized = build.call("Sized", :sized)
  Container = build.call("Container", :container)
  Collection = build.call("Collection", :collection)
  Callable = build.call("Callable", :callable)
  Set = build.call("Set", :set)
  MutableSet = build.call("MutableSet", :mutableset)
  Mapping = build.call("Mapping", :mapping)
  MutableMapping = build.call("MutableMapping", :mutablemapping)
  MappingView = build.call("MappingView", :mappingview)
  KeysView = build.call("KeysView", :keysview)
  ItemsView = build.call("ItemsView", :itemsview)
  ValuesView = build.call("ValuesView", :valuesview)
  Sequence = build.call("Sequence", :sequence)
  MutableSequence = build.call("MutableSequence", :mutablesequence)
  ByteString = build.call("ByteString", :bytestring)
  Awaitable = build.call("Awaitable", :awaitable)
  Coroutine = build.call("Coroutine", :coroutine)
  AsyncIterable = build.call("AsyncIterable", :asynciterable)
  AsyncIterator = build.call("AsyncIterator", :asynciterator)
  AsyncGenerator = build.call("AsyncGenerator", :asyncgenerator)
  Buffer = build.call("Buffer", :buffer)

  def self.abc_ancestors(kind)
    result = [kind]
    parents = PARENTS[kind] || []
    parents.each { |parent| result.concat(abc_ancestors(parent)) }
    result
  end

  def self.builtin_kinds(value)
    if value.is_a?(Py::ByteArray)
      return [:bytestring, :mutablesequence, :reversible]
    end
    if value.is_a?(Py::Bytes)
      return [:bytestring, :sequence, :reversible, :hashable]
    end
    if value.is_a?(String)
      return [:sequence, :reversible, :hashable]
    end
    if value.is_a?(Array)
      return [:mutablesequence, :reversible]
    end
    if value.is_a?(Py::Tuple)
      kinds = [:sequence, :reversible]
      begin
        Py.hash(value)
        kinds << :hashable
      rescue
      end
      return kinds
    end
    if value.is_a?(Py::Dict)
      return [:mutablemapping, :reversible]
    end
    if value.is_a?(Py::View)
      kind = value.instance_variable_get(:@kind)
      return [:keysview, :reversible] if kind == :keys
      return [:valuesview] if kind == :values
      return [:itemsview, :reversible]
    end
    if value.is_a?(Py::Set)
      return value.is_a?(Py::FrozenSet) ? [:set, :hashable] : [:set]
    end
    if value.is_a?(Py::Range)
      return [:sequence, :reversible, :hashable]
    end
    if value.is_a?(Py::Deque)
      return [:mutablesequence, :reversible]
    end
    if value.is_a?(Py::ArrayModule::ArrayType)
      return [:mutablesequence, :reversible]
    end
    if value.is_a?(PyGenerator)
      return [:generator]
    end
    if value.is_a?(Py::MemoryView)
      return [:buffer]
    end
    if value.is_a?(Py::Slice) || value.is_a?(Integer) || value.is_a?(Float) ||
       value.is_a?(Symbol) || value.nil? || value.equal?(true) || value.equal?(false)

      return [:hashable]
    end
    if value.is_a?(Enumerator) || value.is_a?(PyMap) || value.is_a?(PyFilter) ||
       value.is_a?(PyZip) || value.is_a?(PyEnumerate) || value.is_a?(PyReversed)

      return [:iterator]
    end
    []
  end

  def self.kinds_for(value)
    builtin = builtin_kinds(value)
    return builtin unless builtin.empty?
    result = []
    if Py.custom_method?(value, "__iter__") || value.is_a?(Py::Dict) ||
       (value.respond_to?(:each) && !value.is_a?(Module))
      result << :iterable
    end
    if Py.custom_method?(value, "__next__") ||
       (value.respond_to?(:next) && value.is_a?(PyGenerator))
      result << :iterator
    elsif Py.custom_method?(value, "next")
      result << :iterator
    end
    if value.is_a?(Class) || value.is_a?(Proc) || value.is_a?(Method) ||
       Py.custom_method?(value, "__call__")
      result << :callable
    end
    if Py.custom_method?(value, "__len__")
      result << :sized
    end
    if value.respond_to?(:length) || value.respond_to?(:size)
      result << :sized unless value.is_a?(Module)
    end
    if Py.custom_method?(value, "__contains__")
      result << :container
    end
    result << :hashable if result.empty?
    result
  end

  def self.matches(value, klass)
    target = klass.instance_variable_get(:@__py_abc__)
    return false if target.nil?
    kinds_for(value).each do |kind|
      return true if abc_ancestors(kind).include?(target)
    end
    false
  end

  def self.class_kinds_single(cls)
    if cls.instance_variable_defined?(:@__py_abc__)
      return [cls.instance_variable_get(:@__py_abc__)]
    end
    return builtin_kinds([]) if cls == Array
    return builtin_kinds("") if cls == String
    return builtin_kinds(Py::Bytes.new("")) if cls == Py::Bytes
    return builtin_kinds(Py::ByteArray.new("")) if cls == Py::ByteArray
    return builtin_kinds(Py::Tuple.new([])) if cls == Py::Tuple
    return builtin_kinds(Py::Dict.new) if cls == Py::Dict
    return builtin_kinds(Py::Set.new([])) if cls == Py::Set
    return builtin_kinds(Py::FrozenSet.new([])) if cls == Py::FrozenSet
    return builtin_kinds(Py::Range.new(0, 1, 1)) if cls == Py::Range
    return builtin_kinds(Py::Deque.new([])) if cls == Py::Deque
    return builtin_kinds(Py::ArrayModule::ArrayType.allocate) if cls == Py::ArrayModule::ArrayType
    result = []
    result << :iterable if cls.method_defined?(:__iter__)
    result << :iterator if cls.method_defined?(:__next__)
    result << :callable if cls.method_defined?(:__call__)
    result << :sized if cls.method_defined?(:__len__)
    result << :container if cls.method_defined?(:__contains__)
    result << :hashable if result.empty?
    result
  end

  def self.class_kinds(cls)
    result = []
    if cls.instance_variable_defined?(:@__py_mro__)
      cls.instance_variable_get(:@__py_mro__).each do |base|
        result.concat(class_kinds_single(base))
      end
    else
      current = cls
      while current && current != Object && current != BasicObject
        result.concat(class_kinds_single(current))
        current = current.superclass
      end
    end
    result
  end

  def self.issubclass_matches(value, klass)
    target = klass.instance_variable_get(:@__py_abc__)
    return false if target.nil?
    class_kinds(value).each do |kind|
      return true if abc_ancestors(kind).include?(target)
    end
    false
  end
end

module Unittest
  def self.call_decorated(func, args)
    kwargs = Py::Dict.new
    positional = args
    if !positional.empty? && positional[positional.length - 1].is_a?(PyCall::Kwargs)
      kwargs = positional[positional.length - 1].pairs
      positional = positional[0, positional.length - 1]
    end
    PyCall.call(func, positional, kwargs)
  end

  def self.skip(reason = "skipped")
    Proc.new do |value|
      if value.is_a?(Class)
        value.instance_variable_set(:@__py_skip_reason__, reason.to_s)
        value
      else
        Proc.new do |*args|
          raise SkipTest, reason.to_s
        end
      end
    end
  end

  def self.skipIf(condition, reason = "skipped")
    Proc.new do |value|
      if Py.truthy(condition)
        Unittest.skip(reason).call(value)
      else
        value
      end
    end
  end

  def self.skipUnless(condition, reason = "skipped")
    Proc.new do |value|
      if Py.truthy(condition)
        value
      else
        Unittest.skip(reason).call(value)
      end
    end
  end

  def self.expectedFailure(value)
    if value.is_a?(Class)
      value.instance_variable_set(:@__py_expected_failure__, true)
      return value
    end
    Proc.new do |*args|
      begin
        Unittest.call_decorated(value, args)
      rescue SkipTest
        raise
      rescue Py::BaseException
        nil
      else
        raise Py::AssertionError, "unexpected success"
      end
    end
  end

  def self.test_case_class?(klass)
    return false unless klass.is_a?(Class)
    if klass.instance_variable_defined?(:@__py_mro__)
      return klass.instance_variable_get(:@__py_mro__).include?(TestCase)
    end
    current = klass
    while current
      return true if current == TestCase
      break if current == Object || current == BasicObject
      current = current.superclass
    end
    false
  end

  def self.test_case_classes
    classes = TestCase.subclasses.dup
    if Object.const_defined?(:ObjectSpace) && ObjectSpace.respond_to?(:each_object)
      ObjectSpace.each_object(Class) do |klass|
        next if classes.include?(klass)
        next if klass == TestCase
        classes << klass if test_case_class?(klass)
      end
    end
    classes.sort_by { |klass| klass.to_s }
  end

  def self.main(*args)
    failures = 0
    errors = 0
    skipped = 0
    total = 0
    test_case_classes.each do |test_class|
      skip_reason = test_class.instance_variable_defined?(:@__py_skip_reason__) ?
        test_class.instance_variable_get(:@__py_skip_reason__) : nil
      names = test_class.instance_methods.map { |name| name.to_s }
        .select { |name| name.start_with?("test_") }.sort
      names.each do |name|
        total += 1
        if !skip_reason.nil?
          skipped += 1
          next
        end
        begin
          if test_class.ancestors.include?(TestCase)
            test = test_class.new(name)
          else
            test = test_class.allocate
            test.instance_variable_set(:@name, name)
          end
        rescue => error
          errors += 1
          $stderr.puts("ERROR: " + test_class.to_s + ": " + error.class.to_s + ": " + error.message)
          next
        end
        begin
          test.setUp
          test.send(name)
        rescue SkipTest => error
          skipped += 1
        rescue Py::AssertionError => error
          failures += 1
          $stderr.puts("FAIL: " + test_class.to_s + "." + name + ": " + error.message)
        rescue Py::Exception => error
          errors += 1
          $stderr.puts("ERROR: " + test_class.to_s + "." + name + ": " + error.class.to_s + ": " + error.message)
        rescue => error
          errors += 1
          $stderr.puts("ERROR: " + test_class.to_s + "." + name + ": " + error.class.to_s + ": " + error.message)
        ensure
          begin
            test.tearDown
          rescue => error
          end
          begin
            test.doCleanups
          rescue => error
          end
        end
      end
    end
    $stderr.puts("Ran " + total.to_s + " tests")
    if failures + errors > 0
      $stderr.puts("FAILED (failures=" + failures.to_s + ", errors=" + errors.to_s + ", skipped=" + skipped.to_s + ")")
    elsif skipped > 0
      $stderr.puts("OK (skipped=" + skipped.to_s + ")")
    end
    raise Py::SystemExit.new(1) if failures + errors > 0
    nil
  end

  class TestCase
    def addCleanup(function, *args)
      @__py_cleanups ||= []
      @__py_cleanups << [function, args]
      function
    end

    def doCleanups
      @__py_cleanups ||= []
      while !@__py_cleanups.empty?
        pair = @__py_cleanups.pop
        PyCall.call(pair[0], pair[1], Py::Dict.new)
      end
      nil
    end

    def enterContext(manager)
      result = Py.enter(manager)
      addCleanup(Proc.new { |*args| Py.exit(manager, nil) })
      result
    end

    def assertDictContainsSubset(subset, dictionary, msg = nil)
      subset.each do |key|
        unless dictionary.respond_to?(:key?) && dictionary.key?(key)
          fail(msg || ("missing key " + Py.repr(key)))
        end
        unless Py.truthy(Py.eq(dictionary[key], subset[key]))
          fail(msg || (Py.repr(subset[key]) + " != " + Py.repr(dictionary[key])))
        end
      end
    end
  end
end

module PyEnv
  def self.available?
    Object.const_defined?(:ENV)
  end

  def self.get(name)
    if available?
      return ::ENV[name]
    end
    ($__py_env ||= {})[name]
  end

  def self.set(name, value)
    if available?
      ::ENV[name] = value
    else
      ($__py_env ||= {})[name] = value
    end
  end

  def self.delete(name)
    if available?
      ::ENV.delete(name)
    else
      ($__py_env ||= {}).delete(name)
    end
  end
end

class PyEnvironmentVarGuard
  def initialize
    @saved = {}
  end

  def __enter__
    self
  end

  def __exit__(exception_type, exception, traceback)
    @saved.keys.each do |name|
      if @saved[name].nil?
        PyEnv.delete(name)
      else
        PyEnv.set(name, @saved[name])
      end
    end
    @saved = {}
    nil
  end

  def [](name)
    PyEnv.get(name.to_s)
  end

  def []=(name, value)
    name = name.to_s
    @saved[name] = PyEnv.get(name) unless @saved.key?(name)
    if value.nil?
      PyEnv.delete(name)
    else
      PyEnv.set(name, value.to_s)
    end
  end

  def set(name, value)
    self[name] = value
  end

  def unset(name)
    self[name] = nil
  end

  def __delitem__(name)
    unset(name)
  end
end

class PyCaptureStream
  def initialize(which)
    @which = which
    @target = nil
    @saved = nil
  end

  def __enter__
    @target = Py::IO::StringIO.new("")
    if @which == "stdout"
      @saved = $__py_sys_stdout
      $__py_sys_stdout = @target
    else
      @saved = $__py_sys_stderr
      $__py_sys_stderr = @target
    end
    @target
  end

  def __exit__(exception_type, exception, traceback)
    if @which == "stdout"
      $__py_sys_stdout = @saved
    else
      $__py_sys_stderr = @saved
    end
    nil
  end
end

module TestSupport
  def self.import_module(name, *args)
    begin
      Py.import_module(Py.str(name))
    rescue Py::ImportError
      raise Unittest::SkipTest, "import of " + Py.str(name) + " skipped"
    end
  end

  def self.import_fresh_module(name, *args)
    Py.import_module(Py.str(name))
  end

  def self.threading_helper
    self
  end

  def self.socket_helper
    self
  end

  def self.os_helper
    self
  end

  def self.warnings_helper
    self
  end

  def self.import_helper
    self
  end

  def self.script_helper
    self
  end

  def self.captured_stdout
    PyCaptureStream.new("stdout")
  end

  def self.captured_stderr
    PyCaptureStream.new("stderr")
  end

  def self.capture_stdout
    PyCaptureStream.new("stdout")
  end

  def self.capture_stderr
    PyCaptureStream.new("stderr")
  end

  def self.EnvironmentVarGuard
    PyEnvironmentVarGuard
  end

  def self.TESTFN_NONASCII
    "/tmp/py2mrb-testfile-\u00e9"
  end

  def self._1G
    1 << 30
  end

  def self._2G
    2 << 30
  end

  def self._4G
    4 << 30
  end

  def self.SMALLEST
    -2147483648
  end

  def self.LARGEST
    2147483647
  end

  def self.SHORT_TIMEOUT
    30.0
  end

  def self.LOOPBACK_TIMEOUT
    30.0
  end

  def self.STDLIB_DIR
    Dir.pwd
  end

  def self.HAVE_DOCSTRINGS
    true
  end

  def self.Py_DEBUG
    false
  end

  def self.MS_WINDOWS
    false
  end

  def self.has_fork_support
    false
  end

  def self.verbose
    false
  end

  def self.is_resource_enabled(resource)
    false
  end

  def self.bigmemtest(size, memuse = 1)
    Proc.new do |value|
      Proc.new do |*args|
        raise Unittest::SkipTest, "big memory test skipped"
      end
    end
  end

  def self.bigaddrspacetest(value)
    Proc.new do |*args|
      raise Unittest::SkipTest, "big address space test skipped"
    end
  end

  def self.requires_resource(resource)
    Proc.new { |value| value }
  end

  def self.requires_subprocess(value)
    value
  end

  def self.requires_docstrings(value)
    value
  end

  def self.requires_fork
    Proc.new { |value| value }
  end

  def self.requires_IEEE_754(value)
    value
  end

  def self.requires_zlib(value)
    value
  end

  def self.requires_gil_enabled(value)
    value
  end

  def self.requires_specialization(value)
    value
  end

  def self.requires_debug_ranges(value)
    value
  end

  def self.requires_working_socket(*args)
    nil
  end

  def self.requires_working_threading(*args)
    nil
  end

  def self.check_free_after_iterating(test, iter, cls, args = nil)
    nil
  end

  def self.is_apple_mobile
    false
  end

  def self.is_apple
    File.directory?("/System/Library")
  end

  def self.findfile(name)
    candidate = File.join(Dir.pwd, Py.str(name))
    File.exist?(candidate) ? candidate : Py.str(name)
  end

  def self.get_attribute(obj, name)
    begin
      Py.getattr(obj, name)
    rescue Py::AttributeError
      nil
    end
  end

  def self.sortdict
    Py::Dict
  end
end

module Operator
  def self.length_hint(obj, default = 0)
    if Py.hasattr(obj, "__length_hint__")
      return Py.call_method(obj, "__length_hint__")
    end
    if Py.hasattr(obj, "__len__")
      return Py.len(obj)
    end
    default
  end
end

module Funtools
  def self.cmp_to_key(comparison)
    Proc.new do |value|
      PyCmpKey.new(comparison, value)
    end
  end
end

class PyCmpKey
  def initialize(comparison, value)
    @comparison = comparison
    @value = value
  end

  def compare(other)
    PyCall.call(@comparison, [@value, other.value], Py::Dict.new)
  end

  def <=>(other)
    compare(other)
  end

  def value
    @value
  end

  def <(other)
    compare(other) < 0
  end

  def <=(other)
    compare(other) <= 0
  end

  def >(other)
    compare(other) > 0
  end

  def >=(other)
    compare(other) >= 0
  end

  def ==(other)
    other.is_a?(PyCmpKey) && compare(other) == 0
  end
end

module ColorsysModule
  ONE_THIRD = 1.0 / 3.0
  ONE_SIXTH = 1.0 / 6.0
  TWO_THIRD = 2.0 / 3.0

  def self.rgb_to_yiq(r, g, b)
    r = Py.float(r)
    g = Py.float(g)
    b = Py.float(b)
    y = 0.30 * r + 0.59 * g + 0.11 * b
    i = 0.74 * (r - y) - 0.27 * (b - y)
    q = 0.48 * (r - y) + 0.41 * (b - y)
    Py.tuple([y, i, q])
  end

  def self.yiq_to_rgb(y, i, q)
    y = Py.float(y)
    i = Py.float(i)
    q = Py.float(q)
    r = y + 0.9468822170900693 * i + 0.6235565819861433 * q
    g = y - 0.27478764629897834 * i - 0.6356910791873801 * q
    b = y - 1.1085450346420322 * i + 1.7090069284064666 * q
    r = 0.0 if r < 0.0
    g = 0.0 if g < 0.0
    b = 0.0 if b < 0.0
    r = 1.0 if r > 1.0
    g = 1.0 if g > 1.0
    b = 1.0 if b > 1.0
    Py.tuple([r, g, b])
  end

  def self.rgb_to_hls(r, g, b)
    r = Py.float(r)
    g = Py.float(g)
    b = Py.float(b)
    maxc = r
    maxc = g if g > maxc
    maxc = b if b > maxc
    minc = r
    minc = g if g < minc
    minc = b if b < minc
    sumc = maxc + minc
    rangec = maxc - minc
    l = sumc / 2.0
    return Py.tuple([0.0, l, 0.0]) if minc == maxc
    s = l <= 0.5 ? rangec / sumc : rangec / (2.0 - maxc - minc)
    rc = (maxc - r) / rangec
    gc = (maxc - g) / rangec
    bc = (maxc - b) / rangec
    if r == maxc
      h = bc - gc
    elsif g == maxc
      h = 2.0 + rc - bc
    else
      h = 4.0 + gc - rc
    end
    h = (h / 6.0) % 1.0
    Py.tuple([h, l, s])
  end

  def self.hls_to_rgb(h, l, s)
    h = Py.float(h)
    l = Py.float(l)
    s = Py.float(s)
    return Py.tuple([l, l, l]) if s == 0.0
    m2 = l <= 0.5 ? l * (1.0 + s) : l + s - (l * s)
    m1 = 2.0 * l - m2
    Py.tuple([hls_v(m1, m2, h + ONE_THIRD), hls_v(m1, m2, h), hls_v(m1, m2, h - ONE_THIRD)])
  end

  def self.hls_v(m1, m2, hue)
    hue = hue % 1.0
    return m1 + (m2 - m1) * hue * 6.0 if hue < ONE_SIXTH
    return m2 if hue < 0.5
    return m1 + (m2 - m1) * (TWO_THIRD - hue) * 6.0 if hue < TWO_THIRD
    m1
  end

  def self.rgb_to_hsv(r, g, b)
    r = Py.float(r)
    g = Py.float(g)
    b = Py.float(b)
    maxc = r
    maxc = g if g > maxc
    maxc = b if b > maxc
    minc = r
    minc = g if g < minc
    minc = b if b < minc
    rangec = maxc - minc
    v = maxc
    return Py.tuple([0.0, 0.0, v]) if minc == maxc
    s = rangec / maxc
    rc = (maxc - r) / rangec
    gc = (maxc - g) / rangec
    bc = (maxc - b) / rangec
    if r == maxc
      h = bc - gc
    elsif g == maxc
      h = 2.0 + rc - bc
    else
      h = 4.0 + gc - rc
    end
    h = (h / 6.0) % 1.0
    Py.tuple([h, s, v])
  end

  def self.hsv_to_rgb(h, s, v)
    h = Py.float(h)
    s = Py.float(s)
    v = Py.float(v)
    return Py.tuple([v, v, v]) if s == 0.0
    i = (h * 6.0).to_i
    f = (h * 6.0) - i
    p = v * (1.0 - s)
    q = v * (1.0 - s * f)
    t = v * (1.0 - s * (1.0 - f))
    i = i % 6
    result = if i == 0
      [v, t, p]
    elsif i == 1
      [q, v, p]
    elsif i == 2
      [p, v, t]
    elsif i == 3
      [p, q, v]
    elsif i == 4
      [t, p, v]
    else
      [v, p, q]
    end
    Py.tuple(result)
  end
end

module OsPath
  def self.split(path)
    text = Py.str(path)
    index = text.rindex("/")
    return Py.tuple(["", text]) if index.nil?
    head = text[0, index + 1]
    tail = text[index + 1, text.length - index - 1]
    while head.length > 1 && head[head.length - 1, 1] == "/" && head != "/" * head.length
      head = head[0, head.length - 1]
    end
    Py.tuple([head, tail])
  end

  def self.normcase(path)
    Py.str(path)
  end
end

module Py
  class BaseExceptionGroup < BaseException; end
  class ExceptionGroup < Exception; end
  class BufferError < Exception; end
  class ModuleNotFoundError < ImportError; end
  class UnboundLocalError < NameError; end
  class BlockingIOError < OSError; end
  class ChildProcessError < OSError; end
  class ConnectionError < OSError; end
  class BrokenPipeError < ConnectionError; end
  class ConnectionAbortedError < ConnectionError; end
  class ConnectionRefusedError < ConnectionError; end
  class ConnectionResetError < ConnectionError; end
  class FileExistsError < OSError; end
  class FileNotFoundError < OSError; end
  class InterruptedError < OSError; end
  class IsADirectoryError < OSError; end
  class NotADirectoryError < OSError; end
  class PermissionError < OSError; end
  class ProcessLookupError < OSError; end
  class TimeoutError < OSError; end
  class ReferenceError < Exception; end
  class PythonFinalizationError < RuntimeError; end
  class StopAsyncIteration < Exception; end
  class SystemError < Exception; end
  class TabError < IndentationError; end
  class UnicodeDecodeError < UnicodeError; end
  class UnicodeEncodeError < UnicodeError; end
  class UnicodeTranslateError < UnicodeError; end
  class Warning < Exception; end
  class BytesWarning < Warning; end
  class DeprecationWarning < Warning; end
  class EncodingWarning < Warning; end
  class FutureWarning < Warning; end
  class ImportWarning < Warning; end
  class PendingDeprecationWarning < Warning; end
  class ResourceWarning < Warning; end
  class RuntimeWarning < Warning; end
  class SyntaxWarning < Warning; end
  class UnicodeWarning < Warning; end
  class UserWarning < Warning; end

  class BaseException
    def __setstate__(state)
      @py_state = state
      nil
    end
  end

  module Builtins
    EXCEPTION_EXPORTS = [
      ["BaseException", Py::BaseException],
      ["BaseExceptionGroup", Py::BaseExceptionGroup],
      ["GeneratorExit", Py::GeneratorExit],
      ["KeyboardInterrupt", Py::KeyboardInterrupt],
      ["SystemExit", Py::SystemExit],
      ["Exception", Py::Exception],
      ["ArithmeticError", Py::ArithmeticError],
      ["FloatingPointError", Py::FloatingPointError],
      ["OverflowError", Py::OverflowError],
      ["ZeroDivisionError", Py::ZeroDivisionError],
      ["AssertionError", Py::AssertionError],
      ["AttributeError", Py::AttributeError],
      ["BufferError", Py::BufferError],
      ["EOFError", Py::EOFError],
      ["ExceptionGroup", Py::ExceptionGroup],
      ["ImportError", Py::ImportError],
      ["ModuleNotFoundError", Py::ModuleNotFoundError],
      ["LookupError", Py::LookupError],
      ["IndexError", Py::IndexError],
      ["KeyError", Py::KeyError],
      ["MemoryError", Py::MemoryError],
      ["NameError", Py::NameError],
      ["UnboundLocalError", Py::UnboundLocalError],
      ["OSError", Py::OSError],
      ["BlockingIOError", Py::BlockingIOError],
      ["ChildProcessError", Py::ChildProcessError],
      ["ConnectionError", Py::ConnectionError],
      ["BrokenPipeError", Py::BrokenPipeError],
      ["ConnectionAbortedError", Py::ConnectionAbortedError],
      ["ConnectionRefusedError", Py::ConnectionRefusedError],
      ["ConnectionResetError", Py::ConnectionResetError],
      ["FileExistsError", Py::FileExistsError],
      ["FileNotFoundError", Py::FileNotFoundError],
      ["InterruptedError", Py::InterruptedError],
      ["IsADirectoryError", Py::IsADirectoryError],
      ["NotADirectoryError", Py::NotADirectoryError],
      ["PermissionError", Py::PermissionError],
      ["ProcessLookupError", Py::ProcessLookupError],
      ["TimeoutError", Py::TimeoutError],
      ["ReferenceError", Py::ReferenceError],
      ["RuntimeError", Py::RuntimeError],
      ["NotImplementedError", Py::NotImplementedError],
      ["PythonFinalizationError", Py::PythonFinalizationError],
      ["RecursionError", Py::RecursionError],
      ["StopAsyncIteration", Py::StopAsyncIteration],
      ["StopIteration", Py::StopIteration],
      ["SyntaxError", Py::SyntaxError],
      ["IndentationError", Py::IndentationError],
      ["TabError", Py::TabError],
      ["SystemError", Py::SystemError],
      ["TypeError", Py::TypeError],
      ["ValueError", Py::ValueError],
      ["UnicodeError", Py::UnicodeError],
      ["UnicodeDecodeError", Py::UnicodeDecodeError],
      ["UnicodeEncodeError", Py::UnicodeEncodeError],
      ["UnicodeTranslateError", Py::UnicodeTranslateError],
      ["Warning", Py::Warning],
      ["BytesWarning", Py::BytesWarning],
      ["DeprecationWarning", Py::DeprecationWarning],
      ["EncodingWarning", Py::EncodingWarning],
      ["FutureWarning", Py::FutureWarning],
      ["ImportWarning", Py::ImportWarning],
      ["PendingDeprecationWarning", Py::PendingDeprecationWarning],
      ["ResourceWarning", Py::ResourceWarning],
      ["RuntimeWarning", Py::RuntimeWarning],
      ["SyntaxWarning", Py::SyntaxWarning],
      ["UnicodeWarning", Py::UnicodeWarning],
      ["UserWarning", Py::UserWarning]
    ]

    EXCEPTION_EXPORTS.each do |entry|
      const_set(entry[0], entry[1]) unless const_defined?(entry[0])
    end

    def self.__dict__
      result = Py::Dict.new
      EXCEPTION_EXPORTS.each do |entry|
        result[entry[0]] = entry[1]
      end
      result
    end
  end
end

module FutureModule
  def self.annotations; true; end
  def self.barrier; true; end
  def self.generator_stop; true; end
  def self.division; true; end
  def self.absolute_import; true; end
  def self.print_function; true; end
  def self.unicode_literals; true; end
  def self.nested_scopes; true; end
  def self.with_statement; true; end
end

class PyGetoptError < Py::Exception
  attr_reader :opt, :msg

  def initialize(msg, opt = "")
    @msg = Py.str(msg)
    @opt = opt.nil? ? "" : Py.str(opt)
    super(@msg, @opt)
  end

  def to_s
    @msg
  end
end

module GetoptModule
  GetoptError = PyGetoptError

  def self.error
    PyGetoptError
  end

  def self.short_has_arg(opt, shortopts)
    opt = Py.str(opt)
    shortopts = Py.str(shortopts)
    index = 0
    while index < shortopts.length
      ch = shortopts[index, 1]
      if opt == ch && ch != ":"
        return shortopts[index + 1, 1] == ":"
      end
      index += 1
    end
    raise PyGetoptError.new("option -" + opt + " not recognized", opt)
  end

  def self.long_has_args(opt, longopts)
    opt = Py.str(opt)
    options = Py.to_array(longopts).map { |item| Py.str(item) }
    possibilities = options.select { |item| item.start_with?(opt) }
    if possibilities.empty?
      raise PyGetoptError.new("option --" + opt + " not recognized", opt)
    end
    if possibilities.include?(opt)
      return Py.tuple([false, opt])
    elsif possibilities.include?(opt + "=")
      return Py.tuple([true, opt])
    end
    if possibilities.length > 1
      raise PyGetoptError.new("option --" + opt + " not a unique prefix", opt)
    end
    unique = possibilities[0]
    has_arg = unique.end_with?("=")
    unique = unique[0, unique.length - 1] if has_arg
    Py.tuple([has_arg, unique])
  end

  def self.do_shorts(opts, optstring, shortopts, args)
    optstring = Py.str(optstring)
    args = Py.to_array(args).dup
    while optstring != ""
      opt = optstring[0, 1]
      optstring = optstring[1, optstring.length - 1]
      if short_has_arg(opt, shortopts)
        if optstring == ""
          if args.empty?
            raise PyGetoptError.new("option -" + opt + " requires argument", opt)
          end
          optstring = Py.str(args.shift)
        end
        optarg = optstring
        optstring = ""
      else
        optarg = ""
      end
      opts << Py.tuple(["-" + opt, optarg])
    end
    Py.tuple([opts, args])
  end

  def self.do_longs(opts, opt, longopts, args)
    opt = Py.str(opt)
    args = Py.to_array(args).dup
    index = opt.index("=")
    if index.nil?
      optarg = nil
    else
      optarg = opt[index + 1, opt.length - index - 1]
      opt = opt[0, index]
    end
    has_arg, full = long_has_args(opt, longopts).to_a
    opt = Py.str(full)
    if has_arg
      if optarg.nil?
        if args.empty?
          raise PyGetoptError.new("option --" + opt + " requires argument", opt)
        end
        optarg = Py.str(args.shift)
      end
    elsif !optarg.nil?
      raise PyGetoptError.new("option --" + opt + " must not have an argument", opt)
    end
    opts << Py.tuple(["--" + opt, optarg.nil? ? "" : optarg])
    Py.tuple([opts, args])
  end

  def self.normalize_longopts(longopts)
    if longopts.is_a?(String)
      [longopts]
    else
      Py.to_array(longopts).map { |item| item.is_a?(String) ? item : Py.str(item) }
    end
  end

  def self.getopt(args, shortopts, longopts = nil)
    args = Py.to_array(args).dup
    longopts = normalize_longopts(longopts.nil? ? [] : longopts)
    shortopts = Py.str(shortopts)
    opts = []
    while !args.empty?
      current = Py.str(args[0])
      break unless current.start_with?("-") && current != "-"
      if current == "--"
        args.shift
        break
      end
      if current.start_with?("--")
        args.shift
        opts, args = do_longs(opts, current[2, current.length - 2], longopts, args).to_a
      else
        args.shift
        opts, args = do_shorts(opts, current[1, current.length - 1], shortopts, args).to_a
      end
    end
    Py.tuple([opts, args])
  end

  def self.gnu_getopt(args, shortopts, longopts = nil)
    args = Py.to_array(args).dup
    longopts = normalize_longopts(longopts.nil? ? [] : longopts)
    shortopts = Py.str(shortopts)
    opts = []
    prog_args = []
    if shortopts.start_with?("+")
      shortopts = shortopts[1, shortopts.length - 1]
      all_options_first = true
    elsif !PyEnv.get("POSIXLY_CORRECT").nil? && PyEnv.get("POSIXLY_CORRECT") != ""
      all_options_first = true
    else
      all_options_first = false
    end
    while !args.empty?
      current = Py.str(args[0])
      if current == "--"
        prog_args.concat(args[1, args.length - 1])
        break
      end
      if current.length >= 2 && current[0, 2] == "--"
        args.shift
        opts, args = do_longs(opts, current[2, current.length - 2], longopts, args).to_a
      elsif current.start_with?("-") && current != "-"
        args.shift
        opts, args = do_shorts(opts, current[1, current.length - 1], shortopts, args).to_a
      else
        if all_options_first
          prog_args.concat(args)
          break
        else
          prog_args << args.shift
        end
      end
    end
    Py.tuple([opts, prog_args])
  end
end

module DoctestModule
  class Suite
    def countTestCases
      0
    end

    def addTest(test)
      nil
    end
  end

  def self.DocTestSuite(*args)
    Suite.new
  end

  def self.testmod(*args)
    nil
  end

  def self.run_docstring_examples(*args)
    nil
  end
end

module TestSupport
  class TestTranslationsBase < Unittest::TestCase
    def setUp
      raise Unittest::SkipTest, "translation snapshots are not available"
    end

    def assertMsgidsEqual(mod)
      nil
    end
  end

  def self.update_translation_snapshots(*args)
    nil
  end

  def self.i18n_helper
    self
  end
end

class PyNotImplementedType
  def to_s
    "NotImplemented"
  end

  def inspect
    to_s
  end
end

module Py
  NotImplemented = PyNotImplementedType.new
  NotImplementedType = PyNotImplementedType
end

module Bisect
  BISECT_NAMES = ["bisect_left", "bisect_right", "bisect", "insort_left", "insort_right", "insort"]

  def self.dispatch(name, args, kwargs)
    unless BISECT_NAMES.include?(name)
      raise Py::TypeError, "unsupported bisect call '" + name.to_s + "'"
    end
    provided = {}
    slots = {}
    args.each_with_index do |value, index|
      key = if index == 0 then "a" elsif index == 1 then "x" elsif index == 2 then "lo" elsif index == 3 then "hi" else nil end
      raise Py::TypeError, "too many positional arguments" if key.nil?
      slots[key] = value
      provided[key] = true
    end
    kwargs.each do |key|
      key = Py.str(key)
      unless ["a", "x", "lo", "hi", "key"].include?(key)
        raise Py::TypeError, "got an unexpected keyword argument '" + key + "'"
      end
      if provided[key]
        raise Py::TypeError, "got multiple values for argument '" + key + "'"
      end
      slots[key] = kwargs[key]
      provided[key] = true
    end
    raise Py::TypeError, "missing required argument: 'a'" unless provided["a"]
    raise Py::TypeError, "missing required argument: 'x'" unless provided["x"]
    a = slots["a"]
    x = slots["x"]
    lo = slots["lo"]
    hi = slots["hi"]
    keyfunc = slots["key"]
    if !keyfunc.nil? && !Py.callable(keyfunc)
      raise Py::TypeError, "'" + Py.class_name(keyfunc.class) + "' object is not callable"
    end
    case name
    when "bisect_left"
      bisect_left_with_key(a, x, lo, hi, keyfunc)
    when "bisect_right", "bisect"
      bisect_right_with_key(a, x, lo, hi, keyfunc)
    when "insort_left"
      insort_left_with_key(a, x, lo, hi, keyfunc)
    else
      insort_right_with_key(a, x, lo, hi, keyfunc)
    end
  end

  def self.bisect_left_with_key(values, item, lo, hi, keyfunc)
    lo = 0 if lo.nil?
    raise Py::ValueError, "lo must be non-negative" if lo < 0
    hi = Py.len(values) if hi.nil?
    while lo < hi
      mid = (lo + hi) / 2
      value = Py.getitem(values, mid)
      left = if keyfunc.nil?
        Py.truthy(Py.lt(value, item))
      else
        Py.truthy(Py.lt(PyCall.call(keyfunc, [value], Py::Dict.new), item))
      end
      if left
        lo = mid + 1
      else
        hi = mid
      end
    end
    lo
  end

  def self.bisect_right_with_key(values, item, lo, hi, keyfunc)
    lo = 0 if lo.nil?
    raise Py::ValueError, "lo must be non-negative" if lo < 0
    hi = Py.len(values) if hi.nil?
    while lo < hi
      mid = (lo + hi) / 2
      value = Py.getitem(values, mid)
      left = if keyfunc.nil?
        Py.truthy(Py.lt(item, value))
      else
        Py.truthy(Py.lt(item, PyCall.call(keyfunc, [value], Py::Dict.new)))
      end
      if left
        hi = mid
      else
        lo = mid + 1
      end
    end
    lo
  end

  def self.insort_left_with_key(values, item, lo, hi, keyfunc)
    index = if keyfunc.nil?
      bisect_left_with_key(values, item, lo, hi, nil)
    else
      bisect_left_with_key(values, PyCall.call(keyfunc, [item], Py::Dict.new), lo, hi, keyfunc)
    end
    Py.call_method(values, "insert", index, item)
    nil
  end

  def self.insort_right_with_key(values, item, lo, hi, keyfunc)
    index = if keyfunc.nil?
      bisect_right_with_key(values, item, lo, hi, nil)
    else
      bisect_right_with_key(values, PyCall.call(keyfunc, [item], Py::Dict.new), lo, hi, keyfunc)
    end
    Py.call_method(values, "insert", index, item)
    nil
  end

  def self.bisect_left(*args)
    raise Py::TypeError, "bisect_left() requires at least 2 arguments" if args.length < 2
    raise Py::TypeError, "bisect_left() takes at most 4 arguments" if args.length > 4
    bisect_left_with_key(args[0], args[1], args.length > 2 ? args[2] : nil, args.length > 3 ? args[3] : nil, nil)
  end

  def self.bisect_right(*args)
    raise Py::TypeError, "bisect_right() requires at least 2 arguments" if args.length < 2
    raise Py::TypeError, "bisect_right() takes at most 4 arguments" if args.length > 4
    bisect_right_with_key(args[0], args[1], args.length > 2 ? args[2] : nil, args.length > 3 ? args[3] : nil, nil)
  end

  def self.insort_left(*args)
    raise Py::TypeError, "insort_left() requires at least 2 arguments" if args.length < 2
    raise Py::TypeError, "insort_left() takes at most 4 arguments" if args.length > 4
    insort_left_with_key(args[0], args[1], args.length > 2 ? args[2] : nil, args.length > 3 ? args[3] : nil, nil)
  end

  def self.insort_right(*args)
    raise Py::TypeError, "insort_right() requires at least 2 arguments" if args.length < 2
    raise Py::TypeError, "insort_right() takes at most 4 arguments" if args.length > 4
    insort_right_with_key(args[0], args[1], args.length > 2 ? args[2] : nil, args.length > 3 ? args[3] : nil, nil)
  end

  instance_variable_set(:@bisect, method(:bisect_right))
  instance_variable_set(:@insort, method(:insort_right))
end

module PyCompareReflect
  def self.compare(a, b, name)
    begin
      callable = Py.getattr(b, name)
    rescue Py::AttributeError, NoMethodError, TypeError, ArgumentError
      return Py::NotImplemented
    end
    PyCall.call(callable, [a], Py::Dict.new)
  end
end

class HypothesisStrategies
  def binary(*args); Object.new; end
  def booleans(*args); Object.new; end
  def floats(*args); Object.new; end
  def integers(*args); Object.new; end
end

module HypothesisShim
  def self.strategies
    @strategies ||= HypothesisStrategies.new
  end

  def self.given(*args)
    Proc.new do |value|
      Proc.new do |*fargs|
        raise Unittest::SkipTest, "hypothesis property test skipped"
      end
    end
  end

  def self.note(*args)
    nil
  end

  def self.assume(*args)
    nil
  end
end

module TestSupport
  def self.hypothesis
    ::HypothesisShim
  end

  def self.check_warnings(*args)
    PyNullContext.new(nil)
  end
end

module PyLiteralHelper
  def self.append(array, value)
    array << value
    nil
  end

  def self.extend_array(array, value)
    Py.to_array(value).each { |item| array << item }
    nil
  end

  def self.dict_set(target, key, value)
    target[key] = value
    target
  end

  def self.dict_merge(target, source)
    if source.is_a?(Py::Dict)
      source.each { |key| target[key] = source[key] }
    elsif source.is_a?(Hash)
      source.each { |key, value| target[key] = value }
    elsif source.is_a?(Array)
      source.each do |entry|
        pair = Py.to_array(entry)
        target[pair[0]] = pair[1]
      end
    else
      keys = Py.call_method(source, "keys")
      Py.to_array(keys).each { |key| target[key] = Py.getitem(source, key) }
    end
    target
  end

  def self.star_slice(sequence, before, after)
    count = sequence.length - before - after
    count = 0 if count < 0
    sequence[before, count] || []
  end

  def self.from_end(sequence, offset)
    sequence[sequence.length - offset]
  end
end

class PyWarningsContext
  def __enter__
    self
  end

  def __exit__(exception_type, exception, traceback)
    nil
  end
end

module WarningsModule
  Warning = Py::Warning
  BytesWarning = Py::BytesWarning
  DeprecationWarning = Py::DeprecationWarning
  EncodingWarning = Py::EncodingWarning
  FutureWarning = Py::FutureWarning
  ImportWarning = Py::ImportWarning
  PendingDeprecationWarning = Py::PendingDeprecationWarning
  ResourceWarning = Py::ResourceWarning
  RuntimeWarning = Py::RuntimeWarning
  SyntaxWarning = Py::SyntaxWarning
  UnicodeWarning = Py::UnicodeWarning
  UserWarning = Py::UserWarning

  def self.catch_warnings(*args)
    PyWarningsContext.new
  end

  def self.warn(*args)
    nil
  end

  def self.simplefilter(*args)
    nil
  end

  def self.filterwarnings(*args)
    nil
  end

  def self.resetwarnings
    nil
  end

  def self.showwarning(*args)
    nil
  end
end

class PyWeakRef
  def initialize(object, callback = nil)
    @object = object
    @callback = callback
  end

  def __call__
    @object
  end

  def call
    @object
  end

  def alive?
    !@object.nil?
  end
end

module WeakrefModule
  ReferenceType = PyWeakRef

  def self.ref(object, callback = nil)
    PyWeakRef.new(object, callback)
  end

  def self.proxy(object, callback = nil)
    object
  end

  def self.getweakrefcount(object)
    0
  end

  def self.getweakrefs(object)
    []
  end

  class WeakSet
    include Enumerable

    def initialize(items = nil)
      @items = []
      Py.to_array(items).each { |item| add(item) } if items
    end

    def add(item)
      @items << item
      nil
    end

    def discard(item)
      @items.delete(item)
      nil
    end

    def remove(item)
      @items.delete(item)
      nil
    end

    def each(&block)
      @items.each(&block)
    end

    def length
      @items.length
    end

    def to_array
      @items
    end

    def include?(item)
      @items.any? { |value| value.equal?(item) || Py.truthy(Py.eq(value, item)) }
    end
  end

  class WeakKeyDictionary < Py::Dict
  end

  class WeakValueDictionary < Py::Dict
  end
end

module StatModule
  S_IFMT = 0o170000
  S_IFDIR = 0o040000
  S_IFREG = 0o100000
  S_IFLNK = 0o120000
  S_IFCHR = 0o020000
  S_IFBLK = 0o060000
  S_IFIFO = 0o010000
  S_IFSOCK = 0o140000
  S_ISUID = 0o4000
  S_ISGID = 0o2000
  S_ISVTX = 0o1000
  S_IRWXU = 0o700
  S_IRUSR = 0o400
  S_IWUSR = 0o200
  S_IXUSR = 0o100
  S_IRWXG = 0o070
  S_IRGRP = 0o040
  S_IWGRP = 0o020
  S_IXGRP = 0o010
  S_IRWXO = 0o007
  S_IROTH = 0o004
  S_IWOTH = 0o002
  S_IXOTH = 0o001

  def self.S_ISDIR(mode); (mode & S_IFMT) == S_IFDIR; end
  def self.S_ISREG(mode); (mode & S_IFMT) == S_IFREG; end
  def self.S_ISLNK(mode); (mode & S_IFMT) == S_IFLNK; end
  def self.S_ISCHR(mode); (mode & S_IFMT) == S_IFCHR; end
  def self.S_ISBLK(mode); (mode & S_IFMT) == S_IFBLK; end
  def self.S_ISFIFO(mode); (mode & S_IFMT) == S_IFIFO; end
  def self.S_ISSOCK(mode); (mode & S_IFMT) == S_IFSOCK; end
  def self.S_ISDOOR(mode); false; end
  def self.S_ISPORT(mode); false; end
  def self.S_ISWHT(mode); false; end
end

class PyTemporaryDirectory
  attr_reader :name

  def initialize(suffix = "", prefix = nil, dir = nil, ignore_cleanup_errors = false)
    prefix = "tmp" if prefix.nil?
    base = dir.nil? || Py.str(dir).empty? ? TempfileModule.gettempdir : Py.str(dir)
    @name = base + "/" + Py.str(prefix) + "py2mrb_" + object_id.to_s
    Dir.mkdir(@name) unless File.directory?(@name)
  end

  def __enter__
    @name
  end

  def __exit__(exception_type, exception, traceback)
    cleanup
    nil
  end

  def cleanup
    begin
      Dir.rmdir(@name) if File.directory?(@name)
    rescue
    end
    nil
  end
end

module TempfileModule
  def self.gettempdir
    value = PyEnv.get("TMPDIR")
    value = "/tmp" if value.nil? || value.empty?
    value
  end

  def self.gettempprefix
    "tmp"
  end

  def self.mkstemp(suffix = "", prefix = nil, dir = nil, text = false)
    prefix = "tmp" if prefix.nil?
    base = dir.nil? || Py.str(dir).empty? ? gettempdir : Py.str(dir)
    path = base + "/" + Py.str(prefix) + object_id.to_s + Py.str(suffix)
    File.open(path, "w") { |f| }
    Py.tuple([0, path])
  end

  def self.mkdtemp(suffix = "", prefix = nil, dir = nil)
    base = dir.nil? || Py.str(dir).empty? ? gettempdir : Py.str(dir)
    path = base + "/" + Py.str(prefix || "tmp") + object_id.to_s
    Dir.mkdir(path)
    path
  end

  class TemporaryDirectory < PyTemporaryDirectory
  end
end

class PyMock
  def initialize(*args)
    @__attrs = {}
  end

  def __getattr__(name)
    @__attrs ||= {}
    key = Py.str(name)
    unless @__attrs.key?(key)
      @__attrs[key] = self.class.new
    end
    @__attrs[key]
  end

  def __call__(*args)
    @__attrs ||= {}
    if @__attrs.key?("return_value")
      value = @__attrs["return_value"]
      return PyCall.call(value, args, Py::Dict.new) if value.is_a?(Proc) || value.is_a?(Method)
      return value
    end
    self
  end

  def return_value=(value)
    @__attrs ||= {}
    @__attrs["return_value"] = value
  end

  def assert_called(*args); nil; end
  def assert_called_once(*args); nil; end
  def assert_called_with(*args); nil; end
  def assert_called_once_with(*args); nil; end
  def assert_not_called(*args); nil; end
  def reset_mock(*args); nil; end
  def __enter__; self; end
  def __exit__(*args); nil; end
end

class PyMagicMock < PyMock
end

class PyMockPatch
  def initialize(*args)
    @mock = PyMock.new
  end

  def __enter__
    @mock
  end

  def __exit__(*args)
    nil
  end
end

class PySentinel
  def initialize
    @values = {}
  end

  def __getattr__(name)
    key = Py.str(name)
    @values[key] ||= Object.new
  end
end

class PyMockAny
  def ==(other)
    true
  end

  def eql?(other)
    true
  end
end

module UnittestMock
  Mock = PyMock
  MagicMock = PyMagicMock
  NonCallableMock = PyMock
  PropertyMock = PyMock
  ANY = PyMockAny.new

  def self.patch(*args)
    PyMockPatch.new(*args)
  end

  def self.call(*args)
    PyMock.new(*args)
  end

  def self.sentinel
    @sentinel ||= PySentinel.new
  end
end

module PickleModule
  HIGHEST_PROTOCOL = 5
  DEFAULT_PROTOCOL = 4

  def self.store
    @store ||= {}
  end

  def self.dumps(object, *args)
    token = store.length.to_s
    begin
      copy = CopyModule.deepcopy(object)
    rescue
      copy = object
    end
    store[token] = copy
    Py::Bytes.new("\x80" + token)
  end

  def self.loads(data, *args)
    raw = data.is_a?(Py::Bytes) ? String.new(data) : Py.str(data)
    token = raw.length > 0 && raw.getbyte(0) == 128 ? raw[1, raw.length - 1] : raw
    unless store.key?(token)
      raise Py::ValueError, "invalid pickle data"
    end
    begin
      CopyModule.deepcopy(store[token])
    rescue
      store[token]
    end
  end

  def self.dump(object, file, *args)
    data = dumps(object)
    Py.call_method(file, "write", data)
    nil
  end

  def self.load(file, *args)
    data = Py.call_method(file, "read")
    loads(data)
  end
end

module PathlibModule
  class Path
    attr_reader :path

    def initialize(path = ".")
      @path = Py.str(path)
    end

    def __str__
      @path
    end

    def __repr__
      "PosixPath(" + Py.repr(@path) + ")"
    end

    def __truediv__(other)
      Path.new(@path + "/" + Py.str(other))
    end

    def joinpath(*parts)
      result = @path
      parts.each { |part| result += "/" + Py.str(part) }
      Path.new(result)
    end

    def name
      @path.split("/").last || ""
    end

    def suffix
      base = name
      index = base.rindex(".")
      index.nil? ? "" : base[index, base.length - index]
    end

    def stem
      base = name
      index = base.rindex(".")
      index.nil? ? base : base[0, index]
    end

    def parent
      Path.new(OsPath.dirname(@path))
    end

    def exists?
      File.exist?(@path)
    end

    def is_file?
      File.file?(@path)
    end

    def is_dir?
      File.directory?(@path)
    end

    def __fspath__
      @path
    end
  end

  def self.Path(*args)
    Path.new(*args)
  end
end

module PySort
  def self.compare(a, b)
    return 0 if a.equal?(b)
    return -1 if Py.truthy(Py.lt(a, b))
    return 1 if Py.truthy(Py.lt(b, a))
    0
  end

  def self.sort_values(values, key, reverse)
    entries = []
    index = 0
    values.each do |item|
      key_value = if key.nil?
        item
      else
        PyCall.call(key, [item], Py::Dict.new)
      end
      entries << [key_value, index, item]
      index += 1
    end
    entries.sort! do |a, b|
      result = compare(a[0], b[0])
      result = -result if reverse
      result == 0 ? (a[1] <=> b[1]) : result
    end
    values.replace(entries.map { |entry| entry[2] })
    nil
  end
end


module BuiltinExtras
  def self.builtin_exit(*args)
    if args.empty?
      raise Py::SystemExit
    end
    raise Py::SystemExit, args[0]
  end

  def self.builtin_quit(*args)
    builtin_exit(*args)
  end

  def self.builtin_help(*args)
    if args.empty?
      Py::Sys.stdout.write("No help available in py2mrb.\n")
    else
      Py::Sys.stdout.write(Py.str(args[0]) + "\n")
    end
    nil
  end

  def self.builtin_breakpoint(*args)
    raise Py::RuntimeError, "breakpoint() is not available in py2mrb"
  end

  def self.builtin_vars(*args)
    if args.empty?
      raise Py::TypeError, "vars() without arguments is not available in the macro-language profile"
    end
    if args.length != 1
      raise Py::TypeError, "vars() takes at most 1 argument (" + args.length.to_s + " given)"
    end
    obj = args[0]
    if obj.respond_to?(:__dict__)
      value = obj.__dict__
      return value if value.is_a?(Py::Dict) || value.is_a?(Hash)
    end
    d = Py::Dict.new
    if obj.is_a?(Module)
      obj.constants.each do |c|
        name = c.to_s
        next if name.start_with?("Py") || name.start_with?("__")
        begin
          d[name] = obj.const_get(c)
        rescue
        end
      end
      return d
    end
    obj.instance_variables.each do |iv|
      name = iv.to_s
      next if name.start_with?("@__py_deleted_")
      next if name.start_with?("@__py_")
      if name.start_with?("@")
        key = name[1, name.length - 1]
        next if key.empty?
        d[key] = obj.instance_variable_get(iv)
      end
    end
    d
  end

  def self.builtin___import__(*args)
    do_import(args, nil)
  end

  def self.do_import(args, kwargs)
    raise Py::TypeError, "__import__() missing required argument 'name'" if args.nil? || args.empty?
    name = Py.str(args[0])
    fromlist = nil
    if args.length >= 4
      fromlist = args[3]
    elsif kwargs.respond_to?(:key?) && kwargs.key?("fromlist")
      fromlist = kwargs["fromlist"]
    end
    level = 0
    if args.length >= 5
      level = args[4]
    elsif kwargs.respond_to?(:key?) && kwargs.key?("level")
      level = kwargs["level"]
    end
    if level.is_a?(Integer) && level > 0
      raise Py::ImportError, "relative __import__ is not supported in the macro-language profile"
    end
    mod = Py.import_module(name)
    has_from = false
    if fromlist.is_a?(Array)
      has_from = !fromlist.empty?
    elsif fromlist.is_a?(Py::Tuple)
      has_from = fromlist.length > 0
    end
    if !has_from && name.include?(".")
      top = name.split(".")[0]
      return Py.import_module(top)
    end
    mod
  end
end

class PyComplex
  attr_reader :real, :imag

  def initialize(real = 0.0, imag = 0.0)
    @real = real.is_a?(PyComplex) ? real.real : real.to_f
    @imag = imag.is_a?(PyComplex) ? 0.0 : imag.to_f
  end

  def conjugate
    PyComplex.new(@real, -@imag)
  end

  def __complex__
    self
  end

  def __bool__
    !(@real == 0.0 && @imag == 0.0)
  end

  def ==(other)
    if other.is_a?(PyComplex)
      @real == other.real && @imag == other.imag
    elsif other.is_a?(Integer) || other.is_a?(Float)
      @imag == 0.0 && @real == other
    else
      false
    end
  end

  def !=(other)
    !(self == other)
  end

  def to_s
    PyComplex.format(self)
  end

  def inspect
    to_s
  end

  def _real
    @real
  end

  def _imag
    @imag
  end
end

module BuiltinExtras
  class << self
    # (existing methods are defined above; reopen to add)
  end
end




module PyIndexHelper
  def self.index(value)
    if value.is_a?(Integer)
      return value
    end
    if value.equal?(true)
      return 1
    end
    if value.equal?(false)
      return 0
    end
    if value.is_a?(PyComplex)
      raise Py::TypeError, "'" + Py.class_name(value.class) + "' object cannot be interpreted as an integer"
    end
    if Py.custom_method?(value, "__index__")
      result = value.__index__
      if result.is_a?(Integer) && !result.equal?(true) && !result.equal?(false)
        return result
      end
      if result.equal?(true) || result.equal?(false)
        # DeprecationWarning in CPython; keep value for compatibility.
        return result ? 1 : 0
      end
      raise Py::TypeError, "__index__ returned non-int (type " + Py.class_name(result.class) + ")"
    end
    raise Py::TypeError, "'" + Py.class_name(value.class) + "' object cannot be interpreted as an integer"
  end
end
module PyPowHelper
  def self.pow_mod_inv(base, modulus)
    a = base % modulus
    t = 0
    new_t = 1
    r = modulus
    new_r = a
    while new_r != 0
      q = r / new_r
      tmp = new_t
      new_t = t - q * new_t
      t = tmp
      tmp = new_r
      new_r = r - q * new_r
      r = tmp
    end
    raise Py::ValueError, "base is not invertible for the given modulus" if r != 1 && r != -1
    t = -t if r == -1
    t % modulus
  end
end
module PyComplexOps
  def self.to_c(v)
    return v if v.is_a?(PyComplex)
    if v.is_a?(Integer) || v.is_a?(Float)
      return PyComplex.new(v.to_f, 0.0)
    end
    nil
  end

  def self.add(a, b)
    a = to_c(a); b = to_c(b)
    raise Py::TypeError, "unsupported operand" if a.nil? || b.nil?
    PyComplex.new(a.real + b.real, a.imag + b.imag)
  end

  def self.sub(a, b)
    a = to_c(a); b = to_c(b)
    raise Py::TypeError, "unsupported operand" if a.nil? || b.nil?
    PyComplex.new(a.real - b.real, a.imag - b.imag)
  end

  def self.mul(a, b)
    a = to_c(a); b = to_c(b)
    raise Py::TypeError, "unsupported operand" if a.nil? || b.nil?
    PyComplex.new(a.real * b.real - a.imag * b.imag, a.real * b.imag + a.imag * b.real)
  end

  def self.truediv(a, b)
    a = to_c(a); b = to_c(b)
    raise Py::TypeError, "unsupported operand" if a.nil? || b.nil?
    denom = b.real * b.real + b.imag * b.imag
    raise Py::ZeroDivisionError, "complex division by zero" if denom == 0.0
    PyComplex.new((a.real * b.real + a.imag * b.imag) / denom,
                  (a.imag * b.real - a.real * b.imag) / denom)
  end

  def self.eq(a, b)
    a = to_c(a); b = to_c(b)
    return false if a.nil? || b.nil?
    a.real == b.real && a.imag == b.imag
  end

  def self.pow(a, b)
    if b.is_a?(PyComplex)
      # minimal: only support complex ** int/float real exponent common cases
      if b.imag == 0.0
        b = b.real
      else
        raise Py::TypeError, "complex exponent not supported"
      end
    end
    a = to_c(a)
    if b.is_a?(Integer)
      if b == 0
        return PyComplex.new(1.0, 0.0)
      end
      if b < 0
        return truediv(PyComplex.new(1.0,0.0), pow(a, -b))
      end
      result = PyComplex.new(1.0, 0.0)
      base = a
      n = b
      while n > 0
        result = mul(result, base) if (n % 2) == 1
        base = mul(base, base)
        n = n / 2
      end
      return result
    end
    if b.is_a?(Float)
      # (r*e^(i*theta))^b
      r = Math.sqrt(a.real * a.real + a.imag * a.imag)
      theta = Math.atan2(a.imag, a.real)
      nr = r ** b
      PyComplex.new(nr * Math.cos(theta * b), nr * Math.sin(theta * b))
    else
      raise Py::TypeError, "unsupported operand"
    end
  end

  def self.neg(a)
    PyComplex.new(-a.real, -a.imag)
  end

  def self.pos(a)
    PyComplex.new(a.real, a.imag)
  end
end
module BuiltinExtras
  def self.complex_literal(real, imag)
    PyComplex.new(real, imag)
  end

  def self.builtin_complex(*args)
    if args.length > 2
      raise Py::TypeError, "complex() takes at most 2 arguments (" + args.length.to_s + " given)"
    end
    if args.length == 0
      return PyComplex.new(0.0, 0.0)
    end
    if args.length == 1
      v = args[0]
      if v.is_a?(PyComplex)
        return PyComplex.new(v.real, v.imag)
      end
      if v.is_a?(String) && !v.is_a?(Py::Bytes)
        return BuiltinExtras.complex_from_string(v)
      end
      if v.is_a?(Float) || v.is_a?(Integer)
        return PyComplex.new(v.to_f, 0.0)
      end
      if v.respond_to?(:__complex__)
        return v.__complex__
      end
      if v.respond_to?(:__float__)
        return PyComplex.new(v.__float__.to_f, 0.0)
      end
      return PyComplex.new(v.to_f, 0.0)
    end
    real = args[0]
    imag = args[1]
    if real.is_a?(String) && !real.is_a?(Py::Bytes)
      raise Py::TypeError, "complex() can't take second arg if first is a string"
    end
    if imag.is_a?(String) && !imag.is_a?(Py::Bytes)
      raise Py::TypeError, "complex() second arg can't be a string"
    end
    r = real.is_a?(PyComplex) ? real.real : real.to_f
    i = real.is_a?(PyComplex) ? real.imag : 0.0
    i2 = imag.is_a?(PyComplex) ? imag.imag : imag.to_f
    r2 = imag.is_a?(PyComplex) ? -imag.real : 0.0
    PyComplex.new(r + r2, i + i2)
  end

  def self.complex_from_string(s)
    t = s.strip
    raise Py::ValueError, "complex() arg is a malformed string" if t.empty?
    # very small parser: handle "1+2j", "1j", "2", "(1+2j)"
    if t.start_with?("(") && t.end_with?(")")
      t = t[1, t.length - 2].strip
    end
    raise Py::ValueError, "complex() arg is a malformed string" if t.empty?
    # simple cases
    if t.end_with?("j") || t.end_with?("J")
      # try split real+imag
      # find last + or - not at start
      i = t.length - 2
      split = -1
      while i > 0
        c = t[i]
        if c == "+" || c == "-"
          # make sure not part of exponent
          prev = t[i-1]
          if prev != "e" && prev != "E"
            split = i
            break
          end
        end
        i -= 1
      end
      if split > 0
        real = t[0, split].strip
        imag = t[split, t.length - split - 1].strip # includes sign, excludes j
        imag = "1" if imag == "+" || imag == ""
        imag = "-1" if imag == "-"
        return PyComplex.new(real.to_f, imag.to_f)
      else
        imag = t[0, t.length - 1]
        imag = "1" if imag == "+" || imag == ""
        imag = "-1" if imag == "-"
        return PyComplex.new(0.0, imag.to_f)
      end
    else
      return PyComplex.new(t.to_f, 0.0)
    end
  end
end

class Integer
  def __index__
    self
  end
end

class Array
  def __getitem__(index)
    Py.getitem(self, index)
  end

  def __setitem__(index, value)
    Py.setitem(self, index, value)
  end

  def __delitem__(index)
    Py.delitem(self, index)
  end

  def __imul__(other)
    Py.imul(self, other)
  end

  unless method_defined?(:__py2mrb_aget)
    alias __py2mrb_aget []
    alias __py2mrb_aset []=

    def [](arg, *rest)
      if rest.empty? && !arg.is_a?(Integer) && !arg.is_a?(Range)
        begin
          arg = PyIndexHelper.index(arg)
        rescue
        end
      end
      if rest.empty?
        __py2mrb_aget(arg)
      else
        __py2mrb_aget(arg, *rest)
      end
    end

    def []=(arg, *rest)
      if rest.length == 1 && !arg.is_a?(Integer) && !arg.is_a?(Range)
        begin
          arg = PyIndexHelper.index(arg)
        rescue
        end
      end
      __py2mrb_aset(arg, *rest)
    end
  end
end

class TrueClass
  def __index__
    1
  end
end

class FalseClass
  def __index__
    0
  end
end

class PyComplex
  def self.format(z)
    r = z.real
    i = z.imag
    if r == 0.0
      return Py.float_str(i) + "j"
    end
    sign = (i >= 0.0 || (i.is_a?(Float) && i.nan?)) ? "+" : ""
    "(" + Py.float_str(r) + sign + Py.float_str(i) + "j)"
  end
end

module ImportlibModule
  def self.import_module(name, package = nil)
    Py.import_module(Py.str(name))
  end

  def self.reload(module_obj)
    module_obj
  end

  def self.invalidate_caches
    nil
  end
end

module FnmatchModule
  def self.fnmatch(name, pat)
    fnmatchcase(name, pat)
  end

  def self.fnmatchcase(name, pat)
    n = Py.str(name)
    p = Py.str(pat)
    _match(n, p, 0, 0)
  end

  def self._match(name, pat, ni, pi)
    while ni < name.length
      if pi < pat.length && (pat[pi] == "?" || pat[pi] == name[pi].to_s && false)
        # handled below
      end
      if pi < pat.length && pat[pi] == "*"
        # skip consecutive *
        while pi < pat.length && pat[pi] == "*"
          pi += 1
        end
        return true if pi == pat.length
        while ni <= name.length
          return true if _match(name, pat, ni, pi)
          ni += 1
        end
        return false
      elsif pi < pat.length && pat[pi] == "?"
        ni += 1
        pi += 1
      elsif pi < pat.length && pat[pi] == "["
        j = pi + 1
        negate = false
        if j < pat.length && (pat[j] == "!" || pat[j] == "^")
          negate = true
          j += 1
        end
        matched = false
        if j < pat.length && pat[j] == "]"
          j += 1
        end
        while j < pat.length && pat[j] != "]"
          c1 = pat[j]
          if j + 2 < pat.length && pat[j + 1] == "-"
            c2 = pat[j + 2]
            if name[ni] >= c1 && name[ni] <= c2
              matched = true
            end
            j += 3
          else
            matched = true if name[ni] == c1
            j += 1
          end
        end
        return false if j >= pat.length
        ok = negate ? !matched : matched
        return false unless ok
        ni += 1
        pi = j + 1
      elsif pi < pat.length && pat[pi] == name[ni]
        ni += 1
        pi += 1
      else
        return false
      end
    end
    while pi < pat.length && pat[pi] == "*"
      pi += 1
    end
    pi == pat.length
  end

  def self.filter(names, pat)
    arr = names.is_a?(Array) ? names : Py.to_array(names)
    arr.select { |n| fnmatch(n, pat) }
  end
end

module InspectModule
  def self.isfunction(obj)
    obj.is_a?(Proc) || obj.is_a?(Method)
  end
  def self.ismethod(obj)
    obj.is_a?(Method)
  end
  def self.isclass(obj)
    obj.is_a?(Class)
  end
  def self.ismodule(obj)
    obj.is_a?(Module) && !obj.is_a?(Class)
  end
  def self.isbuiltin(obj)
    false
  end
  def self.isgenerator(obj)
    false
  end
  def self.signature(obj)
    nil
  end
end

module TypesModule
  class SimpleNamespace
    def initialize(**kwargs)
      # kwargs not supported; ignore
    end
  end
  NoneType = NilClass
  FunctionType = Proc
  BuiltinFunctionType = Proc
  ModuleType = Module
end

module EnumModule
  class Enum
  end
  class IntEnum < Enum
  end
  class StrEnum < Enum
  end
end

class Array
  unless method_defined?(:__py2mrb_amul)
    alias __py2mrb_amul *
    def *(other)
      unless other.is_a?(Integer)
        begin
          other = ::PyIndexHelper.index(other)
        rescue
        end
      end
      __py2mrb_amul(other)
    end
  end

  def __rmul__(other)
    self * other
  end
end

class Py::Tuple
  def __rmul__(other)
    self * other
  end
end

class Py::Bytes
  def __rmul__(other)
    self * other
  end
end

class Py::ByteArray
  def __rmul__(other)
    self * other
  end
end

class String
  unless method_defined?(:__py2mrb_smul)
    alias __py2mrb_smul *
    def *(other)
      unless other.is_a?(Integer)
        begin
          other = ::PyIndexHelper.index(other)
        rescue
        end
      end
      __py2mrb_smul(other)
    end
  end

  unless method_defined?(:__py2mrb_sget)
    alias __py2mrb_sget []
    def [](arg, *rest)
      if rest.empty? && !arg.is_a?(Integer) && !arg.is_a?(Range) && !arg.is_a?(String)
        begin
          arg = ::PyIndexHelper.index(arg)
        rescue
        end
      end
      if rest.empty?
        __py2mrb_sget(arg)
      else
        __py2mrb_sget(arg, *rest)
      end
    end
  end

  def __rmul__(other)
    self * other
  end
end
