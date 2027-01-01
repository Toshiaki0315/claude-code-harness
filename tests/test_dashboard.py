"""Check scripts/dashboard.sh and the hook that feeds it (.claude/hooks/record-progress.sh).

Started by tests/run.sh. The records are written here, as the hook would write them; that Claude
Code really calls the hook is checked in tests/test_claude.py.
"""
import concurrent.futures as cf, contextlib, io, json, os, pathlib, re, select, shutil, signal, subprocess, sys, termios, time
SRC = pathlib.Path(__file__).resolve().parent.parent
W = pathlib.Path(os.environ["WORK"]) / "dashboard"; W.mkdir()
ROLES = ("implementer", "tester", "reviewer", "requirements-verifier"); RID = "2026-12-30-search"; WORK = "harness/" + RID
total = bad = 0

def ok(label, value, detail=""):
    global total, bad
    total += 1
    if not value: bad += 1; print("NG:", label, str(detail)[:1500])

def git(d, *a, ago=0):
    when = {"GIT_AUTHOR_DATE": f"@{int(time.time() - ago)} +0000", "GIT_COMMITTER_DATE": f"@{int(time.time() - ago)} +0000"}
    return subprocess.run(["git", "-C", d, *a], capture_output=True, text=True, check=True, env={**os.environ, **when}).stdout.strip()

BASES = {}
def project(name, status="未着手", title="タスクを検索できる", branch=None, commits=0, rid=RID, conditions=4):
    made = (status, title, rid, conditions)
    if made not in BASES: BASES[made] = base(W / f"base{len(BASES)}", *made)
    d = shutil.copytree(BASES[made], W / name)
    if branch is not None: git(d, "switch", "-qc", branch)
    for i in range(commits): git(d, "commit", "-q", "--allow-empty", "-m", f"x: 反復{i + 1} x")
    if branch is not None: os.utime(d / ".git/refs/heads" / branch, (time.time() - 80000,) * 2)  # a commit counts as a sign of life
    return d

def base(d, status, title, rid, conditions):
    (d / "requirements").mkdir(parents=True)
    for f in ("scripts/dashboard.sh", ".claude/hooks/record-progress.sh", "docs/harness-loop.md", "requirements/_template.md", "requirements/example.md"):
        (d / f).parent.mkdir(parents=True, exist_ok=True); shutil.copy2(SRC / f, d / f)
    (d / ".gitignore").write_text(".harness-logs/\n"); requirement(d, rid, title, status, conditions)
    git(d, "init", "-q", "-b", "main"); git(d, "add", "-A"); git(d, "commit", "-qm", "base", ago=90000); return d

def requirement(d, rid, title, status="未着手", conditions=4, rank=None, name=None, more=""):
    text = "".join(f"- [ ] 条件{i}\n      - 検証: {'手動: 見る' if i == 1 else 'テスト'}\n" for i in range(1, conditions + 1))
    ranked = "" if rank is None else f"- 優先順位: {rank}\n- 見積: M\n"
    (d / f"requirements/{name or rid}.md").write_text(f"# 要件: {title}\n\n- ID: {rid}\n- 作成日: 2026-12-30\n- 状態: {status}\n{ranked}{more}\n## 受け入れ条件\n\n<!-- - [ ] 例 -->\n{text}\n## 制約\n\n- [ ] 数えない\n", encoding="utf-8")

def record(d, *events, rid=RID, ai="claude"):
    """Append events: (seconds ago, name, more fields)."""
    log = d / ".harness-logs/progress.jsonl"; log.parent.mkdir(exist_ok=True)
    with open(log, "a", encoding="utf-8") as f:
        for ago, name, more in events:
            f.write(json.dumps({"at": time.time() - ago, "event": name, "ai": ai, "session": "s1", "branch": "harness/" + rid, "role": "", "agent": "", "run": "", "log": str(d / "logs/s1.jsonl"), **more}, ensure_ascii=False) + "\n")

def work(ago, *steps, **more):
    """The events of agents that work one after the other, the first `ago` seconds ago. (role, seconds or None if still at work, its counts)"""
    out = []
    for i, (role, took, *found) in enumerate(steps):
        who = {"role": role, "agent": f"a{ago}-{i}", **more}; out.append((ago, "SubagentStart", who))
        if took is not None: ago -= took; out.append((ago, "SubagentStop", {**who, **(found[0] if found else {})}))
    return out

I, T, R, V = ROLES
def check(good, no=0, unsure=0, person=0): return {"found": {"達成": good, "未達成": no, "判定不能": unsure, "人間の確認待ち": person}, "open": [["未達成", f"条件{i}"] for i in range(no)] + [["人間の確認待ち", "見た目"]] * person}
def review(high, mid, low): return {"found": {"高": high, "中": mid, "低": low}}
ALL_GOOD = [(I, 60), (T, 30), (R, 20, review(0, 0, 1)), (V, 20, check(3, person=1))]
ONE_OPEN = [(I, 60), (T, 30), (R, 20, review(0, 1, 0)), (V, 20, check(3, 1))]

CODE = re.search(r"<<'PY'\n(.*)\nPY\n", (SRC / "scripts/dashboard.sh").read_text(encoding="utf-8"), re.S).group(1)
CODE = compile(CODE[:CODE.rindex("\ntry:\n    main()")], "dashboard.sh", "exec")
def load(d, *args):
    """The functions of the dashboard, for this project."""
    ns, argv, out = {"__name__": "dashboard"}, sys.argv, sys.stdout
    class Out:  # the script sets the encoding of its output
        def reconfigure(self, **k): pass
    sys.argv, sys.stdout = ["-", str(d), *args], Out()
    try: exec(CODE, ns)
    finally: sys.argv, sys.stdout = argv, out
    return ns

def page(d, columns=140, rows=200):
    ns = load(d); return "\n".join(ns["draw"](ns["look"]("", False), columns, rows).text(False))

SEEN = {}
def remember(name, d, ns, v):
    """What the terminal says, for the comparison with gui.html at the end."""
    def entry(r):
        w = v["items"][r["id"]]; review = ns["last_of"](w, "reviewer") or {}; check = ns["last_of"](w, "requirements-verifier") or {}
        command = re.search(r"(?:git diff|scripts/run-loop\.sh|[/$]dev-loop) [^（]*", v["states"][r["id"]][4])
        return {"word": v["states"][r["id"]][2], "attempt": w["attempt"], "round": w["round"], "last": w["last"], "ai": w["ai"], "run": w["run"], "met": list(ns["met"](r, w)), "manual": r["manual"], "review": review.get("found"), "open": check.get("open") or [],
                "steps": [[s["role"], s["attempt"], s["round"], s["lost"], s["stop"] is None] for s in w["steps"]], "asking": [[e["role"], e["what"]] for e in w["asking"]], "command": command.group(0) if command else "",
                "count": [sum(s["role"] == x for s in w["steps"]) for x in ROLES], "time": [round(sum((s["stop"] or v["now"]) - s["start"] for s in w["steps"] if s["role"] == x), 1) for x in ROLES]}
    SEEN[name] = {"dir": str(d), "now": v["now"], "shown": v["req"]["id"], "limit": ns["round_limit"](), "todo": [r["path"] for r in ns["backlog"](v["reqs"], v["states"])], "all": {r["id"]: entry(r) for r in v["reqs"] if v["items"][r["id"]]["last"]}}

# ---------- the state of a requirement ----------

def touch(d, ago, name="s1.jsonl"):
    p = d / "logs" / name; p.parent.mkdir(parents=True, exist_ok=True); p.write_text("x"); os.utime(p, (time.time() - ago,) * 2)
def state(name, want, texts=(), events=(), without=(), ai="claude", after=None, **made):
    d = project(name.replace(" ", "-"), **{"branch": WORK, "commits": 1, **made})
    if events: record(d, *events, ai=ai)
    if after: after(d)
    ns = load(d); view = ns["look"]("", False); remember(name, d, ns, view); out, narrow = ("\n".join(ns["draw"](view, columns, 200).text(False)) for columns in (140, 76))
    ok(f"{name}: nothing is cut at 76 columns", "…" not in narrow.split("\n", 1)[1], narrow); line = next((l for l in out.split("\n") if l.startswith(" 状況")), "")
    ok(f"{name}: {want}", re.match(want, line[6:]), out)
    for t in texts: ok(f"{name}: {t}", re.search(t, out), out)
    for t in without: ok(f"{name}: not {t}", not re.search(t, out), out)
    return d

START, END = lambda ago, **m: (ago, "LoopStart", {"session": None, "run": "r1", "pid": os.getpid(), "host": os.uname().nodename, **m}), lambda ago, code: (ago, "LoopEnd", {"session": None, "run": "r1", "code": code})
STOP = lambda ago, **m: (ago, "Stop", {"left": 0, **m})
state("new", "○ 未着手", ["始める: /dev-loop requirements/" + RID, "0 / 1件 済み", "未着手 1", "·/4"], branch=None, commits=0)
state("branch only", "▶ 準備中", commits=0)
state("no records", "■ 記録なし", ["hook が動いていません"])
state("file says it runs", "■ 記録なし", branch=None, commits=0, status="実行中")
state("implementing", r"▶ 実行中  実装  経過 1分4\d秒", ["1回目（上限 5回）", "あと 4工程   実装 → テスト → レビュー → 要件照合", "うち 1件は、人が確かめる", "対話モード"], work(100, (I, None)))
state("between two agents", "▶ 実行中  進行役", ["あと 3工程   テスト → レビュー → 要件照合"], work(100, (I, 60)))
state("two at the same time", "▶ 実行中  レビュー・要件照合", ["あと 2工程   レビュー → 要件照合"], [*work(100, (I, 60), (T, 30)), *work(10, (R, None)), *work(9, (V, None))])
state("second round", "▶ 実行中  実装", ["2回目（上限 5回）", "↻ 要件照合の結果を受けて", "3 / 4 達成  未達成 1  前の結果", "✖ 条件0", "高 0   中 1   低 0   前の結果"], work(200, *ONE_OPEN, (I, None)))
def starts(ago, *roles): return [(ago, "SubagentStart", {"role": r, "agent": r}) for r in roles]
state("all at the same moment", "▶ 実行中  テスト・レビュー・要件照合・実装", ["1回目（上限 5回）"], starts(9, T, R, V, I), ["やり直し"])
state("tests before the first change", "▶ 実行中  実装", ["1回目（上限 5回）"], work(100, (T, 20), (I, None)), ["やり直し"])
state("a second implementer, nobody has looked yet", "▶ 実行中  実装", ["1回目（上限 5回）", "2回"], work(100, (I, 20), (I, None)), ["やり直し"])
state("back after the tests", "▶ 実行中  実装", ["2回目（上限 5回）", "↻ テストの結果を受けて"], work(100, (I, 20), (T, 20), (I, None)))
state("third round", "▶ 実行中  テスト", ["3回目（上限 5回）", "↻ レビューの結果を受けて"], work(200, (I, 20), (T, 20), (I, 20), (T, 20), (R, 20), (I, 20), (T, None)))
ASK = (20, "PermissionRequest", {"role": I, "agent": "a100-0", "what": "Bash: npm install x"})
state("asks", "■ 承認待ち", ["実装（2.秒前）: Bash: npm install x", "Claude Code の画面で答える", "要対応 1"], [*work(100, (I, None)), ASK], after=lambda d: touch(d, 21))
state("asks, then goes on", "▶ 実行中", [], [*work(100, (I, None)), ASK], ["承認待ち"], after=lambda d: touch(d, 5))
state("asks, then is done", "▶ 実行中", [], [*work(100, (I, None)), ASK, (10, "SubagentStop", {"role": I, "agent": "a100-0"})], after=lambda d: touch(d, 21))
state("asks before the first agent", "■ 承認待ち", ["進行役（2.秒前）: Bash: npm ci"], [(20, "PermissionRequest", {"what": "Bash: npm ci"})])
state("refused, nobody there", "▶ 実行中", ["許可がなく拒否   Bash: npm install x", "無人モード"], [START(101), *work(100, (I, None), run="r1"), (20, "PermissionRequest", {**ASK[2], "run": "r1"})])
state("asked before the first agent, which works now", "▶ 実行中  実装", [], [(60, "PermissionRequest", {"what": "Bash: npm ci"}), *work(50, (I, None))], ["承認待ち"])
state("asked between two agents, and the next one works", "▶ 実行中  テスト", [], [*work(100, (I, 20)), (70, "PermissionRequest", {"what": "Bash: npm ci"}), *work(60, (T, None))], ["承認待ち"])
state("two that begin one after the other", "▶ 実行中  テスト・実装", ["1回目（上限 5回）"], [*work(100, (T, None)), *work(80, (I, None))], ["中断"])
state("an agent that never came back", "■ 返事待ち", ["中断"], [*work(100, (I, None)), STOP(50)])
state("agents in the background", "▶ 実行中  実装", [], [*work(100, (I, None)), STOP(90, left=1)])
state("all met", "✔ 達成", ["人が確かめる条件を試し、差分を読んでから、プッシュする: git diff main..." + WORK, "1回で終了", "3 / 4 達成  人の確認 1", "見た目（人が確かめる）", "コミット +1件（プッシュ前）", "1 / 1件 済み", "所要 2分10秒"], [*work(140, *ALL_GOOD), STOP(10), STOP(2)])
state("one condition open", "■ 返事待ち", ["高と中は、直すまで終わりません"], [*work(140, *ONE_OPEN), STOP(1)], ["前の結果"])
state("changed after the check", "■ 返事待ち", [], [*work(200, *ALL_GOOD, (I, 20)), STOP(1)])
state("not every condition checked", "■ 返事待ち", ["報告にない条件 1"], [*work(200, (I, 60), (V, 20, check(3))), STOP(1)])
state("no numbers in the report", "■ 返事待ち", ["報告から数を読み取れません"], [*work(200, (I, 60), (V, 20, {"found": None, "open": []})), STOP(1)])
state("all met, but the review is not done with", "■ 返事待ち", ["高と中は、直すまで終わりません", "3 / 4 達成  人の確認 1"], [*work(200, (I, 60), (R, 20, review(0, 1, 0)), (V, 20, check(3, person=1))), STOP(1)])
state("conversation closed", "■ 止まっている", ["続きから進める: /dev-loop requirements/" + RID], [*work(140, *ONE_OPEN), STOP(9), (1, "SessionEnd", {"what": "other"})])
state("closed in the middle", "■ 止まっている", ["中断"], [*work(100, (I, None)), (1, "SessionEnd", {"what": "other"})])
state("usage limit", "✖ 途中で停止", ["利用枠の上限に達しました", "リセットされた後に、同じ会話で"], [*work(100, (I, 50)), (1, "StopFailure", {"what": "rate_limit"})])
state("only an agent failed", "▶ 実行中", ["中断"], [*work(100, (I, None)), (1, "StopFailure", {"what": "server_error", "role": I, "agent": "a100-0"})])
LOOP = [START(141), *work(140, *ALL_GOOD, run="r1"), STOP(9, run="r1")]
state("checked again", "▶ 再確認中", [], LOOP)
state("success", "✔ 成功", ["再確認も通りました", "終了コード 0"], [*LOOP, (8, "SessionEnd", {"run": "r1"}), END(1, 0)])
state("success, says the AI", "■ 要確認", ["確かめられていない条件が残っています", "✖ 条件0"], [START(141), *work(140, *ONE_OPEN, run="r1"), STOP(9, run="r1"), END(1, 0)])
state("gave up", "✖ 失敗", ["要件を満たせないまま"], [*LOOP, END(1, 2)]); state("unclear", "■ 要確認", [], [*LOOP, END(1, 3)]); state("mismatch", "✖ 再確認で失敗", ["実際の状態と合いません"], [*LOOP, END(1, 4)])
state("could not start", "✖ 途中で停止", ["理由は、実行したターミナルに"], [START(9), END(1, 1)])
state("ended before anything was done", "○ 未着手", ["始める: /dev-loop"], [START(9), END(1, 1)], ["停止"], branch=None, commits=0)
state("limit, nobody there", "✖ 途中で停止", ["利用枠の上限", "もう一度実行する: scripts/run-loop.sh requirements/" + RID], [START(101), *work(100, (I, 50), run="r1"), (3, "StopFailure", {"what": "rate_limit", "run": "r1"}), END(1, 1)])
state("just started, nobody there", "▶ 準備中  進行役  経過 2.秒", ["Claude Code・無人モード", "まだ始まっていません"], [START(20)], ["動きなし"])
state("just started, nobody there, codex", "▶ 準備中  進行役  経過 2.秒", ["Codex・無人モード"], [START(20)], ai="codex")
state("limit, after a run that failed", "✖ 途中で停止", ["利用枠の上限", "同じ会話で「続けて」と送る", "2回目の実行"], [START(301), *work(300, *ONE_OPEN, run="r1"), END(150, 2), *work(100, (I, 50), session="s2"), (1, "StopFailure", {"what": "rate_limit", "session": "s2"})])
gone = subprocess.Popen(["true"]); gone.wait()
state("killed", "✖ 途中で停止", ["ターミナルを閉じた、など"], [START(101, pid=gone.pid), *work(100, (I, None), run="r1")])
state("killed before anything was done", "○ 未着手", ["始める: /dev-loop"], [START(101, pid=gone.pid)], ["停止"], branch=None, commits=0)
state("runs on another machine", "▶ 実行中", [], [START(101, pid=gone.pid, host="elsewhere"), *work(100, (I, None), run="r1")])
state("silent", "■ 動きなし  経過", ["11分4.秒の間、記録が増えていません"], work(900, (I, None)), after=lambda d: touch(d, 700))
state("long command", "▶ 実行中", [], work(900, (I, None)), after=lambda d: touch(d, 500))
def last_seen(agent, ago):  # when the log of this agent last grew; that of the main session goes on
    def after(d): touch(d, 1); touch(d, ago, f"s1/subagents/agent-{agent}.jsonl")
    return after
state("interrupted, then the next agent", "▶ 実行中  テスト", ["実装 1回目 +50秒  中断"], [*work(900, (I, None)), *work(100, (T, None))], after=last_seen("a900-0", 850))
state("interrupted, then started again", "▶ 実行中  実装", ["実装 1回目 +50秒  中断", "実装 2回目 .*実行中", "1回目（上限 5回）"], [*work(300, (I, None)), *work(100, (I, None))], after=last_seen("a300-0", 250))
state("a long command next to another agent", "▶ 実行中  テスト・レビュー", ["テスト 1回目 .*実行中"], [*work(400, (I, 20), (T, None)), *work(370, (R, None))], ["中断"], after=last_seen("a380-1", 375))
state("nobody has finished looking", "▶ 実行中  実装", ["テスト 1回目 +50秒  中断", "1回目（上限 5回）"], [*work(1000, (I, 20), (T, None)), *work(100, (I, None))], ["やり直し"], after=last_seen("a980-1", 930))
state("second run", "▶ 実行中", ["2回目の実行", "1回目（上限 5回）", "2回"], [*work(300, *ONE_OPEN), STOP(150), *work(100, (I, None), session="s2")])
state("codex: an agent goes on", "▶ 実行中  実装", ["Codex・対話モード"], [*work(100, (I, None)), (50, "Stop", {})], ai="codex")
state("codex: one of two has finished", "▶ 実行中  要件照合", [], [(100, "SubagentStart", {"role": R, "agent": "r"}), (99, "SubagentStart", {"role": V, "agent": "v"}), (50, "Stop", {}), (40, "SubagentStop", {"role": R, "agent": "r"})], ai="codex")
state("codex: and finishes", "■ 返事待ち", ["所要 1分00秒"], [(100, "SubagentStart", {"role": I, "agent": "a"}), (50, "Stop", {}), (40, "SubagentStop", {"role": I, "agent": "a"})], ai="codex")
state("done by hand", "✔ 完了", [], status="完了"); state("put off", "– 保留", ["保留 1"], status="保留")
state("runs again", "▶ 実行中", [], work(100, (I, None)), status="完了")
def merge(*how, delete=False):
    def after(d):
        git(d, "switch", "-q", "main"); git(d, "merge", "-q", *how, WORK)
        if delete: git(d, "branch", "-D", WORK)
    return after
DONE = [*work(140, *ALL_GOOD), STOP(1)]
state("merged", "✔ 完了", ["マージ済み"], DONE, [r"コミット +\d"], after=merge("--no-ff", "-m", "Merge pull request #1 from me/" + WORK))
state("merged without a merge commit", "✔ 完了", ["マージ済み"], DONE, after=merge("--ff-only"))
state("merged, branch deleted", "✔ 完了", ["マージ済み"], work(5000, (I, 50)), after=merge("--no-ff", "-m", f"Merge branch '{WORK}'", delete=True))
state("nothing committed", "✔ 達成", ["コミット +0件  未コミット 1ファイル"], DONE, ["マージ済み"], commits=0, after=lambda d: (d / "new.txt").write_text("x"))
def pushed(d): git(d, "update-ref", "refs/remotes/origin/" + WORK, WORK)
state("pushed", "✔ 達成", ["プルリクエストを確かめて、マージする"], DONE, after=pushed)
def only_there(d): git(d, "switch", "-q", "main"); (d / f"requirements/{RID}.md").unlink(); git(d, "commit", "-qam", "x")
state("file only on the work branch", "■ 返事待ち", ["タスクを検索できる  " + RID, "3 / 4 達成"], [*work(140, *ONE_OPEN), STOP(1)], after=only_there)
def dropped(d): record(d, *work(50, (I, None)), rid="2026-12-29-dropped")
state("neither file nor branch are left", "✔ 達成", ["0 / 1件|1 / 1件"], DONE, ["dropped"], after=dropped)
def broken(d):
    with open(d / ".harness-logs/progress.jsonl", "a") as f: f.write('{"at": 1, "eve\n[]\n5\n{"at": "x", "event": "Stop"}\n{"event": "Stop"}\n{"at": 5, "event": "SubagentStart", "role": "x", "branch": "' + WORK + '"}\n')
state("half-written lines", "▶ 実行中", [], work(100, (I, None)), after=broken)

def noted(d): (d / ".harness-logs").mkdir(); (d / f".harness-logs/{RID}.md").write_text("- 反復1\n", encoding="utf-8")
state("only a note", "■ 記録なし", branch=None, commits=0, after=noted)
def sorted_since(d): requirement(d, RID, "x", rank=3); requirement(d, "2026-12-31-new", "新しい", rank=1); (d / "new.txt").write_text("x")
state("requirements do not count as uncommitted", "✔ 達成", ["コミット +0件  未コミット 1ファイル"], DONE, commits=0, after=sorted_since)

# ---------- numbers ----------

d = project("numbers", branch=WORK); requirement(d, "2026-12-29-old", "前の要件", "完了", 2)
for rid, n in ((RID, 3), ("2026-12-29-old", 2)): record(d, *[e for i in range(n) for e in work(9000 - 1000 * i, (I, 100 + i), (T, 50), (R, 30, review(1, 0, 0)), (V, 20, check(3 - i % 2, 1)))], rid=rid)
ns = load(d); remember("numbers", d, ns, ns["look"]("", False)); out = page(d); row = lambda start: re.sub(r"[█░▏▎▍▌▋▊▉ ]+", " ", next((l for l in out.split("\n") if start in l[8:]), ""))
ok("count and time of a step", "3回 1分42秒 5分03秒" in row("🔨 実装"), out); ok("another step", "3回 20秒 1分00秒" in row("📋 要件照合"), out)
ok("a line for each requirement", "3 3 3 3 3/4 10分03秒" in row(RID + " タスク") and "2 2 2 2 2/3 6分41秒" in row("2026-12-29-old"), out)
ok("the sum", "5 5 5 5 16分44秒" in row("  合計  "), out); ok("share that is done", "1 / 2件 済み" in out, out)
d = project("nothing-yet"); requirement(d, "2026-12-29-old", "前の要件"); ok("no sum before the first agent", "  合計  " not in page(d) and "0 / 2件 済み" in page(d), page(d))

# ---------- layout: nothing overlaps or leaves the window ----------

d = project("wide", title="とても長い題名" * 12, commits=3); (d / "a.txt").write_text("x")
record(d, *[e for i in range(12) for e in work(400000 - 20000 * i, (I, 9000), (T, 3600), (R, 1, review(12, 34, 567)), (V, 1, check(100, 12, 3, 4)))], *work(100, (T, None)), (20, "PermissionRequest", {"role": T, "agent": "a100-0", "what": "Bash: " + "長いコマンド " * 30}))
for i in range(14): requirement(d, f"2026-11-{i + 10}-a-requirement-with-a-very-long-name", "題名" * i, ("未着手", "保留", "完了")[i % 3])
for n in (6, 12):  # as many rounds as the project wants
    shutil.copytree(W / "wide", W / f"limit-{n}"); p = W / f"limit-{n}/docs/harness-loop.md"; p.write_text(re.sub(r"(反復が \**)5回", rf"\g<1>{n}回", p.read_text(encoding="utf-8")), encoding="utf-8")
    ok(f"limit {n}", all(t in page(W / f"limit-{n}", 80) for t in (f"（上限 {n}回）", "直近", "合計の時間")), page(W / f"limit-{n}", 80))
for name in ("wide", "limit-6", "limit-12", "asks", "success", "new", "second-round", "usage-limit"):
    ns = load(W / name); view = {**ns["look"]("", False), "live": True, "pulse": "▁" * 24}; worst = []; remember("layout: " + name, W / name, ns, view)
    for columns in (*range(40, 141, 7), 80, 96, 140):
        for rows in (5, 14, 24, 32, 50):
            p = ns["draw"](view, columns, rows)
            if len(p.lines) > rows: worst.append((columns, rows, "too high", len(p.lines)))
            if re.search(r"[█░▏▎▍▌▋▊▉]\d", "\n".join(p.text(False))): worst.append((columns, rows, "a number touches a bar"))
            for cells in p.lines:
                at = 0
                for column, text, _ in sorted(cells, key=lambda c: c[0]):
                    if column < at or column + ns["width"](text) > columns: worst.append((columns, rows, column, at, text))
                    at = column + ns["width"](text)
    ok(f"layout: {name}", not worst, worst[:5])
ns = load(W / "wide"); lines = "\n".join(ns["draw"](ns["look"]("", False), 80, 24).text(False))
ok("80x24 shows every part", all(re.search("^ " + t, lines, re.M) for t in ("要件", "状況", "反復", "工程", "残り", "全体")) and "ほか 1" in lines, lines)

# ---------- the script itself ----------

def script(d, *args, **env): return subprocess.run([d / "scripts/dashboard.sh", *args], cwd=d, capture_output=True, text=True, stdin=subprocess.DEVNULL, env={**os.environ, "COLUMNS": "100", **env})
def files(d): return {str(p): (p.lstat().st_mtime_ns, p.lstat().st_size) for p in d.rglob("*")}
d = project("evil", title="\x1b[2J\x1b]0;x\x07赤\u202e", commits=1)
record(d, *work(100, (I, 50), (V, 20, {"found": {"達成": 0, "未達成": 1}, "open": [["未達成", "\x1b[31m条件\r\n"]]})), (9, "PermissionRequest", {"what": "Bash: \x1b[2Jrm"})); before = files(d)
p = script(d, "--once"); ok("--once", p.returncode == 0 and "赤" in p.stdout and not p.stderr, p.stdout + p.stderr); ok("texts cannot act on the terminal", not re.search("[\x00-\x09\x0b-\x1f\u202e]", p.stdout), repr(p.stdout))
ok("nothing is written", files(d) == before, set(files(d).items()) ^ set(before.items())); ok("other locale", script(d, "--once", LC_ALL="C").stdout[:200] == p.stdout[:200] or "赤" in script(d, "--once", LC_ALL="C").stdout, "")
ok("a chosen requirement", RID in script(d, f"requirements/{RID}.md").stdout and RID in script(d, str(d / f"requirements/{RID}.md")).stdout); p = script(d, "requirements/example.md"); ok("not a requirement", p.returncode == 1 and "要件ファイルではありません" in p.stderr, p.stderr)
p = script(d, "--fast"); ok("unknown option", p.returncode == 1 and "--fast" in p.stderr, p.stderr); p = script(d, "--help"); ok("--help", p.returncode == 0 and "q で終了" in p.stdout and "set -eu" not in p.stdout, p.stdout)
e = W / "empty"; (e / "scripts").mkdir(parents=True); shutil.copy2(SRC / "scripts/dashboard.sh", e / "scripts"); p = script(e, "--once"); ok("no repository, no requirement", p.returncode == 0 and "要件がまだありません" in p.stdout and not p.stderr, p.stdout + p.stderr)

# In place of the user's shell: it owns the terminal, waits, and looks at what is left behind.
SHELL = """import fcntl, os, signal, struct, subprocess, sys, termios
os.setsid(); fcntl.ioctl(0, termios.TIOCSCTTY, 0); fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack('HHHH', 30, 100, 0, 0))
look = lambda: [x & ~0x20000000 if i == 3 and sys.platform == 'darwin' else x for i, x in enumerate(termios.tcgetattr(0))]  # PENDIN goes away with the next key
before = look(); signal.signal(signal.SIGINT, lambda *a: None); p = subprocess.Popen(sys.argv[1:])
signal.signal(signal.SIGTERM, lambda *a: p.terminate()); rc = p.wait(); print('END', rc, look() == before, flush=True); sys.stdin.read(1)"""
def live(d, how):
    """Run it in a terminal of its own and end it. Returns what the terminal got."""
    m, s = os.openpty(); out, begin, done = b"", time.time(), False
    p = subprocess.Popen([sys.executable, "-I", "-c", SHELL, d / "scripts/dashboard.sh"], stdin=s, stdout=s, stderr=s, env={**os.environ, "TERM": "xterm-256color"}); os.close(s)
    while b"END" not in out and time.time() - begin < 20:
        if select.select([m], [], [], .05)[0]: out += os.read(m, 65536)
        if not done and out.count(b"\x1b[?2026l") > 1: done = True; how(p, m)
    p.kill(); p.wait(); os.close(m); return out.decode("utf-8", "replace")
with cf.ThreadPoolExecutor(4) as ex:
    runs = {"q": ex.submit(live, d, lambda p, m: os.write(m, b"q")), "Ctrl-C": ex.submit(live, d, lambda p, m: os.write(m, b"\x03")), "SIGTERM": ex.submit(live, d, lambda p, m: p.send_signal(signal.SIGTERM))}
    for name, job in runs.items():
        out = job.result(); ok(f"{name} ends it, and the terminal is as before", out.count("要件") > 3 and out.rstrip().endswith("\x1b[?7h\x1b[?25h\x1b[?1049lEND 0 True"), repr(out[-300:]))
ok("nothing is written while it runs", files(d) == before, set(files(d).items()) ^ set(before.items()))

# ---------- --next: what the loop takes when nobody names a requirement ----------

def following(d):
    """What --next would say: the ID it picks, or else its exit status or message. Without a process of its own."""
    ns, out, err = load(d), io.StringIO(), io.StringIO()
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err): ns["next_up"]()
    except SystemExit as e: return e.code
    return re.fullmatch(r"requirements/(.*)\.md\n", out.getvalue())[1]
def backlog(name, *reqs, **more):
    d = project(name, status="完了", **more)
    for rid, rank, *rest in reqs: requirement(d, rid, rid, rank=rank, **(rest[0] if rest else {}))
    return d
def same_page(name, d): ns = load(d); remember("--next: " + name, d, ns, ns["look"]("", False))
def refused(name, *want, **how):
    """The first one cannot be started. It says why, and never takes the second one instead."""
    got = following(backlog(name, ("a", 1, how), ("b", 2))); ok(f"--next: {name}", isinstance(got, str) and "まだ始められません: requirements/a.md" in got and all(w in got for w in want), got)

# The order: taken from the top until nothing is left. Where the line is there twice, the last one counts.
ranks = {"e-none": None, "d-word": "未定", "c-seven": "0\n- 優先順位: 7", "b-two": "２（急ぎ）", "a-ten": "10", "f-two": "2", "g-half": "1.5", "h-held": "0", "i-made": "0"}
d = backlog("order", *[(rid, rank, {"status": {"h": "保留", "i": "完了"}.get(rid[0], "未着手")}) for rid, rank in ranks.items()]); got = []; same_page("order", shutil.copytree(d, W / "order-before"))
while len(got) < 9 and isinstance(following(d), str): got.append(following(d)); requirement(d, got[-1], "x", "完了")
ok("--next: smallest first, then by name, undecided ones last", got == ["g-half", "b-two", "f-two", "c-seven", "a-ten", "d-word", "e-none"] and following(d) == 2, (got, following(d)))

refused("blanks are left", "{{...}} が、2か所", more="- {{x}}\n- ${{ secrets.X }} {{y}}\n<!-- {{z}} -->\n"); refused("no conditions", "受け入れ条件が無い", conditions=0)
d = backlog("bad names", ("b", 2))
for i, (line, want) in enumerate({"- ID: ログイン": "使えない: ログイン", "- ID: a b": "使えない: a b", "- ID: a..b": "使えない", "- ID: a.lock": "使えない", "- ID: -a": "使えない", "- ID:": "（なし）", "": "（なし）", "- ID: b": "ほかにもある: requirements/b.md"}.items()):
    requirement(d, "b2" if want.startswith("ほか") else "a", "x", rank=1, name="a"); p = d / "requirements/a.md"; p.write_text(re.sub(r"^- ID: .*$", line, p.read_text(encoding="utf-8"), flags=re.M), encoding="utf-8")
    got = following(d); same_page(repr(line), shutil.copytree(d, W / f"name-{i}")); ok(f"--next: the name {line!r}", isinstance(got, str) and "requirements/a.md" in got and want in got, got)

# An unfinished one comes first while its work branch is checked out. Somebody who has left it wants something else.
for name, want, events in (("goes on", RID, [*work(140, *ONE_OPEN), STOP(9)]), ("failed", RID, [*LOOP, END(1, 2)]), ("is done", "b", DONE), ("succeeded", "b", [*LOOP, END(1, 0)]), ("no record", RID, [])):
    d = project(f"next-{name}", branch=WORK, commits=1); requirement(d, "b", "b", rank=1); record(d, *events); ok(f"--next: on the work branch, {name}", following(d) == want, following(d))
    git(d, "switch", "-q", "main"); ok(f"--next: left it, {name}", following(d) == "b", following(d))
for name, want, events in (("at work", "実行中の要件があります: requirements/" + RID, [START(9)]), ("killed", RID, [START(9, pid=gone.pid)]), ("stopped before it began", RID, [START(9), END(1, 1)]), ("gave up", "b", [START(9), END(1, 2)]), ("at work in a terminal", "b", work(9, (I, None)))):
    d = project(f"first-{name}"); requirement(d, RID, "x", rank=0); requirement(d, "b", "b", rank=1); record(d, *events); ok(f"--next: the first one is {name}", want in str(following(d)), following(d))

d = backlog("script", ("a", 1)); before = files(d); p = script(d, "--next"); ok("--next prints the path and nothing else", (p.returncode, p.stdout, p.stderr) == (0, "requirements/a.md\n", ""), p)
requirement(d, "a", "a", "保留"); p = script(d, "--next"); ok("--next: nothing is left", (p.returncode, p.stdout) == (2, "") and "未着手の要件はありません" in p.stderr, p)
requirement(d, "a", "a", conditions=0); p = script(d, "--next"); ok("--next: not ready", (p.returncode, p.stdout) == (1, "") and "受け入れ条件が無い" in p.stderr and "Traceback" not in p.stderr, p)
p = script(d, "--next", "--once"); ok("--next stands alone", p.returncode == 1 and "一緒には使えません" in p.stderr, p.stderr); ok("--next writes nothing", files(d).keys() == before.keys(), files(d).keys() ^ before.keys())
for name, reqs in (("the first one", [("b", 2), ("a", 1)]), ("by name", [("b", None), ("a", None)])): out = page(backlog(name, *reqs)); ok(f"the picture begins with {name}", re.search(r"^ 要件 +a  a", out, re.M), out)

# ---------- gui.html shows the same record ----------

# Its own functions, with the folder of a project in place of the one that a browser hands over. Whoever asks for more than reading gets an error.
READER = r"""
const fs = require("fs"), path = require("path"), vm = require("vm"), script = fs.readFileSync(process.argv[1], "utf8").match(/<script>([\s\S]*)<\/script>/)[1];
const part = (from, to) => { const a = script.indexOf(from), b = script.indexOf(to); if (a < 0 || b < a) throw new Error("not found: " + from); return script.slice(a, b); };
const g = vm.createContext({}); vm.runInContext(part("/* ---------- 画面に触れない処理（ここから", "/* ---------- 画面に触れない処理（ここまで") + part("var CHECK_EVERY", "/* 変わった所だけを描き直す"), g);
function find(dir, name, folder) {
  const p = path.join(dir, name), wrong = !fs.existsSync(p) ? "NotFoundError" : fs.statSync(p).isDirectory() !== folder ? "TypeMismatchError" : "";
  if (wrong) throw Object.assign(new Error(p), { name: wrong }); return p;
}
const file = p => ({ kind: "file", name: path.basename(p), getFile: async () => { const s = fs.statSync(p); return { lastModified: s.mtimeMs, size: s.size, text: async () => fs.readFileSync(p, "utf8") }; } });
const folder = p => ({ kind: "directory", name: path.basename(p), getDirectoryHandle: async n => folder(find(p, n, true)), getFileHandle: async n => file(find(p, n, false)),
  async *values() { for (const n of fs.readdirSync(p)) yield fs.statSync(path.join(p, n)).isDirectory() ? folder(path.join(p, n)) : file(path.join(p, n)); } });
(async () => {
  const out = { spans: JSON.parse(process.argv[2]).map(g.spanText) };
  for (const [name, dir] of Object.entries(JSON.parse(fs.readFileSync(0, "utf8")))) {
    const v = g.describeProject(await g.readProject({ dir: folder(dir), cache: {} })), all = {};
    for (const q of v.reqs.concat(v.away)) if (q.loop) {
      const w = q.loop, m = g.metOf(q, w), review = g.lastOf(w, "reviewer");
      all[q.id] = { word: q.now.word, attempt: w.attempt, round: w.round, last: w.last, ai: w.ai, run: w.run, met: [m.good, m.total], manual: q.manual, review: review && review.found, open: m.step ? m.step.open : [],
        steps: w.steps.map(s => [s.role, s.attempt, s.round, s.lost, s.stop === null]), command: q.now.cmd, count: g.ROLES.map(r => g.stageOf(w, r).count), time: g.ROLES.map(r => g.stageOf(w, r).time), unsure: w.steps.some(s => s.unsure), asking: w.asking.map(a => [a.role, a.what]) };
    }
    out[name] = { shown: v.board && v.board.last, limit: v.board && v.board.limit, live: v.live, todo: g.backlogOf(v).todo.map(q => q.path), all };
  }
  console.log(JSON.stringify(out));
})();"""
# A browser sees neither the logs of the AI, nor the programs that run, nor which branch has been merged. It says so instead of guessing.
OTHER = {"asks": "実行中", "layout: asks": "実行中", "layout: wide": "実行中", "layout: limit-6": "実行中", "layout: limit-12": "実行中", "asks before the first agent": "準備中", "silent": "実行中", "killed": "実行中", "killed before anything was done": "準備中", "merged": "達成", "merged without a merge commit": "達成", "merged, branch deleted": "動きなし"}
UNSURE = {"interrupted, then the next agent", "interrupted, then started again", "nobody has finished looking", "closed in the middle", "an agent that never came back"}  # it does not know when they stopped
if not shutil.which("node"): print("skipped: no node (gui.html next to the dashboard)")
else:
    spans = [0, 59.9, 60, 3599, 3600, 86399, 86400, 1e6]; p = subprocess.run(["node", "-e", READER, SRC / "gui.html", json.dumps(spans)], input=json.dumps({n: s["dir"] for n, s in SEEN.items()}), capture_output=True, text=True)
    gui = json.loads(p.stdout) if p.returncode == 0 else {}; ok("gui.html reads every project", gui, p.stderr)
    if gui: ok("gui: how a time is written", gui["spans"] == [load(d)["span"](s) for s in spans], gui["spans"])
    ok("gui: enough to compare", sum(len(s["all"]) for s in SEEN.values()) > 60, len(SEEN)); ok("gui: the exceptions are in use", set(OTHER) | UNSURE <= set(SEEN), (set(OTHER) | UNSURE) - set(SEEN))
    for name, s in SEEN.items() if gui else ():
        b = gui[name]; ok(f"gui: {name}: the same backlog", b["todo"] == s["todo"] or name in OTHER, (b["todo"], s["todo"]))
        ok(f"gui: {name}: the same requirements", b["all"].keys() == s["all"].keys() and (not s["all"] or (b["shown"], b["limit"], b["live"]) == (s["shown"], s["limit"], None)), b)
        for rid, want in s["all"].items():
            got = {**b["all"][rid]}; got["time"] = [round(t["base"] + t["open"] * s["now"], 1) for t in got["time"]]; unsure = got.pop("unsure"); want = {**want, "word": OTHER.get(name, want["word"])}
            if name in OTHER: want["command"] = got["command"]
            if unsure: want["time"] = got["time"]
            if name.endswith("file only on the work branch"): want.update(met=got["met"], manual=0)
            ok(f"gui: {name}: {rid}", got == want, {k: (got[k], want.get(k)) for k in got if got[k] != want.get(k)}); ok(f"gui: {name}: knows what it does not know", unsure == (name in UNSURE), unsure)

# ---------- the hook ----------

d = project("hook", branch=WORK); log = d / ".harness-logs/progress.jsonl"
def hook(data, *args, where=d, **env):
    p = subprocess.run([where / ".claude/hooks/record-progress.sh", *args], input=data if isinstance(data, str) else json.dumps(data), capture_output=True, text=True, env={**os.environ, **env}); return p.returncode, p.stdout + p.stderr
def last(data, *args, **env): got = hook(data, *args, **env); return {**json.loads(log.read_text(encoding="utf-8").split("\n")[-2]), "got": got}
def stop(role, text, **more): return {"hook_event_name": "SubagentStop", "agent_type": role, "agent_id": "a1", "session_id": "s1", "transcript_path": "/x/s1.jsonl", "last_assistant_message": text, **more}
quiet = [hook(x) for x in ("", "not json", "[]", "{}", {"hook_event_name": "SubagentStart", "agent_type": "Explore"}, {"hook_event_name": "Stop", "background_tasks": None})]
ok("never says anything, never fails", set(quiet) == {(0, "")}, quiet); ok("other agents are not recorded", log.read_text(encoding="utf-8").count("\n") == 1)
e = last({"hook_event_name": "SubagentStart", "agent_type": I, "agent_id": "a1", "session_id": "s1", "transcript_path": "/x/s1.jsonl"}, HARNESS_RUN="r9")
ok("a start", (e["event"], e["role"], e["agent"], e["session"], e["branch"], e["ai"], e["run"], e["log"], e["got"]) == ("SubagentStart", I, "a1", "s1", WORK, "claude", "r9", "/x/s1.jsonl", (0, "")) and abs(e["at"] - time.time()) < 30, e)
e = last(stop(V, "- [達成] A — 根拠: 秘密の中身\n- **[未達成]** Bが動く — 根拠: 足りない\n- [人間の確認待ち] C - 実装: a\n\n集計: 達成 1 / 未達成 1 / 判定不能 0 / 人間の確認待ち 1"), "--codex")
ok("what the verifier found", e["found"] == {"達成": 1, "未達成": 1, "判定不能": 0, "人間の確認待ち": 1} and e["open"] == [["未達成", "Bが動く"], ["人間の確認待ち", "C"]] and e["ai"] == "codex", e); ok("the report itself is not kept", "秘密" not in log.read_text(encoding="utf-8"))
for text, want in (("- [高] a:1 — x\n- **[中]** b:2 — y\n[低] c", [1, 1, 1]), ("## 高\n- a\n## 中\n指摘なし。\n## 低\n1. b\n2. c", [1, 0, 2]), ("## 高・中・低の指摘\n- 観点\n\n指摘なし", [0, 0, 0]), ("指摘はありません。", [0, 0, 0])): e = last(stop(R, text)); ok(f"review: {text!r}", e["found"] == dict(zip("高中低", want)), e)
ok("a review without a result", last(stop(R, "だいたい良い"))["found"] is None); ok("a check without a result", last(stop(V, "全部よさそう"))["found"] is None)
t = W / "agent.jsonl"; t.write_text(json.dumps({"message": {"content": "SubagentHandback"}}) + "\n" + json.dumps({"message": {"content": [{"type": "tool_use", "name": "SubagentHandback", "input": {"message": "集計: 達成 7 / 未達成 0"}}]}}, ensure_ascii=False) + "\n", encoding="utf-8")
ok("a report handed over by a tool", last(stop(V, "渡しました", agent_transcript_path=str(t)))["found"] == {"達成": 7, "未達成": 0})
e = last({"hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": {"command": "npm install x\nsecond line " + "y" * 300}, "agent_type": I, "agent_id": "a1"}); ok("only the first line of a command", e["what"] == "Bash: npm install x", e)
e = last({"hook_event_name": "Stop", "background_tasks": [{"id": 1, "type": "shell", "command": "npm run dev"}, {"id": 2, "agent_type": "tester"}]}); ok("a server is not an agent", e["left"] == 1, e)
n = log.read_text(encoding="utf-8").count("\n"); long = "\n".join(f"- [未達成] 条件{i} " + "長" * 200 for i in range(40)) + "\n集計: 達成 0 / 未達成 40"
with cf.ThreadPoolExecutor(8) as ex: list(ex.map(lambda i: hook(stop(V, long)), range(16)))
new = [json.loads(l) for l in log.read_text(encoding="utf-8").splitlines()[n:]]; ok("many at once", len(new) == 16 and all(e["found"]["未達成"] == 40 and len(e["open"]) == 9 for e in new), len(new))
git(d, "switch", "-q", "main"); n = log.read_text(encoding="utf-8").count("\n"); hook({"hook_event_name": "Stop", "session_id": "s1"}); hook({"hook_event_name": "PermissionRequest", "tool_name": "Bash"}); ok("an ordinary conversation is not recorded", log.read_text(encoding="utf-8").count("\n") == n)
bare = W / "bin"; bare.mkdir(); [os.symlink(shutil.which(x), bare / x) for x in ("sh", "cat", "git")]; ok("no python3", hook(stop(R, "x"), PATH=str(bare)) == (0, ""))
log.unlink(); log.parent.rmdir(); log.parent.write_text("in the way"); ok("cannot write", hook(stop(R, "x")) == (0, ""))

print(f"[dashboard] passed={total - bad} failed={bad}"); sys.exit(bad > 0)
