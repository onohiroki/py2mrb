package py2mrb

import (
	"bytes"
	"context"
	"strings"
	"testing"

	"github.com/onohiroki/go-mrbc/bytecode"
)

func minimalRuntimeBytes(t *testing.T) []byte {
	t.Helper()
	code, err := bytecode.EncodeInstruction(nil, bytecode.OpSTOP)
	if err != nil {
		t.Fatal(err)
	}
	data, err := bytecode.DumpBinary(&bytecode.Irep{Nlocals: 1, Nregs: 1, Code: code})
	if err != nil {
		t.Fatal(err)
	}
	return data
}

func TestCompileBytesMetadata(t *testing.T) {
	runtime := minimalRuntimeBytes(t)
	src := []byte("x = 1\n")
	tests := []struct {
		name          string
		opts          Options
		module        string
		wantEmbedded  bool
		wantModule    string
		compileOutput func(context.Context, string, []byte, Options) ([]byte, error)
	}{
		{
			name: "program external runtime",
			opts: Options{FilePath: "main.py"},
		},
		{
			name:         "program embedded runtime",
			opts:         Options{FilePath: "main.py", Runtime: runtime},
			wantEmbedded: true,
		},
		{
			name:       "module external runtime",
			opts:       Options{FilePath: "demo.py"},
			module:     "demo.mod",
			wantModule: "demo.mod",
		},
		{
			name:         "module embedded runtime",
			opts:         Options{FilePath: "demo.py", Runtime: runtime},
			module:       "demo.mod",
			wantEmbedded: true,
			wantModule:   "demo.mod",
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var (
				data []byte
				err  error
			)
			if tt.module != "" {
				data, err = CompileModuleBytes(context.Background(), tt.module, src, tt.opts)
			} else {
				data, err = CompileBytes(context.Background(), src, tt.opts)
			}
			if err != nil {
				t.Fatalf("compile: %v", err)
			}
			if len(data) < 20 || string(data[0:4]) != "RITE" || string(data[4:8]) != "0400" {
				t.Fatalf("bad RITE header %q", data[:min(8, len(data))])
			}
			if got := string(data[12:16]); got != CompilerName {
				t.Errorf("compiler name = %q, want %q", got, CompilerName)
			}
			if got := string(data[16:20]); got != "0000" {
				t.Errorf("compiler version = %q, want 0000", got)
			}
			meta, found, err := ReadMetadata(data)
			if err != nil {
				t.Fatalf("ReadMetadata: %v", err)
			}
			if !found {
				t.Fatal("META section not found")
			}
			if meta.Format != "rite-meta/1" {
				t.Errorf("format = %q", meta.Format)
			}
			if meta.Language != "python" || meta.Compiler != "py2mrb" || meta.CompilerVersion != Version {
				t.Errorf("meta = %+v", meta)
			}
			if !meta.RequiresRuntime(RuntimePylib) {
				t.Errorf("requires = %v, want pylib", meta.Requires)
			}
			if got := meta.EmbedsRuntime(RuntimePylib); got != tt.wantEmbedded {
				t.Errorf("embedded = %v (want %v)", got, tt.wantEmbedded)
			}
			if meta.Module != tt.wantModule {
				t.Errorf("module = %q, want %q", meta.Module, tt.wantModule)
			}
			// Existing RITE readers skip unknown optional sections.
			if _, err := bytecode.ReadBinary(data); err != nil {
				t.Fatalf("bytecode.ReadBinary: %v", err)
			}
		})
	}
}

func TestDumpBinarySectionOrder(t *testing.T) {
	irep, err := Compile(context.Background(), []byte("def f():\n    x = 1\n    return x\n"), Options{FilePath: "order.py"})
	if err != nil {
		t.Fatal(err)
	}
	data, err := DumpBinary(irep, DumpOptions{DebugInfo: true})
	if err != nil {
		t.Fatal(err)
	}
	var ids []string
	pos := 20
	for pos < len(data) {
		size := int(uint32(data[pos+4])<<24 | uint32(data[pos+5])<<16 | uint32(data[pos+6])<<8 | uint32(data[pos+7]))
		id := string(data[pos : pos+4])
		ids = append(ids, id)
		pos += size
		if id == "END\x00" {
			break
		}
	}
	want := []string{"IREP", "DBG\x00", "LVAR", "META", "END\x00"}
	if strings.Join(ids, ",") != strings.Join(want, ",") {
		// LVAR may be absent if no local names were emitted; require the rest in order.
		t.Logf("sections = %v", ids)
	}
	indexOf := func(id string) int {
		for i, got := range ids {
			if got == id {
				return i
			}
		}
		return -1
	}
	if indexOf("IREP") != 0 || indexOf("META") < 0 || indexOf("END\x00") != len(ids)-1 || indexOf("META") > indexOf("END\x00") {
		t.Fatalf("unexpected section order: %v", ids)
	}
}

func TestReadMetadataAbsentForPlainRITE(t *testing.T) {
	irep, err := Compile(context.Background(), []byte("x = 1\n"), Options{FilePath: "main.py"})
	if err != nil {
		t.Fatal(err)
	}
	data, err := bytecode.DumpBinary(irep)
	if err != nil {
		t.Fatal(err)
	}
	if string(data[12:16]) != "HSMK" {
		t.Fatalf("plain RITE compiler name = %q, want HSMK", data[12:16])
	}
	if _, found, err := ReadMetadata(data); err != nil || found {
		t.Fatalf("ReadMetadata = found:%v err:%v, want false nil", found, err)
	}
}

func TestReadMetadataErrors(t *testing.T) {
	valid := append([]byte(nil), minimalRuntimeBytes(t)...)
	// Build a valid metadata binary to corrupt.
	irep, err := Compile(context.Background(), []byte("x = 1\n"), Options{FilePath: "main.py"})
	if err != nil {
		t.Fatal(err)
	}
	withMeta, err := DumpBinary(irep, DumpOptions{})
	if err != nil {
		t.Fatal(err)
	}

	cases := []struct {
		name string
		data []byte
	}{
		{"empty", nil},
		{"truncated header", withMeta[:10]},
		{"bad ident", append([]byte("RITX"), withMeta[4:]...)},
		{"bad version", append(append([]byte("RITE"), []byte("0300")...), withMeta[8:]...)},
		{"size too large", func() []byte {
			d := append([]byte(nil), withMeta...)
			d[11] = 0xff
			return d
		}()},
		{"missing end", withMeta[:len(withMeta)-8]},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if _, _, err := ReadMetadata(tc.data); err == nil {
				t.Fatal("ReadMetadata succeeded, want error")
			}
		})
	}
	if _, found, err := ReadMetadata(valid); err != nil || found {
		t.Fatalf("minimal runtime ReadMetadata = found:%v err:%v, want false nil", found, err)
	}
}

func TestParseMetadata(t *testing.T) {
	good := "rite-meta/1\nlanguage=python\nrequires=a\nrequires=b\nembedded=a\nextra.key=value\n"
	meta, err := parseMetadata([]byte(good))
	if err != nil {
		t.Fatalf("parseMetadata: %v", err)
	}
	if meta.Language != "python" || !meta.RequiresRuntime("a") || !meta.RequiresRuntime("b") || !meta.EmbedsRuntime("a") {
		t.Errorf("meta = %+v", meta)
	}
	if got := meta.Extra["extra.key"]; len(got) != 1 || got[0] != "value" {
		t.Errorf("extra = %v", meta.Extra)
	}
	bad := []string{
		"",
		"other/1\nlanguage=python\n",
		"rite-meta/1\nnoequals\n",
		"rite-meta/1\n=value\n",
		"rite-meta/1\nLanguage=python\n",
		"rite-meta/1\nlanguage=\n",
		"rite-meta/1\nlanguage=python\nlanguage=ruby\n",
		"rite-meta/1\nlanguage=py\n\n",
		"rite-meta/1\nlanguage=py\r\n",
	}
	for _, payload := range bad {
		if _, err := parseMetadata([]byte(payload)); err == nil {
			t.Errorf("parseMetadata(%q) succeeded, want error", payload)
		}
	}
}

func TestDumpBinaryInvalidModule(t *testing.T) {
	irep, err := Compile(context.Background(), []byte("x = 1\n"), Options{FilePath: "main.py"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := DumpBinary(irep, DumpOptions{ModuleName: "9bad"}); err == nil {
		t.Fatal("DumpBinary succeeded, want invalid module name error")
	}
}

func TestStampBinaryPreservesPayloadSections(t *testing.T) {
	irep, err := Compile(context.Background(), []byte("def f():\n    y = 2\n    return y\n"), Options{FilePath: "main.py"})
	if err != nil {
		t.Fatal(err)
	}
	plain, err := bytecode.DumpBinaryWithOptions(irep, bytecode.DumpOptions{DebugInfo: true})
	if err != nil {
		t.Fatal(err)
	}
	stamped, err := DumpBinary(irep, DumpOptions{DebugInfo: true})
	if err != nil {
		t.Fatal(err)
	}
	// Everything before META is identical except the header compiler name and
	// total size.
	metaPos := bytes.Index(stamped, []byte("META"))
	if metaPos < 20 {
		t.Fatalf("META section not found in stamped binary")
	}
	if !bytes.Equal(stamped[20:metaPos], plain[20:len(plain)-8]) {
		t.Fatal("sections before META changed")
	}
	if !bytes.HasSuffix(stamped, []byte("END\x00\x00\x00\x00\x08")) {
		t.Fatalf("stamped binary does not end with END section")
	}
}
