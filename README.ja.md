# py2mrb

**py2mrb** は、**Python 3** の実用的なサブセットを **mruby 4.0.0 のバイトコード**
（RITE 04.00）へコンパイルする、Go 製のコンパイラです。純 Go の mruby
ツールチェーンでは 3 つ目のリポジトリになります。

| リポジトリ | 役割 | 入力 | 出力 |
| --- | --- | --- | --- |
| [`go-mrbc`](https://github.com/onohiroki/go-mrbc) | Ruby コンパイラ | Ruby ソース | RITE 04.00 |
| [`go-mrbvm`](https://github.com/onohiroki/go-mrbvm) | mruby VM | RITE 04.00 | プログラムの実行 |
| **py2mrb** | Python コンパイラ | Python ソース | RITE 04.00 |

コンパイラ本体は Go で書かれ、Ruby ソースを経由せずに直接バイトコードを
生成します。

> **Status: 設計フェーズ。** コンパイラはまだ実装されていません。この
> リポジトリにはアーキテクチャ、意味論仕様、ロードマップ、ビルド可能な
> 骨格が含まれます。`py2mrb --version` は動作しますが、コンパイルを実行
> すると未実装である旨を表示します。

## 目的

- **Go 製 mruby スタックに 2 つ目のマクロ言語を追加する。** `go-mrbc` と
  `go-mrbvm` により、C を使わずに Go アプリへ mruby を組み込めます。
  py2mrb は同じランタイム向けの Python フロントエンドです。
- **ビルド時にコンパイルし、バイトコードを配布する。** 実行時に CPython も
  Python パーサも不要です。
- **ランタイム契約を共有する。** 生成コードは `go-mrbc` が出力する Ruby の
  バイトコードと同じ RITE 04.00、オペコード、オブジェクトモデルを使います。
- **Python の意味論を明示的に実装する。** 真偽値、等価性、スライス、数値の
  昇格、反復は Ruby と異なります。py2mrb は小さなランタイムライブラリ
  （`Py.*`）を介して Python の意味論を実現します。

## パイプライン

```text
Python ソース
    |
    v
CPython ast（v0 フロントエンド。JSON。docs/adr/0001-python-frontend.md）
    |
    v
py2mrb フロントエンド
    |  AST 正規化、スコープ・束縛解析、
    |  クラス・属性解析、import 解決
    v
py2mrb IR
    |  Python 固有の小さく安定した中間表現
    v
py2mrb コード生成
    |  レジスタ割り当て、ENTER/SEND 変換、
    |  ラベル、catch ハンドラ、デバッグ行情報
    v
bytecode.Irep（github.com/onohiroki/go-mrbc/bytecode）
    |
    v
RITE 04.00（.mrb）
    |
    +-----------------------------+
    |                             |
    v                             v
go-mrbvm                      mruby 4.0.0
（純 Go VM）                  （参照 VM）
```

実行時は、生成プログラムと小さな Ruby ランタイム
`runtime/pylib`（`Py` ヘルパー、例外、タプル、辞書、集合）を一緒に
ロードします。

## 直接バイトコードを生成する

- py2mrb が import するのは `go-mrbc/bytecode`（RITE モデルと命令コーデック）
  だけです。`go-mrbc` の Ruby パーサやコンパイラには依存しません。
- Python の意味論は lowering と `Py` ランタイムで実装します。振る舞いの
  異なる Ruby メソッドに処理を委ねません。
- 生成した `.mrb` は Python 環境なしで `go-mrbvm` と C mruby 4.0.0 の両方で
  実行できます。
- Ruby ソース出力は**テスト用オラクル**として追加する可能性がありますが、
  本番のパイプラインではありません。

## 目標

- CPython と振る舞いが一致する Python 3 の実用サブセットをコンパイルする。
- `go-mrbvm` と mruby 4.0.0 の両方が受け付ける RITE 04.00 を出力する。
- 未対応構文は黙って誤コンパイルせず、位置情報付きの明確なエラーで拒否する。
- cgo を使わない単一の静的 Go バイナリにする。
- エントリモジュールと、それが import するプロジェクト内モジュールを
  コンパイル時に解決するクローズドワールド方式にする。

## 非目標

- CPython の完全互換（メタクラス、デスクリプタ、C 拡張、async/await、
  スレッド、`eval`/`exec`、動的 import、標準ライブラリ全体）。
- Python ソースの実行時解釈。py2mrb は事前コンパイラです。
- `mrbc` とのバイトコード完全一致。振る舞いの参照は CPython、バイトコードの
  参照は `go-mrbvm` と mruby 4.0.0 です。
- 正しさより先の最適化。最初のバックエンドは `go-mrbc` と同様に素直な
  バイトコードを出力します。

## v0.1 の対象

| 領域 | 対象 |
| --- | --- |
| 式 | リテラル、名前、算術、比較、論理演算、呼び出し、属性、添字、f-string |
| 文 | 代入（多重代入・複合代入を含む）、`if`/`elif`/`else`、`while`、`for`、`break`、`continue`、`pass`、`del`、`assert` |
| 関数 | `def`、位置引数・デフォルト引数・キーワード引数・`*args`・`**kwargs`、`return`、再帰、クロージャ、`lambda`、`nonlocal` |
| データ | `int`（多倍長）、`float`、`bool`、`None`、`str`、`list`、`tuple`、`dict`、`set`、スライス |
| 内包表記 | list / dict / set / generator 式 |
| オブジェクト | クラス、単一継承、インスタンス属性・クラス属性、メソッド、`__init__` と主要な dunder |
| デコレータ | `@staticmethod`、`@classmethod`、`@property`（それ以外は後回し） |
| 例外 | `try`/`except`/`else`/`finally`、`raise`、組み込み例外階層 |
| 反復 | `for`、`range`、`enumerate`、`zip`、`map`、`filter`、ユーザー定義の `__iter__`/`__next__` |
| ジェネレータ | `yield`、`yield from` |
| モジュール | プロジェクト内モジュールの `import`/`from ... import`、一部の標準モジュール（`math`、`sys`） |
| 組み込み関数 | [docs/semantics.md](docs/semantics.md) に列挙するサブセット |

v0.1 より後に回すもの: 多重継承と C3 MRO、`@staticmethod`/`@classmethod`/
`@property` 以外のデコレータ、`match`、`with`、メタクラス、async、
スレッド、標準ライブラリの大部分。

## 例

```python
# examples/hello.py
def greet(name):
    print(f"hello, {name}")

for name in ["alice", "bob"]:
    greet(name)
```

予定している使い方:

```sh
py2mrb -o hello.mrb examples/hello.py
gomruby -r runtime/pylib/pylib.mrb hello.mrb
# hello, alice
# hello, bob
```

参照 VM でも同じ `.mrb` を実行できます。

```sh
mruby -r runtime/pylib/pylib.mrb hello.mrb
```

これらはまだ動作しません（コンパイラ未実装）。

## 予定している CLI

```text
py2mrb [switches] program.py

  -o FILE        バイトコードの出力先（既定: program.mrb、- で標準出力）
  -c             構文チェックのみ
  -g             デバッグ情報（ソース行）を出力
  -I DIR         プロジェクトモジュールの検索パスを追加
  --python PATH  フロントエンドに使う CPython を指定
  --dump-pyast   CPython AST を JSON で表示
  --dump-ast     正規化した Python AST を表示
  --dump-ir      py2mrb IR を表示
  --dump-asm     生成した命令列を表示
  -v, --version  バージョン情報を表示
```

適用できる範囲で `mrbc` の慣習（`-oFILE` の結合形式、`-` による標準出力）に
合わせます。

## 予定している Go API

```go
irep, err := py2mrb.Compile(ctx, source, py2mrb.Options{FilePath: "macro.py"})
binary, err := bytecode.DumpBinary(irep)
```

ビルド時に `.mrb` を生成して `//go:embed` で埋め込み、実行時は `go-mrbvm`
だけを使う構成を想定しています。

## 関連リポジトリとの関係

```text
Python ソース ──▶ py2mrb ──▶ RITE 04.00 ──▶ go-mrbvm
                                       └──▶ mruby 4.0.0（参照）

Ruby ソース   ──▶ go-mrbc ─▶ RITE 04.00 ──▶ go-mrbvm
```

```text
py2mrb  ----imports----> go-mrbc/bytecode
py2mrb  ----no import---> go-mrbc/internal/*
py2mrb  ----no import---> go-mrbvm
```

`go-mrbc` のフロントエンドとコンパイラは internal かつ Ruby 固有のため、
py2mrb は再利用しません。共有する契約は `bytecode` パッケージです。

## ドキュメント

- [アーキテクチャ](docs/architecture.md)（英語）
- [Python → mruby 意味論](docs/semantics.md)（英語）
- [ロードマップ](docs/roadmap.md)（英語）
- [テスト方針](docs/testing.md)（英語）
- [ADR 0001: Python フロントエンド](docs/adr/0001-python-frontend.md)（英語）
- [実装計画](docs/implementation-plan.ja.md)（日本語）

## 必要条件

- Go 1.24 以上
- v0 フロントエンド用に Python 3.12 以上（生成プログラムの実行には不要）
- 実行テスト用に `go-mrbvm` v0.1.6 以上
- 参照テスト用に mruby 4.0.0（`mruby`、`mrbc`）
- 大きな `int` を扱う場合は多倍長整数対応 VM（`go-mrbvm` は対応。C mruby
  は bigint gem が必要）

## 開発

```sh
make build     # bin/py2mrb をビルド
make test      # go test ./...
make check     # gofmt、go vet、go test
```

M0 では `make check` は骨格の検証だけを行います。

## 作者

[onohiroki](https://github.com/onohiroki) が作成・保守しています。

## ライセンス

このリポジトリのオリジナルコードとドキュメントは **MIT License** です。
[LICENSE](LICENSE) を参照してください。

コンパイラは [`go-mrbc`](https://github.com/onohiroki/go-mrbc) の
`bytecode` パッケージ（MIT）をリンクします。CPython（PSF-2.0）はパーサと
テストオラクルとして起動しますが、リンクも再配布も行いません。
[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) と
[NOTICE](NOTICE) を参照してください。

ユーザーの Python プログラムから生成した `.mrb` は、このプロジェクトの
MIT License の対象ではありません。ライセンスは入力プログラムとユーザーの
配布条件で決まります。
