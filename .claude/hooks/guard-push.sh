#!/bin/sh
# PreToolUse hook: block pushing, other outbound sends and destructive git commands.
# The read-only agents (reviewer, requirements-verifier) may not change git state either.
# The hook input JSON arrives on stdin. Exit 2 blocks the tool call, and stderr is
# passed to Claude as the reason.
#
# This is one layer of several and not complete: commands hidden in script files,
# variables or pipes into a shell (`echo ... | sh`) are not seen here.
# The human reviewing the diff before pushing is the last line of defence.

input=$(cat)

# Preferred path: split the command into words, so that a commit message that merely
# mentions a push passes while `bash -c 'git push'` and `/usr/bin/git push` do not.
# Exit codes: 0 = allowed, 10-13 = blocked (see below), anything else = undecided.
HOOK_INPUT="$input" python3 -I - 2>/dev/null <<'PY'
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


def check_words(words, depth):
    while words and (words[0] in KEYWORDS or re.match(r"\w+=", words[0])):
        words = words[1:]
    if not words:
        return None
    name, rest = os.path.basename(words[0]), words[1:]
    if name == "git":
        while rest and rest[0].startswith("-"):
            alias = re.match(r"alias\.[^=]+=(.*)", rest[1], re.S | re.I) if rest[0] == "-c" and rest[1:] else None
            if alias:
                found = check_alias(alias.group(1), depth)
                if found:
                    return found
            rest = rest[2:] if rest[0] in GIT_OPTS_WITH_VALUE else rest[1:]
        sub, args = (rest[0], rest[1:]) if rest else ("", [])
        if sub == "push":
            return "push"
        if sub == "reset" and "--hard" in args:
            return "destructive"
        if sub == "clean" and any(re.match(r"-[a-zA-Z]*f|--force$", a) for a in args):
            return "destructive"
        if READ_ONLY and changes_git_state(sub, args):
            return "readonly"
        if sub == "config":
            for key, value in zip(args, args[1:]):
                if key.lower().startswith("alias."):
                    return check_alias(value, depth)
        elif sub not in GIT_CHANGES | GIT_QUERIES:
            alias = stored_alias(sub)
            if alias:
                return check_alias(alias, depth)
    elif name == "gh":
        if rest[:2] == ["pr", "create"] or rest[:1] == ["release"]:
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
    result = check(data["tool_input"]["command"])
except Exception:
    sys.exit(3)
sys.exit({None: 0, "push": 10, "send": 11, "destructive": 12, "readonly": 13}[result])
PY
status=$?

# Fallback (no python3, or a command that could not be split): plain text matching
# on the raw input. It may block a harmless mention, which is the safe direction.
case "$status" in
  0|10|11|12|13) ;;
  *)
    status=0
    raw=$(printf '%s' "$input" | sed 's/\\\\*[nrt]/ /g')
    has() { printf '%s' "$raw" | grep -Eq -- "$1"; }
    if has '(^|[^[:alnum:]_.-])git([[:space:]]+-[^[:space:]]+([[:space:]]+[^[:space:]]+)?)*[[:space:]]+push([^[:alnum:]_-]|$)'; then
      status=10
    elif has '(^|[^[:alnum:]_.-])gh[[:space:]]+(pr[[:space:]]+create|release)([^[:alnum:]_-]|$)'; then
      status=11
    elif has 'git[[:space:]]+reset[[:space:]].*--hard|git[[:space:]]+clean[[:space:]].*-([a-zA-Z]*f|-force)'; then
      status=12
    elif has '"agent_type"[[:space:]]*:[[:space:]]*"(reviewer|requirements-verifier)"' &&
         has '(^|[^[:alnum:]_.-])git[[:space:]]+(add|am|apply|checkout|cherry-pick|clean|commit|fetch|merge|mv|pull|rebase|reset|restore|revert|rm|stash|switch|update-index|update-ref|worktree)([^[:alnum:]_-]|$)'; then
      status=13
    fi ;;
esac

case "$status" in
  10) echo "ブロック: git push は禁止されています。プッシュは人間が最終確認して行います。" >&2; exit 2 ;;
  11) echo "ブロック: 外部送信（gh pr create / gh release）は禁止されています。" >&2; exit 2 ;;
  12) echo "ブロック: 破壊的な git 操作（reset --hard / clean -f）は禁止されています。" >&2; exit 2 ;;
  13) echo "ブロック: レビュー担当と照合担当は、git の状態を変える操作（add / commit / switch / stash など）をできません。" >&2; exit 2 ;;
esac
exit 0
