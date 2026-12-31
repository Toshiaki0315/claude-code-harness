#!/bin/sh
# Hook: write down when the four agents start and stop, and when the loop waits for a person or
# ends. One JSON line each goes to .harness-logs/progress.jsonl, for scripts/dashboard.sh.
#
# Claude Code (.claude/settings.json) and Codex (.codex/hooks.json, with --codex) share this script.
# It only watches: it prints nothing and always exits 0, so it neither allows nor stops anything.
# Of the reports only counts and the open conditions are kept, of a command only its first line.
command -v python3 >/dev/null 2>&1 || { cat >/dev/null; exit 0; }

# The code must do without single quotes. It is not a heredoc, because stdin has the hook input.
python3 -I -c '
import json, os, re, subprocess, sys, time

now = time.time()
data = json.load(sys.stdin)
event, role = data.get("hook_event_name"), data.get("agent_type") or ""
root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(sys.argv[1]))))
branch = subprocess.run(["git", "-C", root, "branch", "--show-current"], capture_output=True, text=True).stdout.strip()

agent_event = event in ("SubagentStart", "SubagentStop")
if agent_event and role not in ("implementer", "tester", "reviewer", "requirements-verifier"):
    sys.exit()
if not event or not agent_event and not branch.startswith("harness/"):
    sys.exit()  # an ordinary conversation, not the loop


def report():
    """The final report of the agent. In some modes it is handed over by a tool call instead."""
    text = data.get("last_assistant_message") or ""
    try:
        with open(data.get("agent_transcript_path") or os.devnull, encoding="utf-8") as f:
            rows = [json.loads(x) for x in f if "SubagentHandback" in x]
    except (OSError, ValueError):
        rows = []
    for row in rows:
        content = (row.get("message") or {}).get("content")
        for block in content if isinstance(content, list) else []:
            if isinstance(block, dict) and block.get("name") == "SubagentHandback":
                text = str((block.get("input") or {}).get("message") or text)
    return text


def verdicts(text):
    """The totals at the end of a check: {"達成": 3, "未達成": 1, ...}, and the conditions still open."""
    words = "未達成|判定不能|人間の確認待ち|達成"
    totals = [re.findall(r"(%s)[ :：*]*(\d+)" % words, line) for line in text.split("\n")]
    totals = [t for t in totals if len(t) > 1]
    marked = re.findall(r"^[ \t]*[-*] *\**\[(%s)\]\** *(.+)$" % words, text, re.M)
    still = [[v, re.split(r" *(?:—|–| - )", c)[0].replace("**", "").strip()[:120]] for v, c in marked if v != "達成"]
    return {"found": {k: int(n) for k, n in totals[-1]} if totals else None, "open": still[:9]}


def findings(text):
    """The number of review findings: {"高": 0, "中": 1, "低": 2}, or None if the report does not tell."""
    tags = re.findall(r"^[ \t]*(?:[-*]|\d+[.)])? *\**[\[【](高|中|低)[\]】]", text, re.M)
    if not tags:  # listed below a heading for each level instead
        level = ""
        for line in text.split("\n"):
            if line.startswith("#"):
                heading = re.match(r"#+\W*(?:重大度)?\W*(高|中|低)(?!\w|・)", line)
                level = heading.group(1) if heading else ""
            elif level and re.match(r"([-*]|\d+[.)]) ", line) and not re.search("なし|ありません", line):
                tags.append(level)
    if not tags and not re.search("指摘(は|事項は|も)?(なし|ありません|ございません|無し)", text):
        return {"found": None}
    return {"found": {k: tags.count(k) for k in ("高", "中", "低")}}


out = {"at": round(now, 1), "event": event, "ai": "codex" if "--codex" in sys.argv else "claude",
       "session": data.get("session_id"), "branch": branch, "role": role, "agent": data.get("agent_id") or "",
       "run": os.environ.get("HARNESS_RUN") or "", "log": data.get("transcript_path") or ""}
if event == "SubagentStop" and role == "requirements-verifier":
    out.update(verdicts(report()))
elif event == "SubagentStop" and role == "reviewer":
    out.update(findings(report()))
elif event == "PermissionRequest":
    given = data.get("tool_input") or {}
    what = given.get("command") or given.get("file_path") or given.get("url") or ""
    out["what"] = ": ".join(x for x in (data.get("tool_name"), str(what).strip().split("\n")[0]) if x)[:160]
elif event == "Stop":
    # Agents that go on while the main session waits. A server in the background is not one.
    out["left"] = sum(1 for t in data.get("background_tasks") or [] if t.get("agent_type"))
else:
    out["what"] = str(data.get("error") or data.get("reason") or "")

os.makedirs(os.path.join(root, ".harness-logs"), exist_ok=True)
# One write per line: two agents may stop at the same moment.
f = os.open(os.path.join(root, ".harness-logs", "progress.jsonl"), os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o644)
os.write(f, (json.dumps(out, ensure_ascii=False) + "\n").encode("utf-8", "replace"))
' "$0" "$@" >/dev/null 2>&1
exit 0
