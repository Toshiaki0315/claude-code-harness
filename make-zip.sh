#!/bin/sh
# Build the distribution zip: dist/claude-code-harness.zip
#
# Usage: ./make-zip.sh
#
# - Only the files listed below are packed, so personal files such as
#   .claude/settings.local.json never end up in the zip.
# - The files sit at the top level of the zip: extract it inside the project folder.
# - This script itself is not packed. create-new.sh uses its presence to recognise
#   the master copy and refuses to initialise it in place.
set -eu

FILES="CLAUDE.md
AGENTS.md
README.md
create-new.sh
gui.html
requirements/_template.md
requirements/example.md
docs/harness-loop.md
scripts/run-loop.sh
scripts/harness-check.sh
scripts/dashboard.sh
.claude/settings.json
.claude/agents/implementer.md
.claude/agents/tester.md
.claude/agents/reviewer.md
.claude/agents/requirements-verifier.md
.claude/commands/dev-loop.md
.claude/commands/verify-only.md
.claude/hooks/guard-push.sh
.claude/hooks/record-progress.sh
.codex/config.toml
.codex/hooks.json
.codex/rules/harness.rules
.codex/agents/implementer.toml
.codex/agents/tester.toml
.codex/agents/reviewer.toml
.codex/agents/requirements-verifier.toml
.agents/skills/dev-loop/SKILL.md
.agents/skills/dev-loop/agents/openai.yaml
.agents/skills/verify-only/SKILL.md
.agents/skills/verify-only/agents/openai.yaml"

cd -- "$(dirname -- "$0")"
OUT="dist/claude-code-harness.zip"

for c in zip unzip; do
  command -v "$c" >/dev/null 2>&1 || { echo "エラー: $c コマンドが見つかりません" >&2; exit 1; }
done
for f in $FILES; do
  [ -f "$f" ] || { echo "エラー: 配布するファイルがありません: $f" >&2; exit 1; }
done

# A newly added file is easy to forget here, so report whatever is left out.
SKIPPED=$(find .claude .codex .agents docs requirements scripts -type f ! -name .DS_Store ! -name settings.local.json | while IFS= read -r f; do
  printf '%s\n' "$FILES" | grep -qxF -- "$f" || printf '  %s\n' "$f"
done)

TMP=$(mktemp -d "${TMPDIR:-/tmp}/harness-zip.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
trap 'exit 130' INT TERM

chmod +x create-new.sh scripts/*.sh .claude/hooks/*.sh
printf '%s\n' "$FILES" | zip -q -X "$TMP/harness.zip" -@

# Rehearse the real use before replacing the previous zip: extract and initialise.
mkdir "$TMP/check"
unzip -q "$TMP/harness.zip" -d "$TMP/check"
if ! ( cd "$TMP/check" && ./create-new.sh --no-git ) >"$TMP/log" 2>&1; then
  echo "エラー: 作った zip を展開して初期化できませんでした:" >&2
  cat "$TMP/log" >&2
  exit 1
fi

mkdir -p dist
mv -f "$TMP/harness.zip" "$OUT"

# ${OUT} needs the braces: in a UTF-8 terminal, the sh of macOS takes the next character into the name.
echo "作成しました: $(pwd)/${OUT}（展開と初期化の動作確認済み）"
if [ -n "$SKIPPED" ]; then
  echo "zip に入れていないファイル:"
  printf '%s\n' "$SKIPPED"
  echo "  配布に必要なものがあれば、make-zip.sh の FILES と create-new.sh に追加してください。"
fi
