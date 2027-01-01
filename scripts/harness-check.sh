#!/bin/sh
# CLAUDE.md のコマンド表のうち、ビルド・テスト・lint・型検査を順に実行する。
# 1つでも失敗したら、終了コード1で終わる。
# 使い方: scripts/harness-check.sh [--codex]
#   --codex を付けると、Codex がループの中で実行したときと同じ範囲（サンドボックス）で動かす。
#
# - run-loop.sh が、開発ループの「成功」という報告を確かめるために使う。手で実行してもよい。
# - 実行するのは、用途の欄が「ビルド」の行と、「テスト」「lint」「型検査」を含む行。
#   1つの欄に2つ以上あれば、書いた順に全て実行する。かっこの中にあるものは、補足とみなして実行しない。
#   「なし」の行と、{{...}} が残っている行は飛ばす。
set -u

CDPATH='' cd -- "$(dirname -- "$0")/.." || exit 1
CODEX=0
if [ "${1:-}" = "--codex" ]; then CODEX=1; fi

# These commands run code that nobody has reviewed yet, so git cannot push from here either.
# Claude Code gets the same variables from "env" in .claude/settings.json.
i="${GIT_CONFIG_COUNT:-0}"
for prefix in https:// ssh:// git@; do
  export "GIT_CONFIG_KEY_$i=url.push-disabled://.pushInsteadOf" "GIT_CONFIG_VALUE_$i=$prefix"
  i=$((i + 1))
done
export GIT_CONFIG_COUNT="$i"

# Codex runs a command outside its sandbox without asking only when a rule allows it.
run_command() {
  # shellcheck disable=SC2086  # split on purpose: the rules look at the separate words
  if [ "$CODEX" -eq 1 ] &&
     ! codex execpolicy check --rules .codex/rules/harness.rules -- $1 2>/dev/null |
       grep -q '"decision":"allow"'; then
    codex sandbox -- sh -c "$1"
  else
    sh -c "$1"
  fi
}

# One command per line, from rows such as: | テスト | 単体: `npm test`、画面: `npm run e2e` |
# Under any other heading than コマンド, the column has to begin with a command: a row about where the
# tests are may name a folder in the same way. A command in parentheses gets a "#" in front.
COMMANDS=$(LC_ALL=C awk '
  !/^\|/ { listed = 0 }
  /^\|[^|]*\| *コマンド *\|/ { listed = 1 }
  /^\| *(ビルド *|[^|]*(テスト|lint|型検査)[^|]*)\|/ {
    sub(/^\|[^|]*\| */, "")
    if (!listed && !/^`/) next
    count = split($0, part, "`")
    depth = 0
    for (i = 1; i + 1 < count && part[i] !~ /\|/; i += 2) {
      depth += gsub(/\(|（/, "", part[i]) - gsub(/\)|）/, "", part[i])
      if (depth < 0) depth = 0
      print (depth ? "#" : "") part[i + 1]
    }
  }' CLAUDE.md)

RAN=0
FAILED=0
while IFS= read -r cmd; do
  case "$cmd" in
    ""|なし) continue ;;
    "#"*) echo "省略（かっこの中）: ${cmd#?}"; continue ;;
    *"{{"*) echo "省略（未記入）: $cmd"; continue ;;
  esac
  RAN=$((RAN + 1))
  echo "== $cmd"
  # No terminal on stdin: some test runners would wait for changes instead of finishing.
  if run_command "$cmd" < /dev/null; then
    echo "OK: $cmd"
  else
    echo "NG: ${cmd}（終了コード $?）"
    FAILED=1
  fi
done <<EOF
$COMMANDS
EOF

if [ "$RAN" -eq 0 ]; then
  echo "NG: CLAUDE.md のコマンド表に、実行できるコマンドがありません。"
  FAILED=1
fi
exit "$FAILED"
