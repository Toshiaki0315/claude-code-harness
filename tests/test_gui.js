// Check the parts of gui.html that work without a screen: the review of a requirement, the reading
// of the logs of run-loop.sh and of a project folder, and the judgement of permission rules.
// Started by tests/run.sh. Usage: node tests/test_gui.js
"use strict";
const fs = require("fs"), path = require("path"), vm = require("vm");
const file = f => fs.readFileSync(path.join(__dirname, "..", f), "utf8");
const html = file("gui.html");
const script = html.match(/<script>([\s\S]*)<\/script>/)[1];
const pure = script.match(/\/\* -+ 画面に触れない処理（ここから[\s\S]*?画面に触れない処理（ここまで） -+ \*\//)[0];
const g = vm.createContext({ TextDecoder }); vm.runInContext(pure, g);
let pass = 0, fail = 0;
function ok(name, good, detail) { if (good) pass++; else { fail++; console.log("NG: " + name, detail === undefined ? "" : JSON.stringify(detail)); } }
const same = (name, got, want) => ok(name, JSON.stringify(got) === JSON.stringify(want), got);

// The page as a whole
new vm.Script(script);
const ids = [...html.matchAll(/\sid="([^"]+)"/g)].map(m => m[1]);
ok("ids are unique", new Set(ids).size === ids.length);
const used = [...script.matchAll(/(?:getElementById|val|setVal|byId|say|dropZone)\("([^"]+)"/g)].map(m => m[1]);
same("every id in the script exists", used.filter(i => !ids.includes(i)), []);
const names = a => [...html.matchAll(new RegExp(`data-${a}="([^"]+)"`, "g"))].map(m => m[1]);
same("tabs and panels match", names("tab"), names("panel"));
ok("links to tabs", names("go").every(n => names("tab").includes(n)));
ok("nothing is loaded or sent", !/(src|href)="|https?:\/\/(?!docs)|fetch\(|XMLHttpRequest|sendBeacon|WebSocket|EventSource|@import/.test(html.replace(/\/\^https\?:.*?\//g, "")));
// The page writes two things only: the lines 優先順位 and 見積 of a requirement, when somebody changes them in the PBL. Every way to write is in these two functions, and only this change uses them.
const body = name => script.match(new RegExp(`\\n((?:async )?function ${name}\\([\\s\\S]*?\\n\\}\\n)`))[1], count = (text, what) => text.split(what).length - 1;
const writers = ["mayWrite", "putText"].map(body), others = writers.reduce((s, f) => s.replace(f, ""), script), WRITES = /createWritable|showSaveFilePicker|removeEntry|create:\s*true|mode:\s*"readwrite"|\.move\(/g;
same("nothing else writes a file, or asks to", others.match(WRITES), null);
same("what the two functions use", writers.map(f => f.match(WRITES)), [['mode: "readwrite"', 'mode: "readwrite"'], ["createWritable"]]);
for (const [name, user] of [["putText", "writeLines"], ["writeLines", "changeLine"], ["mayWrite", "changeLine"]]) ok(`only ${user} uses ${name}`, count(body(user), name + "(") > 0 && count(script, name + "(") === count(body(user), name + "(") + 1);
ok("everything else is opened for reading", count(others, 'mode: "read"})') > 1 && (others.match(/(showDirectoryPicker|(query|request)Permission)\(\{/g) || []).length === count(others, 'mode: "read"})'));

// Icons and pictures. The page draws them itself, so no file is needed.
const art = script.match(/\/\* -+ 絵（ここから[\s\S]*?絵（ここまで） -+ \*\//)[0], d = vm.createContext({}); vm.runInContext(art, d);
const table = name => vm.runInNewContext("(" + script.match(new RegExp(`var ${name} = (\\{[\\s\\S]*?\\});\n`))[1] + ")");
function drawn(svg) {
  const open = [];
  for (const [tag, end, name, single] of svg.matchAll(/<(\/?)(\w+)[^<>]*?(\/?)>/g)) {
    if (!/^(svg|g|path|circle|rect|ellipse)$/.test(name)) return "unknown element " + tag;
    if (end ? open.pop() !== name : !single && !open.push(name)) return "wrong order at " + tag;
  }
  if (open.length || svg.replace(/<[^<>]*>/g, "")) return "not closed, or text outside of the elements";
  return /undefined|NaN|null|\sid=|url\(/.test(svg) || [...svg.matchAll(/ d="([^"]*)"/g)].some(m => !/^M[-MLHVCSQTAZ\d., ]+$/i.test(m[1])) ? "a value is wrong" : "ok";
}
for (const n of Object.keys(d.ICONS)) same("icon: " + n, drawn(d.iconSvg(n)), "ok");
for (const n of Object.keys(d.PICTURES)) same("picture: " + n, drawn(d.pictureSvg(n)), "ok");
const literals = (text, ...patterns) => patterns.flatMap(p => [...text.matchAll(p)].flatMap(m => [...m[1].matchAll(/"(\w+)"/g)].map(x => x[1])));
const page = script.replace(art, ""), shapes = table("SHAPES"), looks = table("LOOKS");
const icons = [...names("ic"), ...Object.values(shapes).map(x => x[0]), ...Object.values(looks).map(x => x.icon), ...Object.values(table("JUDGED")).map(x => x[2]),
  ...literals(page.replace(/, "round"\)/g, ")"), /\bicon\(([^)]*)\)/g, /\bmark\("\w+", (?:"[^"]*"|[^",]+), ([^,]+),/g, /\btitle\(([^,]+),/g, /"", ("\w+")\)/g, /\{icon:("\w+")/g, /\b(?:part|way)\(("\w+"), "/g, /\badd\(("\w+"), "[^"]*", \{/g)];
const pictures = [...names("pic"), ...Object.values(looks).map(x => x.pic), ...literals(page, /\bpic\(([^)]*)\)/g, /\b(?:empty|face)\(([^,)]*)/g, /\bpic:("\w+")/g)];
same("every icon in use exists", icons.filter(n => !d.ICONS[n]), []);
same("every picture in use exists", pictures.filter(n => !d.PICTURES[n]), []);
same("no icon is left over", Object.keys(d.ICONS).filter(n => !icons.includes(n) && !art.includes(`badge("${n}"`) && !art.includes(`, "${n}")`)), []);
same("no picture is left over", Object.keys(d.PICTURES).filter(n => !pictures.includes(n)), []);
same("every template has an icon", g.TEMPLATES.map(t => t.key).filter(k => !shapes[k]), []);
same("every state of a result has a face", [...pure.matchAll(/\bstate\("(\w+)"/g)].map(m => m[1]).filter(k => !looks[k]), []);
ok("movement stops by itself, and only for those who want it", !/infinite/.test(html) && html.split("prefers-reduced-motion:no-preference")[0].indexOf("animation:") < 0);

// Requirements
const good = { title: "t", id: "2026-12-31-x", purpose: "p", scope: "s", nonScope: "n", crits: [{ cond: "Spaceで止まる", verify: "テスト `a` が通る" }] };
const data = r => ({ fields: { fTitle: r.title, fId: r.id, fPurpose: r.purpose, fScope: r.scope, fNonScope: r.nonScope }, crits: r.crits.map(c => [c.cond, c.verify, false]), preserved: "" });
const review = change => g.checkRequirement(data({ ...good, ...change })).map(x => x.level + ":" + x.text);
const crit = (cond, verify) => review({ crits: [{ cond, verify }] });
same("good requirement", review({}), []);
for (const [name, change] of Object.entries({ "no id": { id: "" }, "bad id": { id: "a b" }, "id with dots": { id: "a..b" }, "id without an end": { id: "2026-12-31-" }, "no scope": { scope: "" }, "no conditions": { crits: [] }, "template left": { purpose: "{{x}}" } }))
  ok(name, review(change).length === 1 && review(change)[0].startsWith("ng:"), review(change));
for (const change of [{ title: "" }, { purpose: "" }, { nonScope: "" }]) ok("only a warning", review(change).length === 1 && review(change)[0].startsWith("warn:"), change);
for (const [c, v] of [["a", ""], ["", "x"], ["a", "手動で確かめる"], ["a", "手動:"], ["a", "手動： "]]) ok("condition cannot be judged", crit(c, v).length === 1 && crit(c, v)[0].startsWith("ng:"), [c, v, crit(c, v)]);
ok("vague word", crit("画面が見やすい", "テスト a").length === 1);
same("a person may judge vague words", crit("画面が見やすい", "手動: 起動して、文字が読めること"), []);
same("commands", g.runCommands("a").map(c => c.text), ["/dev-loop requirements/a.md", "scripts/run-loop.sh requirements/a.md", "$dev-loop requirements/a.md", "scripts/run-loop.sh --codex requirements/a.md"]);
same("where to correct it", g.checkRequirement({ fields: { ...data(good).fields, fScope: "a\n{{b}}" }, crits: [["{{c}}", "d"], ["e", ""]], preserved: "" }).map(x => x.at), ["fScope", "1:1"]);

// Requirement files: what is read is written again
const full = { fields: { fTitle: "一時停止", fId: "2026-12-31-pause", fDate: "2026-12-31", fStatus: "保留", fRank: "3", fSize: "M", fPurpose: "a\nb", fBackground: "c", fScope: "d\ne", fNonScope: "f", fConstraints: "g", fDone: "h", fQuestions: "", fRefs: "i" }, crits: [["x", "手動: y", true], ["z", "`w`", false]], preserved: "## メモ\n\n- m" };
const text = g.writeRequirement(full, "2027-01-01"), again = g.readRequirement(text);
const inOrder = d => [Object.keys(full.fields).map(k => d.fields[k]), d.crits, d.preserved];
same("written and read", inOrder(again.data), inOrder(full)); ok("and written again", g.writeRequirement(again.data, "x") === text);
same("counts", [again.sections, again.crits, again.unknown], [10, 2, 1]); ok("today without a date", g.writeRequirement({ ...full, fields: { ...full.fields, fDate: "" } }, "2027-01-01").includes("- 作成日: 2027-01-01\n"));
for (const f of ["requirements/example.md"]) { const r = g.readRequirement(file(f)); same("nothing is lost: " + f, g.lostLines(file(f), g.writeRequirement(r.data, "")), []); same("no mistakes: " + f, g.checkRequirement(r.data).filter(x => x.level === "ng"), []); }
same("a lost line is reported", g.lostLines("# 要件: a\n\n前書き\n\n## 目的\n\nb\n", g.writeRequirement(g.readRequirement("# 要件: a\n\n前書き\n\n## 目的\n\nb\n").data, "")), ["前書き"]);

const short = "# 要件: a\r\n\r\n- ID: b\r\n- 作成日: 2026-12-31\r\n\r\n## 目的\r\n\r\nc\r\n", shortData = g.readRequirement(short).data;
same("the same as the file", [g.sameRequirement(short, shortData), g.sameRequirement(short, { ...shortData, fields: { ...shortData.fields, fDate: "" } }), g.sameRequirement(short, { ...shortData, fields: { ...shortData.fields, fPurpose: "d" } }), g.sameRequirement(short + "\n### x\n\n前書き", shortData), g.sameRequirement("前書き\n" + short, shortData)], [true, true, false, false, false]);

// The PBL: what is still to be made, in the order of the ranks. scripts/dashboard.sh --next takes the first one (tests/test_dashboard.py).
same("rank", ["1", " 2 まで", "３", "1.5", "0", "未定", "", "{{1}}", "-1", undefined].map(x => g.rankOf(x)), [1, 2, 3, 1.5, 0, null, null, null, null, null]);
same("size", ["S", "m（ふつう）", "Ｌ", "S / M / L / ?", "?", "", "SS", "小", undefined].map(x => g.sizeOf(x)), ["S", "M", "L", "?", "?", "?", "?", "?", "?"]);
same("the template is undecided", [g.rankOf(g.readRequirement(file("requirements/_template.md")).data.fields.fRank), g.readRequirement(file("requirements/_template.md")).data.fields.fSize], [null, "?"]);
ok("a rank that is no number", review({}).length === 0 && g.checkRequirement({ ...data(good), fields: { ...data(good).fields, fRank: "高" } }).map(x => x.level + x.at).join() === "warnfRank");
const rows = ranks => ranks.map((rank, i) => ({ path: `requirements/${"abcdefgh"[i]}.md`, rank })), order = list => list && list.map(q => q.path[13]).join(""), P = x => x && `requirements/${x}.md`;
same("the smallest first, then by name, undecided ones last", order(rows([null, 3, 1, 1, null, 2]).sort(g.byRank)), "cdfbae");
same("where a move leads", [["b", { by: -1 }], ["b", { by: 1 }], ["c", { before: P("a") }], ["a", { before: "" }], ["a", { by: -1 }], ["c", { by: 1 }], ["a", { before: P("b") }], ["x", { by: 1 }], ["a", { before: P("x") }]].map(([q, to]) => order(g.shifted(rows([1, 2, 3]), P(q), to))), ["bac", "acb", "cab", "bca", null, null, null, null, null]);
let seed = 1, moves = 0; const dice = n => (seed = seed * 48271 % 2147483647) % n, wrong = [];
for (let i = 0; i < 4000; i++) {
  const list = rows(Array.from({ length: 1 + dice(8) }, () => [null, dice(5), dice(40) / 2][dice(3)])).sort(g.byRank), want = g.shifted(list, list[dice(list.length)].path, [{ by: -1 }, { by: 1 }, { before: list[dice(list.length)].path }, { before: "" }][dice(4)]);
  if (!want) continue;
  const edits = g.rankChanges(want), written = list.map(q => ({ ...q, ...edits.find(e => e.path === q.path) })); moves++;
  if (order(written.sort(g.byRank)) !== order(want) || edits.some(e => list.find(q => q.path === e.path).rank === e.rank)) wrong.push([list, order(want), edits]);
}
ok("the files always say the same as the page after a move", moves > 2000 && !wrong.length, wrong[0]);
same("no more files than necessary", [[1, 2, 3], [1, 2, null, null], [10, 20, 30], [null, null, null]].map(r => g.rankChanges(g.shifted(rows(r), P("b"), { by: -1 })).map(e => e.path[13] + e.rank).join()), ["b1,a2", "b1,a2", "b10,a20", "b1"]);

const HEAD = "# 要件: x\n\n- ID: a\n- 状態: 未着手\n", REST = "\n## 背景\n\n- 優先順位: 5\n- 見積: S\n", line = (l, name = "優先順位", value = 7) => { const t = g.withLine(HEAD + l + REST, name, value); return t && t.startsWith(HEAD) && t.endsWith(REST) && t.slice(HEAD.length, t.length - REST.length); };
same("only the number changes", ["- 優先順位: 2\n", "- 優先順位: 2（急ぎ）\n", "* 優先順位：３\n", "- 優先順位:   1.5 まで\n- 見積: S\n", "- 優先順位: 未定\n", "- 優先順位:\n", "- 優先順位: {{数字}}\n", "- 見積: S\n"].map(l => line(l)),
  ["- 優先順位: 7\n", "- 優先順位: 7（急ぎ）\n", "* 優先順位： 7\n", "- 優先順位:   7 まで\n- 見積: S\n", "- 優先順位: 7\n", "- 優先順位: 7\n", "- 優先順位: 7\n", "- 優先順位: 7\n- 見積: S\n"]);
same("only the estimate changes", ["- 見積: S\n", "- 見積: S / M / L / ?\n", "* 見積： ｍ（2日）\n", "- 見積: S（小さい）\n", "- 見積: ?（調べてから）\n", "- 見積:\n", "- 見積: 大きい\n", "- 見積: Small\n", "- 優先順位: 2（急ぎ）\n", ""].map(l => line(l, "見積", "L")),
  ["- 見積: L\n", "- 見積: L\n", "* 見積： L（2日）\n", "- 見積: L\n", "- 見積: L（調べてから）\n", "- 見積: L\n", "- 見積: L\n", "- 見積: L\n", "- 優先順位: 2（急ぎ）\n- 見積: L\n", "- 見積: L\n"]);
same("and back to unknown", line("- 見積: M（2日）\n", "見積", "?"), "- 見積: ?（2日）\n");
same("the line is added where there is none", [g.withLine("# x\r\n- ID: a\r\n\r\n## 目的\r\n", "優先順位", 2), g.withLine("# x\n\n## 目的\n", "見積", "M"), g.withLine("- ID: a", "優先順位", 2), g.withLine("- 見積: S\n- ID: a\n", "優先順位", 2)], ["# x\r\n- ID: a\r\n- 優先順位: 2\r\n\r\n## 目的\r\n", "# x\n\n- 見積: M\n\n## 目的\n", "- ID: a\n- 優先順位: 2", "- 見積: S\n- ID: a\n- 優先順位: 2\n"]);
same("the last one counts", g.withLine("- 優先順位: 1\n- 優先順位: 2\n", "優先順位", 3), "- 優先順位: 1\n- 優先順位: 3\n");
same("a comment is no line", [g.withLine("- ID: a\n<!--\n- 見積: S\n-->\n", "見積", "M"), line("- 見積: S <!-- a\nb -->\n", "見積", "M"), line("- 見積: <!-- a\nb --> S\n", "見積", "M")], ["- ID: a\n- 見積: M\n<!--\n- 見積: S\n-->\n", "- 見積: M <!-- a\nb -->\n", null]);
same("nor is a line put into one", [["優先順位", 2], ["見積", "M"]].map(x => g.withLine("- ID: a <!-- x\n-->\n", ...x)), [null, null]);
same("nor is it read", [g.readRequirement("- ID: a <!-- x -->\n- 優先順位: 2\n<!--\n- 優先順位: 1\n- 見積: S\n-->\n").data.fields].map(f => [f.fId, f.fRank, f.fSize]), [["a", "2", "?"]]);
same("the lines that the page may write", Object.keys(g.OWN_LINES), ["優先順位", "見積"]);
same("what counts as the same", [["優先順位", "a\n- 優先順位: 1\nb", "a\nb\n* 優先順位： 9"], ["見積", "a\n- 見積: S", "a\n- 見積: L"], ["優先順位", "a\nb", "a\nb "], ["優先順位", "a", "a\n優先順位: 1"], ["優先順位", "- 見積: S", "- 見積: L"], ["見積", "- 優先順位: 1", "- 優先順位: 2"], ["状態", "- 状態: a", "- 状態: b"]].map(x => g.onlyLine(...x)), [true, true, false, false, false, false, false]);

// Templates: only the blanks are left to write
const empty = { fields: { ...full.fields, fTitle: "", fId: "", fDate: "", fStatus: "未着手", fRank: "", fSize: "?", fPurpose: "", fBackground: "", fScope: "", fNonScope: "", fConstraints: "", fDone: "x", fRefs: "" }, crits: [["", "", false], ["既存のテストが全て通る", "テストコマンドが終了コード0", false]], preserved: "" };
for (const t of g.TEMPLATES) {
  const d = g.fillTemplate(t.key, empty, "2026-12-31", "npm test");
  if (t.key === "blank") { same("blank is blank", d, empty); continue; }
  const left = JSON.stringify(d).match(/\{\{[^{}]*\}\}/g) || [], done = JSON.parse(JSON.stringify(d).replace(/\{\{[^{}]*\}\}/g, "a")); done.fields.fId += "x";
  ok("template has blanks: " + t.key, left.length > 3 && g.checkRequirement(d).some(c => c.at === "fTitle"), left);
  same("template is complete: " + t.key, g.checkRequirement(done), []);
  ok("template uses the test command: " + t.key, JSON.stringify(d.crits).includes("`npm test` が終了コード0") && !JSON.stringify(d).includes("<テスト>"));
  ok("template survives a file: " + t.key, g.writeRequirement(g.readRequirement(g.writeRequirement(d, "")).data, "") === g.writeRequirement(d, ""));
}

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
const DONE = "- [達成] a — b\nHARNESS_RESULT=success", SESSION = "00000000-1111-4222-8333-444444444444";
let r = analyze({ "run-1.json": claude({ result: DONE, duration_ms: 122249, total_cost_usd: 1.1225, permission_denials: [{ tool_name: "Bash", tool_input: { command: "x\ny" } }, { tool_name: "Bash", tool_input: { command: "x" } }, { tool_name: "Edit", tool_input: { file_path: "f" } }] }), "check-1.log": "== a\r\nOK: a\r\n" });
ok("success", r.state[0] === "ok" && r.verdicts.length === 1 && !r.report.includes("HARNESS_RESULT"), r);
same("refused", r.denied, ["Bash: x（2回）", "Edit: f"]);
same("refused, for the judgement", r.refused, [{ tool: "Bash", target: "x\ny" }, { tool: "Edit", target: "f" }]);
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
ok("claude still running", state({ "run-1.json": "" }).startsWith("warnまだ終わっていません"));
const item = i => ({ type: "item.completed", item: i }), END = { type: "turn.completed", usage: { input_tokens: 1234, cached_input_tokens: 1000, output_tokens: 5 } };
r = analyze({ "run-2-9.jsonl": codex({ type: "thread.started" }, item({ type: "command_execution", command: "/bin/zsh -lc 'cargo test'", status: "failed", exit_code: 101 }), END), "run-2-9.txt": DONE, "check-2-9.log": "OK: a" });
ok("codex", r.state[0] === "ok" && r.failed[0] === "'cargo test'" && r.denied === null && r.usage[0][1].includes("1,234"), r);
ok("codex without the report file", analyze({ "run-2.jsonl": codex(item({ type: "agent_message", text: DONE }), END) }).verdicts.length === 1);
ok("codex failed", analyze({ "run-2.jsonl": codex({ type: "turn.failed", error: { message: "limit" } }) }).reason === "limit");
ok("codex, with a report but without the end of the turn", state({ "run-2-9.jsonl": codex({ type: "turn.started" }), "run-2-9.txt": DONE, "check-2-9.log": "OK: a" }).startsWith("ok"));
ok("codex failed after a report", state({ "run-2-9.jsonl": codex(END, { type: "turn.failed", error: { message: "x" } }), "run-2-9.txt": DONE }).startsWith("ng最後まで"));
ok("codex goes on after an error", state({ "run-2.jsonl": codex({ type: "error", message: "Reconnecting... 1/5" }) }).startsWith("warnまだ終わっていません") && state({ "run-2.jsonl": codex({ type: "error", message: "x" }, item({ type: "agent_message", text: "a" })) }).startsWith("warnまだ終わっていません"));
ok("codex stopped by an error", analyze({ "run-2.jsonl": codex(item({ type: "agent_message", text: "a" }), { type: "error", message: "You've hit your usage limit." }) }).cause === "limit");
ok("codex still running", state({ "run-2.jsonl": codex({ type: "turn.started" }) }).startsWith("warnまだ終わっていません"));
same("runs, newest first", g.groupRuns(["run-20260101-1.json", "check-20260101-1.log", "run-20260102-1.jsonl", "a.md"].map(n => g.readLog(n, "x"))).map(x => x.run), ["20260102-1", "20260101-1"]);
same("pasted logs", [claude({}), codex({ type: "thread.started" }, END), "== a\nOK: a", "report"].map(t => g.readLog("", t).kind), ["claude", "codex", "check", "report"]);

// Why a run stopped, with messages of Claude Code 2.1.358, and what to do next
for (const [message, cause] of Object.entries({ "Failed to authenticate: OAuth session expired and could not be refreshed": "login", "Not logged in · Please run /login": "login", "Failed to authenticate: this login reached its time limit": "login", "You've hit your session limit · resets 3pm": "limit", "You've reached your Fable limit for this week.": "limit", "API Error: 529 Overloaded": "network", "error_max_turns": "turns", "error_max_budget_usd: x": "budget", "?": "other" }))
  same("cause: " + message, analyze({ "run-1.json": claude({ is_error: true, result: message }) }).cause, cause);
const next = (files, ctx) => { const run = g.groupRuns(Object.entries(files).map(([n, t]) => g.readLog(n, t)))[0]; return g.nextSteps(run, g.analyzeRun(run), { id: "2026-12-31-x", ...ctx }); };
const cmds = steps => steps.flatMap(s => s.cmds), stop = (result, more) => ({ "run-1.json": claude({ is_error: true, result, session_id: SESSION, ...more }) });
const OK1 = { "run-1.json": claude({ result: DONE }), "check-1.log": "OK: a" }, LOOP = "scripts/run-loop.sh requirements/2026-12-31-x.md";
same("next: success", cmds(next(OK1)), ["git diff main...harness/2026-12-31-x", "git push -u origin harness/2026-12-31-x", "git switch main"]);
ok("next: conditions for a person come first", next(OK1, { manual: true })[0].text.includes("自分で確かめる条件") && next(OK1, { manual: true }).length === 4);
same("next: login", cmds(next(stop("Not logged in"))), ["claude auth login", "git status --short", LOOP, "claude --resume " + SESSION]);
same("next: usage limit, never from the start", cmds(next(stop("You've hit your session limit"))), ["claude --resume " + SESSION]);
same("next: turns", cmds(next(stop(undefined, { subtype: "error_max_turns" }))), ["claude --resume " + SESSION, "git status --short", "MAX_TURNS=400 " + LOOP]);
same("next: check failed", cmds(next({ ...OK1, "check-1.log": "NG: a" })), ["scripts/harness-check.sh", LOOP]);
same("next: failure", cmds(next({ "run-1.json": claude({ result: "HARNESS_RESULT=failure" }) })), ["git status --short", LOOP]);
same("next: codex", cmds(next({ "run-1-2.jsonl": codex({ type: "thread.started", thread_id: SESSION }, { type: "turn.failed", error: { message: "You've hit your usage limit." } }) })), ["codex resume " + SESSION]);
ok("next: every state has an answer", [OK1, { "run-1.json": "" }, stop("x"), { "run-1.json": claude({ result: DONE }) }, { "run-1.json": claude({ result: "x" }) }].every(f => next(f).length));
ok("next: a strange id or session never reaches a command", !/;|rm /.test(cmds(next(stop("x", { session_id: "a; rm -rf b" }), { id: "a; rm -rf b" })).concat(cmds(next(OK1, { id: "x;rm y" }))).join("\n")));
same("conditions for a person, from the requirement", g.manualItems(text, []), [{ cond: "x", how: "y" }]);
same("and from the report", g.manualItems("", g.findVerdicts("- [人間の確認待ち] c — 手順: d\n- [達成] e")), [{ cond: "c", how: "手順: d" }]);

// A project folder
same("blanks", g.findLeft("a", "x {{b}} {{c}}\n${{ secrets.X }}\n{{}}").map(x => x.line + x.text), ["1{{b}}", "1{{c}}", "3{{}}"]);
same("test command", ["| ビルド | `a` |\n| テスト | `npm test` |", "| テスト | `{{例: x}}` |", "| テスト | `なし` |", ""].map(g.testCommand), ["npm test", "", "", ""]);
const NOTE = "# x 経過\n\n- ブランチ: harness/x\n\n## 反復1\n- 実装: a\n- テスト: 失敗\n\n## 反復 2\n\n- **実装**: b\n- テスト: 合格\n";
same("progress", g.readNote(NOTE), { round: 2, steps: [["実装", true], ["テスト", true], ["レビュー", false], ["照合", false]], last: "テスト: 合格" });
same("before the first round", g.readNote("# x\n\n- ベースライン: 未整備\n"), { round: 0, steps: [["実装", false], ["テスト", false], ["レビュー", false], ["照合", false]], last: "ベースライン: 未整備" });
same("requirement of a report", [["ブランチ harness/b。", ["b"]], ["requirements/a.md と harness/b.", ["b"]], ["harness/<要件ID>, harness/c", []], ["requirements/example.md", []], ["- **要件ID**: `d`\n", []], ["要件IDとブランチ名", []]].map(x => g.findId(...x)), ["b", "b", "c", "", "d", ""]);
const T0 = g.runTime("20261231-100000"), min = 60000, req = id => ({ path: `requirements/${id}.md`, text: g.writeRequirement({ ...full, fields: { ...full.fields, fId: id, fStatus: "未着手" } }, "") });
const log = (name, body, at) => Object.assign(g.readLog(name, body), { modified: at });
const see = p => g.describeProject({ files: {}, reqs: ["a", "b"].map(req), logs: [], head: "main", branches: { main: 1 }, ...p });
const states = v => v.reqs.map(q => q.id + ":" + q.state[1]);
same("nothing has run", [states(see({})), see({}).live], [["b:未着手", "a:未着手"], null]);
let v = see({ logs: [log("run-20261231-100000.json", "", T0), log("a.md", NOTE, T0 + 5 * min)], head: "harness/a", branches: { main: 1, "harness/a": T0 + 7 * min } });
same("running", [states(v), v.live.id, v.live.unattended, v.live.note.round, v.live.last - T0], [["b:未着手", "a:実行中か、途中"], "a", true, 2, 7 * min]);
v = see({ logs: [log("a.md", NOTE, T0)], head: "harness/a", branches: { "harness/a": 1 } });
same("in a terminal", [states(v), v.live.unattended], [["b:未着手", "a:作業中"], false]);
v = see({ logs: [log("run-20261231-100000.json", claude({ result: "ブランチ: harness/a\n" + DONE }), T0 + 3 * min), log("check-20261231-100000.log", "OK: x", T0 + 4 * min), log("a.md", NOTE, T0 + 2 * min)], head: "harness/a", branches: { main: 1, "harness/a": T0 } });
same("finished", [states(v), v.live, v.runs.map(x => [x.id, x.ai])], [["b:未着手", "a:成功"], null, [["a", "Claude Code"]]]);
v = see({ logs: [log("run-20261231-100000.json", claude({ is_error: true, result: "Not logged in" }), T0 + 3 * min), log("b.md", NOTE, T0 + 2 * min)] });
same("stopped without a report", states(v), ["b:途中で停止", "a:未着手"]);
same("the word of a person counts", states(see({ reqs: [{ path: "requirements/a.md", text: text }] })), ["2026-12-31-pause:保留"]);
same("base branch", [see({}).base, see({ branches: { master: 1 } }).base], ["main", "master"]);

// The record of the loop. tests/test_dashboard.py compares what is read from it with scripts/dashboard.sh; here is what only this page does.
const SEC = Date.now() / 1000, at = (ago, event, more) => ({ at: SEC - ago, event, role: "", agent: "", session: "s", branch: "harness/a", run: "", ai: "claude", ...more });
const turn = (ago, more, ...steps) => steps.flatMap(([role, took, found, open]) => { const who = { ...more, role, agent: role + ago }, e = [at(ago, "SubagentStart", who)]; if (took) { ago -= took; e.push(at(ago, "SubagentStop", { ...who, found, open })); } return e; });
const [I, T, R, V] = g.ROLES, MET = { 達成: 1, 未達成: 0, 判定不能: 0, 人間の確認待ち: 1 }, OPEN = { 達成: 1, 未達成: 1, 判定不能: 0, 人間の確認待ち: 0 }, CLEAN = { 高: 0, 中: 0, 低: 2 };
const lines = (...e) => g.readEvents(e.map(x => JSON.stringify(x)).join("\n")), board = (events, p) => see({ events, branches: { main: 1, "harness/a": 1 }, head: "harness/a", ...p }), one = (events, p) => board(events, p).reqs.find(q => q.id === "a");
const good4 = [[I, 60], [T, 30], [R, 20, CLEAN], [V, 10, MET, [["人間の確認待ち", "x"]]]], word = (events, p) => one(events, p).state.join(":");
same("other lines are left out", g.readEvents('{"at": 2, "event": "Stop"}\nnot json\n[]\n5\n{"at": "x", "event": "Stop"}\n{"at": 1, "event": "SubagentStart", "role": "Explore"}\n{"at": 1, "event": "Stop", "session": 5, "found": 3, "open": "x"}\n{"at": 3, "eve').map(e => [e.at, e.session, e.found, e.open]), [[1, "", null, []], [2, "", null, []]]);
let ev = lines(...turn(400, {}, [I, 100], [T, 50], [R, 20, CLEAN], [V, 10, OPEN, [["未達成", "y"]]]), ...turn(200, {}, [I, 40], [T, 0]), at(150, "PermissionRequest", { role: T, agent: T + 160, what: "Bash: npm x" })), q = one(ev), w = q.loop;
same("rounds", g.roundsOf(w).map(r => [r.round, r.why, r.parts.map(t => t.open || Math.round(t.base))]), [[1, "要件照合の結果を受けてやり直し（達成 1・未達成 1）", [100, 50, 20, 10]], [2, "", [40, 1, 0, 0]]]);
same("history, the newest first", g.historyOf(w, q.events).map(h => [h.kind, h.who, h.what, h.time && (h.time.open || Math.round(h.time.base))]).slice(0, 4), [["going", "テスト 2回目", "実行中", 1], ["waiting", "テスト", "承認を求めた: Bash: npm x", null], ["done", "実装 2回目", "済み", 40], ["done", "要件照合 1回目", "達成 1・未達成 1", 10]].sort((a, b) => (b[0] === "waiting") - (a[0] === "waiting")));
same("somebody asks for permission", w.asking.map(a => [a.role, a.what]), [[T, "Bash: npm x"]]); same("and has got it", one(ev.concat(lines(at(1, "SubagentStop", { role: T, agent: T + 160 })))).loop.asking, []);
same("steps", g.ROLES.map(r => { const s = g.stageOf(w, r); return [s.count, ...s.state]; }), [[2, "done", "済み"], [2, "go", "実行中"], [1, "", "これから"], [1, "", "これから"]]);
same("nothing new for half an hour", [word(ev), word(lines(...turn(1900, {}, [I, 0]))), word(lines(...turn(1900, {}, [I, 0])), { logs: [log("a.md", NOTE, Date.now())] }), word(lines(...turn(1900, {}, [I, 0])), { branches: { "harness/a": Date.now() } })], ["go:実行中", "warn:動きなし", "go:実行中", "go:実行中"]);
const lost = one(lines(...turn(900, {}, [I, 0]), ...turn(300, {}, [I, 0]))); same("interrupted: nobody knows when, so the time does not count", [lost.loop.steps.map(s => [s.lost, s.unsure]), g.timeOf(lost.loop.steps.slice(0, 1)), lost.loop.round], [[[true, true], [false, false]], { base: 0, open: 0 }, 1]);
const DONE4 = lines(...turn(300, {}, ...good4), at(100, "Stop"));
same("done", [word(DONE4), one(DONE4).now.cmd, one(DONE4).now.todo.startsWith("人が確かめる条件を試し、")], ["ok:達成", "git diff main...harness/a", true]);
same("pushed", [{ "harness/a": "1", "origin/harness/a": "1" }, { "harness/a": "2", "origin/harness/a": "1" }].map(refs => one(DONE4, { refs }).now.detail.endsWith("プッシュ済み。")), [true, false]);
same("the branch is gone", [DONE4, lines(...turn(300, {}, [I, 9]), at(100, "Stop")), lines(...turn(9000, {}, [I, 0]))].map(e => { const n = one(e, { branches: { main: 1 }, head: "main" }).now; return [n.word, n.detail.endsWith("作業ブランチは、もう無い。"), n.cmd]; }), [["完了", true, ""], ["返事待ち", true, "/dev-loop requirements/a.md"], ["動きなし", true, "/dev-loop requirements/a.md"]]);
same("a place where branches cannot be read", one(DONE4, { branches: {}, head: "" }).now.word, "達成");
same("the word of a person counts more than an old record", [DONE4, ev].map(e => board(e, { reqs: [{ path: "requirements/a.md", text: text.replace("2026-12-31-pause", "a") }] }).reqs[0].state[1]), ["保留", "実行中"]);
const named = f => one(lines(...turn(300, {}, [I, 9]), at(100, "SessionEnd")), { reqs: [{ path: "requirements/" + f, text: req("a").text }] }).now.cmd;
same("the real file, as one word for a shell", ["a.md", "検索 it's; rm -rf x.md"].map(named), ["/dev-loop requirements/a.md", "/dev-loop 'requirements/検索 it'\\''s; rm -rf x.md'"]);
v = board(lines(...turn(500, { branch: "harness/away" }, [I, 9]), ...turn(300, { branch: "harness/x;rm" }, [I, 9]), ...turn(200, { branch: "harness/dropped" }, [I, 9]), ...turn(100, { branch: "main" }, [I, 9]), ...turn(400, {}, [I, 9])), { branches: { main: 1, "harness/a": 1, "harness/away": 1, "harness/x;rm": 1 }, limit: 7 });
same("which requirements are shown", [v.board, v.away.map(x => x.id), v.reqs.filter(x => x.loop).map(x => x.id)], [{ last: "a", limit: 7 }, ["away"], ["a"]]);
v = board(lines(...turn(300, { run: "20261231-100000" }, [I, 9])), { logs: [log("run-20261231-100000.json", claude({ is_error: true, result: "x" }), T0)] }); same("the record knows the requirement of a run", [v.runs[0].id, v.live], ["a", null]);
const RUN = { run: "20261231-100000", branch: "harness/b" }, listing = codex({ type: "item.completed", item: { type: "command_execution", command: "ls requirements", exit_code: 0, aggregated_output: "requirements/a.md\nrequirements/b.md\n" } }, { type: "turn.failed", error: { message: "You've hit your usage limit." } });
v = board(lines(at(300, "LoopStart", RUN), at(290, "PermissionRequest", { ...RUN, branch: "harness/a", what: "Bash: npm x" }), at(100, "LoopEnd", { ...RUN, code: 1 })), { logs: [log("run-20261231-100000.jsonl", listing, T0)] }); same("and counts more than a name that the run has come across", v.runs.map(r => r.id), ["b"]);
same("without the record, the name has to do", see({ logs: [log("run-20261231-100000.jsonl", listing, T0)] }).runs.map(r => r.id), ["a"]);
same("one that runs is shown once, and an old one not at all", [lines(...turn(300, { run: "20261231-100000" }, [I, 0])), lines(...turn(300, {}, [I, 9])), []].map(e => { const x = board(e, { logs: [log("run-20261231-100000.json", "", T0)] }); return [!!x.live, !!x.board]; }), [[false, true], [false, true], [true, false]]);
v = board(lines(...turn(300, {}, [I, 0])), { logs: [log("b.md", NOTE, Date.now())], head: "harness/b", branches: { main: 1, "harness/a": 1, "harness/b": 1 } }); same("a newer one without a record", [v.live.id, v.board.last], ["b", "a"]);
same("without a record", [see({}).board, see({}).records, see({ files: { ".claude/settings.json": file(".claude/settings.json") } }).records], [null, false, true]);
same("groups", ["完了", "達成", "成功", "実行中", "準備中", "再確認中", "返事待ち", "失敗", "動きなし", "記録なし", "未着手", "保留"].map(g.groupOf).join(""), "000111222234");
const ranked = (id, fStatus, fRank) => ({ path: `requirements/${id}.md`, text: g.writeRequirement({ ...full, fields: { ...full.fields, fId: id, fStatus, fRank } }, "") }), parts = v => Object.entries(g.backlogOf(v)).map(([k, l]) => k + ":" + l.map(q => q.id).join(""));
same("the parts of the PBL", parts(board(lines(...turn(300, {}, [I, 0]), ...turn(300, { branch: "harness/b" }, ...good4), at(100, "Stop", { branch: "harness/b" }), ...turn(300, { branch: "harness/f" }, [I, 9]), at(100, "Stop", { branch: "harness/f" })), {
  branches: { main: 1, "harness/a": 1, "harness/b": 1, "harness/f": 1 }, reqs: [ranked("a", "未着手", "1"), ranked("b", "未着手", "2"), ranked("c", "未着手", "未定"), ranked("d", "未着手", "4"), ranked("e", "未着手", "3"), ranked("g", "完了", "0"), ranked("h", "保留", "0")] })), ["todo:edc", "doing:a", "check:bf", "done:g", "hold:h"]);
const ended = (code, more) => one(lines(at(60, "LoopStart", { run: "r", role: "" }), at(50, "LoopEnd", { run: "r", code })), { branches: { main: 1 }, head: "main", ...more }).now;
same("a run that ended before anything was done has not begun", [ended(1), ended(1, { branches: { main: 1, "harness/a": 1 } }), ended(2), ended(4)].map(n => n.word), ["未着手", "途中で停止", "失敗", "再確認で失敗"]);
same("every state of a requirement has a group", [...new Set([...pure.matchAll(/\bstate\("\w+", "\w*", (?:exit \? )?"([^"]+)"/g)].map(m => m[1]))].filter(x => g.GROUPS[g.groupOf(x)][1] === "warn" && /^(実行中|完了|成功|達成|準備中|再確認中|保留|未着手)$/.test(x)), []);

// Permissions. tests/test_claude.py asks the real Claude Code the same questions.
const perm = g.readSettings([file(".claude/settings.json")]), typescript = { ...perm, allow: perm.allow.concat(["Bash(npm test:*)", "Bash(npm run build)", "Bash(npm run build -- *)", "Bash(make test:*)"]) };
for (const [command, want] of JSON.parse(file("tests/judge_cases.json"))) same("judge: " + command, g.judge(typescript, "Bash", command).result, want);
const judge = (p, tool, target) => g.judge(p, tool, target).result;
same("files", ["src/a.ts", ".env", "a/.env", ".env.example", "../x", "/Users/x/y"].map(f => judge(perm, "Read", f)), ["allow", "deny", "deny", "allow", "ask", "unknown"]);
same("edits", ["src/a.ts", "CLAUDE.md", "requirements/a.md", ".claude/settings.json", ".env", ".git/config"].map(f => judge(perm, "Edit", f)), ["allow", "ask", "ask", "ask", "deny", "ask"]);
same("edits, unattended", ["src/a.ts", "CLAUDE.md", "requirements/a.md", "scripts/run-loop.sh"].map(f => judge(g.loopPerm(perm), "Edit", f)), ["allow", "deny", "deny", "deny"]);
same("unattended, through a command", ["echo x > CLAUDE.md", "rm CLAUDE.md", "npm install x"].map(c => judge(g.loopPerm(perm), "Bash", c)), ["deny", "deny", "ask"]);
const only = (rules, tool, target) => judge({ allow: [], ask: [], deny: [], mode: "acceptEdits", ...rules }, tool, target);
same("deny covers any depth, except a path with a folder", [["CLAUDE2.md", "docs/CLAUDE2.md"], ["sub/dir", "x/sub/dir/a"], ["gen/**", "x/gen/a"], ["/top.md", "x/top.md"]].map(([rule, f]) => only({ deny: [`Edit(${rule})`] }, "Edit", f)), ["deny", "allow", "deny", "allow"]);
same("allow only covers its folder", ["src/a", "x/src/a"].map(f => only({ allow: ["Edit(src/**)"], mode: "default" }, "Edit", f)), ["allow", "ask"]);
same("a rule for the whole tool", ["Bash", "Bash(*)", "Bash(npm test)", "Bash(* --help)"].map(rule => only({ allow: [rule] }, "Bash", "node --help")), ["allow", "allow", "ask", "allow"]);
ok("a mode that is not known", judge({ ...perm, mode: "auto" }, "Bash", "ls") === "unknown");
const guarded = file("scripts/run-loop.sh").match(/GUARDED="([^"]+)"/)[1].split(/\s+/);
same("the same files as run-loop.sh", [...g.LOOP_GUARDED].sort(), guarded.sort());
same("settings that cannot be read", ["x", "[]"].map(t => !!g.readSettings([t]).error), [true, true]);
same("two files add up", g.readSettings(['{"permissions":{"allow":["Read(a)"],"defaultMode":"acceptEdits"}}', '{"permissions":{"allow":["Read(b)"]}}']).allow, ["Read(a)", "Read(b)"]);

const rules = (...r) => r.map(x => ({ kind: x.split(" ")[0], rule: x.slice(x.indexOf(" ") + 1) }));
let m = g.mergeRules(file(".claude/settings.json"), rules("allow Bash(npx eslint:*)", "allow Bash(git status:*)", "allow Bash(git push:*)", "deny Bash(terraform apply:*)"));
const before = JSON.parse(file(".claude/settings.json")), after = JSON.parse(m.text);
ok("merged", after.permissions.allow.includes("Bash(npx eslint:*)") && after.permissions.deny.includes("Bash(terraform apply:*)") && m.text.endsWith("}\n"));
after.permissions.allow = after.permissions.allow.slice(0, before.permissions.allow.length); after.permissions.deny.pop(); same("the rest is the same", after, before);
same("already there", m.already.map(i => i.rule), before.permissions.allow.includes("Bash(git status:*)") ? ["Bash(git status:*)"] : []);
same("no use against a deny", m.blocked.map(b => b.item.rule + " < " + b.kind), ["Bash(git push:*) < deny"]);
ok("broken settings are not replaced", g.mergeRules("{", rules("allow Read(a)")).error && !g.mergeRules("{", rules("allow Read(a)")).text);
const c = g.codexRules(rules("allow Bash(npx eslint:*)", "ask Bash(npm ci)", "deny Bash(terraform apply:*)", "allow Read(x)", "allow Bash(a | b)"));
same("rules for Codex", c.text.trim().split("\n"), ['prefix_rule(pattern = ["npx", "eslint"], decision = "allow")', 'prefix_rule(pattern = ["npm", "ci"], decision = "prompt")', 'prefix_rule(pattern = ["terraform", "apply"], decision = "forbidden")']);
same("not for Codex", c.skipped, ["Read(x)", "Bash(a | b)"]); ok("what allow means there", c.notes[0].includes("サンドボックスの外"));

// Opening a project: what the other tabs show comes from it, or nothing does. What somebody has chosen there stays.
function opened(view, files, before) {
  const got = [], page = vm.createContext({ settings: { texts: ["old"], own: false }, ownLogs: false, ...before, takeLogs: (l, own) => got.push(["logs", l, own]), takeSettings: (t, from, own) => got.push(["settings", t, own]), byId: () => ({ lastChild: {} }), timeText: () => "" });
  for (const f of ["say", "redraw", "showBoard", "showJudge", "generatePerm", "showPlaced", "showPbl", "tick"]) page[f] = () => {};
  vm.runInContext(body("showProject"), page); page.showProject({ name: "b", view: { reqs: [], away: [], ...view }, data: { head: "main", files, logs: ["log"] } }); return [got, page.settings.texts];
}
same("a project with a run and settings", opened({ runs: [1] }, { ".claude/settings.json": "{}" }), [[["settings", ["{}"], false], ["logs", ["log"], false]], ["old"]]);
same("one without them", opened({ runs: [] }, {}), [[["logs", [], false]], []]);
same("files that somebody has chosen", opened({ runs: [1] }, { ".claude/settings.json": "{}" }, { settings: { texts: ["mine"], own: true }, ownLogs: true }), [[], ["mine"]]);

// After a change the keys stay where they were. At the end of the list they go to the arrow back, never to the estimate: the next key would change it.
const keys = vm.createContext({ pbl: {} }); vm.runInContext(body("keepFocus"), keys);
function focused(button, row) { // row: which parts of it can be used
  const parts = Object.keys(row).map(n => ({ n, tag: n === "size" ? "select" : "button", disabled: !row[n], focus() { keys.got = n; } }));
  const all = s => parts.filter(e => (!/^\w/.test(s) || s.startsWith(e.tag + "[")) && (!s.includes('="') || s.includes(`="${e.n}"`)) && !(s.includes(":not(:disabled)") && e.disabled));
  Object.assign(keys, { got: "", document: { querySelectorAll: () => [{ dataset: { path: "a" }, querySelectorAll: all, querySelector: s => all(s)[0] || null }] } }); keys.pbl.button = button; keys.keepFocus("a"); return keys.got;
}
same("where the keys go after a change", [["rise", 1, 1, 1], ["rise", 0, 0, 1], ["fall", 1, 1, 0], ["size", 0, 0, 1]].map(([b, top, rise, fall]) => focused(b, { size: 1, top, rise, fall })), ["rise", "fall", "rise", "size"]);
same("the last one left has no arrows", focused("rise", { size: 1 }), "");

// Writing one of the two lines, with files that exist only here. breaks: writing this text into this file fails. meanwhile: what somebody else does in between.
const disk = vm.createContext({ TextDecoder, onlyLine: g.onlyLine }); vm.runInContext(body("putText") + body("writeLines"), disk);
async function write(files, edits, { breaks = () => false, meanwhile = () => {}, name = "優先順位" } = {}) {
  const dates = {}, done = [], handle = n => ({
    getFile: async () => ({ lastModified: dates[n] || 0, arrayBuffer: async () => Buffer.from(files[n]) }),
    createWritable: async () => { let next = ""; return { write: async t => { next += t; if (meanwhile(n, files)) dates[n] = (dates[n] || 0) + 1; }, abort: async () => { next = null; },
      close: async () => { if (breaks(n, next)) throw new Error("disk full"); files[n] = next; dates[n] = (dates[n] || 0) + 1; } }; } });
  const dir = { getDirectoryHandle: async () => ({ getFileHandle: async n => { if (!(n in files)) throw new Error("gone: " + n); return handle(n); } }) };
  const error = await disk.writeLines({ dir }, name, edits.map(([n, make]) => ({ path: "requirements/" + n, make })), done).then(() => "", e => e.message);
  return [Object.values(files).map(String).join("|"), done.map(j => j.path).join(), error];
}
const A = "- ID: a\n- 優先順位: 1\n", B = "- ID: b\n- 優先順位: 2\n", to = rank => text => g.withLine(text, "優先順位", rank), both = [["a", to(2)], ["b", to(1)]], A2 = A.replace("1", "2"), B1 = B.replace("2", "1");
(async () => {
  same("written", await write({ a: A, b: B }, both), [A2 + "|" + B1, "requirements/a,requirements/b", ""]);
  same("the estimate", await write({ a: A }, [["a", t => g.withLine(t, "見積", "M")]], { name: "見積" }), [A + "- 見積: M\n", "requirements/a", ""]);
  for (const name of ["見積", "状態"]) same("nothing but the line that is to change: " + name, (await write({ a: A, b: B }, both, { name })).slice(0, 2), [A + "|" + B, ""]);
  for (const [name, second] of Object.entries({ "another line": t => t.replace("ID: b", "ID: c"), "nothing to write": () => null, "a file that is gone": null })) {
    const [files, done, error] = await write({ a: A, b: B }, [both[0], second ? ["b", second] : ["c", to(1)]]); same(name + " stops it before the first file", [files, done, error !== ""], [A + "|" + B, "", true]); }
  same("a file in another encoding is left alone", (await write({ a: A, b: Buffer.from([0x2d, 0x83, 0x65, 0x0a]) }, both)).slice(1), ["", "requirements/b が UTF-8 で書かれていない"]);
  same("the second one fails: the first one is put back", await write({ a: A, b: B }, both, { breaks: n => n === "b" }), [A + "|" + B, "", "disk full"]);
  same("and where that fails as well, the page knows", await write({ a: A, b: B }, both, { breaks: (n, t) => n === "b" || t === A }), [A2 + "|" + B, "requirements/a", "disk full"]);
  same("what somebody else has just written stays", await write({ a: A, b: B }, both, { meanwhile: (n, files) => n === "b" && (files.b = "new") }), [A + "|new", "", "requirements/b が、ほかで書き換えられた"]);
  console.log(`[gui] passed=${pass} failed=${fail}`);
  process.exit(fail ? 1 : 0);
})();
