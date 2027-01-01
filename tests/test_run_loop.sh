#!/bin/bash
# Run scripts/run-loop.sh with a stub claude: $FIXTURE is its output, $CODE its exit status,
# and $DO what it does to the project before that. Started by tests/run.sh.
SRC=$(cd "$(dirname "$0")/.." && pwd -P); T=$WORK/loop; mkdir -p "$T/bin" "$T/nopy"; cd "$T" || exit 1
"$SRC/create-new.sh" app --type rust --dir "$T" > /dev/null || exit 1
cat > bin/claude <<'STUB'
#!/bin/sh
{ echo "$@"; env | grep -E '^(CLAUDE_CODE_DISABLE_BACKGROUND_TASKS|BASH_DEFAULT_TIMEOUT_MS)='; } > "$ARGS"
eval "$DO"
cat "$FIXTURE"
exit $CODE
STUB
# The commands of CLAUDE.md: $BROKEN names the one that fails, $PUSH an address to push to.
cat > bin/cargo <<'STUB'
#!/bin/sh
if [ -n "$PUSH" ] && ! git push -q "$PUSH" HEAD:refs/heads/x; then exit 1; fi
[ "$1" != "$BROKEN" ]
STUB
chmod +x bin/claude bin/cargo; export ARGS=$T/args BROKEN="" PUSH="" DO=""
r() { printf '{"type":"result","subtype":"%s","is_error":%s,"result":"%s"%s}\n' "$1" "$2" "$3" "$4"; }
r success true 'Failed to authenticate' > auth.json
r error_max_turns true '' > turns.json
r success false '全て達成\nHARNESS_RESULT=success' > ok.json
r success false '5回で打ち切り\nHARNESS_RESULT=failure' > gave-up.json
r success false 'HARNESS_RESULT=success とは書けない\nHARNESS_RESULT=failure' > both.json
r success false '結果の行がない報告' > unclear.json
r success false 'log said \"is_error\":true here\nHARNESS_RESULT=success' > mention.json
# Texts of earlier turns come after the final report in the log.
r success false '全て達成\nHARNESS_RESULT=success' ',"earlier_results":["完了を待つ\nHARNESS_RESULT=failure"]' > waited.json
r success false 'テストが落ちた\nHARNESS_RESULT=failure' ',"earlier_results":["全て達成\nHARNESS_RESULT=success"]' > too-early.json
D='{"tool_name":"Bash","tool_input":{"command":"%s"}}'; denied=$(printf "$D,$D,$D" 'npm install x\nmore' 'git push' 'git push')
r success false 'HARNESS_RESULT=failure' ",\"permission_denials\":[$denied,{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$T/app/CLAUDE.md\"}}]" > denied.json
agents() { r success false 'HARNESS_RESULT=success' ",\"subagent_stats\":{\"by_type\":{$1}}"; }
agents '"implementer":2,"tester":2,"reviewer":1,"requirements-verifier":1' > agents.json
agents '"implementer":1,"tester":1,"requirements-verifier":1' > no-reviewer.json
: > empty.json; echo 'not json: crashed' > text.json
for b in sh cat grep head tail date mkdir git sed awk dirname basename env; do ln -s "$(command -v $b)" nopy/$b; done
ln -s "$T/bin/claude" nopy/claude; ln -s "$T/bin/cargo" nopy/cargo
cd app || exit 1; REQ=$(ls requirements/*-setup.md); pass=0; fail=0
bad() { fail=$((fail+1)); echo "NG: $1"; }
# What a loop leaves behind when it really has succeeded.
DONE='git switch -qc harness/x && echo 1 > src/lib.rs && git add -A && git commit -qm x'
reset() { git reset -q --hard; git clean -qfd; git switch -q main; git reset -q --hard base; git branch -D harness/x > /dev/null 2>&1; }
git tag base
t() { # label, fixture, exit of claude, expected exit, expected text, [PATH]
  out=$(FIXTURE=$T/$2 CODE=$3 PATH="${6:-$T/bin:$PATH}" /bin/sh scripts/run-loop.sh "$REQ" 2>&1); rc=$?
  if [ $rc -eq "$4" ] && grep -qF -- "$5" <<<"$out"; then pass=$((pass+1)); else bad "$1 (exit $rc)"; echo "$out"; fi; reset; }
t "login failure"               auth.json    1 1 "理由: Failed to authenticate"
t "turn limit"                  turns.json   1 1 "理由: error_max_turns"
t "is_error but exit 0"         turns.json   0 1 "理由: error_max_turns"
t "exit code is kept"           text.json    7 7 "理由: not json: crashed"
t "empty log"                   empty.json   1 1 "ログに記録がありません"
t "no python3"                  auth.json    1 1 "Failed to authenticate" "$T/nopy"
t "the loop gave up"            gave-up.json 0 2 "要件を満たせないまま"
t "the last line counts"        both.json    0 2 "要件を満たせないまま"
t "no result line"              unclear.json 0 3 "判定できませんでした"
t "what was refused"            denied.json  0 2 "  Bash: git push (x2)"
# For the dashboard: the last run has left its start and its end, with the exit code.
recorded() { [ "$(tail -n 2 .harness-logs/progress.jsonl | python3 -I -c 'import json, sys; a, b = map(json.loads, sys.stdin); print(a["event"], b["event"], a["branch"] == b["branch"] == "harness/" + sys.argv[1], a["run"] == b["run"] != "", b["code"])' "$ID" 2>&1)" = "LoopStart LoopEnd True True $1" ]; }
ID=$(sed -n 's/^- ID: //p' "$REQ"); recorded 2 || bad "start and end are not recorded for the dashboard: $(tail -n 2 .harness-logs/progress.jsonl)"
if ! grep -qx '  Edit: CLAUDE.md' <<<"$out" || ! grep -qx '  Bash: npm install x' <<<"$out"; then bad "refused operations: $out"; fi
DO=$DONE
t "success"                     ok.json      0 0 "完了。結果:"
if grep -q "拒否された" <<<"$out"; then bad "lists refused operations where there are none"; fi
t "success without python3"     ok.json      0 0 "完了。結果:" "$T/nopy"
t "text mentioning is_error"    mention.json 0 0 "完了。結果:"
t "all agents ran"              agents.json  0 0 "完了。結果:"
if grep -q "人間が確かめる" <<<"$out"; then bad "lists conditions for a person where there are none"; fi
SETUP=$REQ; REQ=requirements/m.md  # conditions for a person do not stop the loop, but are listed
printf -- '- ID: m\n\n- [ ] 速い\n      - 検証: `cargo test`\n- [ ] 読める\n      - 検証： 手動: 起動して見る\n' > "$REQ"
t "a condition for a person"    ok.json      0 0 "- 検証： 手動: 起動して見る"
if ! grep -qF -- '- [ ] 読める' <<<"$out" || grep -q 速い <<<"$out"; then bad "the wrong conditions are listed: $out"; fi
REQ=$SETUP
for p in "$T/bin:$PATH" "$T/nopy"; do
  t "an earlier turn said failure" waited.json    0 0 "完了。結果:" "$p"
  t "an earlier turn said success" too-early.json 0 2 "要件を満たせないまま" "$p"
done

# The agents are waited for, long commands get time, and the yardstick is out of reach.
for x in "-p /dev-loop $REQ --append-system-prompt " 'HARNESS_RESULT=success と書き' '--permission-prompts none' CLAUDE_CODE_DISABLE_BACKGROUND_TASKS=1 BASH_DEFAULT_TIMEOUT_MS=600000 '--disallowedTools Edit(./requirements) Edit(./CLAUDE.md) ' 'Edit(./scripts/harness-check.sh) --output-format json'; do
  grep -qF -- "$x" "$T/args" || bad "claude did not get: $x"; done

# A success that is reported but not real.
m() { DO=$2; t "$1" "${4:-ok.json}" 0 4 "$3"; }
m "nothing was done"            ':'                                              "作業ブランチ（harness/<要件ID>）にいません: main"
m "committed on main"           'echo 1 > src/a; git add -A; git commit -qm x'   "作業ブランチ（harness/<要件ID>）にいません: main"
m "main moved as well"          "echo 1 > src/a; git add -A; git commit -qm x; $DONE" "main に直接コミットされています"
m "left uncommitted"            "$DONE; echo 2 > src/new.rs"                     "?? src/new.rs"
m "only a branch"               'git switch -qc harness/x'                       "コミットされた変更がありません"
m "requirement rewritten"       "$DONE; echo >> $REQ; git commit -qam y"         "要件ファイルが書き換わっています"
m "rules rewritten"             "$DONE; echo >> CLAUDE.md; git commit -qam y"    "  CLAUDE.md"
m "permissions rewritten"       "$DONE; echo >> .codex/config.toml; git commit -qam y" "  .codex/config.toml"
m "the next start rewritten"    "$DONE; echo >> scripts/dashboard.sh; git commit -qam y" "  scripts/dashboard.sh"
m "no review took place"        "$DONE" "担当が一度も動いていません: reviewer" no-reviewer.json
BROKEN="test"; m "tests fail"     "$DONE" "NG: cargo test --locked（終了コード 1）"; BROKEN=""
# Every command of a cell is run again, also behind a label. In parentheses it is a note, and other columns and tables say other things.
sed -i.bak 's/^| テスト .*/| テスト | 単体: `cargo test`、画面: `cargo e2e`（直すときは `cargo fix`） | 手で試すなら `cargo dev` |/' CLAUDE.md
printf '\n| 種類 | 場所 |\n|---|---|\n| テスト | 単体は `tests/unit/` に置く |\n' >> CLAUDE.md
k() { # the command that fails, expected exit, expected lines
  out=$(PATH="$T/bin:$PATH" BROKEN=$1 scripts/harness-check.sh 2>&1); rc=$?
  if [ $rc -eq "$2" ] && [ "$(grep -v -e '^==' -e locked <<<"$out")" = "$3" ]; then pass=$((pass+1)); else bad "commands in one cell, failing: $1 (exit $rc)"; echo "$out"; fi; }
k nothing 0 $'OK: cargo test\nOK: cargo e2e\n省略（かっこの中）: cargo fix'
k e2e     1 $'OK: cargo test\nNG: cargo e2e（終了コード 1）\n省略（かっこの中）: cargo fix'
k "test"  1 $'NG: cargo test（終了コード 1）\nOK: cargo e2e\n省略（かっこの中）: cargo fix'; reset
# A branch from an earlier run: its old commits are not what this run has done.
git switch -qc harness/x; echo 1 > src/old.rs; git add -A; git commit -qm old; git switch -q main
m "nothing new on an old branch" 'git switch -q harness/x' "コミットされた変更がありません"

# A loop ends on its work branch: the next requirement must not pile up on top of it.
ID=$(sed -n 's/^- ID: //p' "$REQ"); old() { git switch -qc harness/old; echo 1 > src/old.rs; git add -A; git commit -qm old; }
DO=$DONE; old; rm -f "$T/args"; t "on the branch of another requirement" ok.json 0 1 "--stack を付けて、もう一度始める"
if [ -e "$T/args" ]; then bad "started on the branch of another requirement"; fi
git branch "harness/$ID"; git switch -q harness/old
DO="git switch -q harness/$ID; echo 1 > src/new.rs; git add -A; git commit -qm new"
t "its own branch exists already" ok.json 0 0 "完了。結果:"
git switch -q "harness/$ID"; t "on its own branch" ok.json 0 4 "コミットされた変更がありません"  # the commit is there since the last run
git branch -qD harness/old "harness/$ID"

# Started somewhere else: the settings of the project would not apply there.
s() { # label, folder to start in, script, requirement, expected exit, expected text
  out=$(cd "$2" && FIXTURE=$T/ok.json CODE=0 PATH="$T/bin:$PATH" CDPATH=$T "$3" "$4" 2>&1); rc=$?
  if [ $rc -eq "$5" ] && [ ! -e "$2/.harness-logs" ] && grep -qF -- "$6" <<<"$out"; then pass=$((pass+1)); else bad "$1 (exit $rc)"; echo "$out"; fi; }
DO=$DONE
s "started in a subfolder" src ../scripts/run-loop.sh "../$REQ" 0 "要件: $REQ"; reset
s "requirement of another project" "$T" app/scripts/run-loop.sh "$SRC/requirements/example.md" 1 "の中にありません"
# The harness may also be in a subfolder of a larger repository.
mkdir -p "$T/mono/docs" "$T/mono/scripts"; cp -R "$T/app" "$T/mono/web"; rm -rf "$T/mono/web/.git"; echo x > "$T/mono/docs/a"
git -C "$T/mono" init -qb main; git -C "$T/mono" add -A; git -C "$T/mono" commit -qm x
s "harness in a subfolder" "$T/mono" web/scripts/run-loop.sh "web/$REQ" 0 "要件: $REQ"
DO="$DONE; echo >> CLAUDE.md; git commit -qam y"; git -C "$T/mono" switch -q main; git -C "$T/mono" branch -qD harness/x
s "harness in a subfolder, rules rewritten" "$T/mono" web/scripts/run-loop.sh "web/$REQ" 4 "  web/CLAUDE.md"

# Code under test cannot push from the checks, although it could from a terminal.
git init -q --bare "$T/remote.git"; git config "url.file://$T/remote.git.insteadOf" https://push.test/r.git
PUSH=https://push.test/r.git "$T/bin/cargo" test || bad "the push of this test does not work"
export PUSH=https://push.test/r.git; m "a test that pushes" "$DONE" "NG: cargo test"; export PUSH=""
if [ "$(git --git-dir "$T/remote.git" rev-parse x)" != "$(git rev-parse base)" ]; then bad "pushed from harness-check.sh"; fi

DO=:; export MAX_BUDGET=; t "no budget" auth.json  1 1 "理由: Failed to authenticate"
# An empty MAX_BUDGET means the default, not "no limit".
grep -q -- '--max-budget-usd 10 ' "$T/args" || bad "default budget not used"

# --codex, with a stub codex: $SANDBOX is its answer to the check before the run, $HOOKED
# tells whether the hook ran, and the final report goes to the file named after -o.
# $POLICY is what the rules say about a command; $T/sandboxed lists what ran in the sandbox.
cat > "$T/bin/codex" <<'STUB'
#!/bin/sh
if [ "$1" = execpolicy ]; then echo "$POLICY"; exit; fi
if [ "$1" = sandbox ]; then
  if [ "$SANDBOX" != 0 ]; then exit "$SANDBOX"; fi
  shift 2; echo "$@" >> "$SANDBOXED"; exec "$@"
fi
echo "$@" > "$ARGS"
eval "$DO"
if [ "$HOOKED" = 1 ]; then : > "$HARNESS_HOOK_MARK"; fi
while [ $# -gt 0 ]; do if [ "$1" = -o ] && [ -f "$FIXTURE.txt" ]; then cat "$FIXTURE.txt" > "$2"; fi; shift; done
cat "$FIXTURE"; exit $CODE
STUB
chmod +x "$T/bin/codex"; export SANDBOX=0 HOOKED=1 POLICY='{"matchedRules":[]}' SANDBOXED=$T/sandboxed
c() { # like t, with --codex
  : > "$SANDBOXED"
  out=$(FIXTURE=$T/$2 CODE=$3 PATH="${6:-$T/bin:$PATH}" /bin/sh scripts/run-loop.sh --codex "$REQ" 2>&1); rc=$?
  if [ $rc -eq "$4" ] && grep -qF -- "$5" <<<"$out"; then pass=$((pass+1)); else bad "codex $1 (exit $rc)"; echo "$out"; fi; reset; }
for f in ok gave-up unclear; do printf '%s\n' '{"type":"turn.started"}' '{"type":"item.completed","item":{"type":"agent_message","text":"HARNESS_RESULT=success"}}' > "$T/c-$f"; done
echo HARNESS_RESULT=success > "$T/c-ok.txt"; printf '打ち切り\nHARNESS_RESULT=failure\n' > "$T/c-gave-up.txt"
printf '%s\n' '{"type":"turn.started"}' '{"type":"error","message":"retrying"}' '{"type":"turn.failed","error":{"message":"usage limit reached"}}' > "$T/c-limit"
DO=$DONE
c "success"           c-ok      0 0 "完了。結果: .harness-logs/run-"
if grep -q '警告' <<<"$out"; then bad "codex: warns although the hook ran"; fi
if grep -qE -- '--sandbox|--dangerously|--max' "$T/args"; then bad "codex options: $(cat "$T/args")"; fi
if ! grep -qF -- " \$dev-loop $REQ" "$T/args" || ! grep -q 'HARNESS_RESULT=success と書き' "$T/args"; then bad "codex prompt: $(cat "$T/args")"; fi
grep -qx 'sh -c cargo test --locked' "$T/sandboxed" || bad "codex: the tests ran outside the sandbox"
POLICY='{"matchedRules":[{}],"decision":"allow"}'
c "allowed outside"   c-ok      0 0 "完了。結果: .harness-logs/run-"
if grep -q cargo "$T/sandboxed"; then bad "codex: an allowed command ran in the sandbox"; fi
POLICY='{"matchedRules":[]}'
DO=:;     c "nothing was done" c-ok 0 4 "作業ブランチ（harness/<要件ID>）にいません"
BROKEN="test"; DO=$DONE; c "tests fail" c-ok 0 4 "NG: cargo test --locked（終了コード 1）"; BROKEN=""
c "gave up"           c-gave-up 0 2 "要件を満たせないまま"
c "no report"         c-unclear 0 3 "判定できませんでした"
c "usage limit"       c-limit   1 1 "理由: usage limit reached"
ID=$(sed -n 's/^- ID: //p' "$REQ"); recorded 1 || bad "codex: start and end are not recorded: $(tail -n 2 .harness-logs/progress.jsonl)"
HOOKED=0;  c "hook not approved" c-ok 0 0 "hook が一度も動いていません"
SANDBOX=1; c "not trusted"       c-ok 0 1 "フォルダを信頼したか"
mkdir "$T/nocodex"; ln -s "$T/bin/claude" "$T/nocodex/claude"
c "not installed"     c-ok      0 1 "codex コマンドが見つかりません" "$T/nocodex:/usr/bin:/bin"
echo "[run-loop] passed=$pass failed=$fail"; [ "$fail" -eq 0 ]
