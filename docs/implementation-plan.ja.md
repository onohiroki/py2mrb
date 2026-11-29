# py2mrb 実装計画

この文書は、[アーキテクチャ](architecture.md)、[意味論](semantics.md)、
[ロードマップ](roadmap.md) を、実際の作業単位に落としたものです。英語の
仕様が正であり、この文書は実装順序・パッケージ構成・直近のタスクを補足
します。

## 1. 目的

Python 3 の実用サブセットを mruby 4.0.0 のバイトコード（RITE 04.00）へ
事前コンパイルする、Go 製の単一バイナリを提供します。

- 入力: Python 3.12 以降のソース
- 出力: `bytecode.Irep` または `.mrb`
- 実行: `go-mrbvm`（純 Go）および mruby 4.0.0（参照）
- 非目標: CPython 完全互換、インタプリタ、JIT、標準ライブラリ全体

現状は **M0（設計）完了直前** です。公開 API と CLI の骨格だけがあり、
`py2mrb.Compile` は `ErrNotImplemented` を返します。

## 2. 全体像

```text
Python ソース
  → CPython ast（v0。JSON）
  → internal/pyast（JSON デコード）
  → internal/syntax（正規化 AST）
  → internal/analyze（スコープ・クラス・import 解析）
  → internal/ir（Python 固有 IR）
  → internal/codegen（irep 構築）
  → go-mrbc/bytecode（RITE モデル・命令エンコード）
  → .mrb
  → go-mrbvm / mruby 4.0.0（pylib.mrb を先にロード）
```

本番経路で Ruby ソースは生成しません。`go-mrbc` の internal パッケージには
依存せず、共有するのは `go-mrbc/bytecode` だけです。

## 3. リポジトリ構成（予定）

```text
py2mrb/
├── py2mrb.go                 公開 API（M0 で骨格）
├── cmd/
│   ├── py2mrb/               CLI
│   └── pycompat/             差分実行ランナー（M5）
├── frontend/
│   ├── parser.go             Parser インターフェース
│   ├── cpython.go            CPython 起動・バージョン検査
│   └── dump_ast.py           AST JSON ダンパー
├── internal/
│   ├── pyast/                JSON → syntax
│   ├── syntax/               正規化 AST と位置情報
│   ├── analyze/              束縛・クラス・import・組み込み解決
│   ├── ir/                   IR ノード、プリンタ
│   └── codegen/              アセンブラ、レジスタ、irep 構築
├── runtime/
│   ├── pylib/                Ruby 実装（Py.*）
│   └── pylib/test/           mruby 形式のランタイムテスト
├── conformance/              コーパスの埋め込み（M5）
├── testdata/
│   ├── ast/                  CPython AST のゴールデン
│   ├── programs/             実行コーパス
│   ├── errors/               コンパイルエラー
│   └── asm/                  逆アセンブルのゴールデン
├── examples/
└── docs/
```

`frontend` だけを公開パッケージにする理由は、将来のパーサ差し替え
（RustPython/WASM）を外部から実装できるようにするためです。それ以外の
コンパイラ内部は `internal` に置きます。

## 4. マイルストーンと作業単位

### M0: 設計（現在）

- [x] リポジトリ骨格、`go.mod`、MIT ライセンス、NOTICE
- [x] 公開 API と CLI のスタブ
- [x] アーキテクチャ、意味論、ロードマップ、テスト方針、ADR
- [x] CI（gofmt / vet / test / build）
- [ ] 設計レビューと未決事項の確定

完了条件: `make check` が通り、v0.1 の全機能に担当マイルストーンが
割り当てられていること。

### M1: フロントエンドと最初のバイトコード

作業:

1. `frontend/dump_ast.py`
   - `ast.parse`、バージョン検査、JSON 出力、構文エラーの JSON 化
   - `-I -S` で隔離実行し、入力プログラムは実行しない
2. `internal/pyast`
   - `type` / `fields` / 位置情報のデコード
   - 定数のタグ付き値（`int` は 10 進文字列）
   - 未知ノードは位置付きエラー。panic しない
3. `internal/syntax`
   - `Module`、`FunctionDef`、`Assign`、`If`、`While`、`Constant`、
     `Name`、`BinOp`、`Call` など最小ノード
   - `Span` を全ノードに持たせる
4. `internal/analyze`（最小）
   - モジュール／関数スコープ、ローカル判定、組み込み解決
5. `internal/ir`（最小）
   - `Const`、`Load`、`Store`、`BinOp`、`Call`、`If`、`While`、`ExprStmt`
6. `internal/codegen`
   - ラベルと fixup を持つアセンブラ
   - `R0=self`、ローカル、テンポラリのレジスタ割り当て
   - `ENTER`、`SEND`、`JMP`、条件分岐
   - プール（int32/int64/bigint/float/string）とシンボル
7. `runtime/pylib`（最小）
   - `Py.truthy`、`Py.add/sub/mul/div/...`、`Py.print`
8. CLI
   - `-o`、`-c`、`-g`、`--dump-pyast`、`--dump-ast`、`--dump-ir`、
     `--dump-asm`、`--python`
9. テスト
   - AST デコードのゴールデン
   - IR プリンタと逆アセンブルのゴールデン
   - 実行コーパス 15 本
   - 不正 JSON の fuzz

完了条件:

- `print("hello")`、算術、変数、`if`、`while` が `go-mrbvm` で CPython と
  同じ stdout を出す
- 同じ `.mrb` が mruby 4.0.0 でも動く
- エラーに `file:line:col` が付く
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

完了条件:

- 40 本のコーパスが CPython と一致
- 引数束縛のエラー（重複、不足、未知キーワード）が Python と同じ分類
- スライスと負インデックスの境界テストが通る
- bigint 必要なケースを除き mruby 4.0.0 でも一致

### M3: クラスと例外

作業:

- クラス、単一継承、`super()`、インスタンス属性、クラス属性
- `__init__`、`__str__`、`__repr__`、`__eq__`、`__len__`、`__iter__` など
- `Py.construct`、`Py.getattr`、`Py.setattr`、`Py::BoundMethod`
- 属性解析と動的属性フォールバック
- 例外階層、`raise`、`try`/`except`/`else`/`finally`、`assert`
- catch ハンドラ、`JMPUW`、ensure の巻き戻し
- プロジェクト内 import、`__name__`
- `isinstance`、`type`、`id`、`hash`、`callable`、`getattr` 系

完了条件:

- 35 本のコーパス（継承、dunder、例外、複数モジュール）
- `finally` 内の `return`/`break`/`continue` が CPython と同じ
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
- CLI 互換（`-oFILE`、`-o -`、`--`、`-I`、`--python`）
- デバッグ情報（`DBG`、`LVAR`）とソース行付きバックトレース
- `pylib.mrb` のビルドとロード手順（`gomruby -r`、`mruby -r`）
- サポート表、既知の差異、埋め込みガイド、例
- リリースチェックリストとタグ

完了条件:

- 100 本以上の差分コーパスが `go-mrbvm` で一致
- bigint 以外の参照 mruby 実行が一致
- 既知の誤コンパイルがない（拒否ケースには必ずテストとメッセージ）
- `go install ...@v0.1.0` が動く

## 5. 実装詳細

### 5.1 CPython ブリッジ

- 起動: `python3 -I -S <script>`。`-I` で環境変数とユーザー site を無視し、
  `-S` で site 初期化を省く。
- 入力はファイルパス。標準入力からのコンパイルは M5 以降で検討。
- 出力は 1 つの JSON。ログや警告は stderr に分離。
- 構文エラーは `{"error": {...}}` として返し、Go 側で
  `py2mrb: file:line:col: message` に整形する。
- タイムアウトと出力サイズ上限を設ける（悪意ある／巨大入力対策）。
- バージョンは `sys.version_info >= (3, 12)` を要求。テストでは 3.12〜
  現在の開発版を許容する。

### 5.2 正規化 AST

CPython のノード名を直接コード生成に使わず、`internal/syntax` の型へ写します。

- `elif` は `orelse` 内の `If` として現れるため、そのまま入れ子で扱う。
- `a < b < c` は 1 つの `Compare`。IR で一時変数に落とす。
- f-string は `JoinedStr` / `FormattedValue`。IR で連結に落とす。
- `for ... else` は `orelse` を持つ `For`。
- `try` は `handlers`、`orelse`、`finalbody`。
- 注釈は解析するが v0.1 では評価しない（既知の差異）。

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
- `__getattr__`、`getattr`、`setattr`、`__dict__` を検出したら
  インスタンス辞書フォールバックを有効化。
- dunder は Ruby メソッド名へ対応付け（例: `__str__` → `to_s`）。
- 単一継承のみ。複数ベースは v0.1 ではエラー。

### 5.5 IR

IR は「Python の意味論を保ったまま、表面構文の揺れを吸収したもの」です。
例:

```text
# x = 1 + 2
Store(x,
  Call(Py.add, [Const(Int("1")), Const(Int("2"))]))

# a and b
If(Py.truthy(Load(a)), Load(b), Load(a))

# for x in xs:
#     body
For(x, Load(xs),
  [Body...],
  else: nil)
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
- リテラル: `bytecode.IntEntry`、`BigIntEntry`、`FloatEntry`、
  `StringEntry`。bigint は 10 進文字列で表現。RITE の bigint プールは
  1 バイト長のため 255 桁を超える整数リテラルは `Py.int_from_str` で
  実行時構築し、65,535 バイトを超える文字列リテラルは分割して
  `Py.concat_str` で連結する。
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

- 関数・クラス・import 名はモジュールオブジェクトの定数。
- 再代入されるモジュール変数と `global` 宣言された名前は、
  モジュールごとの `Py::Dict` に置く。
- 関数内からの読み書きは `Py.module_get/set` 経由。
- 予約名 `Py`、`PyMod_*`、`__py_*` をユーザーが定義したらエラー。
- `if __name__ == "__main__":` のため、エントリモジュールの `__name__` は
  `"__main__"`、それ以外はドット区切りのモジュール名にする。

## 6. API と CLI

公開 API は最小に保ちます。

```go
type Options struct {
    FilePath    string
    DebugInfo   bool
    ModulePaths []string
    PythonPath  string
}

func Compile(ctx context.Context, src []byte, opts Options) (*bytecode.Irep, error)
```

CLI は `mrbc` に寄せます。

```text
py2mrb -o prog.mrb prog.py
py2mrb -c prog.py
py2mrb -g -o prog.mrb prog.py
py2mrb --dump-ir prog.py
py2mrb -I lib --python /usr/bin/python3.12 -o prog.mrb main.py
```

`-oFILE` の結合形式、`-o -`、`--` を M5 で対応します。

## 7. テスト計画

詳細は [testing.md](testing.md)。実装上の重点:

- AST デコードは Python なしで動くゴールデンを持つ。
- 構文解析の実テストだけ Python 3.12+ を要求し、無ければ skip。
- IR と逆アセンブルはゴールデン。差分レビューを容易にする。
- 実行コーパスは CPython の stdout を正とする。
- `pycompat` は stdout と終了コードを比較。stderr は分類で比較。
- `go-mrbvm` と参照 mruby の両方で実行。bigint ケースはマーク。
- fuzz: AST JSON、アセンブラ、生成 RITE の読み戻し、ソースコンパイル。
- ベンチマークは M5 以降。コンパイル時間、起動時間、遅延パイプラインの
  メモリを記録。

## 8. リスクと対策

| リスク | 対策 |
| --- | --- |
| Python AST のバージョン差 | 契約をテストで固定。CI で 3.12〜現在。未知ノードは位置付きエラー |
| Python と Ruby の意味論差 | すべて `Py.*` に集約。コーパスで差分検出。暗黙の Ruby 挙動に頼らない |
| C mruby の bigint 非搭載 | 参照実行では bigint を有効化。無い場合はケースをマーク |
| 辞書・集合のキー正規化 | `Py.hash_key` を単一実装にし、プロパティテストを追加 |
| ジェネレータの Fiber コスト | 遅延コーパスとメモリ上限テスト。VM の sandbox 制限を利用 |
| スコープの取りこぼし | 束縛表のテーブルテスト。`global`/`nonlocal`/内包表記を重点 |
| 未対応構文の黙殺 | ノードごとに「実装」か「明示的エラー」のどちらかを強制 |
| スコープ肥大 | v0.1 の機能表を固定。延期リストを意味論 §17 に明記 |

## 9. 未決事項

M1 着手前に決めるもの:

1. **`Py::Tuple` / `Py::Dict` の初期実装範囲。** M2 でどこまで Python
   準拠にするか。最初は `Py::Dict` を Hash の薄いラッパにし、キー正規化
   だけ実装する案。
2. **関数値の表現。** トップレベル関数を Method、ネストを Proc とする方針
   の詳細（`__name__` など属性をどこまで持つか）。
3. **モジュールグローバルの最適化。** 定数化できる名前の判定条件。
4. **`pylib` の配布方法。** `-r` で渡すか、`gomrbpack` のバンドルに
   同梱するか。v0.1 は `-r`、v0.3 で同梱。
5. **C mruby 4.0.0 の bigint ビルド手順。** CI で再現できる形にする。
6. **`with` / `match` の優先順位。** v0.1 では拒否。v0.2 で `with`、
   その次に `match` を想定。
7. **浮動小数点の `repr`。** CPython と完全一致させる範囲。M2 で共通
   ケース、M5 で境界ケースを決める。
8. **パーサ差し替え時期。** v1.0 を目標にするが、CPython 依存が問題に
   なった時点で前倒しする。

## 10. M1 の直近タスク

1. `frontend/dump_ast.py` と JSON 契約の実装、`testdata/ast` の生成。
2. `internal/pyast` のデコーダとテーブルテスト。
3. `internal/syntax` の最小ノード。
4. `internal/analyze` のモジュール／関数スコープ。
5. `internal/ir` とプリンタ。
6. `internal/codegen` のアセンブラと最小式。
7. `runtime/pylib` の `Py.print` / `Py.truthy` / 算術。
8. CLI の `-o`、`-c`、ダンプ系。
9. `testdata/programs/m1` の 15 本。
10. `pycompat` の最小版（M5 の前倒し。まずは 1 ケース実行）。

各タスクは、実装と同じコミットでテストを追加します。仕様と実装が食い
違った場合は、先に [semantics.md](semantics.md) を更新してから直します。

## 11. 参考

- [go-mrbc のアーキテクチャ](https://github.com/onohiroki/go-mrbc/blob/main/docs/architecture.md)
- [go-mrbvm の設計](https://github.com/onohiroki/go-mrbvm/blob/main/docs/architecture.md)
- [mruby 4.0.0](https://github.com/mruby/mruby)
- [CPython ast](https://docs.python.org/3/library/ast.html)
