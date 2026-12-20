package py2mrb

import (
	"fmt"

	"github.com/onohiroki/go-mrbc/bytecode"
	"github.com/onohiroki/py2mrb/internal/compiler"
)

const (
	// CompilerName is written to the RITE binary header compiler-name field.
	CompilerName = "PY2M"

	// RuntimePylib is the runtime requirement name recorded in META metadata
	// for Python programs and modules.
	RuntimePylib = "pylib"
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
type Metadata = bytecode.Metadata

// DumpBinary serializes irep as a RITE 04.00 binary stamped with py2mrb's
// compiler name (PY2M) and a META section describing the language and runtime
// requirements. The META section sits after IREP/DBG/LVAR and before END.
func DumpBinary(irep *bytecode.Irep, opts DumpOptions) ([]byte, error) {
	if opts.ModuleName != "" && !compiler.ValidModuleName(opts.ModuleName) {
		return nil, fmt.Errorf("py2mrb: invalid module name %q", opts.ModuleName)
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
	payload, err := encodeMetadata(entries)
	if err != nil {
		return nil, err
	}
	return bytecode.DumpBinaryWithOptions(irep, bytecode.DumpOptions{
		DebugInfo:    opts.DebugInfo,
		CompilerName: CompilerName,
		Metadata:     payload,
	})
}

// ReadMetadata returns the metadata recorded in a RITE 04.00 binary's META
// section without decoding or executing its ireps. found is false for
// binaries without a META section.
func ReadMetadata(data []byte) (meta Metadata, found bool, err error) {
	payload, found, err := bytecode.ReadMetadata(data)
	if err != nil {
		return Metadata{}, false, fmt.Errorf("py2mrb: %w", err)
	}
	if !found {
		return Metadata{}, false, nil
	}
	meta, err = parseMetadata(payload)
	if err != nil {
		return Metadata{}, false, err
	}
	return meta, true, nil
}

func encodeMetadata(entries [][2]string) ([]byte, error) {
	items := make([]bytecode.MetadataEntry, len(entries))
	for i, entry := range entries {
		items[i] = bytecode.MetadataEntry{Key: entry[0], Value: entry[1]}
	}
	return bytecode.EncodeMetadata(items)
}

func parseMetadata(payload []byte) (Metadata, error) {
	return bytecode.ParseMetadata(payload)
}
