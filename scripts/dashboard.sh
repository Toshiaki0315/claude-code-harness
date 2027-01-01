#!/bin/sh
# 開発ループの今の状態を、1つの画面にまとめて表示する（1秒ごとに更新。q で終了）。
# 使い方: scripts/dashboard.sh [--once] [requirements/<要件ファイル>.md]
#   --once を付けると、今の状態を1回だけ表示して終わる。
#   要件ファイルを付けると、その要件を大きく表示する（省くと、最後に動いた要件）。
#         scripts/dashboard.sh --next
#   次に実装する要件ファイルのパスだけを表示する。未着手のうち、「優先順位」の番号が一番小さいもの。
#   終わっていない要件の作業ブランチにいるときは、その要件（続きから進めるため）。
#   開発ループが、要件を指定されなかったときに使う（未着手が無ければ終了コード2、始められなければ1）。
#
# - 読むだけで、何も書き換えない。AI は呼ばず、外部とも通信しない。
# - 数字の元は、hook（.claude/hooks/record-progress.sh）と run-loop.sh が書く記録、Git、要件ファイル。
#   AI の会話の記録は、動いているかを知るために、大きさと更新時刻だけを見る（中身は読まない）。
set -eu

case "${1:-}" in
  -h|--help) sed -n '2,/^#$/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
esac
if ! command -v python3 >/dev/null 2>&1; then
  echo "エラー: python3 コマンドが見つかりません。" >&2
  exit 1
fi
ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)

# stdin has the program, so the keys are read from /dev/tty.
exec python3 -I - "$ROOT" "$@" <<'PY'
import glob, json, os, re, select, shlex, shutil, signal, subprocess, sys, termios, time, tty, unicodedata

ROLES = ("implementer", "tester", "reviewer", "requirements-verifier")
NAMES = {"implementer": "実装", "tester": "テスト", "reviewer": "レビュー", "requirements-verifier": "要件照合", "": "進行役"}
ICONS = {"implementer": "🔨", "tester": "🧪", "reviewer": "🔍", "requirements-verifier": "📋"}
STYLES = {"bold": "1", "dim": "90", "ok": "32", "warn": "33", "ng": "31", "title": "1;97;44"}
QUIET = 600  # seconds without a sign of life before the screen points it out
TICK = 5     # seconds per column of the activity line
ROOT, ARGS = sys.argv[1], sys.argv[2:]
sys.stdout.reconfigure(encoding="utf-8", errors="replace")


# ---------- what the files say ----------

known = {}
def load(path, parse):
    """The parsed content of a file, read again only after it has changed. None if there is none."""
    try:
        s = os.stat(path)
        key = (s.st_mtime_ns, s.st_size)
        if known.get(path, (None,))[0] != key:
            with open(path, encoding="utf-8", errors="replace") as f:
                known[path] = (key, parse(f.read()))
        return known[path][1]
    except OSError:
        return None


def clean(text):
    """Texts come from an AI: nothing in them may act on the terminal."""
    return "".join(c if c.isprintable() else " " for c in str(text))


def parse_events(text):
    events = []
    for line in text.split("\n"):
        try:
            e = json.loads(line)
            e = {**e, "at": e["at"] + 0, "event": str(e["event"]), "agent": str(e.get("agent") or ""), "role": str(e.get("role") or "")}
            if e["role"] in ROLES or not e["event"].startswith("Subagent"):
                events.append(e)
        except (ValueError, TypeError, KeyError):
            pass  # half a line, or not ours
    return sorted(events, key=lambda e: e["at"])


def rank_of(text):
    """The number at the start, full-width digits included. None: undecided, so behind all the others."""
    number = re.match(r"\s*([0-9]+(?:\.[0-9]+)?)", unicodedata.normalize("NFKC", text))
    return float(number[1]) if number else None


def parse_requirement(text):
    text = re.sub(r"<!--.*?-->", "", text, flags=re.S)
    head = re.split(r"^## ", text, flags=re.M)[0]
    def field(pattern):
        m = re.search(pattern, head, re.M)
        return clean(m.group(1)).strip() if m else ""
    body = re.search(r"^##[ \t]*受け入れ条件[ \t]*\n(.*?)(?=^##[ \t]|\Z)", text, re.S | re.M)
    conditions = manual = 0
    for line in (body.group(1) if body else "").split("\n"):
        conditions += bool(re.match(r"\s*[-*]\s*\[[ xX]\]", line))
        manual += bool(re.match(r"\s*[-*]\s*検証[:：]\s*手動[:：]", line))
    ranks = re.findall(r"^[-*][ \t]*優先順位[:：](.*)$", head, re.M)
    return {"id": field(r"^[-*][ \t]*ID[:：][ \t]*([\w.-]*)"), "title": field(r"^#[ \t]+(?:要件[:：][ \t]*)?(.*)$"),
            "status": field(r"^[-*][ \t]*状態[:：][ \t]*([^\s/]*)"), "conditions": conditions, "manual": manual,
            "rank": rank_of(ranks[-1]) if ranks else None, "left": len(re.findall(r"(?<!\$)\{\{[^{}]*\}\}", text)),
            "named": field(r"^[-*][ \t]*ID[:：](.*)$")}


def requirements():
    """All requirements, the newest first."""
    out = []
    for path in glob.glob(os.path.join(glob.escape(ROOT), "requirements", "*.md")):
        name = os.path.basename(path)[:-3]
        r = None if name[0] == "_" or name == "example" else load(path, parse_requirement)
        if r:
            out.append({**r, "id": r["id"] or name, "path": "requirements/" + name + ".md"})
    return sorted(out, key=lambda r: r["path"], reverse=True)


def round_limit():
    limit = load(os.path.join(ROOT, "docs/harness-loop.md"), lambda t: re.search(r"反復が \**(\d+)回", t))
    return int(limit.group(1)) if limit else 5


asked_git = {}
def git(*args, fixed=False):
    """The answer of a git command, a few seconds old at most. `fixed` ones can never change."""
    until, answer = asked_git.get(args, (0, ""))
    if time.time() > until:
        begin = time.time()
        try:
            # Without optional locks, or the loop could fail to commit just because somebody looks on.
            p = subprocess.run(["git", "-C", ROOT, *args], capture_output=True, text=True, errors="replace", timeout=20,
                               env={**os.environ, "GIT_OPTIONAL_LOCKS": "0"})
            answer = p.stdout.rstrip("\n") if p.returncode == 0 else ""
        except (OSError, subprocess.TimeoutExpired):
            pass
        end = time.time()
        asked_git[args] = (end + (86400 if fixed and answer else max(3, 20 * (end - begin))), answer)
    return answer


def repository():
    """The work branches, and what has become part of the base branch."""
    def tip_of(name):
        return git("rev-parse", "-q", "--verify", "refs/heads/" + name)
    base = "master" if tip_of("master") and not tip_of("main") else "main"
    tip, listing = tip_of(base), "--format=%(refname:lstrip=2) %(objectname) %(committerdate:unix)"
    def branches(*which):  # name -> (tip, when it was committed)
        lines = [line.split(" ") for line in git("for-each-ref", *which, listing, "refs/heads/harness").split("\n")]
        return {line[0]: (line[1], int(line[2] or 0)) for line in lines if len(line) == 3}
    messages = git("log", "-n", "3000", "--format=%B", tip, fixed=True) if tip else ""
    return {
        "base": base, "branch": git("branch", "--show-current"),
        "tips": branches(), "inside": branches("--merged", tip) if tip else {},
        "own": set(git("rev-list", "--first-parent", "-n", "5000", tip, fixed=True).split("\n")) if tip else set(),
        # What is left of a branch that was deleted after the merge: its name, or the messages of the loop.
        "landed": set(re.findall(r"harness/([\w.-]*\w)", messages) + re.findall(r"^(?:\* )?([\w.-]+): 反復", messages, re.M)),
    }


# ---------- where the loop stands ----------

agent_logs = {}
def log_of(main, agent):
    """The file with the conversation of an agent, next to that of the main session."""
    found, until = agent_logs.get((main, agent), (main, 0))
    if agent and main and time.time() > until:
        name = "*" + glob.escape(agent) + ".jsonl"  # below: Claude Code, then Codex
        paths = glob.glob(os.path.join(glob.escape(os.path.splitext(main)[0]), "subagents", name)) or \
            glob.glob(os.path.join(glob.escape(os.path.dirname(main)), name))
        found = paths[0] if paths else main
        agent_logs[main, agent] = (found, time.time() + (86400 if paths else 5))
    return found


def touched(path):
    """When a file was last written, and its size. Its content is nobody's business here."""
    try:
        s = os.stat(path)
        return s.st_mtime, s.st_size
    except (OSError, ValueError):
        return 0, 0


def follow(events):
    """Go through the events of one requirement in order: who worked when, and what came last."""
    steps, latest, asking = [], {}, {}
    now = {"attempt": 0, "round": 0, "phase": "none", "begin": 0, "end": None, "last": 0, "loop": None, "run": "",
           "ai": "claude", "code": None, "why": "", "logs": set()}
    session, idle = None, False

    def give_up(step, at):  # it did not come back: count it until its last sign of life
        seen = touched(log_of(step["log"], step["agent"]))[0] if step["log"] else 0
        step.update(stop=max(step["start"], min(at, seen or at)), lost=True)

    def close(at):
        for s in steps:
            if s["stop"] is None:
                give_up(s, at)
        asking.clear()

    for e in events:
        kind, who, at = e["event"], e.get("session"), e["at"]
        if kind == "LoopStart" or kind == "SubagentStart" and who != session and (session or not now["loop"]):
            close(at)  # a new run of the loop
            now.update(attempt=now["attempt"] + 1, round=0, phase="running", begin=at, end=None, code=None, why="", logs=set(),
                       loop=e if kind == "LoopStart" else None)
            session = None
        if kind == "SubagentStart":
            session = who
            for s in steps:  # interrupted by the user, who then let the loop go on? Or at work on something long?
                patience = 60 if s["role"] == e["role"] else QUIET
                if s["stop"] is None and (s["agent"] == e["agent"] or 0 < touched(log_of(s["log"], s["agent"]))[0] < min(at, time.time() - patience)):
                    give_up(s, at)
            # Back to the implementer after somebody has looked at its work. Agents may also start at the
            # same moment, or a test may come before the first change: that is still the same round.
            ended = {s["role"] for s in steps if (s["attempt"], s["round"]) == (now["attempt"], now["round"]) and s["stop"]
                     and (s["role"] == "implementer" or not s["lost"])}
            if not now["round"] or e["role"] == "implementer" and "implementer" in ended and len(ended) > 1:
                now["round"] += 1
            latest[e["agent"]] = {"role": e["role"], "agent": e["agent"], "log": e.get("log") or "", "start": at, "stop": None, "lost": False,
                                  "attempt": now["attempt"], "round": now["round"], "found": None, "open": []}
            steps.append(latest[e["agent"]])
            asking.pop("", None)
            now.update(phase="running", end=None, why="")
            idle = False
        elif kind == "SubagentStop" and e["agent"] in latest:
            latest[e["agent"]].update(stop=at, lost=False, found=e.get("found"), open=e.get("open") or [])
            asking.pop(e["agent"], None)
            if idle and not any(s["stop"] is None for s in steps):
                now.update(phase="Stop", end=at)
        elif kind == "StopFailure" and e["agent"] in latest:  # only this agent, the main session goes on
            give_up(latest[e["agent"]], at)
            asking.pop(e["agent"], None)
        elif kind == "PermissionRequest":
            if not now["loop"]:  # without a person at the terminal, it has been refused already
                asking[e["agent"]] = e
        elif kind == "LoopEnd":
            close(at)
            now.update(phase="exit", end=at, code=e.get("code"), loop=None)
        elif kind in ("Stop", "StopFailure", "SessionEnd") and who == session:
            # Agents may go on without the main session. Codex does not tell, so there it is idle from now on.
            idle = kind == "Stop" and e.get("ai") == "codex" and any(s["stop"] is None for s in steps)
            if kind != "Stop" or not (idle or e.get("left")):
                close(at)
                now["why"] = str(e.get("what") or "?") if kind == "StopFailure" else now["why"]
                if now["phase"] == "running":
                    now["end"] = at
                now["phase"] = "checking" if now["loop"] else kind
        elif kind != "LoopStart":
            continue  # another conversation on the same branch
        now.update(last=at, run=e.get("run") or "", ai=e.get("ai") or now["ai"])
        if e.get("log"):
            now["logs"].add(e["log"])
    return {**now, "steps": steps, "asking": sorted(asking.values(), key=lambda e: e["at"])}


def activity(item):
    """When the logs of the current run last grew, and their total size."""
    paths = set(item["logs"]) | {log_of(s["log"], s["agent"]) for s in item["steps"] if s["attempt"] == item["attempt"]}
    seen = [touched(p) for p in paths]
    return max([t for t, _ in seen] + [item["last"]]), sum(size for _, size in seen)


def last_of(item, role):
    done = [s for s in item["steps"] if s["role"] == role and s["stop"] and not s["lost"]]
    return done[-1] if done else None


def met(req, item):
    """How many acceptance conditions the last check found to be met, and of how many."""
    found = (last_of(item, "requirements-verifier") or {}).get("found") or {}
    return found.get("達成", 0), max(req["conditions"], sum(found.values()))


def complete(req, item):
    """The last check left no condition open, the review nothing that must be fixed, and no code came later."""
    check, review = last_of(item, "requirements-verifier"), last_of(item, "reviewer")
    if not check or not check["found"] or any(s["role"] == "implementer" and s["start"] > check["stop"] for s in item["steps"]):
        return False
    good, total = met(req, item)
    return total > 0 and good + check["found"].get("人間の確認待ち", 0) >= total and \
        not (review and review["found"] and review["found"]["高"] + review["found"]["中"])


def is_gone(loop):
    """Whether run-loop.sh has ended without a word: the terminal was closed, or it was killed."""
    if not loop or loop.get("host") != os.uname().nodename or not isinstance(loop.get("pid"), int):
        return False
    try:
        os.kill(loop["pid"], 0)
    except ProcessLookupError:
        return True
    except OSError:
        pass
    return False


def tally(steps, checked, now):
    """One line of the list: how often each agent has run, the conditions, and the time in all."""
    spent = sum((s["stop"] or now) - s["start"] for s in steps)
    return [*[str(sum(s["role"] == role for s in steps) or "·") for role in ROLES], checked, span(spent) if spent else "·"]


def judge(req, item, repo, now):
    """The state of a requirement: (icon, style, word, what it means, what to do next)."""
    work = "harness/" + req["id"]
    exists, codex = work in repo["tips"], item["ai"] == "codex"
    if not exists and not item["steps"] and (is_gone(item["loop"]) or item["phase"] == "exit" and item["code"] not in (0, 2, 3, 4)):
        item = {**item, "phase": "none", "loop": None, "asking": [], "why": ""}  # it ended before anything was done: as good as never begun
    phase, unattended = item["phase"], bool(item["run"])
    tip, committed = repo["tips"].get(work, ("", 0))
    # A new branch without commits is a part of the base branch as well: its tip is a commit from there.
    fresh = tip in repo["own"] and req["id"] not in repo["landed"] and not committed > item["begin"] > 0
    merged = work in repo["inside"] and not fresh if exists else req["id"] in repo["landed"]
    quiet = now - activity(item)[0] if phase in ("running", "checking") else None

    if quiet is None or quiet > QUIET:  # what a person has decided counts more than an old record
        if merged or req["status"] == "完了":
            return "✔", "ok", "完了", "マージ済み" if merged else "", ""
        if req["status"] == "保留":
            return "–", "dim", "保留", "", ""

    if is_gone(item["loop"]):
        return "✖", "ng", "途中で停止", "無人モードの実行が、途中で終わっています（ターミナルを閉じた、など）", "git status と git log で、どこまで進んだかを見る"
    for e in item["asking"]:
        # The log of the one who asks stands still until the command has been refused or has finished.
        if touched(log_of(e.get("log") or "", e["agent"]))[0] < e["at"] + 2:
            return "■", "warn", "承認待ち", f"{NAMES.get(e['role'], NAMES[''])}（{span(now - e['at'])}前）: {clean(e.get('what') or '')}", \
                ("Codex" if codex else "Claude Code") + " の画面で答える（許可しても、終わるまで表示は残る）"
    if quiet is not None and quiet > QUIET:
        return "■", "warn", "動きなし", f"{span(quiet)}の間、記録が増えていません", "実行したターミナルで、止まっていないかを見る"
    if phase == "checking":
        return "▶", "ok", "再確認中", "ビルド・テスト・lint・型検査を、スクリプトがもう一度実行しています", ""
    if phase == "running":
        started = any(s["attempt"] == item["attempt"] for s in item["steps"])
        return "▶", "ok", "実行中" if started else "準備中", "", ""

    done = phase == "exit" and item["code"] == 0 or phase in ("Stop", "SessionEnd") and complete(req, item)
    found = (last_of(item, "requirements-verifier") or {}).get("found") or {}
    if done and found.get("未達成", 0) + found.get("判定不能", 0):
        return "■", "warn", "要確認", "成功と報告されましたが、最後の要件照合では、確かめられていない条件が残っています", "「残り」の条件を、自分で確かめる"
    if done and not exists:
        return "✔", "ok", "完了", "作業ブランチは、もうありません", ""
    if done:
        pushed = git("rev-parse", "-q", "--verify", "refs/remotes/origin/" + work) == tip
        return "✔", "ok", "成功" if phase == "exit" else "達成", "再確認も通りました" if phase == "exit" else "要件照合で、全ての条件が確かめられました", \
            "プッシュ済み。プルリクエストを確かめて、マージする" if pushed else \
            ("人が確かめる条件を試し、" if found.get("人間の確認待ち") else "") + f"差分を読んでから、プッシュする: git diff {repo['base']}...{shlex.quote(work)}"

    path = shlex.quote(req["path"])
    again = f"scripts/run-loop.sh {'--codex ' if codex else ''}{path}" if unattended else "同じ会話で「続けて」と送る"
    if item["why"] and phase != "none" and item["code"] not in (2, 3, 4):
        if re.search("limit|billing", item["why"]):
            return "✖", "ng", "途中で停止", "利用枠の上限に達しました", "上限がリセットされた後に、" + ("もう一度実行する: " + again if unattended else again)
        if "auth" in item["why"]:
            return "✖", "ng", "途中で停止", "ログインが切れています", "ログインし直した後に、" + ("もう一度実行する: " + again if unattended else again)
        return "✖", "ng", "途中で停止", f"AI との通信が失敗しました（{clean(item['why'])}）", ("もう一度実行する: " if unattended else "") + again
    if phase == "exit":
        return {2: ("✖", "ng", "失敗", "要件を満たせないまま終わりました", "ターミナルに出た最終報告で、何で止まったかを見る"),
                3: ("■", "warn", "要確認", "成功したかどうかを判定できませんでした", "ターミナルに出た最終報告を読む"),
                4: ("✖", "ng", "再確認で失敗", "成功と報告されましたが、実際の状態と合いません", "何が違うかは、実行したターミナルに出ています")}.get(
                    item["code"], ("✖", "ng", "途中で停止", "最後まで実行できませんでした", "理由は、実行したターミナルに出ています"))
    if phase == "SessionEnd":
        return "■", "warn", "止まっている", "条件が残ったまま、会話が閉じられています", "続きから進める: " + ("$" if codex else "/") + "dev-loop " + path
    if phase == "Stop":
        return "■", "warn", "返事待ち", "AI は手を止めています。質問があるか、途中で打ち切っています", "ターミナルに出た報告を読んで、答える"

    if exists and work == repo["branch"] and fresh:
        return "▶", "ok", "準備中", "作業ブランチができました。担当は、まだ動いていません", ""
    if exists or req["status"] == "実行中" or os.path.exists(os.path.join(ROOT, ".harness-logs", req["id"] + ".md")):
        return "■", "dim", "記録なし", "担当が動いた記録がありません（この画面を入れる前の作業か、hook が動いていません）", ""
    return "○", "dim", "未着手", "", "始める: /dev-loop " + path + "（Codex では $dev-loop）"


def backlog(reqs, states):
    """What is still to be made, the first one first. gui.html shows it in the same order (byRank)."""
    return sorted((r for r in reqs if states[r["id"]][2] == "未着手"), key=lambda r: (r["rank"] is None, r["rank"] or 0, r["path"]))


def next_up():
    """Print the path of the requirement to take next: the unfinished one of the current work branch, or else
    the first of the backlog. Neither is ever skipped: the order is for people to decide."""
    v, here = look("", False), git("branch", "--show-current")
    def word(r):
        return v["states"][r["id"]][2]
    busy = [r["path"] for r in v["reqs"] if v["items"][r["id"]]["loop"] and word(r) in ("準備中", "実行中", "再確認中")]
    if busy:
        sys.exit("エラー: 無人モードで実行中の要件があります: " + busy[0] + "\n終わってから始めてください（様子は scripts/dashboard.sh で見られます）。")
    begun = [r for r in v["reqs"] if here == "harness/" + r["id"] and word(r) not in ("未着手", "成功", "達成", "完了", "保留")]
    todo = begun + backlog(v["reqs"], v["states"])
    if not todo:
        print("未着手の要件はありません。", file=sys.stderr)
        sys.exit(2)
    top, wrong = todo[0], []
    if not re.fullmatch(r"[A-Za-z0-9][\w.-]*", top["named"], re.A) or re.search(r"\.\.|\.$|\.lock$", top["named"]):
        wrong.append("ID が無いか、ブランチ名に使えない: " + (top["named"] or "（なし）"))
    same = [r["path"] for r in v["reqs"] if r["id"] == top["id"] and r is not top]
    if same:
        wrong.append("同じ ID の要件が、ほかにもある: " + same[0])
    if top["left"]:
        wrong.append(f"まだ書いていない {{{{...}}}} が、{top['left']}か所ある")
    if not top["conditions"]:
        wrong.append("受け入れ条件が無い")
    if wrong:
        sys.exit("エラー: 次の要件を、まだ始められません: " + top["path"] + "".join("\n  - " + w for w in wrong) +
                 "\n要件ファイルを直すか、gui.html の「PBL」で順番を変えてください。")
    print(top["path"])


# ---------- how it looks ----------

def width(text):
    return len(text) if text.isascii() else sum(0 if unicodedata.combining(c) else 2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in text)


def cut(text, room):
    if width(text) <= room or room <= 0:
        return text if room > 0 else ""
    kept, used = 0, 1
    while used + width(text[kept]) <= room:
        used += width(text[kept])
        kept += 1
    return text[:kept] + "…"


def short(rid, room):
    """The ID of a requirement. It starts with a date, so its end tells more."""
    parts = [rid, re.sub(r"^\d{4}-(?=\d)", "", rid), re.sub(r"^\d{4}-\d\d-\d\d-(?=.)", "", rid)]
    return next((p for p in parts if width(p) <= room), cut(parts[-1], room))


def span(seconds):
    s = max(0, int(seconds))
    return f"{s // 86400}日{s % 86400 // 3600}時間" if s >= 86400 else f"{s // 3600}時間{s % 3600 // 60:02}分" if s >= 3600 else f"{s // 60}分{s % 60:02}秒" if s >= 60 else f"{s}秒"


def bar(part, whole, cells):
    """(filled, rest) of a bar, exact to an eighth of a cell."""
    eighths = min(cells * 8, max(1, round(cells * 8 * part / whole))) if part and whole else 0
    full = "█" * (eighths // 8) + (" ▏▎▍▌▋▊▉"[eighths % 8] if eighths % 8 else "")
    return full, "░" * (cells - len(full))


class Page:
    """Lines of cells, each at a fixed column: a character of unexpected width cannot shift the rest."""
    def __init__(self, columns):
        self.columns, self.lines = columns, []

    def line(self, *cells):
        self.lines.append([])
        for c in cells:
            self.put(*c)

    def put(self, at, text, style=""):
        if at < 0:  # counted from the right edge, where the text ends
            at = self.columns + at + 1 - width(text)
        text = cut(text, self.columns - at)
        if text:
            self.lines[-1].append((at, text, style))
        return at + width(text) + 1

    def wrap(self, at, text, style=""):
        """A sentence, on as many lines as it takes."""
        while text:
            part = text if width(text) <= self.columns - at else cut(text, self.columns - at + 1)[:-1] or text[0]
            while len(part) > 1 and text[len(part):][:1] in tuple("、。）」"):  # never at the start of a line
                part = part[:-1]
            self.line((at, part, style))
            text = text[len(part):]

    def gauge(self, at, part, whole, cells, style="ok"):
        full, rest = bar(part, whole, cells)
        self.put(at, full, style)
        self.put(at + len(full), rest, "dim")
        return at + cells + 1

    def rounds(self, at, done, active, limit, blink):
        """One block per round, as many as there may be."""
        step = 3 if limit <= 6 else 1
        for i in range(limit):
            running = active and i == min(done, limit) - 1
            block = ("▓" if blink else "▒") if running else "█" if i < done else "░"
            self.put(at + step * i, block * min(step, 2), "ok" if i < done else "dim")
        return at + step * limit

    def rule(self):
        line = [(0, "─" * self.columns, "dim")]
        if self.lines[-1:] != [line]:
            self.lines.append(line)

    def text(self, tty_codes):
        out = []
        for cells in self.lines:
            line, at = "", 0
            for column, text, style in sorted(cells, key=lambda c: c[0]):
                if tty_codes:
                    codes = ";".join(STYLES[s] for s in style.split())
                    line += f"\x1b[{column + 1}G" + (f"\x1b[{codes}m{text}\x1b[0m" if codes else text)
                else:
                    line += " " * (column - at) + text
                    at = column + width(text)
            out.append(line if tty_codes else line.rstrip())
        return out


def draw(view, columns, rows):
    """The whole page. The lists get shorter until it fits."""
    page = None
    for history, listed, opened in ((8, 8, 5), (6, 6, 5), (4, 5, 4), (3, 4, 3), (0, 4, 3), (0, 3, 2), (0, 2, 1), (0, 0, 1), (0, 0, 0)):
        page = Page(columns)
        header(page, view)
        if view["req"]:
            current(page, view)
            steps(page, view)
            remaining(page, view, opened)
        overview(page, view, listed)
        if history and view["req"]:
            recent(page, view, history)
        if len(page.lines) <= rows:
            break
    del page.lines[rows:]
    return page


def header(page, v):
    page.line((0, " 開発ダッシュボード ", "title"))
    at = page.put(21, cut(clean(os.path.basename(ROOT)), 30), "bold")
    at = page.put(at + 1, time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(v["now"])))
    if v["live"]:
        page.put(at + 1, "1秒ごとに更新   q: 終了", "dim")
    page.rule()


def current(page, v):
    req, item, (icon, style, word, detail, advice) = v["req"], v["item"], v["states"][v["req"]["id"]]
    page.line((1, "要件", "bold"))
    at = page.put(8, req["title"] or req["id"], "bold")
    if req["title"]:
        page.put(at + 1, req["id"], "dim")

    page.line((1, "状況", "bold"), (8, icon, style))
    at = page.put(10, word, style + " bold") + 1
    going = item["begin"] and item["end"] is None
    if item["begin"]:
        if going and icon == "▶" and item["phase"] == "running":
            at = page.put(at, "・".join(dict.fromkeys(NAMES[s["role"]] for s in item["steps"] if s["stop"] is None)) or NAMES[""], "bold") + 1
        at = page.put(at, ("経過 " if going else "所要 ") + span((item["end"] or v["now"]) - item["begin"])) + 1
        how = ("Codex" if item["ai"] == "codex" else "Claude Code") + ("・無人モード" if item["run"] else "・対話モード") + \
            (f"・{item['attempt']}回目の実行" if item["attempt"] > 1 else "")
        at = page.put(at, how if at + width(how) <= page.columns else "", "dim") + 1
        ago = span(v["now"] - v["moved"]) + "前"
        if going and v["live"] and page.columns - at > 31 + width(ago):
            page.put(at, "動き", "dim")
            page.put(at + 5, v["pulse"], "ok")
            page.put(at + 6 + len(v["pulse"]), ago, "dim")
    page.wrap(10, cut(detail, 3 * (page.columns - 11)), style if style in ("warn", "ng") else "")
    if advice:
        first, (text, _, command) = len(page.lines), advice.partition(": ")
        if command and 10 + width(advice) > page.columns:  # the command gets a line of its own
            page.wrap(10, text + ":")
            page.wrap(10, command)
        else:
            page.wrap(10, advice)
        page.lines[first].append((8, "→", "bold"))

    limit = round_limit()
    page.line((1, "反復", "bold"))
    at = page.rounds(8, item["round"], going, limit, v["blink"]) + 1
    if not item["round"]:
        page.put(at, f"まだ始まっていません（上限 {limit}回）", "dim")
        return
    at = page.put(at, f"{item['round']}回" + ("目" if going else "で終了") + f"（上限 {limit}回）")
    before = [s for s in item["steps"] if (s["attempt"], s["round"]) == (item["attempt"], item["round"] - 1)]
    if going and before:
        page.put(at + 1, "↻ " + NAMES[before[-1]["role"]] + "の結果を受けてやり直し", "warn")


def step_state(item, role):
    """What an agent is doing in the current round."""
    mine = [s for s in item["steps"] if s["role"] == role and (s["attempt"], s["round"]) == (item["attempt"], item["round"])]
    if any(s["stop"] is None for s in mine):
        return "▶", "ok", "実行中"
    if mine:
        return ("✖", "ng", "中断") if mine[-1]["lost"] else ("●", "ok", "済み")
    return ("○", "dim", "これから") if item["end"] is None else ("–", "dim", "なし")


def steps(page, v):
    item, limit = v["item"], round_limit()
    blocks = (3 if limit <= 6 else 1) * limit
    worded, counted = (24, 35) if page.columns >= 64 + blocks else (22, 31)
    timed = counted + blocks + 6
    lately, summed = page.columns >= timed + 9, page.columns >= timed + 23  # is there room for the times?
    page.rule()
    page.line((1, "工程", "bold"), (counted, "実行した回数", "dim"), *[(timed + 5, "直近", "dim")] * lately, *[(timed + 13, "合計の時間", "dim")] * summed)
    waiting = {e["role"] for e in item["asking"]} if v["states"][v["req"]["id"]][2] == "承認待ち" else ()
    spent = {r: sum((s["stop"] or v["now"]) - s["start"] for s in item["steps"] if s["role"] == r) for r in ROLES}
    for role in ROLES:
        mine = [s for s in item["steps"] if s["role"] == role]
        icon, style, word = step_state(item, role)
        if icon == "▶" and role in waiting:
            icon, style, word = "■", "warn", "承認待ち"
        page.line((8, icon, style), (10, ICONS[role]), (13, NAMES[role], "bold"), (worded, word, "" if icon == "●" else style + " bold" if icon in "▶■" else style))
        page.rounds(counted, len(mine), icon in "▶■", limit, v["blink"])
        page.put(timed - 1 - width(f"{len(mine)}回"), f"{len(mine)}回", "" if mine else "dim")
        if mine and lately:
            last = span((mine[-1]["stop"] or v["now"]) - mine[-1]["start"])
            page.put(timed + 9 - width(last), last, "dim" if icon == "○" else "")
        if mine and summed:
            total, right = span(spent[role]), timed + 23
            if page.columns >= 96:
                right = page.gauge(timed + 14, spent[role], max(spent.values()), min(30, page.columns - timed - 26)) + 10
            page.put(right - width(total), total)


def remaining(page, v, opened):
    req, item, done = v["req"], v["item"], v["states"][v["req"]["id"]][0] == "✔"
    going = item["begin"] and item["end"] is None
    check, review = last_of(item, "requirements-verifier"), last_of(item, "reviewer")
    found, (good, total) = (check or {}).get("found"), met(req, item)
    def older(step):
        return (step["attempt"], step["round"]) != (item["attempt"], item["round"])

    page.rule()
    icon, style = ("✔", "ok") if total and good == total else ("✖", "ng") if found and found.get("未達成") else ("○", "dim")
    page.line((1, "残り", "bold"), (8, icon, style), (10, "受け入れ条件"))
    at = page.gauge(24, good, total, 20 if page.columns >= 96 else 10)
    at = page.put(at, f"{good} / {total} 達成", "bold")
    for word, short, style in (("未達成", "未達成", "ng"), ("判定不能", "判定不能", "warn"), ("人間の確認待ち", "人の確認", "warn")):
        if found and found.get(word):
            at = page.put(at + 1, f"{short} {found[word]}", style)
    if not check:
        page.put(at + 1, "まだ照合していません" + (f"（うち {req['manual']}件は、人が確かめる）" if req["manual"] and page.columns >= 96 else ""), "dim")
    elif not found:
        page.put(at + 1, "報告から数を読み取れません", "warn")
    elif sum(found.values()) < req["conditions"]:
        page.put(at + 1, f"報告にない条件 {req['conditions'] - sum(found.values())}", "warn")
    elif older(check):
        page.put(at + 1, "前の結果", "dim")
    still = (check or {}).get("open", [])
    shown = still[:opened + (len(still) == opened + 1)] if opened else []  # "one more" takes a line as well
    for word, text in shown:
        page.line((10, "✖" if word == "未達成" else "■", "ng" if word == "未達成" else "warn"),
                  (12, clean(text) + {"人間の確認待ち": "（人が確かめる）", "判定不能": "（判定できない）"}.get(word, "")))
    more = sum(n for k, n in (found or {}).items() if k != "達成") - len(shown)
    if more > 0 and opened:
        page.line((12, f"ほか {more}件", "dim"))

    levels = (review or {}).get("found")
    must = levels and levels["高"] + levels["中"]
    page.line((8, *(("○", "dim") if not levels else ("✖", "ng") if must else ("✔", "ok"))), (10, "レビュー指摘"))
    at = 24
    for level, style in (("高", "ng"), ("中", "ng"), ("低", "")) if levels else ():
        at = page.put(at, f"{level} {levels[level]}", style if levels[level] else "dim") + 2
    if not levels:
        page.put(at, "報告から数を読み取れません" if review else "まだレビューしていません", "warn" if review else "dim")
    elif older(review):
        page.put(at, "前の結果", "dim")
    elif must:
        page.put(at, "高と中は、直すまで終わりません", "dim")

    if going:
        todo = [NAMES[r] for r in ROLES if step_state(item, r)[0] != "●"]
        page.line((8, "○" if todo else "✔", "dim" if todo else "ok"), (10, "この反復"))
        page.put(24, f"あと {len(todo)}工程   " + " → ".join(todo) if todo else "全ての工程が済み、進行役が結果をまとめています")

    if v["dirty"] or v["ahead"] and not (done and v["ahead"] == v["pushed"]):
        page.line((8, "■" if v["dirty"] and not going else "○", "warn" if v["dirty"] and not going else "dim"), (10, "コミット"))
        at = page.put(24, f"{v['ahead']}件" + (f"（うち プッシュ済み {v['pushed']}件）" if v["pushed"] else "（プッシュ前）" if v["ahead"] else ""))
        if v["dirty"]:
            page.put(at + 1, f"未コミット {v['dirty']}ファイル", "" if going else "warn")


def overview(page, v, listed):
    reqs, states = v["reqs"], v["states"]
    page.rule()
    page.line((1, "全体", "bold"))
    if not reqs:
        page.put(8, "要件がまだありません。gui.html で作るか、requirements/_template.md を写して書きます", "dim")
        return
    icons = [states[r["id"]][0] for r in reqs]
    at = page.gauge(8, icons.count("✔"), len(reqs), 20 if page.columns >= 96 else 10)
    at = page.put(at, f"{icons.count('✔')} / {len(reqs)}件 済み", "bold")
    for marks, word, style in (("▶", "作業中", "ok"), ("■✖", "要対応", "warn"), ("○", "未着手", ""), ("–", "保留", "dim")):
        n = sum(i in marks for i in icons)
        if n:
            at = page.put(at + 1, f"{word} {n}", style)
    if not listed:
        return

    # The numbers are at the right, as wide as they have to be; the names get what is left.
    gap = 2 if page.columns >= 96 else 1
    heads = ["実装", "テスト", "レビュー", "照合", "条件"] + ["合計の時間"] * (gap == 2)
    wides = [gap + max(map(width, column)) for column in zip(heads, v["sums"], *v["rows"].values())]
    named, whole = max(width(r["id"]) for r in reqs) + 1, max(width(r["title"]) for r in reqs) + 1
    room = page.columns - 10 - 13 - sum(wides)
    named = min(named, max(12, room))
    titled = min(whole, room - named) if room - named >= 12 else 0
    barred = 11 if room - named - titled >= 11 else 0
    state_at = 10 + named + titled
    ends = [state_at + 13 + sum(wides[:i + 1]) + (barred if i > 3 else 0) for i in range(len(wides))]
    def numbers(values, style=""):
        for right, value in zip(ends, values):
            if right <= page.columns:
                page.put(right - width(value), value, "dim" if value.startswith("·") else style)
    page.line((10, "要件", "dim"), (state_at, "状況", "dim"))
    numbers(heads, "dim")

    # Without room for all, those that go on or need somebody come before the finished ones.
    def weight(r):
        return -1 if r is v["req"] else "▶■✖○–✔".index(states[r["id"]][0])
    shown = sorted(reqs, key=weight)[:listed + (len(reqs) == listed + 1)]
    for r in [r for r in reqs if r in shown]:
        (icon, style, word), chosen = states[r["id"]][:3], "bold" if r is v["req"] else ""
        page.line((8, icon, style), (10, short(r["id"], named - 1), chosen), (state_at, word, "" if icon == "✔" else style))
        if titled:
            page.put(10 + named, cut(r["title"], titled - 1), chosen)
        if barred:
            page.gauge(ends[4] - wides[4] + gap - barred, *met(r, v["items"][r["id"]]), 10)
        numbers(v["rows"][r["id"]])
    if len(shown) < len(reqs):
        page.line((10, f"ほか {len(reqs) - len(shown)}件", "dim"))
    if len(reqs) > 1 and v["sums"][-1] != "·" and listed > 3:
        page.line((10, "合計", "dim"))
        numbers(v["sums"], "bold")


def recent(page, v, rows):
    """The last events of the requirement, the newest first."""
    lines, counts, today = [], {}, time.strftime("%Y-%m-%d", time.localtime(v["now"]))
    for s in v["item"]["steps"]:
        counts[s["role"]] = counts.get(s["role"], 0) + 1
        icon, style, word = ("▶", "ok", "実行中") if s["stop"] is None else ("✖", "ng", "中断") if s["lost"] else ("●", "ok", "済み")
        found = "  ".join(f"{'人の確認' if k == '人間の確認待ち' else k} {n}" for k, n in (s["found"] or {}).items() if n or k in ("達成", "高", "中"))
        spent = span((s["stop"] or v["now"]) - s["start"])
        lines.append((s["start"], icon, style, f"{NAMES[s['role']]} {counts[s['role']]}回目", (47 - width(spent), spent), (49, found or word)))
    for e in v["events"]:
        who, what = NAMES.get(e["role"], NAMES[""]), clean(e.get("what") or "")
        if e["event"] == "PermissionRequest":
            lines.append((e["at"], "✖" if e.get("run") else "■", "warn", f"{who} {'許可がなく拒否' if e.get('run') else '承認を求めた'}   {what}"))
        elif e["event"] == "StopFailure":
            lines.append((e["at"], "✖", "ng", f"AI との通信が失敗   {what}"))
        elif e["event"] == "LoopStart":
            lines.append((e["at"], "○", "dim", "無人モードの実行 開始"))
        elif e["event"] == "LoopEnd":
            lines.append((e["at"], "○", "dim", f"無人モードの実行 終了   終了コード {e.get('code')}"))
    if lines:
        page.rule()
    for i, (at, icon, style, text, *more) in enumerate(sorted(lines, key=lambda l: l[0], reverse=True)[:rows]):
        when = time.localtime(at)
        page.line((1, "履歴" if i == 0 else "", "bold"), (8, time.strftime("%H:%M:%S" if time.strftime("%Y-%m-%d", when) == today else "%m/%d %H:%M", when), "dim"), (20, icon, style), (22, text), *more)


# ---------- putting it together ----------

pulses = []
def look(wanted, live):
    """Read everything and work out what the page shows."""
    now = time.time()
    events = load(os.path.join(ROOT, ".harness-logs/progress.jsonl"), parse_events) or []
    reqs, repo, by_branch = requirements(), repository(), {}
    for e in events:
        by_branch.setdefault(str(e.get("branch")), []).append(e)
    # The file of a requirement may exist only on its work branch.
    for branch in by_branch:
        rid = branch[len("harness/"):] if branch.startswith("harness/") else ""
        if rid and branch in repo["tips"] and rid not in [r["id"] for r in reqs]:
            path = "requirements/" + rid + ".md"
            reqs.append({**parse_requirement(git("show", f"{repo['tips'][branch][0]}:{path}", fixed=True)), "id": rid, "path": path})
    reqs.sort(key=lambda r: r["id"], reverse=True)
    mine = {r["id"]: by_branch.get("harness/" + r["id"], []) for r in reqs}
    items = {i: follow(es) for i, es in mine.items()}
    states = {r["id"]: judge(r, items[r["id"]], repo, now) for r in reqs}
    rows = {}
    for r in reqs:
        good, total = met(r, items[r["id"]])
        checked = (last_of(items[r["id"]], "requirements-verifier") or {}).get("found")
        rows[r["id"]] = tally(items[r["id"]]["steps"], f"{good if checked else '·'}/{total}", now)

    # The one asked for, else the one that moved last, else that of the branch, else the next to do.
    order = [r for r in reqs if wanted and r["path"] == wanted] or \
        sorted((r for r in reqs if mine[r["id"]]), key=lambda r: mine[r["id"]][-1]["at"], reverse=True)[:1] or \
        [r for r in reqs if repo["branch"] == "harness/" + r["id"]] or backlog(reqs, states) or reqs
    req = order[0] if order else None
    v = {"now": now, "live": live, "blink": int(now) % 2, "reqs": reqs, "items": items, "states": states, "req": req,
         "rows": rows, "sums": tally([s for i in items.values() for s in i["steps"]], "", now),
         "item": items[req["id"]] if req else None, "events": mine[req["id"]] if req else [], "ahead": 0, "pushed": 0, "dirty": 0, "moved": now, "pulse": ""}
    if not req:
        return v

    work = "harness/" + req["id"]
    if work in repo["tips"]:
        v["ahead"] = int(git("rev-list", "--count", repo["base"] + ".." + work) or 0)
        v["pushed"] = v["ahead"] - int(git("rev-list", "--count", work, "--not", repo["base"], "--remotes") or 0)
    if repo["branch"] == work:
        # Without the requirements: people write and sort them at any time, and that does not stop the loop.
        v["dirty"] = sum(1 for line in git("status", "--porcelain", "--untracked-files=all", "--", ":/", ":(exclude)requirements").split("\n") if line and ".harness-logs/" not in line)

    v["moved"], size = activity(v["item"])
    if live:
        pulses.append((now, req["id"], size))
        del pulses[:-24 * TICK]
        same = [(at, n) for at, i, n in pulses if i == req["id"]]
        grown = [0] * 24
        for (_, before), (at, after) in zip(same, same[1:]):
            if now - at < 24 * TICK:
                grown[23 - int((now - at) // TICK)] += max(0, after - before)
        # The amounts differ a thousandfold, so a step up means about twice as much.
        v["pulse"] = "".join("▁▂▃▄▅▆▇█"[min(7, max(1, n.bit_length() - 8)) if n else 0] for n in grown)
    return v


def main():
    if ARGS == ["--next"]:
        return next_up()
    wanted = next((a for a in ARGS if not a.startswith("-")), "")
    unknown = [a for a in ARGS if a.startswith("-") and a != "--once"]
    if wanted:
        wanted = os.path.relpath(os.path.realpath(wanted), ROOT)
    if unknown or wanted and wanted not in [r["path"] for r in requirements()]:
        sys.exit("エラー: " + ("--next は、ほかの指定と一緒には使えません。" if "--next" in ARGS else "知らないオプションです: " + unknown[0]
                               if unknown else "このプロジェクトの要件ファイルではありません: " + wanted) +
                 "\n使い方: scripts/dashboard.sh [--once] [requirements/<要件ファイル>.md] / scripts/dashboard.sh --next")
    screen = sys.stdout.isatty()
    try:
        keys = os.open("/dev/tty", os.O_RDONLY) if screen and "--once" not in ARGS else None
    except OSError:
        keys = None
    if keys is None:
        columns = shutil.get_terminal_size((120, 60)).columns
        print("\n".join(draw(look(wanted, False), max(80, min(columns, 140)), 200).text(screen)))
        return

    before = termios.tcgetattr(keys)
    for s in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(s, lambda *_: sys.exit(0))
    signal.signal(signal.SIGTSTP, signal.SIG_IGN)
    try:
        tty.setcbreak(keys)
        sys.stdout.write("\x1b[?1049h\x1b[?25l\x1b[?7l")  # own screen, no cursor, no line wrap
        while True:
            columns, rows = os.get_terminal_size(sys.stdout.fileno())
            lines = draw(look(wanted, True), max(40, min(columns, 140)), rows or 24).text(True)
            sys.stdout.write("\x1b[?2026h\x1b[H" + "\r\n".join(line + "\x1b[K" for line in lines) + "\x1b[J\x1b[?2026l")
            sys.stdout.flush()
            if select.select([keys], [], [], 1)[0] and os.read(keys, 64)[:1] in (b"q", b"Q", b""):
                return
    finally:
        sys.stdout.write("\x1b[?7h\x1b[?25h\x1b[?1049l")
        sys.stdout.flush()
        termios.tcsetattr(keys, termios.TCSADRAIN, before)


try:
    main()
except (KeyboardInterrupt, BrokenPipeError):
    pass
PY
