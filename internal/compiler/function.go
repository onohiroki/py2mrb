package compiler

import (
	"github.com/ludo-technologies/grove/python/ast"
	"github.com/onohiroki/go-mrbc/bytecode"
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
	if len(def.DecoratorList) > 0 {
		if !inClass || len(def.DecoratorList) != 1 {
			c.failNode(def, "decorators are not implemented yet")
			return
		}
		name, ok := def.DecoratorList[0].(*ast.Name)
		if !ok {
			c.failNode(def, "decorators are not implemented yet")
			return
		}
		switch name.Id {
		case "staticmethod", "classmethod", "property":
			decorator = name.Id
		default:
			c.failNode(def, "decorator @%s is not implemented yet", name.Id)
			return
		}
	}
	asStatic := decorator == "staticmethod"
	asClass := decorator == "classmethod"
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
	if asStatic || asClass {
		parent.emit(bytecode.OpLOADSELF, uint32(base))
		parent.emit(bytecode.OpSDEF, uint32(base), parent.sym(rubyName(def.Name)), uint32(index))
		return
	}
	parent.emit(bytecode.OpTDEF, uint32(base), parent.sym(rubyName(def.Name)), uint32(index))
	if !inClass {
		parent.emit(bytecode.OpSETGV, uint32(base), parent.sym(globalName(def.Name)))
		c.info.globals[def.Name] = true
		c.info.funcs[def.Name] = true
	}
}

func (c *Compiler) compileFunction(parent *scope, def *ast.FunctionDef, inClass bool) *bytecode.Irep {
	args := def.Args
	var restParam *ast.Arg
	if args != nil {
		if args.KwArg != nil || len(args.KwOnlyArgs) > 0 {
			c.failNode(def, "keyword-only and **kwargs parameters are not implemented yet")
			return nil
		}
		restParam = args.VarArg
	}
	params, defaults := functionParams(args)
	if len(defaults) > len(params) {
		c.failNode(def, "invalid default argument list")
		return nil
	}

	s := c.newScope(parent, scopeMethod)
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

	paramNames := make(map[string]bool, len(params)+1)
	next := 1
	for _, param := range params {
		if paramNames[param.Arg] {
			c.failNode(def, "duplicate parameter %q", param.Arg)
			return nil
		}
		paramNames[param.Arg] = true
		if err := s.defineLocal(param.Arg, next); err != nil {
			c.failNode(def, "%v", err)
			return nil
		}
		next++
	}
	restSlot := -1
	if restParam != nil {
		restSlot = next
		if restParam.Arg != "" {
			if err := s.defineLocal(restParam.Arg, restSlot); err != nil {
				c.failNode(def, "%v", err)
				return nil
			}
			paramNames[restParam.Arg] = true
		}
		next++
	}
	// Methods and blocks reserve a hidden block register after the parameters.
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

	req := len(params) - len(defaults)
	opt := len(defaults)
	aspec := uint32(req)<<18 | uint32(opt)<<13
	if restSlot >= 0 {
		aspec |= 1 << 12
	}
	s.emit(bytecode.OpENTER, aspec)

	if opt > 0 {
		initLabels := make([]label, opt)
		for i := range initLabels {
			initLabels[i] = s.asm.newLabel()
			s.asm.jmp(initLabels[i])
		}
		end := s.asm.newLabel()
		s.asm.jmp(end)
		for i, defExpr := range defaults {
			param := params[req+i]
			slot, ok := s.locals[param.Arg]
			if !ok {
				c.failNode(def, "unknown parameter %q", param.Arg)
				return nil
			}
			s.asm.bind(initLabels[i])
			dst := s.alloc(1)
			c.compileExpr(s, defExpr, dst)
			s.emitMove(slot, dst)
		}
		s.asm.bind(end)
	}
	if restSlot >= 0 && restParam.Arg != "" {
		reg := s.alloc(1)
		c.emitPyCall(s, "tuple", []int{restSlot}, reg)
		s.emitMove(restSlot, reg)
	}

	for _, stmt := range def.Body {
		c.compileStmt(s, stmt)
	}
	if c.err == nil {
		s.emit(bytecode.OpRETNIL)
	}
	if err := s.finish(); err != nil {
		c.failNode(def, "%v", err)
		return nil
	}
	return s.irep
}

func (c *Compiler) compileClassDef(parent *scope, def *ast.ClassDef) {
	if len(def.Keywords) > 0 {
		c.failNode(def, "class keywords (metaclasses) are not implemented yet")
		return
	}
	if len(def.DecoratorList) > 0 {
		c.failNode(def, "decorators are not implemented yet")
		return
	}
	if len(def.Bases) > 1 {
		c.failNode(def, "multiple inheritance is not implemented yet")
		return
	}

	base := parent.alloc(2)
	parent.emit(bytecode.OpLOADNIL, uint32(base))
	if len(def.Bases) == 1 {
		if name, ok := def.Bases[0].(*ast.Name); ok && name.Id == "object" {
			parent.emit(bytecode.OpLOADNIL, uint32(base+1))
		} else {
			c.compileExpr(parent, def.Bases[0], base+1)
		}
	} else {
		parent.emit(bytecode.OpLOADNIL, uint32(base+1))
	}
	parent.emit(bytecode.OpCLASS, uint32(base), parent.sym(def.Name))

	child := c.compileClassBody(parent, def)
	if child == nil {
		return
	}
	index := parent.irep.AddChild(child)
	parent.emit(bytecode.OpEXEC, uint32(base), uint32(index))
	parent.emit(bytecode.OpSETGV, uint32(base), parent.sym(globalName(def.Name)))
	c.info.globals[def.Name] = true
	c.info.classes[def.Name] = true
}

func (c *Compiler) compileClassBody(parent *scope, def *ast.ClassDef) *bytecode.Irep {
	s := c.newScope(parent, scopeClass)
	s.nlocals = 1
	s.sp = 1
	s.maxsp = 1
	s.selfName = "self"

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
			s.emit(bytecode.OpLOADSYM, uint32(base+1+i), s.sym(rubyName(name)))
		}
		s.emit(bytecode.OpSEND, uint32(base), s.sym("attr_accessor"), uint32(len(names)))
	}

	for _, stmt := range def.Body {
		switch st := stmt.(type) {
		case *ast.FunctionDef:
			c.compileFunctionDef(s, st, true)
		case *ast.Assign:
			value := s.alloc(1)
			c.compileExpr(s, st.Value, value)
			for _, target := range st.Targets {
				name, ok := target.(*ast.Name)
				if !ok {
					c.failNode(target, "unsupported class attribute target %T", target)
					return nil
				}
				s.emit(bytecode.OpSETIV, uint32(value), s.sym(ivarName(name.Id)))
			}
		case *ast.AnnAssign:
			if st.Value != nil {
				name, ok := st.Target.(*ast.Name)
				if !ok {
					c.failNode(st.Target, "unsupported class attribute target %T", st.Target)
					return nil
				}
				value := s.alloc(1)
				c.compileExpr(s, st.Value, value)
				s.emit(bytecode.OpSETIV, uint32(value), s.sym(ivarName(name.Id)))
			}
		case *ast.Pass:
		case *ast.ExprStmt:
			if _, ok := st.Value.(*ast.Constant); !ok {
				c.compileStmt(s, stmt)
			}
		default:
			c.failNode(stmt, "class body statement %T is not implemented yet", stmt)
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
			}
		}
	}
	stmts(body)
	return names
}

func firstComponent(name string) string {
	for i := 0; i < len(name); i++ {
		if name[i] == '.' {
			return name[:i]
		}
	}
	return name
}
