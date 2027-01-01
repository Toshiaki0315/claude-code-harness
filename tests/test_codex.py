"""Check the files for Codex: they must agree with CLAUDE.md and .claude/, and allow no more.

Started by tests/run.sh. Codex itself is not needed: .rules files are Starlark, which reads
as Python here, and the hook command is run the way Codex runs it.
"""
import itertools, json, os, pathlib, re, subprocess, sys
SRC = pathlib.Path(__file__).resolve().parent.parent
W = pathlib.Path(os.environ["WORK"]) / "codex"; W.mkdir()
TYPES = ["rust", "typescript", "python", "tauri", "godot", "generic"]
total = bad = 0

def ok(label, value, detail=""):
    global total, bad
    total += 1
    if not value: bad += 1; print("NG:", label, detail)

def read(p): return p.read_text(encoding="utf-8")
def section(text, title): return re.search(rf"^## {title}\n(.*?)(?=^## |\Z)", text, re.S | re.M).group(1).strip()

def load_rules(path):
    """{decision: {"git push", ...}}, with every alternative written out."""
    out = {"allow": set(), "prompt": set(), "forbidden": set()}
    def prefix_rule(pattern, decision="allow", justification=None, match=(), not_match=()):
        words = [" ".join(w) for w in itertools.product(*[[p] if isinstance(p, str) else p for p in pattern])]
        hit = lambda c: any((c + " ").startswith(w + " ") for w in words)
        ok(f"examples of {words}", all(map(hit, match)) and not any(map(hit, not_match)))
        out[decision].update(words)
    exec(compile(read(path), str(path), "exec"), {"prefix_rule": prefix_rule})
    return out

def bash(entries): return {m.group(1) for m in (re.fullmatch(r"Bash\((.*):\*\)", e) for e in entries) if m}

for t in TYPES:
    r = subprocess.run([SRC / "create-new.sh", t, "--type", t, "--dir", W], capture_output=True, text=True)
    ok(f"{t}: created", r.returncode == 0, r.stderr); d = W / t
    perm = json.loads(read(d / ".claude/settings.json"))["permissions"]; rules = load_rules(d / ".codex/rules/harness.rules")
    ok(f"{t}: same commands forbidden", rules["forbidden"] == bash(perm["deny"]), rules["forbidden"] ^ bash(perm["deny"]))
    ok(f"{t}: everything to ask about is asked", bash(perm["ask"]) <= rules["prompt"], bash(perm["ask"]) - rules["prompt"])
    ok(f"{t}: nothing allowed beyond Claude Code", rules["allow"] <= bash(perm["allow"]), rules["allow"] - bash(perm["allow"]))
    ok(f"{t}: allow rules only where the sandbox is in the way", bool(rules["allow"]) == (t == "python"), rules["allow"])
    tracked = subprocess.run(["git", "-C", d, "ls-files", ".codex", ".agents", "AGENTS.md"], capture_output=True, text=True).stdout.split()
    ok(f"{t}: committed", len(tracked) == 12, tracked)

d = W / "rust"
agents, claude = read(d / "AGENTS.md"), read(d / "CLAUDE.md")
ok("same prohibitions", section(agents, "絶対禁止事項") == section(claude, "絶対禁止事項"))
ok("nothing to fill in", "{{" not in agents)

try: import tomllib
except ImportError: tomllib = None; print("skipped: TOML files (python3 is older than 3.11)")
for name in ("implementer", "tester", "reviewer", "requirements-verifier"):
    text = read(d / f".codex/agents/{name}.toml"); md = f".claude/agents/{name}.md"
    ok(f"{name}: points to {md}", md in text and (d / md).is_file())
    ok(f"{name}: same description", re.search(r"^description: (.*)$", read(d / md), re.M).group(1) in text)
    ok(f"{name}: known to AGENTS.md", f"`{name}`" in agents)
    if tomllib:
        a = tomllib.loads(text); ok(f"{name}: toml", a["name"] == name and set(a) == {"name", "description", "developer_instructions"})
if tomllib:
    c = tomllib.loads(read(d / ".codex/config.toml")); p = c["permissions"][c["default_permissions"]]
    # sandbox_mode would replace the permissions profile without a word.
    ok("config: a person approves", c["approval_policy"] == "on-request" and c["approvals_reviewer"] == "user" and "sandbox_mode" not in c)
    ok("config: no network", p["extends"] == ":workspace" and "network" not in p)
    # What Claude Code asks about before it edits is read-only here, and run-loop.sh knows the
    # same list. The sandbox protects .codex and .agents by itself.
    ask = json.loads(read(d / ".claude/settings.json"))["permissions"]["ask"]
    guarded = {m.group(1) for m in (re.fullmatch(r"Edit\(/(.*?)(?:/\*\*)?\)", e) for e in ask) if m} | {".claude"}
    ok("config: protected paths", p["filesystem"][":workspace_roots"] == {".git": "write", ".git/hooks": "read", ".git/config": "read", **{g: "read" for g in guarded - {".codex", ".agents"}}}, guarded)
    loop = re.search(r'^GUARDED="(.*?)"', read(d / "scripts/run-loop.sh"), re.S | re.M).group(1).split()
    ok("run-loop.sh: the same protected paths", set(loop) == guarded, set(loop) ^ guarded)
    scripts = {f"scripts/{p.name}" for p in (d / "scripts").glob("*.sh")}  # each of them runs without being asked about
    ok("every script of the harness is protected", len(scripts) > 2 and scripts <= guarded, scripts - guarded)

ok("requirements-verifier: runs the checks itself", "必ず自分で実行する" in read(d / ".codex/agents/requirements-verifier.toml"))
for name in ("dev-loop", "verify-only"):
    s = d / ".agents/skills" / name; text = read(s / "SKILL.md"); command = f".claude/commands/{name}.md"
    ok(f"{name}: skill", re.match(rf"---\nname: {name}\ndescription: .+\n---\n", text) and command in text and (d / command).is_file())
    ok(f"{name}: started by a person only", "allow_implicit_invocation: false" in read(s / "agents/openai.yaml") and "disable-model-invocation: true" in read(d / command))
    # Codex hands the whole conversation to an agent unless it is told not to.
    ok(f"{name}: agents start without the conversation", all("`fork_turns` に `none` を指定" in t for t in (text, agents)))
    ok(f"{name}: the verifier is not told the results", all("他の担当の実行結果・報告・評価を書かない" in t for t in (text, agents)))

h = json.loads(read(d / ".codex/hooks.json"))["hooks"]["PreToolUse"][0]
ok("hook: matches commands and edits", all(re.fullmatch(h["matcher"], x) for x in ("Bash", "apply_patch")))
def hook(cwd, tool, command, agent=None):
    data = {"tool_name": tool, "tool_input": {"command": command}, "cwd": str(cwd), **({"agent_type": agent} if agent else {})}
    return subprocess.run(["/bin/sh", "-c", h["hooks"][0]["command"]], cwd=cwd, input=json.dumps(data), capture_output=True, text=True).returncode
subprocess.run([SRC / "create-new.sh", "no git", "--no-git", "--dir", W], capture_output=True)
for where in (d, d / "src", W / "no git"):
    got = [hook(where, "Bash", "git push"), hook(where, "Bash", "cat .env"), hook(where, "Bash", "cargo test"),
           hook(where, "apply_patch", "+git push"), hook(where, "apply_patch", "+x", "reviewer")]
    ok(f"hook in {where.name}", got == [2, 2, 0, 0, 2], got)
ok("hook: a commit on main", hook(d, "Bash", "git commit -m x") == 2)

# The other hooks record for the dashboard. They must neither say nor stop anything.
subprocess.run(["git", "-C", d, "switch", "-qc", "harness/x"]); events = json.loads(read(d / ".codex/hooks.json"))["hooks"]
for where in (d, d / "src"):
    said = [subprocess.run(["/bin/sh", "-c", events[e][0]["hooks"][0]["command"]], cwd=where, capture_output=True, text=True, input=json.dumps(
        {"hook_event_name": e, "session_id": "s", "agent_id": "a", "agent_type": "tester", "tool_name": "Bash", "tool_input": {"command": "x"}})) for e in list(events)[1:]]
    ok(f"hook that records in {where.name}: silent", [(p.returncode, p.stdout, p.stderr) for p in said] == [(0, "", "")] * 4, said)
lines = [json.loads(x) for x in read(d / ".harness-logs/progress.jsonl").splitlines()]
ok("hooks that record", [(x["event"], x["ai"], x["role"]) for x in lines] == [(e, "codex", "tester") for e in ("SubagentStart", "SubagentStop", "PermissionRequest", "Stop")] * 2, lines)

print(f"[codex] passed={total - bad} failed={bad}"); sys.exit(bad > 0)
