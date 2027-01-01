#!/bin/sh
# ハーネス一式入りの新規プロジェクトを生成する。
#
# 使い方:
#   ./create-new.sh
#       作業フォルダ、開発言語、フレームワークなどを質問し、答えに合わせて作る。
#   ./create-new.sh --type rust|typescript|python|tauri|godot|generic [--no-git] [--no-commit]
#       zip を展開したフォルダを、質問なしでそのままプロジェクトとして初期化する。
#   ./create-new.sh <プロジェクト名> [--type ...] [--dir <親ディレクトリ>] [--no-git] [--no-commit]
#       ハーネスは残したまま、別の場所に新規プロジェクトを作る。
#
# - 名前を付けた場合、作成先に同名のものがあれば上書きせずエラーで止まる（--force は無い）。
# - git init は既定で実行し、初回コミットまで行う。プッシュは絶対にしない。
set -eu

usage() {
  cat <<'EOF'
使い方:
  ./create-new.sh
      作業フォルダ、開発言語、フレームワークなどを順に質問し、答えに合わせて作る
  ./create-new.sh --type <種別> [オプション]
      zip を展開したこのフォルダを、質問なしでそのままプロジェクトとして初期化する
      （プロジェクト名はフォルダ名。完了後、create-new.sh 自身は削除される）
  ./create-new.sh <プロジェクト名> [オプション]
      ハーネスは残したまま、別の場所に新規プロジェクトを作る
      （作成先はカレントディレクトリの直下。--dir で変更できる）

オプション:
  --type <種別>   rust / typescript / python / tauri / godot / generic（既定: generic）
                  python は uv + pytest + ruff + mypy 構成
                  tauri は TypeScript + Rust + Tauri v2 構成
                  CLAUDE.md のコマンド表と .claude/settings.json の
                  許可コマンドを種別に合わせて調整する（Codex 用の規則も同様）
  --dir <パス>    作成先の親ディレクトリ（プロジェクト名を付けたときだけ使える）
  --no-git        git init をしない
  --no-commit     git init はするが初回コミットをしない
  -h, --help      このヘルプを表示する

例:
  ./create-new.sh
  ./create-new.sh --type typescript
  ./create-new.sh my-tool --type rust --dir ~/projects
EOF
}

PROJECT_NAME=""
TYPE="generic"
PARENT_DIR="."
DIR_GIVEN=0
IN_PLACE=0
DO_GIT=1
DO_COMMIT=1
# Filled in by the questions; empty otherwise.
FRAMEWORK=""
CUSTOM_LANG=""
CUSTOM_BUILD=""
CUSTOM_TEST=""
CUSTOM_LINT=""
CUSTOM_FMT=""
OVERVIEW="{{何を作っているか、1〜3行}}"

# Questions need a person at a terminal; scripts keep the non-interactive behaviour.
INTERACTIVE=0
if [ $# -eq 0 ] && [ -t 0 ] && [ -t 1 ]; then INTERACTIVE=1; fi

while [ $# -gt 0 ]; do
  case "$1" in
    --type)
      [ $# -ge 2 ] || { echo "エラー: --type には値が必要です" >&2; exit 1; }
      TYPE="$2"; shift 2 ;;
    --type=*) TYPE="${1#--type=}"; shift ;;
    --dir)
      [ $# -ge 2 ] || { echo "エラー: --dir には値が必要です" >&2; exit 1; }
      PARENT_DIR="$2"; DIR_GIVEN=1; shift 2 ;;
    --dir=*) PARENT_DIR="${1#--dir=}"; DIR_GIVEN=1; shift ;;
    --no-git) DO_GIT=0; shift ;;
    --no-commit) DO_COMMIT=0; shift ;;
    -h|--help) usage; exit 0 ;;
    --) shift; break ;;
    -*)
      echo "エラー: 不明なオプション: $1" >&2; usage >&2; exit 1 ;;
    *)
      if [ -n "$PROJECT_NAME" ]; then
        echo "エラー: プロジェクト名が複数指定されています: $PROJECT_NAME / $1" >&2
        exit 1
      fi
      PROJECT_NAME="$1"; shift ;;
  esac
done
# `--` の後ろの位置引数
while [ $# -gt 0 ]; do
  if [ -n "$PROJECT_NAME" ]; then
    echo "エラー: プロジェクト名が複数指定されています: $PROJECT_NAME / $1" >&2
    exit 1
  fi
  PROJECT_NAME="$1"; shift
done

# テンプレートの場所（このスクリプトのあるフォルダ）
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)

# make-zip.sh is never packed, so its presence marks the master copy.
IS_MASTER=0
if [ -f "$SCRIPT_DIR/make-zip.sh" ]; then IS_MASTER=1; fi

# テンプレートが揃っているか先に確認する（途中で失敗して中途半端に残さない）
for f in CLAUDE.md AGENTS.md README.md gui.html \
         requirements/_template.md requirements/example.md \
         docs/harness-loop.md \
         .claude/agents/implementer.md .claude/agents/tester.md \
         .claude/agents/reviewer.md .claude/agents/requirements-verifier.md \
         .claude/commands/dev-loop.md .claude/commands/verify-only.md \
         .codex/config.toml .codex/hooks.json .codex/rules/harness.rules \
         .codex/agents/implementer.toml .codex/agents/tester.toml \
         .codex/agents/reviewer.toml .codex/agents/requirements-verifier.toml \
         .agents/skills/dev-loop/SKILL.md .agents/skills/dev-loop/agents/openai.yaml \
         .agents/skills/verify-only/SKILL.md .agents/skills/verify-only/agents/openai.yaml \
         .claude/hooks/guard-push.sh .claude/hooks/record-progress.sh \
         scripts/run-loop.sh scripts/harness-check.sh scripts/dashboard.sh; do
  if [ ! -f "$SCRIPT_DIR/$f" ]; then
    echo "エラー: テンプレートが見つかりません: $SCRIPT_DIR/$f" >&2
    echo "create-new.sh はハーネス一式と同じフォルダから実行してください。" >&2
    exit 1
  fi
done

TODAY=$(date +%Y-%m-%d)
SETUP_REQ="requirements/$TODAY-setup.md"

valid_folder_name() {
  case "$1" in
    ""|.|..|*/*|-*)
      echo "エラー: プロジェクト名に使えない形式です: $1" >&2
      echo "（スラッシュを含めず、先頭を - にしないでください）" >&2
      return 1 ;;
  esac
}

# Both files get rewritten later, so refuse unless they are still the
# untouched templates: anything else belongs to the user.
check_in_place() {
  DEST="$SCRIPT_DIR"
  if ! grep -q '{{プロジェクト名}}' "$DEST/CLAUDE.md" ||
     ! head -n 1 "$DEST/README.md" | grep -q '^# Claude Code 開発ハーネス'; then
    echo "エラー: CLAUDE.md または README.md がハーネスのテンプレートではないため、初期化しません" >&2
    echo "  初期化済みか、既存プロジェクトのファイルが残っている可能性があります。" >&2
    echo "  既存プロジェクトへ入れる場合は、ハーネスの README「導入手順」を参照してください。" >&2
    return 1
  fi
  # These get written too, so a file of the user's by the same name stops it here.
  if ! grep -q 'guard-push\.sh' "$DEST/.claude/settings.json" 2>/dev/null; then
    echo "エラー: .claude/settings.json がハーネスのものではないため、初期化しません" >&2
    echo "  今の設定を別の場所に移し、zip の .claude/settings.json を展開してから実行してください。" >&2
    return 1
  fi
  for f in AGENTS.md .codex/config.toml .codex/hooks.json; do
    if ! grep -qE 'Codex 用の入口|permissions\.harness|guard-push\.sh' "$DEST/$f"; then
      echo "エラー: $f がハーネスのものではないため、初期化しません" >&2
      echo "  今のファイルを別の場所に移し、zip の $f を展開してから実行してください。" >&2
      return 1
    fi
  done
  for f in docs/harness-readme.md "$SETUP_REQ"; do
    if [ -e "$DEST/$f" ]; then
      echo "エラー: 同じ名前のファイルが既にあるため、初期化しません: $f" >&2
      echo "  上書きはしません。別の名前に変えるか、別の場所に移してから実行してください。" >&2
      return 1
    fi
  done
}

# Resolve PARENT_DIR and FOLDER into DEST, or explain why it cannot be created.
check_dest() {
  if [ ! -d "$PARENT_DIR" ]; then
    echo "エラー: 生成先の親ディレクトリがありません: $PARENT_DIR" >&2
    return 1
  fi
  PARENT_REAL=$(CDPATH= cd -- "$PARENT_DIR" && pwd -P) || return 1
  PARENT_DIR=$(CDPATH= cd -- "$PARENT_DIR" && pwd) || return 1
  DEST="${PARENT_DIR%/}/$FOLDER"

  # Without --dir, running inside the harness folder would nest the project in it.
  if [ "$DIR_GIVEN" -eq 0 ]; then
    case "$PARENT_REAL/" in
      "$SCRIPT_DIR"/*)
        echo "エラー: ハーネスのフォルダの中には作成しません（フォルダが二重になるため）: $DEST" >&2
        if [ "$INTERACTIVE" -eq 0 ]; then
          if [ "$IS_MASTER" -eq 0 ]; then
            echo "  このフォルダをプロジェクトにする場合: 名前を付けずに ./create-new.sh を実行" >&2
          fi
          echo "  別の場所に作る場合: --dir <親ディレクトリ> を指定" >&2
        fi
        return 1 ;;
    esac
  fi

  if [ -e "$DEST" ] || [ -L "$DEST" ]; then
    # Someone answering the questions may have made the empty folder beforehand.
    if [ "$INTERACTIVE" -eq 1 ] && [ -d "$DEST" ] && [ ! -L "$DEST" ] &&
       [ -z "$(ls -A "$DEST")" ]; then
      return 0
    fi
    echo "エラー: 既に存在するため生成しません: $DEST" >&2
    echo "上書きはしません。別の名前を指定するか、既存フォルダを退避してください。" >&2
    return 1
  fi
}

# --- 種別ごとの既定値 -------------------------------------------------------
set_type_defaults() {
  EXTRA_DIRS=""
  case "$TYPE" in
    rust)
      STACK="Rust"
      DIR1="src/"; DIR1_ROLE="ソースコード"
      DIR2="tests/"; DIR2_ROLE="統合テスト"
      # --locked: a dependency that was only typed into Cargo.toml stops here instead of being
      # downloaded without a question. The same goes for uv and pyproject.toml.
      CMD_BUILD="cargo build --locked"
      CMD_TEST="cargo test --locked"
      CMD_LINT="cargo clippy --locked -- -D warnings"
      CMD_FMT="cargo fmt"
      RULE="既存コードのスタイルに合わせる。clippy の警告を残さない。"
      ;;
    typescript)
      STACK="TypeScript"
      DIR1="src/"; DIR1_ROLE="ソースコード"
      DIR2="tests/"; DIR2_ROLE="テスト"
      CMD_BUILD="npm run build"
      CMD_TEST="npm test"
      CMD_LINT="npm run typecheck"
      CMD_FMT="npm run format"
      RULE="既存コードのスタイルに合わせる。any を安易に使わない。"
      ;;
    python)
      STACK="Python"
      DIR1="src/"; DIR1_ROLE="ソースコード"
      DIR2="tests/"; DIR2_ROLE="テスト"
      CMD_BUILD="なし"
      CMD_TEST="uv run --locked pytest"
      CMD_LINT="uv run --locked ruff check"
      CMD_FMT="uv run --locked ruff format"
      RULE='既存コードのスタイルに合わせる。関数には型ヒントを付け、`# type: ignore` や `# noqa` を安易に使わない。'
      ;;
    tauri)
      STACK="TypeScript + Rust + Tauri v2"
      DIR1="src/"; DIR1_ROLE="フロントエンド（TypeScript）"
      DIR2="src-tauri/"; DIR2_ROLE="Tauri バックエンド（Rust、tauri.conf.json 等）"
      EXTRA_DIRS="crates/ tests/"
      CMD_BUILD="npm run build"
      CMD_TEST="npm test"
      CMD_LINT="npm run typecheck"
      CMD_FMT="npm run format"
      RULE="TypeScript 側は any を安易に使わず、Rust 側は clippy の警告を残さない。フロントと Rust の境界（invoke / Channel、serde の型）を変える場合は両側を同時に直し、理由を報告する。Tauri の権限（capabilities）を広げる変更は、理由を報告して人間の確認を仰ぐ。"
      ;;
    godot)
      STACK="Godot 4.x (GDScript)"
      DIR1="scripts/"; DIR1_ROLE="GDScript"
      DIR2="scenes/"; DIR2_ROLE="シーン"
      CMD_BUILD="make build"
      CMD_TEST="make test"
      CMD_LINT="{{例: make lint（未整備なら要記入）}}"
      CMD_FMT="{{例: gdformat（未整備なら要記入）}}"
      RULE="既存コードのスタイルに合わせる。シーン構成を変える場合は理由を報告する。"
      ;;
    generic)
      STACK="{{例: Rust + TypeScript + Tauri / Godot 4.x / TypeScript + Vite}}"
      DIR1="src/"; DIR1_ROLE="ソースコード"
      DIR2="tests/"; DIR2_ROLE="テスト"
      CMD_BUILD="{{例: cargo build --locked / npm run build / make build}}"
      CMD_TEST="{{例: cargo test --locked / npm test / make test}}"
      CMD_LINT="{{例: cargo clippy --locked / npm run lint / npx tsc --noEmit}}"
      CMD_FMT="{{例: cargo fmt / npm run format}}"
      RULE="{{言語・フレームワーク固有の規約。既存コードのスタイルに合わせる、等}}"
      ;;
  esac

  # Answers to the questions refine the defaults of the type.
  if [ -n "$CUSTOM_LANG" ]; then
    STACK="$CUSTOM_LANG"
    CMD_BUILD="${CUSTOM_BUILD:-なし}"
    CMD_TEST="$CUSTOM_TEST"
    CMD_LINT="${CUSTOM_LINT:-なし}"
    CMD_FMT="${CUSTOM_FMT:-なし}"
    RULE="既存コードのスタイルに合わせる。"
  fi
  if [ -n "$FRAMEWORK" ]; then STACK="$STACK + $FRAMEWORK"; fi
}

# --- 対話形式 ---------------------------------------------------------------
# Results come back in variables (ANS, PICK): `exit` would not leave a $(...) subshell.
cancel() {
  echo
  echo "中止しました。何も作成していません。"
  exit 1
}

ask() { # <question> <default>  ->  ANS
  if [ -n "$2" ]; then printf '%s [%s]: ' "$1" "$2"; else printf '%s: ' "$1"; fi
  IFS= read -r ANS || cancel
  ANS=$(printf '%s' "$ANS" | LC_ALL=C tr -d '\000-\037\177' | sed -e 's/^ *//' -e 's/ *$//')
  if [ -z "$ANS" ]; then ANS="$2"; fi
}

ask_required() { # <question>  ->  ANS
  while :; do
    ask "$1" ""
    if [ -n "$ANS" ]; then return 0; fi
    echo "  入力してください。"
  done
}

choose() { # <default number, or empty> <label>...  ->  PICK
  choose_default="$1"; shift
  choose_count=0
  for label in "$@"; do
    choose_count=$((choose_count + 1))
    printf '  %s) %s\n' "$choose_count" "$label"
  done
  while :; do
    ask "番号" "$choose_default"
    # Accept full-width digits: a Japanese input method is often left on.
    PICK=$(printf '%s' "$ANS" | sed -e 's/１/1/' -e 's/２/2/' -e 's/３/3/' -e 's/４/4/' -e 's/５/5/')
    case "$PICK" in
      [1-9]) if [ "$PICK" -le "$choose_count" ]; then return 0; fi ;;
    esac
    echo "  1 から $choose_count の番号を入力してください。"
  done
}

# The answer goes into CLAUDE.md, the setup requirement and permissions.allow, so
# only plain commands are accepted. Enter means "none" unless <required> is 1.
ask_command() { # <question> <required>  ->  ANS
  while :; do
    if [ "$2" -eq 1 ]; then ask_required "$1"; else ask "$1" ""; fi
    if [ -z "$ANS" ]; then return 0; fi
    if printf '%s' "$ANS" | LC_ALL=C grep -q '[^A-Za-z0-9 ._/=:@+-]'; then
      echo "  使えない文字があります。&& や | を使う処理は、Makefile などにまとめてください。"
      continue
    fi
    first=${ANS%% *}
    case "${first##*/}" in
      git|gh|sudo|su|rm|sh|bash|zsh|dash|ksh|env|xargs|find|eval|exec|curl|wget|ssh|scp|*=*|-*)
        echo "  確認なしで実行を許可するには危険なため、登録できません: $first"
        continue ;;
    esac
    return 0
  done
}

ask_dest() {
  while :; do
    ask_required "作成するフォルダのパス（例: ~/projects/my-app）"
    # Finder pastes a dragged path with quotes or backslash escapes.
    path=$(printf '%s' "$ANS" | sed -e "s/^'\(.*\)'\$/\1/" -e 's/^"\(.*\)"$/\1/' -e 's/\\\(.\)/\1/g')
    case "$path" in
      "~") path="$HOME" ;;
      "~/"*) path="$HOME/${path#??}" ;;
    esac
    while :; do
      case "$path" in ?*/) path=${path%/} ;; *) break ;; esac
    done
    case "$path" in
      /*/*|[!/]*/*) PARENT_DIR=${path%/*} ;;
      /*) PARENT_DIR=/ ;;
      *) PARENT_DIR=. ;;
    esac
    FOLDER=${path##*/}
    if valid_folder_name "$FOLDER" && check_dest; then return 0; fi
    echo "  別のパスを入力してください。"
  done
}

interview() {
  echo "新しいプロジェクトを作ります。順に質問に答えてください。"
  echo "（[ ] の中は、Enter だけを押したときの値です。Ctrl-C でいつでも中止できます）"

  echo
  echo "■ 作業フォルダ"
  if [ "$IS_MASTER" -eq 0 ] && [ "$(pwd -P)" = "$SCRIPT_DIR" ]; then
    choose 1 "このフォルダをそのまま使う: $SCRIPT_DIR" "別の場所に新しく作る"
    if [ "$PICK" -eq 1 ]; then IN_PLACE=1; fi
  fi
  if [ "$IN_PLACE" -eq 1 ]; then
    check_in_place || exit 1
    FOLDER=$(basename -- "$SCRIPT_DIR")
  else
    ask_dest
  fi

  echo
  echo "■ 開発言語"
  choose "" "TypeScript" "Rust" "GDScript（Godot）" "Python" "その他（自分で入力）"
  case "$PICK" in
    1) TYPE="typescript" ;;
    2) TYPE="rust" ;;
    3) TYPE="godot" ;;
    4) TYPE="python" ;;
    5) TYPE="generic"; ask_required "言語名（例: Go）"; CUSTOM_LANG="$ANS" ;;
  esac

  echo
  echo "■ フレームワーク"
  case "$TYPE" in
    typescript)
      choose 1 "使わない" "React + Vite" "Next.js" \
        "Tauri v2（TypeScript + Rust のデスクトップアプリ）" "その他（自分で入力）"
      case "$PICK" in
        2) FRAMEWORK="React + Vite" ;;
        3) FRAMEWORK="Next.js" ;;
        4) TYPE="tauri" ;;
        5) ask_required "フレームワーク名"; FRAMEWORK="$ANS" ;;
      esac ;;
    rust)
      choose 1 "使わない" "Axum（Web API）" \
        "Tauri v2（TypeScript + Rust のデスクトップアプリ）" "その他（自分で入力）"
      case "$PICK" in
        2) FRAMEWORK="Axum" ;;
        3) TYPE="tauri" ;;
        4) ask_required "フレームワーク名"; FRAMEWORK="$ANS" ;;
      esac ;;
    godot)
      echo "  Godot 4.x を使います。" ;;
    python)
      choose 1 "使わない" "FastAPI（Web API）" "Django" "その他（自分で入力）"
      case "$PICK" in
        2) FRAMEWORK="FastAPI" ;;
        3) FRAMEWORK="Django" ;;
        4) ask_required "フレームワーク名"; FRAMEWORK="$ANS" ;;
      esac ;;
    generic)
      ask "フレームワーク名（使わない場合は Enter）" ""; FRAMEWORK="$ANS"
      echo
      echo "■ コマンド（開発ループが確認なしで実行します）"
      ask_command "テスト（例: go test ./...）" 1; CUSTOM_TEST="$ANS"
      ask_command "ビルド（無ければ Enter）" 0; CUSTOM_BUILD="$ANS"
      ask_command "lint / 型検査（無ければ Enter）" 0; CUSTOM_LINT="$ANS"
      ask_command "フォーマット（無ければ Enter）" 0; CUSTOM_FMT="$ANS" ;;
  esac

  echo
  echo "■ プロジェクト名"
  ask "プロジェクト名" "$FOLDER"; PROJECT_NAME="$ANS"

  echo
  echo "■ 概要"
  ask "何を作るか、1行で（後で書く場合は Enter）" ""
  if [ -n "$ANS" ]; then OVERVIEW="$ANS"; fi

  set_type_defaults
  echo
  echo "■ 確認"
  if [ "$IN_PLACE" -eq 1 ]; then
    echo "  作業フォルダ:   ${DEST}（このフォルダを初期化）"
  else
    echo "  作業フォルダ:   ${DEST}（新しく作成）"
  fi
  echo "  プロジェクト名: $PROJECT_NAME"
  echo "  技術スタック:   $STACK"
  case "$OVERVIEW" in
    "{{"*) echo "  概要:           （後で記入）" ;;
    *) echo "  概要:           $OVERVIEW" ;;
  esac
  if [ -n "$CUSTOM_LANG" ]; then
    echo "  コマンド:       テスト: $CMD_TEST / ビルド: $CMD_BUILD / lint: $CMD_LINT / フォーマット: $CMD_FMT"
  fi
  echo "  Git:            初期化して最初のコミットまで行う（プッシュはしない）"
  while :; do
    ask "この内容で作成しますか？ (y/n)" "y"
    case "$ANS" in
      y|Y|yes|YES|Yes|はい) break ;;
      n|N|no|NO|No|いいえ) cancel ;;
    esac
    echo "  y か n を入力してください。"
  done
  echo
}

if [ "$INTERACTIVE" -eq 1 ]; then
  interview
else
  if [ -z "$PROJECT_NAME" ]; then
    if [ "$DIR_GIVEN" -eq 1 ]; then
      echo "エラー: --dir はプロジェクト名と一緒に指定してください" >&2
      exit 1
    fi
    if [ "$(pwd -P)" != "$SCRIPT_DIR" ]; then
      echo "エラー: 名前なしの初期化は、ハーネスを展開したフォルダの中で実行してください" >&2
      echo "  このフォルダを初期化する場合: cd \"$SCRIPT_DIR\" && ./create-new.sh" >&2
      echo "  別の場所に新しく作る場合:     create-new.sh <プロジェクト名> [--dir <親ディレクトリ>]" >&2
      exit 1
    fi
    if [ "$IS_MASTER" -eq 1 ]; then
      echo "エラー: ここはハーネスの配布元（make-zip.sh がある）なので初期化しません" >&2
      echo "  zip で始める場合:         ./make-zip.sh で作った zip をプロジェクトフォルダに展開して実行" >&2
      echo "  別の場所に新しく作る場合: ./create-new.sh <プロジェクト名> --dir <親ディレクトリ>" >&2
      exit 1
    fi
    IN_PLACE=1
    PROJECT_NAME=$(basename -- "$SCRIPT_DIR")
  fi

  FOLDER="$PROJECT_NAME"
  valid_folder_name "$FOLDER" || exit 1

  case "$TYPE" in
    rust|typescript|python|tauri|godot|generic) ;;
    *)
      echo "エラー: --type は rust / typescript / python / tauri / godot / generic のいずれかです: $TYPE" >&2
      exit 1 ;;
  esac

  if [ "$IN_PLACE" -eq 1 ]; then
    check_in_place || exit 1
  else
    check_dest || exit 1
  fi
  set_type_defaults
fi

# sed の置換文字列として安全にする（区切りは |）
esc() {
  printf '%s' "$1" | sed 's/[\\&|]/\\&/g'
}

# Everything is generated into STAGE, which is the only path cleanup may delete.
# In place, STAGE is a temp folder so a failure leaves the user's folder untouched.
if [ "$IN_PLACE" -eq 1 ]; then
  STAGE=$(mktemp -d "${TMPDIR:-/tmp}/harness-init.XXXXXX")
else
  STAGE="$DEST"
  if [ ! -d "$STAGE" ]; then mkdir "$STAGE"; fi
fi
trap 'echo "中断されたため、生成途中の $STAGE を削除します" >&2; rm -rf "$STAGE"; exit 130' INT TERM

generate() {
  cd "$STAGE"
  mkdir -p requirements docs scripts \
           .claude/agents .claude/commands .claude/hooks \
           .codex .agents

  cp "$SCRIPT_DIR/gui.html" gui.html
  cp "$SCRIPT_DIR/requirements/_template.md" requirements/_template.md
  cp "$SCRIPT_DIR/requirements/example.md" requirements/example.md
  cp "$SCRIPT_DIR/docs/harness-loop.md" docs/harness-loop.md
  # ハーネスの README はプロジェクトの README と衝突しないよう docs/ へ置く
  cp "$SCRIPT_DIR/README.md" docs/harness-readme.md
  cp "$SCRIPT_DIR/.claude/agents/implementer.md" .claude/agents/implementer.md
  cp "$SCRIPT_DIR/.claude/agents/tester.md" .claude/agents/tester.md
  cp "$SCRIPT_DIR/.claude/agents/reviewer.md" .claude/agents/reviewer.md
  cp "$SCRIPT_DIR/.claude/agents/requirements-verifier.md" .claude/agents/requirements-verifier.md
  cp "$SCRIPT_DIR/.claude/commands/dev-loop.md" .claude/commands/dev-loop.md
  cp "$SCRIPT_DIR/.claude/commands/verify-only.md" .claude/commands/verify-only.md
  cp "$SCRIPT_DIR/.claude/hooks/guard-push.sh" .claude/hooks/guard-push.sh
  cp "$SCRIPT_DIR/.claude/hooks/record-progress.sh" .claude/hooks/record-progress.sh
  cp "$SCRIPT_DIR/scripts/run-loop.sh" scripts/run-loop.sh
  cp "$SCRIPT_DIR/scripts/harness-check.sh" scripts/harness-check.sh
  cp "$SCRIPT_DIR/scripts/dashboard.sh" scripts/dashboard.sh
  # Codex: thin files that point to CLAUDE.md and .claude/, so nothing here needs filling in.
  cp "$SCRIPT_DIR/AGENTS.md" AGENTS.md
  for f in config.toml hooks.json rules/harness.rules agents/implementer.toml agents/tester.toml \
           agents/reviewer.toml agents/requirements-verifier.toml; do
    mkdir -p "$(dirname -- ".codex/$f")"
    cp "$SCRIPT_DIR/.codex/$f" ".codex/$f"
  done
  for f in dev-loop/SKILL.md dev-loop/agents/openai.yaml verify-only/SKILL.md verify-only/agents/openai.yaml; do
    mkdir -p "$(dirname -- ".agents/skills/$f")"
    cp "$SCRIPT_DIR/.agents/skills/$f" ".agents/skills/$f"
  done
  chmod +x .claude/hooks/guard-push.sh .claude/hooks/record-progress.sh \
           scripts/run-loop.sh scripts/harness-check.sh scripts/dashboard.sh

  # 種別ごとのディレクトリ（EXTRA_DIRS は tauri の crates/ tests/ 等）
  for d in "$DIR1" "$DIR2" $EXTRA_DIRS; do
    mkdir -p "$d"
    if [ -z "$(ls -A "$d")" ]; then : > "$d/.gitkeep"; fi
  done

  # CLAUDE.md: プロジェクト名と種別既定値を置換する
  sed \
    -e "s|{{\.\.\.}}|プレースホルダ|g" \
    -e "s|{{プロジェクト名}}|$(esc "$PROJECT_NAME")|g" \
    -e "s|{{例: Rust + TypeScript + Tauri / Godot 4.x / TypeScript + Vite}}|$(esc "$STACK")|g" \
    -e "s|{{src/}}|$(esc "$DIR1")|g" \
    -e "s|{{tests/}}|$(esc "$DIR2")|g" \
    -e "s|- \`$(esc "$DIR1")\` : {{役割}}|- \`$(esc "$DIR1")\` : $(esc "$DIR1_ROLE")|" \
    -e "s|- \`$(esc "$DIR2")\` : {{役割}}|- \`$(esc "$DIR2")\` : $(esc "$DIR2_ROLE")|" \
    -e "s|{{例: cargo build --locked / npm run build / make build}}|$(esc "$CMD_BUILD")|g" \
    -e "s|{{例: cargo test --locked / npm test / make test}}|$(esc "$CMD_TEST")|g" \
    -e "s|{{例: cargo clippy --locked / npm run lint / npx tsc --noEmit}}|$(esc "$CMD_LINT")|g" \
    -e "s|{{例: cargo fmt / npm run format}}|$(esc "$CMD_FMT")|g" \
    -e "s|{{言語・フレームワーク固有の規約。既存コードのスタイルに合わせる、等}}|$(esc "$RULE")|g" \
    -e "s|{{例: Conventional Commits / 日本語で簡潔に}}|日本語で簡潔に|g" \
    -e "s|{{何を作っているか、1〜3行}}|$(esc "$OVERVIEW")|g" \
    "$SCRIPT_DIR/CLAUDE.md" > CLAUDE.md

  # tauri: 主要ディレクトリとコマンド表に Rust / Tauri 分を追記する
  if [ "$TYPE" = "tauri" ]; then
    awk '
      /`src-tauri\/` :/ {
        print
        print "  - `crates/` : Rust コア（UI 非依存のロジック。使わない場合は削除してよい）"
        print "  - `tests/` : テスト"
        next
      }
      /^\| フォーマット \|/ {
        print
        print "| Rust テスト | `cargo test --locked --manifest-path src-tauri/Cargo.toml` |"
        print "| Rust lint | `cargo clippy --locked --manifest-path src-tauri/Cargo.toml -- -D warnings` |"
        print "| Rust フォーマット | `cargo fmt --manifest-path src-tauri/Cargo.toml` |"
        print "| アプリ開発起動 | `npm run tauri dev`（GUI が開くため開発ループ内では原則実行しない） |"
        print "| アプリビルド | `npm run tauri build` |"
        next
      }
      { print }
    ' CLAUDE.md > CLAUDE.md.tmp && mv CLAUDE.md.tmp CLAUDE.md
  fi

  # python: the type checker is a command of its own, next to the linter.
  if [ "$TYPE" = "python" ]; then
    awk '
      /^\| lint \/ 型検査 \|/ {
        sub(/lint \/ 型検査/, "lint")
        print
        print "| 型検査 | `uv run --locked mypy .` |"
        next
      }
      { print }
    ' CLAUDE.md > CLAUDE.md.tmp && mv CLAUDE.md.tmp CLAUDE.md
  fi

  # プロジェクトの README（雛形）
  {
    printf '# %s\n\n' "$PROJECT_NAME"
    printf '%s\n\n' "$OVERVIEW"
    printf '## 開発の進め方\n\n'
    printf 'Claude Code と Codex 用の開発ハーネスが入っている。\n'
    printf '要件を書いて `/dev-loop requirements/<要件ファイル>.md`（Codex では `$dev-loop …`）を実行すると、\n'
    printf '実装・テスト・レビュー・要件照合のループがプッシュ手前まで進む。\n\n'
    printf '%s\n' '- ハーネスの説明・改善履歴: `docs/harness-readme.md`'
    printf '%s\n' '- 図解と各種フォーム: `gui.html`（ブラウザで開く）'
    printf '%s\n' '- 要件テンプレート: `requirements/_template.md`'
    printf '%s\n' "- 最初に実行する要件（開発の土台作り）: \`$SETUP_REQ\`"
  } > README.md

  # .gitignore（種別ごと）
  {
    printf '.env\n.env.*\n!.env.example\n*.pem\n*.key\n.harness-logs/\n.DS_Store\n'
    printf '.claude/settings.local.json\n'
    # The zip is often still sitting in the folder it was extracted into.
    if [ "$IN_PLACE" -eq 1 ]; then printf '/claude-code-harness*.zip\n'; fi
    case "$TYPE" in
      rust) printf 'target/\n' ;;
      typescript)
        printf 'node_modules/\ndist/\n'
        if [ "$FRAMEWORK" = "Next.js" ]; then printf '.next/\nnext-env.d.ts\n*.tsbuildinfo\n'; fi ;;
      tauri) printf 'node_modules/\ndist/\ndist-ssr/\n*.local\ntarget/\nsrc-tauri/target/\nsrc-tauri/gen/schemas/\n' ;;
      godot) printf '.godot/\n' ;;
      python)
        printf '.venv/\n__pycache__/\n*.py[cod]\n.pytest_cache/\n.mypy_cache/\n.ruff_cache/\ndist/\nbuild/\n*.egg-info/\n'
        if [ "$FRAMEWORK" = "Django" ]; then printf 'db.sqlite3\n'; fi ;;
    esac
  } > .gitignore

  write_setup_requirement
  write_settings
  write_codex_rules
}

# The first requirement: build the minimum project so that the commands listed
# in CLAUDE.md actually run. Later requirements rely on them.
write_setup_requirement() {
  SETUP_EXTRA_CHECKS=""
  case "$TYPE" in
    rust)
      SETUP_SCOPE='- `Cargo.toml` と最小のソース（`src/main.rs` または `src/lib.rs`）を作る
- `Cargo.lock` も作ってコミットする（`cargo generate-lockfile`）。
  コマンドに `--locked` が付いているため、無いとビルドもテストも動かない'
      SETUP_DEPS='- 依存クレートは追加しない（標準ライブラリのみ）'
      if [ -n "$FRAMEWORK" ]; then
        SETUP_DEPS="- 追加してよい依存は、${FRAMEWORK} と、その動作・テストに必要なクレートのみ"
      fi
      ;;
    typescript)
      SETUP_SCOPE='- `package.json`（scripts に build / test / typecheck / format を定義）と `tsconfig.json` を作る
- `npm test` は監視モードにせず、1回実行して終了する設定にする
- `prettier` はハーネスのファイルと文書も書き換えるため、対象から外す
  （`.prettierignore` に `*.md`、`gui.html`、`.claude/`、`.codex/`、`.agents/` を書く）'
      SETUP_DEPS='- 追加してよい依存は、開発用の `typescript`、`vitest`、`prettier`、`@types/node` のみ'
      if [ -n "$FRAMEWORK" ]; then
        SETUP_DEPS="- 追加してよい依存は、${FRAMEWORK} を使うのに必要な公式パッケージ（型定義を含む）と、
  開発用の \`typescript\`、\`vitest\`、\`prettier\`、\`@types/node\` のみ"
      fi
      ;;
    tauri)
      SETUP_SCOPE='- Tauri v2 の最小アプリ（`package.json`、`src/`、`src-tauri/`）を作る
- 公式雛形（`npm create tauri-app@latest`）を使う場合は、別フォルダに生成してから取り込む
- `src-tauri/Cargo.lock` も作ってコミットする（`cargo generate-lockfile --manifest-path src-tauri/Cargo.toml`）。
  Rust 側のコマンドに `--locked` が付いているため、無いと動かない
- `package.json` の scripts に build / test / typecheck / format を定義する
- `npm test` は監視モードにせず、1回実行して終了する設定にする
- `prettier` はハーネスのファイルと文書も書き換えるため、対象から外す
  （`.prettierignore` に `*.md`、`gui.html`、`.claude/`、`.codex/`、`.agents/` を書く）'
      SETUP_DEPS='- 追加してよい依存は、公式雛形（vanilla-ts）に含まれるものと、開発用の `vitest`、`prettier` のみ
- Tauri の権限（capabilities）は公式雛形の初期値から広げない'
      SETUP_EXTRA_CHECKS='- [ ] Rust 側のテストと lint が通る
      - 検証: `cargo test --locked --manifest-path src-tauri/Cargo.toml` と `cargo clippy --locked --manifest-path src-tauri/Cargo.toml -- -D warnings` が終了コード0
'
      ;;
    python)
      SETUP_SCOPE='- `uv` で管理するプロジェクト（`pyproject.toml`、`uv.lock`、`.python-version`）と、
  最小のソース（`src/<パッケージ名>/`）を作る
- pytest / ruff / mypy の設定は `pyproject.toml` にまとめる
- `ruff format` は文書の中の Python コードも書き換えるため、Markdown を対象から外す
  （`[tool.ruff.format]` の `exclude = ["*.md"]`）'
      SETUP_TOOLS='開発用の `pytest`、`ruff`、`mypy`'
      SETUP_EXTRA_CHECKS='- [ ] 型検査が通る
      - 検証: `uv run --locked mypy .` が終了コード0
'
      # A Django project runs from manage.py. Everything else has to be installable, or
      # only the tests could import it. The check gets by with an allowed command.
      if [ "$FRAMEWORK" != "Django" ]; then
        SETUP_SCOPE="$SETUP_SCOPE
- ソースは、テスト以外からも読み込めるパッケージにする（ビルドバックエンドは \`uv_build\`）"
        SETUP_TOOLS="${SETUP_TOOLS}と、ビルドバックエンドの \`uv_build\`"
        SETUP_EXTRA_CHECKS="$SETUP_EXTRA_CHECKS- [ ] ソースがパッケージとして読み込める
      - 検証: \`pyproject.toml\` に \`[build-system]\` があり、pytest の \`pythonpath\` を設定せずに
        \`uv run --locked pytest\` が終了コード0
"
      fi
      SETUP_DEPS="- 追加してよい依存は、${SETUP_TOOLS} のみ"
      if [ -n "$FRAMEWORK" ]; then
        SETUP_DEPS="- 追加してよい依存は、${FRAMEWORK} とその動作・テストに必要なもの（型定義を含む）と、
  ${SETUP_TOOLS} のみ"
      fi
      ;;
    godot)
      SETUP_SCOPE='- `project.godot` と、起動できる最小のシーンを作る
- `Makefile` に build / test を定義する。どちらも画面を開かない headless 実行にする
- build は、プロジェクトの読み込みでエラーが出ないことの確認までとする（書き出しは含めない）'
      SETUP_DEPS='- テスト用アドオンは追加しない（GDScript のスクリプトを headless で実行して検証する）'
      ;;
    generic)
      SETUP_SCOPE='- {{作るもの。例: package.json と tsconfig.json / Cargo.toml / Makefile}}'
      SETUP_DEPS='- 追加してよい依存は {{例: typescript、vitest のみ / なし}}'
      if [ -n "$CUSTOM_LANG" ]; then
        SETUP_SCOPE="- ${CUSTOM_LANG} の最小構成（設定ファイルとソース）を作る
- ビルド結果やキャッシュなどの生成物を \`.gitignore\` に追加する"
        SETUP_DEPS='- 追加してよい依存は、CLAUDE.md のコマンドの実行に必要な開発用ツールのみ'
        if [ -n "$FRAMEWORK" ]; then
          SETUP_DEPS="- 追加してよい依存は、${FRAMEWORK} とその動作に必要なものと、
  CLAUDE.md のコマンドの実行に必要な開発用ツールのみ"
        fi
      fi
      ;;
  esac

  if [ -n "$FRAMEWORK" ]; then
    SETUP_SCOPE="$SETUP_SCOPE
- ${FRAMEWORK} を使い、動作を確認できる最小の機能を1つ作る"
  fi

  SETUP_BUILD_CHECK=""
  if [ "$CMD_BUILD" != "なし" ]; then
    SETUP_BUILD_CHECK="- [ ] ビルドが通る
      - 検証: \`$CMD_BUILD\` が終了コード0
"
  fi
  # godot has no default lint/format command, so there is nothing to check yet.
  SETUP_STYLE_CHECKS=""
  LINT_LABEL="lint / 型検査"
  if [ "$TYPE" = "python" ]; then LINT_LABEL="lint "; fi
  if [ "$TYPE" != "godot" ] && [ "$CMD_LINT" != "なし" ]; then
    SETUP_STYLE_CHECKS="- [ ] ${LINT_LABEL}が通る
      - 検証: \`$CMD_LINT\` が終了コード0
"
  fi
  if [ "$TYPE" != "godot" ] && [ "$CMD_FMT" != "なし" ]; then
    SETUP_STYLE_CHECKS="${SETUP_STYLE_CHECKS}- [ ] フォーマットが実行できる
      - 検証: \`$CMD_FMT\` が終了コード0
"
  fi

  cat > "$SETUP_REQ" <<EOF
# 要件: 開発の土台を作る

- ID: $TODAY-setup
- 作成日: $TODAY
- 状態: 未着手
- 優先順位: 1
- 見積: ?

## 目的

ビルドとテストが動く最小構成を作り、以降の要件を開発ループで回せるようにする。

## 背景・現状

ハーネスを配置した直後で、アプリのコードもビルド設定もまだ無い。
CLAUDE.md のコマンドは実行できず、テスト環境は未整備。

## やること（スコープ）

$SETUP_SCOPE
- 動作確認用の最小のコードと、それを検証するテストを1件以上作る

## やらないこと（非スコープ）

- アプリ固有の機能は作らない
- ハーネスのファイル（CLAUDE.md、AGENTS.md、.claude/、.codex/、.agents/、docs/、scripts/run-loop.sh、scripts/harness-check.sh、scripts/dashboard.sh、gui.html）は変更しない

## 受け入れ条件

${SETUP_BUILD_CHECK}- [ ] テストが1件以上実行され、全て通る
      - 検証: \`$CMD_TEST\` が終了コード0で、実行件数が1以上
${SETUP_STYLE_CHECKS}${SETUP_EXTRA_CHECKS}
## 制約

$SETUP_DEPS

## 完了条件

- 上記の受け入れ条件が全て達成されている
- レビュー指摘（重大度: 高・中）が解消されている
- 作業ブランチにコミット済みで、プッシュはしていない

## 人間に判断してほしい点（あれば）

- なし

## 参考

- なし
EOF
}

# One allow entry for a command typed by the user (ask_command limited its characters).
allow_rule() {
  case "$1" in
    "") ;;
    # A bare runner would allow every subcommand, so it is matched exactly.
    make|npm|npx|pnpm|yarn|bun|node|deno|python|python3|uv|poetry|ruby|bundle|rake|php|composer|java|gradle|mvn|dotnet|go|cargo|swift|docker)
      printf '      "Bash(%s)",\n' "$1" ;;
    *) printf '      "Bash(%s:*)",\n' "$1" ;;
  esac
}

# .claude/settings.json: 種別に合わせて allow / ask を調整して生成する。
# deny（プッシュ禁止など）は種別によらず固定。
# The type generic gets exactly the file of the master (tests/check_zip.sh compares them).
write_settings() {
  ALLOW_EXTRA=""
  ASK_EXTRA=""
  case "$TYPE" in
    rust)
      ALLOW_EXTRA='      "Bash(cargo test --locked:*)",
      "Bash(cargo build --locked:*)",
      "Bash(cargo clippy --locked:*)",
      "Bash(cargo fmt:*)",
      "Bash(make test:*)",
      "Bash(make build:*)",
'
      ASK_EXTRA='      "Bash(cargo add:*)",
'
      ;;
    typescript)
      ALLOW_EXTRA='      "Bash(npm test:*)",
      "Bash(npm run build:*)",
      "Bash(npm run lint:*)",
      "Bash(npm run typecheck:*)",
      "Bash(npm run format:*)",
      "Bash(npx tsc:*)",
      "Bash(make test:*)",
      "Bash(make build:*)",
'
      ASK_EXTRA='      "Bash(npm install:*)",
'
      ;;
    tauri)
      ALLOW_EXTRA='      "Bash(cargo test --locked:*)",
      "Bash(cargo build --locked:*)",
      "Bash(cargo check --locked:*)",
      "Bash(cargo clippy --locked:*)",
      "Bash(cargo fmt:*)",
      "Bash(npm test:*)",
      "Bash(npm run build:*)",
      "Bash(npm run lint:*)",
      "Bash(npm run typecheck:*)",
      "Bash(npm run format:*)",
      "Bash(npx tsc:*)",
      "Bash(make test:*)",
      "Bash(make build:*)",
'
      # 依存追加と、GUI・開発サーバーを起動して止まらないコマンドは確認を挟む
      ASK_EXTRA='      "Bash(npm install:*)",
      "Bash(cargo add:*)",
      "Bash(npm run dev:*)",
      "Bash(npm run tauri:*)",
      "Bash(npx tauri:*)",
      "Bash(cargo tauri:*)",
'
      ;;
    python)
      ALLOW_EXTRA='      "Bash(uv run --locked pytest:*)",
      "Bash(uv run --locked ruff check:*)",
      "Bash(uv run --locked ruff format:*)",
      "Bash(uv run --locked mypy:*)",
'
      ASK_EXTRA='      "Bash(uv add:*)",
'
      ;;
    godot)
      ALLOW_EXTRA='      "Bash(godot:*)",
      "Bash(make test:*)",
      "Bash(make build:*)",
'
      ;;
    generic)
      ALLOW_EXTRA='      "Bash(cargo test --locked:*)",
      "Bash(cargo build --locked:*)",
      "Bash(cargo clippy --locked:*)",
      "Bash(cargo fmt:*)",
      "Bash(npm test:*)",
      "Bash(npm run build:*)",
      "Bash(npm run lint:*)",
      "Bash(npm run typecheck:*)",
      "Bash(npx tsc:*)",
      "Bash(make test:*)",
      "Bash(make build:*)",
'
      ASK_EXTRA='      "Bash(npm install:*)",
      "Bash(cargo add:*)",
'
      if [ -n "$CUSTOM_LANG" ]; then
        ASK_EXTRA=""
        # The trailing x keeps the final newline, which $(...) would drop.
        ALLOW_EXTRA=$(for c in "$CUSTOM_TEST" "$CUSTOM_BUILD" "$CUSTOM_LINT" "$CUSTOM_FMT"; do
          allow_rule "$c"
        done; echo x)
        ALLOW_EXTRA=${ALLOW_EXTRA%x}
      fi
      ;;
  esac

  cat > .claude/settings.json <<EOF
{
  "\$schema": "https://json.schemastore.org/claude-code-settings.json",
  "env": {
    "GIT_CONFIG_COUNT": "3",
    "GIT_CONFIG_KEY_0": "url.push-disabled://.pushInsteadOf",
    "GIT_CONFIG_VALUE_0": "https://",
    "GIT_CONFIG_KEY_1": "url.push-disabled://.pushInsteadOf",
    "GIT_CONFIG_VALUE_1": "ssh://",
    "GIT_CONFIG_KEY_2": "url.push-disabled://.pushInsteadOf",
    "GIT_CONFIG_VALUE_2": "git@"
  },
  "permissions": {
    "defaultMode": "acceptEdits",
    "allow": [
      "Bash(git status:*)",
      "Bash(git diff:*)",
      "Bash(git log:*)",
      "Bash(git show:*)",
      "Bash(git switch:*)",
      "Bash(git add:*)",
      "Bash(git commit:*)",
      "Bash(mkdir:*)",
${ALLOW_EXTRA}      "Bash(ls:*)"
    ],
    "ask": [
${ASK_EXTRA}      "Bash(git merge:*)",
      "Bash(git rebase:*)",
      "Edit(/requirements/**)",
      "Edit(/CLAUDE.md)",
      "Edit(/AGENTS.md)",
      "Edit(/.codex/**)",
      "Edit(/.agents/**)",
      "Edit(/docs/harness-loop.md)",
      "Edit(/scripts/run-loop.sh)",
      "Edit(/scripts/dashboard.sh)",
      "Edit(/scripts/harness-check.sh)"
    ],
    "deny": [
      "Bash(git push:*)",
      "Bash(gh pr create:*)",
      "Bash(gh pr new:*)",
      "Bash(gh pr merge:*)",
      "Bash(gh release:*)",
      "Bash(git reset --hard:*)",
      "Bash(git clean:*)",
      "Bash(sudo:*)",
      "Read(.env)",
      "Read(.env.*)",
      "Read(!.env.example)",
      "Read(!.env.sample)",
      "Read(!.env.template)",
      "Read(*.key)",
      "Read(*.pem)",
      "Read(~/.ssh/**)"
    ]
  },
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "\"\$CLAUDE_PROJECT_DIR/.claude/hooks/guard-push.sh\"",
            "onFailure": "block"
          }
        ]
      }
    ],
    "SubagentStart": [
      {
        "matcher": "implementer|tester|reviewer|requirements-verifier",
        "hooks": [
          {
            "type": "command",
            "command": "\"\$CLAUDE_PROJECT_DIR/.claude/hooks/record-progress.sh\"",
            "timeout": 10
          }
        ]
      }
    ],
    "SubagentStop": [
      {
        "matcher": "implementer|tester|reviewer|requirements-verifier",
        "hooks": [
          {
            "type": "command",
            "command": "\"\$CLAUDE_PROJECT_DIR/.claude/hooks/record-progress.sh\"",
            "timeout": 10
          }
        ]
      }
    ],
    "PermissionRequest": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "\"\$CLAUDE_PROJECT_DIR/.claude/hooks/record-progress.sh\"",
            "timeout": 10
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "\"\$CLAUDE_PROJECT_DIR/.claude/hooks/record-progress.sh\"",
            "timeout": 10
          }
        ]
      }
    ],
    "StopFailure": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "\"\$CLAUDE_PROJECT_DIR/.claude/hooks/record-progress.sh\"",
            "timeout": 10
          }
        ]
      }
    ],
    "SessionEnd": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "\"\$CLAUDE_PROJECT_DIR/.claude/hooks/record-progress.sh\"",
            "timeout": 10
          }
        ]
      }
    ]
  }
}
EOF
}

# The commands of CLAUDE.md that do not work inside the sandbox of Codex: uv needs its cache
# in the home folder, and nothing is known about a command that the user typed. The same
# commands are in permissions.allow. The others run in the sandbox and need no rule.
write_codex_rules() {
  {
    case "$TYPE" in
      python)
        printf 'prefix_rule(pattern = ["uv", "run", "--locked", ["pytest", "mypy"]], decision = "allow")\n'
        printf 'prefix_rule(pattern = ["uv", "run", "--locked", "ruff", ["check", "format"]], decision = "allow")\n' ;;
      generic)
        for c in "$CUSTOM_TEST" "$CUSTOM_BUILD" "$CUSTOM_LINT" "$CUSTOM_FMT"; do
          # A rule always covers every longer command, so a bare runner (`make`) gets none.
          # ask_command allowed no quotes or backslashes: the words can be quoted as they are.
          case "$(allow_rule "$c")" in
            *':*)'*) printf 'prefix_rule(pattern = ["%s"], decision = "allow")\n' \
                       "$(printf '%s' "$c" | sed -e 's/  */", "/g')" ;;
          esac
        done ;;
    esac
  } >> .codex/rules/harness.rules
}

# In place only: copy STAGE over the extracted harness. The templates are replaced;
# anything the user already had is kept.
apply_stage() {
  cd "$STAGE"
  find . -type f | while IFS= read -r f; do
    f=${f#./}
    target="$DEST/$f"
    mkdir -p "$(dirname -- "$target")"
    case "$f" in
      .gitignore)
        if [ -f "$target" ]; then
          # Keep the existing rules; add only the missing ones.
          if [ -n "$(tail -c 1 "$target")" ]; then echo >> "$target"; fi
          while IFS= read -r line; do
            grep -qxF -- "$line" "$target" || printf '%s\n' "$line" >> "$target"
          done < "$f"
          continue
        fi ;;
      */.gitkeep)
        if [ -n "$(ls -A "$(dirname -- "$target")")" ]; then continue; fi ;;
    esac
    cp -p "$f" "$target"
  done
}

# Not `if ! ( generate )`: a shell ignores set -e inside a condition, so a failed
# cp in the middle would go unnoticed.
set +e
( set -e; generate )
rc=$?
set -e
if [ "$rc" -ne 0 ]; then
  echo "エラー: 生成に失敗したため、生成途中の $STAGE を削除します" >&2
  rm -rf "$STAGE"
  exit 1
fi

if [ "$IN_PLACE" -eq 1 ]; then
  trap 'echo "中断されました。配置の途中なので、zip を展開し直してから、もう一度実行してください" >&2; rm -rf "$STAGE"; exit 130' INT TERM
  set +e
  ( set -e; apply_stage )
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    rm -rf "$STAGE"
    echo "エラー: ファイルの配置に失敗しました。zip を展開し直してから、もう一度実行してください" >&2
    exit 1
  fi
  # Safe while running: the shell keeps reading the already opened file.
  rm -f "$DEST/create-new.sh"
fi

# Every file is in place now. An interrupt during git init or the first commit (a
# hook or a signing prompt can take long) must not delete the finished project.
placed_interrupt() {
  if [ "$IN_PLACE" -eq 1 ]; then rm -rf "$STAGE"; fi
  echo "中断されました。ファイルの配置は終わっているので、残してあります: $DEST" >&2
  if [ "$DO_GIT" -eq 1 ]; then
    echo "  Git の初期化か最初のコミットが済んでいない可能性があります。git status で確認してください。" >&2
  fi
  exit 130
}
trap placed_interrupt INT TERM

# --- git 初期化 -------------------------------------------------------------
# Stage only what this script wrote. In place, the folder may hold the user's own files.
stage_for_commit() {
  if [ "$IN_PLACE" -eq 0 ]; then
    git add -A
    return
  fi
  ( cd "$STAGE" && find . -type f ) | while IFS= read -r f; do
    if [ -e "$f" ]; then git add -- "$f" || return 1; fi
  done
}

GIT_NOTE="git init はしていません（--no-git）"
COMMITTED=0
if [ "$DO_GIT" -eq 1 ]; then
  if ! command -v git >/dev/null 2>&1; then
    echo "警告: git が見つからないため git init をスキップしました" >&2
    GIT_NOTE="git が見つからず git init をスキップしました"
  else
    cd "$DEST"
    if [ -e .git ]; then
      GIT_DONE="既存の git リポジトリを使用"
    else
      if ! git init -b main >/dev/null 2>&1; then
        git init >/dev/null
        git symbolic-ref HEAD refs/heads/main 2>/dev/null || true
      fi
      GIT_DONE="git init 済み"
    fi
    BRANCH=$(git symbolic-ref --short HEAD 2>/dev/null || echo "不明")
    if [ "$DO_COMMIT" -eq 0 ]; then
      GIT_NOTE="${GIT_DONE}（初回コミットはしていません: --no-commit）"
    elif git rev-parse -q --verify HEAD >/dev/null 2>&1; then
      echo "警告: 既にコミットのあるリポジトリのため、自動ではコミットしませんでした" >&2
      echo "  内容を確認してからコミットしてください（git status で確認できます）" >&2
      GIT_NOTE="${GIT_DONE}（既存の履歴があるためコミットはしていません）"
    elif STAGED=$(git -c core.quotePath=false ls-files) && [ -n "$STAGED" ]; then
      # git commit would take them along, and the user has not said that they belong in there.
      echo "警告: 先に git add したファイルがあるため、自動ではコミットしませんでした:" >&2
      printf '%s\n' "$STAGED" | sed -e 's/^/  /' -e 10q >&2
      echo "  含めるかどうかを決めてから、「次にやること」の 1 の手順でコミットしてください" >&2
      GIT_NOTE="${GIT_DONE}（先に git add したファイルがあるためコミットはしていません）"
    elif [ -z "$(git config user.name || true)" ] || [ -z "$(git config user.email || true)" ]; then
      echo "警告: git の user.name / user.email が未設定のため初回コミットをスキップしました" >&2
      echo "  git config --global user.name \"名前\" / user.email \"メール\" を設定してから、" >&2
      echo "  「次にやること」の 1 の手順でコミットしてください" >&2
      GIT_NOTE="${GIT_DONE}（user.name/email 未設定のため初回コミットはスキップ）"
    elif stage_for_commit && git commit -q -m "ハーネス一式入りの初期構成を作成"; then
      COMMITTED=1
      GIT_NOTE="${GIT_DONE}＋初回コミット済み（ブランチ: ${BRANCH}、プッシュはしていません）"
      LEFTOVER=$(git status --porcelain)
      if [ -n "$LEFTOVER" ]; then
        echo "警告: ハーネス以外のファイルは初回コミットに含めていません:" >&2
        printf '%s\n' "$LEFTOVER" | sed 's/^/  /' >&2
        echo "  必要ならコミットし、不要なら .gitignore に追加してください（残っていると開発ループが止まります）" >&2
      fi
    else
      echo "警告: 初回コミットに失敗しました。上のエラーを確認し、手動でコミットしてください" >&2
      GIT_NOTE="${GIT_DONE}（初回コミットは失敗）"
    fi
  fi
fi
if [ "$IN_PLACE" -eq 1 ]; then rm -rf "$STAGE"; fi
trap - INT TERM

# --- 生成結果と「次にやること」 ---------------------------------------------
if [ "$IN_PLACE" -eq 1 ]; then
  echo "このフォルダをプロジェクトとして初期化しました: $DEST"
else
  echo "生成しました: $DEST"
fi
echo "プロジェクト名: $PROJECT_NAME"
if [ "$INTERACTIVE" -eq 1 ]; then echo "技術スタック: $STACK"; fi
echo "種別: $TYPE / $GIT_NOTE"
echo
echo "配置したもの:"
echo "  CLAUDE.md / AGENTS.md / README.md / gui.html / .gitignore"
echo "  requirements/（$TODAY-setup.md, _template.md, example.md）"
echo "  docs/（harness-loop.md, harness-readme.md）"
echo "  .claude/（agents 4種, commands 2種, settings.json, hooks 2種）"
echo "  .codex/ と .agents/（Codex 用。担当4種, スキル2種, 権限と規則, hook の登録）"
if [ -n "$EXTRA_DIRS" ]; then
  echo "  scripts/（run-loop.sh, harness-check.sh, dashboard.sh） / $DIR1 / $DIR2 / $EXTRA_DIRS"
else
  echo "  scripts/（run-loop.sh, harness-check.sh, dashboard.sh） / $DIR1 / $DIR2"
fi
echo

TODO_LIST=$(cd "$DEST" && grep -n '{{' CLAUDE.md README.md "$SETUP_REQ" || true)
if [ -n "$TODO_LIST" ]; then
  echo "要記入（{{...}} が残っている箇所）:"
  printf '%s\n' "$TODO_LIST"
  echo
fi

if [ "$TYPE" = "tauri" ]; then
  cat <<'EOF'
注意（tauri 種別）:
  Tauri アプリ本体の雛形（package.json、src-tauri/Cargo.toml、
  src-tauri/tauri.conf.json 等）はまだありません。下の手順2の要件で作ります。
  自分で公式の雛形を使う場合は、別フォルダに生成してから取り込んでください。
    npm create tauri-app@latest
  生成された src/・src-tauri/・package.json 等をこのフォルダへ移し、
  CLAUDE.md / .claude/ / requirements/ 等のハーネス側ファイルは上書きしないこと。
  Rust ワークスペース構成（ルート Cargo.toml + crates/）にする場合は、
  CLAUDE.md の cargo コマンドを --workspace 形式に直してください。

EOF
fi

if [ "$TYPE" = "python" ] && ! command -v uv >/dev/null 2>&1; then
  cat <<'EOF'
注意（python 種別）:
  uv が見つかりません。テストや lint のコマンドは uv を使うので、先に入れてください。
    https://docs.astral.sh/uv/getting-started/installation/

EOF
fi

echo "次にやること:"
if [ "$IN_PLACE" -eq 0 ]; then
  echo "  0. cd \"$DEST\""
fi
# Without the first commit, `git commit -am` would leave the harness out: git does not know its files yet.
commit_harness_steps() {
  echo "     ハーネスのファイルはまだコミットしていないので、git status で見てから、一緒に加える。"
  git -C "$DEST" rev-parse --git-dir >/dev/null 2>&1 || echo "       git init -b main"
  echo "       git status"
  echo "       git add ."
  echo "       git commit -m \"ハーネス一式を追加\""
  echo "     加えないファイルは、先に .gitignore に書く（git add 済みなら git rm --cached <ファイル> で外す）。"
}
if [ -n "$TODO_LIST" ]; then
  echo "  1. 上の要記入項目を埋めてコミットする（未コミットの変更が残っていると開発ループは止まる）。"
  if [ "$COMMITTED" -eq 1 ]; then
    echo "       git commit -am \"プロジェクトの概要を記入\""
  else
    commit_harness_steps
  fi
  cat <<'EOF'
     コマンドを変えたら .claude/settings.json の permissions.allow にも追加する
     （Codex のサンドボックスで動かないものは .codex/rules/harness.rules にも）。
EOF
elif [ "$COMMITTED" -eq 0 ]; then
  echo "  1. $SETUP_REQ を確認し、必要なら直す（追加してよい依存など）。"
  echo "     そのあとコミットする（未コミットの変更が残っていると開発ループは止まる）。"
  commit_harness_steps
else
  cat <<EOF
  1. $SETUP_REQ を確認し、必要なら直す（追加してよい依存など）。
     このファイルのコミットは不要。CLAUDE.md など他のファイルを直した場合は、コミットしておく。
EOF
fi
cat <<EOF
  2. Claude Code を起動し、最初の要件で開発の土台（ビルドとテストが動く最小構成）を作る。
       /dev-loop $SETUP_REQ
     依存の追加などで確認が出るので、これは対話モードで実行する。
  3. 以降は requirements/_template.md をコピーして要件を書き（gui.html のフォームでも作れる）、
       /dev-loop requirements/<要件ファイル>.md
     を実行する。パスを省くと、優先順位が一番上の要件になる（gui.html の「PBL」で並べ替えられる）。
     要件ファイルはコミットしなくてよい（ループが作業ブランチにコミットする）。
  ループはローカルコミットまでで止まり、プッシュは人間が行う。
  進み具合は、別のターミナルで scripts/dashboard.sh を実行すると見られる（q で終わる）。

  Codex で使う場合: 初回だけ、フォルダを信頼し、hook を確認して承認する
  （docs/harness-readme.md の「Codex で使う」）。コマンドは /dev-loop の代わりに \$dev-loop と書く。
EOF
