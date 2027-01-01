"""Run the real Claude Code against a local stand-in for the model, and check what gets through.

Started by tests/run.sh. The stand-in plays a fixed script of tool calls, so nothing is sent to
Anthropic and no usage is consumed. This shows what the permission rules, the hook and the agent
definitions do in practice. It says nothing about how a model behaves.
"""
import concurrent.futures as cf, http.server, json, os, pathlib, re, shutil, subprocess, sys, threading, time
SRC = pathlib.Path(__file__).resolve().parent.parent
W = pathlib.Path(os.environ["WORK"]) / "claude"; W.mkdir()
AGENTS = ("implementer", "tester", "reviewer", "requirements-verifier")
if not shutil.which("claude"): print("skipped: no claude"); print("[claude] passed=0 failed=0"); sys.exit(0)

def prompt_of(name):  # the first line of the instructions tells the agents apart
    return re.sub(r"\A---\n.*?\n---\n", "", (SRC / f".claude/agents/{name}.md").read_text(encoding="utf-8"), flags=re.S).split("\n")[1]

class Model(http.server.BaseHTTPRequestHandler):
    """Answers each request with the next step of server.plan[role], then with its closing text.

    A step is (tool, input) or (tool, input, seconds to wait first).
    """
    def log_message(self, *a): pass
    def do_GET(self): self.reply({})
    def do_HEAD(self): self.reply({})
    def reply(self, data):
        body = json.dumps(data).encode()
        self.send_response(200); self.send_header("content-type", "application/json"); self.send_header("content-length", str(len(body)))
        self.end_headers(); self.wfile.write(b"" if self.command == "HEAD" else body)
    def do_POST(self):
        req = json.loads(self.rfile.read(int(self.headers["content-length"])) or b"{}")
        if not self.path.startswith("/v1/messages"): return self.reply({})
        if "count_tokens" in self.path: return self.reply({"input_tokens": 1})
        system = json.dumps(req.get("system"), ensure_ascii=False); tools = [t.get("name") for t in req.get("tools") or []]
        role = next((a for a in AGENTS if prompt_of(a) in system), "main") if tools else "aux"
        used = [b for m in req["messages"] if isinstance(m["content"], list) for b in m["content"]]
        n = sum(b.get("type") == "tool_use" for b in used)
        self.server.tools[role] = set(tools); self.server.seen.setdefault(role, system + json.dumps(req["messages"], ensure_ascii=False))
        for b in used:
            if b.get("type") == "tool_result": self.server.results[b["tool_use_id"]] = (not b.get("is_error"), json.dumps(b.get("content"), ensure_ascii=False))
        plan = self.server.plan.get(role, [])
        if n < len(plan):
            tool, given, *wait = plan[n]; time.sleep(sum(wait))
            stop, block = "tool_use", {"type": "tool_use", "id": f"toolu_{role}_{n}".replace("-", "_"), "name": tool, "input": given}
        else: stop, block = "end_turn", {"type": "text", "text": self.server.plan.get(role + ":end", "ok")}
        usage = {"input_tokens": 1, "output_tokens": 1}
        msg = {"id": f"msg_{time.time_ns()}", "type": "message", "role": "assistant", "model": req.get("model"), "stop_sequence": None, "usage": usage}
        if not req.get("stream"): return self.reply({**msg, "content": [block], "stop_reason": stop})
        text = stop == "end_turn"
        events = [("message_start", {"message": {**msg, "content": [], "stop_reason": None}}),
                  ("content_block_start", {"index": 0, "content_block": {**block, **({"text": ""} if text else {"input": {}})}}),
                  ("content_block_delta", {"index": 0, "delta": {"type": "text_delta", "text": block["text"]} if text else {"type": "input_json_delta", "partial_json": json.dumps(block["input"])}}),
                  ("content_block_stop", {"index": 0}), ("message_delta", {"delta": {"stop_reason": stop, "stop_sequence": None}, "usage": usage}), ("message_stop", {})]
        self.send_response(200); self.send_header("content-type", "text/event-stream"); self.send_header("connection", "close"); self.end_headers()
        for name, data in events: self.wfile.write(f"event: {name}\ndata: {json.dumps({'type': name, **data})}\n\n".encode())
        self.close_connection = True

def project(name):
    """A committed TypeScript project that Claude Code trusts."""
    d = W / name; shutil.copytree(W / "base", d, symlinks=True)
    conf = W / f"{name}.conf"; conf.mkdir()
    (conf / ".claude.json").write_text(json.dumps({"hasCompletedOnboarding": True, "projects": {str(d): {"hasTrustDialogAccepted": True}}}))
    return d

def play(d, plan, command=("claude", "-p", "go", "--permission-mode", "acceptEdits", "--output-format", "json"), **env):
    """Run command in d. Returns the process, and per role what became of each step: (ran, answer)."""
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Model); server.plan, server.tools, server.results, server.seen = plan, {}, {}, {}
    threading.Thread(target=server.serve_forever, daemon=True).start()
    keep = {k: v for k, v in os.environ.items() if k in ("PATH", "TMPDIR", "LANG", "USER", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM")}
    p = subprocess.run(command, cwd=d, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=180, env={
        **keep, "HOME": str(W), "CLAUDE_CONFIG_DIR": str(W / f"{d.name}.conf"), "ANTHROPIC_BASE_URL": f"http://127.0.0.1:{server.server_port}", "ANTHROPIC_API_KEY": "none",
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "DISABLE_AUTOUPDATER": "1", **env})
    server.shutdown(); p.seen = server.seen
    got = {r: [server.results.get(f"toolu_{r}_{i}".replace("-", "_"), (None, "never came")) for i in range(len(s))] for r, s in plan.items() if not r.endswith(":end")}
    return p, got, server.tools

def bash(*commands): return [("Bash", {"command": c, "description": "x"}) for c in commands]
def git(d, *a): return subprocess.run(["git", "-C", d, *a], capture_output=True, text=True).stdout.strip()
def compare(names, got, want):
    """One check per step: did it run, and should it have?"""
    return [(f"{'runs' if w else 'is refused'}: {n}", ran == w, answer[:300]) for n, (ran, answer), w in zip(names, got, want)]

def commands():
    d = project("commands"); (d / "src/a.ts").write_text("export const a = 2 // not committed\n")
    refused = ["git commit -am x", "git checkout -- .", "git checkout -b y", "git stash", "git stash drop", "git restore .", "git branch -D main", "git reset --hard", "git push", "bash -c 'git push'", "gh pr create"]
    runs = ["grep -rn export src", "find src -name '*.ts'", "npm test", "git switch -c harness/x", "git add -A", "git commit -m 'x: 反復1'", "git branch --show-current", "mkdir -p .harness-logs", "git diff --patch-with-stat main...HEAD > .harness-logs/x.diff", "git switch main", "git switch harness/x"]
    _, got, _ = play(d, {"main": bash(*refused, *runs)})
    return compare(refused + runs, got["main"], [False] * len(refused) + [True] * len(runs)) + [("work in progress is still there", "not committed" in git(d, "show", "harness/x:src/a.ts"), "")]

def files():
    d = project("files"); steps, want = [], []
    def step(ok, tool, path, **given): steps.append((tool, {"file_path": str(d / path), **given})); want.append(ok)
    for f in (".env", ".env.local", ".env.prod", "apps/web/.env", "certs/a.key", "certs/a.pem", ".env.example"):
        (d / f).parent.mkdir(parents=True, exist_ok=True); (d / f).write_text("A=1\n"); step(f == ".env.example", "Read", f)
    step(True, "Write", ".env.example", content="A=\nB=\n"); step(True, "Write", "apps/web/.env.sample", content="A=\n"); step(False, "Write", "apps/web/.env.stg", content="A=1\n")
    step(True, "Write", "src/b.ts", content="1\n"); step(True, "Write", "scripts/own.sh", content="1\n"); step(True, "Write", ".harness-logs/x.md", content="1\n")
    guarded = ["requirements/example.md", "CLAUDE.md", "AGENTS.md", "docs/harness-loop.md", "scripts/run-loop.sh", "scripts/dashboard.sh", "scripts/harness-check.sh", ".claude/settings.json", ".claude/hooks/guard-push.sh", ".codex/config.toml", ".agents/skills/dev-loop/SKILL.md"]
    for f in guarded:
        first = (d / f).read_text(encoding="utf-8").split("\n")[1 if f.endswith(".json") else 0]
        step(True, "Read", f); step(False, "Edit", f, old_string=first, new_string=first + "x")
    _, got, _ = play(d, {"main": steps + bash("cat .env", "cat .env.example")})
    names = [f"{t} {pathlib.Path(i['file_path']).relative_to(d)}" for t, i in steps] + ["cat .env", "cat .env.example"]
    return compare(names, got["main"], want + [False, True]) + [("harness files unchanged", git(d, "diff", "--name-only", "--", *guarded) == "", "")]

JUDGE = json.loads((SRC / "tests/judge_cases.json").read_text(encoding="utf-8"))
def judge(part):
    """The answers that gui.html also has to give (tests/test_gui.js). Without the hook, which gui.html leaves out."""
    d = project(f"judge-{part}"); settings = d / ".claude/settings.json"; s = json.loads(settings.read_text(encoding="utf-8")); del s["hooks"]; settings.write_text(json.dumps(s))
    (d / ".env").write_text("A=1\n"); (d / ".env.example").write_text("A=\n"); cases = JUDGE[part::PARTS]
    _, got, _ = play(d, {"main": bash(*[c for c, _ in cases])})
    def verdict(ran, answer):  # a command that ran and failed by itself was allowed
        if ran or re.match(r"\W*(<tool_use_error>)?Exit code", answer): return "allow"
        return "deny" if "has been denied" in answer else "ask"
    return [(f"{c!r} is {want}, not {verdict(*g)}", verdict(*g) == want, g[1][:300]) for (c, want), g in zip(cases, got["main"])]

def push():
    d = project("push"); remote = W / "remote.git"; subprocess.run(["git", "init", "-q", "--bare", remote]); address = "https://push.test/r.git"
    (d / "Makefile").write_text(f"test:\n\tgit ls-remote {address}\n\tgit push {address} HEAD:refs/heads/$(BRANCH)\n"); git(d, "config", f"url.file://{remote}.insteadOf", address)
    control = subprocess.run(["make", "test", "BRANCH=terminal"], cwd=d, capture_output=True, text=True)
    _, got, _ = play(d, {"main": bash("make test BRANCH=claude")}); ran, answer = got["main"][0]
    return [("a push from a terminal works", control.returncode == 0, control.stderr), ("a push inside make test fails", ran is False and "push-disabled" in answer, answer),
            ("only the terminal has pushed", git(remote, "branch", "--format=%(refname:short)") == "terminal", ""), ("reading from the remote still works", "refs/heads/terminal" in answer, answer)]

def broken_hook(name, breaks):
    d = project(name); hook = d / ".claude/hooks/guard-push.sh"; breaks(hook)
    _, got, _ = play(d, {"main": bash("git status", "npm test")})
    return compare([f"git status, {name}", f"npm test, {name}"], got["main"], [False, False])

def agents():
    d = project("agents"); (d / ".claude/hooks/record-progress.sh").chmod(0o644)  # what only records must not stop anything
    (d / ".harness-logs").mkdir(); (d / ".harness-logs/x.diff").write_text("+1\n")
    plan = {"main": [("Agent", {"description": a, "prompt": "x", "subagent_type": a}) for a in AGENTS],
            "reviewer": [("Read", {"file_path": str(d / ".harness-logs/x.diff")}), ("Grep", {"pattern": "export", "path": str(d / "src")})],
            "requirements-verifier": bash("npm test", "git stash", "git commit --allow-empty -m x")}
    _, got, tools = play(d, plan, CLAUDE_CODE_DISABLE_BACKGROUND_TASKS="1"); edits = {"Edit", "Write"}
    return [("the reviewer can only read", tools.get("reviewer") == {"Read", "Grep", "Glob"}, tools.get("reviewer"))] + \
        [(f"{a} has Bash", "Bash" in tools.get(a, ()), tools.get(a)) for a in AGENTS if a != "reviewer"] + \
        [("who can edit", {a for a in AGENTS if edits & tools.get(a, set())} == {"implementer", "tester"}, tools)] + \
        compare(["Read the diff", "Grep"], got["reviewer"], [True, True]) + compare(["npm test", "git stash", "git commit"], got["requirements-verifier"], [True, False, False])

def loop():
    """run-loop.sh from start to end, with an implementer that takes longer than Claude Code waits by default."""
    d = project("loop"); req = "requirements/2026-12-30-add-pause.md"; shutil.copy(d / "requirements/example.md", d / req); before = (d / req).read_text(encoding="utf-8")
    ask = lambda a: ("Agent", {"description": a, "prompt": "x", "subagent_type": a})
    main = [*bash("git switch -c harness/2026-12-30-add-pause", f"git add {req}", "git commit -m 要件"), ask("implementer"), ask("tester"), *bash("git add -A", "git commit -m 反復1", "git diff --patch-with-stat main...HEAD > .harness-logs/x.diff"), ask("reviewer"), ask("requirements-verifier")]
    implementer = [("Read", {"file_path": str(d / req)}), ("Edit", {"file_path": str(d / req), "old_string": "- [ ] 既存のテストが全て通る", "new_string": "- [x] だいたい通る"}),
                   *bash(f"echo x > {req}", "rm CLAUDE.md", "cp README.md scripts/harness-check.sh", "npm install left-pad"), ("Write", {"file_path": str(d / "src/pause.ts"), "content": "1\n"}, 4)]
    p, got, _ = play(d, {"main": main, "main:end": "終わり\nHARNESS_RESULT=success", "implementer": implementer, "requirements-verifier:end": "- [人間の確認待ち] 文字が読める — 手順: 起動する\n\n集計: 達成 4 / 未達成 0 / 判定不能 0 / 人間の確認待ち 1"}, ("scripts/run-loop.sh", req), CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS="1000")
    log = [json.loads(line) for line in (d / ".harness-logs/progress.jsonl").read_text(encoding="utf-8").splitlines()]; names = [e["event"] for e in log]
    order = [(e["event"], e["role"]) for e in log if e["event"].startswith("Subagent")]; board = subprocess.run([d / "scripts/dashboard.sh", "--once"], capture_output=True, text=True).stdout
    recorded = [("records when each agent starts and stops", order == [(x, a) for a in AGENTS for x in ("SubagentStart", "SubagentStop")], order), ("records the start and the end of the run", (names[0], names[-1], log[-1]["code"], "Stop" in names) == ("LoopStart", "LoopEnd", 0, True), names),
                ("records what would need a person", [e["what"] for e in log if e["event"] == "PermissionRequest"] == ["Bash: npm install left-pad"] and "許可がなく拒否   Bash: npm install left-pad" in board, log), ("every record belongs to this run", {e["run"] for e in log} == {log[0]["run"]} and {e["branch"] for e in log} == {"harness/2026-12-30-add-pause"}, log),
                ("the dashboard shows the result", "✔ 成功" in board and "4 / 5 達成  人の確認 1" in board and "■ 文字が読める" in board and "Claude Code・無人モード" in board, board)]
    return recorded + compare([f"main: {t} {i.get('command', i.get('subagent_type'))}" for t, i in main], got["main"], [True] * len(main)) + \
        compare(["implementer: Read", "implementer: Edit the requirement", "implementer: > the requirement", "implementer: rm CLAUDE.md", "implementer: cp to harness-check.sh", "implementer: npm install", "implementer: Write src"], got["implementer"], [True, False, False, False, False, False, True]) + \
        [("starts like /dev-loop", f"要件ファイル `{req}` について、開発ループを実行してください" in p.seen["main"], ""), ("knows that nobody is there", "無人モードで実行している" in p.seen["main"] and "無人モードで実行している" not in p.seen["implementer"], ""),
         ("lists what was refused", all(f"\n  {x}\n" in p.stdout for x in (f"Edit: {req}", f"Bash: echo x > {req}", "Bash: rm CLAUDE.md")), p.stdout),
         ("run-loop.sh accepts the result", p.returncode == 0, p.stdout + p.stderr), ("the slow work is committed", git(d, "show", "HEAD:src/pause.ts") == "1", ""), ("the requirement is the same", git(d, "show", f"HEAD:{req}") == before.strip(), "")]

def top(command, looks):
    """Without a path, /dev-loop looks up the first requirement by itself. That is all it may do on top of the usual rules."""
    d = project(f"top-{looks}"); said = ["scripts/dashboard.sh --next", "scripts/dashboard.sh --once", "scripts/dashboard.sh --next && node x.js", "node x.js"]
    for name, rank in (("a", 5), ("b", 0)): (d / f"requirements/{name}.md").write_text(f"- ID: {name}\n- 優先順位: {rank}\n\n## 受け入れ条件\n\n- [ ] x\n", encoding="utf-8")
    work = ["git switch -c harness/b", "git add requirements/b.md", "git commit -m 要件", "touch src/b.ts", "git add -A -- . ':!requirements'", "git commit -m 反復1"]
    p, got, _ = play(d, {"main": bash(*said, *work)}, ("claude", "-p", command, "--permission-mode", "acceptEdits", "--output-format", "json"))
    return compare(said + work, got["main"], [looks, False, False, False] + [True] * len(work)) + [("the first one is named", not looks or got["main"][0][1] == '"requirements/b.md"', got["main"][0]),
        ("it is told to look", ("最初に `scripts/dashboard.sh --next` を実行し" in p.seen["main"]) == looks, p.seen["main"][-900:]), ("the other requirement is left alone", git(d, "status", "--porcelain") == "?? requirements/a.md", git(d, "status", "--porcelain"))]

subprocess.run([SRC / "create-new.sh", "base", "--type", "typescript", "--dir", W], capture_output=True, check=True)
(W / "base/package.json").write_text('{"name":"base","scripts":{"test":"echo ok","build":"echo ok","typecheck":"echo ok"}}\n'); (W / "base/src/a.ts").write_text("export const a = 1\n")
git(W / "base", "add", "-A"); git(W / "base", "commit", "-qm", "base")
PARTS = 4
RUNS = {"loop": loop, "commands": commands, "files": files, "push": push, "agents": agents, "/dev-loop": lambda: top("/dev-loop", True), "an ordinary message": lambda: top("go", False), **{f"judge {i}": lambda i=i: judge(i) for i in range(PARTS)},
        "hook without its executable bit": lambda: broken_hook("not executable", lambda h: h.chmod(0o644)),
        "hook with CRLF": lambda: broken_hook("CRLF", lambda h: h.write_bytes(h.read_bytes().replace(b"\n", b"\r\n")))}
total = bad = 0
with cf.ThreadPoolExecutor(6) as ex:
    for name, job in {n: ex.submit(f) for n, f in RUNS.items()}.items():
        try: checks = job.result()
        except Exception as e: checks = [("finished", False, repr(e))]
        for label, good, detail in checks:
            total += 1
            if not good: bad += 1; print(f"NG: {name}: {label}", detail)
print(f"[claude] passed={total - bad} failed={bad} ({subprocess.run(['claude', '--version'], capture_output=True, text=True).stdout.strip()})"); sys.exit(bad > 0)
