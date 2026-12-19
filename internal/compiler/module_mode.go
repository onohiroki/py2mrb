package compiler

import (
	"sort"

	"github.com/ludo-technologies/grove/python/ast"
	"github.com/onohiroki/go-mrbc/bytecode"
)

// ValidModuleName reports whether name is a dotted Python module name made of
// ASCII identifiers. This is the module name used for precompiled modules.
func ValidModuleName(name string) bool {
	if name == "" {
		return false
	}
	for _, part := range splitDotted(name) {
		if part == "" {
			return false
		}
		for i := 0; i < len(part); i++ {
			ch := part[i]
			if ch == '_' {
				continue
			}
			if i == 0 {
				if ch < 'A' || (ch > 'Z' && ch < 'a') || ch > 'z' {
					return false
				}
				continue
			}
			if ch < '0' || (ch > '9' && ch < 'A') || (ch > 'Z' && ch < 'a') || ch > 'z' {
				return false
			}
		}
	}
	return true
}

func splitDotted(name string) []string {
	var parts []string
	start := 0
	for i := 0; i < len(name); i++ {
		if name[i] == '.' {
			parts = append(parts, name[start:i])
			start = i + 1
		}
	}
	parts = append(parts, name[start:])
	return parts
}

func sortedGlobalKeys(globals map[string]bool) []string {
	names := make([]string, 0, len(globals))
	for name := range globals {
		names = append(names, name)
	}
	sort.Strings(names)
	return names
}

// collectModuleGlobalNames finds every name a module body can bind at module
// scope, including conditional assignments, pattern captures, and names a
// nested function mutates through a global declaration. The compiler's normal
// symbol collection also learns names while lowering; scanning up front lets a
// precompiled module initialize its slots to Py::UNDEFINED and expose live
// attributes through accessors.
func collectModuleGlobalNames(mod *ast.Module) []string {
	seen := map[string]bool{"__name__": true}
	var add func(string)
	add = func(name string) {
		if name != "" {
			seen[name] = true
		}
	}
	var addTarget func(ast.Expr)
	addTarget = func(e ast.Expr) {
		switch t := e.(type) {
		case *ast.Name:
			add(t.Id)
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
	var addPattern func(ast.Pattern)
	addPattern = func(p ast.Pattern) {
		switch t := p.(type) {
		case *ast.MatchAs:
			if t.Pattern != nil {
				addPattern(t.Pattern)
			}
			if t.Name != "" && t.Name != "_" {
				add(t.Name)
			}
		case *ast.MatchStar:
			if t.Name != "" && t.Name != "_" {
				add(t.Name)
			}
		case *ast.MatchMapping:
			for _, item := range t.Patterns {
				addPattern(item)
			}
			if t.Rest != "" {
				add(t.Rest)
			}
		case *ast.MatchSequence:
			for _, item := range t.Patterns {
				addPattern(item)
			}
		case *ast.MatchClass:
			for _, item := range t.Patterns {
				addPattern(item)
			}
			for _, item := range t.KwdPatterns {
				addPattern(item)
			}
		case *ast.MatchOr:
			for _, item := range t.Patterns {
				addPattern(item)
			}
		}
	}
	var walkGlobalDecls func(ast.Stmt)
	walkGlobalDecls = func(stmt ast.Stmt) {
		switch s := stmt.(type) {
		case *ast.Global:
			for _, name := range s.Names {
				add(name)
			}
		case *ast.FunctionDef:
			for _, st := range s.Body {
				walkGlobalDecls(st)
			}
		case *ast.AsyncFunctionDef:
			for _, st := range s.Body {
				walkGlobalDecls(st)
			}
		case *ast.ClassDef:
			for _, st := range s.Body {
				walkGlobalDecls(st)
			}
		case *ast.If:
			for _, st := range s.Body {
				walkGlobalDecls(st)
			}
			for _, st := range s.OrElse {
				walkGlobalDecls(st)
			}
		case *ast.While:
			for _, st := range s.Body {
				walkGlobalDecls(st)
			}
			for _, st := range s.OrElse {
				walkGlobalDecls(st)
			}
		case *ast.For:
			for _, st := range s.Body {
				walkGlobalDecls(st)
			}
			for _, st := range s.OrElse {
				walkGlobalDecls(st)
			}
		case *ast.Try:
			for _, st := range s.Body {
				walkGlobalDecls(st)
			}
			for _, h := range s.Handlers {
				for _, st := range h.Body {
					walkGlobalDecls(st)
				}
			}
			for _, st := range s.OrElse {
				walkGlobalDecls(st)
			}
			for _, st := range s.FinalBody {
				walkGlobalDecls(st)
			}
		case *ast.With:
			for _, st := range s.Body {
				walkGlobalDecls(st)
			}
		case *ast.Match:
			for _, clause := range s.Cases {
				for _, st := range clause.Body {
					walkGlobalDecls(st)
				}
			}
		}
	}
	var walkStmt func(ast.Stmt)
	walkStmts := func(stmts []ast.Stmt) {
		for _, st := range stmts {
			walkStmt(st)
		}
	}
	walkStmt = func(stmt ast.Stmt) {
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
			walkStmts(s.Body)
			walkStmts(s.OrElse)
		case *ast.While:
			walkStmts(s.Body)
			walkStmts(s.OrElse)
		case *ast.If:
			walkStmts(s.Body)
			walkStmts(s.OrElse)
		case *ast.With:
			for _, item := range s.Items {
				if item.OptionalVars != nil {
					addTarget(item.OptionalVars)
				}
			}
			walkStmts(s.Body)
		case *ast.Try:
			walkStmts(s.Body)
			for _, h := range s.Handlers {
				if h.Name != "" {
					add(h.Name)
				}
				walkStmts(h.Body)
			}
			walkStmts(s.OrElse)
			walkStmts(s.FinalBody)
		case *ast.Match:
			for _, clause := range s.Cases {
				if clause.Pattern != nil {
					addPattern(clause.Pattern)
				}
				walkStmts(clause.Body)
			}
		case *ast.FunctionDef:
			add(s.Name)
			for _, st := range s.Body {
				walkGlobalDecls(st)
			}
		case *ast.AsyncFunctionDef:
			add(s.Name)
			for _, st := range s.Body {
				walkGlobalDecls(st)
			}
		case *ast.ClassDef:
			add(s.Name)
			for _, st := range s.Body {
				walkGlobalDecls(st)
			}
		case *ast.Import:
			for _, a := range s.Names {
				name := a.Name
				if a.AsName != "" {
					name = a.AsName
				}
				if i := indexByte(name, '.'); i >= 0 {
					name = name[:i]
				}
				add(name)
			}
		case *ast.ImportFrom:
			for _, a := range s.Names {
				if a.Name == "*" {
					continue
				}
				if a.AsName != "" {
					add(a.AsName)
				} else {
					add(a.Name)
				}
			}
		case *ast.Global:
			for _, name := range s.Names {
				add(name)
			}
		}
	}
	for _, stmt := range mod.Body {
		walkStmt(stmt)
	}
	return sortedGlobalKeys(seen)
}

func indexByte(s string, b byte) int {
	for i := 0; i < len(s); i++ {
		if s[i] == b {
			return i
		}
	}
	return -1
}

func uniqueHiddenModuleName(base string, used map[string]bool) string {
	name := base
	for i := 1; used[name]; i++ {
		name = base + "_" + itoa(i) + "__"
	}
	return name
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var buf [20]byte
	i := len(buf)
	for n > 0 {
		i--
		buf[i] = byte('0' + n%10)
		n /= 10
	}
	return string(buf[i:])
}

func moduleLoadName(id string) ast.Expr {
	return &ast.Name{Id: id, Ctx: ast.Load}
}

func moduleStoreName(id string) ast.Expr {
	return &ast.Name{Id: id, Ctx: ast.Store}
}

func moduleString(value string) ast.Expr {
	return &ast.Constant{Value: value}
}

func moduleAttrError(moduleName, attrParam string) ast.Expr {
	prefix := &ast.BinOp{
		Left:  moduleString("module '" + moduleName + "' has no attribute '"),
		Op:    ast.Add,
		Right: moduleLoadName(attrParam),
	}
	return &ast.Call{
		Func: moduleLoadName("AttributeError"),
		Args: []ast.Expr{
			&ast.BinOp{Left: prefix, Op: ast.Add, Right: moduleString("'")},
		},
	}
}

func moduleAttrCase(attrParam, name string, body []ast.Stmt, orelse []ast.Stmt) ast.Stmt {
	test := &ast.Compare{
		Left:        moduleLoadName(attrParam),
		Ops:         []ast.CmpOp{ast.Eq},
		Comparators: []ast.Expr{moduleString(name)},
	}
	return &ast.If{Test: test, Body: body, OrElse: orelse}
}

func moduleAccessorDef(name string, params []string, body []ast.Stmt) *ast.FunctionDef {
	args := make([]*ast.Arg, len(params))
	for i, param := range params {
		args[i] = &ast.Arg{Arg: param}
	}
	return &ast.FunctionDef{
		Name: name,
		Args: &ast.Arguments{Args: args},
		Body: body,
	}
}

func (c *Compiler) compileModuleTop(top *scope, mod *ast.Module, moduleName string) {
	initialNames := sortedGlobalKeys(c.info.globals)
	for _, name := range initialNames {
		value := top.alloc(1)
		c.loadUndefined(top, value)
		top.emit(bytecode.OpSETGV, uint32(value), top.sym(top.globalName(name)))
	}
	nameReg := top.alloc(1)
	c.compileStringLiteral(top, nameReg, moduleName)
	top.emit(bytecode.OpSETGV, uint32(nameReg), top.sym(top.globalName("__name__")))
	for _, stmt := range mod.Body {
		c.compileStmt(top, stmt)
		if c.err != nil {
			return
		}
	}
	exportNames := sortedGlobalKeys(c.info.globals)
	c.emitModuleNamespace(top, moduleName, exportNames)
}

func (c *Compiler) emitModuleNamespace(top *scope, moduleName string, names []string) {
	used := make(map[string]bool, len(names))
	for _, name := range names {
		used[name] = true
	}
	getterName := uniqueHiddenModuleName("__py_module_get__", used)
	used[getterName] = true
	setterName := uniqueHiddenModuleName("__py_module_set__", used)
	used[setterName] = true
	deleterName := uniqueHiddenModuleName("__py_module_del__", used)
	used[deleterName] = true
	attrParam := uniqueHiddenModuleName("__py_module_attr__", used)
	used[attrParam] = true
	valueParam := uniqueHiddenModuleName("__py_module_value__", used)

	raiseMissing := func() []ast.Stmt {
		return []ast.Stmt{&ast.Raise{Exc: moduleAttrError(moduleName, attrParam)}}
	}

	getBody := raiseMissing()
	for i := len(names) - 1; i >= 0; i-- {
		ret := &ast.Return{Value: moduleLoadName(names[i])}
		getBody = []ast.Stmt{moduleAttrCase(attrParam, names[i], []ast.Stmt{ret}, getBody)}
	}
	c.compileFunctionDef(top, moduleAccessorDef(getterName, []string{attrParam}, getBody), false)
	if c.err != nil {
		return
	}

	setBody := raiseMissing()
	for i := len(names) - 1; i >= 0; i-- {
		assign := &ast.Assign{
			Targets: []ast.Expr{moduleStoreName(names[i])},
			Value:   moduleLoadName(valueParam),
		}
		setBody = []ast.Stmt{moduleAttrCase(attrParam, names[i], []ast.Stmt{assign, &ast.Return{}}, setBody)}
	}
	setBody = append([]ast.Stmt{&ast.Global{Names: append([]string(nil), names...)}}, setBody...)
	c.compileFunctionDef(top, moduleAccessorDef(setterName, []string{attrParam, valueParam}, setBody), false)
	if c.err != nil {
		return
	}

	delBody := raiseMissing()
	for i := len(names) - 1; i >= 0; i-- {
		del := &ast.Delete{Targets: []ast.Expr{&ast.Name{Id: names[i], Ctx: ast.Del}}}
		delBody = []ast.Stmt{moduleAttrCase(attrParam, names[i], []ast.Stmt{del, &ast.Return{}}, delBody)}
	}
	delBody = append([]ast.Stmt{&ast.Global{Names: append([]string(nil), names...)}}, delBody...)
	c.compileFunctionDef(top, moduleAccessorDef(deleterName, []string{attrParam}, delBody), false)
	if c.err != nil {
		return
	}

	getter := top.alloc(1)
	top.emit(bytecode.OpGETGV, uint32(getter), top.sym(top.globalName(getterName)))
	setter := top.alloc(1)
	top.emit(bytecode.OpGETGV, uint32(setter), top.sym(top.globalName(setterName)))
	deleter := top.alloc(1)
	top.emit(bytecode.OpGETGV, uint32(deleter), top.sym(top.globalName(deleterName)))

	keys := top.alloc(1)
	if len(names) == 0 {
		top.emit(bytecode.OpARRAY, uint32(keys), 0)
	} else {
		base := top.alloc(len(names))
		for i, name := range names {
			c.compileStringLiteral(top, base+i, name)
		}
		top.emit(bytecode.OpARRAY, uint32(base), uint32(len(names)))
		top.emitMove(keys, base)
	}
	nameReg := top.alloc(1)
	c.compileStringLiteral(top, nameReg, moduleName)
	out := top.alloc(1)
	c.emitModuleCall(top, "PyHostBridge", "register_module", []int{nameReg, getter, setter, deleter, keys}, out)
}
