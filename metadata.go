package py2mrb

import (
	"encoding/binary"
	"fmt"
	"math"
	"strings"
	"unicode/utf8"

	"github.com/onohiroki/go-mrbc/bytecode"
	"github.com/onohiroki/py2mrb/internal/compiler"
)

const (
	// CompilerName is written to the RITE binary header compiler-name field.
	CompilerName = "PY2M"

	// RuntimePylib is the runtime requirement name recorded in META metadata
	// for Python programs and modules.
	RuntimePylib = "pylib"

	riteBinaryHeaderSize  = 20
	riteSectionHeaderSize = 8
	metadataSectionID     = "META"
	metadataFormat        = "rite-meta/1"
)

// DumpOptions controls RITE serialization and metadata emitted by DumpBinary.
type DumpOptions struct {
	// DebugInfo emits the DBG section with Python source lines.
	DebugInfo bool

	// RuntimeEmbedded records that the bytecode includes the Python runtime.
	RuntimeEmbedded bool

	// ModuleName records the importable module name of precompiled modules.
	ModuleName string
}

// Metadata is the decoded contents of a RITE META section.
type Metadata struct {
	Format          string
	Language        string
	Compiler        string
	CompilerVersion string
	Module          string
	Requires        []string
	Embedded        []string
	Extra           map[string][]string
}

// RequiresRuntime reports whether the bytecode requires the named runtime.
func (m Metadata) RequiresRuntime(name string) bool {
	return containsString(m.Requires, name)
}

// EmbedsRuntime reports whether the bytecode embeds the named runtime.
func (m Metadata) EmbedsRuntime(name string) bool {
	return containsString(m.Embedded, name)
}

func containsString(values []string, want string) bool {
	for _, value := range values {
		if value == want {
			return true
		}
	}
	return false
}

// DumpBinary serializes irep as a RITE 04.00 binary stamped with py2mrb's
// compiler name (PY2M) and a META section describing the language and runtime
// requirements. The META section sits after IREP/DBG/LVAR and before END.
func DumpBinary(irep *bytecode.Irep, opts DumpOptions) ([]byte, error) {
	if opts.ModuleName != "" && !compiler.ValidModuleName(opts.ModuleName) {
		return nil, fmt.Errorf("py2mrb: invalid module name %q", opts.ModuleName)
	}
	raw, err := bytecode.DumpBinaryWithOptions(irep, bytecode.DumpOptions{DebugInfo: opts.DebugInfo})
	if err != nil {
		return nil, err
	}
	entries := [][2]string{
		{"language", "python"},
		{"compiler", "py2mrb"},
		{"compiler_version", Version},
		{"requires", RuntimePylib},
	}
	if opts.RuntimeEmbedded {
		entries = append(entries, [2]string{"embedded", RuntimePylib})
	}
	if opts.ModuleName != "" {
		entries = append(entries, [2]string{"module", opts.ModuleName})
	}
	return stampBinary(raw, entries)
}

// ReadMetadata returns the metadata recorded in a RITE 04.00 binary's META
// section without decoding or executing its ireps. found is false for
// binaries without a META section.
func ReadMetadata(data []byte) (meta Metadata, found bool, err error) {
	if len(data) < riteBinaryHeaderSize {
		return Metadata{}, false, fmt.Errorf("py2mrb: truncated RITE header")
	}
	if string(data[0:4]) != "RITE" {
		return Metadata{}, false, fmt.Errorf("py2mrb: invalid RITE identifier %q", data[0:4])
	}
	if string(data[4:8]) != "0400" {
		return Metadata{}, false, fmt.Errorf("py2mrb: unsupported RITE version %q", data[4:8])
	}
	total := binary.BigEndian.Uint32(data[8:12])
	if total < riteBinaryHeaderSize || uint64(total) > uint64(len(data)) {
		return Metadata{}, false, fmt.Errorf("py2mrb: invalid RITE binary size %d", total)
	}

	limit := int(total)
	pos := riteBinaryHeaderSize
	var payload []byte
	for pos < limit {
		if pos+riteSectionHeaderSize > limit {
			return Metadata{}, false, fmt.Errorf("py2mrb: truncated RITE section header at offset %d", pos)
		}
		id := string(data[pos : pos+4])
		size := binary.BigEndian.Uint32(data[pos+4 : pos+8])
		if size < riteSectionHeaderSize || uint64(pos)+uint64(size) > uint64(limit) {
			return Metadata{}, false, fmt.Errorf("py2mrb: invalid RITE section %q size %d at offset %d", id, size, pos)
		}
		switch id {
		case "END\x00":
			if size != riteSectionHeaderSize {
				return Metadata{}, false, fmt.Errorf("py2mrb: invalid END section size %d", size)
			}
			if !found {
				return Metadata{}, false, nil
			}
			meta, err := parseMetadata(payload)
			if err != nil {
				return Metadata{}, false, err
			}
			return meta, true, nil
		case metadataSectionID:
			if found {
				return Metadata{}, false, fmt.Errorf("py2mrb: duplicate META section")
			}
			found = true
			payload = data[pos+riteSectionHeaderSize : pos+int(size)]
		}
		pos += int(size)
	}
	return Metadata{}, false, fmt.Errorf("py2mrb: RITE binary has no END section")
}

func stampBinary(raw []byte, entries [][2]string) ([]byte, error) {
	if len(raw) < riteBinaryHeaderSize {
		return nil, fmt.Errorf("py2mrb: truncated RITE header")
	}
	if string(raw[0:4]) != "RITE" || string(raw[4:8]) != "0400" {
		return nil, fmt.Errorf("py2mrb: unexpected RITE header %q", raw[0:8])
	}
	endOffset, err := findEndSection(raw)
	if err != nil {
		return nil, err
	}

	payload, err := encodeMetadata(entries)
	if err != nil {
		return nil, err
	}
	sectionSize := riteSectionHeaderSize + len(payload)
	if sectionSize > math.MaxUint32 {
		return nil, fmt.Errorf("py2mrb: metadata section too large")
	}
	section := make([]byte, sectionSize)
	copy(section[0:4], metadataSectionID)
	binary.BigEndian.PutUint32(section[4:8], uint32(sectionSize))
	copy(section[riteSectionHeaderSize:], payload)

	total := len(raw) + len(section)
	if total > math.MaxUint32 {
		return nil, fmt.Errorf("py2mrb: bytecode too large")
	}
	out := make([]byte, 0, total)
	out = append(out, raw[:endOffset]...)
	out = append(out, section...)
	out = append(out, raw[endOffset:]...)
	copy(out[12:16], CompilerName)
	binary.BigEndian.PutUint32(out[8:12], uint32(total))
	return out, nil
}

func findEndSection(raw []byte) (int, error) {
	total := binary.BigEndian.Uint32(raw[8:12])
	if total < riteBinaryHeaderSize || int(total) > len(raw) {
		return 0, fmt.Errorf("py2mrb: invalid RITE binary size %d", total)
	}
	limit := int(total)
	pos := riteBinaryHeaderSize
	for pos < limit {
		if pos+riteSectionHeaderSize > limit {
			return 0, fmt.Errorf("py2mrb: truncated RITE section header at offset %d", pos)
		}
		id := string(raw[pos : pos+4])
		size := binary.BigEndian.Uint32(raw[pos+4 : pos+8])
		if size < riteSectionHeaderSize || uint64(pos)+uint64(size) > uint64(limit) {
			return 0, fmt.Errorf("py2mrb: invalid RITE section %q size %d at offset %d", id, size, pos)
		}
		if id == "END\x00" {
			return pos, nil
		}
		pos += int(size)
	}
	return 0, fmt.Errorf("py2mrb: RITE binary has no END section")
}

func encodeMetadata(entries [][2]string) ([]byte, error) {
	var b strings.Builder
	b.WriteString(metadataFormat)
	b.WriteByte('\n')
	for _, entry := range entries {
		key, value := entry[0], entry[1]
		if !validMetadataKey(key) {
			return nil, fmt.Errorf("py2mrb: invalid metadata key %q", key)
		}
		if !validMetadataValue(value) {
			return nil, fmt.Errorf("py2mrb: invalid metadata value for %q", key)
		}
		b.WriteString(key)
		b.WriteByte('=')
		b.WriteString(value)
		b.WriteByte('\n')
	}
	return []byte(b.String()), nil
}

func parseMetadata(payload []byte) (Metadata, error) {
	text := string(payload)
	text = strings.TrimSuffix(text, "\n")
	lines := strings.Split(text, "\n")
	if len(lines) == 0 || lines[0] != metadataFormat {
		return Metadata{}, fmt.Errorf("py2mrb: unsupported META format")
	}
	meta := Metadata{Format: lines[0], Extra: make(map[string][]string)}
	singletons := map[string]*string{
		"language":         &meta.Language,
		"compiler":         &meta.Compiler,
		"compiler_version": &meta.CompilerVersion,
		"module":           &meta.Module,
	}
	for _, line := range lines[1:] {
		key, value, ok := strings.Cut(line, "=")
		if !ok || !validMetadataKey(key) || !validMetadataValue(value) {
			return Metadata{}, fmt.Errorf("py2mrb: malformed META entry %q", line)
		}
		switch key {
		case "language", "compiler", "compiler_version", "module":
			dst := singletons[key]
			if *dst != "" {
				return Metadata{}, fmt.Errorf("py2mrb: duplicate META key %q", key)
			}
			*dst = value
		case "requires":
			meta.Requires = append(meta.Requires, value)
		case "embedded":
			meta.Embedded = append(meta.Embedded, value)
		default:
			meta.Extra[key] = append(meta.Extra[key], value)
		}
	}
	return meta, nil
}

func validMetadataKey(key string) bool {
	if key == "" {
		return false
	}
	for i := 0; i < len(key); i++ {
		ch := key[i]
		if (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '_' || ch == '.' || ch == '-' {
			continue
		}
		return false
	}
	return true
}

func validMetadataValue(value string) bool {
	if value == "" || !utf8.ValidString(value) {
		return false
	}
	if strings.ContainsAny(value, "\r\n\x00") {
		return false
	}
	return true
}
