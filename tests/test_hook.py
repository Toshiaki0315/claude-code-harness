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
]
ALLOW = [
    "git status", "git stash push", "git stash push -m wip", "git log --grep push", "git --no-pager log",
    'git commit -m "docs: never run git push here"', "git commit -m 'use `git push` later'",
    "git commit -m \"$(cat <<'EOF'\ndocs: explain\n\ngit push is done by a human\nEOF\n)\"",
    "cat > a.md <<'EOF'\ngit push\nEOF", "grep -rn 'git push' docs", "echo pushed", "gh pr view 3", "gh pr list",
    "git reset HEAD a.txt", "git clean -n", "npm test", "uv run pytest -k push", "uv add gitpython", "cargo test -- push", "git checkout -b harness/2026-12-30-push",
    "git add docs/git-push.md", "ls # git push", "",
]

TMP = os.path.realpath(tempfile.mkdtemp())
def repo(name, branch, commits=1):
    """A repository on this branch; without a name for the branch, on no branch at all."""
    d = os.path.join(TMP, name); g = ["git", "-C", d, "-c", "user.name=T", "-c", "user.email=t@example.com"]
    subprocess.run(["git", "init", "-q", d], check=True); subprocess.run([*g, "symbolic-ref", "HEAD", "refs/heads/" + (branch or "x")], check=True)
    for _ in range(commits): subprocess.run([*g, "commit", "-q", "--allow-empty", "-m", "x"], check=True)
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
for c in ["git -c alias.p=push p origin main", "git -c alias.x='!git push' x", "git config alias.p push", "git config --global alias.p '!git push'", "bash <<< 'git push origin main'", "bash <<<'git push'", "bash<<<'git push'", 'sh -s <<< "git push"', "cat <(git push origin main)", "cat <<<EOF\ngit push origin main", "tee >(git push)"]: t(2, c)
for c in ["gh pr -R o/r create", "gh pr --repo=o/r merge 3"]: t(2, c)
for c in ["gh pr -R o/r view 3", "gh pr diff 3 --name-only", "gh pr checks", "gh issue list --label create"]: t(0, c)
for c in ["git p", "git p origin main", "git sh1 main", "git -C /tmp p"]: t(2, c, env=ALIASES)
for c in ["git st", "git nosuch"]: t(0, c, env=ALIASES)
for c in ["git -c alias.s=status s", "git config alias.s status", "git config user.name", 'cat <<< "git push is forbidden"', "diff <(git log) <(git show)", "git -c core.pager=cat log", "git commit -m 'a <<< b'"]: t(0, c)
change = ["git add -A", "git commit -m x", "git switch main", "git checkout -- .", "git stash", "git stash pop", "git branch -D x", "git branch new", "git tag v1", "git restore .", "git -c a.b=c commit -m x", "bash -c 'git commit -m x'", "npm test && git add ."]
query = ["git status --short", "git diff main...HEAD", "git log -3", "git show HEAD", "git branch", "git branch -avv", "git branch --show-current", "git branch --contains HEAD", "git tag -l", "git stash list", "git worktree list", "git ls-files", "npm test", "npm run format", "echo 'git commit'"]
for a in ("reviewer", "requirements-verifier"):
    for c in change: t(2, c, agent=a)
    for c in query: t(0, c, agent=a)
for c in change: t(0, c); t(0, c, agent="implementer"); t(0, c, agent="tester")
print(f"aliases, here-strings and read-only agents: {bad - before} wrong")

# Codex: no reading of secrets, and no edits by the read-only agents. Without --codex,
# as in Claude Code, commands that mention .env are left to permissions.deny.
before = bad
secret = ["cat .env", "cat ./.env", "head -3 app/.env.local", "cat < .env", "cat <.env", "cp .env /tmp/x", "git add .env", "git show HEAD:.env", "bash -c 'cat .env'", "npm test && cat .env.production", 'echo "$(cat .env)"', "cat .env*", "cat ~/.ssh/id_rsa", "ls /Users/me/.ssh"]
harmless = ["cat .env.example", "cp .env.sample /tmp/x", "cat .envrc", "ls src/environment", "npm test", "cat docs/dotenv.md", "git commit -m 'ignore .env files'"]
patch = "*** Begin Patch\n*** Add File: a.md\n+git push, .env\n+git reset --hard\n*** End Patch"
for e in (None, env):
    for c in secret: t(2, c, env=e, args=["--codex"])
    for c in harmless if e is None else harmless[:-1]: t(0, c, env=e, args=["--codex"])
    for a in (None, "implementer", "tester"): t(0, patch, env=e, agent=a, tool="apply_patch", args=["--codex"])
    for a in ("reviewer", "requirements-verifier"): t(2, patch, env=e, agent=a, tool="apply_patch", args=["--codex"])
    t(2, "gh pr merge 3", env=e, args=["--codex"]); t(2, "git push", env=e, args=["--codex"]); t(0, "git status", env=e, args=["--codex"])
for c in secret: t(0, c)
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
