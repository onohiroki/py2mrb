# py2mrb

**py2mrb** は、**Python 3** の実用的なサブセットを **mruby 4.1.1 のバイトコード**
（RITE 04.00）へコンパイルする、Go 製のコンパイラです。純 Go の mruby
ツールチェーンでは 3 つ目のリポジトリになります。

| リポジトリ | 役割 | 入力 | 出力 |
| --- | --- | --- | --- |
| [`go-mrbc`](https://github.com/onohiroki/go-mrbc) | Ruby コンパイラ | Ruby ソース | RITE 04.00 |
| [`go-mrbvm`](https://github.com/onohiroki/go-mrbvm) | mruby VM | RITE 04.00 | プログラムの実行 |
| **py2mrb** | Python コンパイラ | Python ソース | RITE 04.00 |

パーサを含めて Go で実装します。Python ソースは純 Go の再帰下降パーサ
[`grove`](https://github.com/ludo-technologies/grove) で解析します。grove は
**Python 3.13** 文法に対して CPython の `ast` 互換の AST と完全な位置情報を
返します。py2mrb は Ruby ソースを経由せず、直接バイトコードを生成します。

> **Status: M1〜M4 の主要機能を実装済み。** Python 3.13 の広いサブセットを
> RITE 04.00 へコンパイルし、`go-mrbvm` と mruby 4.1.1 の両方で実行できます。
> コーパステスト、CPython パースゲート、MicroPython テストのベースラインを
> 備えています。ジェネレータ、基本的な `match`、プロジェクト内 import、
> バイナリデータ（`bytes`/`bytearray`/`memoryview`）、キーワード引数、
> デコレータ、相対 import、ホストモジュールブリッジ、プリコンパイル
> Python モジュール（`-m NAME`）は実装済みです。
> 多重継承の完全な MRO、複素数、async、標準ライブラリ全体はまだ対象外です。

## 目的

- **Go 製 mruby スタックに 2 つ目のマクロ言語を追加する。** `go-mrbc` と
  `go-mrbvm` により、C を使わずに Go アプリへ mruby を組み込めます。
  py2mrb は同じランタイム向けの Python フロントエンドです。
- **ビルド時にコンパイルし、バイトコードを配布する。** 実行時に CPython も
  Python パーサも不要です。
- **純 Go で完結する。** コンパイラ、パーサ、バイトコードライタは cgo も
  別プロセスのインタプリタも使いません。
- **ランタイム契約を共有する。** 生成コードは `go-mrbc` が出力する Ruby の
  バイトコードと同じ RITE 04.00、オペコード、オブジェクトモデルを使います。
- **Python の意味論を明示的に実装する。** 真偽値、等価性、スライス、数値の
  昇格、反復は Ruby と異なります。py2mrb は小さなランタイムライブラリ
  （`Py.*`）を介して Python の意味論を実現します。

## マクロ言語プロファイル

py2mrb は汎用 Python アプリではなく、組み込みマクロスクリプトを対象にします。
クローズドワールドの方針です。

**方針として除外**

- `eval`、`exec`、`compile`、`globals`、`locals`、フレーム内省
- `__import__`、`importlib`、文字列から計算される import
- サードパーティパッケージと C 拡張
- スレッド、プロセス、async/await などの並行処理
- ネットワーク、サブプロセス、ホストが許可しない OS アクセス
- `pickle`、`ctypes`、`gc`、インタプリタ内部モジュール

**可能な範囲で含める**

- Python 3.13 の広い式・文文法
- 関数、クロージャ、クラス、例外、内包表記、ジェネレータ、デコレータ、
  コンテキストマネージャ、基本的なパターンマッチ
- 小さな標準モジュール集合。ファイルと標準入出力は `go-mrbvm` の
  ケイパビリティポリシーで制御

未対応の構文は黙って誤コンパイルせず、位置情報付きのエラーで拒否します。

## パイプライン

```text
Python ソース
    |
    v
grove（純 Go パーサ。CPython 互換 AST。Python 3.13 文法）
    |
    v
py2mrb 解析
    |  スコープ・束縛、クラス・属性、import グラフ、組み込み解決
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
go-mrbvm                      mruby 4.1.1
（純 Go VM）                  （参照 VM）
```

実行時は、生成プログラムと小さな Ruby ランタイム
`runtime/pylib`（`Py` ヘルパー、例外、タプル、辞書、集合）を一緒に
ロードします。

## 直接バイトコードを生成する

- py2mrb が import するのは `go-mrbc/bytecode`（RITE モデルと命令コーデック）
  と `grove`（パーサと AST）です。`go-mrbc` の Ruby パーサやコンパイラには
  依存しません。
- Python の意味論は lowering と `Py` ランタイムで実装します。振る舞いの
  異なる Ruby メソッドに処理を委ねません。
- 生成した `.mrb` は Python 環境なしで `go-mrbvm` と C mruby 4.1.1 の両方で
  実行できます。
- Ruby ソース出力は**テスト用オラクル**として追加する可能性がありますが、
  本番のパイプラインではありません。

## パーサ

フロントエンドは `grove` の薄いアダプタです。モジュールバージョンで固定し、
`frontend.Parser` の背後に隠します。

- **文法:** Python 3.13。Python 3.14 固有の t-string と PEP 758 の
  括弧なし `except` タプルは、パーサが対応するまで位置付きエラーで拒否します。
- **位置:** 行、UTF-8 バイト単位の列、終了位置が CPython の `ast` 契約と
  一致します。
- **検証:** 上流は標準ライブラリ全体で CPython の AST と比較しています。
  py2mrb はさらに CPython 3.13 テストスイートのパース可能な全ファイルを
  パースするゲートを持ちます（[docs/testing.md](docs/testing.md)）。
- **並行性:** パースは状態を持たず、並行呼び出しが安全です。

パーサ選定の比較と理由は
[ADR 0002](docs/adr/0002-pure-go-frontend.md) にあります。

## 目標

- CPython と振る舞いが一致する Python 3 の実用サブセットをコンパイルする。
- `go-mrbvm` と mruby 4.1.1 の両方が受け付ける RITE 04.00 を出力する。
- 未対応構文は黙って誤コンパイルせず、位置情報付きの明確なエラーで拒否する。
- cgo も実行時 Python 依存もない単一の静的 Go バイナリにする。
- エントリモジュールと、それが import するプロジェクト内モジュールを
  コンパイル時に解決するクローズドワールド方式にする。

## 非目標

- CPython の完全互換（メタクラス、デスクリプタ、C 拡張、async/await、
  スレッド、`eval`/`exec`、動的 import、標準ライブラリ全体）。
- Python ソースの実行時解釈。py2mrb は事前コンパイラです。
- `mrbc` とのバイトコード完全一致。振る舞いの参照は CPython、バイトコードの
  参照は `go-mrbvm` と mruby 4.1.1 です。
- 正しさより先の最適化。最初のバックエンドは `go-mrbc` と同様に素直な
  バイトコードを出力します。

## 実装済みの範囲

| 領域 | 状態 |
| --- | --- |
| 式 | リテラル、名前、算術、比較、論理演算、呼び出し、属性、添字、スライス、f-string |
| 文 | 代入（多重代入・複合代入）、`if`/`elif`/`else`、`while`、`for`、`for`/`else`、`while`/`else`、`break`、`continue`、`pass`、`del`、`assert` |
| 関数 | `def`、位置引数・デフォルト引数・`*args`、静的既知関数へのキーワード呼び出し、`return`、再帰、クロージャ、`nonlocal`、`lambda` |
| データ | 多倍長 `int`、`float`、`bool`、`None`、`str`、`list`、`tuple`、`dict`、`set`、スライス、list/dict/set 内包表記 |
| オブジェクト | クラス、単一継承、インスタンス属性・クラス属性、メソッド、主要 dunder、現在のメソッドに対する `super()` |
| デコレータ | `@staticmethod`、`@classmethod`、`@property` |
| コンテキストマネージャ | `with`、`__enter__`、`__exit__`、例外の抑制 |
| 例外 | `try`/`except`/`else`/`finally`、`raise`、組み込み例外階層 |
| パターンマッチ | `match`/`case` のリテラル、シングルトン、キャプチャ、シーケンス／マッピング、キーワードクラスパターン、`|`、ガード |
| ジェネレータ | `yield`/`yield from` を使うジェネレータ関数。ジェネレータ式は先行評価のイテレータ |
| 反復 | シーケンスの `for`、`range`、`enumerate`、`zip`、`map`、`filter`、`reversed` |
| モジュール | プロジェクト内モジュールの `import`/`from ... import`（パッケージ・別名対応）、`math`、`sys`、`os`、`string`、`random`、`bisect`、`struct`、`unittest`、`test.support`、および実行時シム（`gc`、`io`、`array`、`collections`、`time`、`errno`、`ubinascii` など） |
| 組み込み関数 | [docs/semantics.md](docs/semantics.md) に列挙するサブセット |

未対応: ジェネレータの `send`/`throw`/`close`、`**kwargs`・キーワード専用引数、
match の残余・位置クラスパターン、多重継承と C3 MRO、相対 import、
`import *`、複素数、async、スレッド、標準ライブラリの大部分。

既知の差異: CPython の 17 桁の最短浮動小数点表記（VM の短い表記を使う）、
イテレータオブジェクト（`reversed`、`map`、`filter`、`enumerate`、`zip`）の
表示形式、ジェネレータ式が先行評価、トレースバック形式が異なる。

## 例

```python
# examples/hello.py
def greet(name):
    print(f"hello, {name}")

for name in ["alice", "bob"]:
    greet(name)
```

コンパイルと実行:

```sh
py2mrb -o hello.mrb examples/hello.py
gomruby hello.mrb
# hello, alice
# hello, bob
```

参照 VM でも、ランタイムライブラリを読み込まずに同じ `.mrb` を実行できます。

```sh
mruby hello.mrb
```

`py2mrb` は `runtime/pylib/pylib.mrb` を子 irep として生成プログラムへ埋め込みます。
ランタイムは実行時依存ではなくコンパイル時入力です。`-no-runtime` を付けると
`mruby -r pylib.mrb` が必要な従来形式、`-runtime FILE` で別のランタイムを指定できます。

## CLI

```text
py2mrb [switches] program.py

  -o FILE        バイトコードの出力先（既定: program.mrb、- で標準出力）
  -m NAME        import 可能なプリコンパイルモジュールとしてコンパイル
  -I DIR         プロジェクトモジュール検索パスに DIR を追加（複数指定可）
  -c             構文チェックのみ
  -g             デバッグ情報（ソース行）を出力
  -runtime FILE  ランタイムのバイトコード（既定: runtime/pylib/pylib.mrb）
  -no-runtime    ランタイムを埋め込まない（実行時に pylib.mrb が必要）
  -v, --version  バージョン情報を表示
```

`-oFILE` は `-o FILE` の別名として使えます。AST/IR/命令列のダンプは今後対応します。
プリコンパイルモジュールは `-m NAME` でコンパイルし、import するプログラムより
先に同じ VM でロードします。詳細は
[組み込みとホストモジュール](docs/embedding.md#precompiled-python-modules)（英語）
を参照してください。

## Go API

```go
if err := py2mrb.Check("macro.py", source); err != nil {
    // ファイル・行・列付きの構文エラー
}

binary, err := py2mrb.CompileBytes(ctx, source, py2mrb.Options{
    FilePath: "macro.py",
    Runtime:  pylib, // 省略可: 埋め込むランタイムのバイトコード
})

// 実行時に PyHostBridge へ登録される import 可能なモジュール
moduleBinary, err := py2mrb.CompileModuleBytes(ctx, "rayweave", moduleSource, py2mrb.Options{
    FilePath: "rayweave.py",
})
```

`CompileBytes` と `CompileModuleBytes` は RITE ヘッダのコンパイラ名に `PY2M`
を書き込み、言語とランタイム要求を記述した汎用 `META` セクションを追加します
（`language=python`, `requires=pylib`, ランタイム埋め込み時は `embedded=pylib`,
`-m` モジュールでは `module=NAME`）。ホストは実行前に
`py2mrb.ReadMetadata(data)` でこれらの値を確認できます。詳細は
[埋め込みとホストモジュール](docs/embedding.md#bytecode-metadata)（英語）を
参照してください。

`Compile` と `CompileModule` は従来どおり `*bytecode.Irep` を返します。
ヘッダと `META` セクションを付けてシリアライズする場合は
`py2mrb.DumpBinary` を使ってください。

ビルド時に `.mrb` を生成して `//go:embed` で埋め込み、実行時は `go-mrbvm`
だけを使う構成を想定しています。

## 関連リポジトリとの関係

```text
Python ソース ──▶ py2mrb ──▶ RITE 04.00 ──▶ go-mrbvm
                                       └──▶ mruby 4.1.1（参照）

Ruby ソース   ──▶ go-mrbc ─▶ RITE 04.00 ──▶ go-mrbvm
```

```text
py2mrb  ----imports----> go-mrbc/bytecode
py2mrb  ----imports----> grove/python/{parser,ast}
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
- [組み込みとホストモジュール](docs/embedding.md)（英語）
- [ADR 0001: Python フロントエンド（置換済み）](docs/adr/0001-python-frontend.md)（英語）
- [ADR 0002: grove による純 Go フロントエンド](docs/adr/0002-pure-go-frontend.md)（英語）
- [実装計画](docs/implementation-plan.ja.md)（日本語）

## 必要条件

- Go 1.24.6 以上
- `runtime/pylib/pylib.mrb` のビルドに `go-mrbc` v0.3.4（`gomrbc`）
- CPython テストスイートの検証にのみ Python 3.13 以上（ビルドと生成
  プログラムの実行には不要）
- 実行テスト用に `go-mrbvm` v0.3.0
- 参照テスト用に mruby 4.1.1（`mruby`、`mrbc`）
- 大きな `int` を扱う場合は多倍長整数対応 VM（`go-mrbvm` は対応。C mruby
  は bigint gem が必要）

## 開発

```sh
make build          # bin/py2mrb をビルド
make test           # go test ./...
make check          # gofmt、go vet、go test
make pylib          # pylib.mrb をビルド（gomrbc が必要）
make verify         # 1 本のプログラムをコンパイルして mruby／go-mrbvm で実行
make corpus         # コーパスを go-mrbvm で実行
make mp-tests       # MicroPython tests/basics を計測（v1.24.1 を取得）
make cpython-tests  # CPython unittest サブセットをコンパイル・実行
make cpython-parse  # CPython 3.13.7 を取得し、テストスイートをパース
```

両 VM でのエンドツーエンド検証:

```sh
GOMRBC=/path/to/gomrbc \
MRUBY=mruby GOMRUBY=/path/to/gomruby make verify
```

両 VM でコーパスを実行:

```sh
GOMRBC=/path/to/gomrbc make pylib
RBENV_VERSION=mruby-4.1.1 \
GOMRUBY=/path/to/gomruby MRUBY=mruby make corpus
```

`make cpython-parse` は CPython のソース tarball を `.cache/` に取得し、
`ast.parse` が受け付けるファイルのマニフェストを作り、フロントエンドが
すべてパースできることを要求します。

## 作者

[onohiroki](https://github.com/onohiroki) が作成・保守しています。

## ライセンス

このリポジトリのオリジナルコードとドキュメントは **MIT License** です。
[LICENSE](LICENSE) を参照してください。

コンパイラは [`go-mrbc`](https://github.com/onohiroki/go-mrbc) の
`bytecode` パッケージ（MIT）と
[`grove`](https://github.com/ludo-technologies/grove)（MIT、`golang.org/x/text`
(BSD-3-Clause) を使用）をリンクします。CPython（PSF-2.0）はテストオラクル
としてのみ使い、テストスイートはテスト時に取得するため再配布しません。
[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) と [NOTICE](NOTICE) を
参照してください。

ユーザーの Python プログラムから生成した `.mrb` は、このプロジェクトの
MIT License の対象ではありません。ライセンスは入力プログラムとユーザーの
配布条件で決まります。
