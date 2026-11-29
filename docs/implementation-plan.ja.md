# py2mrb 実装計画

この文書は、[アーキテクチャ](architecture.md)、[意味論](semantics.md)、
[ロードマップ](roadmap.md) を実際の作業単位に落としたものです。英語の仕様が
正であり、この文書は実装順序・パッケージ構成・直近のタスクを補足します。

## 1. 目的と現状

Python 3 の実用サブセットを mruby 4.0.0 のバイトコード（RITE 04.00）へ
事前コンパイルする、純 Go の単一バイナリを提供します。

- 入力: Python 3.13 文法のソース
- パーサ: 純 Go の [`grove`](https://github.com/ludo-technologies/grove)
- 出力: `bytecode.Irep` または `.mrb`
- 実行: `go-mrbvm`（純 Go）および mruby 4.0.0（参照）
- 対象: クローズドワールドのマクロ言語。`eval`、動的 import、
  サードパーティライブラリ、並行処理は対象外
- 非目標: CPython 完全互換、インタプリタ、JIT、標準ライブラリ全体

現状:

- **M0 完了。** 設計文書、ADR、骨格、パーサ選定を済ませた。
- **M1〜M4 の主要機能を実装済み。** 式、制御構文、関数、クロージャ、
  クラス、例外、`with`、内包表記、ジェネレータ、基本的な `match`、
  デコレータの一部、プロジェクト内 import と実行時モジュールシムが
  `go-mrbvm` と mruby 4.0.0 の両方で動作する。
- **未実装。** ジェネレータの `send`/`throw`/`close`、match の残余・
  位置クラスパターン、`**kwargs`・キーワード専用引数、多重継承、
  相対 import・`import *`、`bytes`、標準ライブラリの大部分。
- **M5 進行中。** 差分実行ランナー、標準モジュール拡充、リリース整備。

## 2. 全体像

```text
Python ソース
  → grove（純 Go パーサ。CPython 互換 AST。Python 3.13）
  → frontend（アダプタ、ファイル名付きエラー）
  → internal/analyze（スコープ・クラス・import・組み込み）
  → internal/ir（Python 固有 IR）
  → internal/codegen（irep 構築）
  → go-mrbc/bytecode（RITE モデル・命令エンコード）
  → .mrb
  → go-mrbvm / mruby 4.0.0（pylib.mrb を先にロード）
```

本番経路で Ruby ソースは生成しません。`go-mrbc` の internal パッケージには
依存せず、共有するのは `go-mrbc/bytecode` だけです。CPython はテスト時の
オラクルに限ります。

## 3. リポジトリ構成

```text
py2mrb/
├── py2mrb.go                 公開 API（Compile / Check）
├── frontend/
│   ├── frontend.go           Parser インターフェースと grove アダプタ
│   ├── frontend_test.go      AST 形状・位置・エラー
│   └── cpython_test.go       CPython テストスイートのパースゲート
├── cmd/
│   ├── py2mrb/               CLI（-c 実装済み）
│   └── pycompat/             差分実行ランナー（M5）
├── internal/
│   ├── analyze/              束縛・クラス・import・組み込み解決
│   ├── ir/                   IR ノード、プリンタ
│   └── codegen/              アセンブラ、レジスタ、irep 構築
├── runtime/
│   ├── pylib/                Ruby 実装（Py.*）
│   └── pylib/test/           mruby 形式のランタイムテスト
├── conformance/              コーパスの埋め込み（M5）
├── scripts/
│   ├── cpython-parse.sh      CPython 取得とパースゲート
│   └── cpython_parse_manifest.py
├── testdata/
│   ├── programs/             実行コーパス
│   ├── errors/               コンパイルエラー
│   └── asm/                  逆アセンブルのゴールデン
├── examples/
└── docs/
```

`frontend` だけを公開パッケージにします。将来パーサを差し替える場合も、
AST 契約とアダプタだけを変えれば済みます。

## 4. マイルストーン

### M0: 設計とパーサ選定（完了）

- リポジトリ骨格、`go.mod`、MIT ライセンス、NOTICE
- アーキテクチャ、意味論、ロードマップ、テスト方針、ADR 0002
- 純 Go `grove` の採用とバージョン固定
- `frontend` アダプタ、`-c`、CPython パースゲート
- CI（gofmt / vet / test / build / cpython-parse）

### M1: フロントエンドと最初のバイトコード

作業:

1. `frontend` の安定化（完了）
   - `Parser` インターフェース、grove アダプタ、ファイル名付きエラー
   - 構文エラー位置のテスト
2. CPython パースゲート（完了）
   - 3.13.7 の `Lib/test` から `ast.parse` 可能なファイルを列挙
   - 全件を `frontend.Parse` でパース
3. `internal/analyze`（最小）
   - モジュール／関数スコープ、ローカル判定、組み込み解決
4. `internal/ir`（最小）
   - `Const`、`Load`、`Store`、`BinOp`、`Call`、`If`、`While`、`ExprStmt`
5. `internal/codegen`
   - ラベルと fixup を持つアセンブラ
   - `R0=self`、ローカル、テンポラリのレジスタ割り当て
   - `ENTER`、`SEND`、`JMP`、条件分岐
   - プール（int32/int64/bigint/float/string）とシンボル
6. `runtime/pylib`（最小）
   - `Py.truthy`、`Py.add/sub/mul/div/...`、`Py.print`
7. CLI
   - `-o`、`-g`、`--dump-ast`、`--dump-ir`、`--dump-asm`
8. テスト
   - IR プリンタと逆アセンブルのゴールデン
   - 実行コーパス 15 本
   - 不正入力の fuzz

完了条件:

- `print("hello")`、算術、変数、`if`、`while` が `go-mrbvm` で CPython と
  同じ stdout を出す
- 同じ `.mrb` が mruby 4.0.0 でも動く
- エラーに `file:line:col` が付く
- `make cpython-parse` が通る
- `go test ./...` と fuzz が通る

### M2: 関数とデータ

作業:

- `def`、`return`、デフォルト引数、キーワード引数、`*args`、`**kwargs`
- `lambda`、クロージャ、`nonlocal`、再帰
- `Py.bind`（引数束縛）、`Py.call`、`Py.callv`
- リスト、タプル、辞書、範囲、スライス、展開代入、複合代入
- 文字列、f-string、`%` 書式、文字列メソッド
- `for`/`else`、`while`/`else`、`break`、`continue`、`Py.iter`、`next`
- 組み込み関数の第 1 群
- 静的型ヒント（`int`/`str`/`list`/…/unknown）によるヘルパ選択
- CPython の `check_syntax_error` の静的スニペット抽出と位置比較

完了条件:

- 40 本のコーパスが CPython と一致
- 引数束縛のエラー（重複、不足、未知キーワード）が Python と同じ分類
- スライスと負インデックスの境界テストが通る
- 構文エラーのスニペットが CPython と同じ位置で拒否される
- bigint 必要なケースを除き mruby 4.0.0 でも一致

### M3: クラス・例外・with

作業:

- クラス、単一継承、`super()`、インスタンス属性、クラス属性
- `__init__` と dunder 対応表
- `Py.construct`、`Py.getattr`、`Py.setattr`、`Py::BoundMethod`
- 属性解析と動的属性フォールバック
- 例外階層、`raise`、`try`/`except`/`else`/`finally`、`assert`
- `with`、`__enter__`/`__exit__`、例外抑制、ネストした項目
- catch ハンドラ、`JMPUW`、ensure の巻き戻し
- プロジェクト内 import、`__name__`
- `isinstance`、`type`、`id`、`hash`、`callable`、`getattr` 系

完了条件:

- 35 本のコーパス（継承、dunder、例外、`with`、複数モジュール）
- `finally` 内の `return`/`break`/`continue` が CPython と同じ
- `with` が `__exit__` の戻り値で例外を抑制する
- 未捕捉例外が非ゼロ終了し、`-g` で Python の行を指す
- import 循環を位置付きで拒否

### M4: Python らしい機能

作業:

- list/set/dict 内包表記、generator 式（スコープと評価順）
- `yield`、`yield from`、遅延イテレータ
- 組み込みデコレータ（`staticmethod`、`classmethod`、`property`）
- 代入式 `:=`
- `reversed`、`format`、`bin`/`hex`/`oct`、`any`/`all` の短絡
- 未対応構文の診断メッセージ改善

完了条件:

- 25 本のコーパス（内包表記、遅延性、ジェネレータ、デコレータ、
  `finally` との相互作用）
- 大きな遅延パイプラインがリスト化せずに一定メモリで動く
- 延期した構文が文書どおりのエラーで拒否される

### M5: v0.1 リリース

作業:

- `cmd/pycompat`（CPython と py2mrb+go-mrbvm の差分実行）
- 標準モジュール `math`、`sys`（`argv`、`exit`、`stdout`、`stderr`）
- CLI 互換（`-oFILE`、`-o -`、`--`、`-I`）
- デバッグ情報（`DBG`、`LVAR`）とソース行付きバックトレース
- `pylib.mrb` のビルドとロード手順（`gomruby -r`、`mruby -r`）
- サポート表、既知の差異、埋め込みガイド、例
- CPython ビヘイビアテストのスパイク
  - 最小の `unittest` / `test.support` シム
  - 最初の許可リスト（`test_scope`、`test_tuple` など）
- リリースチェックリストとタグ

完了条件:

- 100 本以上の差分コーパスが `go-mrbvm` で一致
- bigint 以外の参照 mruby 実行が一致
- `make cpython-parse` が通る
- 既知の誤コンパイルがない（拒否ケースには必ずテストとメッセージ）
- `go install ...@v0.1.0` が動く

## 5. 実装詳細

### 5.1 フロントエンド

- パーサは `grove`。モジュール疑似バージョン
  `v0.0.0-20260712160838-e7b607824808` で固定。
- `frontend.Parse(filename, src)` が `*ast.Module` を返す。
- エラーは `filename:line:col: message` に整形。
- 文法ターゲットは Python 3.13。Python 3.14 の t-string と PEP 758 の
  括弧なし `except` は、パーサが対応するまで位置付きエラー。
- パースは状態を持たず、並行呼び出し可能。
- パーサ更新は 1 コミットで行い、`make cpython-parse` と
  `frontend` テストを再実行する。

### 5.2 AST の扱い

grove の `python/ast` をそのままフロントエンド AST として使います。

- 2 つ目の Python AST を作らない。`Python.asdl` 全体の写経を避ける。
- 解析結果は AST を書き換えず、ノードポインタをキーにしたサイドテーブルに
  持つ。
- 解析・lowering は `grove/python/ast` を import するが、
  `grove/python/parser` は `frontend` だけが import する。
- 将来パーサを替える場合は `frontend` 内で変換する。

### 5.3 スコープ解析

各スコープに以下を持ちます。

```go
type Scope struct {
    Kind     ScopeKind // Module, Function, Class, Comprehension, Lambda
    Parent   *Scope
    Bindings map[string]*Binding
    Locals   []string  // レジスタ順
}

type Binding struct {
    Name string
    Kind BindingKind // Local, Free, Global, Nonlocal, Builtin, ModuleAttr, ClassAttr
    Slot int
}
```

- 関数内で代入される名前は、出現位置に関係なくローカル。
- `global` / `nonlocal` 宣言を先に収集してから参照を解決。
- クラス本体は外側関数のスコープを閉じない。
- 内包表記は独自スコープ。最外周の iterable だけ外側で評価。
- 組み込みは最後に解決。`print = ...` のようなシャドウを許す。

### 5.4 クラス解析

- `self` 引数名はメソッドごとに先頭引数から取得（慣例に依存しない）。
- `self.x = ...` を集めてインスタンス属性とする。
- クラス本体の代入はクラス属性。可変ならクラス側の辞書に置く。
- `getattr`、`setattr`、`__dict__` を検出したらインスタンス辞書
  フォールバックを有効化。
- dunder は Ruby メソッド／`Py` 操作へ対応付け。
- 単一継承のみ。複数ベースは v0.1 ではエラー。

### 5.5 IR

IR は「Python の意味論を保ったまま、表面構文の揺れを吸収したもの」です。

```text
# x = 1 + 2
Store(x,
  Call(Py.add, [Const(Int("1")), Const(Int("2"))]))

# a and b
If(Py.truthy(Load(a)), Load(b), Load(a))

# for x in xs:
#     body
For(x, Load(xs), [Body...], else: nil)

# with ctx as x:
#     body
With(ctx, x, [Body...])
```

IR ノードは位置情報を持ち、`--dump-ir` で安定したテキストを出力します。
コード生成は IR だけを見ます。

### 5.6 コード生成

- irep はモジュール、関数、メソッド、ラムダ、クラス本体、内包表記、
  ジェネレータ本体ごとに作る。
- レジスタ:
  - `R0`: `self`
  - 引数: `OP_ENTER` のレイアウトに従う
  - ローカル: 引数の後
  - テンポラリ: ローカルの上にスタック
  - `nlocals` と `nregs` を確定してから irep を閉じる
- 呼び出し:
  - 既知の関数・メソッド・クラス → `SEND`
  - 動的 → `Py.call` / `Py.callv`
  - `*` / `**` を含む → 引数を配列・辞書に構築して `Py.callv`
- 演算子: 最初はすべて `Py.*` ヘルパ。最適化は後回し。
- 真偽値: `Py.truthy` を必ず通す。Ruby の `if` に Python の値を直接
  渡さない。
- 制御構文: ラベル + `JMP`。`break`/`continue`/`return` が保護領域を
  出る場合は `JMPUW`。
- 例外: `bytecode.CatchHandler` を組み立て、rescue と ensure を登録。
- `with`: `__enter__` / `__exit__` を呼び、例外時は抑制判定を行う。
- リテラル: `bytecode.IntEntry`、`BigIntEntry`、`FloatEntry`、
  `StringEntry`。bigint プールは 1 バイト長のため 255 桁を超える整数は
  `Py.int_from_str`、65,535 バイトを超える文字列は `Py.concat_str` を使う。
- デバッグ: Python の行を `bytecode.DebugLine` に記録。ローカル名は
  `Irep.LocalNames`。

アセンブラは `go-mrbc` の `internal/compiler/asm.go` と同じ考え方
（ラベル、fixup、catch 参照）を py2mrb 内で実装します。internal は
import できないため、コードは共有せず設計だけを踏襲します。

### 5.7 ランタイム `pylib`

Ruby で書き、`go-mrbc` で `pylib.mrb` にコンパイルします。

- `Py` モジュール: 真偽値、等価、順序、算術、ビット演算、`len`、
  添字、スライス、反復、呼び出し、属性、`str`/`repr`/`hash`、組み込み。
- `Py::Tuple`: 不変シーケンス。`hash`/`eql?` を Python 準拠に。
- `Py::Dict`: キー正規化（`1`/`1.0`/`True`）と挿入順。
- `Py::Set`: 同じキー正規化。
- `Py::Range`: `start`/`stop`/`step`。
- `Py::BoundMethod`: `obj.method` の値。
- `Py::Module`: モジュールオブジェクトと globals。
- `Py::BaseException` 以下の例外階層。
- `Py::Stdlib::Math` / `Py::Stdlib::Sys`。

ロード:

```sh
gomruby -r pylib.mrb program.mrb
mruby   -r pylib.mrb program.mrb
```

性能問題が出たヘルパは、後から `go-mrbvm` のネイティブ関数で同じ API を
実装できます。生成バイトコードは変えません。

### 5.8 モジュールとグローバル

- プロジェクト内モジュールはコンパイル時に読み込み、依存順にルート irep へ
  フラット化する。
- 各モジュールには `__py_<name>__` のプレフィックスを付け、関数・クラスを
  その名前で定義する。モジュール変数は
  `$py___py_<name>__<var>` のような Ruby グローバルに置く。
- `import foo` はコンパイル時の別名として扱い、`foo.func()` や `foo.VAR` を
  プレフィックス付きの直接参照へ変換する。`from foo import name` は
  メソッド・クラス・値を現在のスコープへ束縛する。
- パッケージと `import ... as ...` に対応。import 循環は位置付きで拒否する。
- 標準モジュールは `Py::Math`、`Py::Sys`、`Py::GC` などの実行時オブジェクトに
  対応する。未知のモジュールは実行時 `Py.import_module` /
  `Py.import_from` に落とし、`ImportError` を送出する。
- 相対 import と `import *` は未対応。
- 予約名 `Py`、`__py_*` をユーザーが定義したらエラー。
- `if __name__ == "__main__":` のため、エントリモジュールの `__name__` は
  `"__main__"`、それ以外はドット区切りのモジュール名にする。

## 6. API と CLI

公開 API:

```go
type Options struct {
    FilePath    string
    DebugInfo   bool
    ModulePaths []string
}

func Check(filename string, src []byte) error
func Compile(ctx context.Context, src []byte, opts Options) (*bytecode.Irep, error)
```

CLI は `mrbc` に寄せます。`-c`、`-o`、`-g` は実装済みです。

```text
py2mrb -c prog.py
py2mrb -o prog.mrb prog.py
py2mrb -g -o prog.mrb prog.py
```

`-oFILE` の結合形式、`-I`、`--dump-ast`/`--dump-ir`/`--dump-asm` は今後
対応します。

## 7. テスト計画

詳細は [testing.md](testing.md)。実装上の重点:

- フロントエンド単体テストは Python なしで動く。
- CPython 3.13.7 の `Lib/test` のパース可能ファイル全件をパースする。
  `make cpython-parse` で再現する。
- CPython の `check_syntax_error` スニペットは M2 で位置比較する。
- CPython テストのビヘイビア実行は v0.2 以降。`unittest` /
  `test.support` シムと許可リストを使い、スキップ理由を必ず記録する。
- IR と逆アセンブルはゴールデン。差分レビューを容易にする。
- 実行コーパスは CPython の stdout を正とする。
- `pycompat` は stdout と終了コードを比較。stderr は分類で比較。
- `go-mrbvm` と参照 mruby の両方で実行。bigint ケースはマーク。
- fuzz: フロントエンド（任意バイト列）、アセンブラ、生成 RITE の読み戻し、
  ソースコンパイル。
- ベンチマークは M5 以降。コンパイル時間、パース速度、起動時間、
  遅延パイプラインのメモリを記録。

## 8. リスクと対策

| リスク | 対策 |
| --- | --- |
| パーサが初期段階 | 疑似バージョン固定、CPython ゲート、薄いアダプタ、必要ならフォーク |
| 3.14 構文の欠落 | 3.13 を明示。上流対応後に引き上げる。エラーは位置付き |
| Python と Ruby の意味論差 | すべて `Py.*` に集約。コーパスで差分検出。暗黙の Ruby 挙動に頼らない |
| C mruby の bigint 非搭載 | 参照実行では bigint を有効化。無い場合はケースをマーク |
| 辞書・集合のキー正規化 | `Py.hash_key` を単一実装にし、プロパティテストを追加 |
| ジェネレータの Fiber コスト | 遅延コーパスとメモリ上限テスト。VM の sandbox 制限を利用 |
| スコープの取りこぼし | 束縛表のテーブルテスト。`global`/`nonlocal`/内包表記を重点 |
| CPython テストが内部依存 | 3 層（パース、構文エラー、ビヘイビア許可リスト）で段階的に |
| 未対応構文の黙殺 | ノードごとに「実装」か「明示的エラー」のどちらかを強制 |
| スコープ肥大 | v0.1 の機能表を固定。延期リストを意味論 §17 に明記 |

## 9. 未決事項

1. **grove の更新方針。** 疑似バージョン固定のまま、どのタイミングで
   上流を追うか。ブロッキングバグ時のフォーク範囲。
2. **Python 3.14 対応。** 上流が t-string と PEP 758 に対応したら文法
   ターゲットを上げるか。マクロ DSL では t-string を除外する可能性。
3. **`match` の優先順位。** v0.2 の最初に実装するか、`with` の後か。
4. **CPython ビヘイビアテストの初期許可リスト。** `test_scope`、
   `test_tuple`、`test_bool`、`test_list` のどこから始めるか。
5. **`Py::Tuple` / `Py::Dict` の初期実装範囲。** 最初は Hash の薄いラッパに
   し、キー正規化だけ実装する案。
6. **`pylib` の配布方法。** v0.1 は `-r`、v0.3 で `gomrbpack` 同梱。
7. **C mruby 4.0.0 の bigint ビルド手順。** CI で再現できる形にする。
8. **浮動小数点の `repr`。** CPython と完全一致させる範囲。M2 で共通
   ケース、M5 で境界ケースを決める。

## 10. M1 の直近タスク

1. `internal/analyze` のモジュール／関数スコープとサイドテーブル。
2. `internal/ir` の最小ノードとプリンタ。
3. `internal/codegen` のアセンブラと最小式。
4. `runtime/pylib` の `Py.print` / `Py.truthy` / 算術。
5. CLI の `-o`、`-g`、`--dump-ast`、`--dump-ir`、`--dump-asm`。
6. `testdata/programs/m1` の 15 本。
7. `pycompat` の最小版（まず 1 ケース実行）。
8. フロントエンドの fuzz ターゲット。

各タスクは、実装と同じコミットでテストを追加します。仕様と実装が食い
違った場合は、先に [semantics.md](semantics.md) を更新してから直します。

## 11. 参考

- [grove](https://github.com/ludo-technologies/grove)
- [gopapy](https://github.com/tamnd/gopapy)
- [go-mrbc のアーキテクチャ](https://github.com/onohiroki/go-mrbc/blob/main/docs/architecture.md)
- [go-mrbvm の設計](https://github.com/onohiroki/go-mrbvm/blob/main/docs/architecture.md)
- [mruby 4.0.0](https://github.com/mruby/mruby)
- [CPython 3.13](https://github.com/python/cpython/tree/3.13)
