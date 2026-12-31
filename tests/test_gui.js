// Check the parts of gui.html that work without a screen: the review of a requirement and the
// reading of the logs of run-loop.sh. Started by tests/run.sh. Usage: node tests/test_gui.js
"use strict";
const fs = require("fs"), path = require("path"), vm = require("vm");
const html = fs.readFileSync(path.join(__dirname, "../gui.html"), "utf8");
const script = html.match(/<script>([\s\S]*)<\/script>/)[1];
const pure = script.match(/\/\* -+ 画面に触れない処理（ここから[\s\S]*?画面に触れない処理（ここまで） -+ \*\//)[0];
const g = vm.createContext({}); vm.runInContext(pure, g);
let pass = 0, fail = 0;
function ok(name, good, detail) { if (good) pass++; else { fail++; console.log("NG: " + name, detail === undefined ? "" : JSON.stringify(detail)); } }
const same = (name, got, want) => ok(name, JSON.stringify(got) === JSON.stringify(want), got);

// The page as a whole
new vm.Script(script);
const ids = [...html.matchAll(/\sid="([^"]+)"/g)].map(m => m[1]);
ok("ids are unique", new Set(ids).size === ids.length);
const used = [...script.matchAll(/(?:getElementById|val|setVal)\("([^"]+)"/g)].map(m => m[1]);
same("every id in the script exists", used.filter(i => !ids.includes(i)), []);
const names = a => [...html.matchAll(new RegExp(`data-${a}="([^"]+)"`, "g"))].map(m => m[1]);
same("tabs and panels match", names("tab"), names("panel"));
ok("links to tabs", names("go").every(n => names("tab").includes(n)));
ok("nothing is loaded or sent", !/(src|href)="|https?:\/\/(?!docs)|fetch\(|XMLHttpRequest|sendBeacon|@import/.test(html.replace(/\/\^https\?:.*?\//g, "")));

// Requirements
const good = { title: "t", id: "2026-12-31-x", purpose: "p", scope: "s", nonScope: "n", crits: [{ cond: "Spaceで止まる", verify: "テスト `a` が通る" }] };
const review = change => g.checkRequirement({ ...good, ...change }).map(x => x.level + ":" + x.text);
const crit = (cond, verify) => review({ crits: [{ cond, verify }] });
same("good requirement", review({}), []);
for (const [name, change] of Object.entries({ "no id": { id: "" }, "bad id": { id: "a b" }, "id with dots": { id: "a..b" }, "no scope": { scope: "" }, "no conditions": { crits: [] }, "template left": { purpose: "{{x}}" } }))
  ok(name, review(change).length === 1 && review(change)[0].startsWith("ng:"), review(change));
for (const change of [{ title: "" }, { purpose: "" }, { nonScope: "" }]) ok("only a warning", review(change).length === 1 && review(change)[0].startsWith("warn:"), change);
for (const [c, v] of [["a", ""], ["", "x"], ["a", "手動で確かめる"], ["a", "手動:"], ["a", "手動： "]]) ok("condition cannot be judged", crit(c, v).length === 1 && crit(c, v)[0].startsWith("ng:"), [c, v, crit(c, v)]);
ok("vague word", crit("画面が見やすい", "テスト a").length === 1);
same("a person may judge vague words", crit("画面が見やすい", "手動: 起動して、文字が読めること"), []);
same("commands", g.runCommands("a").map(c => c.text), ["/dev-loop requirements/a.md", "scripts/run-loop.sh requirements/a.md", "$dev-loop requirements/a.md", "scripts/run-loop.sh --codex requirements/a.md"]);

// Verdicts, in the shapes that real reports have used
const verdicts = t => g.findVerdicts(t).map(v => [v.verdict, v.cond, v.why]);
same("table", verdicts("| 条件 | 判定 | 根拠 |\n|---|---|---|\n| `cargo build` が通る | 達成 | 成功 |\n| 2 | b | **未達成** | x |"), [["達成", "`cargo build` が通る", "成功"], ["未達成", "b", "x"]]);
same("list", verdicts("- [達成] a — 根拠: b\n- [人間の確認待ち] c — 手順: d\n1. **判定不能**: e"), [["達成", "a", "根拠: b"], ["人間の確認待ち", "c", "手順: d"], ["判定不能", "e", ""]]);
same("verdict at the end", verdicts("- ビルドが通る: 達成（成功）\n- [x] テスト — 未達成"), [["達成", "ビルドが通る", "成功"], ["未達成", "テスト", ""]]);
same("sums and sentences are no verdicts", verdicts("- 要件照合: 達成4 / 未達成0\n- 達成 4 / 未達成 0\n- 照合: 受け入れ条件4件すべて達成。\n受け入れ条件はすべて達成しました。\n## 達成\n- 達成したものはない"), []);

// Logs
const claude = d => JSON.stringify({ type: "result", subtype: "success", is_error: false, result: "", ...d });
const codex = (...e) => e.map(x => JSON.stringify(x)).join("\n");
const analyze = files => g.analyzeRun(g.groupRuns(Object.entries(files).map(([n, t]) => g.readLog(n, t)))[0]);
const DONE = "- [達成] a — b\nHARNESS_RESULT=success";
let r = analyze({ "run-1.json": claude({ result: DONE, duration_ms: 122249, total_cost_usd: 1.1225, permission_denials: [{ tool_name: "Bash", tool_input: { command: "x\ny" } }, { tool_name: "Bash", tool_input: { command: "x" } }, { tool_name: "Edit", tool_input: { file_path: "f" } }] }), "check-1.log": "== a\r\nOK: a\r\n" });
ok("success", r.state[0] === "ok" && r.verdicts.length === 1 && !r.report.includes("HARNESS_RESULT"), r);
same("refused", r.denied, ["Bash: x（2回）", "Edit: f"]);
ok("usage", r.usage.some(u => u[1] === "2分2秒") && r.usage.some(u => u[1].startsWith("$1.12")), r.usage);
const state = files => analyze(files).state[0] + analyze(files).state[1];
ok("success, but the check failed", state({ "run-1.json": claude({ result: DONE }), "check-1.log": "OK: a\nNG: b（終了コード 1）" }).startsWith("ng成功と報告"));
ok("success without the check is not a success", state({ "run-1.json": claude({ result: DONE }) }).startsWith("warn"));
ok("a check without commands is not a success", state({ "run-1.json": claude({ result: DONE }), "check-1.log": "" }).startsWith("warn"));
ok("the last result counts", state({ "run-1.json": claude({ result: DONE + "\nHARNESS_RESULT=failure" }) }).startsWith("ng要件"));
ok("success with an unmet condition", state({ "run-1.json": claude({ result: "- [未達成] c\n" + DONE }), "check-1.log": "OK: a" }).startsWith("warn成功と報告"));
ok("a person has to look", analyze({ "run-1.json": claude({ result: "- [人間の確認待ち] c\n" + DONE }), "check-1.log": "OK: a" }).state[2].startsWith("「人間の確認待ち」"));
ok("no result line", state({ "run-1.json": claude({ result: "x" }) }).startsWith("warn成否の記録"));
ok("error", analyze({ "run-1.json": claude({ is_error: true, result: "Failed to authenticate" }) }).reason === "Failed to authenticate");
ok("out of budget", analyze({ "run-1.json": claude({ subtype: "error_max_budget_usd", result: undefined }) }).state[2].includes("error_max_budget_usd"));
ok("broken log", state({ "run-1.json": '{"type":' }).startsWith("ng最後まで"));
const item = i => ({ type: "item.completed", item: i }), END = { type: "turn.completed", usage: { input_tokens: 1234, cached_input_tokens: 1000, output_tokens: 5 } };
r = analyze({ "run-2-9.jsonl": codex({ type: "thread.started" }, item({ type: "command_execution", command: "/bin/zsh -lc 'cargo test'", status: "failed", exit_code: 101 }), END), "run-2-9.txt": DONE, "check-2-9.log": "OK: a" });
ok("codex", r.state[0] === "ok" && r.failed[0] === "'cargo test'" && r.denied === null && r.usage[0][1].includes("1,234"), r);
ok("codex without the report file", analyze({ "run-2.jsonl": codex(item({ type: "agent_message", text: DONE }), END) }).verdicts.length === 1);
ok("codex failed", analyze({ "run-2.jsonl": codex({ type: "turn.failed", error: { message: "limit" } }) }).reason === "limit");
ok("codex still running", state({ "run-2.jsonl": codex({ type: "turn.started" }) }).startsWith("ng最後まで"));
same("runs, newest first", g.groupRuns(["run-20260101-1.json", "check-20260101-1.log", "run-20260102-1.jsonl", "a.md"].map(n => g.readLog(n, "x"))).map(x => x.run), ["20260102-1", "20260101-1"]);
same("pasted logs", [claude({}), codex({ type: "thread.started" }, END), "== a\nOK: a", "report"].map(t => g.readLog("", t).kind), ["claude", "codex", "check", "report"]);

console.log(`[gui] passed=${pass} failed=${fail}`);
process.exit(fail ? 1 : 0);
