# Makefile for py2mrb.

GO ?= go
BINARY ?= bin/py2mrb

.PHONY: build test fmt vet check clean

build:
	$(GO) build -o $(BINARY) ./cmd/py2mrb

test:
	$(GO) test ./...

fmt:
	gofmt -w $$(find . -name '*.go' -not -path './.git/*' -not -path './third_party/*')

vet:
	$(GO) vet ./...

check: fmt vet test

clean:
	rm -rf bin
