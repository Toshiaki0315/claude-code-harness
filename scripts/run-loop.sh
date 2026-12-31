#!/bin/sh
# 開発ループをヘッドレス（無人）で実行する。
# 使い方: scripts/run-loop.sh [--codex] requirements/<要件ファイル>.md
#   --codex を付けると、Claude Code の代わりに Codex で実行する。
#
# 前提（Claude Code）:
# - Claude Code CLI (claude) がインストール・ログイン済みであること
# - このフォルダで一度 claude を対話モードで起動し、フォルダを信頼済みであること
#   （信頼していないと .claude/settings.json の allow が全て無視される）
# - .claude/settings.json の allow に必要なビルド/テストコマンドが入っていること
#   （allow に無いコマンドは無人実行では拒否され、ループが止まる）
#
# 前提（Codex）:
# - Codex CLI (codex) がインストール・ログイン済みであること
# - このフォルダで一度 codex を対話モードで起動し、フォルダを信頼し、/hooks で hook を承認済みであること
#
# 環境変数（Claude Code だけ。Codex には同じ上限が無い）:
# - MAX_TURNS   : ターン数上限（既定 200）
# - MAX_BUDGET  : 予算上限 USD（既定 10。空にしても 10 のまま。増やすときは金額を指定する）
# - BASH_DEFAULT_TIMEOUT_MS : 1つのコマンドを打ち切るまでのミリ秒（既定 600000 = 10分）
#
# 終了コード: 0 成功 / 2 要件を満たせず終了 / 3 結果の行が無い /
#             4 成功という報告が実際の状態と食い違う / それ以外 途中で止まった
set -eu

# 合否の基準と権限を決めるファイル。ループの中では書き換えさせない。
GUARDED="requirements CLAUDE.md AGENTS.md .claude .codex .agents
docs/harness-loop.md scripts/run-loop.sh scripts/harness-check.sh"

AI=claude
AI_NAME="Claude Code"
if [ "${1:-}" = "--codex" ]; then AI=codex; AI_NAME="Codex CLI"; shift; fi

REQ="${1:-}"
if [ -z "$REQ" ] || [ ! -f "$REQ" ]; then
  echo "使い方: $0 [--codex] requirements/<要件ファイル>.md" >&2
  exit 1
fi

if ! command -v "$AI" >/dev/null 2>&1; then
  echo "エラー: $AI コマンドが見つかりません。$AI_NAME をインストールしてください。" >&2
  exit 1
fi

# Settings, hooks and the rules for GUARDED only apply when the AI starts in the folder that has them.
REQ="$(CDPATH='' cd -- "$(dirname -- "$REQ")" && pwd -P)/$(basename -- "$REQ")"
CDPATH='' cd -- "$(dirname -- "$0")/.."
ROOT=$(pwd -P)
case "$REQ" in
  "$ROOT"/*) REQ=${REQ#"$ROOT"/} ;;
  *) echo "エラー: 要件ファイルが、このスクリプトのあるプロジェクト（${ROOT}）の中にありません。" >&2; exit 1 ;;
esac

# Codex silently ignores .codex/ in a folder that is not trusted, and the loop would only
# find out at its first commit. Opening .git/HEAD for appending changes nothing.
if [ "$AI" = codex ] &&
   ! codex sandbox -- sh -c ': >> "$(git rev-parse --git-path HEAD)"' >/dev/null 2>&1; then
  echo "エラー: Codex のサンドボックスの中でコミットできない状態です。次を確認してください。" >&2
  echo "  - このフォルダで codex を一度起動し、フォルダを信頼したか（信頼するまで .codex/ は無視される）" >&2
  echo "  - git worktree ではなく、元のフォルダで実行しているか" >&2
  exit 1
fi

# 作業ツリーがクリーンでなければ止める（未コミット変更の巻き込み防止）
# The requirement file itself may be uncommitted: the loop commits it on the work branch.
DIRTY=$(git status --porcelain --untracked-files=all -- ':/' ":(exclude,literal)$REQ")
if [ -n "$DIRTY" ]; then
  echo "エラー: 要件ファイル以外に未コミットの変更があります。コミットまたは退避してから実行してください。" >&2
  printf '%s\n' "$DIRTY" >&2
  exit 1
fi

# What a reported success is compared with afterwards.
START=$(git rev-parse HEAD)
START_BRANCH=$(git branch --show-current)
BRANCHES=$(git for-each-ref --format='%(refname) %(objectname)' refs/heads)
REQ_SUM=$(git hash-object -- "$REQ")

# A loop ends on its work branch. Started from there, the next one would pile up on top of it.
ID=$(sed -n 's/^- ID: *\([A-Za-z0-9._-]*\).*/\1/p' "$REQ" | head -n 1)
case "$START_BRANCH" in
  "harness/$ID") ;;
  harness/*)
    if ! git show-ref --verify -q "refs/heads/harness/$ID"; then
      echo "エラー: 別の要件の作業ブランチ（${START_BRANCH}）にいます。このまま始めると、その変更の上に積み上がります。" >&2
      echo "次のどちらかを実行してから、もう一度始めてください。" >&2
      echo "  main から始める:       git switch main" >&2
      echo "  今の変更に積み上げる:  git switch -c harness/${ID:-<要件ID>}" >&2
      exit 1
    fi ;;
esac

mkdir -p .harness-logs
STAMP=$(date +%Y%m%d-%H%M%S)
LOG=".harness-logs/run-${STAMP}.json"
# Where the final report is, for the checks and the messages below.
REPORT="$LOG"
REPORT_AT="result の項目"
if [ "$AI" = codex ]; then
  STAMP="$STAMP-$$"  # these files are read back, so never share them with another run
  LOG=".harness-logs/run-${STAMP}.jsonl"
  REPORT=".harness-logs/run-${STAMP}.txt"
  REPORT_AT="$REPORT"
  HOOK_MARK="$(pwd)/.harness-logs/run-${STAMP}.hook"
fi

# For scripts/dashboard.sh. The hook that records the agents puts HARNESS_RUN into its lines.
export HARNESS_RUN="$STAMP"
record() { # <event> <more JSON fields>
  printf '{"at":%s,"event":"%s","ai":"%s","run":"%s","branch":"harness/%s",%s}\n' \
    "$(date +%s)" "$1" "$AI" "$STAMP" "$ID" "$2" >> .harness-logs/progress.jsonl || :
}
# Not every shell runs the trap when a signal ends it. The process id tells the dashboard then.
record LoopStart "\"pid\":$$,\"host\":\"$(uname -n)\""
trap 'record LoopEnd "\"code\":$?"' EXIT

MAX_TURNS="${MAX_TURNS:-200}"
MAX_BUDGET="${MAX_BUDGET:-10}"

# The loop starts with the same command as in a terminal, so its instructions exist only once.
# This is all that an unattended run has to know on top of them.
NOTE="無人モードで実行している。途中で人間に質問したり、承認を求めたりはできない。
最終報告の最後の行には、手順書の「成功終了」の条件を全て満たしてコミットまで終えた場合だけ
HARNESS_RESULT=success と書き、それ以外は HARNESS_RESULT=failure と書くこと。"

echo "要件: ${REQ}"
echo "ログ: ${LOG}"
echo "進み具合: 別のターミナルで scripts/dashboard.sh を実行すると、画面で見られます。"
if [ "$AI" = codex ]; then
  echo "実行中...（Codex。ターン数と予算の上限はありません）"
else
  echo "実行中...（ターン上限 ${MAX_TURNS}）"
fi

RC=0
if [ "$AI" = codex ]; then
  # No --sandbox here: it would replace the permissions of .codex/config.toml.
  HARNESS_HOOK_MARK="$HOOK_MARK" codex exec --json -o "$REPORT" "\$dev-loop $REQ

$NOTE" < /dev/null > "$LOG" || RC=$?
  if [ ! -e "$HOOK_MARK" ]; then
    echo "警告: Codex の hook が一度も動いていません。codex を起動し、/hooks で内容を確認して承認してください。" >&2
  fi
else
  # Agents start in the background by default, and `claude -p` stops them 10 minutes after the
  # last message. Make it wait for them. A long command can then no longer move to the
  # background either, so it gets more time than the usual 2 minutes.
  export CLAUDE_CODE_DISABLE_BACKGROUND_TASKS=1
  export BASH_DEFAULT_TIMEOUT_MS="${BASH_DEFAULT_TIMEOUT_MS:-600000}"
  set --
  for f in $GUARDED; do set -- "$@" "Edit(./$f)"; done
  # The note goes into the system prompt, where it outlives the compaction of a long session.
  claude -p "/dev-loop $REQ" \
    --append-system-prompt "$NOTE" \
    --permission-mode acceptEdits \
    --permission-prompts none \
    --max-turns "$MAX_TURNS" \
    --max-budget-usd "$MAX_BUDGET" \
    --disallowedTools "$@" \
    --output-format json > "$LOG" || RC=$?

  # Often the reason why a loop got stuck, but only the log knows.
  DENIED=$(python3 -I -c '
import json, sys
sys.stdout.reconfigure(encoding="utf-8")
count = {}
for d in json.load(open(sys.argv[1], encoding="utf-8")).get("permission_denials") or []:
    given = d.get("tool_input") or {}
    what = str(given.get("command") or given.get("file_path") or given.get("url") or "").replace(sys.argv[2] + "/", "")
    line = d.get("tool_name", "") + ": " + what.split("\n")[0][:100]
    count[line] = count.get(line, 0) + 1
for line, n in list(count.items())[:20]:
    print(line + (f" (x{n})" if n > 1 else ""))
if len(count) > 20:
    print(f"... (+{len(count) - 20})")
' "$LOG" "$ROOT" 2>/dev/null || true)
  if [ -n "$DENIED" ]; then
    echo "拒否された操作（開発に必要なコマンドがあれば、.claude/settings.json の allow に追加してください）:"
    printf '%s\n' "$DENIED" | sed 's/^/  /'
  fi
fi

# The reason for a failure is only in the JSON log, so print it here.
if [ "$RC" -ne 0 ] || { [ "$AI" = claude ] && grep -q '"is_error":true' "$LOG"; }; then
  REASON=$(python3 -I -c '
import json, sys
sys.stdout.reconfigure(encoding="utf-8")
if sys.argv[1].endswith(".jsonl"):  # Codex: one event per line, the last error is the reason
    events = [json.loads(x) for x in open(sys.argv[1], encoding="utf-8") if x.strip()]
    errors = [e.get("message") or (e.get("error") or {}).get("message") for e in events if e.get("type") in ("error", "turn.failed")]
    print(errors[-1] if errors else "")
    sys.exit()
d = json.load(open(sys.argv[1], encoding="utf-8"))
kind = d.get("subtype") or ""
text = d.get("result") or "; ".join(map(str, d.get("errors") or []))
print(": ".join(x for x in ("" if kind == "success" else kind, text) if x))
' "$LOG" 2>/dev/null || true)
  # No python3, or the log is not JSON: show the start of the raw log instead.
  if [ -z "$REASON" ]; then REASON=$(head -c 500 "$LOG"); fi
  echo "エラー: 開発ループを最後まで実行できませんでした（終了コード ${RC}）。" >&2
  echo "理由: ${REASON:-ログに記録がありません。上に表示されたメッセージを確認してください}" >&2
  echo "ログ: ${LOG}" >&2
  echo "途中までの変更が残っている場合があります。git status と git branch で確認してください。" >&2
  if [ "$RC" -eq 0 ]; then RC=1; fi
  exit "$RC"
fi

# The log of Claude Code may also hold the texts of earlier turns (earlier_results), and after
# the final report at that. They must not be taken for it.
final_report() {
  if [ "$AI" = codex ]; then cat "$REPORT"; return; fi
  python3 -I -c '
import json, sys
sys.stdout.reconfigure(encoding="utf-8")
print(json.load(open(sys.argv[1], encoding="utf-8")).get("result") or "")
' "$LOG" || sed 's/"earlier_results":\[.*//' "$LOG"  # no python3
}

# A normal exit only means that the session ended: the loop itself may have given up.
RESULT=$(final_report 2>/dev/null | grep -oE 'HARNESS_RESULT=(success|failure)' | tail -n 1 || true)
case "$RESULT" in
  HARNESS_RESULT=success) ;;
  HARNESS_RESULT=failure)
    echo "エラー: 開発ループは、要件を満たせないまま終わりました。" >&2
    echo "ログ: ${LOG}（最終報告は ${REPORT_AT}）" >&2
    echo "途中までの変更が残っている場合があります。git status と git branch で確認してください。" >&2
    exit 2 ;;
  *)
    echo "エラー: 開発ループが成功したかどうかを判定できませんでした（最終報告に結果の行がありません）。" >&2
    echo "ログ: ${LOG}（最終報告は ${REPORT_AT}）" >&2
    exit 3 ;;
esac

# --- 「成功」という報告を、実際の状態と照らし合わせる --------------------------
mismatch() { # <what is wrong> [details]
  echo "エラー: 成功と報告されましたが、$1" >&2
  if [ -n "${2:-}" ]; then printf '%s\n' "$2" | sed 's/^/  /' >&2; fi
  echo "ログ: ${LOG}（最終報告は ${REPORT_AT}）" >&2
  echo "git status と git log で、実際の状態を確認してください。" >&2
  exit 4
}

BRANCH=$(git branch --show-current)
case "$BRANCH" in
  harness/*) ;;
  *) mismatch "作業ブランチ（harness/<要件ID>）にいません: ${BRANCH:-ブランチなし}" ;;
esac
if [ -n "$START_BRANCH" ] && [ "$START_BRANCH" != "$BRANCH" ] &&
   [ "$(git rev-parse -q --verify "refs/heads/$START_BRANCH")" != "$START" ]; then
  mismatch "${START_BRANCH} に直接コミットされています。"
fi
LEFT=$(git status --porcelain --untracked-files=all -- ':/' ':(exclude).harness-logs')
if [ -n "$LEFT" ]; then mismatch "コミットされていない変更が残っています。" "$LEFT"; fi
# The work branch may be older than this run: then only what came on top of it counts.
BASE=$(printf '%s\n' "$BRANCHES" | awk -v b="refs/heads/$BRANCH" '$1 == b { print $2 }')
BASE="${BASE:-$START}"
if git diff --quiet "$BASE" HEAD -- ':/' ":(exclude,literal)$REQ"; then
  mismatch "コミットされた変更がありません（要件ファイルを除く）。"
fi

# Neither the agents nor a formatter that they ran may have moved the yardstick.
if [ "$(git hash-object -- "$REQ" 2>/dev/null)" != "$REQ_SUM" ]; then
  mismatch "要件ファイルが書き換わっています（フォーマットの対象なら、外してください）: ${REQ}"
fi
# shellcheck disable=SC2086  # one word per path
CHANGED=$(git diff --name-only "$BASE" HEAD -- $GUARDED ":(exclude,literal)$REQ")
if [ -n "$CHANGED" ]; then
  mismatch "合否の基準か権限のファイルが書き換わっています（フォーマットの対象なら、外してください）。" "$CHANGED"
fi

# Only Claude Code counts the agents, and only recent versions do.
AGENTS=$(grep -o '"by_type":{[^}]*}' "$LOG" || true)
if [ "$AI" = claude ] && [ -n "$AGENTS" ]; then
  for f in implementer tester reviewer requirements-verifier; do
    case "$AGENTS" in *"\"$f\":"*) ;; *) mismatch "担当が一度も動いていません: $f" ;; esac
  done
fi

echo "確認中...（ビルド・テスト・lint・型検査を、このスクリプトからもう一度実行します）"
CHECK_LOG=".harness-logs/check-${STAMP}.log"
CHECK_OPTION=""
if [ "$AI" = codex ]; then CHECK_OPTION="--codex"; fi
if ! sh scripts/harness-check.sh ${CHECK_OPTION:+"$CHECK_OPTION"} > "$CHECK_LOG" 2>&1; then
  mismatch "通らないコマンドがあります。詳細: ${CHECK_LOG}" "$(grep '^NG' "$CHECK_LOG" || tail -n 3 "$CHECK_LOG")"
fi

echo "完了。結果: ${REPORT}"
# These do not stop the loop, so they must not go unnoticed either.
MANUAL=$(awk '/^- \[.\] / { c = $0 } /^ *- 検証(:|：) *手動/ { print c; print }' "$REQ")
if [ -n "$MANUAL" ]; then
  echo "人間が確かめる条件が残っています（要件に「手動:」と書いたもの）:"
  printf '%s\n' "$MANUAL" | sed 's/^/  /'
fi
echo "確認: git log --oneline $(git rev-parse --short "$BASE")..HEAD / git diff --stat $(git rev-parse --short "$BASE") HEAD"
echo "プッシュは人間が diff を確認してから行ってください。"
