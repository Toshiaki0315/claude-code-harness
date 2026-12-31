# Claude Code 開発ハーネス（テンプレート）

人間が要件を書き、AI（Claude Code または Codex）が **実装 → テスト → レビュー → 要件照合 → 修正** のループを回し、
**プッシュの手前まで**（作業ブランチ作成・ローカルコミットまで）を自動で進めるためのファイル一式です。
プッシュとマージは人間が最終確認して行います。

> **非公式のテンプレートです。** 個人が作成したもので、Anthropic や OpenAI が作成・承認・提携しているものではありません。
> 「Claude」「Claude Code」は Anthropic の、「Codex」「ChatGPT」は OpenAI の製品の名前で、このハーネスが対象とするツールを示すために使っています。

## 構成

```
.
├── CLAUDE.md                        # プロジェクトのルール・禁止事項（要カスタマイズ）
├── AGENTS.md                        # Codex 用の入口（CLAUDE.md を読むよう指示する）
├── requirements/
│   ├── _template.md                 # 要件ファイルのテンプレート
│   └── example.md                   # 記入例
├── docs/
│   ├── harness-loop.md              # 開発ループの手順書（終了条件・失敗時対応）
│   └── claude-code-harness-guide.pptx # 使い方のスライド（配布元だけにある）
├── .claude/
│   ├── settings.json                # 権限設定（許可コマンド／禁止操作）＋hook登録＋プッシュ先の無効化
│   ├── agents/
│   │   ├── implementer.md           # 実装担当サブエージェント
│   │   ├── tester.md                # テスト担当サブエージェント
│   │   ├── reviewer.md              # レビュー担当（読むツールだけ。Bash も編集ツールも無い）
│   │   └── requirements-verifier.md # 要件照合担当（編集ツールなし。範囲は「安全設計」を参照）
│   ├── commands/
│   │   ├── dev-loop.md              # /dev-loop <要件ファイル> でループ開始
│   │   └── verify-only.md           # /verify-only <要件ファイル> で照合だけ実行
│   └── hooks/
│       ├── guard-push.sh            # git push 等を機械的にブロックするhook（Codex と共用）
│       └── record-progress.sh       # 担当の開始と終了を記録するhook（ダッシュボード用。Codex と共用）
├── .codex/                          # Codex 用（「Codex で使う」を参照）
│   ├── config.toml                  # 権限設定（サンドボックスの範囲、人間による承認）
│   ├── rules/harness.rules          # 禁止・確認・許可するコマンドの規則
│   ├── hooks.json                   # 上の2つの hook の登録
│   └── agents/*.toml                # 担当4種（.claude/agents/ の指示を読んで動く）
├── .agents/skills/                  # Codex 用の $dev-loop と $verify-only
├── scripts/
│   ├── run-loop.sh                  # ヘッドレス（無人）実行用スクリプト
│   ├── dashboard.sh                 # 工程ごとの回数・状況・残りを1つの画面で見るダッシュボード
│   └── harness-check.sh             # ビルド・テスト・lint・型検査をまとめて実行（成功の確認に使う）
├── create-new.sh                    # プロジェクトの初期化・新規作成コマンド
├── make-zip.sh                      # 配布用 zip の作成（配布元だけにある）
├── tests/                           # ハーネス自体の自動テスト（配布元だけにある）
├── .github/workflows/test.yml       # GitHub 上で tests/ を実行する設定（配布元だけにある）
├── .gitignore / .gitattributes      # ハーネス自体を Git で管理する設定（配布元だけにある）
├── LICENSE                          # ハーネスのライセンス（配布元だけにある）
└── gui.html                         # 仕組みの図解、進み具合と結果の表示、各種フォーム（単一HTML）
```

まず `gui.html` をブラウザで開く。「はじめに」のタブに最初の1回の手順があり、
「仕組み」と「権限」のタブで、流れ・役割分担・権限設定が図解で分かる。
結果の良し悪しは、ロボットの表情と色でも示す。絵はすべて `gui.html` の中で描くので、画像のファイルは要らない。

「プロジェクト」のタブでフォルダを1回選ぶと、次のものを表示する（Chrome と Edge だけ）。
ページを表示している間は、5秒ごとに読み直す。読み取りだけで、書き込みの許可は求めない。

- 進み具合。今の状況、工程ごとの回数と時間、残りの条件と指摘、履歴を、ターミナルのダッシュボードと同じ記録から描く
  （後述の「進み具合を見る」）。記録が無いプロジェクトでは、AI が書いた経過（反復の回数、済んだ段階）だけを表示する
- 要件の一覧と状況（未着手、実行中、達成、失敗など）、回数、時間と、書き残しの `{{...}}` の場所
- 無人モードの履歴と、それぞれの結果

Safari などでは、「実行結果」と「権限」のタブで、ファイルを1つずつ選ぶ。

フォームからは、次のものを生成・コピー・ダウンロードできる。

- 要件ファイル（Markdown）。機能の追加、不具合の修正、作り直しなどの形をカードで選ぶと、ひな型から書き始められる。
  既存ファイルの読み込み（ファイル選択／貼り付け）→編集→再生成もできる
  （フォームに無いセクションは末尾に保持される）。検証方法の書き忘れやあいまいな言葉を知らせ、
  Claude Code と Codex の実行コマンドもコピーできる。
  書きかけの下書きは、そのブラウザの中にだけ自動で保存し、いくつでも残せる
- `CLAUDE.md` への追記用ルール断片（カテゴリ別。既存セクションへの追記と新規セクション追加）
- README「改善履歴」の表に追記する1行
- `.claude/settings.json` の `permissions`（allow / ask / deny）へマージする権限ルールとJSON断片。
  今の設定を読み込めば、足した後のファイル全体も作る。Codex 用の規則（`.codex/rules/harness.rules` に足す行）も作れる

「実行結果」のタブは、無人モードの成否、次にすること、条件ごとの判定、拒否された操作、使用量を表示する。
次にすることは、成功なら差分の確認からプッシュまで、失敗ならログイン切れや利用枠の上限などの原因ごとに、
実行するコマンドを付けて並べる。「手動:」の条件は、確かめたものに印を付けられる。
条件ごとの判定は最終報告の文章から読み取るので、読み取れない書き方のときは最終報告の全文で確かめる。

「権限」のタブでは、コマンドやファイルの操作が許可・確認・禁止のどれになるかを、今の設定で確かめられる。
Claude Code 2.1.358 で測った動きをまねた目安で、hook が止めるものとユーザー共通の設定は含まない。

GUIは説明・断片の生成・状態と記録の表示のみで、AI の実行も実ファイルへの直接書き込み・自動反映も行わない。
外部への通信もしない。
生成結果をコピー／ダウンロードして、対象ファイルの該当箇所へ自分で貼り付けること。
権限の `allow` を広げる断片は、貼り付ける前に必ず内容を確認すること。

## Claude Code のバージョン

ターミナル版の Claude Code 2.1.358 で動作を確認している。使う前に最新版へ更新しておくこと。

```sh
claude update      # 最新版に更新する
claude --version   # 今のバージョンを確認する
```

hook が起動できないときにコマンドを止める設定（`onFailure`）には 2.1.295 以降が、
無人モード（`--permission-prompts`）には 2.1.259 以降が、
使用量の上限に達したときの自動再開（後述）には 2.1.234 以降が必要。

## 新規プロジェクトの始め方

### 方法1: zip を展開して、そのフォルダで始める（基本）

```sh
mkdir my-app && cd my-app
unzip /path/to/claude-code-harness.zip
./create-new.sh
```

引数を付けずに実行すると、次の内容を順に質問し、答えに合わせてプロジェクトを作る。
最後に確認の画面が出て、`y` と答えるまでは何も作成しない（Ctrl-C でいつでも中止できる）。

| 質問 | 答え方 |
|---|---|
| 作業フォルダ | 展開したこのフォルダをそのまま使う（既定）か、別の場所のパスを入力する |
| 開発言語 | TypeScript / Rust / GDScript（Godot）/ Python / その他（言語名を入力） |
| フレームワーク | TypeScript: 使わない / React + Vite / Next.js / Tauri v2 / その他（入力）<br>Rust: 使わない / Axum / Tauri v2 / その他（入力）<br>Python: 使わない / FastAPI / Django / その他（入力） |
| コマンド | 開発言語が「その他」のときだけ。テスト（必須）、ビルド、lint、フォーマット |
| プロジェクト名 | 既定はフォルダ名 |
| 概要 | 1行。後で書く場合は Enter |

- 選んだフレームワークは、`CLAUDE.md` の技術スタックと、最初の要件（作るもの、追加してよい依存）に反映される。
  フレームワーク本体は、この段階ではインストールされない。
- 「その他」で入力したコマンドは、`.claude/settings.json` の allow と Codex 用の規則に追加され、開発ループが確認なしで実行する。
  `git`、`rm`、`curl` などのコマンドと、`&&` や `|` を使うものは登録できない。
- 別の場所を選ぶ場合、親フォルダは先に作っておく。中身のあるフォルダは選べない（空のフォルダは選べる）。

質問なしで初期化する場合は、種別を指定する。

```sh
./create-new.sh --type typescript
```

- `--type` などのオプションを付けて名前を付けずに実行すると、展開したフォルダをそのまま初期化する。
  プロジェクト名はフォルダ名になる。フレームワークの指定はできない。
- 端末以外（スクリプトなど）から引数なしで実行した場合は、質問せずに `generic` で初期化する。

質問に答える場合も、種別を指定する場合も、次のように動く。

- Finder で zip をダブルクリックすると `claude-code-harness` フォルダに展開される。
  その場合は、フォルダ名をプロジェクト名に変えてから、その中で実行する。
- 初期化が終わると `create-new.sh` 自身は削除される（プロジェクトには不要なため）。
  やり直す場合は zip を展開し直す。
- 書き換えるのは、zip から展開した `CLAUDE.md`、`README.md`、`.claude/settings.json` だけ。
  `.gitignore` があれば、足りない行だけを追記する。
- それ以外の、フォルダに元からあったファイルは変更せず、初回コミットにも含めない（一覧で知らせる）。
  新しく作るファイル（`docs/harness-readme.md`、`requirements/<日付>-setup.md`）と同じ名前のものがある場合や、
  `.claude/settings.json`、`AGENTS.md`、`.codex/` の設定がハーネスのものでない場合は、何も変更せずに止まる。
- 途中で中断した場合（Ctrl-C）、ファイルの配置が終わっていればプロジェクトは消さずに残す。
- 既に git リポジトリならそのまま使う。コミット履歴がある場合、自動コミットはしない。

### 方法2: ハーネスを1か所に置き、名前を付けて作る

```sh
~/claude-code-harness/create-new.sh my-tool --type rust --dir ~/projects
```

- 作成先は `--dir` で指定したフォルダの直下（この例では `~/projects/my-tool`）。
  `--dir` を省くと、コマンドを実行したときのカレントディレクトリの直下。
- ハーネスのフォルダの中で `--dir` を付けずに実行すると、フォルダが二重になるため止まる。
- 作成先に同名のファイル／フォルダがある場合は、上書きせずエラーで止まる（`--force` は無い）。

### 初期化した後にやること

1. `CLAUDE.md` と `README.md` に要記入項目（`{{...}}`。概要など）が残っていれば、埋めてコミットする。
   未コミットの変更が残っていると開発ループは止まる。
   コミットは自分のターミナルで行う（Claude Code と Codex からの main へのコミットは、hook が止める）。
2. Claude Code で `/dev-loop requirements/<日付>-setup.md` を実行する。
   これは自動で作られる最初の要件で、ビルドとテストが動く最小構成
   （`package.json`、`Cargo.toml`、`pyproject.toml`、`Makefile` など）を作る。
   追加してよい依存も書いてあるので、変えたい場合は実行前に書き換える。
   依存の追加などで確認が出るため、対話モードで実行する。
   - Claude Code を初めて起動すると、フォルダを信頼するか聞かれる。
     **最初は「No, exit」が選ばれている**ので、↓キーで「Yes, I trust this folder」に合わせてから Enter を押す。
     そのまま Enter を押すと、何も実行せずに終了する。その場合は、もう一度起動すればよい。
3. 以降は要件を書いて `/dev-loop requirements/<要件ファイル>.md` を実行する。

### 共通の動作

- `--type` は `rust` / `typescript` / `python` / `tauri` / `godot` / `generic`（既定 `generic`）。
  `python` は uv + pytest + ruff + mypy 構成、`tauri` は TypeScript + Rust + Tauri v2 構成（どちらも下記）。
  `CLAUDE.md` の技術スタック・主要ディレクトリ・コマンド表、
  `.claude/settings.json` の許可コマンド（allow / ask）、`.codex/rules/harness.rules`、最初の要件を種別に合わせて調整する。
  プッシュ禁止などの deny は種別によらず固定。
- プロジェクト名は `CLAUDE.md` / `README.md` に自動で入る。
  置換できなかった `{{...}}` は「要記入」として一覧表示される。
- `git init`（ブランチ `main`）と初回コミットまで既定で行う。プッシュはしない。
  `--no-git` で git 初期化なし、`--no-commit` で初回コミットなしにできる。
  git の `user.name` / `user.email` が未設定の場合は、警告を出して初回コミットだけ省く。
- この README は、プロジェクトの `README.md`（雛形）と衝突しないよう
  `docs/harness-readme.md` として配置される。改善履歴はそちらに追記していく。

#### `--type python`（uv + pytest + ruff + mypy）の場合

[uv](https://docs.astral.sh/uv/getting-started/installation/) が必要。入っていない場合は、初期化の最後に知らせる。
仮想環境（`.venv/`）の作成と依存のインストールは uv が行うので、有効化（activate）は要らない。

| 用途 | コマンド |
|---|---|
| ビルド | なし（配布用のパッケージを作る場合は、`uv build` を `CLAUDE.md` と allow に追加する） |
| テスト | `uv run --locked pytest` |
| lint | `uv run --locked ruff check` |
| 型検査 | `uv run --locked mypy .` |
| フォーマット | `uv run --locked ruff format` |

- `.claude/settings.json` の allow に入る Python 用のコマンドは、上の4つだけ。`uv run python` や `uv sync` などは、
  実行前に確認が出る（無人モードでは拒否される）。依存の追加（`uv add`）は ask。
- `pyproject.toml` を直接書き換えて依存を足しても、`--locked` が付いているので、確認なしにはインストールされない
  （「安全設計」の「依存の追加」を参照）。
- 最初の要件では、ソースを `uv_build` でパッケージにする（Django を除く）。
  パッケージにしないと、テスト以外（`uv run <コマンド名>` など）から読み込めないため。
- `ruff format` は Markdown の中の Python コードも書き換える。要件や文書が変わらないよう、
  最初の要件で対象から外す設定を入れる。
- uv を使わない場合は、質問の「開発言語」で「その他」を選び、自分のコマンドを入力する。

#### `--type tauri`（TypeScript + Rust + Tauri v2）の場合

```sh
./create-new.sh --type tauri
# または zsh 関数設定後: create new my-app --type tauri
```

- `CLAUDE.md` の技術スタック・主要ディレクトリ（`src/`＝フロントエンド、
  `src-tauri/`＝Tauri バックエンド、`crates/`＝Rust コア、`tests/`）と
  コマンド表（`npm run build` / `npm test` / `npm run typecheck` / `npm run format`、
  `cargo test|clippy --locked --manifest-path src-tauri/Cargo.toml`、`cargo fmt --manifest-path src-tauri/Cargo.toml`、
  `npm run tauri dev` / `npm run tauri build`）が Tauri 構成で生成される。
  コーディング規約にはフロントと Rust の境界（invoke / Channel、serde の型）と
  Tauri 権限（capabilities）変更時の注意も入る。
- `.claude/settings.json` の allow は cargo 系＋npm 系。依存追加
  （`npm install` / `cargo add`）と、GUI・開発サーバーを起動して止まらない
  コマンド（`npm run dev` / `npm run tauri` / `npx tauri` / `cargo tauri`）は
  ask（実行前に確認）。プッシュ禁止などの deny は他種別と同じく固定。
- `.gitignore` は `node_modules/`、`dist/`、`target/`、`src-tauri/target/`、
  `src-tauri/gen/schemas/` 等を含む Tauri 向け。
- **Tauri アプリ本体の雛形は `create-new.sh` では生成しない。** `package.json`、
  `src-tauri/Cargo.toml`、`src-tauri/tauri.conf.json` 等は、最初の要件
  （`requirements/<日付>-setup.md`）で作る。自分で公式雛形を使う場合は、
  別フォルダに生成してから取り込む。

  ```sh
  npm create tauri-app@latest   # 別フォルダに生成される
  ```

  生成された `src/`・`src-tauri/`・`package.json` 等をプロジェクトへ移し、
  `CLAUDE.md` / `.claude/` / `requirements/` 等のハーネス側ファイルは
  上書きしないこと。既存プロジェクト（Rust コア＋TypeScript＋Tauri v2）の
  構成を持ち込む場合も同様で、ハーネス側を残してアプリ側を合わせる。
- Rust ワークスペース構成（ルート `Cargo.toml` ＋ `crates/`）にする場合は、
  `CLAUDE.md` の cargo コマンドを `--manifest-path src-tauri/Cargo.toml` から
  `--workspace` 形式に直すこと。`crates/` を使わない場合は削除してよい。

### `create new <プロジェクト名>` で呼べるようにする（zsh）

ハーネス一式を例えば `~/claude-code-harness` に置いた場合、`~/.zshrc` に次を書くと
どこからでも `create new my-game --type godot` と呼べる。
`create new` だけなら、作業フォルダから順に質問する。

```sh
create() {
  if [ "$1" = "new" ]; then
    shift
    ~/claude-code-harness/create-new.sh "$@"
  else
    echo "使い方: create new <プロジェクト名> [--type rust|typescript|python|tauri|godot|generic]" >&2
    return 1
  fi
}
```

置き場所が違う場合はパスを合わせること。単に別名でよければ
`alias create-new='~/claude-code-harness/create-new.sh'` でもよい。

## 配布用 zip の作成（make-zip.sh）

```sh
./make-zip.sh    # dist/claude-code-harness.zip ができる
```

- 配布に必要なファイルだけを入れる。`.claude/settings.local.json`（個人用の許可設定）などは入らない。
- 手作業で `zip -r x.zip *` とすると `.claude/` が抜けるため、必ずこのスクリプトで作る。
- 作った zip は、一時フォルダで展開と初期化を試してから `dist/` に置く。失敗したら置き換えない。
- `make-zip.sh` 自体は zip に入らない。`create-new.sh` はこのファイルの有無で配布元を見分け、
  配布元のフォルダを誤って初期化しないようにしている。
- ハーネスにファイルを増やしたら、`make-zip.sh` の `FILES` と `create-new.sh` の両方に追加する。
  配布しないファイルなら、`.gitattributes` に `export-ignore` を付けて加える。

## GitHub での管理（配布元）

ハーネス自体は、配布元のフォルダを1つの Git リポジトリとして管理する。
プッシュや公開は Claude Code には任せず、人間がターミナルで実行する。

### 最初の1回: GitHub にリポジトリを作る

```sh
gh repo create claude-code-harness --private --source . --remote origin
git push -u origin main
```

`--private` は自分と招待した人だけが見られる設定。公開する場合は `--public` にする。

### 変更するとき

```sh
git switch -c <ブランチ名>    # main では作業しない
# ファイルを直し、「改善履歴」に1行追記する
tests/run.sh                  # zip を作り直し、全ての確認を実行する
git add -A
git commit -m "<変更の内容>"
git push -u origin <ブランチ名>
gh pr create                  # 内容を確認し、GitHub で main にマージする
```

### 自動テスト

```sh
tests/run.sh    # zip を作り直してから、全ての確認を並行して実行する（1分ほど）
```

`main` へのプッシュとプルリクエストでは、GitHub Actions が同じものを Linux と macOS で実行する。
本物の AI は呼び出さないので、利用枠は消費しない。
Python のコマンドの確認には uv とネットワーク接続が、下の確認には Claude Code が必要で、
使えない環境では省略する（`skipped` と表示する）。GitHub Actions には両方を入れてあり、省略されたら失敗にする。

`tests/test_claude.py` は、インストールしてある Claude Code を、モデルの代わりに決まった操作を返すサーバー
（自分のパソコンの中だけで動く）につなぎ、どの操作が通り、どれが止まるかを確かめる。無人モードも最初から最後まで流す。
**Claude Code を更新したら実行し、権限や hook の効き方が変わっていないかを見るとよい。**
モデルが指示に従うかどうかは、このテストでは分からない。

### 配布するとき

zip はコミットせず、GitHub の Releases に添付する。

```sh
git switch main
git pull
./make-zip.sh
gh release create v<番号> dist/claude-code-harness.zip --title "v<番号>" --generate-notes
```

受け取る人は、Releases から `claude-code-harness.zip` をダウンロードして「方法1」で始める。
GitHub の「Download ZIP」や「Source code」も中身は同じだが、`claude-code-harness-main` のような
フォルダに入った状態で展開される。

### 別のPCで使うとき

`git clone` したフォルダは配布元になる。その中で `./create-new.sh` を実行し、
作業フォルダに別の場所を入力すると、新しいプロジェクトを作れる。

### Git に入れないもの

`dist/`（作った zip）、`.claude/settings.local.json`（個人用の許可設定）、`.harness-logs/`、`.env`。

## 導入手順（既存リポジトリへ入れる場合）

1. **配布用 zip を空のフォルダに展開し**、その中身を対象リポジトリのルートにコピーする。

   ```sh
   unzip claude-code-harness.zip -d claude-code-harness
   rsync -av --ignore-existing --exclude .git --exclude /.gitignore --exclude /.gitattributes \
     --exclude /.github --exclude /tests --exclude /LICENSE --exclude /README.md \
     --exclude /create-new.sh --exclude /make-zip.sh --exclude /dist \
     --exclude settings.local.json --exclude .harness-logs --exclude .DS_Store \
     claude-code-harness/ /path/to/your-repo/
   ```

   - `--ignore-existing` を付けているので、対象リポジトリに既にあるファイルは上書きされない。
     `CLAUDE.md`、`AGENTS.md`、`.claude/settings.json`、`.codex/` の設定が既にある場合は、
     必要なセクション（特に「絶対禁止事項」と、権限設定の `env`・`permissions`・`hooks`）を手でマージすること。
   - **`--exclude .git` を外さないこと。** `git clone` したフォルダからコピーすると、
     対象リポジトリの履歴が配布元のものに置き換わる。
   - 対象リポジトリの `.gitignore` に `.harness-logs/` と `.claude/settings.local.json` を追加する。
   - `README.md`（このファイル）はコピーしなくてよい。残す場合は名前を変えること。

2. `CLAUDE.md` の `{{...}}` プレースホルダを埋める。
   特に **ビルド／テスト／lint コマンド** は必ず実プロジェクトのものに合わせる。

3. `.claude/settings.json` の `permissions.allow` に、プロジェクトで使う
   ビルド・テストコマンドを追加する（例: `Bash(cargo test --locked:*)`, `Bash(npm test:*)`）。
   ここに無いコマンドは無人実行時に拒否され、ループが止まる。
   Codex でも使う場合は、サンドボックスの中で動かないコマンドだけを `.codex/rules/harness.rules` に追加する。

4. hook とスクリプトに実行権限を付ける。

   ```sh
   chmod +x .claude/hooks/*.sh scripts/run-loop.sh scripts/harness-check.sh scripts/dashboard.sh
   ```

5. Claude Code を起動して `/permissions` と `/hooks` で設定が読み込まれているか確認する。
   `claude doctor` でも設定エラーを確認できる。

## 使い方

### 対話モード（推奨：最初はこれ）

1. `requirements/_template.md` をコピーして要件を書く（例: `requirements/2026-12-30-foo.md`）。
2. Claude Code で実行する。

   ```
   /dev-loop requirements/2026-12-30-foo.md
   ```

   要件ファイルはコミットしなくてよい（ループが作業ブランチにコミットする）。
   それ以外に未コミットの変更があると、巻き込みを防ぐため停止する。
   進み具合は、別のターミナルで `scripts/dashboard.sh` を実行するか、`gui.html` の「プロジェクト」のタブで見る
   （後述の「進み具合を見る」）。

3. ループが終わると、作業ブランチ上に反復ごとのコミットができ、最終報告が出る。
4. 人間が `git diff main...HEAD` 等で確認し、問題なければ自分でプッシュする。
   コミットを1つにまとめたい場合は、マージするときに GitHub の「Squash and merge」を選ぶ。
5. 次の要件は、`git switch main` で戻ってから始める（ループは、作業ブランチにいるまま終わる）。
   戻り忘れても、前の要件の変更の上に積み上がらないように、ループは始まる前に止まる。
   前の変更の上に積み上げたいときは、自分で `git switch -c harness/<要件ID>` を実行してから始める。

#### 確認画面の読み方

許可していないコマンドを実行するときは、確認画面で止まる。選択肢は Claude Code 本体の文言なので、
英語のまま変えられない（2.1.358 で確認）。
要件ファイルや `CLAUDE.md` などを編集するときも止まる。開発ループの途中で出たら、合否の基準が変わろうとしている
ということなので、内容を確かめる（「安全設計」の「合否の基準」を参照）。

| 表示 | 意味 |
|---|---|
| `Do you want to proceed?` | 実行してよいですか |
| `Yes` | **今回だけ許可する（普段はこれを選ぶ）** |
| `Yes, and don't ask again for: …` | 表示された形のコマンドを、今後は確認なしで許可する |
| `Yes, and switch to auto mode` | 今後の確認を、自動の判断に任せる |
| `No` | 許可しない |
| `esc to cancel` | Esc キーで取りやめる |

- 「今後は確認なし」は、`uv run *` のように範囲が広いことがある。`uv run` で始まるものは何でも通るようになるので、
  選ぶ前に表示された形を確かめる。選んだ内容は `.claude/settings.local.json` に残る。
- コマンドと一緒に出る1行の説明は、日本語で書くよう `CLAUDE.md` と各担当に指示してある。
  指示なので、付かないことや、内容が正確でないこともある。**判断はコマンドそのものを見て行う。**
  説明がない場合は `Run shell command` と表示される。

### 無人モード（ヘッドレス）

```sh
scripts/run-loop.sh requirements/2026-12-30-foo.md
```

`/dev-loop` と同じ指示を、`claude -p` で非対話実行する。ターン数と予算の上限付き。

**初めて使う前に、対話モードで一度開いてフォルダを信頼しておくこと。**

1. ログインしていなければ `claude auth login` を実行する
   （デスクトップアプリとは別に、ターミナル版のログインが必要）。
2. プロジェクトのフォルダで `claude` を起動し、信頼するか聞かれたら内容を確認して承認する
   （最初は「No, exit」が選ばれているので、↓キーで「Yes」に合わせてから Enter）。
   入力欄が出たら `/exit` で終了してよい。

信頼していないフォルダでは `.claude/settings.json` の allow が全て無視され、
`npm test` などの許可済みコマンドも拒否される。

確認（ask）が必要なコマンドは無人では実行できないため、最初の土台作りは対話モードで行うこと。
ログは `.harness-logs/` に残る。終わったら結果JSONと `git log` / `git diff` を確認すること。

| 終了コード | 意味 |
|---|---|
| 0 | ループが成功し、その報告が実際の状態とも合っていた。人間が確かめる条件が残っていれば、一覧が表示される |
| 2 | 最後まで動いたが、要件を満たせずに終わった |
| 3 | 最後まで動いたが、成功したかを判定できなかった（最終報告に結果の行がない） |
| 4 | 成功と報告されたが、実際の状態と食い違っていた。何が違うかが表示される |
| それ以外 | 途中で止まった（ログイン切れ、ターン数や予算の上限など）。理由が表示される |

成功かどうかは、Claude が最終報告の最後に書く `HARNESS_RESULT=success` / `failure` で見分けている。
これは自己申告なので、`success` のときは `run-loop.sh` が次のことを確かめ、1つでも違えば 4 で終わる。

- 作業ブランチにコミットがあり、コミットされていない変更が残っていない（main に直接コミットされていない）
- 要件ファイルと、合否の基準や権限を決めるファイル（`CLAUDE.md`、`.claude/` など）が変わっていない
- 4つの担当が全て動いた
- `CLAUDE.md` のコマンド表にある、ビルド・テスト・lint・型検査が通る（`scripts/harness-check.sh` でもう一度実行する）

要件どおりの中身かどうかまでは確かめられない。0 で終わっても、内容は人間が確認すること。

- 拒否された操作があれば、終わったときに一覧を表示する。止まった原因を探す手がかりになる。
  開発に必要なコマンドなら、`CLAUDE.md` のコマンド表と `.claude/settings.json` の allow に追加する。
  要件ファイルの編集や `git push` のように、わざと止めているものも並ぶ。
- フォーマットのコマンドが `CLAUDE.md` や要件ファイルまで書き換えると、4 になる。フォーマットの対象から外しておく
  （`typescript` と `tauri` では、最初の要件にその設定が入っている）。
- 担当の作業は、終わるまで待つ。`claude -p` のままだと、バックグラウンドで動く担当は10分で打ち切られる。
  1つのコマンドは10分で打ち切る。それより長いビルドがあれば、`BASH_DEFAULT_TIMEOUT_MS`（ミリ秒）を増やして実行する。
- `scripts/harness-check.sh` は、手で実行してもよい。対象は、コマンド表の用途が「ビルド」の行と、「テスト」「lint」「型検査」を
  含む行。コマンドは、表のとおりバッククォートで囲んでおく。

### 進み具合を見る（ダッシュボード）

ループを動かしている間に、**別のターミナル**を開いて、プロジェクトのフォルダで実行する。
対話モードでも無人モードでも、Codex でも同じように使える。

```sh
scripts/dashboard.sh
```

最後に動いた要件を大きく、ほかの要件を一覧で表示する。1秒ごとに更新し、`q` で終わる。

| 欄 | 分かること |
|---|---|
| 状況 | 実行中、承認待ち、返事待ち、達成、失敗など。止まっているときは、理由と次にすることも出る |
| 反復 | 何回目か（上限は何回か）と、どの担当の結果を受けてやり直したか |
| 工程 | 実装・テスト・レビュー・要件照合の、実行した回数と、直近・合計の時間 |
| 残り | 受け入れ条件の達成数と残っている条件、直すべきレビュー指摘、この反復で残っている工程、コミット |
| 全体 | 全ての要件の状況、工程ごとの回数、時間と、その合計 |
| 履歴 | 担当ごとの結果と、承認を求めた操作（無人モードでは、そのまま拒否される） |

- 要件を選んで大きく表示するときは `scripts/dashboard.sh requirements/<ファイル>.md`、
  今の状態を1回だけ表示するときは `scripts/dashboard.sh --once` を実行する。
- 読むだけで、ファイルも Git も書き換えない。AI も呼ばないので、利用枠は消費しない。
- 数字の元は、`.claude/hooks/record-progress.sh` が担当の開始と終了のたびに `.harness-logs/progress.jsonl` へ書く記録と、
  Git と、要件ファイル。達成数と指摘の数だけは、照合担当とレビュー担当の報告から数えるので、担当の判定が誤っていれば同じように誤る。
- この hook は見るだけで、操作を許可も拒否もしない。動かなくてもループは止まらず、画面に出なくなるだけ。
  hook を入れる前の作業は「記録なし」と表示する。
- 「履歴」には、最初から禁止してある操作（`git push` など）の拒否は出ない。Claude Code の無人モードでは、終わったときに一覧が出る。
- 「承認待ち」は、許可した後も、その操作が終わるまで残る。「動きなし」は、AI の会話の記録が10分間増えていないという意味で、
  長いコマンドの途中でも出る。
- `python3`（3.8 以上）が必要。画面の幅は76桁以上がよく、96桁以上なら時間のグラフも出る。

#### ブラウザで見る

`gui.html` の「プロジェクト」のタブでフォルダを選ぶと、同じ記録が「進み具合」に出る（Chrome と Edge）。
最後に動いた要件を表示し、要件の一覧の「進み具合」を押すと、ほかの要件に切り替わる。
状況の言葉と、回数・時間・残りの数え方は、ターミナルの画面と同じ。
ただし、ブラウザから見えるのはプロジェクトの中のファイルだけなので、次の所が違う。

| こと | ブラウザでの表示 |
|---|---|
| 承認待ち | 答えたかどうかが分からないので、状況は「実行中」のまま、承認を求めた操作を黄色い行で知らせる |
| 動きなし | 記録が30分間増えないと出る。長いコマンドの途中でも出る |
| 強制終了 | すぐには分からない。「実行中」のままで、30分たつと「動きなし」になる |
| 中断した担当の時間 | いつ止まったかが記録に無いので、合計に入れない |
| コミットの数、マージしたか | 出ない。マージした後に作業ブランチを消すと、「達成」や「成功」が「完了」に変わる |

### 使用量の上限に達したとき（Pro などのプランで使う場合）

プランには「5時間ごと」と「週ごと」の利用枠があり、使い切るとリセットまで作業が止まる。
残りは Claude Code の `/usage` で確認できる。長いループを始める前に見ておくとよい。

止まっても、書き込み済みのファイルと作業ブランチは残る。コミットは反復ごとに行うため、
未コミットなのは、進行中の反復の変更だけになる。経過は `.harness-logs/<要件ID>.md` に残っている。

**`/dev-loop` や `run-loop.sh` を最初から実行し直さず、続きから再開すること。**
未コミットの変更が残っていると、巻き込みを防ぐためループは開始時に停止する。

#### 対話モード

- 2.1.234 以降は、リセットを待って自動で続きを始める（既定で有効）。画面は開いたままにしておく。
- 次の場合は自動では始まらないので、リセット後に「続けて」と送る。
  - リセットまで24時間を超えるとき（週の枠を使い切った場合など）
  - 自動再開が3回続いた後
- 待機をやめるときは Esc を押す。自動再開を使わないときは `/config` の
  「Continue automatically at usage limit」をオフにする。
- 画面を閉じた場合は、プロジェクトのフォルダで会話を開き直し、「続けて」と送る。

  ```sh
  claude --continue
  ```

#### 無人モード

- `run-loop.sh` は待たずに終わり、理由とログの場所を表示する。
- リセット後に、プロジェクトのフォルダで `claude --continue` を実行して「続けて」と送ると、
  対話モードで続きから再開できる。別の会話が開いた場合は、ログ JSON の `session_id` を使い、
  `claude --resume <session_id>` で開く。
- 終わらせずにリセットまで待たせるには、次のように実行する
  （公式ドキュメントの記載による。このハーネスでは未検証）。

  ```sh
  CLAUDE_CODE_RETRY_WATCHDOG=1 \
  CLAUDE_CODE_RETRY_WATCHDOG_MAX_USAGE_LIMIT_WAIT_MS=21600000 \
    scripts/run-loop.sh requirements/2026-12-30-foo.md
  ```

  2行目は待つ時間の上限（ミリ秒。この例は6時間）。リセットがそれより先なら、待たずに失敗する。
  省くと無制限に待つため、週の枠を使い切ったときは何日も待ち続けることがある。

## Codex で使う

同じプロジェクトを、Claude Code の代わりに Codex（OpenAI）でも開発できる。要件ファイル、手順、担当の分け方は共通。
Codex 0.180.0-alpha.5.1（ChatGPT アプリに入っているもの）の macOS 版で、設定の読み込み・hook・担当の起動・コミットを確認している。
要件ファイルなどを読み取り専用にする設定は、Linux 版の 0.180.0 のサンドボックスで確認した。
2026-12-31 に、Codex CLI 0.180.0（macOS）と本物のモデルで、最初の要件（`rust` の土台作り）を無人モードで3回流し、
どれも1回目の反復でコミットと再確認まで成功した。途中で直した2つの指示（担当に会話を引き継がせない、照合担当が検証コマンドを
自分で実行する）が効くことも、3回目に確かめた。
ダッシュボード用の記録は、2027-01-01 に、同じ CLI をモデルの代わりをするサーバーにつないで確認した（本物のモデルでは未確認）。
**次の確認はまだしていない:** 2回目以降の反復に進む場合、本物のモデルが禁止操作を試みた場合、対話モードの `$dev-loop`、
ChatGPT アプリの画面、Linux での開発ループ。

| | Claude Code | Codex |
|---|---|---|
| ループの開始 | `/dev-loop <要件ファイル>` | `$dev-loop <要件ファイル>` |
| 照合だけ | `/verify-only <要件ファイル>` | `$verify-only <要件ファイル>` |
| 無人モード | `scripts/run-loop.sh <要件ファイル>` | `scripts/run-loop.sh --codex <要件ファイル>` |
| 入口 | `CLAUDE.md` | `AGENTS.md`（`CLAUDE.md` を読むよう指示する） |
| 権限 | `.claude/settings.json` | `.codex/config.toml` と `.codex/rules/harness.rules` |

指示の本文は `CLAUDE.md`、`docs/harness-loop.md`、`.claude/` にだけあり、Codex 用のファイルはそこを読むよう指示している。
**ルールや担当の指示を直すときは、これまでどおり `CLAUDE.md` と `.claude/` を直せばよい。**
例外は2つ。禁止事項は `AGENTS.md` にも同じ文があり、許可するコマンドは次の「権限の違い」のとおり別に書く。

### 最初の1回: 信頼と hook の承認

Codex CLI が無ければ、`npm install -g @openai/codex` か `brew install --cask codex` で入れる
（ChatGPT アプリだけを使う場合も、無人モードと hook の承認のために入れておくとよい）。
プロジェクトのフォルダで `codex` を起動すると、続けて2つの確認が出る。

| 表示 | 選ぶもの |
|---|---|
| `Trust this folder?` | 内容を確認して `Trust and continue`。信頼するまで `.codex/` の設定は全て無視される |
| `5 hooks are new or changed.` | `Review hooks`。続けて次の手順で中身を確認し、承認する |

hook の承認の手順（0.180.0 の画面で確認）:

1. `Review hooks` を選んで Enter を押す。hook の一覧が出る。使うのは、`Installed` が `1` の5行（下の行は ↓ キーで出る）。
2. 5行のそれぞれで Enter を押すと、hook の中身が出る。`Command` の末尾が次のとおりか確かめ、Esc で一覧に戻る。

   | 行 | `Command` の末尾 | 役割 |
   |---|---|---|
   | `PreToolUse` | `/.claude/hooks/guard-push.sh" --codex` | プッシュなどを止める |
   | `PermissionRequest`、`SubagentStart`、`SubagentStop`、`Stop` | `/.claude/hooks/record-progress.sh" --codex` | ダッシュボード用の記録 |

3. 一覧で **`t` を押す**（日本語入力はオフにする）。5つとも承認され、`Active` が `0` から `1` に変わる。
   変わらなければ、キーが届いていない。
4. Esc を押すと、入力欄に戻る。

承認できたかは、`/hooks` の一覧で確かめられる。`Active` が `1` なら動いている（承認前は `0`）。

- **hook を承認しないと、`Continue without trusting (hooks won't run)` のとおり、検査なしで動く。**
  後から承認するときは、`/hooks` と入力して手順の2から行う。`.codex/hooks.json` を書き換えると、もう一度承認が要る。
- ChatGPT アプリで使うときは、入力欄の下の権限を「Ask for approval」にする。
  「Approve for me」では、確認を人間ではなく AI が判断することがある。
- アプリでは、worktree（別の作業フォルダ）ではなく Local で始める。worktree ではサンドボックスの中でコミットできない。

### 権限の違い

Codex はコマンドをサンドボックスの中で動かす。許可の一覧を作る代わりに、できることの範囲で守っている。

| 操作 | Codex での扱い |
|---|---|
| プロジェクト内の編集、テスト、ビルド、コミット | 確認なしで動く |
| 外部との通信、プロジェクトの外への書き込み | できない。必要なときは理由付きで確認が出る |
| 依存の追加、`git merge` / `git rebase` | 毎回、確認が出る |
| `git push`、`gh pr create`、`gh pr merge`、`gh release`、`git reset --hard`、`git clean`、`sudo` | 規則と hook で止める |
| 要件ファイル、`CLAUDE.md` などの合否の基準、`.claude/`、`.codex/`、`.agents/`、`.git/hooks`、`.git/config` の書き換え | できない。必要なときは確認が出る |

- サンドボックスの中で動かないコマンドは、`.codex/rules/harness.rules` に `decision = "allow"` で書くと、
  確認なしで**サンドボックスの外**で動く。`create-new.sh` が入れるのは、`python` の4つのコマンド（uv はホームフォルダの
  キャッシュを使うため）と、「その他」で入力したコマンドだけ。どちらも `.claude/settings.json` の allow にもある。
- 規則は先頭の単語が一致すると、後ろに何が続いても有効になる。`["make"]` のように短く書かないこと。
- ローカルのポートを開くテストや、依存をまだ取得していないビルドは、サンドボックスで止まって確認が出ることがある。
- 規則を確かめるコマンド: `codex execpolicy check --rules .codex/rules/harness.rules -- git push`

### 無人モードの違い

- 始める前に、サンドボックスの中でコミットできるかを調べ、できなければ（信頼していないなど）何もせずに止まる。
- hook が一度も動かなかった場合は、終わった後に警告を出す。
- **ターン数と予算の上限は無い**（`MAX_TURNS` と `MAX_BUDGET` は効かない）。反復の上限（最大5回）だけが歯止めになる。
- 確認が必要な操作は、すべて拒否される。最初の土台作りは対話モードで行う。
  拒否された操作の一覧は出ない。承認が要るために拒否された操作はダッシュボードの「履歴」で、
  禁止した操作は経過（`.jsonl`）で確かめる。
- 最終報告は `.harness-logs/run-<日時>-<番号>.txt`、経過は同じ名前の `.jsonl` に残る。終了コードの意味は同じ。
- 成功の報告も同じように確かめる（担当が動いたかどうかを除く）。コマンドは、ループの中と同じくサンドボックスの中で動かし、
  規則で `allow` にしたものだけを外で動かす。
- 利用枠を使い切って止まったときは、リセット後に `codex resume --include-non-interactive` で会話を選び、「続けて」と送る
  （このオプションが無いと、無人モードの会話は一覧に出ない）。

## 運用のコツ

- **要件の受け入れ条件は検証可能な形で書く。**
  「使いやすくする」ではなく「○○画面で△△を押すと□□が表示される（テスト: △△）」のように。
  照合担当はこの条件を1つずつ証拠付きで判定するので、曖昧だと判定できない。
- **見た目や操作感のように、人間が確かめる条件は、検証を「手動:」で始めて書く。**
  例: `検証: 手動: 起動して Space キーを押す。「一時停止中」の文字が読めること`。
  照合担当は「達成」とせずに「人間の確認待ち」とし、ほかの条件が全て達成ならループは成功で終わる。
  手順と期待する結果は最終報告に並ぶので、プッシュする前に自分で確かめる。
- **1要件 = 1ブランチ = 1つのまとまった変更。** 大きすぎる要件は分割する。
- **最初は対話モードで数回回し**、権限不足で止まるコマンドを `settings.json` に足していく。
  安定してから無人モードに移る。
- レビュー指摘への対応でテストを弱める（削除・skip・期待値の緩和）ことは禁止してある。
  テスト自体が間違っている場合は、理由を報告に書いて人間の判断を仰ぐ設計。
- ループは最大5反復、同じ失敗が3回続いたら停止して報告する（`docs/harness-loop.md` 参照）。
  無限に回ってコストが膨らむことはないが、無人実行時は `--max-budget-usd` も併用すること。

## 安全設計（多層防御）

プッシュ禁止は4層で守っている。

1. `CLAUDE.md` の指示（モデルの判断）
2. `.claude/settings.json` の `permissions.deny`（Claude Code 本体が強制）
3. `.claude/hooks/guard-push.sh` の PreToolUse hook（コマンドを検査してブロック）
4. `.claude/settings.json` の `env`（Claude Code から起動した git だけ、プッシュ先のアドレスを無効にする）

hook はコマンドを単語に分けて調べるので、`bash -c 'git push'` や `/usr/bin/git push` も止め、
コミットメッセージに「git push」と書いただけなら止めない。`python3`（3.8 以上）が無い環境では
単純な文字列検査になり、メッセージに書いただけでも止まることがある（安全側に倒している）。

Git の alias（設定済みのもの、`-c alias.x=push`）や、`bash <<< 'git push'` も止める。

hook のスクリプトを起動できないとき（実行権限が無い、改行が CRLF になった、など）は、検査なしで通さず、
コマンドを全て止める（`"onFailure": "block"`）。Bash が何も動かなくなったら、`chmod +x .claude/hooks/guard-push.sh` を試す。

4 は、スクリプトの中の `git push` にも効く。例えば `make test` の中でプッシュしようとしても失敗する。
自分のターミナルでのプッシュと、`git fetch` や `git pull` には影響しない。次のリモートには効かない。

- アドレスが `https://`、`ssh://`、`git@` 以外で始まるもの（必要なら `env` に組を足し、`GIT_CONFIG_COUNT` を増やす）
- `remote.<名前>.pushurl` を設定してあるもの

Codex では、2 が `.codex/rules/harness.rules` に、4 がサンドボックス（外部との通信を止める）に代わる。

ただし完全ではない。スクリプトファイルや変数を経由した間接実行は 2 と 3 をすり抜け得るし、4 には上の例外がある。
**最終防衛線は人間の確認**であり、プッシュ前に必ず diff を見ること。
より強くしたい場合は、GitHub 側のブランチ保護や、push 権限のないトークンでの運用を検討する。

### main への直接コミット

`main` と `master` での `git commit` は、hook が止める（履歴が空のときの、最初の1つを除く）。
自分のターミナルでのコミットには影響しない。スクリプトの中のコミットは止められないが、
無人モードでは、始めたときのブランチが進んでいれば終了コード 4 になる。

### 合否の基準

次のファイルは、合否の基準や権限を決めている。実装する側が書き換えられると、条件を緩めて合格できてしまう。

- 要件ファイル（`requirements/`）、`CLAUDE.md`、`AGENTS.md`、`docs/harness-loop.md`
- `scripts/run-loop.sh`、`scripts/harness-check.sh`、`.claude/`、`.codex/`、`.agents/`

| 書き換える方法 | 対話モード | 無人モード |
|---|---|---|
| 編集ツール | 確認が出る（`permissions.ask`） | 拒否する |
| `rm`、`cp`、`>` など | **確認なしで通るものがある** | 拒否する（`run-loop.sh` が `--disallowedTools` を渡す） |
| テストやフォーマットのコマンド | 止めていない | 止めないが、終わった後に見つけて終了コード 4 にする |

Codex では、どの方法でもサンドボックスが止める（`.codex/config.toml`）。
要件ファイルを AI に書かせるときや、ハーネス自体を直すときにも確認が出るので、内容を見て許可する。

### 依存の追加

依存を追加するコマンド（`npm install`、`cargo add`、`uv add`）は、毎回確認が出る。
`Cargo.toml` や `pyproject.toml` を直接書き換えた場合も、`cargo` と `uv` のコマンドに `--locked` を付けてあるので、
`Cargo.lock` / `uv.lock` と合わずに止まる。付けないと、次のビルドやテストが確認なしにダウンロードする。

- ロックファイルを更新するコマンド（`cargo update --workspace`、`uv lock`）は許可していないので、確認が出る。
  パッケージ自身のバージョン番号を変えたときにも要る。
- 無人モードでは、どれも拒否される。依存を追加する要件は、対話モードで行う。
- 前からあるプロジェクトを同じようにするには、`CLAUDE.md` のコマンド表と `.claude/settings.json` の allow
  （`python` は `.codex/rules/harness.rules` も）を、`cargo test --locked` や `uv run --locked pytest` の形に直す。

### 作業中の変更

反復ごとに作業ブランチへコミットする。未コミットの変更を消す `git checkout`、`git restore`、`git stash` は許可していないので、
使おうとすると確認が出る（無人モードでは拒否される）。`rm` は編集と同じ扱いで、プロジェクトの中では確認なしに動くが、
直前のコミットまでは戻せる。

### 「読み取り専用」の担当の範囲

レビュー担当が使えるのは Read / Grep / Glob だけで、Bash も編集ツールも無い。何も変更できない。
差分は、メインセッションが `.harness-logs/<要件ID>.diff` に書き出して渡す。

照合担当は、テストを実行するために Bash が必要なので、次の3つで変更を防いでいる。

| 手段 | 防げるもの |
|---|---|
| `tools` / `disallowedTools` | Edit / Write ツールでの編集 |
| `guard-push.sh` | git の状態を変える操作（add / commit / switch / checkout / stash など） |
| 担当への指示 | それ以外のファイルの変更（**機械的には止めていない**） |

そのため、`cp` や `mv`、テストやフォーマットのコマンドによるファイルの変更は起こり得る。
開発ループでは、照合の前にコミットしてあるので、変わったファイルは `git status` に出る。
`/verify-only` でも、フォーマットのコマンドがファイルを書き換えることがある。
変わったファイルは報告に書かれるが、気になる場合は実行の前後に `git status` で確認すること。

Codex には担当ごとに使えるツールを決める設定が無いため、編集（`apply_patch`）も `guard-push.sh` で止めている。

### `.env` などの秘密情報

どの階層の `.env`、`.env.*`、`*.key`、`*.pem` も、読み取りと作成・編集を禁止している。
値の入っていない見本（`.env.example`、`.env.sample`、`.env.template`）だけは、`!` で始まる規則で対象から外してある。
`!` の規則は、外したい規則より後ろに書かないと効かない。

`Read(.env)` などの deny は、Read ツールと、`cat` や `head` のような Claude Code が認識できるコマンドに効く。
`grep -r` やスクリプトの中からの読み取りには効かない。本物の秘密情報は、開発フォルダに置かないのが確実。
OS のレベルで防ぎたい場合は、Claude Code のサンドボックス機能を使う。

Codex では、コマンドに `.env` や `~/.ssh` が出てきたら hook で止める（`grep -r` などには効かない）。
`.codex/config.toml` で読み取りを禁止すると確実だが、人間が承認した通信まで止まり、依存を追加できなくなる
（0.180.0-alpha.5.1 で確認）。依存の追加が終わったプロジェクトでは、次の行を足して守ることもできる
（`allow` の規則も効かなくなるので、uv を使う `python` では使えない）。

```toml
# [permissions.harness.filesystem.":workspace_roots"] の中に書く
".env" = "deny"
```

## 注意点

- `.claude/commands/` のカスタムコマンドは、現在の Claude Code では skills に統合されているが、
  既存形式のファイルはそのまま動作する（同名の skill がある場合は skill が優先）。
  副作用のあるコマンドなので `disable-model-invocation: true` を付け、
  モデルが勝手に起動できないようにしてある。
- サブエージェント定義の `tools` は許可リスト。省略すると全ツールを継承するので、
  レビュー／照合担当には編集ツールを含めず、`disallowedTools` でも塞いである。
  防げる範囲は「安全設計」の「読み取り専用の担当の範囲」を参照。
- macOS と Linux では、`tools` に Bash があると、Grep と Glob は書いてあっても渡されない（2.1.358 で確認）。
  そのため、Bash を持つ担当には「Grep / Glob が使えなければ `grep` や `find` で探す」と指示してある。
  Bash を持たないレビュー担当には、Grep と Glob が渡る。
- `model:` は各エージェントで変更可能。コストを抑えたい場合は tester / verifier を
  `haiku` や `sonnet` に落とす。ただし照合の厳密さはモデル性能に依存する。
- settings.json の権限ルールは deny → ask → allow の順で評価され、最初に一致したものが勝つ。
  広い deny は狭い allow では上書きできない。

## ハーネス自体をブラッシュアップする運用

このハーネスは、使って詰まるたびに直して育てる前提のテンプレートである。
詰まった事実と直した内容は、メモではなく **この README の末尾「改善履歴」に残す**。
次に回す人（未来の自分やAI）が、なぜ今の設定になっているかを読めるようにするため。

### 回し方

1. まず小さな要件を1つ書き、対話モードで `/dev-loop` を回す。
2. 詰まった箇所を具体的に記録する。典型例:
   - 権限不足で必要なコマンドが拒否されて止まった
   - レビュー担当の指摘が的外れ／過剰で、修正反復が空回りした
   - 要件テンプレートの項目が足りず、受け入れ条件が判定不能になった
   - 照合担当が証拠なしに「達成」と判定した／逆に厳しすぎて通らない
3. その詰まり自体を要件ファイルとして書く（`requirements/` に置く。
   受け入れ条件は「同じ要件を再実行して詰まらずに通ること」のように検証可能な形で）。
4. ハーネスのファイル（`CLAUDE.md`、`.claude/` と `.codex/` 配下、`docs/harness-loop.md` 等）を
   対象に `/dev-loop` を回し、ハーネス自身の仕組みで直す（自己適用）。
   設定ファイルもエージェント定義もただのテキストなので、同じループで扱える。
   ハーネスのファイルを編集するたびに確認が出るので、対話モードで行う。
5. 直したら小さな要件で再実行し、詰まりが解消したことを確認してから
   「改善履歴」に1行追記する。

### 注意

- **権限設定を緩める変更は、人間が必ず diff を確認する。**
  `.claude/settings.json` の allow 追加・deny 削除、`.codex/` の設定、`.claude/hooks/guard-push.sh` の変更は、
  エージェントが自分の権限を広げる方向に直すと安全側（プッシュ禁止など）が崩れる。
  ループに任せてよいのは提案までで、採用判断は人間が行う。
- **一度に大きく変えない。** 詰まりを1つずつ直して回し直す。
  まとめて変えると、どれが効いてどれが壊したのか分からなくなる。
- 改善履歴には「何が詰まって、どう直したか」を残す。設定値そのものはファイルを見れば分かるので、
  履歴には理由を書く。

## ライセンス

このハーネスは MIT No Attribution（MIT-0）で公開している。Copyright 2026 Toshiaki Nomura

- 利用・変更・再配布は自由で、著作権表示を残す必要もない。無保証で、使った結果の責任は負わない。
- 全文は配布元の `LICENSE` か <https://opensource.org/license/MIT-0> を参照。
- 対象はハーネスのファイルだけ。これを使って作ったプロジェクトのライセンスは、作った人が自由に決めてよい。
  誤解を避けるため、`LICENSE` は配布用 zip に入れていない。

## 改善履歴

ハーネス自体のブラッシュアップ記録。新しいものを上に追記する。

| 日付 | 詰まったこと | 直した内容 | 対象ファイル |
|---|---|---|---|
| 2027-01-01 | ループを動かしている間、どの工程まで進み、何回やり直し、何が残っているかが、流れる文章を読むまで分からなかった。承認や返事を待って止まっていることにも気づきにくかった | 担当の開始と終了を hook で記録し、工程ごとの回数・時間・状況、残りの条件と指摘、要件の一覧を1つの画面にまとめるダッシュボードを追加した。同じ記録は `gui.html` の「プロジェクト」のタブでも見られる。AI が自分で書く経過には頼らない。hook は記録するだけで、許可範囲は変えていない。Codex では、最初に承認する hook が1つから5つに増えた（操作は `t` を1回押すだけで変わらない） | scripts/dashboard.sh, .claude/hooks/record-progress.sh, .claude/settings.json, .codex/hooks.json, scripts/run-loop.sh, create-new.sh, make-zip.sh, gui.html, docs/claude-code-harness-guide.pptx, tests/, README.md |
| 2026-12-31 | GUI は文字と枠が中心で、取っつきにくかった。手順や担当の違い、結果の良し悪しも、文章を読むまで分かりにくかった | タブ・見出し・ボタン・状態にアイコンを付け、手順・担当・結果をロボットと人のイラストで示した。要件の形はカードから選び、フォームは4つの問いに分けた（制約は、やらないことの次へ移した。生成するファイルの並びは同じ）。絵は `gui.html` の中で描き、外部のファイルや通信は使わない。絵の書き間違いと、使う名前の間違いを `tests/` で確かめる | gui.html, tests/, README.md |
| 2026-12-31 | GUI は結果を表示するだけで、次に何をするか、止まったときにどう直すかが分からなかった。要件の一覧や途中経過は見られず、記録はファイルを1つずつ選ぶ必要があった。要件は白紙から書き、下書きは1つしか残せなかった。コマンドが許可になるかは、実行するまで分からなかった | フォルダを1回選ぶと、要件の状態、実行の履歴と途中経過、書き残しを表示する「プロジェクト」のタブを追加（読み取りだけ）。原因ごとの次の手順とコマンド、「手動:」の条件の確認リスト、要件のひな型6種と複数の下書き、コマンドの判定、足した後の `settings.json` 全体と Codex 用の規則を加えた。判定は、本物の Claude Code と同じ答えになることを `tests/` で確かめる。`codex resume` の説明に、無人モードの会話を一覧に出すオプションを追記 | gui.html, tests/, README.md |
| 2026-12-31 | GUI は1ページが長く、最初に何をするのかが分かりにくかった。要件は、検証方法の書き忘れやあいまいな条件に気づけず、ページを閉じると入力が消えた。無人モードの記録は JSON のままで、成否や拒否された操作を読み取りにくかった | タブに分け、最初の1回の手順とスマートフォン幅の表示を加えた。要件の自動保存、書き方のチェック、実行コマンドのコピーと、`.harness-logs/` の記録を読んで表示する画面を追加。ファイルに直接書き込まず、通信もしない方針は変えていない。画面に触れない処理のテストを追加 | gui.html, tests/, README.md |
| 2026-12-31 | 下の行を直して Codex でもう一度流したところ、照合担当が検証コマンドを1つも実行せずに「終了コード0」と報告し、全て「達成」にした。依頼文に書かれた他の担当の結果を根拠にしたとみられる | レビューと照合の依頼文に他の担当の結果や評価を書かないことと、照合担当が検証コマンドを自分で実行することを、Codex 用の指示に明記。もう一度流し、照合担当が4つの検証コマンドを自分で実行してから判定することを確認 | AGENTS.md, .codex/agents/requirements-verifier.toml, .agents/skills/, tests/, README.md |
| 2026-12-31 | Codex の本物のモデルで開発ループを流したところ、最後まで成功したが、各担当がそれまでの会話を全て引き継いでいた（Codex の既定の動作）。レビュー担当と照合担当が進行役の考えを見たうえで判断するので、独立した目にならない | 担当を起動するときは会話を引き継がせず（`fork_turns` に `none`）、必要なことを依頼文に書くよう指示した。もう一度流し、4つの担当とも引き継がないことを確認。使用量は、小さな要件ではほとんど変わらなかった。README の確認状況も更新 | AGENTS.md, .agents/skills/, README.md |
| 2026-12-31 | GitHub Actions に、`actions/checkout@v4` が古い Node.js 20 向けだという警告が出ていた。また、npm 12 は許可していないインストール用スクリプトを動かさないため、そのままの書き方では Claude Code が起動しなくなることが分かった | `actions/checkout` を v7 に上げた。Claude Code を入れるコマンドに `--allow-scripts` を付け、npm の 10・11・12 で起動することを確かめた | .github/workflows/test.yml, README.md |
| 2026-12-31 | レビューで見つかった小さな穴。`gh pr create` の別名の `gh pr new` と、GitHub 上の main を変える `gh pr merge` を止めていなかった。gui.html が作る `Write(パス)` のルールは、書いても効かなかった。GitHub Actions に uv が無く、`python` のコマンドの確認が毎回省略されていた | `gh pr new` と `gh pr merge` を禁止に加えた。gui.html のツールの選択肢から Write を外し、効かない書き方には注意を出す。GitHub Actions に uv を入れ、確認が省略されたら失敗にする | .claude/settings.json, .claude/hooks/guard-push.sh, .codex/rules/harness.rules, create-new.sh, gui.html, .github/workflows/test.yml, tests/, README.md |
| 2026-12-31 | 無人モードで、許可の無いコマンドが拒否されて止まっても、どれが拒否されたのかは結果の JSON を開かないと分からなかった。また、ループの指示が `run-loop.sh` と `dev-loop.md` の2か所にあり、片方だけ直すと食い違った | 拒否された操作を、終わったときに一覧で表示する。承認する人がいないことを Claude Code に伝え、同じ操作を繰り返させない（`--permission-prompts none`）。無人モードも `/dev-loop`（Codex では `$dev-loop`）で始め、指示を1か所にした | scripts/run-loop.sh, tests/, README.md |
| 2026-12-31 | 依存の追加は確認が出るはずだったが、`Cargo.toml` や `pyproject.toml` に直接書くと、次の `cargo build` や `uv run` が確認なしにダウンロードしていた | `rust`・`tauri`・`python` のコマンドと許可リストに `--locked` を付け、ロックファイルと合わなければ止まるようにした。最初の要件で `Cargo.lock` を作る | create-new.sh, CLAUDE.md, .claude/settings.json, .claude/agents/implementer.md, tests/, README.md |
| 2026-12-31 | 作業ブランチをどこから作るかが書かれていなかった。ループは作業ブランチにいるまま終わるので、続けて次の要件を始めると、前の要件の変更の上に積み上がった。また、main への直接コミットは指示で禁止しているだけで、許可リストの `git commit` はそのまま通っていた | 起点は今いるブランチ（通常は main）とし、別の要件のブランチにいるときは始める前に止まるようにした。`main` と `master` での `git commit` を hook で止める（最初の1つを除く） | docs/harness-loop.md, .claude/commands/dev-loop.md, .claude/hooks/guard-push.sh, scripts/run-loop.sh, tests/, README.md |
| 2026-12-31 | 要件のテンプレートは検証方法に「手動確認手順」を書けるとしていたが、手順書の成功の条件は「全て達成」で、照合担当は証拠の無いものを達成にしない。そのため、見た目のように人間が確かめる条件を1つでも書くと、ループは成功で終われなかった | 検証を「手動:」で始めた条件は「人間の確認待ち」と判定し、ほかが全て達成なら成功で終わるようにした。手順と期待する結果は、最終報告と `run-loop.sh` の最後に並べる | requirements/, docs/harness-loop.md, .claude/, CLAUDE.md, scripts/run-loop.sh, gui.html, tests/, README.md |
| 2026-12-31 | テストが Claude Code 本体を動かしていなかったため、権限ルールや hook が書いたとおりに効くかを確かめられず、下の2行の問題に気付けなかった | モデルの代わりに決まった操作を返すサーバーを用意し、本物の Claude Code で、通る操作と止まる操作、担当に渡るツール、無人モードの一連の流れを確かめるテストを追加。GitHub Actions でも実行する | tests/test_claude.py, tests/run.sh, .github/workflows/test.yml, README.md |
| 2026-12-31 | 実際に通る操作を調べたところ、意図より緩い所と、必要なことができない所があった。未コミットの作業を `git checkout -- .` や `git stash drop` で確認なしに消せる。実装担当が、要件ファイルや `CLAUDE.md`、Codex の権限設定を書き換えられる。hook の実行権限が外れると、検査なしで通る。`make test` の中の `git push` は実際にプッシュされる。`*.key` を読める。一方で、`.env.example` を作れない。Grep と Glob は担当に渡っておらず、「`grep` ではなく Grep を使う」という指示を守れない | 反復ごとにコミットし、`git checkout`・`git stash`・`git branch` を allow から外した。合否の基準を決めるファイルの編集は確認を必須にし、Codex では読み取り専用にした。hook を起動できなければ止め、Claude Code から起動した git のプッシュ先を無効にした。`.env` は見本だけ使えるようにし、鍵ファイルを禁止に加えた。レビュー担当から Bash を外し、探し方の指示を実際に使えるツールに合わせた | .claude/, .codex/config.toml, CLAUDE.md, AGENTS.md, docs/harness-loop.md, create-new.sh, gui.html, tests/, README.md |
| 2026-12-31 | 無人モードを、モデルの代わりをするサーバーにつないで調べたところ、担当は既定でバックグラウンドで動くため、長い作業が10分で打ち切られることが分かった。途中の発言を最終報告と取り違えて、成否が逆に出ることもあった。「成功」という自己申告を確かめていないので、何もコミットされていなくても成功として終わっていた | 担当が終わるまで待ち、最終報告だけから成否を読むようにした。成功の報告は、ブランチ・コミット・要件ファイル・担当の動きと、コマンド表の再実行（`scripts/harness-check.sh` を追加）で確かめ、違えば終了コード 4 にする。無人モードでは、要件ファイルとハーネスのファイルの編集を拒否する | scripts/run-loop.sh, scripts/harness-check.sh, create-new.sh, make-zip.sh, docs/harness-loop.md, gui.html, tests/, README.md |
| 2026-12-31 | Codex で hook を承認するとき、押すキーも、承認できたかの見分け方も書いておらず、未承認のまま次へ進みそうになった | 承認の手順（`t` を押す）と、承認後の表示、`/hooks` での確かめ方を書き足した | README.md |
| 2026-12-31 | Codex では、`CLAUDE.md` も `.claude/` の設定も読まれず、禁止事項や担当の分け方が効かなかった。Codex の取り込み機能で変換したファイルは、hook の場所がそのパソコンの絶対パスになり、Claude Code 専用の書き方も残っていた | Codex 用の入口・担当・スキル・権限・規則・hook の登録を追加。指示の本文は `CLAUDE.md` と `.claude/` に一本化し、Codex 側は読み替えだけにした。`run-loop.sh --codex` で無人実行もできる。Claude Code の許可範囲は変えていない | AGENTS.md, .codex/, .agents/, .claude/hooks/guard-push.sh, create-new.sh, make-zip.sh, scripts/run-loop.sh, docs/harness-loop.md, gui.html, tests/, README.md |
| 2026-12-31 | 確認画面が英語で、許可してよいかを判断しにくかった。記録を見ると、レビュー担当と照合担当はコマンドに説明を付けておらず、他の担当の説明は英語だった | コマンドの説明を日本語で必ず付けるよう指示し、確認画面の選択肢の意味を README に追加（選択肢の文言は変えられない） | CLAUDE.md, .claude/agents/, tests/, README.md |
| 2026-12-31 | python で `/dev-loop` を1回流したところ、最初の要件が依存を限定しすぎていてビルドバックエンドを入れられず、作ったパッケージをテスト以外から読み込めなかった。また、`ruff format` が Markdown の中の Python コードも書き換えることが分かった | 最初の要件で `uv_build` を認め、パッケージとして読み込めることを受け入れ条件に追加（Django を除く）。Markdown をフォーマットの対象から外すよう指定 | create-new.sh, tests/, README.md |
| 2026-12-30 | Python は「その他」を選んで、コマンドを全て手で入力する必要があった | 種別 `python`（uv + pytest + ruff + mypy）を追加し、質問でも Python と FastAPI / Django を選べるようにした。hook は `uv run git push` も止める | create-new.sh, .claude/hooks/guard-push.sh, tests/, README.md |
| 2026-12-30 | レビューで、次の問題が見つかった。導入手順の `rsync` が配布元の `.git` までコピーし、対象リポジトリの履歴を置き換える。Git の初期化中に中断すると、完成したプロジェクトまで削除する。その場での初期化が、同名の既存ファイルを上書きする。読み取り専用の担当が git の状態を変えられる。Git の alias などでプッシュの検査をすり抜ける。無人モードが、ループの失敗でも成功として終わる。GUI が、読み込んだ要件の一部を知らせずに落とす | それぞれを修正し、機械的に防げる範囲を README に明記。ハーネス自体の自動テストと GitHub Actions を追加 | create-new.sh, scripts/run-loop.sh, gui.html, .claude/, docs/harness-loop.md, tests/, .github/, .gitignore, .gitattributes, README.md |
| 2026-12-30 | GitHub で公開したが、ライセンスがなく、受け取った人が使ったり直したりしてよいかが分からなかった。Anthropic の公式なものと誤解されるおそれもあった | MIT-0 の `LICENSE` を追加し、非公式であることとライセンスの対象を README に明記。作ったプロジェクトのライセンスと混同しないよう、`LICENSE` は配布用 zip に入れない | LICENSE, .gitattributes, README.md |
| 2026-12-30 | 無人の `/verify-only` で、フォーマットの条件が「判定不能」になった。照合担当がファイルを書き換えるコマンドを避け、代わりに試したコピーや `prettier --check` が許可されていないため拒否された | `CLAUDE.md` のコマンド表にあるものは、ファイルを書き換えるコマンドでも実行し、変化があれば報告するよう照合担当に指示。許可するコマンドの範囲は変えていない | .claude/agents/requirements-verifier.md, README.md |
| 2026-12-30 | ハーネス自体の変更履歴が残らず、別のPCとの共有や、配布した版の区別ができなかった | GitHub で管理できるように、Git に入れないものと改行コードの設定を追加し、変更と配布の手順を README に記載。GitHub からダウンロードした ZIP の中身も、配布用 zip と同じになるようにした | .gitignore, .gitattributes, README.md |
| 2026-12-30 | React + Vite で `/dev-loop` を実行したところ、1回目の反復で成功したが、許可の確認で何度も止まった。許可済みのコマンドに `echo "exit=$?"` などをつなげて1行で実行したため、許可リストと一致しなかった。フォルダを信頼するかの確認も、最初に「No, exit」が選ばれているため、Enter だけを押すと始まらずに終了した | コマンドは1つずつ実行し、ファイルを読むときは Read などのツールを使うよう、各担当と `/dev-loop` に指示を追加。信頼の確認での選び方を README に追記。許可するコマンドの範囲は変えていない | .claude/agents/*.md, .claude/commands/dev-loop.md, README.md |
| 2026-12-30 | 引数なしで実行すると種別が `generic` になり、概要・技術スタック・コマンドを後から手で埋める必要があった。どのオプションを付ければよいかも、先に README を読まないと分からなかった | 引数なしの実行を対話形式に変更。作業フォルダ、開発言語、フレームワーク、プロジェクト名、概要を順に質問し、`CLAUDE.md`、最初の要件、`settings.json` に反映する。選択肢に無い言語は、コマンドを入力すれば使える。引数を付けた場合の動作は変えていない | create-new.sh, README.md |
| 2026-12-30 | Pro などの利用枠をループの途中で使い切ったとき、どう再開すればよいかが書かれていなかった。最初から実行し直すと、途中の変更が未コミットのためループが開始時に止まる | 上限に達したときの動作と、続きから再開する方法（自動再開、`claude --continue`、無人モードでの待機）を追記。動作確認済みの Claude Code のバージョンと更新方法も明記 | README.md |
| 2026-12-30 | rust で `/dev-loop` を無人実行したところ、ログイン切れで即終了した。`run-loop.sh` でも、`claude` が失敗すると理由を表示せずに終わることが分かった。フォルダを信頼していないと allow が全て無視されることも、どこにも書かれていなかった。成功した回でも、各担当の `git -C <パス>` が許可リストと一致せず5回拒否された | `run-loop.sh` が失敗の理由・ログの場所・0以外の終了コードを返すようにした。README に無人モードの事前準備（ログインと信頼）を追記。各担当に `git -C` を使わないよう指示した（許可リストは広げていない） | scripts/run-loop.sh, README.md, .claude/agents/*.md |
| 2026-12-30 | zip を展開してすぐ開発を始められなかった。`create-new.sh` は別フォルダを作る前提で、展開先で使うとフォルダが二重になった。要件を書くと未コミット扱いでループが止まり、生成直後はテスト環境が無くベースラインも取れなかった。手作業の zip では `.claude/` が抜けたり個人設定が混ざったりした | 名前なし実行でその場を初期化し、ハーネス内での二重作成は停止。未コミットが対象の要件ファイルだけなら続行して作業ブランチにコミット。ベースラインに「未整備」を追加し、土台作りの要件を種別ごとに自動生成。必要なファイルだけを入れて動作確認まで行う `make-zip.sh` を追加 | create-new.sh, make-zip.sh, scripts/run-loop.sh, docs/harness-loop.md, .claude/commands/dev-loop.md, gui.html, README.md |
| 2026-12-30 | プッシュ防止 hook が `bash -c 'git push'` や `/usr/bin/git push`、python3 が無い環境での `git push` を通す一方、コミットメッセージに「git push」と書くだけで止めていた。作業ブランチ名の形式も CLAUDE.md と手順書で違っていた | コマンドを単語に分けて判定し、判定できないときは安全側の文字列検査に切り替え。ブランチ名は `harness/<要件ID>` に統一 | .claude/hooks/guard-push.sh, CLAUDE.md |
| 2026-12-30 | TypeScript + Rust + Tauri v2 構成のプロジェクトでは、既存種別（rust / typescript 単体）ではコマンド表・許可コマンド・.gitignore・ディレクトリ構成が合わず、生成後に手で直す必要があった | `--type tauri` を追加。CLAUDE.md（技術スタック、src/・src-tauri/・crates/・tests/、npm＋cargo＋tauri コマンド表、境界と capabilities の規約）、settings.json（allow は cargo＋npm、依存追加と GUI・開発サーバー起動は ask、deny は固定）、Tauri 向け .gitignore、ディレクトリ雛形を生成。アプリ本体の雛形は生成せず、create-tauri-app との併用手順を生成後メッセージと README に明記 | create-new.sh, README.md |
| 2026-12-30 | 新規プロジェクトのたびにハーネス一式を手でコピーし、プレースホルダ置換や権限設定の調整を毎回やる必要があった | プロジェクト生成コマンド `create-new.sh` を追加。`./create-new.sh <名前> --type rust\|typescript\|godot\|generic` で一式配置・プロジェクト名と種別既定値の自動置換・要記入一覧表示・git init＋初回コミット（プッシュなし）まで実行。既存フォルダは上書きせずエラー停止。zsh関数で `create new <名前>` と呼ぶ設定例もREADMEに記載 | create-new.sh, README.md |
| 2026-12-30 | GUIでは要件の新規生成しかできず、ルール追加・既存要件の編集・改善履歴の追記・権限ルール追加は手書きで、形式ミスや貼り付け場所の迷いが起きやすかった | GUIを拡張。要件ファイルの読み込み（ファイル選択／貼り付け）→編集→再生成、CLAUDE.md追記用ルール断片（カテゴリ別）、改善履歴の1行、settings.json用権限ルールとJSON断片の生成・コピー・ダウンロードを追加。実ファイルへの直接反映はせず、貼り付け場所と注意点を画面内に明記 | gui.html, README.md |
| 2026-12-30 | （初回作成）要件→実装→テスト→レビュー→照合→修正ループを、プッシュ手前まで自動化する仕組みが無かった | ハーネス一式を作成。実装と判定（レビュー・照合）を別エージェントに分け判定側を読み取り専用に、プッシュ禁止を指示→権限deny→hookの3層防御に。GUI（図解＋要件フォーム）も同梱 | 全ファイル |
