"""Answer create-new.sh's questions through a real pty and check what it creates.

Started by tests/run.sh. With a scenario name as argument, its screen is printed too.
"""
import concurrent.futures as cf, json, os, pathlib, re, select, shutil, signal, subprocess, sys, time
SRC = pathlib.Path(__file__).resolve().parent.parent
W = pathlib.Path(os.environ["WORK"]) / "questions"; W.mkdir()
PACKED = re.search(r'FILES="(.*?)"', (SRC / "make-zip.sh").read_text(), re.S).group(1).split()
CTRL_D, CTRL_C = object(), object()
signal.signal(signal.SIGINT, signal.SIG_DFL)  # ignored in background jobs, and inherited

def harness(d, master=False):
    for f in PACKED + (["make-zip.sh"] if master else []):
        (d / f).parent.mkdir(parents=True, exist_ok=True); shutil.copy2(SRC / f, d / f)
    return d

def run(cwd, answers, script="./create-new.sh", shell=None, env=None):
    m, s = os.openpty()
    e = {**os.environ, "TMPDIR": str(W), **(env or {})}
    p = subprocess.Popen((shell or []) + [script], cwd=cwd, stdin=s, stdout=s, stderr=s, start_new_session=True, env=e)
    os.close(s); buf = b""; todo = list(answers); end = time.time() + 40
    while time.time() < end:
        if select.select([m], [], [], 0.08)[0]:
            try: d = os.read(m, 65536)
            except OSError: break
            if not d: break
            buf += d
        elif buf.endswith(b": ") and todo:
            a = todo.pop(0); buf += b"<"
            if a is CTRL_C: os.killpg(p.pid, signal.SIGINT)
            else: os.write(m, b"\x04" if a is CTRL_D else (a + "\n").encode())
        elif p.poll() is not None: break
        elif buf.endswith(b": "): p.kill(); buf += b"\n!!! waiting for an answer that the test did not have"; break
    os.close(m); rc = p.wait(5)
    return rc, buf.decode("utf-8", "replace").replace("\r", ""), todo

def git(d, *a): return subprocess.run(["git", "-C", d, *a], capture_output=True, text=True).stdout.strip()
def setup(d): return next((d / "requirements").glob("*-setup.md")).read_text()
def allow(d): return json.loads((d / ".claude/settings.json").read_text())["permissions"]["allow"]
def rules(d): return (d / ".codex/rules/harness.rules").read_text()
def clean(d): return git(d, "status", "--porcelain") == "" and git(d, "rev-list", "--count", "HEAD") == "1"
CASES = {}
def case(f): CASES[f.__name__] = f; return f

@case
def in_place_react(b):
    d = harness(b / "my-app"); rc, o, left = run(d, ["", "1", "2", "", "タスクを管理するWebアプリ", "y"])
    c = (d / "CLAUDE.md").read_text(); s = setup(d)
    return [rc == 0, not left, "名前: my-app\n" in c, "概要: タスクを管理するWebアプリ\n" in c, "技術スタック: TypeScript + React + Vite\n" in c,
            "{{" not in c + (d / "README.md").read_text() + s, "React + Vite を使うのに必要な公式パッケージ" in s, "要記入" not in o,
            clean(d), not (d / "create-new.sh").exists(), "プッシュはしない" in o], o
@case
def in_place_rust_all_defaults(b):
    d = harness(b / "tool"); rc, o, left = run(d, ["", "2", "", "", "", ""])
    return [rc == 0, not left, "技術スタック: Rust\n" in (d / "CLAUDE.md").read_text(), "要記入" in o, "（後で記入）" in o, clean(d), "標準ライブラリのみ" in setup(d)], o
@case
def repository_with_history(b):  # no commit by the script, so that step 1 has to show how
    d = harness(b / "old"); git(d, "init", "-q", "-b", "main"); git(d, "commit", "-q", "--allow-empty", "-m", "x")
    rc, o, left = run(d, ["", "1", "2", "", "タスクを管理するWebアプリ", "y"]); steps = [l for l in o.splitlines() if l.startswith("       git ")]
    r = subprocess.run(["sh", "-e"], input="\n".join(steps), cwd=d, capture_output=True, text=True)
    return [rc == 0, not left, "要記入" not in o, "コミットは不要" not in o, r.returncode == 0, git(d, "status", "--porcelain") == "", "CLAUDE.md" in git(d, "ls-files").split("\n")], o
@case
def same_as_flag(b):
    d = harness(b / "x/same"); run(d, ["", "2", "", "", "", ""]); e = harness(b / "y/same")
    subprocess.run(["./create-new.sh", "--type", "rust"], cwd=e, capture_output=True, stdin=subprocess.DEVNULL)
    r = subprocess.run(["diff", "-r", "-x", ".git", d, e], capture_output=True, text=True); return [r.returncode == 0], r.stdout
@case
def tauri_from_typescript(b):
    d = harness(b / "t"); rc, o, _ = run(d, ["1", "1", "4", "", "x", "y"]); return [rc == 0, (d / "src-tauri").is_dir(), "TypeScript + Rust + Tauri v2" in o, clean(d)], o
@case
def tauri_from_rust(b):
    d = harness(b / "t"); rc, o, _ = run(d, ["1", "2", "3", "", "x", "y"]); return [rc == 0, (d / "src-tauri").is_dir(), clean(d)], o
@case
def rust_axum(b):
    d = harness(b / "api"); rc, o, _ = run(d, ["1", "2", "2", "", "x", "y"]); return [rc == 0, "Axum と、その動作・テストに必要なクレートのみ" in setup(d), "Rust + Axum" in (d / "CLAUDE.md").read_text()], o
@case
def nextjs_ignore(b):
    d = harness(b / "web"); rc, o, _ = run(d, ["1", "1", "3", "", "x", "y"]); return [rc == 0, ".next/" in (d / ".gitignore").read_text()], o
@case
def typed_framework(b):
    d = harness(b / "web"); rc, o, _ = run(d, ["1", "1", "5", "", "SvelteKit", "", "x", "y"]); return [rc == 0, "TypeScript + SvelteKit" in (d / "CLAUDE.md").read_text(), "入力してください" in o], o
@case
def godot(b):
    d = harness(b / "game"); rc, o, left = run(d, ["1", "3", "", "パズルゲーム", "y"]); return [rc == 0, not left, (d / "scenes").is_dir(), "概要: パズルゲーム" in (d / "CLAUDE.md").read_text(), clean(d)], o
@case
def python_fastapi(b):
    d = harness(b / "api"); rc, o, left = run(d, ["1", "4", "2", "", "予約API", "y"])
    a = allow(d); c = (d / "CLAUDE.md").read_text(); s = setup(d)
    return [rc == 0, not left, "技術スタック: Python + FastAPI\n" in c, "| テスト | `uv run --locked pytest` |" in c, "| lint | `uv run --locked ruff check` |" in c, "| 型検査 | `uv run --locked mypy .` |" in c, "- [ ] lint が通る" in s,
            "FastAPI とその動作・テストに必要なもの" in s, "ビルドバックエンドの `uv_build` のみ" in s, "ソースがパッケージとして読み込める" in s, "テスト以外からも読み込める" in s, "`uv run --locked mypy .` が終了コード0" in s, "ビルドが通る" not in s, "{{" not in c + s,
            {x for x in a if "uv" in x} == {f"Bash(uv run --locked {t}:*)" for t in ("pytest", "ruff check", "ruff format", "mypy")},
            not any("cargo" in x or "npm" in x for x in a), "db.sqlite3" not in (d / ".gitignore").read_text(), clean(d)], o
@case
def python_django_ignore(b):
    d = harness(b / "web"); rc, o, _ = run(d, ["1", "4", "3", "", "x", "y"]); i = (d / ".gitignore").read_text().split(); s = setup(d); return [rc == 0, "uv_build" not in s, "build-system" not in s, 'exclude = ["*.md"]' in s, "db.sqlite3" in i, ".venv/" in i, "Python + Django" in (d / "CLAUDE.md").read_text()], o
@case
def python_typed_framework(b):
    d = harness(b / "web"); rc, o, _ = run(d, ["1", "4", "4", "Flask", "", "x", "y"]); return [rc == 0, "Python + Flask" in (d / "CLAUDE.md").read_text(), "Flask とその動作" in setup(d)], o
@case
def python_without_uv(b):
    d = harness(b / "api"); rc, o, left = run(d, ["1", "5", "Python", "FastAPI", "pytest", "", "ruff check .", "python3 -m black .", "", "予約API", "y"])
    a = allow(d); c = (d / "CLAUDE.md").read_text(); s = setup(d)
    return [rc == 0, not left, {"Bash(pytest:*)", "Bash(ruff check .:*)", "Bash(python3 -m black .:*)"} <= set(a), not any("cargo" in x or "npm" in x for x in a),
            "| テスト | `pytest` |" in c, "| ビルド | `なし` |" in c, "ビルドが通る" not in s, "`ruff check .` が終了コード0" in s, "{{" not in c + s, "Python + FastAPI" in c, clean(d),
            all(f"pattern = [{x}], decision = \"allow\"" in rules(d) for x in ('"pytest"', '"ruff", "check", "."', '"python3", "-m", "black", "."')), rules(d).count('"allow"') == 3], o
@case
def risky_commands_refused(b):
    d = harness(b / "r"); bad = ["git push", "rm -rf /", "/bin/sh -c x", 'x"y', "a && b", "a|b", "FOO=1 pytest", "$(id)", "curl example.com"]
    rc, o, left = run(d, ["1", "5", "Go", ""] + bad + ["go test ./...", "make", "", "", "", "x", "y"])
    a = allow(d); return [rc == 0, not left, '["go", "test", "./..."]' in rules(d), rules(d).count('"allow"') == 1, "Bash(go test ./...:*)" in a, "Bash(make)" in a, len([x for x in a if not x.startswith("Bash(git ")]) == 4, "Bash(git push:*)" in json.loads((d / ".claude/settings.json").read_text())["permissions"]["deny"]], o + str(a)
@case
def text_is_not_executed(b):
    d = harness(b / "inj"); t = "$(touch pwned) `touch pwned` \\1 & | \"q\" 'q' {{x}} %s"
    rc, o, _ = run(d, ["1", "1", "5", "F$(touch pwned)&|", "N`touch pwned`&|", t, "y"])
    c = (d / "CLAUDE.md").read_text(); return [rc == 0, not list(b.rglob("pwned")), "概要: " + t + "\n" in c, "名前: N`touch pwned`&|\n" in c, t in (d / "README.md").read_text(), "F$(touch pwned)&|" in setup(d)], o
@case
def other_place_with_retries(b):
    d = harness(b / "h"); (b / "used").mkdir(); (b / "used/f").write_text("keep"); (b / "empty").mkdir()
    rc, o, left = run(d, ["2", "", "inside", str(b / "no/such"), str(b / "used"), str(b) + "/new\\ app/", "1", "1", "", "x", "y"])
    n = b / "new app"; return [rc == 0, not left, "名前: new app" in (n / "CLAUDE.md").read_text(), clean(n), (d / "create-new.sh").exists(), "二重" in o, "親ディレクトリがありません" in o, "既に存在" in o, (b / "used/f").read_text() == "keep", "--dir" not in o], o
@case
def empty_folder_home_and_relative(b):
    h = harness(b / "h"); home = b / "home"; (home / "p/ready").mkdir(parents=True); out = []
    r1 = run(h, ["2", "~/p/ready", "2", "", "", "x", "y"], env={"HOME": str(home)})
    (b / "cwd").mkdir(); r2 = run(b / "cwd", ["rel", "2", "", "", "x", "y"], script=str(h / "create-new.sh"))
    return [r1[0] == 0, (home / "p/ready/CLAUDE.md").exists(), r2[0] == 0, (b / "cwd/rel/CLAUDE.md").exists(), "このフォルダをそのまま使う" not in r2[1]], r1[1] + r2[1]
@case
def master_is_never_initialised(b):
    d = harness(b / "m", master=True); rc, o, left = run(d, ["sub", str(b / "made"), "2", "", "", "x", "y"])
    return [rc == 0, not left, "このフォルダをそのまま使う" not in o, "二重" in o, (b / "made/CLAUDE.md").exists(), (d / "create-new.sh").exists(), "{{プロジェクト名}}" in (d / "CLAUDE.md").read_text()], o
def untouched(b, answers, want):
    d = harness(b / "c"); (b / "ok").mkdir(); snap = lambda: sorted((str(f), f.read_bytes()) for f in b.rglob("*") if f.is_file())
    x = snap(); rc, o, _ = run(d, answers); return [rc != 0, "!!!" not in o, x == snap(), not (d / ".git").exists(), want in o], o + f"\nrc={rc}"
@case
def answer_no(b): return untouched(b, ["", "1", "1", "", "", "n"], "何も作成していません")
@case
def ctrl_d(b): return untouched(b, ["", "1", CTRL_D], "何も作成していません")
@case
def ctrl_c(b): return untouched(b, ["", "1", CTRL_C], "フレームワーク")
@case
def wrong_numbers_and_full_width(b):
    d = harness(b / "w"); rc, o, left = run(d, ["9", "abc", "１", "", "0", "２", "", "日本語の名前", "x", "maybe", "はい"]); return [rc == 0, not left, o.count("番号を入力してください") == 4, "名前: 日本語の名前" in (d / "CLAUDE.md").read_text()], o
@case
def already_initialised(b):
    d = harness(b / "i"); run(d, ["", "2", "", "", "x", "y"]); shutil.copy2(SRC / "create-new.sh", d); rc, o, _ = run(d, [""]); return [rc == 1, "初期化済み" in o], o
for name, sh in {"dash": ["dash"], "bash_posix": ["bash", "--posix"], "zsh_sh": ["zsh", "--emulate", "sh"]}.items():
    if not shutil.which(sh[0]): continue
    def f(b, sh=sh):
        d = harness(b / "s"); rc, o, _ = run(d, ["", "5", "Python", "", "pytest", "", "", "", "", "概要", "y"], shell=sh); return [rc == 0, "Bash(pytest:*)" in allow(d), clean(d)], o
    CASES["shell_" + name] = f
LOCALES = subprocess.run(["locale", "-a"], capture_output=True, text=True, errors="replace").stdout.lower().replace("-", "")
for loc in ("C", "ja_JP.UTF-8"):
    if loc.lower().replace("-", "") not in LOCALES.split(): continue
    def f(b, loc=loc):
        d = harness(b / "l"); rc, o, _ = run(d, ["", "１", "2", "名前", "概要です", "y"], env={"LC_ALL": loc}); return [rc == 0, "概要: 概要です" in (d / "CLAUDE.md").read_text(), clean(d)], o
    CASES["locale_" + loc] = f

def go(n):
    b = W / n; b.mkdir()
    try: checks, out = CASES[n](b)
    except Exception as e: return n, [False], repr(e)
    return n, checks, out
bad = total = 0
with cf.ThreadPoolExecutor(8) as ex:
    for n, checks, out in ex.map(go, CASES):
        total += len(checks)
        if not all(checks): bad += checks.count(False); print("NG", n, checks, "\n" + out[-1800:])
        if n == (sys.argv[1] if len(sys.argv) > 1 else None): print(out)
print(f"{len(CASES)} scenarios, {total} checks, {bad} failed; leftovers in TMPDIR: {[p.name for p in W.glob('harness-*')]}")
sys.exit(bad > 0 or any(W.glob('harness-*')))
