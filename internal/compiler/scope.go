package compiler

import (
	"fmt"
	"math"
	"strings"

	"github.com/ludo-technologies/grove/python/ast"
	"github.com/ludo-technologies/grove/python/token"
	"github.com/onohiroki/go-mrbc/bytecode"
)

type scopeKind uint8

const (
	scopeTop scopeKind = iota
	scopeMethod
	scopeClass
)

type loopInfo struct {
	breakTarget    label
	continueTarget label
	ensureDepth    int
}

type finallyBlock struct {
	body     []ast.Stmt
	depth    int // ensureDepth before this finally was entered
	executed int // register holding bool flag
}

type withManager struct {
	reg    int
	exited int
	depth  int
}

type scope struct {
	c      *Compiler
	parent *scope
	kind   scopeKind

	irep *bytecode.Irep
	asm  *assembler

	locals      map[string]int
	boundLocals map[string]bool
	localNames  []string
	nlocals     int
	sp          int
	maxsp       int

	// selfName is the Python parameter bound to R0 in an instance method.
	selfName string
	// methodName is the Python name of the current method.
	methodName string
	// classDefName is the Python name of the enclosing class, if any.
	classDefName string
	// yieldSlot is the yielder register in a generator block, or -1.
	yieldSlot int
	generator bool
	hasFrame  bool
	// globalNames are names declared global in this function.
	globalNames map[string]bool
	// nonlocalNames are names declared nonlocal in this function.
	nonlocalNames map[string]bool
	// classAttrs collects self.x assignments in a class body.
	classAttrs map[string]bool
	// info is the module or entry program symbol table.
	info *programInfo
	// aliases maps imported module aliases to module names.
	aliases map[string]string

	loops        []loopInfo
	ensureDepth  int
	condDepth    int
	withManagers []withManager
	finallyStack []finallyBlock
	lines        []bytecode.DebugLine
}

func (c *Compiler) newScope(parent *scope, kind scopeKind) *scope {
	s := &scope{
		c:             c,
		parent:        parent,
		kind:          kind,
		irep:          &bytecode.Irep{},
		asm:           newAssembler(),
		locals:        make(map[string]int),
		boundLocals:   make(map[string]bool),
		globalNames:   make(map[string]bool),
		nonlocalNames: make(map[string]bool),
		classAttrs:    make(map[string]bool),
		aliases:       make(map[string]string),
		nlocals:       1,
		sp:            1,
		maxsp:         1,
		yieldSlot:     -1,
	}
	if parent != nil {
		s.info = parent.info
	}
	return s
}

func (s *scope) globalName(name string) string {
	if s.info != nil && s.info.Prefix != "" {
		return "$py_" + s.info.Prefix + name
	}
	return "$py_" + name
}

func (s *scope) funcName(name string) string {
	if s.info != nil && s.info.Prefix != "" {
		return s.info.Prefix + rubyName(name)
	}
	return rubyName(name)
}

func (s *scope) allocClassName(name string) string {
	if s.info != nil {
		return s.info.allocClassName(name)
	}
	return name
}

func (s *scope) className(name string) string {
	if s.info != nil {
		return s.info.className(name)
	}
	return name
}

func (s *scope) aliasTarget(name string) (*programInfo, bool) {
	for cur := s; cur != nil; cur = cur.parent {
		if module, ok := cur.aliases[name]; ok {
			if info := s.c.modules[module]; info != nil {
				return info, true
			}
			return nil, false
		}
		if _, isLocal := cur.locals[name]; isLocal {
			return nil, false
		}
	}
	return nil, false
}

func (s *scope) defineLocal(name string, slot int) error {
	if name == "" {
		return fmt.Errorf("compiler: empty local name")
	}
	if existing, ok := s.locals[name]; ok {
		if existing != slot {
			return fmt.Errorf("compiler: duplicate local %q", name)
		}
		return nil
	}
	if slot > math.MaxUint16 {
		return fmt.Errorf("compiler: too many locals")
	}
	s.locals[name] = slot
	if slot >= len(s.localNames) {
		s.localNames = append(s.localNames, make([]string, slot-len(s.localNames)+1)...)
	}
	s.localNames[slot] = name
	if slot >= s.nlocals {
		s.nlocals = slot + 1
	}
	if s.nlocals > s.sp {
		s.sp = s.nlocals
	}
	if s.sp > s.maxsp {
		s.maxsp = s.sp
	}
	return nil
}

func (s *scope) alloc(n int) int {
	base := s.sp
	s.sp += n
	if s.sp > s.maxsp {
		s.maxsp = s.sp
	}
	return base
}

func (s *scope) emit(op bytecode.Opcode, operands ...uint32) {
	s.asm.emit(op, operands...)
}

func (s *scope) emitMove(dst, src int) {
	if dst != src {
		s.emit(bytecode.OpMOVE, uint32(dst), uint32(src))
	}
}

func (s *scope) sym(name string) uint32 {
	return uint32(s.irep.SymbolIndex(name))
}

func (s *scope) markLine(pos token.Position) {
	if s.c.err != nil || pos.Line <= 0 {
		return
	}
	line := int32(pos.Line)
	offset := int32(len(s.asm.code))
	if len(s.lines) > 0 {
		last := s.lines[len(s.lines)-1]
		if last.Line == line {
			return
		}
		if last.Offset == offset {
			s.lines[len(s.lines)-1].Line = line
			return
		}
	}
	s.lines = append(s.lines, bytecode.DebugLine{Offset: offset, Line: line})
}

func (s *scope) resolveUpvar(name string) (slot, level int, ok bool) {
	if s.kind != scopeMethod {
		return 0, 0, false
	}
	level = 0
	for cur := s.parent; cur != nil; cur = cur.parent {
		if cur.kind == scopeClass {
			return 0, 0, false
		}
		if cur.kind == scopeMethod {
			if slot, ok := cur.locals[name]; ok && slot != 0 {
				return slot, level, true
			}
		}
		level++
	}
	return 0, 0, false
}

func (s *scope) resolveUpvarAny(name string) (slot, level int, ok bool) {
	if s.kind != scopeMethod {
		return 0, 0, false
	}
	level = 0
	for cur := s.parent; cur != nil; cur = cur.parent {
		if cur.kind == scopeClass {
			return 0, 0, false
		}
		if cur.kind == scopeMethod || cur.kind == scopeTop {
			if slot, ok := cur.locals[name]; ok {
				return slot, level, true
			}
		}
		level++
	}
	return 0, 0, false
}

func (s *scope) finish() error {
	if err := s.asm.patch(); err != nil {
		return err
	}
	for _, ref := range s.asm.catches {
		begin, ok := s.asm.labels[ref.begin]
		if !ok {
			return fmt.Errorf("compiler: unbound catch begin label %d", ref.begin)
		}
		end, ok := s.asm.labels[ref.end]
		if !ok {
			return fmt.Errorf("compiler: unbound catch end label %d", ref.end)
		}
		target, ok := s.asm.labels[ref.target]
		if !ok {
			return fmt.Errorf("compiler: unbound catch target label %d", ref.target)
		}
		s.irep.Catch = append(s.irep.Catch, bytecode.CatchHandler{
			Type:   ref.typ,
			Begin:  uint32(begin),
			End:    uint32(end),
			Target: uint32(target),
		})
	}
	if s.nlocals > math.MaxUint16 {
		return fmt.Errorf("compiler: too many locals: %d", s.nlocals)
	}
	nregs := s.maxsp
	if nregs < s.nlocals {
		nregs = s.nlocals
	}
	if nregs > math.MaxUint16 {
		return fmt.Errorf("compiler: too many registers: %d", nregs)
	}
	s.irep.Code = s.asm.code
	s.irep.Nlocals = uint16(s.nlocals)
	s.irep.Nregs = uint16(nregs)
	s.irep.Filename = s.c.file
	s.irep.Lines = s.lines
	names := make([]string, s.nlocals)
	for name, slot := range s.locals {
		if slot > 0 && slot < len(names) && !strings.HasPrefix(name, "__py_") {
			names[slot] = name
		}
	}
	s.irep.LocalNames = names
	return nil
}
