// Package compiler lowers the grove Python AST to mruby 4.1.1 bytecode.
package compiler

import (
	"context"
	"fmt"
	"math"
	"math/big"
	"path/filepath"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/ludo-technologies/grove/python/ast"
	"github.com/ludo-technologies/grove/python/token"
	"github.com/onohiroki/go-mrbc/bytecode"
)

// Options controls compilation.
type Options struct {
	DebugInfo  bool
	LoadModule LoadModule
	Runtime    []byte
}

// Error is a located compile error.
type Error struct {
	File   string
	Line   int
	Column int
	Msg    string
}

func (e *Error) Error() string {
	if e.Line <= 0 {
		return fmt.Sprintf("%s: %s", e.File, e.Msg)
	}
	return fmt.Sprintf("%s:%d:%d: %s", e.File, e.Line, e.Column, e.Msg)
}

type funcSig struct {
	params   []*ast.Arg
	defaults []ast.Expr
	simple   bool
}

type programInfo struct {
	Name       string
	Prefix     string
	IsPackage  bool
	globals    map[string]bool
	funcs      map[string]bool
	classes    map[string]bool
	sigs       map[string]*funcSig
	classNames map[string]int
}

type Compiler struct {
	file    string
	src     []byte
	opts    Options
	info    *programInfo
	modules map[string]*programInfo
	units   []*moduleUnit
	loading map[string]bool
	err     error
}

// Compile compiles a parsed Python module into a top-level irep.
func Compile(ctx context.Context, mod *ast.Module, file string, src []byte, opts Options) (*bytecode.Irep, error) {
	return compileProgram(ctx, mod, file, src, opts, "")
}

// CompileModule compiles a parsed Python module into a top-level irep that
// executes as the importable precompiled module name. When it runs, it
// registers itself with PyHostBridge so separately compiled programs can
// import it at run time.
func CompileModule(ctx context.Context, mod *ast.Module, name, file string, src []byte, opts Options) (*bytecode.Irep, error) {
	if !ValidModuleName(name) {
		return nil, fmt.Errorf("compiler: invalid module name %q", name)
	}
	return compileProgram(ctx, mod, file, src, opts, name)
}

func compileProgram(ctx context.Context, mod *ast.Module, file string, src []byte, opts Options, moduleName string) (*bytecode.Irep, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if mod == nil {
		return nil, fmt.Errorf("compiler: nil module")
	}
	c := &Compiler{file: file, src: src, opts: opts, modules: make(map[string]*programInfo)}
	if moduleName != "" {
		c.info = collectProgramInfo(mod, moduleName, modulePrefix(moduleName))
		for _, name := range collectModuleGlobalNames(mod) {
			c.info.globals[name] = true
		}
	} else {
		c.info = collectProgramInfo(mod, "__main__", "")
		c.info.globals["__file__"] = true
	}
	if err := c.loadProject(mod); err != nil {
		return nil, err
	}
	top := c.newScope(nil, scopeTop)
	top.info = c.info
	if len(opts.Runtime) > 0 {
		runtimeIrep, err := bytecode.ReadBinary(opts.Runtime)
		if err != nil {
			return nil, fmt.Errorf("compiler: invalid runtime bytecode: %w", err)
		}
		runtimeIndex := top.irep.AddChild(runtimeIrep)
		runtimeBase := top.alloc(1)
		top.emit(bytecode.OpGETCONST, uint32(runtimeBase), top.sym("Object"))
		top.emit(bytecode.OpEXEC, uint32(runtimeBase), uint32(runtimeIndex))
	}
	beginLabel := top.asm.newLabel()
	rescueEnd := top.asm.newLabel()
	rescueTarget := top.asm.newLabel()
	afterLabel := top.asm.newLabel()
	top.emit(bytecode.OpNOP)
	top.asm.bind(beginLabel)
	top.asm.addCatch(bytecode.CatchRescue, beginLabel, rescueEnd, rescueTarget)

	for _, unit := range c.units {
		savedFile := c.file
		c.file = unit.path
		top.info = unit.info
		top.aliases = make(map[string]string)
		moduleName := top.alloc(1)
		c.compileStringLiteral(top, moduleName, unit.name)
		top.emit(bytecode.OpSETGV, uint32(moduleName), top.sym(top.globalName("__name__")))
		for _, stmt := range unit.mod.Body {
			c.compileStmt(top, stmt)
		}
		c.file = savedFile
		if c.err != nil {
			return nil, c.err
		}
	}

	top.info = c.info
	top.aliases = make(map[string]string)
	if moduleName != "" {
		c.compileModuleTop(top, mod, moduleName)
	} else {
		nameReg := top.alloc(1)
		c.compileStringLiteral(top, nameReg, "__main__")
		top.emit(bytecode.OpSETGV, uint32(nameReg), top.sym(top.globalName("__name__")))
		filePath := file
		if absolute, err := filepath.Abs(file); err == nil {
			filePath = absolute
		}
		fileReg := top.alloc(1)
		c.compileStringLiteral(top, fileReg, filePath)
		top.emit(bytecode.OpSETGV, uint32(fileReg), top.sym(top.globalName("__file__")))
		programName := file
		if programName == "" {
			programName = "<string>"
		}
		fileNameReg := top.alloc(1)
		c.compileStringLiteral(top, fileNameReg, programName)
		discard := top.alloc(1)
		c.emitPyCall(top, "set_program_name", []int{fileNameReg}, discard)
		for _, stmt := range mod.Body {
			c.compileStmt(top, stmt)
		}
	}
	if c.err != nil {
		return nil, c.err
	}
	top.asm.bind(rescueEnd)
	top.asm.jmp(afterLabel)
	top.asm.bind(rescueTarget)
	uncaught := top.alloc(1)
	top.emit(bytecode.OpEXCEPT, uint32(uncaught))
	printOut := top.alloc(1)
	c.emitModuleCall(top, "PyCall", "print_uncaught", []int{uncaught}, printOut)
	top.emit(bytecode.OpRAISEIF, uint32(uncaught))
	top.asm.bind(afterLabel)
	dst := top.alloc(1)
	top.emit(bytecode.OpLOADNIL, uint32(dst))
	top.emit(bytecode.OpRETURN, uint32(dst))
	top.emit(bytecode.OpSTOP)
	if err := top.finish(); err != nil {
		return nil, c.errorAt(token.Position{}, "%v", err)
	}
	return top.irep, nil
}

func (c *Compiler) errorAt(pos token.Position, format string, args ...any) error {
	if c.err != nil {
		return c.err
	}
	line, col := pos.Line, pos.Col+1
	if line <= 0 {
		line, col = 1, 1
	}
	c.err = &Error{File: c.file, Line: line, Column: col, Msg: fmt.Sprintf(format, args...)}
	return c.err
}

func (c *Compiler) fail(pos token.Position, format string, args ...any) {
	if c.err == nil {
		c.errorAt(pos, format, args...)
	}
}

func (c *Compiler) failNode(n ast.Node, format string, args ...any) {
	if n == nil {
		c.fail(token.Position{}, format, args...)
		return
	}
	c.fail(n.Pos(), format, args...)
}

func (p *programInfo) globalName(name string) string {
	if p.Prefix != "" {
		return "$py_" + p.Prefix + name
	}
	return "$py_" + name
}

func (p *programInfo) funcName(name string) string {
	if p.Prefix != "" {
		return p.Prefix + rubyName(name)
	}
	return rubyName(name)
}

func reservedRubyClassName(name string) bool {
	switch name {
	case "ARGV", "Addrinfo", "ArgumentError", "Array", "BasicObject", "BasicSocket",
		"Binding", "Class", "Comparable", "Complex", "Data", "Dir", "EOFError",
		"Enumerable", "Enumerator", "Errno", "Exception", "FalseClass", "Fiber",
		"FiberError", "File", "FileTest", "Fixnum", "Float", "FloatDomainError",
		"FrozenError", "GC", "Hash", "IO", "IOError", "IPSocket", "IndexError",
		"Integer", "Kernel", "KeyError", "LocalJumpError", "Math", "Method",
		"Module", "NameError", "NilClass", "NoMatchingPatternError", "NoMemoryError",
		"NoMethodError", "NotImplementedError", "Numeric", "Object", "ObjectSpace",
		"Proc", "Random", "Range", "RangeError", "Rational", "RegexpError",
		"RuntimeError", "STDERR", "STDIN", "STDOUT", "ScriptError", "Set", "Socket",
		"SocketError", "StandardError", "StopIteration", "String", "Struct", "Symbol",
		"SyntaxError", "SystemCallError", "SystemStackError", "TCPServer", "TCPSocket",
		"Time", "TrueClass", "TypeError", "UDPSocket", "UNIXServer", "UNIXSocket",
		"UnboundMethod", "UncaughtThrowError", "ZeroDivisionError":
		return true
	}
	return false
}

func (p *programInfo) allocClassName(name string) string {
	if p.classNames == nil {
		p.classNames = make(map[string]int)
	}
	p.classNames[name]++
	n := p.classNames[name]
	base := name
	if p.Prefix != "" {
		base = p.Prefix + name
	} else if reservedRubyClassName(name) {
		base = "PyUserClass_" + name
	}
	if n == 1 {
		return base
	}
	return fmt.Sprintf("%s__%d", base, n)
}

func (p *programInfo) className(name string) string {
	base := name
	if p.Prefix != "" {
		base = p.Prefix + name
	} else if reservedRubyClassName(name) {
		base = "PyUserClass_" + name
	}
	if p.classNames == nil {
		return base
	}
	n := p.classNames[name]
	if n <= 1 {
		return base
	}
	return fmt.Sprintf("%s__%d", base, n)
}

func collectProgramInfo(mod *ast.Module, name, prefix string) *programInfo {
	info := &programInfo{
		Name:    name,
		Prefix:  prefix,
		globals: make(map[string]bool),
		funcs:   make(map[string]bool),
		classes: make(map[string]bool),
		sigs:    make(map[string]*funcSig),
	}
	info.globals["__name__"] = true
	for _, stmt := range mod.Body {
		collectGlobalStmt(info, stmt)
	}
	return info
}

func collectGlobalStmt(info *programInfo, stmt ast.Stmt) {
	var addTarget func(ast.Expr)
	addTarget = func(e ast.Expr) {
		switch t := e.(type) {
		case *ast.Name:
			info.globals[t.Id] = true
		case *ast.Tuple:
			for _, elt := range t.Elts {
				addTarget(elt)
			}
		case *ast.List:
			for _, elt := range t.Elts {
				addTarget(elt)
			}
		case *ast.Starred:
			addTarget(t.Value)
		}
	}
	switch s := stmt.(type) {
	case *ast.Assign:
		for _, t := range s.Targets {
			addTarget(t)
		}
	case *ast.AnnAssign:
		addTarget(s.Target)
	case *ast.AugAssign:
		addTarget(s.Target)
	case *ast.For:
		addTarget(s.Target)
	case *ast.With:
		for _, item := range s.Items {
			if item.OptionalVars != nil {
				addTarget(item.OptionalVars)
			}
		}
	case *ast.FunctionDef:
		info.globals[s.Name] = true
		info.funcs[s.Name] = true
		info.sigs[s.Name] = signatureOf(s)
	case *ast.ClassDef:
		info.globals[s.Name] = true
		info.classes[s.Name] = true
	case *ast.Import:
		for _, a := range s.Names {
			name := a.Name
			if a.AsName != "" {
				name = a.AsName
			} else if i := strings.IndexByte(name, '.'); i >= 0 {
				name = name[:i]
			}
			info.globals[name] = true
		}
	case *ast.ImportFrom:
		for _, a := range s.Names {
			if a.Name == "*" {
				continue
			}
			name := a.Name
			if a.AsName != "" {
				name = a.AsName
			}
			info.globals[name] = true
		}
	case *ast.Try:
		for _, h := range s.Handlers {
			if h.Name != "" {
				info.globals[h.Name] = true
			}
		}
	}
}

var unavailableNames = map[string]bool{
	"eval": true, "exec": true, "compile": true, "globals": true,
	"locals": true, "vars": true, "__import__": true, "breakpoint": true,
	"complex": true,
	"help":    true, "exit": true, "quit": true,
}

var exceptionNames = map[string]bool{
	"BaseException": true, "BaseExceptionGroup": true, "GeneratorExit": true, "KeyboardInterrupt": true, "SystemExit": true,
	"Exception": true, "ExceptionGroup": true, "ArithmeticError": true, "FloatingPointError": true, "OverflowError": true,
	"ZeroDivisionError": true, "AssertionError": true, "AttributeError": true, "BufferError": true, "EOFError": true,
	"ImportError": true, "ModuleNotFoundError": true, "LookupError": true, "IndexError": true, "KeyError": true,
	"MemoryError": true, "NameError": true, "UnboundLocalError": true, "OSError": true, "BlockingIOError": true,
	"ChildProcessError": true, "ConnectionError": true, "BrokenPipeError": true, "ConnectionAbortedError": true, "ConnectionRefusedError": true,
	"ConnectionResetError": true, "FileExistsError": true, "FileNotFoundError": true, "InterruptedError": true, "IsADirectoryError": true,
	"NotADirectoryError": true, "PermissionError": true, "ProcessLookupError": true, "TimeoutError": true, "ReferenceError": true,
	"RuntimeError": true, "NotImplementedError": true, "PythonFinalizationError": true, "RecursionError": true, "StopAsyncIteration": true,
	"StopIteration": true, "SyntaxError": true, "IndentationError": true, "TabError": true, "SystemError": true,
	"TypeError": true, "ValueError": true, "UnicodeError": true, "UnicodeDecodeError": true, "UnicodeEncodeError": true,
	"UnicodeTranslateError": true, "Warning": true, "BytesWarning": true, "DeprecationWarning": true, "EncodingWarning": true,
	"FutureWarning": true, "ImportWarning": true, "PendingDeprecationWarning": true, "ResourceWarning": true, "RuntimeWarning": true,
	"SyntaxWarning": true, "UnicodeWarning": true, "UserWarning": true,
}

var builtins = map[string]bool{
	"abs": true, "all": true, "any": true, "bin": true, "bool": true,
	"callable": true, "chr": true, "dict": true, "dir": true, "divmod": true,
	"enumerate": true, "filter": true, "float": true, "format": true,
	"bytes": true, "bytearray": true, "frozenset": true, "memoryview": true,
	"Ellipsis": true, "NotImplemented": true, "property": true,
	"delattr": true, "getattr": true, "hasattr": true, "hash": true, "hex": true, "id": true,
	"input": true, "int": true, "isinstance": true, "issubclass": true,
	"iter": true, "len": true, "list": true, "map": true, "max": true,
	"min": true, "next": true, "object": true, "oct": true, "open": true,
	"ord": true, "pow": true, "print": true, "range": true, "repr": true,
	"reversed": true, "round": true, "set": true, "setattr": true, "slice": true,
	"sorted": true, "str": true, "sum": true, "tuple": true, "type": true,
	"zip":           true,
	"super":         true,
	"BaseException": true, "BaseExceptionGroup": true, "GeneratorExit": true, "KeyboardInterrupt": true, "SystemExit": true,
	"Exception": true, "ExceptionGroup": true, "ArithmeticError": true, "FloatingPointError": true, "OverflowError": true,
	"ZeroDivisionError": true, "AssertionError": true, "AttributeError": true, "BufferError": true, "EOFError": true,
	"ImportError": true, "ModuleNotFoundError": true, "LookupError": true, "IndexError": true, "KeyError": true,
	"MemoryError": true, "NameError": true, "UnboundLocalError": true, "OSError": true, "BlockingIOError": true,
	"ChildProcessError": true, "ConnectionError": true, "BrokenPipeError": true, "ConnectionAbortedError": true, "ConnectionRefusedError": true,
	"ConnectionResetError": true, "FileExistsError": true, "FileNotFoundError": true, "InterruptedError": true, "IsADirectoryError": true,
	"NotADirectoryError": true, "PermissionError": true, "ProcessLookupError": true, "TimeoutError": true, "ReferenceError": true,
	"RuntimeError": true, "NotImplementedError": true, "PythonFinalizationError": true, "RecursionError": true, "StopAsyncIteration": true,
	"StopIteration": true, "SyntaxError": true, "IndentationError": true, "TabError": true, "SystemError": true,
	"TypeError": true, "ValueError": true, "UnicodeError": true, "UnicodeDecodeError": true, "UnicodeEncodeError": true,
	"UnicodeTranslateError": true, "Warning": true, "BytesWarning": true, "DeprecationWarning": true, "EncodingWarning": true,
	"FutureWarning": true, "ImportWarning": true, "PendingDeprecationWarning": true, "ResourceWarning": true, "RuntimeWarning": true,
	"SyntaxWarning": true, "UnicodeWarning": true, "UserWarning": true,
}

var rubyKeywords = map[string]bool{
	"__ENCODING__": true, "__FILE__": true, "__LINE__": true, "BEGIN": true,
	"END": true, "alias": true, "and": true, "begin": true, "break": true,
	"case": true, "class": true, "def": true, "defined?": true, "do": true,
	"else": true, "elsif": true, "end": true, "ensure": true, "false": true,
	"for": true, "if": true, "in": true, "module": true, "next": true,
	"nil": true, "not": true, "or": true, "redo": true, "rescue": true,
	"retry": true, "return": true, "self": true, "super": true, "then": true,
	"true": true, "undef": true, "unless": true, "until": true, "when": true,
	"while": true, "yield": true,
}

func rubyName(name string) string {
	switch name {
	case "__init__":
		return "initialize"
	case "__str__":
		return "to_s"
	case "__repr__":
		return "inspect"
	case "__len__":
		return "length"
	case "__hash__":
		return "hash"
	case "__getitem__":
		return "[]"
	case "__setitem__":
		return "[]="
	case "__contains__":
		return "include?"
	case "__iter__":
		return "each"
	case "__next__":
		return "next"
	case "__eq__":
		return "=="
	case "__ne__":
		return "!="
	case "__lt__":
		return "<"
	case "__le__":
		return "<="
	case "__gt__":
		return ">"
	case "__ge__":
		return ">="
	case "__add__":
		return "+"
	case "__sub__":
		return "-"
	case "__mul__":
		return "*"
	case "__truediv__":
		return "/"
	case "__floordiv__":
		return "div"
	case "__mod__":
		return "%"
	case "__pow__":
		return "**"
	case "__call__":
		return "call"
	case "__float__":
		return "to_f"
	case "__int__":
		return "to_i"
	case "__index__":
		return "to_i"
	case "throw":
		return "py_throw_method"
	}
	if rubyKeywords[name] {
		return "py_" + name
	}
	return name
}

func ivarName(name string) string { return "@" + rubyName(name) }

func (c *Compiler) loadPyModule(s *scope, dst int) {
	s.emit(bytecode.OpGETCONST, uint32(dst), s.sym("Py"))
}

// emitPyCall calls Py.<method>(args...) and writes the result to dst.
func (c *Compiler) emitPyCall(s *scope, method string, args []int, dst int) {
	c.emitModuleCall(s, "Py", method, args, dst)
}

// emitModuleCall calls Module.method(args...) and writes the result to dst.
func (c *Compiler) emitModuleCall(s *scope, module, method string, args []int, dst int) {
	base := s.alloc(1 + len(args))
	s.emit(bytecode.OpGETCONST, uint32(base), s.sym(module))
	for i, arg := range args {
		s.emitMove(base+1+i, arg)
	}
	s.emit(bytecode.OpSEND, uint32(base), s.sym(method), uint32(len(args)))
	s.emitMove(dst, base)
}

func (c *Compiler) emitTruthy(s *scope, value, dst int) {
	c.emitPyCall(s, "truthy", []int{value}, dst)
}

func (c *Compiler) loadUndefined(s *scope, dst int) {
	base := s.alloc(1)
	c.loadPyModule(s, base)
	s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("UNDEFINED"))
	s.emitMove(dst, base)
}

func (c *Compiler) emitAssertDefined(s *scope, value int, name string) {
	pair := s.alloc(2)
	c.loadUndefined(s, pair)
	s.emitMove(pair+1, value)
	s.emit(bytecode.OpEQ, uint32(pair))
	defined := s.asm.newLabel()
	s.asm.jmpIf(bytecode.OpJMPNOT, pair, defined)
	nameReg := s.alloc(1)
	c.compileStringLiteral(s, nameReg, name)
	out := s.alloc(1)
	c.emitPyCall(s, "raise_name", []int{nameReg}, out)
	s.asm.bind(defined)
}

func (c *Compiler) loadChecked(s *scope, value int, name string, dst int) {
	c.emitAssertDefined(s, value, name)
	s.emitMove(dst, value)
}

func (c *Compiler) emitRaise(s *scope, className, message string) {
	base := s.alloc(2)
	c.loadPyModule(s, base)
	s.emit(bytecode.OpGETMCNST, uint32(base), s.sym(className))
	messageReg := s.alloc(1)
	c.compileStringLiteral(s, messageReg, message)
	s.emitMove(base+1, messageReg)
	s.emit(bytecode.OpSEND, uint32(base), s.sym("new"), 1)
	out := s.alloc(1)
	c.emitPyCall(s, "raise_", []int{base}, out)
}

func (c *Compiler) emitInitReturnCheck(s *scope, value int) {
	pair := s.alloc(2)
	s.emit(bytecode.OpLOADNIL, uint32(pair))
	s.emitMove(pair+1, value)
	s.emit(bytecode.OpEQ, uint32(pair))
	ok := s.asm.newLabel()
	s.asm.jmpIf(bytecode.OpJMPIF, pair, ok)
	c.emitRaise(s, "TypeError", "__init__() should return None, not another value")
	s.asm.bind(ok)
}

func (c *Compiler) compileInteger(s *scope, dst int, value int64) {
	switch {
	case value == -1:
		s.emit(bytecode.OpLOADI__1, uint32(dst))
	case value >= 0 && value <= 7:
		s.emit(bytecode.OpLOADI_0+bytecode.Opcode(value), uint32(dst))
	case value >= 8 && value <= 255:
		s.emit(bytecode.OpLOADI8, uint32(dst), uint32(value))
	case value <= -2 && value >= -255:
		s.emit(bytecode.OpLOADINEG, uint32(dst), uint32(-value))
	case value >= math.MinInt16 && value <= math.MaxInt16:
		s.emit(bytecode.OpLOADI16, uint32(dst), uint32(uint16(int16(value))))
	case value >= math.MinInt32 && value <= math.MaxInt32:
		u := uint32(int32(value))
		s.emit(bytecode.OpLOADI32, uint32(dst), u>>16, u&0xffff)
	default:
		index := s.irep.PoolIndex(bytecode.IntEntry(value))
		s.emit(bytecode.OpLOADL, uint32(dst), uint32(index))
	}
}

func (c *Compiler) compileBigInt(s *scope, dst int, value *big.Int) {
	digits := new(big.Int).Abs(value).String()
	negative := value.Sign() < 0
	if len(digits) <= 255 {
		index := s.irep.PoolIndex(bytecode.BigIntEntry(digits, negative))
		s.emit(bytecode.OpLOADL, uint32(dst), uint32(index))
		return
	}
	text := digits
	if negative {
		text = "-" + text
	}
	index := s.irep.PoolIndex(bytecode.StringEntry(text))
	s.emit(bytecode.OpSTRING, uint32(dst), uint32(index))
	c.emitPyCall(s, "int_from_str", []int{dst}, dst)
}

func (c *Compiler) compileStringLiteral(s *scope, dst int, value string) {
	value = normalizeStringBytes(value)
	index := s.irep.PoolIndex(bytecode.StringEntry(value))
	s.emit(bytecode.OpSTRING, uint32(dst), uint32(index))
}

func normalizeStringBytes(value string) string {
	var out []byte
	for index := 0; index < len(value); {
		r, size := utf8.DecodeRuneInString(value[index:])
		if r == utf8.RuneError && size == 1 {
			out = utf8.AppendRune(out, rune(value[index]))
			index++
			continue
		}
		out = append(out, value[index:index+size]...)
		index += size
	}
	return string(out)
}

func pyBinMethod(op ast.Operator) string {
	switch op {
	case ast.Add:
		return "add"
	case ast.Sub:
		return "sub"
	case ast.Mult:
		return "mul"
	case ast.Div:
		return "div"
	case ast.FloorDiv:
		return "floordiv"
	case ast.Mod:
		return "mod"
	case ast.Pow:
		return "pow"
	case ast.LShift:
		return "lshift"
	case ast.RShift:
		return "rshift"
	case ast.BitOr:
		return "bitor"
	case ast.BitXor:
		return "bitxor"
	case ast.BitAnd:
		return "bitand"
	case ast.MatMult:
		return "matmul"
	}
	return ""
}

func pyCmpMethod(op ast.CmpOp) string {
	switch op {
	case ast.Eq:
		return "eq"
	case ast.NotEq:
		return "ne"
	case ast.Lt:
		return "lt"
	case ast.LtE:
		return "le"
	case ast.Gt:
		return "gt"
	case ast.GtE:
		return "ge"
	case ast.Is:
		return "is_"
	case ast.IsNot:
		return "is_not"
	case ast.In:
		return "contains"
	case ast.NotIn:
		return "not_contains"
	}
	return ""
}

func (c *Compiler) isBuiltin(name string) bool {
	if !builtins[name] {
		return false
	}
	return true
}

func parseIntLiteral(v any) (int64, *big.Int, bool) {
	switch n := v.(type) {
	case int64:
		return n, nil, true
	case int:
		return int64(n), nil, true
	case *big.Int:
		if n.IsInt64() {
			return n.Int64(), nil, true
		}
		return 0, n, true
	}
	return 0, nil, false
}

func formatInt(v int64) string { return strconv.FormatInt(v, 10) }
