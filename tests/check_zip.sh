#!/bin/bash
# End-to-end checks of the distribution zip in a throwaway directory.
# Started by tests/run.sh, one section per process: check_zip.sh <section>
SRC=$(cd "$(dirname "$0")/.." && pwd -P)
ZIP=$SRC/dist/claude-code-harness.zip
W=$WORK/zip-$1
mkdir -p "$W/tmp"; cd "$W" || exit 1; export TMPDIR=$W/tmp
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "NG: $1   [$2]"; fi; }
fresh() { rm -rf "$1"; mkdir -p "$1"; unzip -q "$ZIP" -d "$1"; }
D=$(date +%Y-%m-%d)
mkdir bin

export PATH="$W/bin:$PATH"
fresh "$W/harness"
case ${1%%-*} in
A)
echo "== A. in place, every type, then compare with the named mode"
for t in ${1#A-}; do
  fresh "$W/a-$t/my-app"; cd "$W/a-$t/my-app"
  ./create-new.sh --type $t > "$W/a-$t.out" 2> "$W/a-$t.err"; rc=$?
  ok "$t rc" "[ $rc -eq 0 ]"
  ok "$t stderr empty" "[ ! -s '$W/a-$t.err' ]"
  ok "$t no nested folder" "[ ! -e my-app ]"
  ok "$t installer removed" "[ ! -e create-new.sh ] && [ ! -e make-zip.sh ]"
  ok "$t json" "python3 -I -m json.tool .claude/settings.json >/dev/null"
  ok "$t one commit on main" "[ \$(git rev-list --count HEAD) = 1 ] && [ \$(git branch --show-current) = main ]"
  ok "$t clean tree" "[ -z \"\$(git status --porcelain)\" ]"
  ok "$t project name" "grep -q '^- 名前: my-app$' CLAUDE.md && head -1 README.md | grep -q '^# my-app$'"
  ok "$t harness readme kept" "head -1 docs/harness-readme.md | grep -q ハーネス"
  ok "$t setup requirement committed" "git ls-files --error-unmatch requirements/$D-setup.md >/dev/null 2>&1"
  ok "$t scripts executable" "[ -x scripts/run-loop.sh ] && [ -x scripts/harness-check.sh ] && [ -x scripts/dashboard.sh ] && [ -x .claude/hooks/guard-push.sh ] && [ -x .claude/hooks/record-progress.sh ]"
  ok "$t descriptions in Japanese" "[ \$(grep -lF '必ず日本語で付ける' CLAUDE.md .claude/agents/*.md | wc -l) -eq 4 ]"  # the reviewer runs no commands
  ok "$t conditions for a person" "[ \$(grep -lF 人間の確認待ち CLAUDE.md docs/harness-loop.md .claude/agents/requirements-verifier.md .claude/commands/*.md requirements/_template.md gui.html | wc -l) -eq 7 ]"
  ok "$t no other remote" "[ -z \"\$(git remote)\" ]"
  ( cd "$W" && mkdir -p "n-$t" && ./harness/create-new.sh my-app --type $t --dir "$W/n-$t" >/dev/null 2>"$W/n-$t.err" )
  ok "$t named = in place" "[ \"\$(diff -r -x .git '$W/n-$t/my-app' . | grep -E '^([<>]|Only|Binary)')\" = '> /claude-code-harness*.zip' ]"
  if [ $t = generic ]; then ok "settings.json = the one of the master" "cmp .claude/settings.json '$SRC/.claude/settings.json'"; fi
  if [ $t != generic ]; then ok "$t setup has no placeholder" "! grep -q '{{' requirements/$D-setup.md"
    ok "$t setup comes first" "[ \"\$(scripts/dashboard.sh --next)\" = requirements/$D-setup.md ]"; fi
done


;;
B)
echo "== B. run-loop.sh with an uncommitted requirement (stub claude)"
printf '#!/bin/sh\ngit switch -qc harness/x; echo 1 > src/a.ts; git add -A; git commit -qm x; echo HARNESS_RESULT=success\n' > "$W/bin/claude"
printf '#!/bin/sh\n' > "$W/bin/npm"; chmod +x "$W/bin/claude" "$W/bin/npm"
fresh "$W/my-app"; cd "$W/my-app"; ./create-new.sh --type typescript >/dev/null
for r in "requirements/要件 1.md" "./requirements/要件 1.md" "$PWD/requirements/要件 1.md"; do
  cp requirements/example.md "requirements/要件 1.md"
  scripts/run-loop.sh "$r" >/dev/null 2>"$W/b.err"; rc=$?; ok "only requirement dirty: $r" "[ $rc -eq 0 ] && [ ! -s '$W/b.err' ]"
  git switch -q main; git branch -qD harness/x; done
cp requirements/example.md "requirements/要件 1.md"
echo x > stray.txt; scripts/run-loop.sh "requirements/要件 1.md" >/dev/null 2>"$W/b.err"; rc=$?
ok "stray file stops" "[ $rc -eq 1 ] && grep -q stray.txt '$W/b.err'"; rm stray.txt
echo >> CLAUDE.md; scripts/run-loop.sh "requirements/要件 1.md" >/dev/null 2>&1; rc=$?; ok "modified CLAUDE.md stops" "[ $rc -eq 1 ]"


;;
C)
echo "== C. folder that already holds the user's files"
mkdir -p own/app/src; cd own/app
printf 'keep-me\n.env' > .gitignore; echo 'console.log(1)' > src/main.ts; echo memo > notes.txt; echo S=1 > .env
cp "$ZIP" .; unzip -q claude-code-harness.zip
./create-new.sh --type typescript > "$W/c.out" 2> "$W/c.err"; rc=$?
ok "rc" "[ $rc -eq 0 ]"
ok "user files intact" "[ \"\$(cat src/main.ts)\" = 'console.log(1)' ] && [ \"\$(cat notes.txt)\" = memo ] && [ ! -e src/.gitkeep ]"
ok "gitignore merged once" "head -1 .gitignore | grep -qx keep-me && [ \$(grep -cx .env .gitignore) = 1 ] && grep -qx node_modules/ .gitignore"
ok "user files not committed" "! git ls-files | grep -qE 'notes|main.ts|\\.env\$|\\.zip'"
ok "leftovers reported" "grep -q notes.txt '$W/c.err' && grep -q src/ '$W/c.err' && ! grep -q '\\.zip' '$W/c.err'"


;;
D)
echo "== D. existing git repositories / no identity / flags"
fresh "$W/d1"; cd "$W/d1"; git init -q -b trunk; ./create-new.sh >"$W/d1.out" 2>&1
ok "empty repo reused" "[ \$(git branch --show-current) = trunk ] && [ \$(git rev-list --count HEAD) = 1 ] && grep -q trunk '$W/d1.out'"
mkdir "$W/d2"; cd "$W/d2"; git init -q -b main; echo a > a; git add a; git commit -qm a; unzip -q "$ZIP"; ./create-new.sh >"$W/d2.out" 2>&1; rc=$?
ok "repo with history not committed" "[ $rc -eq 0 ] && [ \$(git rev-list --count HEAD) = 1 ] && grep -q 既存の履歴 '$W/d2.out'"
mkdir "$W/d6"; cd "$W/d6"; git init -q -b main; echo memo > メモ.txt; git add .; unzip -q "$ZIP"; ./create-new.sh >"$W/d6.out" 2>&1; rc=$?
ok "a file that is staged already is not committed" "[ $rc -eq 0 ] && ! git rev-parse -q --verify HEAD >/dev/null 2>&1 && grep -qx '  メモ.txt' '$W/d6.out' && [ \"\$(git -c core.quotePath=false ls-files)\" = メモ.txt ] && [ -f docs/harness-readme.md ]"
fresh "$W/d3"; cd "$W/d3"; GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null ./create-new.sh >"$W/d3.out" 2>&1; rc=$?
ok "no identity" "[ $rc -eq 0 ] && grep -q user.name '$W/d3.out'"
fresh "$W/d4"; cd "$W/d4"; ./create-new.sh --no-git >"$W/d4.out" 2>&1; ok "--no-git" "[ ! -e .git ] && [ -f docs/harness-readme.md ]"
fresh "$W/d5"; cd "$W/d5"; ./create-new.sh --no-commit >"$W/d5.out" 2>&1; ok "--no-commit" "[ -e .git ] && ! git rev-parse -q --verify HEAD >/dev/null 2>&1"
# The git commands shown as step 1 take the harness along, whatever kept the script from committing.
for d in d2 d3 d4 d5 d6; do cd "$W/$d"; grep '^       git ' "$W/$d.out" | sh -e >/dev/null 2>&1; rc=$?
  ok "the commands shown without a first commit: $d" "[ $rc -eq 0 ] && git ls-files --error-unmatch CLAUDE.md docs/harness-readme.md >/dev/null 2>&1 && [ -z \"\$(git status --porcelain)\" ]"; done
cd "$W/d1"; echo >> CLAUDE.md; grep '^       git ' "$W/d1.out" | sh -e >/dev/null 2>&1; rc=$?
ok "the command shown after the first commit" "[ $rc -eq 0 ] && [ \$(git rev-list --count HEAD) = 2 ] && [ -z \"\$(git status --porcelain)\" ]"


;;
E)
echo "== E. refusals leave everything as it was"
snap() { (cd "$1" && find . -type f -exec shasum {} + | sort | shasum); }
refuse() { # label, dir to protect, expected text, command...
  local label=$1 dir=$2 text=$3; shift 3; local before; before=$(snap "$dir")
  "$@" > "$W/e.out" 2>&1; local rc=$?
  ok "$label" "[ $rc -eq 1 ] && grep -q -- '$text' '$W/e.out' && [ '$(snap "$dir")' = '$before' ]"; }
cd "$W/harness"
refuse "named inside harness" . "二重" ./create-new.sh my-app
cd docs; refuse "named in a subfolder" .. "二重" ../create-new.sh my-app; cd ..
refuse "--dir without a name" . "一緒に" ./create-new.sh --dir "$W"
ln -s "$W/harness" "$W/link"; cd "$W/link"; refuse "named via symlink" . "二重" ./create-new.sh my-app
mkdir "$W/other"; cd "$W/other"; refuse "no name, other folder" . "展開したフォルダの中" "$W/harness/create-new.sh"
cp -Rp "$SRC" "$W/master"; cd "$W/master"; refuse "master in place" . "配布元" ./create-new.sh
refuse "named inside master" . "二重" ./create-new.sh my-app
fresh "$W/done"; cd "$W/done"; ./create-new.sh >/dev/null 2>&1; cp "$W/harness/create-new.sh" .; refuse "already initialised" . "テンプレートではない" ./create-new.sh
for f in docs/harness-readme.md "requirements/$D-setup.md" .claude/settings.json AGENTS.md .codex/config.toml .codex/hooks.json; do
  fresh "$W/own"; cd "$W/own"; echo '{"mine": 1}' > "$f"; refuse "user's own $f" . "$f" ./create-new.sh; done
mkdir -p "$W/n/my-app"; echo x > "$W/n/my-app/x"; cd "$W"; refuse "existing destination" "$W/n" "既に存在" ./harness/create-new.sh my-app --dir "$W/n"


;;
F)
echo "== F. named mode: destination and odd names"
mkdir "$W/f"; cd "$W/f"; ../harness/create-new.sh cwd-app >/dev/null 2>&1; ok "defaults to the current folder" "[ -d '$W/f/cwd-app/.git' ]"
for n in 'my app' 'a&b' 'a|b' '日本語'; do ../harness/create-new.sh "$n" --dir . >/dev/null 2>"$W/f.err"; rc=$?; ok "name $n" "[ $rc -eq 0 ] && [ ! -s '$W/f.err' ] && grep -qF -- '名前: $n' '$W/f/$n/CLAUDE.md'"; done
fresh "$W/f/in place & x"; cd "$W/f/in place & x"; ./create-new.sh >/dev/null 2>&1; rc=$?; ok "in place, odd folder name" "[ $rc -eq 0 ] && grep -qF 'in place & x' CLAUDE.md"


;;
G)
echo "== G. failure in the middle of generation"
fresh "$W/g"; cd "$W/g"; chmod 000 scripts/run-loop.sh; b=$(ls -AR | shasum)
./create-new.sh >"$W/g.out" 2>&1; rc=$?; ok "in place: folder untouched" "[ $rc -eq 1 ] && [ \"\$(ls -AR | shasum)\" = '$b' ] && grep -q '{{プロジェクト名}}' CLAUDE.md"
./create-new.sh x --dir "$W/f" >/dev/null 2>&1; rc=$?; ok "named: half-made folder removed" "[ $rc -eq 1 ] && [ ! -e '$W/f/x' ]"
ok "no temp folders left" "[ -z \"\$(ls -d \${TMPDIR:-/tmp}/harness-init.* \${TMPDIR:-/tmp}/harness-zip.* 2>/dev/null)\" ]"


;;
H)
echo "== H. other shells and locales"
for s in "dash" "bash --posix" "zsh --emulate sh"; do command -v "${s%% *}" >/dev/null || { echo "skipped: $s"; continue; }; fresh "$W/h"; cd "$W/h"; $s ./create-new.sh --type tauri >/dev/null 2>"$W/h.err"; rc=$?; ok "$s" "[ $rc -eq 0 ] && [ ! -s '$W/h.err' ]"; done
for l in C en_US.UTF-8 ja_JP.UTF-8; do locale -a 2>/dev/null | tr -d - | grep -qix "$(echo $l | tr -d -)" || { echo "skipped: $l"; continue; }; fresh "$W/h"; cd "$W/h"; LC_ALL=$l ./create-new.sh --type godot >/dev/null 2>"$W/h.err"; rc=$?; ok "LC_ALL=$l" "[ $rc -eq 0 ] && [ ! -s '$W/h.err' ]"; done


;;
I)
echo "== I. rust: the foundation the setup requirement asks for, using the CLAUDE.md commands"
command -v cargo >/dev/null || { echo "skipped: no cargo"; echo "[$1] passed=0 failed=0"; exit 0; }
fresh "$W/i-app"; cd "$W/i-app"; ./create-new.sh --type rust >/dev/null 2>&1
cargo init --offline --quiet >/dev/null 2>&1; printf '\n#[cfg(test)]\nmod tests {\n    #[test]\n    fn works() {\n        assert_eq!(1 + 1, 2);\n    }\n}\n' >> src/main.rs
ok "requirement: lock file" "grep -q 'cargo generate-lockfile' requirements/$D-setup.md"; cargo generate-lockfile --offline > /dev/null 2>&1
sed -n 's/^| .* | `\(cargo [^`]*\)` |$/\1/p' CLAUDE.md > "$W/cmds"; ok "four commands" "[ \$(wc -l < '$W/cmds') -eq 4 ]"
while IFS= read -r c; do $c > "$W/i.out" 2>&1 < /dev/null; rc=$?; ok "$c" "[ $rc -eq 0 ]"; done < "$W/cmds"
ok "target/ ignored" "! git status --porcelain | grep -q target"
ok "harness-check.sh" "scripts/harness-check.sh > '$W/i.out' && [ \$(grep -c '^OK' '$W/i.out') -eq 3 ]"
sed -i.bak 's/1 + 1, 2/1 + 1, 3/' src/main.rs; ok "harness-check.sh: a failing test" "! scripts/harness-check.sh > '$W/i.out' 2>&1 && grep -q '^NG: cargo test' '$W/i.out'"
( mkdir ../dep && cd ../dep && cargo init --lib --offline --quiet --name dep ) > /dev/null 2>&1; printf 'dep = { path = "../dep" }\n' >> Cargo.toml
head -n 2 "$W/cmds" | while IFS= read -r c; do $c 2>&1 < /dev/null | grep -c 'locked was passed'; done > "$W/i.out"; ok "a dependency typed into Cargo.toml stops" "[ \"\$(tr -d '\n' < '$W/i.out')\" = 11 ]"

;;
L)
echo "== L. python: the hint about uv, and the commands of CLAUDE.md on a real foundation"
mkdir "$W/nouv"; for b in sh cat cp mv rm ls sed awk grep find head tail tr date mkdir mktemp dirname basename chmod touch git python3; do ln -s "$(command -v $b)" "$W/nouv/$b"; done
"$W/harness/create-new.sh" with-uv --type python --dir "$W" --no-git > "$W/l.out" 2>&1; PATH=$W/nouv "$W/harness/create-new.sh" no-uv --type python --dir "$W" --no-git > "$W/l2.out" 2>&1; rc=$?
ok "missing uv is reported" "[ $rc -eq 0 ] && grep -q 'uv が見つかりません' '$W/l2.out'"
command -v uv >/dev/null || { echo "skipped: no uv"; echo "[$1] passed=$pass failed=$fail"; exit $((fail > 0)); }
ok "no hint with uv" "! grep -q 'uv が見つかりません' '$W/l.out'"
fresh "$W/py-app"; cd "$W/py-app"; ./create-new.sh --type python >/dev/null 2>&1; cp .gitignore "$W/ignore"; cp README.md "$W/readme"
{ uv init --package --name py-app . && uv add --dev pytest ruff mypy; } > "$W/l.out" 2>&1 || { echo "skipped: uv could not install the tools (offline?)"; echo "[$1] passed=$pass failed=$fail"; exit $((fail > 0)); }
printf 'def double(n: int) -> int:\n    return n * 2\n' > src/py_app/core.py
printf 'from py_app.core import double\n\n\ndef test_double() -> None:\n    assert double(2) == 4\n' > tests/test_core.py
# The two settings that the setup requirement asks for, and a document they protect.
R=requirements/$D-setup.md; ok "requirement: packaging" "grep -q 'uv_build' $R && grep -qF '[build-system]' $R"
X=$(sed -n 's/.*`\(exclude = [^`]*\)`.*/\1/p' "$R"); ok "requirement: markdown" "[ -n '$X' ]"
printf '\n[tool.ruff.format]\n%s\n' "$X" >> pyproject.toml; printf '```python\nx = {  "a":1 }\n```\n' > docs/note.md; cp docs/note.md "$W/note"
sed -n 's/^| .* | `\(uv [^`]*\)` |$/\1/p' CLAUDE.md > "$W/cmds"; ok "four commands" "[ \$(wc -l < '$W/cmds') -eq 4 ]"
while IFS= read -r c; do $c > "$W/l.out" 2>&1 < /dev/null; rc=$?; ok "$c" "[ $rc -eq 0 ]"; done < "$W/cmds"
ok "harness-check.sh" "scripts/harness-check.sh > '$W/l.out' 2>&1 && [ \$(grep -c '^OK' '$W/l.out') -eq 3 ]"
cp pyproject.toml "$W/py"; sed -i.bak 's/^dependencies = \[\]/dependencies = ["six"]/' pyproject.toml; rm pyproject.toml.bak
while IFS= read -r c; do $c 2>&1 < /dev/null | grep -c 'uv.lock.*needs to be updated'; done < "$W/cmds" > "$W/l.out"; ok "a dependency typed into pyproject.toml stops" "[ \"\$(tr -d '\n' < '$W/l.out')\" = 1111 ]"; cp "$W/py" pyproject.toml
ok "uv keeps the project's files" "cmp -s .gitignore '$W/ignore' && cmp -s README.md '$W/readme'"
ok "documents not reformatted" "cmp -s docs/note.md '$W/note'"
ok "importable outside the tests" "grep -q uv_build pyproject.toml && ! grep -q pythonpath pyproject.toml && uv run python -c 'import py_app.core'"
ok "caches ignored" "! git status --porcelain --untracked-files=all | grep -qE 'cache|venv|pyc'"

;;
J)
echo "== J. the rsync command of the README, run on a clone and on the zip"
git clone -q "$SRC" "$W/clone"; mkdir "$W/zipped"; unzip -q "$ZIP" -d "$W/zipped"
sed -n '/^   rsync -av/,/your-repo\/$/p' "$SRC/README.md" > "$W/cmd"; ok "command found" "[ \$(grep -c -- '--exclude .git ' '$W/cmd') = 1 ]"
for from in clone zipped; do
  t=$W/to-$from; mkdir "$t"; git init -q -b main "$t"; for f in .gitignore LICENSE CLAUDE.md README.md; do echo mine > "$t/$f"; done
  ( cd "$t" && git add -A && git commit -qm mine ); head=$(git -C "$t" rev-parse HEAD)
  sed -e "s#claude-code-harness/#$W/$from/#" -e "s#/path/to/your-repo/#$t/#" "$W/cmd" | sh > /dev/null; rc=$?
  ok "$from: rc" "[ $rc -eq 0 ]"
  ok "$from: history kept" "[ \$(git -C '$t' rev-parse HEAD) = $head ] && [ -z \"\$(git -C '$t' remote)\" ]"
  ok "$from: user's files kept" "[ -z \"\$(git -C '$t' status --porcelain | grep -v '^??')\" ]"
  ok "$from: harness copied" "[ -x '$t/.claude/hooks/guard-push.sh' ] && [ -x '$t/scripts/harness-check.sh' ] && [ -f '$t/docs/harness-loop.md' ]"
  ok "$from: codex files copied" "[ -f '$t/AGENTS.md' ] && [ -f '$t/.codex/rules/harness.rules' ] && [ -f '$t/.agents/skills/dev-loop/SKILL.md' ]"
  ok "$from: nothing of the master copy" "! ls -A '$t' | grep -qE '^(create-new.sh|make-zip.sh|tests|.github|.gitattributes|dist)\$'"
done

;;
K)
echo "== K. interrupted while the first commit runs"
mkdir hooks; printf '#!/bin/sh\n: > "%s/started"\nsleep 20\n' "$W" > hooks/pre-commit; chmod +x hooks/pre-commit
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=$W/hooks
interrupt() { # run in a process group of its own, then press Ctrl-C once the hook is running
  rm -f "$W/started"
  python3 -I -c 'import os, signal, subprocess, sys, time
signal.signal(signal.SIGINT, signal.SIG_DFL)  # ignored in background jobs, and inherited
p = subprocess.Popen(sys.argv[2:], start_new_session=True, stdin=subprocess.DEVNULL)
for _ in range(150):
    if os.path.exists(sys.argv[1]): break
    time.sleep(0.1)
os.killpg(p.pid, signal.SIGINT); sys.exit(p.wait(15))' "$W/started" "$@" > "$W/k.out" 2>&1; }
interrupt "$W/harness/create-new.sh" app --type rust --dir "$W"; rc=$?
ok "named: project kept" "[ $rc -eq 130 ] && [ -f app/CLAUDE.md ] && [ -f app/scripts/run-loop.sh ] && grep -q 残してあります '$W/k.out'"
fresh "$W/ip"; cd "$W/ip"; interrupt ./create-new.sh --type rust; rc=$?
ok "in place: project kept" "[ $rc -eq 130 ] && grep -q '名前: ip' CLAUDE.md && [ -f docs/harness-readme.md ]"
ok "in place: temp folder removed" "[ -z \"\$(ls -d '$W/tmp'/harness-init.* 2>/dev/null)\" ]"

;;
esac
echo "[$1] passed=$pass failed=$fail (${SECONDS}s)"
[ "$fail" -eq 0 ]
