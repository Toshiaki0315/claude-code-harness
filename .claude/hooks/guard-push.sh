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
    sys.exit(3)  # not tested with older versions

SHELLS = {"sh", "bash", "zsh", "dash", "ksh"}
WRAPPERS = {"command", "builtin", "exec", "env", "sudo", "nohup", "nice", "time",
            "timeout", "uv", "xargs", "find"}
KEYWORDS = {"if", "then", "else", "elif", "do", "while", "until", "!", "{"}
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
# How the shell reads a command line.
PLAIN = re.compile(r"""#|[^ \t\r\n;&|()<>$`'"\\#]+""")
COMMENT = re.compile(r"#[^\n]*")
REDIRECTION = re.compile(r"(?:<<<|<<-?|&>>?[|!]?|<[>&]?|>>?[|!&]?)(?!\()")
DELIMITER = re.compile(r"""[ \t]*((?:\\.|'[^']*'|"[^"]*"|[^\s;&|()<>`'"\\])+)""", re.S)
SINGLE = re.compile(r"'([^']*)'")
ANSI_C = re.compile(r"\$'((?:\\.|[^'\\])*)'", re.S)
ESCAPES = {"n": "\n", "t": "\t"}
BACKTICKS = re.compile(r"`((?:\\.|[^`\\])*)`", re.S)
FEEDS_SHELL = re.compile(r"(^|[\s;&|(/])(%s)\b" % "|".join(SHELLS))


def expansion(text, at, quoted=False):
    """Read the $ or ` at this place. Yield what runs in there; return what stands for it, and its end."""
    if text.startswith("$(", at):
        yield "("
        at = yield from commands(text, at + 2, ")", sums=text.startswith("$((", at))
        yield ")"
    elif text.startswith("${", at):
        at = (yield from string(text, at + 2, "}", quoted))[1]
    elif text[at] == "`":
        m = BACKTICKS.match(text, at)
        yield "("
        yield from commands(re.sub(r'\\([`$\\"])' if quoted else r"\\([`$\\])", r"\1", m.group(1)))
        yield ")"
        at = m.end()
    else:
        return "$", at + 1
    return "$...", at


def string(text, at, end, quoted=True):
    """Read up to end: in double quotes, in ${...}, or all of a heredoc. Yield and return as above."""
    out = ""
    while text[at:at + 1] != end:
        c, piece = text[at], text[at]
        if c == "\\":
            piece, at = text[at:at + 2], at + 2
            if piece[1:] in ("$", "`", "\\", "\n", end):
                piece = piece[1:].strip("\n")
        elif c in "$`":
            piece, at = yield from expansion(text, at, quoted)
        elif c == '"' and end == "}":
            piece, at = yield from string(text, at + 1, '"')
        elif c == "'" and not quoted:
            at = SINGLE.match(text, at).end()
        else:
            at += 1
        out += piece
    return out, at + len(end)


def bodies(text, at, heredocs, end):
    """Read the heredocs that begin with this line. One that feeds a shell is a script, the rest is text."""
    line = re.split(r"(?<!\\)\n", text[:at - 1])[-1] if heredocs else ""
    while heredocs:
        sign, mark = heredocs.pop(0)
        plain = "".join(shlex.split(mark))
        m = re.compile(r"^%s%s(?:\r?\n|\Z%s)" % (r"\t*" if sign == "<<-" else "", re.escape(plain),
                                                 r"|(?=[ \t]*\))" if end else ""), re.M).search(text, at)
        body, at = text[at:m.start() if m else len(text)], m.end() if m else len(text)
        if plain == mark:  # without quotes, $(...) and `...` run in there
            body = (yield from string(body, 0, ""))[0]
        if FEEDS_SHELL.search(line):
            yield "("
            yield from commands(body)
            yield ")"
    return at


def commands(text, at=0, end="", heredocs=None, sums=False):
    """Read commands the way the shell does, up to end, and return where that is. Yield what runs, in
    that order: (words, files, joint) for a command, the files of its redirections and what follows it.
    "(" and ")" stand around what runs in a shell of its own. sums: in ((...)), `<<` is no heredoc."""
    heredocs = [] if heredocs is None else heredocs
    words, files, strings, group, word = [], [], [], False, None
    into, cases = words, 0  # where the next word belongs, and how many `case` are open
    while True:
        c, redirection = text[at:at + 1], REDIRECTION.match(text, at)
        if word is not None and (not c or c in " \t\r\n;&|()<>"):
            if not (redirection and re.match(r"(\d+|\{\w+\})$", word)):  # such as 2>
                into.append(word)
            word, into = None, words
        if text.startswith("\\\n", at):  # the line goes on
            at += 2
        elif redirection:
            sign, at = redirection.group(), redirection.end()
            if sign in ("<<", "<<-"):
                if not sums:
                    m = DELIMITER.match(text, at)
                    heredocs.append((sign, m.group(1)))
                    at = m.end()
            else:
                if sign == "<<<":
                    strings.append(sign)
                into = strings if sign == "<<<" else files
        elif not c or c in ";&|()\n":
            joint = text[at:at + 2] if text[at:at + 2] in ("&&", "||") else c
            if words or files or strings or group:
                yield words + strings, files, joint
            first = next((w for w in words if w not in KEYWORDS), "")
            cases += (first == "case") - (first == "esac")
            words, files, strings, group = [], [], [], c == "("
            into = words
            if c == end and not (c and cases > 0):  # in `case`, a ) stands behind each pattern
                return at + len(end)
            if not c:
                raise ValueError("not closed")
            at += len(joint)
            if c == "(":
                yield "("
                at = yield from commands(text, at, ")", heredocs, sums or text[at:at + 1] == "(")
                yield ")"
            elif c == "\n":
                at = yield from bodies(text, at, heredocs, end)
        elif c in " \t\r":
            at += 1
        elif c == "#" and word is None:
            at = COMMENT.match(text, at).end()
        else:
            if c == "\\":
                piece, at = text[at + 1:at + 2], at + 2
            elif c == "'":
                m = SINGLE.match(text, at)
                piece, at = m.group(1), m.end()
            elif c == '"':
                piece, at = yield from string(text, at + 1, '"')
            elif text.startswith("$'", at):
                m = ANSI_C.match(text, at)
                piece = re.sub(r"(?s)\\(.)", lambda e: ESCAPES.get(e.group(1), e.group(1)), m.group(1))
                at = m.end()
            elif c in "$`":
                piece, at = yield from expansion(text, at)
            elif c in "<>":  # <(...) and >(...)
                yield "("
                at = yield from commands(text, at + 2, ")")
                yield ")"
                piece = "$..."
            else:
                m = PLAIN.match(text, at)
                piece, at = m.group(), m.end()
            word = (word or "") + piece


def changes_git_state(sub, args):
    if sub in ("stash", "worktree"):
        return args[:1] not in (["list"], ["show"])
    if sub in ("branch", "tag"):
        # --delete, --move and so on. Git also takes the beginning of a long option.
        if any(re.match(r"-[dDmMcCfu]|--(d|mo|cop|forc|se|u|e)", a) for a in args):
            return True
        return bool(args) and not any(a.startswith("-") for a in args)
    return sub in GIT_CHANGES


def check_alias(value, depth, options=(), args=()):
    if value.startswith("!"):
        return check(value[1:], depth + 1)
    if depth > 5:
        raise ValueError("nested too deeply")
    return check_words(["git", *options, *shlex.split(value), *args], depth + 1)


def stored_alias(name):
    if not re.match(r"[A-Za-z][A-Za-z0-9-]*$", name):
        return ""
    return subprocess.run(["git", "config", "--get", "alias." + name], timeout=5,
                          stdout=subprocess.PIPE, universal_newlines=True).stdout.strip()


# Where the commands of this call run: the folder, and the branch of a repository once one of them
# switches. A switch that may fail is only hoped for: it counts as long as `&&` keeps the rest from
# running without it. One that never runs, since something before it failed, goes unnoticed.
# fresh: repositories that this call makes.
here = {"dir": "", "branches": {}, "hoped": {}, "fresh": set()}


def git(options, *args):
    """What git answers here, or None if it fails or the folder is not there yet."""
    if not os.path.isdir(here["dir"]):
        return None
    r = subprocess.run(["git", *options, *args], cwd=here["dir"], timeout=5, stdout=subprocess.PIPE,
                       stderr=subprocess.DEVNULL, universal_newlines=True)
    return r.stdout.strip() if r.returncode == 0 else None


def destination(sub, args, options):
    """Where `git switch` or `git checkout` leads: the branch ("" if it stays), and if that is sure."""
    def ref(name):  # the full name, "" for a commit without one, None if there is no such commit
        return git(options, "rev-parse", "-q", "--verify", "--symbolic-full-name", name)

    for a, after in zip(args, args[1:] + [""]):
        new = re.match(r"(-[a-zA-Z]*?[cCbB]|--(?:create|force-create|orphan)(?:=|$))(.*)", a, re.S)
        if new:
            name = new.group(2) or after
            return name, bool(re.search("[CB]$|force", new.group(1))) or ref("refs/heads/" + name) is None
    names = ["@{-1}" if a == "-" else a for a in args if a == "-" or not a.startswith("-")]
    if len(names) < 2 and any(re.match(r"-[a-zA-Z]*d|--det", a) for a in args):
        return "another", not names or ref(names[0]) is not None
    if len(names) != 1 or "--" in args[:-1]:
        return "", True  # only files change
    if names[0] in PROTECTED:
        return names[0], True
    found = ref(names[0])
    if found is None and sub == "checkout" and git(options, "ls-files", "--", names[0]):
        return "", True  # a file, not a branch
    if found and found.startswith("refs/heads/"):
        return found[len("refs/heads/"):], True
    return "another", found is not None and sub == "checkout"


def commits_to_main(options):
    """Would `git commit` add to main or master? The very first commit has to, so it may."""
    where = (here["dir"], *options)
    branch = (here["hoped"].get(where) or here["branches"].get(where)
              or git(options, "symbolic-ref", "--short", "-q", "HEAD"))
    return (branch in PROTECTED and where not in here["fresh"]
            and git(options, "rev-parse", "-q", "--verify", "HEAD") is not None)


def check_words(words, depth):
    while words and (words[0] in KEYWORDS or re.match(r"\w+=", words[0])):
        words = words[1:]
    if not words:
        return None
    if CODEX and any(SECRET.search(w) for w in words):
        return "secret"
    name, rest = os.path.basename(words[0]), words[1:]
    if name in ("cd", "pushd") and rest:
        here["dir"] = os.path.normpath(os.path.join(here["dir"], os.path.expanduser(rest[-1])))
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
        if sub == "reset" and any(re.match(r"--h(a|ar|ard)?$", a) for a in args):
            return "destructive"
        if sub == "clean" and any(re.match(r"-[a-zA-Z]*f|--f(o|or|orc|orce)?$", a) for a in args):
            return "destructive"
        if READ_ONLY and changes_git_state(sub, args):
            return "readonly"
        if sub == "commit" and commits_to_main(options):
            return "main"
        where = (here["dir"], *options)
        if sub in ("switch", "checkout"):
            branch, sure = destination(sub, args, options)
            if branch:
                here["hoped"][where] = branch
                if sure:
                    here["branches"][where] = branch
        elif sub == "init" and git(options, "rev-parse", "--show-prefix") != "":
            here["fresh"].add(where)  # a new repository, not the top of an old one
        if sub == "config":
            for key, value in zip(args, args[1:]):
                if key.lower().startswith("alias."):
                    return check_alias(value, depth)
        elif sub not in GIT_CHANGES | GIT_QUERIES:
            alias = stored_alias(sub)
            if alias:
                return check_alias(alias, depth, options, args)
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
    elif name in WRAPPERS or name.startswith("$"):
        # $SUDO and $(...) can be one, or nothing at all. Wrapper options vary too much to parse: look at every later position.
        for i, arg in enumerate(rest):
            if os.path.basename(arg) in SHELLS | {"git", "gh", "eval"}:
                found = check_words(rest[i:], depth)
                if found:
                    return found
    return None


def check(text, depth=0):
    if depth > 5:
        raise ValueError("nested too deeply")
    outside = []
    for step in commands(text):
        if step == "(":
            outside.append((here["dir"], dict(here["hoped"])))
            continue
        if step == ")":  # cd does not last, and a switch that was only hoped for does not count
            here["dir"], here["hoped"] = outside.pop()
            continue
        words, files, joint = step
        if CODEX and any(SECRET.search(f) for f in files):
            return "secret"
        found = check_words(words, depth)
        if found:
            return found
        if joint != "&&":
            here["hoped"] = {}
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
    # And once more without redirections, which can stand between the words: git 2>log push
    raw="$raw
$(printf '%s' "$raw" | sed -E 's/&?[0-9]*[<>]+[&|!]?[[:space:]]*[^[:space:];&|()<>"]+/ /g')"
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
    elif has 'git[[:space:]]+reset[[:space:]].*--h(a|ar|ard)?([^[:alnum:]_-]|$)|git[[:space:]]+clean[[:space:]].*-([a-zA-Z]*f|-force)'; then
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
