package compiler

import (
	"math/big"

	"github.com/ludo-technologies/grove/python/ast"
	"github.com/ludo-technologies/grove/python/token"
	"github.com/onohiroki/go-mrbc/bytecode"
)

func (c *Compiler) compileExpr(s *scope, expr ast.Expr, dst int) {
	if c.err != nil || expr == nil {
		return
	}
	s.markLine(expr.Pos())
	sp0 := s.sp
	defer func() {
		s.sp = sp0
		if s.sp < s.nlocals {
			s.sp = s.nlocals
		}
	}()

	switch e := expr.(type) {
	case *ast.Constant:
		c.compileConstant(s, e, dst)
	case *ast.Name:
		c.compileName(s, e.Id, dst)
	case *ast.BinOp:
		method := pyBinMethod(e.Op)
		if method == "" {
			c.failNode(e, "unsupported operator %s", e.Op)
			return
		}
		left := s.alloc(1)
		right := s.alloc(1)
		c.compileExpr(s, e.Left, left)
		c.compileExpr(s, e.Right, right)
		c.emitPyCall(s, method, []int{left, right}, dst)
	case *ast.UnaryOp:
		value := s.alloc(1)
		c.compileExpr(s, e.Operand, value)
		switch e.Op {
		case ast.Not:
			c.emitPyCall(s, "not_", []int{value}, dst)
		case ast.UAdd:
			c.emitPyCall(s, "pos", []int{value}, dst)
		case ast.USub:
			c.emitPyCall(s, "neg", []int{value}, dst)
		case ast.Invert:
			c.emitPyCall(s, "invert", []int{value}, dst)
		default:
			c.failNode(e, "unsupported unary operator %s", e.Op)
		}
	case *ast.BoolOp:
		c.compileBoolOp(s, e, dst)
	case *ast.Compare:
		c.compileCompare(s, e, dst)
	case *ast.IfExp:
		c.compileIfExp(s, e, dst)
	case *ast.Call:
		c.compileCall(s, e, dst)
	case *ast.Attribute:
		c.compileAttribute(s, e, dst)
	case *ast.Subscript:
		c.compileSubscript(s, e, dst)
	case *ast.List:
		c.compileList(s, e.Elts, dst)
	case *ast.Tuple:
		c.compileList(s, e.Elts, dst)
		c.emitPyCall(s, "tuple", []int{dst}, dst)
	case *ast.Set:
		c.compileList(s, e.Elts, dst)
		c.emitPyCall(s, "set", []int{dst}, dst)
	case *ast.Dict:
		c.compileDict(s, e, dst)
	case *ast.JoinedStr:
		c.compileJoinedStr(s, e, dst)
	case *ast.NamedExpr:
		c.compileExpr(s, e.Value, dst)
		c.assignTarget(s, e.Target, dst, false)
	case *ast.Lambda:
		c.compileLambdaExpr(s, e, dst)
	case *ast.ListComp:
		c.compileComprehension(s, e.Elt, nil, e.Generators, "list", dst)
	case *ast.DictComp:
		c.compileComprehension(s, e.Value, e.Key, e.Generators, "dict", dst)
	case *ast.GeneratorExp:
		c.compileGeneratorExp(s, e, dst)
	case *ast.SetComp:
		c.compileComprehension(s, e.Elt, nil, e.Generators, "set", dst)
	case *ast.Yield:
		if s.yieldSlot < 0 {
			c.failNode(e, "yield outside a generator")
			return
		}
		value := s.alloc(1)
		if e.Value != nil {
			c.compileExpr(s, e.Value, value)
		} else {
			s.emit(bytecode.OpLOADNIL, uint32(value))
		}
		c.emitPyCall(s, "yield_value", []int{s.yieldSlot, value}, dst)
	case *ast.YieldFrom:
		if s.yieldSlot < 0 {
			c.failNode(e, "yield from outside a generator")
			return
		}
		value := s.alloc(1)
		c.compileExpr(s, e.Value, value)
		c.emitPyCall(s, "yield_from", []int{s.yieldSlot, value}, dst)
	case *ast.Starred:
		c.failNode(e, "starred expression is not supported here")
	default:
		c.failNode(e, "unsupported expression %T", expr)
	}
}

func (c *Compiler) compileConstant(s *scope, e *ast.Constant, dst int) {
	switch v := e.Value.(type) {
	case nil:
		s.emit(bytecode.OpLOADNIL, uint32(dst))
	case bool:
		if v {
			s.emit(bytecode.OpLOADTRUE, uint32(dst))
		} else {
			s.emit(bytecode.OpLOADFALSE, uint32(dst))
		}
	case int64:
		c.compileInteger(s, dst, v)
	case int:
		c.compileInteger(s, dst, int64(v))
	case *big.Int:
		c.compileBigInt(s, dst, v)
	case *ast.EllipsisValue, ast.EllipsisValue:
		c.loadPyModule(s, dst)
		s.emit(bytecode.OpGETMCNST, uint32(dst), s.sym("Ellipsis"))
		return
	case float64:
		index := s.irep.PoolIndex(bytecode.FloatEntry(v))
		s.emit(bytecode.OpLOADL, uint32(dst), uint32(index))
	case complex128:
		r := s.alloc(3)
		s.emit(bytecode.OpGETCONST, uint32(r), s.sym("BuiltinExtras"))
		ridx := s.irep.PoolIndex(bytecode.FloatEntry(real(v)))
		s.emit(bytecode.OpLOADL, uint32(r+1), uint32(ridx))
		iidx := s.irep.PoolIndex(bytecode.FloatEntry(imag(v)))
		s.emit(bytecode.OpLOADL, uint32(r+2), uint32(iidx))
		s.emit(bytecode.OpSEND, uint32(r), s.sym("complex_literal"), 2)
		s.emitMove(dst, r)
	case string:
		c.compileStringLiteral(s, dst, v)
	case []byte:
		index := s.irep.PoolIndex(bytecode.StringEntry(string(v)))
		s.emit(bytecode.OpSTRING, uint32(dst), uint32(index))
		c.emitPyCall(s, "bytes_literal", []int{dst}, dst)
	default:
		c.failNode(e, "unsupported literal %T", e.Value)
	}
}

func (c *Compiler) compileName(s *scope, name string, dst int) {
	if unavailableNames[name] {
		if _, ok := s.locals[name]; !ok {
			c.failNode(nil, "%s is not available in the macro-language profile", name)
			return
		}
	}
	if slot, ok := s.locals[name]; ok {
		if s.boundLocals[name] {
			s.emitMove(dst, slot)
			return
		}
		value := s.alloc(1)
		s.emitMove(value, slot)
		c.loadChecked(s, value, name, dst)
		return
	}
	if s.globalNames[name] {
		value := s.alloc(1)
		s.emit(bytecode.OpGETGV, uint32(value), s.sym(s.globalName(name)))
		c.loadChecked(s, value, name, dst)
		return
	}
	if s.info.classes[name] {
		s.emit(bytecode.OpGETCONST, uint32(dst), s.sym(s.className(name)))
		return
	}
	if slot, level, ok := s.resolveUpvarAny(name); ok {
		value := s.alloc(1)
		s.emit(bytecode.OpGETUPVAR, uint32(value), uint32(slot), uint32(level))
		c.loadChecked(s, value, name, dst)
		return
	}
	if _, ok := s.aliasTarget(name); ok {
		c.failNode(nil, "module %q cannot be used as a value", name)
		return
	}
	if exceptionNames[name] {
		c.loadPyModule(s, dst)
		s.emit(bytecode.OpGETMCNST, uint32(dst), s.sym(name))
		return
	}
	if s.kind == scopeTop || s.info.globals[name] {
		if s.kind == scopeTop && !s.info.globals[name] && c.isBuiltin(name) {
			c.compileBuiltinValue(s, name, dst)
			return
		}
		if s.kind == scopeTop && !s.info.globals[name] &&
			!s.info.funcs[name] && !s.info.classes[name] {
			label := s.alloc(1)
			c.compileStringLiteral(s, label, name)
			c.emitPyCall(s, "raise_name", []int{label}, dst)
			return
		}
		value := s.alloc(1)
		s.emit(bytecode.OpGETGV, uint32(value), s.sym(s.globalName(name)))
		c.loadChecked(s, value, name, dst)
		return
	}
	if c.isBuiltin(name) {
		c.compileBuiltinValue(s, name, dst)
		return
	}
	if s.kind == scopeClass {
		selfReg := s.alloc(1)
		s.emit(bytecode.OpLOADSELF, uint32(selfReg))
		nameReg := s.alloc(1)
		c.compileStringLiteral(s, nameReg, name)
		c.emitPyCall(s, "getattr", []int{selfReg, nameReg}, dst)
		return
	}
	if s.kind == scopeMethod && !s.info.globals[name] && !s.info.funcs[name] && !s.info.classes[name] {
		label := s.alloc(1)
		c.compileStringLiteral(s, label, name)
		c.emitPyCall(s, "raise_name", []int{label}, dst)
		return
	}
	value := s.alloc(1)
	s.emit(bytecode.OpGETGV, uint32(value), s.sym(s.globalName(name)))
	c.loadChecked(s, value, name, dst)
}

func builtinMethod(name string) string {
	switch name {
	case "print":
		return "print_"
	case "super":
		return "super_"
	case "exit":
		return "builtin_exit"
	case "quit":
		return "builtin_quit"
	case "help":
		return "builtin_help"
	case "breakpoint":
		return "builtin_breakpoint"
	case "vars":
		return "builtin_vars"
	case "__import__":
		return "builtin___import__"
	case "complex":
		return "builtin_complex"
	default:
		return name
	}
}

func (c *Compiler) compileBuiltinValue(s *scope, name string, dst int) {
	base := s.alloc(1)
	switch name {
	case "int":
		s.emit(bytecode.OpGETCONST, uint32(base), s.sym("Integer"))
		s.emitMove(dst, base)
		return
	case "float":
		s.emit(bytecode.OpGETCONST, uint32(base), s.sym("Float"))
		s.emitMove(dst, base)
		return
	case "str":
		s.emit(bytecode.OpGETCONST, uint32(base), s.sym("String"))
		s.emitMove(dst, base)
		return
	case "list":
		s.emit(bytecode.OpGETCONST, uint32(base), s.sym("Array"))
		s.emitMove(dst, base)
		return
	case "object":
		s.emit(bytecode.OpGETCONST, uint32(base), s.sym("Object"))
		s.emitMove(dst, base)
		return
	case "bytes":
		c.loadPyModule(s, base)
		s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("Bytes"))
		s.emitMove(dst, base)
		return
	case "bytearray":
		c.loadPyModule(s, base)
		s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("ByteArray"))
		s.emitMove(dst, base)
		return
	case "frozenset":
		c.loadPyModule(s, base)
		s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("FrozenSet"))
		s.emitMove(dst, base)
		return
	case "property":
		s.emit(bytecode.OpGETCONST, uint32(base), s.sym("PropertyObject"))
		s.emitMove(dst, base)
		return
	case "slice":
		c.loadPyModule(s, base)
		s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("Slice"))
		s.emitMove(dst, base)
		return
	case "Ellipsis":
		c.loadPyModule(s, base)
		s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("Ellipsis"))
		s.emitMove(dst, base)
		return
	case "NotImplemented":
		c.loadPyModule(s, base)
		s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("NotImplemented"))
		s.emitMove(dst, base)
		return
	case "memoryview":
		c.loadPyModule(s, base)
		s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("MemoryView"))
		s.emitMove(dst, base)
		return
	case "map":
		c.loadPyModule(s, base)
		s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("Map"))
		s.emitMove(dst, base)
		return
	case "filter":
		c.loadPyModule(s, base)
		s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("Filter"))
		s.emitMove(dst, base)
		return
	case "zip":
		c.loadPyModule(s, base)
		s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("Zip"))
		s.emitMove(dst, base)
		return
	case "enumerate":
		c.loadPyModule(s, base)
		s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("Enumerate"))
		s.emitMove(dst, base)
		return
	case "reversed":
		c.loadPyModule(s, base)
		s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("Reversed"))
		s.emitMove(dst, base)
		return
	case "dict", "tuple", "set", "bool":
		c.loadPyModule(s, base)
		label := name
		switch name {
		case "dict":
			label = "Dict"
		case "tuple":
			label = "Tuple"
		case "set":
			label = "Set"
		case "bool":
			label = "Bool"
		}
		s.emit(bytecode.OpGETMCNST, uint32(base), s.sym(label))
		s.emitMove(dst, base)
		return
	}
	base = s.alloc(2)
	if name == "super" {
		s.emit(bytecode.OpGETCONST, uint32(base), s.sym("PyCall"))
	} else if name == "exit" || name == "quit" || name == "help" || name == "breakpoint" || name == "vars" || name == "__import__" || name == "complex" {
		s.emit(bytecode.OpGETCONST, uint32(base), s.sym("BuiltinExtras"))
	} else {
		c.loadPyModule(s, base)
	}
	s.emit(bytecode.OpLOADSYM, uint32(base+1), s.sym(builtinMethod(name)))
	s.emit(bytecode.OpSEND, uint32(base), s.sym("method"), 1)
	s.emitMove(dst, base)
}

func (c *Compiler) compileBoolOp(s *scope, e *ast.BoolOp, dst int) {
	if len(e.Values) == 0 {
		s.emit(bytecode.OpLOADNIL, uint32(dst))
		return
	}
	end := s.asm.newLabel()
	c.compileExpr(s, e.Values[0], dst)
	for _, value := range e.Values[1:] {
		test := s.alloc(1)
		c.emitTruthy(s, dst, test)
		if e.Op == ast.And {
			s.asm.jmpIf(bytecode.OpJMPNOT, test, end)
		} else {
			s.asm.jmpIf(bytecode.OpJMPIF, test, end)
		}
		c.compileExpr(s, value, dst)
	}
	s.asm.bind(end)
}

func (c *Compiler) compileCompare(s *scope, e *ast.Compare, dst int) {
	left := s.alloc(1)
	c.compileExpr(s, e.Left, left)
	if len(e.Ops) == 0 {
		s.emitMove(dst, left)
		return
	}
	falseLabel := s.asm.newLabel()
	endLabel := s.asm.newLabel()
	var res int
	for i, op := range e.Ops {
		right := s.alloc(1)
		c.compileExpr(s, e.Comparators[i], right)
		res = s.alloc(1)
		switch op {
		case ast.In:
			c.emitPyCall(s, "contains", []int{left, right}, res)
		case ast.NotIn:
			c.emitPyCall(s, "not_contains", []int{left, right}, res)
		default:
			method := pyCmpMethod(op)
			if method == "" {
				c.failNode(e, "unsupported comparison %s", op)
				return
			}
			c.emitPyCall(s, method, []int{left, right}, res)
		}
		if i < len(e.Ops)-1 {
			truth := s.alloc(1)
			c.emitTruthy(s, res, truth)
			s.asm.jmpIf(bytecode.OpJMPNOT, truth, falseLabel)
			s.emitMove(left, right)
		} else {
			s.emitMove(dst, res)
			s.asm.jmp(endLabel)
		}
	}
	s.asm.bind(falseLabel)
	s.emitMove(dst, res)
	s.asm.bind(endLabel)
}

func (c *Compiler) compileIfExp(s *scope, e *ast.IfExp, dst int) {
	test := s.alloc(1)
	c.compileExpr(s, e.Test, test)
	elseLabel := s.asm.newLabel()
	endLabel := s.asm.newLabel()
	if isBoolExpr(e.Test) {
		s.asm.jmpIf(bytecode.OpJMPNOT, test, elseLabel)
	} else {
		truth := s.alloc(1)
		c.emitTruthy(s, test, truth)
		s.asm.jmpIf(bytecode.OpJMPNOT, truth, elseLabel)
	}
	c.compileExpr(s, e.Body, dst)
	s.asm.jmp(endLabel)
	s.asm.bind(elseLabel)
	c.compileExpr(s, e.OrElse, dst)
	s.asm.bind(endLabel)
}

func (c *Compiler) compileCall(s *scope, e *ast.Call, dst int) {
	hasKeywords := len(e.Keywords) > 0
	hasStarred := false
	for _, arg := range e.Args {
		if _, ok := arg.(*ast.Starred); ok {
			hasStarred = true
			break
		}
	}
	if hasKeywords || hasStarred {
		c.compileKeywordCall(s, e.Func, e.Args, e.Keywords, dst)
		return
	}

	switch fn := e.Func.(type) {
	case *ast.Name:
		c.compileNameCall(s, fn, e.Args, dst)
	case *ast.Attribute:
		c.compileMethodCall(s, fn, e.Args, dst)
	default:
		c.compileDynamicCall(s, e.Func, e.Args, dst)
	}
}

func signatureOf(fn *ast.FunctionDef) *funcSig {
	args := fn.Args
	if args == nil {
		return &funcSig{simple: true}
	}
	sig := &funcSig{
		params:   append(append([]*ast.Arg{}, args.PosOnlyArgs...), args.Args...),
		defaults: args.Defaults,
		simple:   args.VarArg == nil && args.KwArg == nil && len(args.KwOnlyArgs) == 0,
	}
	return sig
}

func (c *Compiler) compileUserKwCall(s *scope, name string, sig *funcSig, args []ast.Expr, keywords []*ast.Keyword, dst int) {
	if len(args) > len(sig.params) {
		c.failNode(nil, "%s() takes at most %d positional arguments", name, len(sig.params))
		return
	}
	total := len(sig.params)
	required := total - len(sig.defaults)
	values := make([]ast.Expr, total)
	filled := make([]bool, total)
	for i, arg := range args {
		values[i] = arg
		filled[i] = true
	}
	for _, kw := range keywords {
		if kw.Arg == "" {
			c.failNode(kw, "**kwargs is not implemented yet")
			return
		}
		index := -1
		for i, param := range sig.params {
			if param.Arg == kw.Arg {
				index = i
				break
			}
		}
		if index < 0 {
			c.failNode(kw, "%s() got an unexpected keyword argument %q", name, kw.Arg)
			return
		}
		if filled[index] {
			c.failNode(kw, "%s() got multiple values for argument %q", name, kw.Arg)
			return
		}
		values[index] = kw.Value
		filled[index] = true
	}
	for i := 0; i < total; i++ {
		if !filled[i] {
			if i < required {
				c.failNode(nil, "%s() missing required argument %q", name, sig.params[i].Arg)
				return
			}
			values[i] = sig.defaults[i-required]
		}
	}
	base := s.alloc(1 + total)
	for i, value := range values {
		c.compileExpr(s, value, base+1+i)
	}
	s.emit(bytecode.OpSSEND, uint32(base), s.sym(s.funcName(name)), uint32(total))
	s.emitMove(dst, base)
}

func (c *Compiler) buildArgsArray(s *scope, args []ast.Expr) int {
	arr := s.alloc(1)
	s.emit(bytecode.OpARRAY, uint32(arr), 0)
	for _, arg := range args {
		if starred, ok := arg.(*ast.Starred); ok {
			value := s.alloc(1)
			c.compileExpr(s, starred.Value, value)
			out := s.alloc(1)
			c.emitPyCall(s, "arg_extend", []int{arr, value}, out)
			continue
		}
		value := s.alloc(1)
		c.compileExpr(s, arg, value)
		out := s.alloc(1)
		c.emitPyCall(s, "arg_append", []int{arr, value}, out)
	}
	return arr
}

func (c *Compiler) compileBuiltinKwCall(s *scope, name string, args []ast.Expr, keywords []*ast.Keyword, dst int) {
	argArray := c.buildArgsArray(s, args)
	kwDict := c.buildKwargsDict(s, keywords)
	nameReg := s.alloc(1)
	c.compileStringLiteral(s, nameReg, name)
	c.emitPyCall(s, "call_builtin", []int{nameReg, argArray, kwDict}, dst)
}

func (c *Compiler) compileMethodKwCall(s *scope, fn *ast.Attribute, args []ast.Expr, keywords []*ast.Keyword, dst int) {
	receiver := s.alloc(1)
	c.compileExpr(s, fn.Value, receiver)
	argArray := c.buildArgsArray(s, args)
	kwDict := c.buildKwargsDict(s, keywords)
	nameReg := s.alloc(1)
	c.compileStringLiteral(s, nameReg, fn.Attr)
	c.emitPyCall(s, "call_method_kw", []int{receiver, nameReg, argArray, kwDict}, dst)
}

func (c *Compiler) buildKwargsDict(s *scope, keywords []*ast.Keyword) int {
	pairs := s.alloc(1)
	c.emitPyCall(s, "dict", []int{}, pairs)
	for _, kw := range keywords {
		value := s.alloc(1)
		c.compileExpr(s, kw.Value, value)
		out := s.alloc(1)
		if kw.Arg == "" {
			c.emitModuleCall(s, "PyCall", "merge_kwargs", []int{pairs, value}, out)
			continue
		}
		name := s.alloc(1)
		c.compileStringLiteral(s, name, kw.Arg)
		c.emitModuleCall(s, "PyCall", "set_kw", []int{pairs, name, value}, out)
	}
	return pairs
}

func (c *Compiler) compileKeywordCall(s *scope, fn ast.Expr, args []ast.Expr, keywords []*ast.Keyword, dst int) {
	if name, ok := fn.(*ast.Name); ok {
		_, isLocal := s.locals[name.Id]
		if !isLocal && !s.info.globals[name.Id] && name.Id == "property" {
			argArray := c.buildArgsArray(s, args)
			kwDict := c.buildKwargsDict(s, keywords)
			c.emitModuleCall(s, "PyCall", "property", []int{argArray, kwDict}, dst)
			return
		}
		if !isLocal && !s.info.globals[name.Id] && c.isBuiltin(name.Id) {
			argArray := c.buildArgsArray(s, args)
			kwDict := c.buildKwargsDict(s, keywords)
			nameReg := s.alloc(1)
			c.compileStringLiteral(s, nameReg, name.Id)
			c.emitPyCall(s, "call_builtin", []int{nameReg, argArray, kwDict}, dst)
			return
		}
	}

	callee := s.alloc(1)
	switch f := fn.(type) {
	case *ast.Name:
		_, isLocal := s.locals[f.Id]
		if !isLocal && !s.info.globals[f.Id] && s.info.funcs[f.Id] {
			selfReg := s.alloc(1)
			s.emit(bytecode.OpLOADSELF, uint32(selfReg))
			nameReg := s.alloc(1)
			c.compileStringLiteral(s, nameReg, s.funcName(f.Id))
			c.emitPyCall(s, "getmethod", []int{selfReg, nameReg}, callee)
		} else {
			c.compileExpr(s, fn, callee)
		}
	case *ast.Attribute:
		if target := c.moduleExprTarget(s, f.Value); target != nil {
			c.compileModuleAttr(s, target, f.Attr, callee)
		} else {
			receiver := s.alloc(1)
			c.compileExpr(s, f.Value, receiver)
			nameReg := s.alloc(1)
			c.compileStringLiteral(s, nameReg, f.Attr)
			c.emitPyCall(s, "getattr", []int{receiver, nameReg}, callee)
		}
	default:
		c.compileExpr(s, fn, callee)
	}

	argArray := c.buildArgsArray(s, args)
	kwDict := c.buildKwargsDict(s, keywords)
	c.emitModuleCall(s, "PyCall", "call", []int{callee, argArray, kwDict}, dst)
}

func (c *Compiler) isSuperCall(e ast.Expr) bool {
	call, ok := e.(*ast.Call)
	if !ok {
		return false
	}
	name, ok := call.Func.(*ast.Name)
	return ok && name.Id == "super" && len(call.Args) == 0 && len(call.Keywords) == 0
}

func (c *Compiler) compileSuperInit(s *scope, args []ast.Expr, dst int) {
	if s.kind != scopeMethod {
		c.failNode(nil, "super() is only available in a method")
		return
	}
	base := s.alloc(1 + len(args) + 1)
	for i, arg := range args {
		c.compileExpr(s, arg, base+1+i)
	}
	s.emit(bytecode.OpLOADNIL, uint32(base+1+len(args)))
	s.emit(bytecode.OpSUPER, uint32(base), uint32(len(args)))
	s.emitMove(dst, base)
}

func (c *Compiler) compileNameCall(s *scope, fn *ast.Name, args []ast.Expr, dst int) {
	name := fn.Id
	if _, ok := s.aliasTarget(name); ok {
		c.failNode(fn, "module %q is not callable", name)
		return
	}
	if _, isLocal := s.locals[name]; !isLocal && unavailableNames[name] {
		c.failNode(fn, "%s is not available in the macro-language profile", name)
		return
	}
	if _, isLocal := s.locals[name]; !isLocal {
		if s.info.classes[name] {
			callee := s.alloc(1)
			s.emit(bytecode.OpGETCONST, uint32(callee), s.sym(s.className(name)))
			argArray := c.buildArgsArray(s, args)
			kwDict := c.buildKwargsDict(s, nil)
			c.emitModuleCall(s, "PyCall", "call", []int{callee, argArray, kwDict}, dst)
			return
		}
		if exceptionNames[name] && !s.info.globals[name] {
			base := s.alloc(1 + len(args))
			c.loadPyModule(s, base)
			s.emit(bytecode.OpGETMCNST, uint32(base), s.sym(name))
			for i, arg := range args {
				c.compileExpr(s, arg, base+1+i)
			}
			s.emit(bytecode.OpSEND, uint32(base), s.sym("new"), uint32(len(args)))
			s.emitMove(dst, base)
			return
		}
		if s.info.funcs[name] && !s.globalNames[name] {
			base := s.alloc(1 + len(args))
			for i, arg := range args {
				c.compileExpr(s, arg, base+1+i)
			}
			s.emit(bytecode.OpSSEND, uint32(base), s.sym(s.funcName(name)), uint32(len(args)))
			s.emitMove(dst, base)
			return
		}
		if name == "property" && !s.info.globals[name] {
			base := s.alloc(1 + len(args))
			s.emit(bytecode.OpGETCONST, uint32(base), s.sym("PropertyObject"))
			for i, arg := range args {
				c.compileExpr(s, arg, base+1+i)
			}
			s.emit(bytecode.OpSEND, uint32(base), s.sym("new"), uint32(len(args)))
			s.emitMove(dst, base)
			return
		}
		if !s.info.globals[name] && c.isBuiltin(name) {
			if name == "slice" {
				base := s.alloc(1 + len(args))
				c.loadPyModule(s, base)
				s.emit(bytecode.OpGETMCNST, uint32(base), s.sym("Slice"))
				for i, arg := range args {
					c.compileExpr(s, arg, base+1+i)
				}
				s.emit(bytecode.OpSEND, uint32(base), s.sym("new"), uint32(len(args)))
				s.emitMove(dst, base)
				return
			}
			if name == "super" && len(args) == 0 && s.kind == scopeMethod {
				clsScope := s.parent
				for clsScope != nil && clsScope.kind != scopeClass {
					clsScope = clsScope.parent
				}
				if clsScope != nil && clsScope.classDefName != "" {
					base := s.alloc(3)
					s.emit(bytecode.OpGETCONST, uint32(base), s.sym("PyCall"))
					s.emit(bytecode.OpGETCONST, uint32(base+1), s.sym(s.className(clsScope.classDefName)))
					s.emit(bytecode.OpLOADSELF, uint32(base+2))
					s.emit(bytecode.OpSEND, uint32(base), s.sym("super_"), 2)
					s.emitMove(dst, base)
					return
				}
			}
			base := s.alloc(1 + len(args))
			if name == "super" {
				s.emit(bytecode.OpGETCONST, uint32(base), s.sym("PyCall"))
			} else if name == "exit" || name == "quit" || name == "help" || name == "breakpoint" || name == "vars" || name == "__import__" || name == "complex" {
				s.emit(bytecode.OpGETCONST, uint32(base), s.sym("BuiltinExtras"))
			} else {
				c.loadPyModule(s, base)
			}
			for i, arg := range args {
				c.compileExpr(s, arg, base+1+i)
			}
			s.emit(bytecode.OpSEND, uint32(base), s.sym(builtinMethod(name)), uint32(len(args)))
			s.emitMove(dst, base)
			return
		}
	}
	c.compileDynamicCall(s, fn, args, dst)
}

func (c *Compiler) compileMethodCall(s *scope, fn *ast.Attribute, args []ast.Expr, dst int) {
	if target := c.moduleExprTarget(s, fn.Value); target != nil {
		c.compileModuleCall(s, target, fn.Attr, args, dst)
		return
	}
	receiver := s.alloc(1)
	c.compileExpr(s, fn.Value, receiver)
	base := s.alloc(3 + len(args))
	c.loadPyModule(s, base)
	s.emitMove(base+1, receiver)
	c.compileStringLiteral(s, base+2, fn.Attr)
	for i, arg := range args {
		c.compileExpr(s, arg, base+3+i)
	}
	s.emit(bytecode.OpSEND, uint32(base), s.sym("call_method"), uint32(2+len(args)))
	s.emitMove(dst, base)
}

func (c *Compiler) compileDynamicCall(s *scope, callee ast.Expr, args []ast.Expr, dst int) {
	fn := s.alloc(1)
	c.compileExpr(s, callee, fn)
	argc := len(args)
	callArgs := s.alloc(argc)
	for i, arg := range args {
		c.compileExpr(s, arg, callArgs+i)
	}
	arr := s.alloc(1)
	if argc == 0 {
		s.emit(bytecode.OpARRAY, uint32(arr), 0)
	} else {
		base := s.alloc(argc)
		for i := 0; i < argc; i++ {
			s.emitMove(base+i, callArgs+i)
		}
		s.emit(bytecode.OpARRAY, uint32(base), uint32(argc))
		s.emitMove(arr, base)
	}
	c.emitPyCall(s, "call", []int{fn, arr}, dst)
}

func (c *Compiler) compileAttribute(s *scope, e *ast.Attribute, dst int) {
	if target := c.moduleExprTarget(s, e.Value); target != nil {
		c.compileModuleAttr(s, target, e.Attr, dst)
		return
	}
	obj := s.alloc(1)
	c.compileExpr(s, e.Value, obj)
	nameReg := s.alloc(1)
	c.compileStringLiteral(s, nameReg, e.Attr)
	c.emitPyCall(s, "getattr", []int{obj, nameReg}, dst)
}

func (c *Compiler) compileSubscript(s *scope, e *ast.Subscript, dst int) {
	value := s.alloc(1)
	c.compileExpr(s, e.Value, value)
	if slice, ok := e.Slice.(*ast.Slice); ok {
		sl := s.alloc(1)
		c.compileSlice(s, slice, sl)
		c.emitPyCall(s, "getitem", []int{value, sl}, dst)
		return
	}
	index := s.alloc(1)
	c.compileExpr(s, e.Slice, index)
	c.emitPyCall(s, "getitem", []int{value, index}, dst)
}

func (c *Compiler) compileSlice(s *scope, e *ast.Slice, dst int) {
	lower := s.alloc(1)
	upper := s.alloc(1)
	step := s.alloc(1)
	if e.Lower != nil {
		c.compileExpr(s, e.Lower, lower)
	} else {
		s.emit(bytecode.OpLOADNIL, uint32(lower))
	}
	if e.Upper != nil {
		c.compileExpr(s, e.Upper, upper)
	} else {
		s.emit(bytecode.OpLOADNIL, uint32(upper))
	}
	if e.Step != nil {
		c.compileExpr(s, e.Step, step)
	} else {
		s.emit(bytecode.OpLOADNIL, uint32(step))
	}
	c.emitPyCall(s, "slice", []int{lower, upper, step}, dst)
}

func (c *Compiler) compileList(s *scope, elts []ast.Expr, dst int) {
	if len(elts) == 0 {
		s.emit(bytecode.OpARRAY, uint32(dst), 0)
		return
	}
	hasStarred := false
	for _, elt := range elts {
		if _, ok := elt.(*ast.Starred); ok {
			hasStarred = true
			break
		}
	}
	if hasStarred {
		result := s.alloc(1)
		s.emit(bytecode.OpARRAY, uint32(result), 0)
		for _, elt := range elts {
			if starred, ok := elt.(*ast.Starred); ok {
				value := s.alloc(1)
				c.compileExpr(s, starred.Value, value)
				out := s.alloc(1)
				c.emitModuleCall(s, "PyLiteralHelper", "extend_array", []int{result, value}, out)
			} else {
				value := s.alloc(1)
				c.compileExpr(s, elt, value)
				out := s.alloc(1)
				c.emitModuleCall(s, "PyLiteralHelper", "append", []int{result, value}, out)
			}
		}
		s.emitMove(dst, result)
		return
	}
	base := s.alloc(len(elts))
	for i, elt := range elts {
		c.compileExpr(s, elt, base+i)
	}
	s.emit(bytecode.OpARRAY, uint32(base), uint32(len(elts)))
	s.emitMove(dst, base)
}

func (c *Compiler) compileDict(s *scope, e *ast.Dict, dst int) {
	n := len(e.Keys)
	if n == 0 {
		s.emit(bytecode.OpHASH, uint32(dst), 0)
		c.emitPyCall(s, "dict", []int{dst}, dst)
		return
	}
	hasUnpack := false
	for _, key := range e.Keys {
		if key == nil {
			hasUnpack = true
			break
		}
	}
	if hasUnpack {
		result := s.alloc(1)
		s.emit(bytecode.OpHASH, uint32(result), 0)
		c.emitPyCall(s, "dict", []int{result}, result)
		for i := 0; i < n; i++ {
			if e.Keys[i] == nil {
				source := s.alloc(1)
				c.compileExpr(s, e.Values[i], source)
				out := s.alloc(1)
				c.emitModuleCall(s, "PyLiteralHelper", "dict_merge", []int{result, source}, out)
			} else {
				key := s.alloc(1)
				value := s.alloc(1)
				c.compileExpr(s, e.Keys[i], key)
				c.compileExpr(s, e.Values[i], value)
				out := s.alloc(1)
				c.emitModuleCall(s, "PyLiteralHelper", "dict_set", []int{result, key, value}, out)
			}
		}
		s.emitMove(dst, result)
		return
	}
	base := s.alloc(2 * n)
	for i := 0; i < n; i++ {
		c.compileExpr(s, e.Keys[i], base+2*i)
		c.compileExpr(s, e.Values[i], base+2*i+1)
	}
	s.emit(bytecode.OpHASH, uint32(base), uint32(n))
	c.emitPyCall(s, "dict", []int{base}, dst)
}

func (c *Compiler) compileJoinedStr(s *scope, e *ast.JoinedStr, dst int) {
	if len(e.Values) == 0 {
		c.compileStringLiteral(s, dst, "")
		return
	}
	parts := s.alloc(len(e.Values))
	for i, value := range e.Values {
		switch v := value.(type) {
		case *ast.Constant:
			if text, ok := v.Value.(string); ok {
				c.compileStringLiteral(s, parts+i, text)
			} else {
				c.compileExpr(s, v, parts+i)
			}
		case *ast.FormattedValue:
			converted := s.alloc(1)
			c.compileExpr(s, v.Value, converted)
			method := "str"
			switch v.Conversion {
			case 'r':
				method = "repr"
			case 'a':
				method = "ascii"
			}
			reg := s.alloc(1)
			c.emitPyCall(s, method, []int{converted}, reg)
			if v.FormatSpec != nil {
				spec := s.alloc(1)
				c.compileJoinedStr(s, v.FormatSpec, spec)
				fmtd := s.alloc(1)
				c.emitPyCall(s, "format_value", []int{reg, spec}, fmtd)
				s.emitMove(parts+i, fmtd)
			} else {
				s.emitMove(parts+i, reg)
			}
		default:
			c.compileExpr(s, value, parts+i)
			c.emitPyCall(s, "str", []int{parts + i}, parts+i)
		}
	}
	base := s.alloc(len(e.Values))
	for i := range e.Values {
		s.emitMove(base+i, parts+i)
	}
	s.emit(bytecode.OpARRAY, uint32(base), uint32(len(e.Values)))
	c.emitPyCall(s, "concat_all", []int{base}, dst)
}

func (c *Compiler) compileLambdaExpr(parent *scope, e *ast.Lambda, dst int) {
	child := c.compileLambda(parent, e)
	if child == nil {
		return
	}
	index := parent.irep.AddChild(child)
	base := parent.alloc(1)
	parent.emit(bytecode.OpLAMBDA, uint32(base), uint32(index))
	parent.emitMove(dst, base)
}

func (c *Compiler) compileLambda(parent *scope, e *ast.Lambda) *bytecode.Irep {
	args := e.Args
	var restParam *ast.Arg
	if args != nil {
		if args.KwArg != nil || len(args.KwOnlyArgs) > 0 {
			c.failNode(e, "lambda keyword-only and **kwargs parameters are not implemented yet")
			return nil
		}
		restParam = args.VarArg
	}
	params, defaults := functionParams(args)
	if len(defaults) > len(params) {
		c.failNode(e, "invalid lambda default argument list")
		return nil
	}
	// Evaluate defaults once at definition time (CPython semantics).
	defaultNames := make([]string, len(defaults))
	for i, defExpr := range defaults {
		r := parent.alloc(1)
		rn := r
		suffix := ""
		for {
			suffix = string('0'+byte(rn%10)) + suffix
			rn = rn / 10
			if rn == 0 {
				break
			}
		}
		name := "__ld_" + suffix
		_ = parent.defineLocal(name, r)
		c.compileExpr(parent, defExpr, r)
		defaultNames[i] = name
	}
	s := c.newScope(parent, scopeMethod)
	s.methodName = "<lambda>"
	restSlot := 1
	next := 2
	for _, param := range params {
		if err := s.defineLocal(param.Arg, next); err != nil {
			c.failNode(e, "%v", err)
			return nil
		}
		next++
	}
	if restParam != nil && restParam.Arg != "" {
		if err := s.defineLocal(restParam.Arg, next); err != nil {
			c.failNode(e, "%v", err)
			return nil
		}
		next++
	}
	s.nlocals = next
	s.sp = next
	s.maxsp = next
	for len(s.localNames) < next {
		s.localNames = append(s.localNames, "")
	}

	// Use the same rest+bind convention as regular functions so lambdas
	// accept positional-or-keyword calls and *args.
	s.emit(bytecode.OpENTER, uint32(1)<<12)
	posName := ""
	for i, param := range params {
		if i > 0 {
			posName += "\x00"
		}
		posName += param.Arg
	}
	posNameReg := s.alloc(1)
	c.compileStringLiteral(s, posNameReg, posName)
	kwNameReg := s.alloc(1)
	c.compileStringLiteral(s, kwNameReg, "")
	hasVar := s.alloc(1)
	if restParam != nil {
		s.emit(bytecode.OpLOADTRUE, uint32(hasVar))
	} else {
		s.emit(bytecode.OpLOADFALSE, uint32(hasVar))
	}
	hasKw := s.alloc(1)
	s.emit(bytecode.OpLOADFALSE, uint32(hasKw))
	bound := s.alloc(1)
	c.emitModuleCall(s, "PyCall", "bind", []int{restSlot, posNameReg, kwNameReg, hasVar, hasKw}, bound)

	required := len(params) - len(defaults)
	for i, param := range params {
		slot := s.locals[param.Arg]
		value := s.alloc(1)
		idx := s.alloc(1)
		c.compileInteger(s, idx, int64(i))
		c.emitPyCall(s, "getitem", []int{bound, idx}, value)
		missing := s.alloc(1)
		c.emitModuleCall(s, "PyCall", "missing?", []int{value}, missing)
		missingLabel := s.asm.newLabel()
		doneLabel := s.asm.newLabel()
		s.asm.jmpIf(bytecode.OpJMPIF, missing, missingLabel)
		s.emitMove(slot, value)
		s.asm.jmp(doneLabel)
		s.asm.bind(missingLabel)
		if i >= required {
			name := defaultNames[i-required]
			slot2, level, ok := s.resolveUpvarAny(name)
			if ok {
				defVal := s.alloc(1)
				s.emit(bytecode.OpGETUPVAR, uint32(defVal), uint32(slot2), uint32(level))
				s.emitMove(slot, defVal)
			} else {
				s.emit(bytecode.OpLOADNIL, uint32(slot))
			}
		} else {
			nameReg := s.alloc(1)
			c.compileStringLiteral(s, nameReg, param.Arg)
			out := s.alloc(1)
			c.emitModuleCall(s, "PyCall", "missing_arg", []int{nameReg}, out)
		}
		s.asm.bind(doneLabel)
	}
	if restParam != nil && restParam.Arg != "" {
		value := s.alloc(1)
		index := s.alloc(1)
		c.compileInteger(s, index, int64(len(params)))
		c.emitPyCall(s, "getitem", []int{bound, index}, value)
		s.emitMove(s.locals[restParam.Arg], value)
	}

	dst := s.alloc(1)
	c.compileExpr(s, e.Body, dst)
	s.emit(bytecode.OpRETURN, uint32(dst))
	if err := s.finish(); err != nil {
		c.failNode(e, "%v", err)
		return nil
	}
	return s.irep
}

func (c *Compiler) compileGeneratorExp(s *scope, e *ast.GeneratorExp, dst int) {
	if len(e.Generators) == 0 {
		c.compileComprehension(s, e.Elt, nil, e.Generators, "list", dst)
		c.emitPyCall(s, "iterator", []int{dst}, dst)
		return
	}
	for _, gen := range e.Generators {
		if gen.IsAsync {
			c.failNode(gen, "async comprehensions are not supported")
			return
		}
	}

	// Evaluate the outermost iterable eagerly (CPython semantics).
	outerSeq := s.alloc(1)
	c.compileExpr(s, e.Generators[0].Iter, outerSeq)
	c.emitPyCall(s, "seq", []int{outerSeq}, outerSeq)

	// Collect NamedExpr target names (PEP 572: bind in enclosing scope).
	named := map[string]bool{}
	var collectNamed func(ast.Expr)
	collectNamed = func(x ast.Expr) {
		switch t := x.(type) {
		case *ast.NamedExpr:
			if n, ok := t.Target.(*ast.Name); ok {
				named[n.Id] = true
			}
			collectNamed(t.Value)
		case *ast.BoolOp:
			for _, v := range t.Values {
				collectNamed(v)
			}
		case *ast.BinOp:
			collectNamed(t.Left)
			collectNamed(t.Right)
		case *ast.UnaryOp:
			collectNamed(t.Operand)
		case *ast.IfExp:
			collectNamed(t.Test)
			collectNamed(t.Body)
			collectNamed(t.OrElse)
		case *ast.Compare:
			collectNamed(t.Left)
			for _, v := range t.Comparators {
				collectNamed(v)
			}
		case *ast.Call:
			collectNamed(t.Func)
			for _, a := range t.Args {
				collectNamed(a)
			}
			for _, kw := range t.Keywords {
				if kw != nil {
					collectNamed(kw.Value)
				}
			}
		case *ast.List:
			for _, v := range t.Elts {
				collectNamed(v)
			}
		case *ast.Tuple:
			for _, v := range t.Elts {
				collectNamed(v)
			}
		case *ast.Set:
			for _, v := range t.Elts {
				collectNamed(v)
			}
		case *ast.Dict:
			for _, v := range t.Keys {
				if v != nil {
					collectNamed(v)
				}
			}
			for _, v := range t.Values {
				collectNamed(v)
			}
		case *ast.Subscript:
			collectNamed(t.Value)
			collectNamed(t.Slice)
		case *ast.Attribute:
			collectNamed(t.Value)
		case *ast.Starred:
			collectNamed(t.Value)
		case *ast.Lambda:
			// lambda params shadow; ignore body for this simple case
		}
	}
	collectNamed(e.Elt)
	for _, gen := range e.Generators {
		for _, f := range gen.Ifs {
			collectNamed(f)
		}
	}
	// Ensure namedexpr targets exist in enclosing scope.
	for name := range named {
		if _, ok := s.locals[name]; !ok {
			slot := s.nlocals
			for len(s.localNames) <= slot {
				s.localNames = append(s.localNames, "")
			}
			s.localNames[slot] = name
			s.locals[name] = slot
			s.nlocals = slot + 1
			if s.sp < s.nlocals {
				s.sp = s.nlocals
			}
			if s.maxsp < s.sp {
				s.maxsp = s.sp
			}
			c.loadUndefined(s, slot)
		}
	}

	iterName := "__geniter0__"
	param := &ast.Arg{Arg: iterName}
	gens := make([]*ast.Comprehension, len(e.Generators))
	for i, gen := range e.Generators {
		g := *gen
		if i == 0 {
			g.Iter = &ast.Name{Id: iterName, Ctx: ast.Load}
		}
		gens[i] = &g
	}
	var build func(int) []ast.Stmt
	build = func(i int) []ast.Stmt {
		if i >= len(gens) {
			return []ast.Stmt{&ast.ExprStmt{Value: &ast.Yield{Value: e.Elt}}}
		}
		g := gens[i]
		body := build(i + 1)
		for j := len(g.Ifs) - 1; j >= 0; j-- {
			body = []ast.Stmt{&ast.If{Test: g.Ifs[j], Body: body}}
		}
		return []ast.Stmt{&ast.For{Target: g.Target, Iter: g.Iter, Body: body}}
	}
	def := &ast.FunctionDef{Name: "<genexpr>", Args: &ast.Arguments{Args: []*ast.Arg{param}}, Body: build(0)}

	b := c.newScope(s, scopeMethod)
	b.yieldSlot = 1
	b.generator = true
	b.selfName = s.selfName
	for name, ok := range s.globalNames {
		b.globalNames[name] = ok
	}
	for name, ok := range s.nonlocalNames {
		b.nonlocalNames[name] = ok
	}
	// PEP 572: namedexpr targets bind to enclosing scope.
	for name := range named {
		b.nonlocalNames[name] = true
	}

	b.emit(bytecode.OpENTER, uint32(1)<<18)
	b.nlocals = 3
	b.sp = 3
	b.maxsp = 3
	for len(b.localNames) < 3 {
		b.localNames = append(b.localNames, "")
	}
	next := 3
	if err := b.defineLocal(iterName, next); err != nil {
		c.failNode(e, "%v", err)
		return
	}
	// Store outermost iterable in a stable parent local for upvar capture.
	tmpName := "__geniter0_val__"
	pSlot, exists := s.locals[tmpName]
	if !exists {
		pSlot = s.nlocals
		for len(s.localNames) <= pSlot {
			s.localNames = append(s.localNames, "")
		}
		s.localNames[pSlot] = tmpName
		s.locals[tmpName] = pSlot
		s.nlocals = pSlot + 1
		if s.sp < s.nlocals {
			s.sp = s.nlocals
		}
		if s.maxsp < s.sp {
			s.maxsp = s.sp
		}
	}
	s.emitMove(pSlot, outerSeq)
	tmp := b.alloc(1)
	b.emit(bytecode.OpGETUPVAR, uint32(tmp), uint32(pSlot), 0)
	b.emitMove(next, tmp)
	next++
	firstExtra := next
	paramNames := map[string]bool{iterName: true}
	for _, name := range collectLocalNames(def.Body, paramNames, b.globalNames, b.nonlocalNames) {
		if _, exists := b.locals[name]; exists {
			continue
		}
		if err := b.defineLocal(name, next); err != nil {
			c.failNode(e, "%v", err)
			return
		}
		next++
	}
	for slot := firstExtra; slot < next; slot++ {
		c.loadUndefined(b, slot)
	}
	for _, stmt := range def.Body {
		c.compileStmt(b, stmt)
	}
	if c.err == nil {
		b.emit(bytecode.OpRETNIL)
	}
	if err := b.finish(); err != nil {
		c.failNode(e, "%v", err)
		return
	}
	index := s.irep.AddChild(b.irep)
	base := s.alloc(2)
	s.emit(bytecode.OpGETCONST, uint32(base), s.sym("PyGenerator"))
	s.emit(bytecode.OpBLOCK, uint32(base+1), uint32(index))
	s.emit(bytecode.OpSENDB, uint32(base), s.sym("new"), 0)
	s.emitMove(dst, base)
}

func (c *Compiler) compileComprehension(s *scope, elt, key ast.Expr, gens []*ast.Comprehension, kind string, dst int) {
	for _, gen := range gens {
		if gen.IsAsync {
			c.failNode(gen, "async comprehensions are not supported")
			return
		}
	}
	sp0 := s.sp
	result := s.alloc(1)
	switch kind {
	case "dict":
		s.emit(bytecode.OpHASH, uint32(result), 0)
		c.emitPyCall(s, "dict", []int{result}, result)
	case "set":
		s.emit(bytecode.OpARRAY, uint32(result), 0)
		c.emitPyCall(s, "set", []int{result}, result)
	default:
		s.emit(bytecode.OpARRAY, uint32(result), 0)
	}

	restore := c.bindCompTargets(s, gens)
	c.compileCompClause(s, elt, key, gens, 0, result, kind)
	c.restoreLocals(s, restore)
	s.emitMove(dst, result)
	s.sp = sp0
	if s.sp < s.nlocals {
		s.sp = s.nlocals
	}
}

type savedLocal struct {
	name string
	slot int
	had  bool
}

func (c *Compiler) bindCompTargets(s *scope, gens []*ast.Comprehension) []savedLocal {
	var saved []savedLocal
	for _, gen := range gens {
		var walk func(ast.Expr)
		walk = func(e ast.Expr) {
			switch t := e.(type) {
			case *ast.Name:
				old, had := s.locals[t.Id]
				saved = append(saved, savedLocal{name: t.Id, slot: old, had: had})
				s.locals[t.Id] = s.alloc(1)
			case *ast.Tuple:
				for _, item := range t.Elts {
					walk(item)
				}
			case *ast.List:
				for _, item := range t.Elts {
					walk(item)
				}
			case *ast.Starred:
				walk(t.Value)
			}
		}
		walk(gen.Target)
	}
	return saved
}

func (c *Compiler) restoreLocals(s *scope, saved []savedLocal) {
	for i := len(saved) - 1; i >= 0; i-- {
		item := saved[i]
		if item.had {
			s.locals[item.name] = item.slot
		} else {
			delete(s.locals, item.name)
		}
	}
}

func (c *Compiler) compileCompTarget(s *scope, target ast.Expr, value int) {
	switch t := target.(type) {
	case *ast.Name:
		slot, ok := s.locals[t.Id]
		if !ok {
			c.failNode(t, "unknown comprehension target %q", t.Id)
			return
		}
		s.emitMove(slot, value)
	case *ast.Tuple:
		for i, item := range t.Elts {
			if _, ok := item.(*ast.Starred); ok {
				c.failNode(item, "starred comprehension targets are not implemented yet")
				return
			}
			reg := s.alloc(1)
			c.emitPyCall(s, "getitem", []int{value, c.intReg(s, int64(i))}, reg)
			c.compileCompTarget(s, item, reg)
		}
	case *ast.List:
		for i, item := range t.Elts {
			reg := s.alloc(1)
			c.emitPyCall(s, "getitem", []int{value, c.intReg(s, int64(i))}, reg)
			c.compileCompTarget(s, item, reg)
		}
	default:
		c.failNode(t, "unsupported comprehension target %T", target)
	}
}

func (c *Compiler) compileCompClause(s *scope, elt, key ast.Expr, gens []*ast.Comprehension, index int, result int, kind string) {
	if index >= len(gens) {
		if kind == "dict" {
			keyReg := s.alloc(1)
			valueReg := s.alloc(1)
			c.compileExpr(s, key, keyReg)
			c.compileExpr(s, elt, valueReg)
			out := s.alloc(1)
			c.emitPyCall(s, "setitem", []int{result, keyReg, valueReg}, out)
			return
		}
		value := s.alloc(1)
		c.compileExpr(s, elt, value)
		name := s.alloc(1)
		if kind == "set" {
			c.compileStringLiteral(s, name, "add")
		} else {
			c.compileStringLiteral(s, name, "append")
		}
		out := s.alloc(1)
		c.emitPyCall(s, "call_method", []int{result, name, value}, out)
		return
	}

	gen := gens[index]
	seq := s.alloc(1)
	c.compileExpr(s, gen.Iter, seq)
	c.emitPyCall(s, "seq", []int{seq}, seq)
	idx := s.alloc(1)
	s.emit(bytecode.OpLOADI_0, uint32(idx))
	n := s.alloc(1)
	cond := s.alloc(1)
	item := s.alloc(1)
	one := s.alloc(1)
	s.emit(bytecode.OpLOADI_1, uint32(one))
	start := s.asm.newLabel()
	cont := s.asm.newLabel()
	end := s.asm.newLabel()
	s.asm.bind(start)
	c.emitPyCall(s, "len", []int{seq}, n)
	c.emitPyCall(s, "lt", []int{idx, n}, cond)
	s.asm.jmpIf(bytecode.OpJMPNOT, cond, end)
	c.emitPyCall(s, "getitem", []int{seq, idx}, item)
	c.compileCompTarget(s, gen.Target, item)
	for _, filter := range gen.Ifs {
		test := s.alloc(1)
		c.compileExpr(s, filter, test)
		if isBoolExpr(filter) {
			s.asm.jmpIf(bytecode.OpJMPNOT, test, cont)
		} else {
			truth := s.alloc(1)
			c.emitPyCall(s, "truthy", []int{test}, truth)
			s.asm.jmpIf(bytecode.OpJMPNOT, truth, cont)
		}
	}
	c.compileCompClause(s, elt, key, gens, index+1, result, kind)
	s.asm.bind(cont)
	c.emitPyCall(s, "add", []int{idx, one}, idx)
	s.asm.jmp(start)
	s.asm.bind(end)
}

func (c *Compiler) errorPos(e ast.Expr) token.Position {
	if e == nil {
		return token.Position{}
	}
	return e.Pos()
}
