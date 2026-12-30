#!/bin/sh
# 開発ループをヘッドレス（無人）で実行する。
# 使い方: scripts/run-loop.sh requirements/<要件ファイル>.md
#
# 前提:
# - Claude Code CLI (claude) がインストール・ログイン済みであること
# - このフォルダで一度 claude を対話モードで起動し、フォルダを信頼済みであること
#   （信頼していないと .claude/settings.json の allow が全て無視される）
# - .claude/settings.json の allow に必要なビルド/テストコマンドが入っていること
#   （allow に無いコマンドは無人実行では拒否され、ループが止まる）
#
# 環境変数:
# - MAX_TURNS   : ターン数上限（既定 200）
# - MAX_BUDGET  : 予算上限 USD（既定 10。空にしても 10 のまま。増やすときは金額を指定する）
set -eu

REQ="${1:-}"
if [ -z "$REQ" ] || [ ! -f "$REQ" ]; then
  echo "使い方: $0 requirements/<要件ファイル>.md" >&2
  exit 1
fi

if ! command -v claude >/dev/null 2>&1; then
  echo "エラー: claude コマンドが見つかりません。Claude Code をインストールしてください。" >&2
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

mkdir -p .harness-logs
STAMP=$(date +%Y%m%d-%H%M%S)
LOG=".harness-logs/run-${STAMP}.json"

MAX_TURNS="${MAX_TURNS:-200}"
MAX_BUDGET="${MAX_BUDGET:-10}"

PROMPT="要件ファイル ${REQ} について、docs/harness-loop.md の手順に従って開発ループを実行してください。
実装は implementer、テストは tester、レビューは reviewer、要件照合は requirements-verifier
サブエージェントに委譲すること。最大5反復、同じ失敗が3回続いたら停止して報告すること。
成功したらローカルコミットまで行い、git push は絶対にしないこと。
最後に CLAUDE.md の報告フォーマットで最終報告を出すこと。
最終報告の最後の行には、手順書の「成功終了」の条件を全て満たしてコミットまで終えた場合だけ
HARNESS_RESULT=success と書き、それ以外は HARNESS_RESULT=failure と書くこと。"

echo "要件: ${REQ}"
echo "ログ: ${LOG}"
echo "実行中...（ターン上限 ${MAX_TURNS}）"

RC=0
if [ -n "$MAX_BUDGET" ]; then
  claude -p "$PROMPT" \
    --permission-mode acceptEdits \
    --max-turns "$MAX_TURNS" \
    --max-budget-usd "$MAX_BUDGET" \
    --output-format json > "$LOG" || RC=$?
else
  claude -p "$PROMPT" \
    --permission-mode acceptEdits \
    --max-turns "$MAX_TURNS" \
    --output-format json > "$LOG" || RC=$?
fi

# The reason for a failure is only in the JSON log, so print it here.
if [ "$RC" -ne 0 ] || grep -q '"is_error":true' "$LOG"; then
  REASON=$(python3 -I -c '
import json, sys
sys.stdout.reconfigure(encoding="utf-8")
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

# A normal exit only means that the session ended: the loop itself may have given up.
RESULT=$(grep -oE 'HARNESS_RESULT=(success|failure)' "$LOG" | tail -n 1 || true)
case "$RESULT" in
  HARNESS_RESULT=success) ;;
  HARNESS_RESULT=failure)
    echo "エラー: 開発ループは、要件を満たせないまま終わりました。" >&2
    echo "ログ: ${LOG}（最終報告は result の項目）" >&2
    echo "途中までの変更が残っている場合があります。git status と git branch で確認してください。" >&2
    exit 2 ;;
  *)
    echo "エラー: 開発ループが成功したかどうかを判定できませんでした（最終報告に結果の行がありません）。" >&2
    echo "ログ: ${LOG}（最終報告は result の項目）" >&2
    exit 3 ;;
esac

echo "完了。結果: ${LOG}"
echo "確認: git log --oneline -5 / git diff HEAD~1 --stat"
echo "プッシュは人間が diff を確認してから行ってください。"
