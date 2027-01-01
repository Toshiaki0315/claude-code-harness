#!/bin/bash
# Run scripts/run-loop.sh without naming a requirement: it takes the first one of the backlog, and
# with --all or --count the following ones as well, each on top of the one before or (--no-stack)
# each from main. A stub claude does the work of the loop. Every scene has its own copy of the
# project, and all of them run side by side. Started by tests/run.sh.
SRC=$(cd "$(dirname "$0")/.." && pwd -P); T=$WORK/backlog; mkdir -p "$T/bin" "$T/nopy"; cd "$T" || exit 1
"$SRC/create-new.sh" base --type rust --dir "$T" > /dev/null || exit 1
cat > bin/claude <<'STUB'
#!/bin/sh
req=${2#/dev-loop }; id=$(sed -n 's/^- ID: //p' "$req" | tr -d '\r'); echo "$id" >> .harness-logs/asked
if [ "$(grep -c . .harness-logs/asked)" -gt 6 ]; then exit 9; fi  # it would never end
if [ "$id" = "$DOWN" ]; then echo '{"type":"result","subtype":"success","is_error":true,"result":"usage limit reached"}'; exit 1; fi
if git show-ref -q "refs/heads/harness/$id"; then git switch -q "harness/$id"; else git switch -q -c "harness/$id"; fi
if [ -z "$FORGET" ]; then git add "$req" 2> /dev/null; git diff --cached --quiet || git commit -qm "$id: 要件"; fi
echo "$$" > "src/$id.rs"; if [ -n "$SWEEP" ]; then git add -A; else git add -A -- . ':!requirements'; fi; git commit -qm "$id: 反復1"
sleep 1; eval "$DURING"  # the names of the logs have no finer clock than that
word=success; if [ "$id" = "$FAILS" ]; then word=failure; fi
printf '{"type":"result","subtype":"success","is_error":false,"result":"x\\nHARNESS_RESULT=%s"}\n' "$word"
STUB
cat > bin/codex <<'STUB'
#!/bin/sh
case "$1" in execpolicy) echo '{"matchedRules":[]}'; exit ;; sandbox) shift 2; exec "$@" ;; esac
while [ "$1" != -o ]; do shift; done; req=${3#\$dev-loop }; req=${req%%"
"*}; : > "$HARNESS_HOOK_MARK"; claude -p "/dev-loop $req" > /dev/null; echo HARNESS_RESULT=success > "$2"; echo '{"type":"turn.completed"}'
STUB
printf '#!/bin/sh\n' > bin/cargo; chmod +x bin/*
for b in sh cat grep head tail date mkdir git sed awk dirname basename env uname tr rm sleep; do ln -s "$(command -v $b)" nopy/$b; done; ln -s "$T"/bin/* nopy/
export T PATH="$T/bin:$PATH" DOWN="" FAILS="" FORGET="" SWEEP="" DURING=""

# The backlog: a, b, c, and d without a rank. The names of the files say nothing about the order.
req() { printf -- '# 要件: %s\n\n- ID: %s\n- 状態: 未着手\n- 優先順位: %s\n- 見積: S\n\n## 受け入れ条件\n\n- [ ] 条件\n  - 検証: テスト\n' "$1" "$1" "$2" > "base/requirements/$3-$1.md"; }
R=requirements; A=$R/3-a.md; B=$R/4-b.md; C=$R/1-c.md; mv base/$R/* "$T/"
( cd base && git add -A && git commit -qm "nothing to do yet" ); req a 1 3; req b 2 4; req c 3 1; req d 未定 2; mkdir base/.harness-logs
line() { echo "sed 's/^- $2: .*/- $2: $3/' $1 > new && mv new $1"; }  # <file> <name of the line> <value>: how to change it
rank() { line "$1" 優先順位 "$2"; }

run() { out=$(sh scripts/run-loop.sh "$@" 2>&1); rc=$?; }
begun() { for i in $(seq 150); do if git show-ref -q refs/heads/harness/a; then return; fi; sleep .1; done; }
is() { if [ "$2" = "$3" ]; then echo ok; else echo "NG: $NAME: $1: <$2>, not <$3>"; echo "$out"; fi; }
want() { # <exit code> <branch afterwards> <what the AI was started with> [texts that have to appear]
  local asked=""; if [ -e .harness-logs/asked ]; then asked=$(tr '\n' ' ' < .harness-logs/asked); rm .harness-logs/asked; fi
  is "result" "$rc $(git branch --show-current) $asked" "$1 $2 ${3:+$3 }"; shift 3
  for t; do if [[ $out == *"$t"* ]]; then echo ok; else is "says" "" "$t"; fi; done
}
scene() { # <name>, and what happens from stdin
  local d; d=$T/scene-$((n += 1)); cp -R base "$d"; cat > "$d.sh"
  ( cd "$d" && NAME=$1 && . "$d.sh" ) > "$d.log" 2>&1 &
}

scene "one at a time" <<'END'
run; want 0 harness/a a "要件: $A"
run; want 1 harness/a "" "別の要件の作業ブランチ（harness/a）にいます" "git switch main" "--stack を付けて"
git switch -q main; run; want 0 harness/b b; is "b does not contain a" "$(git ls-tree --name-only harness/b src/)" "$(printf 'src/.gitkeep\nsrc/b.rs')"
run --stack; want 0 harness/c c; is "c is on top of b" "$(git diff --name-only harness/b...harness/c | tr '\n' ' ')" "$C src/c.rs "
is "the base is written down" "$(grep -c '^- ベースブランチ: harness/b（' .harness-logs/c.md)" 1
END
scene "a number of them" <<'END'
run --count 2; want 0 harness/b "a b" "2件が成功しました。決めた件数に達しました。" "git diff main...harness/a" "git diff harness/a...harness/b" "上から順に確かめて" "Create a merge commit"
is "each has its own changes" "$(git diff --name-only main...harness/a | tr '\n' ' ')$(git diff --name-only harness/a...harness/b | tr '\n' ' ')" "$A src/a.rs $B src/b.rs "
is "the others are not touched" "$(git status --porcelain)" "$(printf '?? %s\n?? requirements/2-d.md' "$C")"
END
scene "all of them" <<'END'
run --all; want 0 harness/d "a b c d" "未着手の要件はありません。" "4件が成功しました。" "git diff harness/c...harness/d"
run --all; want 1 harness/d "" "未着手の要件はありません。"; run; want 1 harness/d "" "未着手の要件はありません。"
END
scene "with Codex" <<'END'
run --codex --count 2; want 0 harness/b "a b" "2件が成功しました。" "git diff harness/a...harness/b"
is "no limits are promised" "$(grep -c 上限は、1件ごと <<<"$out")" 0; is "Codex has done it" "$(grep -c '"event":"LoopStart","ai":"codex"' .harness-logs/progress.jsonl)" 2
END
scene "the second one fails" <<'END'
FAILS=b; run --all; want 2 harness/b "a b" "要件を満たせないまま" "1件が成功しました。2件目の $B で止まりました" "git diff main...harness/a"
FAILS=""; run --count 2; want 0 harness/c "b c" "2件が成功しました。" "git diff harness/a...harness/b" "git diff harness/b...harness/c"
END
scene "the limit is reached before the first one has begun" <<'END'
DOWN=a; run --all; want 1 main a "usage limit reached" "0件が成功しました。1件目の $A で止まりました"; DOWN=""; run; want 0 harness/a a
END
scene "the limit is reached before the second one has begun" <<'END'
DOWN=b; run --all; want 1 harness/b "a b" "usage limit reached"; DOWN=""; run --count 1; want 0 harness/b b "git diff harness/a...harness/b"
END
scene "stopped by the limit, then finished in a conversation" <<'END'
DOWN=b; run --all; want 1 harness/b "a b" "usage limit reached"; DOWN=""
echo 1 > src/b.rs; git add src $B; git commit -qm "b: 反復1"
says() { printf '{"at":%s,"event":"%s","ai":"claude","session":"s","branch":"harness/b","role":"%s","agent":"%s","run":"","log":"",%s}\n' "$(date +%s)" "$1" "$2" "$2" "$3" >> .harness-logs/progress.jsonl; }
for x in implementer: tester: 'reviewer:{"高":0,"中":0,"低":1}' 'requirements-verifier:{"達成":1}'; do f=${x#*:}; says SubagentStart ${x%%:*} '"what":""'; says SubagentStop ${x%%:*} "\"found\":${f:-null}"; done
says Stop "" '"left":0'
run --all; want 1 harness/b "" "--stack を付けて"; run --count 1 --stack; want 0 harness/c c "1件が成功しました。" "git diff harness/b...harness/c"
END
scene "each from main" <<'END'
FAILS=b; run --all --no-stack; want 2 harness/b "a b" "どの要件も、main から作ります。" "1件が成功しました。2件目の $B で止まりました" "git diff main...harness/a"
FAILS=""; run --all --no-stack; want 0 main "b c d" "未着手の要件はありません。" "3件が成功しました。" "git diff main...harness/b" "git diff main...harness/d" "main から作ったものは、1件ずつ、好きな順に取り込めます。"
is "each has only its own changes" "$(for x in a b c d; do git diff --name-only main harness/$x; done | tr '\n' ' ')" "$A src/a.rs $B src/b.rs $C src/c.rs $R/2-d.md src/d.rs "; is "nothing is left in the folder" "$(git status --porcelain)" ""
END
scene "each from main, and all the files are taken along" <<'END'
git add $C; git commit -qm "c is there already"; eval "$(rank $C 9)"; echo x > "$R/メモ 1.md"; others=("$B" "$C" "$R/2-d.md" "$R/メモ 1.md"); texts=$(tail -n 99 "${others[@]}"); state=$(git status --porcelain | grep -v 3-a)
SWEEP=1; run --count 1 --no-stack; want 0 main a "1件が成功しました。"; is "they are in the commit" "$(git diff --name-only main harness/a | grep -c .)" 6
is "and in the folder as before" "$(tail -n 99 "${others[@]}")" "$texts"; is "not committed there" "$(git status --porcelain)" "$state"
END
scene "each from main, begun on the work branch of a finished one" <<'END'
run; want 0 harness/a a; echo x > src/stray.rs; run --count 1 --no-stack; want 1 harness/a "" "?? src/stray.rs"; rm src/stray.rs
run --count 1 --no-stack; want 0 main b "git diff main...harness/b"; is "b does not contain a" "$(git ls-tree --name-only harness/b src/)" "$(printf 'src/.gitkeep\nsrc/b.rs')"
END
scene "each from main, but one is on top of another already" <<'END'
FAILS=b; run --all; want 2 harness/b "a b" "2件目からは、前の要件の変更の上に作ります。"; FAILS=""; run --count 2 --no-stack; want 0 main "b c" "git diff harness/a...harness/b" "git diff main...harness/c"
is "the finished ones stay on their branches" "$(ls $R)" 2-d.md
END
scene "each from another branch" <<'END'
git switch -q -c develop; run --count 1 --no-stack; want 0 develop a "どの要件も、develop から作ります。" "git diff develop...harness/a"
git switch -q --detach; run --all --no-stack; want 1 "" "" "起点にするブランチがありません"
END
scene "each from main, but there is no way back" <<'END'
DURING=$(rank $A 7); run --all --no-stack; want 1 harness/a a "main へ戻れないので、止まりました" "1件が成功しました。"; is "what people have changed is still there" "$(grep -c '^- 優先順位: 7$' $A)" 1
END
scene "killed" <<'END'
DURING="sleep 2" sh scripts/run-loop.sh > /dev/null 2>&1 & p=$!; begun; run; want 1 harness/a a "無人モードで実行中の要件があります: $A"
{ kill -9 $p; wait $p; } 2> /dev/null; sleep 3; rm -f .harness-logs/asked; run; want 0 harness/a a
END
scene "Ctrl-C" <<'END'
out=$(DURING="sleep 9" python3 -I -c 'import os, signal, subprocess, sys, time
signal.signal(signal.SIGINT, signal.default_int_handler)  # ignored in background jobs, and inherited
p = subprocess.Popen(["sh", "scripts/run-loop.sh", "--all"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True)
for i in range(150):
    if not subprocess.run(["git", "show-ref", "-q", "refs/heads/harness/a"]).returncode: break
    time.sleep(.1)
time.sleep(1); os.killpg(p.pid, signal.SIGINT); sys.stdout.buffer.write(p.communicate(timeout=30)[0]); sys.exit(p.returncode)'); rc=$?
want 130 harness/a a "0件が成功しました。中断しました。"
END
scene "planned anew while it runs" <<'END'
DURING="$(rank $B 9); $(rank $A 7); $(line $A 見積 L)"; run --count 2; want 0 harness/c "a c" "2件が成功しました。"; is "what people have changed is still there" "$(grep -h '優先順位\|見積' $A $B | tr '\n' ' ')" "- 優先順位: 7 - 見積: L - 優先順位: 9 - 見積: S "
END
scene "all the files are taken along" <<'END'
mkdir $R/later; cp $C "$R/later/メモ 1.md"; SWEEP=1; run --count 2; want 0 harness/b "a b" "2件が成功しました。"; is "and nothing is left" "$(git status --porcelain)" ""
END
scene "somebody writes another one meanwhile" <<'END'
DURING="echo more >> $B; cp $C $R/new.md"; run; want 0 harness/a a "ほかの要件ファイルが変わりました" "  $B" "  $R/new.md"; is "only these" "$(grep -c "^  $R" <<<"$out")" 2
END
scene "the AI writes into another one" <<'END'
DURING="echo more >> $B; git add -A; git commit -qm y"; run --all; want 4 harness/a a "合否の基準か権限のファイルが書き換わっています" "  $B" "0件が成功しました。"
END
scene "its own one is rewritten" <<'END'
DURING="echo more >> $A"; run; want 4 harness/a a "要件ファイルが書き換わっています"
END
scene "its own one is not on the work branch" <<'END'
FORGET=1; run; want 4 harness/a a "要件ファイルが、作業ブランチにコミットされていません: $A"
END
scene "requirements are kept out of Git" <<'END'
echo requirements/ >> .gitignore; git commit -qam x; run; want 0 harness/a a
END
scene "line ends of Windows" <<'END'
git config core.autocrlf input  # they differ between the folder and the commit
for f in $R/*-*.md; do sed "s/\$/$(printf '\r')/" $f > new && mv new $f; done; DURING=$(rank $A 7); run --count 2; want 0 harness/b "a b" "2件が成功しました。"
END
scene "not ready" <<'END'
echo '{{x}}' >> $B; run --all; want 1 harness/a a "{{...}} が、1か所" "1件が成功しました。次の要件を始められないので、止まりました。"
git switch -q main; run; want 1 main "" "まだ始められません: $B" "パスを付けてください"; run $C; want 0 harness/c c
END
scene "something else is not committed" <<'END'
echo x > src/stray.rs; run; want 1 main "" "?? src/stray.rs"; run --all; want 1 main "" "?? src/stray.rs" "1件目の $A で止まりました"
END
scene "no record can be written" <<'END'
mkdir .harness-logs/progress.jsonl; run --all; want 1 harness/a a "未着手のままになっています: $A"
END
scene "no python3" <<'END'
PATH=$T/nopy; run; want 1 main "" python3 "パスを付けてください"; run --all; want 1 main "" python3; run $B; want 0 harness/b b
END
scene "options" <<'END'
for x in "--count|件数を 1 以上の数字" "--count 0|件数を 1 以上の数字" "--count 03|件数を" "--count x|件数を" "--count -1|件数を" "--nope|知らないオプションです: --nope" "no.md|要件ファイルがありません: no.md" "$A $B|1つだけ" "--all $A|一緒には使えません" "$A --count 2|一緒には使えません" "--no-stack|--all か --count と一緒に" "--no-stack $A|--all か --count と一緒に" "--all --stack --no-stack|一緒には使えません"; do
  run ${x%%|*}; want 1 main "" "${x#*|}" "使い方: "; done
run --help; want 0 main "" "--count <n>" "環境変数" "終了コード"; is "only the description" "$(grep -c 'set -eu\|^#' <<<"$out")" 0
END
wait
cat "$T"/scene-*.log | grep -v '^ok$'; pass=$(cat "$T"/scene-*.log | grep -c '^ok$'); fail=$(cat "$T"/scene-*.log | grep -c '^NG: ')
# A scene that ends early would otherwise go unnoticed.
for f in "$T"/scene-*.sh; do [ "$(grep -c . "${f%.sh}.log")" -gt 0 ] || { echo "NG: nothing was checked: $(head -n 1 "$f")"; fail=$((fail + 1)); }; done
echo "[backlog] passed=$pass failed=$fail"; [ "$fail" -eq 0 ]
