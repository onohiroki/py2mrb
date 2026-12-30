package compiler

import (
	"strings"

	"github.com/ludo-technologies/grove/python/ast"
	"github.com/onohiroki/go-mrbc/bytecode"
)

func (c *Compiler) compileStmt(s *scope, stmt ast.Stmt) {
	if c.err != nil || stmt == nil {
		return
	}
	s.markLine(stmt.Pos())
	if s.hasFrame && c.opts.DebugInfo {
		if pos := stmt.Pos(); pos.Line > 0 {
			lineReg := s.alloc(1)
			c.compileInteger(s, lineReg, int64(pos.Line))
			out := s.alloc(1)
			c.emitModuleCall(s, "PyCall", "set_line", []int{lineReg}, out)
		}
	}
	sp0 := s.sp
	defer func() {
		s.sp = sp0
		if s.sp < s.nlocals {
			s.sp = s.nlocals
		}
	}()

	switch st := stmt.(type) {
	case *ast.ExprStmt:
		if _, ok := st.Value.(*ast.Constant); ok {
			return
		}
		dst := s.alloc(1)
		c.compileExpr(s, st.Value, dst)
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
	case *ast.AugAssign:
		c.compileAugAssign(s, st)
	case *ast.If:
		c.compileIf(s, st)
	case *ast.While:
		c.compileWhile(s, st)
	case *ast.For:
		c.compileFor(s, st)
	case *ast.Break:
		if len(s.loops) == 0 {
			c.failNode(st, "break outside loop")
			return
		}
		loop := s.loops[len(s.loops)-1]
		c.emitUnwind(s, loop.ensureDepth)
		s.asm.jmp(loop.breakTarget)
	case *ast.Continue:
		if len(s.loops) == 0 {
			c.failNode(st, "continue outside loop")
			return
		}
		loop := s.loops[len(s.loops)-1]
		c.emitUnwind(s, loop.ensureDepth)
		s.asm.jmp(loop.continueTarget)
	case *ast.Pass:
	case *ast.Return:
		if s.kind != scopeMethod {
			c.failNode(st, "return outside function")
			return
		}
		dst := s.alloc(1)
		if st.Value != nil {
			c.compileExpr(s, st.Value, dst)
		} else {
			s.emit(bytecode.OpLOADNIL, uint32(dst))
		}
		if s.kind == scopeMethod && s.methodName == "__init__" {
			c.emitInitReturnCheck(s, dst)
		}
		c.emitUnwind(s, 0)
		if s.generator {
			out := s.alloc(1)
			c.emitModuleCall(s, "PyCall", "generator_return", []int{dst}, out)
			return
		}
		if s.hasFrame {
			out := s.alloc(1)
			c.emitModuleCall(s, "PyCall", "pop_frame", []int{}, out)
		}
		s.emit(bytecode.OpRETURN, uint32(dst))
	case *ast.FunctionDef:
		c.compileFunctionDef(s, st, s.kind == scopeClass)
	case *ast.ClassDef:
		c.compileClassDef(s, st)
	case *ast.Global:
		// Binding decisions were made during local collection.
	case *ast.Nonlocal:
		// Binding decisions were made during local collection.
	case *ast.Delete:
		for _, target := range st.Targets {
			c.deleteTarget(s, target)
		}
	case *ast.Assert:
		c.compileAssert(s, st)
	case *ast.Raise:
		c.compileRaise(s, st)
	case *ast.Import:
		c.compileImport(s, st)
	case *ast.ImportFrom:
		c.compileImportFrom(s, st)
	case *ast.Try:
		c.compileTry(s, st)
	case *ast.TryStar:
		c.failNode(st, "except* is not implemented yet")
	case *ast.With:
		c.compileWith(s, st, 0)
	case *ast.Match:
		c.compileMatch(s, st)
	case *ast.AsyncFunctionDef, *ast.AsyncFor, *ast.AsyncWith:
		c.failNode(st, "async is not supported")
	case *ast.TypeAlias:
		c.failNode(st, "type alias is not implemented yet")
	default:
		c.failNode(st, "unsupported statement %T", stmt)
	}
}

func isBoolExpr(expr ast.Expr) bool {
	switch e := expr.(type) {
	case *ast.Compare:
		return true
	case *ast.UnaryOp:
		return e.Op == ast.Not
	case *ast.Constant:
		_, ok := e.Value.(bool)
		return ok
	}
	return false
}

func (c *Compiler) compileCondJump(s *scope, expr ast.Expr, falseLabel label) {
	test := s.alloc(1)
	c.compileExpr(s, expr, test)
	if isBoolExpr(expr) {
		s.asm.jmpIf(bytecode.OpJMPNOT, test, falseLabel)
		return
	}
	truth := s.alloc(1)
	c.emitTruthy(s, test, truth)
	s.asm.jmpIf(bytecode.OpJMPNOT, truth, falseLabel)
}

func (c *Compiler) compileIf(s *scope, e *ast.If) {
	elseLabel := s.asm.newLabel()
	endLabel := s.asm.newLabel()
	c.compileCondJump(s, e.Test, elseLabel)
	s.condDepth++
	for _, stmt := range e.Body {
		c.compileStmt(s, stmt)
	}
	s.condDepth--
	s.asm.jmp(endLabel)
	s.asm.bind(elseLabel)
	s.condDepth++
	for _, stmt := range e.OrElse {
		c.compileStmt(s, stmt)
	}
	s.condDepth--
	s.asm.bind(endLabel)
}

func (c *Compiler) compileWhile(s *scope, e *ast.While) {
	start := s.asm.newLabel()
	loopEnd := s.asm.newLabel()
	after := s.asm.newLabel()
	s.asm.bind(start)
	c.compileCondJump(s, e.Test, loopEnd)
	breakTarget := after
	if len(e.OrElse) == 0 {
		breakTarget = loopEnd
	}
	s.loops = append(s.loops, loopInfo{breakTarget: breakTarget, continueTarget: start, ensureDepth: s.ensureDepth})
	s.condDepth++
	for _, stmt := range e.Body {
		c.compileStmt(s, stmt)
	}
	s.condDepth--
	s.loops = s.loops[:len(s.loops)-1]
	s.asm.jmp(start)
	s.asm.bind(loopEnd)
	if len(e.OrElse) > 0 {
		s.condDepth++
		for _, stmt := range e.OrElse {
			c.compileStmt(s, stmt)
		}
		s.condDepth--
		s.asm.bind(after)
	}
}

func (c *Compiler) compileFor(s *scope, e *ast.For) {
	if call, ok := e.Iter.(*ast.Call); ok {
		if name, ok := call.Func.(*ast.Name); ok {
			_, isLocal := s.locals[name.Id]
			if !isLocal && !s.info.globals[name.Id] && name.Id == "range" && c.isBuiltin("range") && len(call.Keywords) == 0 {
				if _, isAlias := s.aliasTarget(name.Id); !isAlias {
					hasStarred := false
					for _, arg := range call.Args {
						if _, ok := arg.(*ast.Starred); ok {
							hasStarred = true
							break
						}
					}
					if !hasStarred && len(call.Args) >= 1 && len(call.Args) <= 3 {
						c.compileRangeFor(s, e, call.Args)
						return
					}
				}
			}
		}
	}

	iterable := s.alloc(1)
	c.compileExpr(s, e.Iter, iterable)
	iterator := s.alloc(1)
	c.emitPyCall(s, "iter", []int{iterable}, iterator)

	start := s.asm.newLabel()
	loopEnd := s.asm.newLabel()
	after := s.asm.newLabel()
	pair := s.alloc(1)
	s.emit(bytecode.OpARRAY, uint32(pair), 0)
	one := s.alloc(1)
	s.emit(bytecode.OpLOADI_1, uint32(one))
	s.asm.bind(start)
	has := s.alloc(1)
	c.emitModuleCall(s, "PyCall", "next_item", []int{iterator, pair}, has)
	s.asm.jmpIf(bytecode.OpJMPNOT, has, loopEnd)
	item := s.alloc(1)
	c.emitPyCall(s, "getitem", []int{pair, one}, item)
	c.assignTarget(s, e.Target, item, false)

	breakTarget := after
	if len(e.OrElse) == 0 {
		breakTarget = loopEnd
	}
	s.loops = append(s.loops, loopInfo{breakTarget: breakTarget, continueTarget: start, ensureDepth: s.ensureDepth})
	s.condDepth++
	for _, stmt := range e.Body {
		c.compileStmt(s, stmt)
	}
	s.condDepth--
	s.loops = s.loops[:len(s.loops)-1]
	s.asm.jmp(start)
	s.asm.bind(loopEnd)
	if len(e.OrElse) > 0 {
		s.condDepth++
		for _, stmt := range e.OrElse {
			c.compileStmt(s, stmt)
		}
		s.condDepth--
		s.asm.bind(after)
	}
}

func (c *Compiler) compileRangeFor(s *scope, e *ast.For, args []ast.Expr) {
	argRegs := make([]int, len(args))
	for i, a := range args {
		argRegs[i] = s.alloc(1)
		c.compileExpr(s, a, argRegs[i])
	}
	rangeObj := s.alloc(1)
	base := s.alloc(1 + len(argRegs))
	c.loadPyModule(s, base)
	for i, r := range argRegs {
		s.emitMove(base+1+i, r)
	}
	s.emit(bytecode.OpSEND, uint32(base), s.sym("range"), uint32(len(argRegs)))
	s.emitMove(rangeObj, base)

	parts := s.alloc(1)
	c.emitModuleCall(s, "PyCall", "range_parts", []int{rangeObj}, parts)
	zero := s.alloc(1)
	s.emit(bytecode.OpLOADI_0, uint32(zero))
	one := s.alloc(1)
	s.emit(bytecode.OpLOADI_1, uint32(one))
	two := s.alloc(1)
	c.compileInteger(s, two, 2)

	startVal := s.alloc(1)
	stopVal := s.alloc(1)
	stepVal := s.alloc(1)
	c.emitPyCall(s, "getitem", []int{parts, zero}, startVal)
	c.emitPyCall(s, "getitem", []int{parts, one}, stopVal)
	c.emitPyCall(s, "getitem", []int{parts, two}, stepVal)

	item := s.alloc(1)
	s.emitMove(item, startVal)

	loopStart := s.asm.newLabel()
	loopEnd := s.asm.newLabel()
	after := s.asm.newLabel()
	contLabel := s.asm.newLabel()
	posCond := s.asm.newLabel()
	negCond := s.asm.newLabel()
	bodyLabel := s.asm.newLabel()

	s.asm.bind(loopStart)
	// if step > 0 goto posCond else goto negCond
	stepPos := s.alloc(2)
	s.emitMove(stepPos, stepVal)
	s.emit(bytecode.OpLOADI_0, uint32(stepPos+1))
	s.emit(bytecode.OpGT, uint32(stepPos))
	s.asm.jmpIf(bytecode.OpJMPIF, stepPos, posCond)
	s.asm.jmp(negCond)

	s.asm.bind(posCond)
	cond := s.alloc(2)
	s.emitMove(cond, item)
	s.emitMove(cond+1, stopVal)
	s.emit(bytecode.OpLT, uint32(cond))
	s.asm.jmpIf(bytecode.OpJMPNOT, cond, loopEnd)
	s.asm.jmp(bodyLabel)

	s.asm.bind(negCond)
	cond2 := s.alloc(2)
	s.emitMove(cond2, item)
	s.emitMove(cond2+1, stopVal)
	s.emit(bytecode.OpGT, uint32(cond2))
	s.asm.jmpIf(bytecode.OpJMPNOT, cond2, loopEnd)

	s.asm.bind(bodyLabel)
	c.assignTarget(s, e.Target, item, false)

	breakTarget := after
	if len(e.OrElse) == 0 {
		breakTarget = loopEnd
	}
	s.loops = append(s.loops, loopInfo{breakTarget: breakTarget, continueTarget: contLabel, ensureDepth: s.ensureDepth})
	s.condDepth++
	for _, stmt := range e.Body {
		c.compileStmt(s, stmt)
	}
	s.condDepth--
	s.loops = s.loops[:len(s.loops)-1]

	s.asm.bind(contLabel)
	incr := s.alloc(2)
	s.emitMove(incr, item)
	s.emitMove(incr+1, stepVal)
	s.emit(bytecode.OpADD, uint32(incr))
	s.emitMove(item, incr)
	s.asm.jmp(loopStart)

	s.asm.bind(loopEnd)
	if len(e.OrElse) > 0 {
		s.condDepth++
		for _, stmt := range e.OrElse {
			c.compileStmt(s, stmt)
		}
		s.condDepth--
		s.asm.bind(after)
	}
}

func (c *Compiler) compileAugAssign(s *scope, e *ast.AugAssign) {
	method := pyBinMethod(e.Op)
	if method == "" {
		c.failNode(e, "unsupported augmented operator %s", e.Op)
		return
	}
	method = "i" + method
	if name, ok := e.Target.(*ast.Name); ok {
		current := s.alloc(1)
		c.compileName(s, name.Id, current)
		value := s.alloc(1)
		c.compileExpr(s, e.Value, value)
		result := s.alloc(1)
		c.emitPyCall(s, method, []int{current, value}, result)
		c.assignTarget(s, e.Target, result, false)
		return
	}
	// Attribute and subscript targets are evaluated again for the store. This
	// is correct for side-effect-free receivers and documented otherwise.
	current := s.alloc(1)
	c.compileExpr(s, e.Target, current)
	value := s.alloc(1)
	c.compileExpr(s, e.Value, value)
	result := s.alloc(1)
	c.emitPyCall(s, method, []int{current, value}, result)
	c.assignTarget(s, e.Target, result, false)
}

func (c *Compiler) assignTarget(s *scope, target ast.Expr, value int, inClass bool) {
	switch t := target.(type) {
	case *ast.Name:
		if s.nonlocalNames[t.Id] {
			if slot, level, ok := s.resolveUpvarAny(t.Id); ok {
				s.emit(bytecode.OpSETUPVAR, uint32(value), uint32(slot), uint32(level))
				return
			}
			c.failNode(t, "cannot resolve nonlocal %q", t.Id)
			return
		}
		if slot, ok := s.locals[t.Id]; ok {
			s.emitMove(slot, value)
			if s.condDepth == 0 {
				s.boundLocals[t.Id] = true
			}
			return
		}
		if s.globalNames[t.Id] || s.kind == scopeTop || s.kind == scopeClass || s.info.globals[t.Id] {
			if s.kind == scopeClass && !s.info.globals[t.Id] {
				s.emit(bytecode.OpSETIV, uint32(value), s.sym("@"+t.Id))
				return
			}
			s.emit(bytecode.OpSETGV, uint32(value), s.sym(s.globalName(t.Id)))
			if s.kind == scopeTop {
				s.info.globals[t.Id] = true
			}
			return
		}
		// A new local introduced by a nested binding form.
		if err := s.defineLocal(t.Id, s.sp); err != nil {
			c.failNode(t, "%v", err)
			return
		}
		s.emitMove(s.locals[t.Id], value)
		if s.condDepth == 0 {
			s.boundLocals[t.Id] = true
		}
	case *ast.Attribute:
		if name, ok := t.Value.(*ast.Name); ok {
			if target, ok := s.aliasTarget(name.Id); ok {
				if !target.globals[t.Attr] {
					c.failNode(t, "module %q attribute %q is not assignable", target.Name, t.Attr)
					return
				}
				s.emit(bytecode.OpSETGV, uint32(value), s.sym(target.globalName(t.Attr)))
				return
			}
		}
		if s.isSelfExpr(t.Value) && s.kind == scopeMethod {
			s.emit(bytecode.OpSETIV, uint32(value), s.sym("@"+t.Attr))
			return
		}
		obj := s.alloc(1)
		c.compileExpr(s, t.Value, obj)
		name := s.alloc(1)
		c.compileStringLiteral(s, name, t.Attr)
		c.emitPyCall(s, "setattr", []int{obj, name, value}, value)
	case *ast.Subscript:
		obj := s.alloc(1)
		c.compileExpr(s, t.Value, obj)
		var index int
		if slice, ok := t.Slice.(*ast.Slice); ok {
			index = s.alloc(1)
			c.compileSlice(s, slice, index)
		} else {
			index = s.alloc(1)
			c.compileExpr(s, t.Slice, index)
		}
		c.emitPyCall(s, "setitem", []int{obj, index, value}, value)
	case *ast.Tuple:
		c.assignSequence(s, t.Elts, value)
	case *ast.List:
		c.assignSequence(s, t.Elts, value)
	case *ast.Starred:
		c.failNode(t, "starred assignment is not implemented yet")
	default:
		c.failNode(t, "unsupported assignment target %T", target)
	}
}

func (c *Compiler) assignSequence(s *scope, targets []ast.Expr, value int) {
	starIndex := -1
	for i, target := range targets {
		if _, ok := target.(*ast.Starred); ok {
			if starIndex >= 0 {
				c.failNode(target, "multiple starred expressions in assignment")
				return
			}
			starIndex = i
		}
	}
	sequence := s.alloc(1)
	c.emitPyCall(s, "list", []int{value}, sequence)
	length := s.alloc(1)
	c.emitPyCall(s, "len", []int{sequence}, length)
	if starIndex < 0 {
		pair := s.alloc(2)
		c.compileInteger(s, pair, int64(len(targets)))
		s.emitMove(pair+1, length)
		s.emit(bytecode.OpEQ, uint32(pair))
		ok := s.asm.newLabel()
		s.asm.jmpIf(bytecode.OpJMPIF, pair, ok)
		c.emitRaise(s, "ValueError", "not enough values to unpack")
		s.asm.bind(ok)
		for i, target := range targets {
			item := s.alloc(1)
			c.emitPyCall(s, "getitem", []int{sequence, c.intReg(s, int64(i))}, item)
			c.assignTarget(s, target, item, false)
		}
		return
	}
	before := starIndex
	after := len(targets) - starIndex - 1
	enough := s.asm.newLabel()
	if before+after > 0 {
		minimum := c.intReg(s, int64(before+after))
		pair := s.alloc(2)
		s.emitMove(pair, length)
		s.emitMove(pair+1, minimum)
		s.emit(bytecode.OpGE, uint32(pair))
		s.asm.jmpIf(bytecode.OpJMPIF, pair, enough)
		c.emitRaise(s, "ValueError", "not enough values to unpack")
		s.asm.bind(enough)
	}
	for i := 0; i < before; i++ {
		item := s.alloc(1)
		c.emitPyCall(s, "getitem", []int{sequence, c.intReg(s, int64(i))}, item)
		c.assignTarget(s, targets[i], item, false)
	}
	starTarget := targets[starIndex].(*ast.Starred).Value
	part := s.alloc(1)
	c.emitModuleCall(s, "PyLiteralHelper", "star_slice", []int{sequence, c.intReg(s, int64(before)), c.intReg(s, int64(after))}, part)
	c.assignTarget(s, starTarget, part, false)
	for j := 0; j < after; j++ {
		item := s.alloc(1)
		c.emitModuleCall(s, "PyLiteralHelper", "from_end", []int{sequence, c.intReg(s, int64(after-j))}, item)
		c.assignTarget(s, targets[starIndex+1+j], item, false)
	}
}

func (c *Compiler) intReg(s *scope, value int64) int {
	reg := s.alloc(1)
	c.compileInteger(s, reg, value)
	return reg
}

func (c *Compiler) deleteTarget(s *scope, target ast.Expr) {
	switch t := target.(type) {
	case *ast.Name:
		if slot, ok := s.locals[t.Id]; ok {
			current := s.alloc(1)
			s.emitMove(current, slot)
			c.emitAssertDefined(s, current, t.Id)
			c.loadUndefined(s, slot)
			return
		}
		if slot, level, ok := s.resolveUpvarAny(t.Id); ok {
			current := s.alloc(1)
			s.emit(bytecode.OpGETUPVAR, uint32(current), uint32(slot), uint32(level))
			c.emitAssertDefined(s, current, t.Id)
			undefined := s.alloc(1)
			c.loadUndefined(s, undefined)
			s.emit(bytecode.OpSETUPVAR, uint32(undefined), uint32(slot), uint32(level))
			return
		}
		current := s.alloc(1)
		s.emit(bytecode.OpGETGV, uint32(current), s.sym(s.globalName(t.Id)))
		c.emitAssertDefined(s, current, t.Id)
		undefined := s.alloc(1)
		c.loadUndefined(s, undefined)
		s.emit(bytecode.OpSETGV, uint32(undefined), s.sym(s.globalName(t.Id)))
	case *ast.Subscript:
		obj := s.alloc(1)
		c.compileExpr(s, t.Value, obj)
		index := s.alloc(1)
		if slice, ok := t.Slice.(*ast.Slice); ok {
			c.compileSlice(s, slice, index)
		} else {
			c.compileExpr(s, t.Slice, index)
		}
		dst := s.alloc(1)
		c.emitPyCall(s, "delitem", []int{obj, index}, dst)
	case *ast.Tuple:
		for _, item := range t.Elts {
			c.deleteTarget(s, item)
		}
	case *ast.Attribute:
		obj := s.alloc(1)
		c.compileExpr(s, t.Value, obj)
		name := s.alloc(1)
		c.compileStringLiteral(s, name, t.Attr)
		dst := s.alloc(1)
		c.emitPyCall(s, "delattr", []int{obj, name}, dst)
	default:
		c.failNode(t, "unsupported del target %T", target)
	}
}

func (s *scope) allocNil() int {
	reg := s.alloc(1)
	s.emit(bytecode.OpLOADNIL, uint32(reg))
	return reg
}

func (c *Compiler) compileAssert(s *scope, e *ast.Assert) {
	test := s.alloc(1)
	c.compileExpr(s, e.Test, test)
	truth := s.alloc(1)
	c.emitTruthy(s, test, truth)
	ok := s.asm.newLabel()
	s.asm.jmpIf(bytecode.OpJMPIF, truth, ok)
	dst := s.alloc(1)
	if e.Msg != nil {
		c.compileExpr(s, e.Msg, dst)
	} else {
		s.emit(bytecode.OpLOADNIL, uint32(dst))
	}
	c.emitPyCall(s, "assertion", []int{dst}, dst)
	s.asm.bind(ok)
}

func (c *Compiler) emitUnwind(s *scope, minDepth int) {
	maxD := minDepth - 1
	for _, fb := range s.finallyStack {
		if fb.depth > maxD {
			maxD = fb.depth
		}
	}
	for _, wm := range s.withManagers {
		if wm.depth > maxD {
			maxD = wm.depth
		}
	}
	for d := maxD; d >= minDepth; d-- {
		for i := len(s.withManagers) - 1; i >= 0; i-- {
			wm := s.withManagers[i]
			if wm.depth != d {
				continue
			}
			skip := s.asm.newLabel()
			s.asm.jmpIf(bytecode.OpJMPIF, wm.exited, skip)
			s.emit(bytecode.OpLOADTRUE, uint32(wm.exited))
			nilReg := s.allocNil()
			suppressed := s.alloc(1)
			c.emitPyCall(s, "exit", []int{wm.reg, nilReg}, suppressed)
			s.asm.bind(skip)
		}
		var fbs []finallyBlock
		for i := len(s.finallyStack) - 1; i >= 0; i-- {
			if s.finallyStack[i].depth == d {
				fbs = append(fbs, s.finallyStack[i])
			}
		}
		if len(fbs) > 0 {
			oldFinally := s.finallyStack
			kept := make([]finallyBlock, 0, len(oldFinally))
			for _, fb := range oldFinally {
				if fb.depth < minDepth {
					kept = append(kept, fb)
				}
			}
			s.finallyStack = kept
			for _, fb := range fbs {
				if fb.executed >= 0 {
					skip := s.asm.newLabel()
					s.asm.jmpIf(bytecode.OpJMPIF, fb.executed, skip)
					s.emit(bytecode.OpLOADTRUE, uint32(fb.executed))
					for _, stmt := range fb.body {
						c.compileStmt(s, stmt)
					}
					s.asm.bind(skip)
				} else {
					for _, stmt := range fb.body {
						c.compileStmt(s, stmt)
					}
				}
			}
			s.finallyStack = oldFinally
		}
	}
}

func (c *Compiler) compileWith(s *scope, e *ast.With, index int) {
	if index >= len(e.Items) {
		for _, stmt := range e.Body {
			c.compileStmt(s, stmt)
		}
		return
	}
	item := e.Items[index]
	manager := s.alloc(1)
	c.compileExpr(s, item.ContextExpr, manager)
	entered := s.alloc(1)
	c.emitPyCall(s, "enter", []int{manager}, entered)
	if item.OptionalVars != nil {
		c.assignTarget(s, item.OptionalVars, entered, false)
	}

	exited := s.alloc(1)
	s.emit(bytecode.OpLOADFALSE, uint32(exited))

	begin := s.asm.newLabel()
	after := s.asm.newLabel()
	done := s.asm.newLabel()
	s.asm.bind(begin)
	s.asm.addCatch(bytecode.CatchEnsure, begin, after, after)
	s.ensureDepth++
	s.withManagers = append(s.withManagers, withManager{reg: manager, exited: exited, depth: s.ensureDepth - 1})
	c.compileWith(s, e, index+1)
	s.withManagers = s.withManagers[:len(s.withManagers)-1]
	s.ensureDepth--
	s.asm.bind(after)
	exc := s.alloc(1)
	s.emit(bytecode.OpEXCEPT, uint32(exc))
	reraise := s.asm.newLabel()
	s.asm.jmpIf(bytecode.OpJMPIF, exited, reraise)
	s.emit(bytecode.OpLOADTRUE, uint32(exited))
	suppressed := s.alloc(1)
	c.emitPyCall(s, "exit", []int{manager, exc}, suppressed)
	s.asm.jmpIf(bytecode.OpJMPIF, suppressed, done)
	s.asm.bind(reraise)
	s.emit(bytecode.OpRAISEIF, uint32(exc))
	s.asm.bind(done)
}

func (c *Compiler) compileRaise(s *scope, e *ast.Raise) {
	if e.Exc == nil {
		dst := s.alloc(1)
		c.emitPyCall(s, "reraise", nil, dst)
		return
	}
	exc := s.alloc(1)
	c.compileExpr(s, e.Exc, exc)
	if e.Cause != nil {
		cause := s.alloc(1)
		c.compileExpr(s, e.Cause, cause)
		dst := s.alloc(1)
		c.emitModuleCall(s, "PyCall", "raise_from", []int{exc, cause}, dst)
		return
	}
	dst := s.alloc(1)
	c.emitPyCall(s, "raise_", []int{exc}, dst)
}

func (c *Compiler) compileMatch(s *scope, e *ast.Match) {
	subject := s.alloc(1)
	c.compileExpr(s, e.Subject, subject)
	end := s.asm.newLabel()
	for _, clause := range e.Cases {
		next := s.asm.newLabel()
		c.compilePattern(s, clause.Pattern, subject, next)
		if clause.Guard != nil {
			guard := s.alloc(1)
			c.compileExpr(s, clause.Guard, guard)
			truth := s.alloc(1)
			c.emitTruthy(s, guard, truth)
			s.asm.jmpIf(bytecode.OpJMPNOT, truth, next)
		}
		for _, stmt := range clause.Body {
			c.compileStmt(s, stmt)
		}
		s.asm.jmp(end)
		s.asm.bind(next)
	}
	s.asm.bind(end)
}

func (c *Compiler) compilePattern(s *scope, pattern ast.Pattern, subject int, fail label) {
	if c.err != nil || pattern == nil {
		return
	}
	switch p := pattern.(type) {
	case *ast.MatchAs:
		if p.Pattern != nil {
			c.compilePattern(s, p.Pattern, subject, fail)
		}
		if p.Name != "" && p.Name != "_" {
			c.assignTarget(s, &ast.Name{Base: p.Base, Id: p.Name}, subject, false)
		}
	case *ast.MatchValue:
		value := s.alloc(1)
		c.compileExpr(s, p.Value, value)
		ok := s.alloc(1)
		c.emitPyCall(s, "eq", []int{subject, value}, ok)
		s.asm.jmpIf(bytecode.OpJMPNOT, ok, fail)
	case *ast.MatchSingleton:
		value := s.alloc(1)
		if p.Value == nil {
			s.emit(bytecode.OpLOADNIL, uint32(value))
		} else if b, ok := p.Value.(bool); ok && b {
			s.emit(bytecode.OpLOADTRUE, uint32(value))
		} else if b, ok := p.Value.(bool); ok && !b {
			s.emit(bytecode.OpLOADFALSE, uint32(value))
		} else {
			c.failNode(p, "unsupported singleton pattern %T", p.Value)
			return
		}
		ok := s.alloc(1)
		c.emitPyCall(s, "is_", []int{subject, value}, ok)
		s.asm.jmpIf(bytecode.OpJMPNOT, ok, fail)
	case *ast.MatchSequence:
		for _, item := range p.Patterns {
			if _, ok := item.(*ast.MatchStar); ok {
				c.failNode(item, "sequence rest patterns are not implemented yet")
				return
			}
		}
		seq := s.alloc(1)
		c.emitPyCall(s, "is_sequence", []int{subject}, seq)
		s.asm.jmpIf(bytecode.OpJMPNOT, seq, fail)
		length := s.alloc(1)
		c.emitPyCall(s, "len", []int{subject}, length)
		want := c.intReg(s, int64(len(p.Patterns)))
		ok := s.alloc(1)
		c.emitPyCall(s, "eq", []int{length, want}, ok)
		s.asm.jmpIf(bytecode.OpJMPNOT, ok, fail)
		for i, item := range p.Patterns {
			value := s.alloc(1)
			c.emitPyCall(s, "getitem", []int{subject, c.intReg(s, int64(i))}, value)
			c.compilePattern(s, item, value, fail)
		}
	case *ast.MatchMapping:
		mapping := s.alloc(1)
		c.emitPyCall(s, "is_mapping", []int{subject}, mapping)
		s.asm.jmpIf(bytecode.OpJMPNOT, mapping, fail)
		for i, keyExpr := range p.Keys {
			key := s.alloc(1)
			c.compileExpr(s, keyExpr, key)
			has := s.alloc(1)
			c.emitPyCall(s, "contains", []int{key, subject}, has)
			s.asm.jmpIf(bytecode.OpJMPNOT, has, fail)
			value := s.alloc(1)
			c.emitPyCall(s, "getitem", []int{subject, key}, value)
			c.compilePattern(s, p.Patterns[i], value, fail)
		}
		if p.Rest != "" {
			c.failNode(p, "mapping rest patterns are not implemented yet")
		}
	case *ast.MatchClass:
		if len(p.Patterns) > 0 {
			c.failNode(p, "positional class patterns are not implemented yet")
			return
		}
		klass := s.alloc(1)
		c.compileExpr(s, p.Cls, klass)
		ok := s.alloc(1)
		c.emitPyCall(s, "isinstance", []int{subject, klass}, ok)
		s.asm.jmpIf(bytecode.OpJMPNOT, ok, fail)
		for i, attr := range p.KwdAttrs {
			name := s.alloc(1)
			c.compileStringLiteral(s, name, attr)
			value := s.alloc(1)
			c.emitPyCall(s, "getattr", []int{subject, name}, value)
			c.compilePattern(s, p.KwdPatterns[i], value, fail)
		}
	case *ast.MatchOr:
		success := s.asm.newLabel()
		for _, item := range p.Patterns {
			tryFail := s.asm.newLabel()
			c.compilePattern(s, item, subject, tryFail)
			s.asm.jmp(success)
			s.asm.bind(tryFail)
		}
		s.asm.jmp(fail)
		s.asm.bind(success)
	case *ast.MatchStar:
		c.failNode(p, "star patterns are not supported here")
	default:
		c.failNode(p, "unsupported pattern %T", pattern)
	}
}
func (c *Compiler) compileTry(s *scope, e *ast.Try) {
	hasHandlers := len(e.Handlers) > 0
	hasFinally := len(e.FinalBody) > 0
	if !hasHandlers && !hasFinally {
		for _, stmt := range e.Body {
			c.compileStmt(s, stmt)
		}
		return
	}

	depth := s.alloc(1)
	c.emitModuleCall(s, "PyCall", "frame_depth", []int{}, depth)
	excDepth := s.alloc(1)
	c.emitModuleCall(s, "PyCall", "exception_depth", []int{}, excDepth)
	beginLabel := s.asm.newLabel()
	after := s.asm.newLabel()
	s.emit(bytecode.OpNOP)
	s.asm.bind(beginLabel)

	var rescueEnd, rescueTarget label
	finallyExecuted := -1
	if hasFinally {
		finallyExecuted = s.alloc(1)
		s.emit(bytecode.OpLOADFALSE, uint32(finallyExecuted))
		s.asm.addCatch(bytecode.CatchEnsure, beginLabel, after, after)
		s.ensureDepth++
		s.finallyStack = append(s.finallyStack, finallyBlock{body: e.FinalBody, depth: s.ensureDepth - 1, executed: finallyExecuted})
	}
	if hasHandlers {
		rescueEnd = s.asm.newLabel()
		rescueTarget = s.asm.newLabel()
		s.asm.addCatch(bytecode.CatchRescue, beginLabel, rescueEnd, rescueTarget)
	}

	for _, stmt := range e.Body {
		c.compileStmt(s, stmt)
	}

	if hasHandlers {
		s.asm.bind(rescueEnd)
		if len(e.OrElse) > 0 {
			for _, stmt := range e.OrElse {
				c.compileStmt(s, stmt)
			}
		}
		s.asm.jmp(after)
		s.asm.bind(rescueTarget)
		c.compileHandlers(s, e, after, depth, excDepth)
	}

	if hasFinally {
		// leaving protected region
		s.finallyStack = s.finallyStack[:len(s.finallyStack)-1]
		s.ensureDepth--
		s.asm.bind(after)
		exc := s.alloc(1)
		s.emit(bytecode.OpEXCEPT, uint32(exc))
		doneFinally := s.asm.newLabel()
		s.asm.jmpIf(bytecode.OpJMPIF, finallyExecuted, doneFinally)
		s.emit(bytecode.OpLOADTRUE, uint32(finallyExecuted))
		sp := s.sp
		for _, stmt := range e.FinalBody {
			c.compileStmt(s, stmt)
		}
		s.sp = sp
		s.asm.bind(doneFinally)
		s.emit(bytecode.OpRAISEIF, uint32(exc))
	} else {
		s.asm.bind(after)
	}
}

func (c *Compiler) compileHandlers(s *scope, e *ast.Try, after label, depth, excDepth int) {
	exc := s.alloc(1)
	s.emit(bytecode.OpEXCEPT, uint32(exc))
	restoreExc := s.alloc(1)
	c.emitModuleCall(s, "PyCall", "restore_exceptions", []int{excDepth}, restoreExc)
	annotateOut := s.alloc(1)
	c.emitModuleCall(s, "PyCall", "annotate", []int{exc}, annotateOut)
	clearOut := s.alloc(1)
	clearName := s.alloc(1)
	c.compileStringLiteral(s, clearName, s.methodName)
	c.emitModuleCall(s, "PyCall", "clear_to", []int{clearName}, clearOut)
	sp0 := s.sp
	for _, handler := range e.Handlers {
		bodyLabel := s.asm.newLabel()
		nextLabel := s.asm.newLabel()
		if handler.Type == nil {
			s.asm.jmp(bodyLabel)
		} else if tuple, ok := handler.Type.(*ast.Tuple); ok {
			for _, item := range tuple.Elts {
				classReg := s.alloc(1)
				c.compileExpr(s, item, classReg)
				match := s.alloc(1)
				c.emitPyCall(s, "exception_match", []int{exc, classReg}, match)
				s.asm.jmpIf(bytecode.OpJMPIF, match, bodyLabel)
			}
			s.asm.jmp(nextLabel)
		} else {
			classReg := s.alloc(1)
			c.compileExpr(s, handler.Type, classReg)
			match := s.alloc(1)
			c.emitPyCall(s, "exception_match", []int{exc, classReg}, match)
			s.asm.jmpIf(bytecode.OpJMPIF, match, bodyLabel)
			s.asm.jmp(nextLabel)
		}

		s.asm.bind(bodyLabel)
		pushOut := s.alloc(1)
		c.emitModuleCall(s, "PyCall", "push_exception", []int{exc}, pushOut)
		if handler.Name != "" {
			c.assignTarget(s, &ast.Name{Base: handler.Base, Id: handler.Name}, exc, false)
		}
		for _, stmt := range handler.Body {
			c.compileStmt(s, stmt)
		}
		popOut := s.alloc(1)
		c.emitModuleCall(s, "PyCall", "pop_exception", []int{}, popOut)
		if handler.Name != "" {
			// Python 3: unbind except-as name after the handler.
			if slot, ok := s.locals[handler.Name]; ok {
				c.loadUndefined(s, slot)
			} else if s.kind == scopeTop || s.globalNames[handler.Name] {
				undef := s.alloc(1)
				c.loadUndefined(s, undef)
				s.emit(bytecode.OpSETGV, uint32(undef), s.sym(s.globalName(handler.Name)))
			}
		}
		s.asm.jmp(after)
		s.asm.bind(nextLabel)
		s.sp = sp0
	}
	s.emit(bytecode.OpRAISEIF, uint32(exc))
	s.asm.jmp(after)
}

func (c *Compiler) compileImport(s *scope, e *ast.Import) {
	for _, alias := range e.Names {
		parts := strings.Split(alias.Name, ".")
		if len(parts) > 1 {
			if _, ok := c.modules[alias.Name]; ok {
				if alias.AsName != "" {
					s.aliases[alias.AsName] = alias.Name
					continue
				}
				root := parts[0]
				if _, ok := c.modules[root]; ok {
					s.aliases[root] = root
					continue
				}
			}
			nameReg := s.alloc(1)
			c.compileStringLiteral(s, nameReg, alias.Name)
			dst := s.alloc(1)
			if alias.AsName != "" {
				c.emitPyCall(s, "import_module", []int{nameReg}, dst)
				c.assignTarget(s, &ast.Name{Base: alias.Base, Id: alias.AsName}, dst, false)
			} else {
				c.emitPyCall(s, "import_dotted", []int{nameReg}, dst)
				c.assignTarget(s, &ast.Name{Base: alias.Base, Id: parts[0]}, dst, false)
			}
			continue
		}
		module := parts[0]
		if isStdlibModule(module) {
			local := module
			if alias.AsName != "" {
				local = alias.AsName
			}
			nameReg := s.alloc(1)
			c.compileStringLiteral(s, nameReg, module)
			dst := s.alloc(1)
			c.emitPyCall(s, "import_module", []int{nameReg}, dst)
			c.assignTarget(s, &ast.Name{Base: alias.Base, Id: local}, dst, false)
			continue
		}
		if target, ok := c.modules[alias.Name]; ok {
			_ = target
			local := alias.Name
			if alias.AsName != "" {
				local = alias.AsName
			}
			s.aliases[local] = alias.Name
			continue
		}
		local := alias.Name
		if alias.AsName != "" {
			local = alias.AsName
		}
		nameReg := s.alloc(1)
		c.compileStringLiteral(s, nameReg, alias.Name)
		dst := s.alloc(1)
		c.emitPyCall(s, "import_module", []int{nameReg}, dst)
		c.assignTarget(s, &ast.Name{Base: alias.Base, Id: local}, dst, false)
	}
}

func (c *Compiler) compileImportFrom(s *scope, e *ast.ImportFrom) {
	if e.Level != 0 {
		base, err := relativeBase(s.info.Name, s.info.IsPackage, e.Level)
		if err != nil {
			c.failNode(e, "%v", err)
			return
		}
		if e.Module == "" {
			for _, alias := range e.Names {
				local := alias.Name
				if alias.AsName != "" {
					local = alias.AsName
				}
				sub := base
				if sub != "" {
					sub += "."
				}
				sub += alias.Name
				if _, ok := c.modules[sub]; ok {
					s.aliases[local] = sub
					continue
				}
				moduleReg := s.alloc(1)
				c.compileStringLiteral(s, moduleReg, base)
				nameReg := s.alloc(1)
				c.compileStringLiteral(s, nameReg, alias.Name)
				dst := s.alloc(1)
				c.emitPyCall(s, "import_from", []int{moduleReg, nameReg}, dst)
				c.assignTarget(s, &ast.Name{Base: alias.Base, Id: local}, dst, false)
			}
			return
		}
		resolved := base
		if resolved != "" {
			resolved += "."
		}
		resolved += e.Module
		e.Module = resolved
		e.Level = 0
	}
	target := c.modules[e.Module]
	if target == nil {
		moduleReg := s.alloc(1)
		c.compileStringLiteral(s, moduleReg, e.Module)
		for _, alias := range e.Names {
			if alias.Name == "*" {
				exports, ok := stdlibStarExports(e.Module)
				if !ok {
					c.failNode(e, "import * is not implemented yet")
					return
				}
				for _, export := range exports {
					nameReg := s.alloc(1)
					c.compileStringLiteral(s, nameReg, export)
					dst := s.alloc(1)
					c.emitPyCall(s, "import_from", []int{moduleReg, nameReg}, dst)
					c.assignTarget(s, &ast.Name{Base: alias.Base, Id: export}, dst, false)
				}
				continue
			}
			name := alias.Name
			if alias.AsName != "" {
				name = alias.AsName
			}
			nameReg := s.alloc(1)
			c.compileStringLiteral(s, nameReg, alias.Name)
			dst := s.alloc(1)
			c.emitPyCall(s, "import_from", []int{moduleReg, nameReg}, dst)
			c.assignTarget(s, &ast.Name{Base: alias.Base, Id: name}, dst, false)
		}
		return
	}
	for _, alias := range e.Names {
		if alias.Name == "*" {
			for name := range target.funcs {
				dst := s.alloc(1)
				selfReg := s.alloc(1)
				s.emit(bytecode.OpLOADSELF, uint32(selfReg))
				nameReg := s.alloc(1)
				c.compileStringLiteral(s, nameReg, target.funcName(name))
				c.emitPyCall(s, "getmethod", []int{selfReg, nameReg}, dst)
				c.assignTarget(s, &ast.Name{Base: alias.Base, Id: name}, dst, false)
			}
			for name := range target.classes {
				dst := s.alloc(1)
				s.emit(bytecode.OpGETCONST, uint32(dst), s.sym(target.className(name)))
				c.assignTarget(s, &ast.Name{Base: alias.Base, Id: name}, dst, false)
			}
			for name := range target.globals {
				dst := s.alloc(1)
				s.emit(bytecode.OpGETGV, uint32(dst), s.sym(target.globalName(name)))
				c.assignTarget(s, &ast.Name{Base: alias.Base, Id: name}, dst, false)
			}
			continue
		}
		name := alias.Name
		if alias.AsName != "" {
			name = alias.AsName
		}
		dst := s.alloc(1)
		switch {
		case target.funcs[alias.Name]:
			selfReg := s.alloc(1)
			s.emit(bytecode.OpLOADSELF, uint32(selfReg))
			nameReg := s.alloc(1)
			c.compileStringLiteral(s, nameReg, target.funcName(alias.Name))
			c.emitPyCall(s, "getmethod", []int{selfReg, nameReg}, dst)
		case target.classes[alias.Name]:
			s.emit(bytecode.OpGETCONST, uint32(dst), s.sym(target.className(alias.Name)))
		case target.globals[alias.Name]:
			s.emit(bytecode.OpGETGV, uint32(dst), s.sym(target.globalName(alias.Name)))
		default:
			c.failNode(e, "module %q has no attribute %q", e.Module, alias.Name)
			return
		}
		c.assignTarget(s, &ast.Name{Base: alias.Base, Id: name}, dst, false)
	}
}

func stdlibStarExports(module string) ([]string, bool) {
	switch module {
	case "sys":
		return []string{"argv", "exit", "intern", "stdout", "stderr", "stdin", "maxsize",
			"implementation", "version", "version_info", "platform", "byteorder", "path",
			"print_exception", "settrace", "setprofile"}, true
	case "itertools":
		return []string{"chain", "combinations", "count", "dropwhile", "islice",
			"permutations", "product", "repeat", "starmap", "takewhile", "zip_longest"}, true
	case "contextlib":
		return []string{"AbstractContextManager", "AbstractAsyncContextManager", "ExitStack",
			"contextmanager", "closing", "nullcontext", "redirect_stderr", "redirect_stdout",
			"suppress"}, true
	case "collections.abc":
		return []string{"Hashable", "Iterable", "Iterator", "Reversible", "Generator",
			"Sized", "Container", "Collection", "Callable", "Set", "MutableSet", "Mapping",
			"MutableMapping", "MappingView", "KeysView", "ItemsView", "ValuesView",
			"Sequence", "MutableSequence", "ByteString", "Awaitable", "Coroutine",
			"AsyncIterable", "AsyncIterator", "AsyncGenerator", "Buffer"}, true
	}
	return nil, false
}

func (c *Compiler) moduleExprTarget(s *scope, expr ast.Expr) *programInfo {
	switch v := expr.(type) {
	case *ast.Name:
		target, ok := s.aliasTarget(v.Id)
		if ok {
			return target
		}
	case *ast.Attribute:
		target := c.moduleExprTarget(s, v.Value)
		if target == nil {
			return nil
		}
		return c.modules[target.Name+"."+v.Attr]
	}
	return nil
}

func (c *Compiler) compileModuleAttr(s *scope, target *programInfo, attr string, dst int) {
	switch {
	case target.funcs[attr]:
		selfReg := s.alloc(1)
		s.emit(bytecode.OpLOADSELF, uint32(selfReg))
		nameReg := s.alloc(1)
		c.compileStringLiteral(s, nameReg, target.funcName(attr))
		c.emitPyCall(s, "getmethod", []int{selfReg, nameReg}, dst)
	case target.classes[attr]:
		s.emit(bytecode.OpGETCONST, uint32(dst), s.sym(target.className(attr)))
	case target.globals[attr]:
		s.emit(bytecode.OpGETGV, uint32(dst), s.sym(target.globalName(attr)))
	default:
		c.failNode(nil, "module %q has no attribute %q", target.Name, attr)
	}
}

func (c *Compiler) compileModuleCall(s *scope, target *programInfo, attr string, args []ast.Expr, dst int) {
	switch {
	case target.funcs[attr]:
		base := s.alloc(1 + len(args))
		for i, arg := range args {
			c.compileExpr(s, arg, base+1+i)
		}
		s.emit(bytecode.OpSSEND, uint32(base), s.sym(target.funcName(attr)), uint32(len(args)))
		s.emitMove(dst, base)
	case target.classes[attr]:
		base := s.alloc(1 + len(args))
		s.emit(bytecode.OpGETCONST, uint32(base), s.sym(target.className(attr)))
		for i, arg := range args {
			c.compileExpr(s, arg, base+1+i)
		}
		s.emit(bytecode.OpSEND, uint32(base), s.sym("new"), uint32(len(args)))
		s.emitMove(dst, base)
	case target.globals[attr]:
		fn := s.alloc(1)
		s.emit(bytecode.OpGETGV, uint32(fn), s.sym(target.globalName(attr)))
		arr := c.buildArgsArray(s, args)
		c.emitPyCall(s, "call", []int{fn, arr}, dst)
	default:
		c.failNode(nil, "module %q has no attribute %q", target.Name, attr)
	}
}

func (c *Compiler) loadStdlibModule(s *scope, name string, dst int) {
	c.loadPyModule(s, dst)
	s.emit(bytecode.OpGETMCNST, uint32(dst), s.sym(strings.Title(name)))
}

func isStdlibModule(name string) bool {
	switch name {
	case "math", "sys", "gc", "micropython", "types", "errno",
		"ubinascii", "binascii", "io", "collections", "array", "struct",
		"time", "builtins", "unittest":
		return true
	}
	return false
}

func stdlibFunction(module, name string) bool {
	switch module {
	case "math":
		switch name {
		case "sqrt", "sin", "cos", "tan", "exp", "log", "log10", "floor",
			"ceil", "fabs", "pow", "fmod", "atan", "atan2", "asin", "acos":
			return true
		}
	case "sys":
		switch name {
		case "exit":
			return true
		}
	}
	return false
}
