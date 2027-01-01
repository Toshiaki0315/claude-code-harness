"""Feed commands to guard-push.sh and check which ones it blocks."""
import json, os, pathlib, shutil, subprocess, sys, tempfile

HOOK = str(pathlib.Path(__file__).resolve().parent.parent / ".claude/hooks/guard-push.sh")
BLOCK = [
    "git push", "git push origin main", "git -C /x push", "cd a && git push", "cd a&&git push",
    "bash -c 'git push'", 'sh -c "git push origin main"', "bash -lc 'cd x; git push'",
    "/usr/bin/git push", "env FOO=1 git push", "FOO=1 git push", "sudo -u me git push",
    'echo "$(git push)"', "echo `git push`", "x=$(git push 2>&1)", "if true; then git push; fi",
    "for r in a b; do git push $r; done", "ls | xargs git push", "find . -exec git push {} \\;",
    "git status\ngit push", "git \\\n  push", "git push 2>&1 | tail -3", "(git push)", "{ git push; }",
    "bash <<EOF\ngit push\nEOF", "bash <<'EOF'\ngit push\nEOF\n", "eval 'git push'", "git -c a.b=c push",
    "git --no-pager push", 'git commit -m "it\'s" && git push', "timeout 5 git push", "uv run git push", "uv run bash -c 'git push'",
    "git commit -m \"$(cat <<'EOF'\nmsg\nEOF\n)\" && git push",
    "gh pr create", "gh pr create --fill", "gh pr new", "gh pr merge 3 --squash", "gh release create v1", "bash -c 'gh pr create'",
    "git reset --hard", "git reset --hard HEAD~1", "git reset -q --hard", "git clean -xdf", "git clean -f", "git clean --force",
    # Git takes the beginning of a long option as well.
    "git reset --har", "git reset --h HEAD~1", "git clean --forc", "git clean -d --f",
    # A redirection can stand anywhere, and needs no space.
    "git push>out.log", "git push>/dev/null 2>&1", "git push&>out.log", "git push>|out.log", ">out.log git push", "2>/dev/null git push", "</dev/null git push", ">'a b' git push",
    "git 2>/dev/null push", "git>out.log push origin main", "(git push)>out.log", "true;>out.log git push", "true&&2>&1 git push", "bash -c 'git push>out.log'", "bash>out.log -c 'git push'",
    "gh pr create>out.log", ">out.log gh pr merge 3", "gh>out.log pr create", "git reset>out.log --hard", "git clean>out.log -f",
    "time -p git push", "$SUDO git push", "$(command -v sudo) git push", "git -C $(pwd) push",
    # A comment means nothing, whatever stands in it, and ends with its line.
    "# don't\ngit push\n# it's", "echo a # it's\ngit push # isn't", "echo a;# \"x\ngit push\n# \"", "# a \\\ngit push", "# <<EOF\ngit push", "# $(\ngit push", 'X="$(\n  # 1) it\'s\n  git push\n)"', "echo a \\\n# it's\ngit push\n# it's", "echo a\\\n#b; git push",
    # Quotes inside of quotes, and what is no comment and no heredoc.
    'A="$(echo "it\'s")"; git push; B="$(echo "it\'s")"', 'A="$(echo "a # b")"; git push', "echo \\ #a; git push", 'echo "1 << 2"\ngit push', "echo $((1 << 2))\ngit push", "echo $'it\\'s'; git push; echo it\\'s", 'X="$(case $Y in a) git push;; esac)"', "(git push | cat) && echo $'it\\'s'",
    # Without quotes around its end, a heredoc runs what stands in `...` and $(...).
    "cat > a.md <<EOF\nRun `git push` yourself\nEOF", "cat <<EOF\n$(git push)\nEOF", "cat <<A <<'B'\nit's\nA\ngit push\nB\ngit push", "cat <<'END OF IT'\nit's\nEND OF IT\ngit push", "cat <<-EOF\n\tit's\n\tEOF\ngit push", "cat <<'EOF'\n  EOF\nit's\nEOF\ngit push",
]
ALLOW = [
    "git status", "git stash push", "git stash push -m wip", "git log --grep push", "git --no-pager log",
    'git commit -m "docs: never run git push here"', "git commit -m 'use `git push` later'",
    "git commit -m \"$(cat <<'EOF'\ndocs: explain\n\ngit push is done by a human\nEOF\n)\"",
    "cat > a.md <<'EOF'\ngit push\nEOF", "grep -rn 'git push' docs", "echo pushed", "gh pr view 3", "gh pr list",
    "git reset HEAD a.txt", "git clean -n", "npm test", "uv run pytest -k push", "uv add gitpython", "cargo test -- push", "git checkout -b harness/2026-12-30-push",
    "git add docs/git-push.md", "ls # git push", "",
    "git log>push.txt", "git log > push", "git stash>out.log push", "git commit -m 'a>git push'", 'echo "2>git push"', "git log --format='%an <%ae>'", "git reset --help", "git reset --soft HEAD~1", "git clean --dry-run",
    "ls # a; git push", "# it's done && git push is next\ngit status", "git status # don't\ngit log # git push", 'X="$(\n  # 1) git push\n  git status\n)"', 'echo "1 << 2"; git log', "git commit -m $'it\\'s: git push'", "echo ';' git push", "find . \\( -name a -o -name b \\) -print", "time -p git status",
    "cat > a.md <<'EOF'\nit's `git push`\nEOF", "cat <<EOF\nit's \\`git push\\` and \\$(git push)\nEOF", "cat <<'A' <<B\ngit push\nA\nit's git push\nB\ngit status", 'echo "$(echo "a; git push")"', "case $X in a) git status;; esac",
]

TMP = os.path.realpath(tempfile.mkdtemp())
def repo(name, branch, commits=1):
    """A repository on this branch; without a name for the branch, on no branch at all."""
    d = os.path.join(TMP, name); g = ["git", "-C", d, "-c", "user.name=T", "-c", "user.email=t@example.com"]
    subprocess.run(["git", "init", "-q", d], check=True); subprocess.run([*g, "symbolic-ref", "HEAD", "refs/heads/" + (branch or "x")], check=True)
    for _ in range(commits): pathlib.Path(d, "README.md").write_text("x\n"); subprocess.run([*g, "add", "-A"], check=True); subprocess.run([*g, "commit", "-q", "-m", "x"], check=True)
    if not branch: subprocess.run([*g, "switch", "-q", "--detach"], check=True)
    return d
WORK = repo("work", "harness/x")

def run(cmd, env=None, agent=None, tool="Bash", args=(), cwd=WORK):
    data = {"tool_name": tool, "tool_input": {"command": cmd}, "cwd": cwd}
    if agent: data["agent_type"] = agent
    data = json.dumps(data)
    r = subprocess.run(["/bin/sh", HOOK, *args], input=data.encode(), capture_output=True, env=env, cwd=cwd)
    return r.returncode, r.stderr.decode()

bad = 0
for want, cmds in ((2, BLOCK), (0, ALLOW)):
    for c in cmds:
        rc, err = run(c)
        if rc != want or (want == 2 and "ブロック" not in err) or (want == 0 and err):
            bad += 1; print("NG", want, rc, repr(c), err[:80])
print(f"with python3: {len(BLOCK)} block + {len(ALLOW)} allow cases, {bad} wrong")

# Without python3 every block case must still be blocked; false positives are acceptable.
d = tempfile.mkdtemp()
for b in ("sh", "cat", "grep", "sed", "git"):
    os.symlink(shutil.which(b), os.path.join(d, b))
env = {"PATH": d}
miss = [c for c in BLOCK if run(c, env)[0] != 2]
over = [c for c in ALLOW if run(c, env)[0] != 0]
print(f"without python3: missed {len(miss)} of {len(BLOCK)}: {miss}")
print(f"without python3: over-blocked {len(over)} of {len(ALLOW)}: {over}")

# Aliases, here-strings, and the agents that may only look at git.
before = bad
ALIASES = {**os.environ, "GIT_CONFIG_COUNT": "3", "GIT_CONFIG_KEY_0": "alias.p", "GIT_CONFIG_VALUE_0": "push", "GIT_CONFIG_KEY_1": "alias.sh1", "GIT_CONFIG_VALUE_1": "!git push origin", "GIT_CONFIG_KEY_2": "alias.st", "GIT_CONFIG_VALUE_2": "status -sb"}
def t(want, c, **k):
    global bad
    r = run(c, **k)[0]
    if r != want: bad += 1; print("NG want", want, "got", r, repr(c), k.get("agent"))
for c in ["git -c alias.p=push p origin main", "git -c alias.x='!git push' x", "git config alias.p push", "git config --global alias.p '!git push'", "bash <<< 'git push origin main'", "bash <<<'git push'", "bash<<<'git push'", 'sh -s <<< "git push"', "cat <(git push origin main)", "cat <<<EOF\ngit push origin main", "tee >(git push)", "<<<y git push", "<<<'git push' bash", "{fd}>out.log git push", ">! out.log git push"]: t(2, c)
for c in ["gh pr -R o/r create", "gh pr --repo=o/r merge 3"]: t(2, c)
for c in ["gh pr -R o/r view 3", "gh pr diff 3 --name-only", "gh pr checks", "gh issue list --label create"]: t(0, c)
for c in ["git p", "git p origin main", "git sh1 main", "git -C /tmp p"]: t(2, c, env=ALIASES)
for c in ["git st", "git nosuch"]: t(0, c, env=ALIASES)
for c in ["git -c alias.s=status s", "git config alias.s status", "git config user.name", 'cat <<< "git push is forbidden"', "diff <(git log) <(git show)", "git -c core.pager=cat log", "git commit -m 'a <<< b'"]: t(0, c)
change = ["git add -A", "git commit -m x", "git switch main", "git checkout -- .", "git stash", "git stash pop", "git branch -D x", "git branch new", "git tag v1", "git restore .", "git -c a.b=c commit -m x", "bash -c 'git commit -m x'", "npm test && git add .", "git branch --del x", "git branch --mov x y", "git add>out.log -A"]
query = ["git status --short", "git diff main...HEAD", "git log -3", "git show HEAD", "git branch", "git branch -avv", "git branch --show-current", "git branch --contains HEAD", "git branch --merged main", "git branch --format='%(refname)' --sort=-committerdate", "git tag -l", "git stash list", "git worktree list", "git ls-files", "npm test", "npm run format", "echo 'git commit'"]
for a in ("reviewer", "requirements-verifier"):
    for c in change: t(2, c, agent=a)
    for c in query: t(0, c, agent=a)
for c in change: t(0, c); t(0, c, agent="implementer"); t(0, c, agent="tester")
print(f"aliases, here-strings and read-only agents: {bad - before} wrong")

# Codex: no reading of secrets, and no edits by the read-only agents. Without --codex,
# as in Claude Code, commands that mention .env are left to permissions.deny.
before = bad
secret = ["cat .env", "cat ./.env", "head -3 app/.env.local", "cat < .env", "cat <.env", "cp .env /tmp/x", "git add .env", "git show HEAD:.env", "bash -c 'cat .env'", "npm test && cat .env.production", 'echo "$(cat .env)"', "cat .env*", "cat ~/.ssh/id_rsa", "ls /Users/me/.ssh", "cat<.env", "echo A=1>.env", ">>.env.local echo A=1", 'cat < "$HOME/.ssh/id_rsa"']
harmless = ["cat .env.example", "cp .env.sample /tmp/x", "cat .envrc", "ls src/environment", "npm test", "cat docs/dotenv.md", "git commit -m 'ignore .env files'"]
patch = "*** Begin Patch\n*** Add File: a.md\n+git push, .env\n+git reset --hard\n*** End Patch"
for e in (None, env):
    for c in secret: t(2, c, env=e, args=["--codex"])
    for c in harmless if e is None else harmless[:-1]: t(0, c, env=e, args=["--codex"])
    for a in (None, "implementer", "tester"): t(0, patch, env=e, agent=a, tool="apply_patch", args=["--codex"])
    for a in ("reviewer", "requirements-verifier"): t(2, patch, env=e, agent=a, tool="apply_patch", args=["--codex"])
    t(2, "gh pr merge 3", env=e, args=["--codex"]); t(2, "git push", env=e, args=["--codex"]); t(0, "git status", env=e, args=["--codex"])
for c in secret: t(0, c)
t(0, "cat a.md # not .env", args=["--codex"]); t(2, "# don't\ncat .env\n# it's", args=["--codex"])
print(f"codex: {bad - before} wrong")

# No commits on main or master, wherever the command comes from, but the first one has to be possible.
before = bad
MAIN, MASTER, NEW, DETACHED = repo("main", "main"), repo("master", "master"), repo("new", "main", 0), repo("detached", "")
os.mkdir(os.path.join(MAIN, "src"))
commit = ["git commit -m x", "git commit -am 'switch to main'", "git add -A && git commit -m x", "git -c a.b=c commit -m x", "bash -c 'git commit -m x'", "npm test; git commit --amend"]
for e in (None, env):
    for c in commit:
        for d_ in (MAIN, MASTER, os.path.join(MAIN, "src")): t(2, c, env=e, cwd=d_)
        for d_ in (WORK, NEW, DETACHED): t(0, c, env=e, cwd=d_)
    t(2, commit[0], env=e, cwd=MAIN, args=["--codex"]); t(2, commit[0], env=e, cwd=MAIN, agent="implementer")
    for c in ("git status", "npm test", "git switch -c harness/y && git commit -m x", "git checkout -b y && git commit -m x"): t(0, c, env=e, cwd=MAIN)
for c in (f"git -C {MAIN} commit -m x", f"cd {MAIN} && git commit -m x", f"cd {MAIN}/src; git commit -m x", f"git --git-dir={MAIN}/.git commit -m x", "git switch main && git commit -m x", "git checkout master; git commit -m x"): t(2, c)
for c in (f"cd {WORK} && git commit -m x", f"git -C {WORK} commit -m x", "git switch harness/x && git commit -m x", "mkdir n && cd n && git init && git add -A && git commit -m x", "git log --grep commit", "echo 'git commit'", 'cd "$X" && git commit -m x'): t(0, c, cwd=MAIN)
t(2, "git checkout -- a.txt && git commit -m x", cwd=MAIN)
# Comments hide no commit, and a cd in parentheses or in $(...) ends with them.
for c in ("# don't\ngit commit -m x\n# it's", "echo a # it's\ngit commit -m x # isn't", "# a \\\ngit commit -m x", "(cd /tmp && ls); git commit -m x", "X=$(cd /tmp && pwd) && git commit -m x", 'echo "$(cd /tmp; pwd)"\ngit commit -m x', "git switch nosuch && (true)\ngit commit -m x"):
    for e in (None, env): t(2, c, env=e, cwd=MAIN)
t(0, f"(cd {MAIN} && git log -1); git commit -m x"); t(0, "git switch -c harness/y && X=$(git commit -m x)", cwd=MAIN); t(2, f"cd {MAIN} && X=$(git commit -m x)")
# A branch counts only if the call really gets there. A switch that may fail does with `&&`: then the commit does not run either.
subprocess.run(["git", "-C", MAIN, "branch", "harness/old"], check=True); os.remove(os.path.join(MAIN, "README.md")); BACK = repo("back", "main"); subprocess.run(["git", "-C", BACK, "switch", "-qc", "harness/x"], check=True)
for c in ("git checkout README.md && git commit -am x", "git checkout . && git commit -am x", "git checkout HEAD~0 README.md && git commit -m x", "git checkout main README.md && git commit -m x", "git switch nosuch; git commit -m x", "git checkout nosuch\ngit commit -m x",
          "git switch nosuch || true && git commit -m x", "git switch nosuch && npm test; git commit -m x", "git switch v9 | cat && git commit -m x", "git checkout HEAD && git commit -m x", "git init && git commit -m x", f"git -C {WORK} checkout HEAD~0 && git commit -m x"):
    for e in (None, env): t(2, c, env=e, cwd=MAIN)
for c in ("git switch -c harness/old; git commit -m x", "git checkout -b harness/old\ngit commit -m x"): t(2, c, cwd=MAIN)
for c in ("git switch harness/old; git commit -m x", "git switch harness/old\ngit add -A\ngit commit -m x", "git switch nosuch && git add -A && git commit -m x", "git checkout nosuch && \n git commit -m x", "git switch nosuch || git switch -qc nosuch; git commit -m x",
          "git switch -qc harness/y; git commit -m x", "git checkout -B harness/old; git commit -m x", "git checkout --detach; git commit -m x", "git checkout HEAD~0; git commit -m x", "git switch -c harness/y main && git commit -m x", f"git -C {MAIN} switch -c harness/y && git -C {MAIN} commit -m x",
          "git switch --create=harness/y && git commit -m x", "git switch -charness/y && git commit -m x", "git switch main -c harness/y && git commit -m x", "git checkout --orphan=pages; git commit -m x"): t(0, c, cwd=MAIN)
for c in ("git switch - && git commit -m x", "git checkout -; git commit -m x", "git switch -C main && git commit -m x", "git checkout main -- && git commit -m x"): t(2, c, cwd=BACK)
t(0, "git checkout main README.md && git commit -m x", cwd=BACK)
t(2, "(cd ../back && git switch main) && cd ../back && git commit -m x", cwd=MAIN); t(2, "git switch main; cd ../back; git commit -m x", cwd=BACK)
os.mkdir(os.path.join(TMP, "plain"))
for d_ in (NEW, os.path.join(TMP, "plain"), os.path.join(MAIN, "src")):  # the first commit of a new repository
    for c in ("git init && git checkout -b main && git add -A && git commit -m x", "git init -b main; git commit -m x; git commit -m y"): t(0, c, cwd=d_)
CO = {**os.environ, "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "alias.co", "GIT_CONFIG_VALUE_0": "checkout"}
t(0, "git co harness/old; git commit -m x", cwd=MAIN, env=CO); t(2, "git co README.md; git commit -m x", cwd=MAIN, env=CO); t(2, "git config alias.co checkout && git commit -m x", cwd=MAIN)
t(2, "git ci -m x", cwd=MAIN, env={**os.environ, "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "alias.ci", "GIT_CONFIG_VALUE_0": "commit"})
print(f"commits on main: {bad - before} wrong")

# Without python3 the read-only agents are still kept from the usual changes.
miss += [c for c in change[:6] if run(c, env, "reviewer")[0] != 2]
for data in (b'{"tool_input":{"command":"git push',
             json.dumps({"tool_input": {"command": "echo '" + "x" * 2_000_000 + "'; git push"}}).encode()):
    r = subprocess.run(["/bin/sh", HOOK], input=data, capture_output=True)
    if r.returncode != 2: bad += 1; print("NG broken or huge input ->", r.returncode)
shutil.rmtree(d); shutil.rmtree(TMP)
print("hook:", "NG" if bad or miss else "ok", miss or "")
sys.exit(bool(bad or miss))
