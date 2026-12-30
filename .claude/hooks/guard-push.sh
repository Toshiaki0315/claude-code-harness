#!/bin/sh
# PreToolUse hook: block pushing, other outbound sends and destructive git commands.
# The hook input JSON arrives on stdin. Exit 2 blocks the tool call, and stderr is
# passed to Claude as the reason.
#
# This is one layer of several and not complete: commands hidden in script files,
# variables or pipes into a shell (`echo ... | sh`) are not seen here.
# The human reviewing the diff before pushing is the last line of defence.

input=$(cat)

# Preferred path: split the command into words, so that a commit message that merely
# mentions a push passes while `bash -c 'git push'` and `/usr/bin/git push` do not.
# Exit codes: 0 = allowed, 10-12 = blocked (see below), anything else = undecided.
HOOK_INPUT="$input" python3 -I - 2>/dev/null <<'PY'
import json, os, re, shlex, sys

if sys.version_info < (3, 8):
    sys.exit(3)  # shlex cannot split on operators properly before 3.8

SHELLS = {"sh", "bash", "zsh", "dash", "ksh"}
WRAPPERS = {"command", "builtin", "exec", "env", "sudo", "nohup", "nice", "time",
            "timeout", "xargs", "find"}
KEYWORDS = {"if", "then", "else", "elif", "do", "while", "until", "!", "{", "time"}
GIT_OPTS_WITH_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace",
                       "--exec-path", "--config-env"}
SEPARATORS = set(";&|()`\n")
HEREDOC = re.compile(
    r"([^\n]*)<<-?[ \t]*(['\"]?)(\w+)\2([^\n]*)\n(.*?)(?:\n[ \t]*\3(?=\W|$)|\Z)", re.S)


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


def check_words(words, depth):
    while words and (words[0] in KEYWORDS or re.match(r"\w+=", words[0])):
        words = words[1:]
    if not words:
        return None
    name, rest = os.path.basename(words[0]), words[1:]
    if name == "git":
        while rest and rest[0].startswith("-"):
            rest = rest[2:] if rest[0] in GIT_OPTS_WITH_VALUE else rest[1:]
        sub, args = (rest[0], rest[1:]) if rest else ("", [])
        if sub == "push":
            return "push"
        if sub == "reset" and "--hard" in args:
            return "destructive"
        if sub == "clean" and any(re.match(r"-[a-zA-Z]*f|--force$", a) for a in args):
            return "destructive"
    elif name == "gh":
        if rest[:2] == ["pr", "create"] or rest[:1] == ["release"]:
            return "send"
    elif name in SHELLS:
        for i, arg in enumerate(rest[:-1]):
            if re.match(r"-[a-zA-Z]*c[a-zA-Z]*$", arg):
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

    text = HEREDOC.sub(drop_heredoc, text)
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
    result = check(json.loads(os.environ["HOOK_INPUT"])["tool_input"]["command"])
except Exception:
    sys.exit(3)
sys.exit({None: 0, "push": 10, "send": 11, "destructive": 12}[result])
PY
status=$?

# Fallback (no python3, or a command that could not be split): plain text matching
# on the raw input. It may block a harmless mention, which is the safe direction.
case "$status" in
  0|10|11|12) ;;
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
    fi ;;
esac

case "$status" in
  10) echo "ブロック: git push は禁止されています。プッシュは人間が最終確認して行います。" >&2; exit 2 ;;
  11) echo "ブロック: 外部送信（gh pr create / gh release）は禁止されています。" >&2; exit 2 ;;
  12) echo "ブロック: 破壊的な git 操作（reset --hard / clean -f）は禁止されています。" >&2; exit 2 ;;
esac
exit 0
