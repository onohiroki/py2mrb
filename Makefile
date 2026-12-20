# Makefile for py2mrb.

GO ?= go
GOMRBC ?= gomrbc
GOMRUBY ?= gomruby
MRUBY ?=
BINARY ?= bin/py2mrb

.PHONY: build test pylib corpus verify cpython-parse cpython-tests cpython-allowlist mp-tests fmt vet check clean

build:
	$(GO) build -o $(BINARY) ./cmd/py2mrb

test:
	$(GO) test ./...

# Build the Python runtime library used by generated programs.
# Requires go-mrbc's gomrbc on PATH (or set GOMRBC).
pylib:
	$(GOMRBC) -o runtime/pylib/pylib.mrb runtime/pylib/pylib.rb

# Compile and run the conformance corpus. Set GOMRUBY and optionally MRUBY.
corpus: build pylib
	GOMRUBY="$(GOMRUBY)" MRUBY="$(MRUBY)" ./scripts/run-corpus.sh

# Compile one program and run it on mruby (and go-mrbvm when GOMRUBY is set).
verify: build pylib
	MRUBY="$(MRUBY)" GOMRUBY="$(GOMRUBY)" ./scripts/verify.sh

# Parse the pinned CPython 3.13 test suite with the pure-Go frontend.
cpython-parse:
	./scripts/cpython-parse.sh

# Compile and run the pinned CPython test suite subset on a mruby VM.
cpython-tests: build pylib
	./scripts/cpython-tests.sh

# Verify only the curated CPython passing allowlist on a mruby VM.
cpython-allowlist: build pylib
	./scripts/cpython-tests.sh --only-allowlist

# Measure the pinned MicroPython tests/basics corpus (CPython-first oracle).
mp-tests: build pylib
	./scripts/mp-tests.sh

fmt:
	gofmt -w $$(find . -name '*.go' -not -path './.git/*' -not -path './third_party/*')

vet:
	$(GO) vet ./...

check: fmt vet test

clean:
	rm -rf bin
