module github.com/onohiroki/py2mrb

go 1.24.6

require (
	github.com/ludo-technologies/grove v0.0.0-20260712160838-e7b607824808
	github.com/onohiroki/go-mrbc v0.3.0
)

require golang.org/x/text v0.21.0 // indirect

replace github.com/onohiroki/go-mrbc => ../go-mrbc
