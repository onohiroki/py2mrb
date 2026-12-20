package compiler

import (
	"github.com/ludo-technologies/grove/python/ast"
	"github.com/onohiroki/go-mrbc/bytecode"
	"reflect"
	"strings"
)

func (s *scope) isSelfExpr(e ast.Expr) bool {
	name, ok := e.(*ast.Name)
	return ok && s.kind == scopeMethod && s.selfName != "" && name.Id == s.selfName
}

func functionParams(args *ast.Arguments) (params []*ast.Arg, defaults []ast.Expr) {
	if args == nil {
		return nil, nil
	}
	params = append(params, args.PosOnlyArgs...)
	params = append(params, args.Args...)
	return params, args.Defaults
}

func (c *Compiler) compileFunctionDef(parent *scope, def *ast.FunctionDef, inClass bool) {
	decorator := ""
	var decorators []ast.Expr
	var methodDecorators []ast.Expr
	for _, item := range def.DecoratorList {
		if isIgnoredDecorator(item) {
			continue
		}
		if inClass {
			if name, ok := item.(*ast.Name); ok {
				switch name.Id {
				case "staticmethod", "classmethod", "property":
					decorator = name.Id
					continue
				}
			}
			if attr, ok := item.(*ast.Attribute); ok {
				if base, ok := attr.Value.(*ast.Name); ok &&
					(attr.Attr == "setter" || attr.Attr == "getter" || attr.Attr == "deleter") {
					suffix := "get"
					if attr.Attr == "setter" {
						suffix = "set"
					} else if attr.Attr == "deleter" {
						suffix = "del"
					}
					decorator = "property_" + suffix + ":" + base.Id
					continue
				}
			}
			methodDecorators = append(methodDecorators, item)
			continue
		}
		decorators = append(decorators, item)
	}
	asStatic := decorator == "staticmethod"
	asClass := decorator == "classmethod"
	if inClass && def.Name == "__new__" && !asClass {
		asStatic = true
	}
	child := c.compileFunction(parent, def, inClass && !asStatic)
	if child == nil {
		return
	}
	index := parent.irep.AddChild(child)
	if !inClass && parent.kind == scopeMethod {
		base := parent.alloc(1)
		parent.emit(bytecode.OpLAMBDA, uint32(base), uint32(index))
		c.assignTarget(parent, &ast.Name{Base: def.Base, Id: def.Name}, base, false)
		return
	}
	base := parent.alloc(1)
	methodName := rubyName(def.Name)
	if decorator == "property" {
		methodName = "__py_property_" + methodName
	} else if strings.HasPrefix(decorator, "property_set:") {
		methodName = "__py_property_set_" + decorator[len("property_set:"):]
	} else if strings.HasPrefix(decorator, "property_del:") {
		methodName = "__py_property_del_" + decorator[len("property_del:"):]
	} else if strings.HasPrefix(decorator, "property_get:") {
		methodName = "__py_property_" + decorator[len("property_get:"):]
	}
	if asStatic || asClass {
		parent.emit(bytecode.OpLOADSELF, uint32(base))
		parent.emit(bytecode.OpSDEF, uint32(base), parent.sym(methodName), uint32(index))
		return
	}
	funcSym := rubyName(def.Name)
	if inClass && decorator == "" && len(methodDecorators) > 0 {
		funcSym = "__py_deco_" + funcSym
	}
	if decorator == "property" {
		funcSym = "__py_property_" + funcSym
	} else if strings.HasPrefix(decorator, "property_set:") {
		funcSym = "__py_property_set_" + decorator[len("property_set:"):]
	} else if strings.HasPrefix(decorator, "property_del:") {
		funcSym = "__py_property_del_" + decorator[len("property_del:"):]
	} else if strings.HasPrefix(decorator, "property_get:") {
		funcSym = "__py_property_" + decorator[len("property_get:"):]
	}
	if !inClass {
		funcSym = parent.funcName(def.Name)
	}
	parent.emit(bytecode.OpTDEF, uint32(base), parent.sym(funcSym), uint32(index))
	if inClass && decorator == "" && len(methodDecorators) > 0 {
		selfReg := parent.alloc(1)
		parent.emit(bytecode.OpLOADSELF, uint32(selfReg))
		hiddenName := parent.alloc(1)
		c.compileStringLiteral(parent, hiddenName, funcSym)
		callable := parent.alloc(1)
		c.emitModuleCall(parent, "PyCall", "unbound_method", []int{selfReg, hiddenName}, callable)
		c.applyDecorators(parent, methodDecorators, callable)
		publicName := parent.alloc(1)
		c.compileStringLiteral(parent, publicName, rubyName(def.Name))
		out := parent.alloc(1)
		c.emitModuleCall(parent, "PyCall", "define_decorated", []int{selfReg, publicName, callable}, out)
	}
	if !inClass {
		methodReg := parent.alloc(2)
		parent.emit(bytecode.OpLOADSELF, uint32(methodReg))
		parent.emit(bytecode.OpLOADSYM, uint32(methodReg+1), parent.sym(funcSym))
		parent.emit(bytecode.OpSEND, uint32(methodReg), parent.sym("method"), 1)
		parent.emit(bytecode.OpSETGV, uint32(methodReg), parent.sym(parent.globalName(def.Name)))
		parent.info.globals[def.Name] = true
		parent.info.funcs[def.Name] = true
		if len(decorators) > 0 {
			c.applyDecorators(parent, decorators, methodReg)
			parent.emit(bytecode.OpSETGV, uint32(methodReg), parent.sym(parent.globalName(def.Name)))
			parent.info.funcs[def.Name] = false
		}
	}
}

func (c *Compiler) compileFunction(parent *scope, def *ast.FunctionDef, inClass bool) *bytecode.Irep {
	args := def.Args
	var restParam *ast.Arg
	var kwOnly []*ast.Arg
	var kwDefaults []ast.Expr
	var kwArg *ast.Arg
	if args != nil {
		restParam = args.VarArg
		kwOnly = args.KwOnlyArgs
		kwDefaults = args.KwDefaults
		kwArg = args.KwArg
	}
	params, defaults := functionParams(args)
	if len(defaults) > len(params) {
		c.failNode(def, "invalid default argument list")
		return nil
	}

	s := c.newScope(parent, scopeMethod)
	s.methodName = def.Name
	selfName := ""
	if inClass && len(params) > 0 {
		selfName = params[0].Arg
		if err := s.defineLocal(selfName, 0); err != nil {
			c.failNode(def, "%v", err)
			return nil
		}
		params = params[1:]
	}
	s.selfName = selfName

	paramNames := make(map[string]bool, len(params)+len(kwOnly)+3)
	restSlot := 1
	next := 2
	defineParam := func(param *ast.Arg) bool {
		if paramNames[param.Arg] {
			c.failNode(def, "duplicate parameter %q", param.Arg)
			return false
		}
		paramNames[param.Arg] = true
		if err := s.defineLocal(param.Arg, next); err != nil {
			c.failNode(def, "%v", err)
			return false
		}
		next++
		return true
	}
	for _, param := range params {
		if !defineParam(param) {
			return nil
		}
	}
	for _, param := range kwOnly {
		if !defineParam(param) {
			return nil
		}
	}
	if restParam != nil && restParam.Arg != "" {
		if !defineParam(restParam) {
			return nil
		}
	}
	if kwArg != nil && kwArg.Arg != "" {
		if !defineParam(kwArg) {
			return nil
		}
	}
	blockSlot := next
	next++
	s.nlocals = next
	s.sp = next
	s.maxsp = next
	for len(s.localNames) < next {
		s.localNames = append(s.localNames, "")
	}

	for _, stmt := range def.Body {
		collectGlobalDecls(s.globalNames, stmt)
		collectNonlocalDecls(s.nonlocalNames, stmt)
	}
	extra := collectLocalNames(def.Body, paramNames, s.globalNames, s.nonlocalNames)
	firstExtra := next
	if selfName != "" {
		paramNames[selfName] = true
	}
	for _, name := range extra {
		if paramNames[name] || s.globalNames[name] {
			continue
		}
		if _, exists := s.locals[name]; exists {
			continue
		}
		if err := s.defineLocal(name, next); err != nil {
			c.failNode(def, "%v", err)
			return nil
		}
		next++
	}
	_ = blockSlot

	// Parameters are always bound by the binder below.
	if selfName != "" {
		s.boundLocals[selfName] = true
	}
	for _, param := range params {
		s.boundLocals[param.Arg] = true
	}
	for _, param := range kwOnly {
		s.boundLocals[param.Arg] = true
	}
	if restParam != nil && restParam.Arg != "" {
		s.boundLocals[restParam.Arg] = true
	}
	if kwArg != nil && kwArg.Arg != "" {
		s.boundLocals[kwArg.Arg] = true
	}

	// Every function receives its positional arguments as a rest array and
	// binds them here. This keeps calls with *args/**kwargs, keyword-only
	// parameters, and dynamic targets on one calling convention.
	s.emit(bytecode.OpENTER, uint32(1)<<12)
	posNames := make([]string, len(params))
	for i, param := range params {
		posNames[i] = param.Arg
	}
	kwNames := make([]string, len(kwOnly))
	for i, param := range kwOnly {
		kwNames[i] = param.Arg
	}
	posNameReg := s.alloc(1)
	c.compileStringLiteral(s, posNameReg, strings.Join(posNames, "\x00"))
	kwNameReg := s.alloc(1)
	c.compileStringLiteral(s, kwNameReg, strings.Join(kwNames, "\x00"))
	hasVar := s.alloc(1)
	if restParam != nil {
		s.emit(bytecode.OpLOADTRUE, uint32(hasVar))
	} else {
		s.emit(bytecode.OpLOADFALSE, uint32(hasVar))
	}
	hasKw := s.alloc(1)
	if kwArg != nil {
		s.emit(bytecode.OpLOADTRUE, uint32(hasKw))
	} else {
		s.emit(bytecode.OpLOADFALSE, uint32(hasKw))
	}
	bound := s.alloc(1)
	c.emitModuleCall(s, "PyCall", "bind", []int{restSlot, posNameReg, kwNameReg, hasVar, hasKw}, bound)

	required := len(params) - len(defaults)
	for i, param := range params {
		var defaultExpr ast.Expr
		if i >= required {
			defaultExpr = defaults[i-required]
		}
		c.compileBindValue(s, bound, i, s.locals[param.Arg], defaultExpr, param.Arg)
	}
	for i, param := range kwOnly {
		var defaultExpr ast.Expr
		if i < len(kwDefaults) {
			defaultExpr = kwDefaults[i]
		}
		c.compileBindValue(s, bound, len(params)+i, s.locals[param.Arg], defaultExpr, param.Arg)
	}
	baseIndex := len(params) + len(kwOnly)
	if restParam != nil && restParam.Arg != "" {
		value := s.alloc(1)
		index := s.alloc(1)
		c.compileInteger(s, index, int64(baseIndex))
		c.emitPyCall(s, "getitem", []int{bound, index}, value)
		s.emitMove(s.locals[restParam.Arg], value)
	}
	if kwArg != nil && kwArg.Arg != "" {
		value := s.alloc(1)
		index := s.alloc(1)
		c.compileInteger(s, index, int64(baseIndex+1))
		c.emitPyCall(s, "getitem", []int{bound, index}, value)
		s.emitMove(s.locals[kwArg.Arg], value)
	}
	for slot := firstExtra; slot < next; slot++ {
		c.loadUndefined(s, slot)
	}

	if !containsYield(def.Body) {
		nameReg := s.alloc(1)
		c.compileStringLiteral(s, nameReg, def.Name)
		fileReg := s.alloc(1)
		c.compileStringLiteral(s, fileReg, c.file)
		lineReg := s.alloc(1)
		c.compileInteger(s, lineReg, int64(def.Pos().Line))
		out := s.alloc(1)
		c.emitModuleCall(s, "PyCall", "push_frame", []int{nameReg, fileReg, lineReg}, out)
		s.hasFrame = true
	}

	if containsYield(def.Body) {
		copyParams := append(append([]*ast.Arg{}, params...), kwOnly...)
		if restParam != nil {
			copyParams = append(copyParams, restParam)
		}
		if kwArg != nil {
			copyParams = append(copyParams, kwArg)
		}
		blockIrep := c.compileGeneratorBlock(s, def, copyParams)
		if blockIrep == nil {
			return nil
		}
		index := s.irep.AddChild(blockIrep)
		base := s.alloc(2)
		s.emit(bytecode.OpGETCONST, uint32(base), s.sym("PyGenerator"))
		s.emit(bytecode.OpBLOCK, uint32(base+1), uint32(index))
		s.emit(bytecode.OpSENDB, uint32(base), s.sym("new"), 0)
		s.emit(bytecode.OpRETURN, uint32(base))
		if err := s.finish(); err != nil {
			c.failNode(def, "%v", err)
			return nil
		}
		return s.irep
	}

	for _, stmt := range def.Body {
		c.compileStmt(s, stmt)
	}
	if c.err == nil {
		if s.hasFrame {
			out := s.alloc(1)
			c.emitModuleCall(s, "PyCall", "pop_frame", []int{}, out)
		}
		s.emit(bytecode.OpRETNIL)
	}
	if err := s.finish(); err != nil {
		c.failNode(def, "%v", err)
		return nil
	}
	return s.irep
}

func (c *Compiler) compileBindValue(s *scope, bound, index, slot int, defaultExpr ast.Expr, name string) {
	value := s.alloc(1)
	idx := s.alloc(1)
	c.compileInteger(s, idx, int64(index))
	c.emitPyCall(s, "getitem", []int{bound, idx}, value)
	missing := s.alloc(1)
	c.emitModuleCall(s, "PyCall", "missing?", []int{value}, missing)
	missingLabel := s.asm.newLabel()
	doneLabel := s.asm.newLabel()
	s.asm.jmpIf(bytecode.OpJMPIF, missing, missingLabel)
	s.emitMove(slot, value)
	s.asm.jmp(doneLabel)
	s.asm.bind(missingLabel)
	if defaultExpr != nil {
		tmp := s.alloc(1)
		c.compileExpr(s, defaultExpr, tmp)
		s.emitMove(slot, tmp)
	} else {
		nameReg := s.alloc(1)
		c.compileStringLiteral(s, nameReg, name)
		out := s.alloc(1)
		c.emitModuleCall(s, "PyCall", "missing_arg", []int{nameReg}, out)
	}
	s.asm.bind(doneLabel)
}

func (c *Compiler) applyDecorators(s *scope, decorators []ast.Expr, value int) {
	for i := len(decorators) - 1; i >= 0; i-- {
		dec := s.alloc(1)
		c.compileExpr(s, decorators[i], dec)
		out := s.alloc(1)
		c.emitModuleCall(s, "PyCall", "apply", []int{dec, value}, out)
		s.emitMove(value, out)
	}
}

func (c *Compiler) compileGeneratorBlock(parent *scope, def *ast.FunctionDef, params []*ast.Arg) *bytecode.Irep {
	b := c.newScope(parent, scopeMethod)
	b.yieldSlot = 1
	b.generator = true
	b.selfName = parent.selfName
	for name, ok := range parent.globalNames {
		b.globalNames[name] = ok
	}
	for name, ok := range parent.nonlocalNames {
		b.nonlocalNames[name] = ok
	}
	b.emit(bytecode.OpENTER, uint32(1)<<18)
	b.nlocals = 3
	b.sp = 3
	b.maxsp = 3
	for len(b.localNames) < 3 {
		b.localNames = append(b.localNames, "")
	}
	paramNames := make(map[string]bool, len(params)+2)
	if parent.selfName != "" {
		b.locals[parent.selfName] = 0
		b.localNames[0] = parent.selfName
		paramNames[parent.selfName] = true
	}
	next := 3
	copyParam := func(param *ast.Arg) {
		if param == nil || param.Arg == "" {
			return
		}
		if err := b.defineLocal(param.Arg, next); err != nil {
			c.failNode(def, "%v", err)
			return
		}
		parentSlot, ok := parent.locals[param.Arg]
		if !ok {
			c.failNode(def, "cannot capture parameter %q", param.Arg)
			return
		}
		tmp := b.alloc(1)
		b.emit(bytecode.OpGETUPVAR, uint32(tmp), uint32(parentSlot), 0)
		b.emitMove(next, tmp)
		paramNames[param.Arg] = true
		next++
	}
	for _, param := range params {
		copyParam(param)
	}
	firstExtra := next
	for _, name := range collectLocalNames(def.Body, paramNames, b.globalNames, b.nonlocalNames) {
		if _, exists := b.locals[name]; exists {
			continue
		}
		if err := b.defineLocal(name, next); err != nil {
			c.failNode(def, "%v", err)
			return nil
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
		c.failNode(def, "%v", err)
		return nil
	}
	return b.irep
}

func containsYield(body []ast.Stmt) bool {
	var exprHasYield func(ast.Expr) bool
	exprHasYield = func(e ast.Expr) bool {
		switch x := e.(type) {
		case nil:
			return false
		case *ast.Yield, *ast.YieldFrom:
			return true
		case *ast.BinOp:
			return exprHasYield(x.Left) || exprHasYield(x.Right)
		case *ast.UnaryOp:
			return exprHasYield(x.Operand)
		case *ast.BoolOp:
			for _, v := range x.Values {
				if exprHasYield(v) {
					return true
				}
			}
		case *ast.Compare:
			if exprHasYield(x.Left) {
				return true
			}
			for _, v := range x.Comparators {
				if exprHasYield(v) {
					return true
				}
			}
		case *ast.Call:
			if exprHasYield(x.Func) {
				return true
			}
			for _, v := range x.Args {
				if exprHasYield(v) {
					return true
				}
			}
			for _, kw := range x.Keywords {
				if exprHasYield(kw.Value) {
					return true
				}
			}
		case *ast.Attribute:
			return exprHasYield(x.Value)
		case *ast.Subscript:
			return exprHasYield(x.Value) || exprHasYield(x.Slice)
		case *ast.List:
			for _, v := range x.Elts {
				if exprHasYield(v) {
					return true
				}
			}
		case *ast.Tuple:
			for _, v := range x.Elts {
				if exprHasYield(v) {
					return true
				}
			}
		case *ast.Set:
			for _, v := range x.Elts {
				if exprHasYield(v) {
					return true
				}
			}
		case *ast.Dict:
			for _, v := range x.Keys {
				if exprHasYield(v) {
					return true
				}
			}
			for _, v := range x.Values {
				if exprHasYield(v) {
					return true
				}
			}
		case *ast.IfExp:
			return exprHasYield(x.Test) || exprHasYield(x.Body) || exprHasYield(x.OrElse)
		case *ast.JoinedStr:
			for _, v := range x.Values {
				if exprHasYield(v) {
					return true
				}
			}
		case *ast.FormattedValue:
			return exprHasYield(x.Value)
		case *ast.NamedExpr:
			return exprHasYield(x.Value)
		}
		return false
	}
	var stmtHasYield func(ast.Stmt) bool
	var stmtsHaveYield func([]ast.Stmt) bool
	stmtHasYield = func(stmt ast.Stmt) bool {
		switch s := stmt.(type) {
		case *ast.ExprStmt:
			return exprHasYield(s.Value)
		case *ast.Assign:
			if exprHasYield(s.Value) {
				return true
			}
			for _, t := range s.Targets {
				if exprHasYield(t) {
					return true
				}
			}
		case *ast.AnnAssign:
			return exprHasYield(s.Value) || exprHasYield(s.Annotation)
		case *ast.AugAssign:
			return exprHasYield(s.Target) || exprHasYield(s.Value)
		case *ast.Return:
			return exprHasYield(s.Value)
		case *ast.If:
			if exprHasYield(s.Test) {
				return true
			}
			return stmtsHaveYield(s.Body) || stmtsHaveYield(s.OrElse)
		case *ast.While:
			return exprHasYield(s.Test) || stmtsHaveYield(s.Body)
		case *ast.For:
			if exprHasYield(s.Iter) {
				return true
			}
			return stmtsHaveYield(s.Body)
		case *ast.With:
			for _, item := range s.Items {
				if exprHasYield(item.ContextExpr) {
					return true
				}
			}
			return stmtsHaveYield(s.Body)
		case *ast.Try:
			if stmtsHaveYield(s.Body) || stmtsHaveYield(s.OrElse) || stmtsHaveYield(s.FinalBody) {
				return true
			}
			for _, h := range s.Handlers {
				if exprHasYield(h.Type) || stmtsHaveYield(h.Body) {
					return true
				}
			}
		case *ast.Match:
			if exprHasYield(s.Subject) {
				return true
			}
			for _, clause := range s.Cases {
				if exprHasYield(clause.Guard) || stmtsHaveYield(clause.Body) {
					return true
				}
			}
		case *ast.Assert:
			return exprHasYield(s.Test) || exprHasYield(s.Msg)
		case *ast.Raise:
			return exprHasYield(s.Exc) || exprHasYield(s.Cause)
		}
		return false
	}
	stmtsHaveYield = func(body []ast.Stmt) bool {
		for _, stmt := range body {
			if stmtHasYield(stmt) {
				return true
			}
		}
		return false
	}
	return stmtsHaveYield(body)
}
func (c *Compiler) compileClassDef(parent *scope, def *ast.ClassDef) {
	if len(def.Keywords) > 0 {
		c.failNode(def, "class keywords (metaclasses) are not implemented yet")
		return
	}
	base := parent.alloc(2)
	parent.emit(bytecode.OpLOADNIL, uint32(base))
	if len(def.Bases) >= 1 {
		if name, ok := def.Bases[0].(*ast.Name); ok && name.Id == "object" {
			parent.emit(bytecode.OpLOADNIL, uint32(base+1))
		} else {
			c.compileExpr(parent, def.Bases[0], base+1)
		}
	} else {
		parent.emit(bytecode.OpLOADNIL, uint32(base+1))
	}
	parent.emit(bytecode.OpCLASS, uint32(base), parent.sym(parent.allocClassName(def.Name)))

	child := c.compileClassBody(parent, def)
	if child == nil {
		return
	}
	index := parent.irep.AddChild(child)
	parent.emit(bytecode.OpEXEC, uint32(base), uint32(index))
	if len(def.Bases) > 1 {
		basesArr := parent.alloc(1)
		parent.emit(bytecode.OpARRAY, uint32(basesArr), 0)
		for _, b := range def.Bases {
			if name, ok := b.(*ast.Name); ok && name.Id == "object" {
				continue
			}
			bv := parent.alloc(1)
			c.compileExpr(parent, b, bv)
			out := parent.alloc(1)
			c.emitPyCall(parent, "arg_append", []int{basesArr, bv}, out)
		}
		out := parent.alloc(1)
		c.emitPyCall(parent, "setup_class_bases", []int{base, basesArr}, out)
	}
	if len(def.DecoratorList) > 0 {
		c.applyDecorators(parent, def.DecoratorList, base)
	}
	if parent.kind == scopeMethod || parent.kind == scopeClass {
		c.assignTarget(parent, &ast.Name{Base: def.Base, Id: def.Name}, base, false)
	} else {
		parent.emit(bytecode.OpSETGV, uint32(base), parent.sym(parent.globalName(def.Name)))
		parent.info.globals[def.Name] = true
		parent.info.classes[def.Name] = len(def.DecoratorList) == 0
	}
}

func (c *Compiler) compileClassBody(parent *scope, def *ast.ClassDef) *bytecode.Irep {
	s := c.newScope(parent, scopeClass)
	s.nlocals = 1
	s.sp = 1
	s.maxsp = 1
	s.selfName = "self"
	s.classDefName = def.Name

	attrs := map[string]bool{}
	for _, stmt := range def.Body {
		if fn, ok := stmt.(*ast.FunctionDef); ok {
			collectSelfAttrs(attrs, fn.Body, firstParamName(fn))
		}
	}
	if len(attrs) > 0 {
		names := sortedKeys(attrs)
		base := s.alloc(1 + len(names))
		s.emit(bytecode.OpLOADSELF, uint32(base))
		for i, name := range names {
			s.emit(bytecode.OpLOADSYM, uint32(base+1+i), s.sym(name))
		}
		s.emit(bytecode.OpSEND, uint32(base), s.sym("attr_accessor"), uint32(len(names)))
	}

	for _, stmt := range def.Body {
		sp0 := s.sp
		func() {
			defer func() {
				s.sp = sp0
				if s.sp < s.nlocals {
					s.sp = s.nlocals
				}
			}()
			switch st := stmt.(type) {
			case *ast.FunctionDef:
				c.compileFunctionDef(s, st, true)
			case *ast.Assign:
				value := s.alloc(1)
				c.compileExpr(s, st.Value, value)
				for _, target := range st.Targets {
					c.assignTarget(s, target, value, false)
				}
			case *ast.AnnAssign:
				if st.Value != nil {
					value := s.alloc(1)
					c.compileExpr(s, st.Value, value)
					c.assignTarget(s, st.Target, value, false)
				}
			case *ast.Pass:
			case *ast.ExprStmt:
				if _, ok := st.Value.(*ast.Constant); !ok {
					c.compileStmt(s, stmt)
				}
			default:
				c.compileStmt(s, stmt)
			}
		}()
		if c.err != nil {
			return nil
		}
	}
	if c.err == nil {
		s.emit(bytecode.OpRETURN, 0)
	}
	if err := s.finish(); err != nil {
		c.failNode(def, "%v", err)
		return nil
	}
	return s.irep
}

func isIgnoredDecorator(e ast.Expr) bool {
	attr, ok := e.(*ast.Attribute)
	if !ok {
		return false
	}
	name, ok := attr.Value.(*ast.Name)
	if !ok || name.Id != "micropython" {
		return false
	}
	return attr.Attr == "native" || attr.Attr == "viper"
}

func firstParamName(fn *ast.FunctionDef) string {
	if fn.Args == nil {
		return ""
	}
	if len(fn.Args.PosOnlyArgs) > 0 {
		return fn.Args.PosOnlyArgs[0].Arg
	}
	if len(fn.Args.Args) > 0 {
		return fn.Args.Args[0].Arg
	}
	return ""
}

func collectSelfAttrs(dst map[string]bool, body []ast.Stmt, selfName string) {
	if selfName == "" {
		return
	}
	var walkTarget func(ast.Expr)
	walkTarget = func(e ast.Expr) {
		switch t := e.(type) {
		case *ast.Attribute:
			if name, ok := t.Value.(*ast.Name); ok && name.Id == selfName {
				dst[t.Attr] = true
			}
		case *ast.Tuple:
			for _, elt := range t.Elts {
				walkTarget(elt)
			}
		case *ast.List:
			for _, elt := range t.Elts {
				walkTarget(elt)
			}
		case *ast.Starred:
			walkTarget(t.Value)
		}
	}
	for _, stmt := range body {
		switch st := stmt.(type) {
		case *ast.Assign:
			for _, target := range st.Targets {
				walkTarget(target)
			}
		case *ast.AnnAssign:
			walkTarget(st.Target)
		case *ast.AugAssign:
			walkTarget(st.Target)
		case *ast.If:
			collectSelfAttrs(dst, st.Body, selfName)
			collectSelfAttrs(dst, st.OrElse, selfName)
		case *ast.While:
			collectSelfAttrs(dst, st.Body, selfName)
		case *ast.For:
			collectSelfAttrs(dst, st.Body, selfName)
		case *ast.Try:
			collectSelfAttrs(dst, st.Body, selfName)
			for _, h := range st.Handlers {
				collectSelfAttrs(dst, h.Body, selfName)
			}
			collectSelfAttrs(dst, st.OrElse, selfName)
			collectSelfAttrs(dst, st.FinalBody, selfName)
		}
	}
}

func sortedKeys(m map[string]bool) []string {
	keys := make([]string, 0, len(m))
	for key := range m {
		keys = append(keys, key)
	}
	// Small class bodies; insertion order is not observable to programs.
	for i := 1; i < len(keys); i++ {
		for j := i; j > 0 && keys[j] < keys[j-1]; j-- {
			keys[j], keys[j-1] = keys[j-1], keys[j]
		}
	}
	return keys
}

func collectGlobalDecls(dst map[string]bool, stmt ast.Stmt) {
	switch s := stmt.(type) {
	case *ast.Global:
		for _, name := range s.Names {
			dst[name] = true
		}
	case *ast.If:
		for _, st := range s.Body {
			collectGlobalDecls(dst, st)
		}
		for _, st := range s.OrElse {
			collectGlobalDecls(dst, st)
		}
	case *ast.While:
		for _, st := range s.Body {
			collectGlobalDecls(dst, st)
		}
	case *ast.For:
		for _, st := range s.Body {
			collectGlobalDecls(dst, st)
		}
	case *ast.Try:
		for _, st := range s.Body {
			collectGlobalDecls(dst, st)
		}
		for _, h := range s.Handlers {
			for _, st := range h.Body {
				collectGlobalDecls(dst, st)
			}
		}
		for _, st := range s.FinalBody {
			collectGlobalDecls(dst, st)
		}
	}
}

func collectNonlocalDecls(dst map[string]bool, stmt ast.Stmt) {
	switch s := stmt.(type) {
	case *ast.Nonlocal:
		for _, name := range s.Names {
			dst[name] = true
		}
	case *ast.If:
		for _, st := range s.Body {
			collectNonlocalDecls(dst, st)
		}
		for _, st := range s.OrElse {
			collectNonlocalDecls(dst, st)
		}
	case *ast.While:
		for _, st := range s.Body {
			collectNonlocalDecls(dst, st)
		}
	case *ast.For:
		for _, st := range s.Body {
			collectNonlocalDecls(dst, st)
		}
	case *ast.Try:
		for _, st := range s.Body {
			collectNonlocalDecls(dst, st)
		}
		for _, h := range s.Handlers {
			for _, st := range h.Body {
				collectNonlocalDecls(dst, st)
			}
		}
		for _, st := range s.FinalBody {
			collectNonlocalDecls(dst, st)
		}
	}
}

func collectLocalNames(body []ast.Stmt, params, globals, nonlocals map[string]bool) []string {
	seen := make(map[string]bool)
	var names []string
	add := func(name string) {
		if name == "" || params[name] || globals[name] || nonlocals[name] || seen[name] {
			return
		}
		seen[name] = true
		names = append(names, name)
	}
	var walkNamed func(reflect.Value)
	var addNamedTarget func(ast.Expr)
	addNamedTarget = func(e ast.Expr) {
		switch t := e.(type) {
		case *ast.Name:
			add(t.Id)
		case *ast.Tuple:
			for _, item := range t.Elts {
				addNamedTarget(item)
			}
		case *ast.List:
			for _, item := range t.Elts {
				addNamedTarget(item)
			}
		}
	}
	walkNamed = func(value reflect.Value) {
		if !value.IsValid() {
			return
		}
		if value.Kind() == reflect.Interface {
			if value.IsNil() {
				return
			}
			walkNamed(value.Elem())
			return
		}
		if value.Kind() == reflect.Ptr {
			if value.IsNil() {
				return
			}
			switch value.Interface().(type) {
			case *ast.FunctionDef, *ast.AsyncFunctionDef, *ast.Lambda, *ast.ClassDef:
				return
			case *ast.NamedExpr:
				addNamedTarget(value.Interface().(*ast.NamedExpr).Target)
			}
			walkNamed(value.Elem())
			return
		}
		switch value.Kind() {
		case reflect.Struct:
			for i := 0; i < value.NumField(); i++ {
				walkNamed(value.Field(i))
			}
		case reflect.Slice, reflect.Array:
			for i := 0; i < value.Len(); i++ {
				walkNamed(value.Index(i))
			}
		}
	}
	for _, stmt := range body {
		walkNamed(reflect.ValueOf(stmt))
	}
	var target func(ast.Expr)
	target = func(e ast.Expr) {
		switch t := e.(type) {
		case *ast.Name:
			add(t.Id)
		case *ast.Tuple:
			for _, elt := range t.Elts {
				target(elt)
			}
		case *ast.List:
			for _, elt := range t.Elts {
				target(elt)
			}
		case *ast.Starred:
			target(t.Value)
		}
	}
	var stmts func([]ast.Stmt)
	stmts = func(list []ast.Stmt) {
		for _, stmt := range list {
			switch st := stmt.(type) {
			case *ast.Assign:
				for _, t := range st.Targets {
					target(t)
				}
			case *ast.AnnAssign:
				target(st.Target)
			case *ast.AugAssign:
				target(st.Target)
			case *ast.Delete:
				for _, t := range st.Targets {
					target(t)
				}
			case *ast.For:
				target(st.Target)
				stmts(st.Body)
				stmts(st.OrElse)
			case *ast.While:
				stmts(st.Body)
				stmts(st.OrElse)
			case *ast.If:
				stmts(st.Body)
				stmts(st.OrElse)
			case *ast.With:
				for _, item := range st.Items {
					if item.OptionalVars != nil {
						target(item.OptionalVars)
					}
				}
				stmts(st.Body)
			case *ast.Try:
				stmts(st.Body)
				for _, h := range st.Handlers {
					if h.Name != "" {
						add(h.Name)
					}
					stmts(h.Body)
				}
				stmts(st.OrElse)
				stmts(st.FinalBody)
			case *ast.Import:
				for _, a := range st.Names {
					if a.AsName != "" {
						add(a.AsName)
					} else {
						add(firstComponent(a.Name))
					}
				}
			case *ast.ImportFrom:
				for _, a := range st.Names {
					if a.Name != "*" {
						if a.AsName != "" {
							add(a.AsName)
						} else {
							add(a.Name)
						}
					}
				}
			case *ast.FunctionDef:
				add(st.Name)
			case *ast.ClassDef:
				add(st.Name)
			case *ast.Match:
				for _, clause := range st.Cases {
					addPatternNames(add, clause.Pattern)
					stmts(clause.Body)
				}
			}
		}
	}
	stmts(body)
	return names
}

func addPatternNames(add func(string), pattern ast.Pattern) {
	switch p := pattern.(type) {
	case *ast.MatchAs:
		if p.Pattern != nil {
			addPatternNames(add, p.Pattern)
		}
		if p.Name != "" && p.Name != "_" {
			add(p.Name)
		}
	case *ast.MatchSequence:
		for _, item := range p.Patterns {
			addPatternNames(add, item)
		}
	case *ast.MatchMapping:
		for _, item := range p.Patterns {
			addPatternNames(add, item)
		}
		if p.Rest != "" {
			add(p.Rest)
		}
	case *ast.MatchClass:
		for _, item := range p.KwdPatterns {
			addPatternNames(add, item)
		}
	case *ast.MatchOr:
		for _, item := range p.Patterns {
			addPatternNames(add, item)
		}
	case *ast.MatchStar:
		if p.Name != "" && p.Name != "_" {
			add(p.Name)
		}
	}
}

func firstComponent(name string) string {
	for i := 0; i < len(name); i++ {
		if name[i] == '.' {
			return name[:i]
		}
	}
	return name
}
