#!/bin/bash
# Run scripts/run-loop.sh with a stub claude: $FIXTURE is its output, $CODE its exit status.
# Started by tests/run.sh.
SRC=$(cd "$(dirname "$0")/.." && pwd -P); T=$WORK/loop; mkdir -p "$T/bin" "$T/nopy"; cd "$T" || exit 1
"$SRC/create-new.sh" app --type rust --dir "$T" > /dev/null || exit 1
printf '#!/bin/sh\necho "$@" > "$ARGS"\ncat "$FIXTURE"\nexit $CODE\n' > bin/claude; chmod +x bin/claude; export ARGS=$T/args
r() { printf '{"type":"result","subtype":"%s","is_error":%s,"result":"%s"}\n' "$1" "$2" "$3"; }
r success true 'Failed to authenticate' > auth.json
r error_max_turns true '' > turns.json
r success false '全て達成\nHARNESS_RESULT=success' > ok.json
r success false '5回で打ち切り\nHARNESS_RESULT=failure' > gave-up.json
r success false 'HARNESS_RESULT=success とは書けない\nHARNESS_RESULT=failure' > both.json
r success false '結果の行がない報告' > unclear.json
r success false 'log said \"is_error\":true here\nHARNESS_RESULT=success' > mention.json
: > empty.json; echo 'not json: crashed' > text.json
for b in sh cat grep head tail date mkdir git sed; do ln -s "$(command -v $b)" nopy/$b; done; ln -s "$T/bin/claude" nopy/claude
cd app || exit 1; REQ=$(ls requirements/*-setup.md); pass=0; fail=0
t() { # label, fixture, exit of claude, expected exit, expected text, [PATH]
  out=$(FIXTURE=$T/$2 CODE=$3 PATH="${6:-$T/bin:$PATH}" /bin/sh scripts/run-loop.sh "$REQ" 2>&1); rc=$?
  if [ $rc -eq "$4" ] && grep -qF -- "$5" <<<"$out"; then pass=$((pass+1)); else fail=$((fail+1)); echo "NG: $1 (exit $rc)"; echo "$out"; fi; }
t "login failure"               auth.json    1 1 "理由: Failed to authenticate"
t "turn limit"                  turns.json   1 1 "理由: error_max_turns"
t "is_error but exit 0"         turns.json   0 1 "理由: error_max_turns"
t "exit code is kept"           text.json    7 7 "理由: not json: crashed"
t "empty log"                   empty.json   1 1 "ログに記録がありません"
t "no python3"                  auth.json    1 1 "Failed to authenticate" "$T/nopy"
t "success"                     ok.json      0 0 "完了。結果:"
t "text mentioning is_error"    mention.json 0 0 "完了。結果:"
t "the loop gave up"            gave-up.json 0 2 "要件を満たせないまま"
t "the last line counts"        both.json    0 2 "要件を満たせないまま"
t "no result line"              unclear.json 0 3 "判定できませんでした"
export MAX_BUDGET=; t "no budget" auth.json  1 1 "理由: Failed to authenticate"
# An empty MAX_BUDGET means the default, not "no limit".
grep -q -- '--max-budget-usd 10 ' "$T/args" || { fail=$((fail+1)); echo "NG: default budget not used"; }
echo "[run-loop] passed=$pass failed=$fail"; [ "$fail" -eq 0 ]
