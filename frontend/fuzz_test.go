package frontend

import "testing"

func FuzzParse(f *testing.F) {
	f.Add([]byte("x = 1\n"))
	f.Add([]byte("def f(a, /, b=1, *, c):\n    return f'{a!r:>4}'\n"))
	f.Add([]byte("match x:\n    case [a, *rest]:\n        pass\n"))
	f.Fuzz(func(t *testing.T, src []byte) {
		// The parser may accept or reject arbitrary input. It must not panic.
		_, _ = Parse("fuzz.py", src)
	})
}
