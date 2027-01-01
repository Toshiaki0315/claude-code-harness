#!/bin/bash
# Build the zip, then run every check in parallel. Nothing outside a temp folder and dist/ is
# written (except uv's own download cache), and no AI is ever called: Claude Code itself runs, but
# against a stand-in for the model. Usage: tests/run.sh
cd "$(dirname "$0")/.." || exit 1
WORK=$(cd "$(mktemp -d)" && pwd -P); export WORK
trap 'chmod -R u+rwX "$WORK"; rm -rf "$WORK"' EXIT
# Personal git settings (signing, hooks, templates) must not influence the result. Nor may git tidy up
# in the background after a commit: its lock file comes and goes while a test copies the folder.
printf '[user]\n\tname = Test\n\temail = test@example.com\n[maintenance]\n\tauto = false\n' > "$WORK/gitconfig"
export GIT_CONFIG_GLOBAL=$WORK/gitconfig GIT_CONFIG_SYSTEM=/dev/null
# Inside Claude Code, "env" in .claude/settings.json keeps git from sending anything. The tests need
# a starting point without that, as in a terminal: they send only to repositories in $WORK, and
# check that the harness sets the block again by itself.
unset GIT_CONFIG_COUNT
./make-zip.sh || exit 1

mkdir "$WORK/log"; pids=()
start() { local name=$1; shift; "$@" > "$WORK/log/$name" 2>&1 & pids+=($!); }
for s in A-rust A-typescript A-python A-tauri A-godot A-generic B C D E F G H I J K L; do start "zip-$s" bash tests/check_zip.sh "$s"; done
start questions python3 -I tests/test_questions.py
start hook python3 -I tests/test_hook.py
start dashboard python3 -I tests/test_dashboard.py
start codex python3 -I tests/test_codex.py
start claude python3 -I tests/test_claude.py
start run-loop bash tests/test_run_loop.sh
start backlog bash tests/test_backlog.sh
if command -v node >/dev/null; then start gui node tests/test_gui.js; else start gui echo "skipped: no node (gui)"; fi
rc=0; for p in "${pids[@]}"; do wait "$p" || rc=1; done

grep -hE '^NG|^skipped|line [0-9]+:|Traceback|Error:' "$WORK"/log/*
for f in "$WORK"/log/*; do tail -n 1 "$f"; done
# The workflow installs every tool, so nothing may be left out there without a word.
if [ -n "${GITHUB_ACTIONS:-}" ] && grep -qh '^skipped: no ' "$WORK"/log/*; then echo "NG: 必要なコマンドが無く、省略された確認があります"; rc=1; fi
if [ $rc -eq 0 ]; then echo "全て合格"; else echo "失敗あり"; fi
exit $rc
