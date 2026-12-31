#!/bin/sh
# PreToolUse hook: block pushing, other outbound sends, destructive git commands and
# commits on main.
# The read-only agents (reviewer, requirements-verifier) may not change git state either.
# The hook input JSON arrives on stdin. Exit 2 blocks the tool call, and stderr is
# passed to the model as the reason.
#
# Claude Code (.claude/settings.json) and Codex (.codex/hooks.json) share this script.
# Codex passes --codex: it has no deny list for reading files and no per-agent tool list,
# so reading .env and edits by the read-only agents are blocked here as well.
#
# This is one layer of several and not complete: commands hidden in script files,
# variables or pipes into a shell (`echo ... | sh`) are not seen here.
# The human reviewing the diff before pushing is the last line of defence.

input=$(cat)
# run-loop.sh checks this file to see whether the hook was active at all.
if [ -n "${HARNESS_HOOK_MARK:-}" ]; then : > "$HARNESS_HOOK_MARK"; fi

# Preferred path: split the command into words, so that a commit message that merely
# mentions a push passes while `bash -c 'git push'` and `/usr/bin/git push` do not.
# Exit codes: 0 = allowed, 10-16 = blocked (see below), anything else = undecided.
HOOK_INPUT="$input" python3 -I - "$@" 2>/dev/null <<'PY'
import json, os, re, shlex, subprocess, sys

if sys.version_info < (3, 8):
    sys.exit(3)  # shlex cannot split on operators properly before 3.8

SHELLS = {"sh", "bash", "zsh", "dash", "ksh"}
WRAPPERS = {"command", "builtin", "exec", "env", "sudo", "nohup", "nice", "time",
            "timeout", "uv", "xargs", "find"}
KEYWORDS = {"if", "then", "else", "elif", "do", "while", "until", "!", "{", "time"}
GIT_OPTS_WITH_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace",
                       "--exec-path", "--config-env"}
READ_ONLY_AGENTS = {"reviewer", "requirements-verifier"}
GIT_CHANGES = {"add", "am", "apply", "checkout", "cherry-pick", "clean", "commit", "fetch",
               "merge", "mv", "pull", "rebase", "reset", "restore", "revert", "rm", "stash",
               "switch", "update-index", "update-ref", "worktree"}
GIT_QUERIES = {"status", "diff", "log", "show", "blame", "grep", "ls-files", "ls-tree",
               "rev-parse", "rev-list", "branch", "tag", "config", "init", "remote"}
PROTECTED = {"main", "master"}
CODEX = "--codex" in sys.argv[1:]
SECRET = re.compile(r"(^|[/<>=@:])\.env(\.(?!(example|sample|template)$)[^/]*|[*?][^/]*)?$|(^|/)\.ssh(/|$)")
SEPARATORS = set(";&|()`\n")
HEREDOC = re.compile(
    r"([^\n]*)(?<!<)<<(?!<)-?[ \t]*(['\"]?)(\w+)\2([^\n]*)\n(.*?)(?:\n[ \t]*\3(?=\W|$)|\Z)", re.S)


def substitutions(text):
    """Yield the bodies of $(...) and `...`, which run even inside double quotes."""
    i, in_double = 0, False
    while i < len(text):
        c = text[i]
        if c == "\\":
            i += 1
        elif c == '"':
            in_double = not in_double
        elif c == "'" and not in_double:
            i = text.find("'", i + 1)
            if i < 0:
                return
        elif c == "`":
            end = text.find("`", i + 1)
            if end < 0:
                return
            yield text[i + 1:end]
            i = end
        elif text.startswith("$(", i):
            depth, end = 1, i + 2
            while end < len(text) and depth:
                depth += {"(": 1, ")": -1}.get(text[end], 0)
                end += 1
            yield text[i + 2:end - 1]
            i = end - 1
        i += 1


def changes_git_state(sub, args):
    if sub in ("stash", "worktree"):
        return args[:1] not in (["list"], ["show"])
    if sub in ("branch", "tag"):
        if any(re.match(r"-[dDmMcCfu]|--(delete|move|copy|force|set-upstream|unset|edit)", a)
               for a in args):
            return True
        return bool(args) and not any(a.startswith("-") for a in args)
    return sub in GIT_CHANGES


def check_alias(value, depth):
    if value.startswith("!"):
        return check(value[1:], depth + 1)
    if depth > 5:
        raise ValueError("nested too deeply")
    return check_words(["git"] + shlex.split(value), depth + 1)


def stored_alias(name):
    if not re.match(r"[A-Za-z][A-Za-z0-9-]*$", name):
        return ""
    return subprocess.run(["git", "config", "--get", "alias." + name], timeout=5,
                          stdout=subprocess.PIPE, universal_newlines=True).stdout.strip()


# Where the commands of this call run: the folder, and the branch once one of them switches.
here = {"dir": "", "branch": ""}


def commits_to_main(options):
    """Would `git commit` add to main or master? The very first commit has to, so it may."""
    if here["branch"]:
        return here["branch"] in PROTECTED
    if not os.path.isdir(here["dir"]):
        return False  # made by this very call, so there is no history yet

    def git(*args):
        return subprocess.run(["git", *options, *args], cwd=here["dir"], timeout=5, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL, universal_newlines=True)
    return (git("symbolic-ref", "--short", "-q", "HEAD").stdout.strip() in PROTECTED
            and git("rev-parse", "-q", "--verify", "HEAD").returncode == 0)


def check_words(words, depth):
    while words and (words[0] in KEYWORDS or re.match(r"\w+=", words[0])):
        words = words[1:]
    if not words:
        return None
    if CODEX and any(SECRET.search(w) for w in words):
        return "secret"
    name, rest = os.path.basename(words[0]), words[1:]
    if name in ("cd", "pushd") and rest:
        here.update(dir=os.path.join(here["dir"], os.path.expanduser(rest[-1])), branch="")
    elif name == "git":
        options = []  # those that decide which repository is meant
        while rest and rest[0].startswith("-"):
            alias = re.match(r"alias\.[^=]+=(.*)", rest[1], re.S | re.I) if rest[0] == "-c" and rest[1:] else None
            if alias:
                found = check_alias(alias.group(1), depth)
                if found:
                    return found
            size = 2 if rest[0] in GIT_OPTS_WITH_VALUE else 1
            if re.match(r"-C$|--(git-dir|work-tree)(=|$)", rest[0]):
                options += rest[:size]
            rest = rest[size:]
        sub, args = (rest[0], rest[1:]) if rest else ("", [])
        if sub == "push":
            return "push"
        if sub == "reset" and "--hard" in args:
            return "destructive"
        if sub == "clean" and any(re.match(r"-[a-zA-Z]*f|--force$", a) for a in args):
            return "destructive"
        if READ_ONLY and changes_git_state(sub, args):
            return "readonly"
        if sub == "commit" and commits_to_main(options):
            return "main"
        if sub in ("switch", "checkout", "init") and "--" not in args:
            new = any(re.match(r"-[cCbB]|--(create|force-create|orphan)", a) for a in args)
            here["branch"] = "another" if new else next((a for a in args if a in PROTECTED), "another")
        if sub == "config":
            for key, value in zip(args, args[1:]):
                if key.lower().startswith("alias."):
                    return check_alias(value, depth)
        elif sub not in GIT_CHANGES | GIT_QUERIES:
            alias = stored_alias(sub)
            if alias:
                return check_alias(alias, depth)
    elif name == "gh":
        verbs = [a for before, a in zip([""] + rest, rest) if not a.startswith("-") and before not in ("-R", "--repo")]
        if verbs[:1] == ["release"] or verbs[:1] == ["pr"] and verbs[1:2] in (["create"], ["new"], ["merge"]):
            return "send"
    elif name in SHELLS:
        for i, arg in enumerate(rest[:-1]):
            if arg == "<<<" or re.match(r"-[a-zA-Z]*c[a-zA-Z]*$", arg):
                return check(rest[i + 1], depth + 1)
    elif name == "eval":
        return check(" ".join(rest), depth + 1)
    elif name in WRAPPERS:
        # Wrapper options vary too much to parse: look at every later position.
        for i, arg in enumerate(rest):
            if os.path.basename(arg) in SHELLS | {"git", "gh", "eval"}:
                found = check_words(rest[i:], depth)
                if found:
                    return found
    return None


def check(text, depth=0):
    if depth > 5:
        raise ValueError("nested too deeply")
    text = text.replace("\\\n", " ")
    scripts = []

    def drop_heredoc(m):
        # A heredoc is plain text unless it is fed to a shell.
        if re.search(r"(^|[\s;&|(/])(%s)\b" % "|".join(SHELLS), m.group(1) + m.group(4)):
            scripts.append(m.group(5))
        return m.group(1) + m.group(4) + "\n"

    text = HEREDOC.sub(drop_heredoc, text).replace("<<<", " <<< ")
    for body in scripts + list(substitutions(text)):
        found = check(body, depth + 1)
        if found:
            return found

    lexer = shlex.shlex(text, posix=True, punctuation_chars=";&|()`\n")
    lexer.whitespace = " \t\r"
    lexer.whitespace_split = True
    lexer.commenters = ""
    words = []
    for token in list(lexer) + [";"]:
        if token and set(token) <= SEPARATORS:
            found = check_words(words, depth)
            if found:
                return found
            words = []
        else:
            words.append(token)
    return None


try:
    data = json.loads(os.environ["HOOK_INPUT"])
    READ_ONLY = data.get("agent_type") in READ_ONLY_AGENTS
    here["dir"] = data.get("cwd") or os.getcwd()
    if data.get("tool_name") == "apply_patch":  # its input is a patch, not a command
        result = "edit" if READ_ONLY else None
    else:
        result = check(data["tool_input"]["command"])
except Exception:
    sys.exit(3)
sys.exit({None: 0, "push": 10, "send": 11, "destructive": 12, "readonly": 13,
          "edit": 14, "secret": 15, "main": 16}[result])
PY
status=$?

# Fallback (no python3, or a command that could not be split): plain text matching
# on the raw input. It may block a harmless mention, which is the safe direction.
case "$status" in
  0|10|11|12|13|14|15|16) ;;
  *)
    status=0
    raw=$(printf '%s' "$input" | sed 's/\\\\*[nrt]/ /g')
    has() { printf '%s' "$raw" | grep -Eq -- "$1"; }
    read_only_agent() { has '"agent_type"[[:space:]]*:[[:space:]]*"(reviewer|requirements-verifier)"'; }
    on_main() {
      case "$(git symbolic-ref --short -q HEAD 2>/dev/null)" in main|master) ;; *) return 1 ;; esac
      git rev-parse -q --verify HEAD >/dev/null 2>&1  # the very first commit may go there
    }
    if has '"tool_name"[[:space:]]*:[[:space:]]*"apply_patch"'; then
      if read_only_agent; then status=14; fi
    elif has '(^|[^[:alnum:]_.-])git([[:space:]]+-[^[:space:]]+([[:space:]]+[^[:space:]]+)?)*[[:space:]]+push([^[:alnum:]_-]|$)'; then
      status=10
    elif has '(^|[^[:alnum:]_.-])gh[[:space:]]+(pr[[:space:]]+(create|new|merge)|release)([^[:alnum:]_-]|$)'; then
      status=11
    elif has 'git[[:space:]]+reset[[:space:]].*--hard|git[[:space:]]+clean[[:space:]].*-([a-zA-Z]*f|-force)'; then
      status=12
    elif [ "${1:-}" = --codex ] && printf '%s' "$raw" | sed -E 's/\.env\.(example|sample|template)//g' |
         grep -Eq '(^|[[:space:]"/<>=@:])\.env([^[:alnum:]_-]|$)|/\.ssh(/|[^[:alnum:]_-]|$)'; then
      status=15
    elif read_only_agent &&
         has '(^|[^[:alnum:]_.-])git[[:space:]]+(add|am|apply|checkout|cherry-pick|clean|commit|fetch|merge|mv|pull|rebase|reset|restore|revert|rm|stash|switch|update-index|update-ref|worktree)([^[:alnum:]_-]|$)'; then
      status=13
    elif has '(^|[^[:alnum:]_.-])git([[:space:]]+-[^[:space:]]+([[:space:]]+[^[:space:]]+)?)*[[:space:]]+commit([^[:alnum:]_-]|$)' &&
         ! has 'git[[:space:]]+(switch|checkout)[[:space:]]+(-c|-b|--create)' && on_main; then
      status=16
    fi ;;
esac

case "$status" in
  10) echo "ブロック: git push は禁止されています。プッシュは人間が最終確認して行います。" >&2; exit 2 ;;
  11) echo "ブロック: GitHub への反映（gh pr create / merge、gh release）は禁止されています。人間が確認して行います。" >&2; exit 2 ;;
  12) echo "ブロック: 破壊的な git 操作（reset --hard / clean -f）は禁止されています。" >&2; exit 2 ;;
  13) echo "ブロック: レビュー担当と照合担当は、git の状態を変える操作（add / commit / switch / stash など）をできません。" >&2; exit 2 ;;
  14) echo "ブロック: レビュー担当と照合担当は、ファイルを編集できません。指摘や判定は報告に書いてください。" >&2; exit 2 ;;
  15) echo "ブロック: .env と ~/.ssh は、秘密情報を含むため扱えません。" >&2; exit 2 ;;
  16) echo "ブロック: main / master への直接コミットは禁止されています。作業ブランチに移ってからコミットしてください（例: git switch -c harness/<要件ID>）。" >&2; exit 2 ;;
esac
exit 0
