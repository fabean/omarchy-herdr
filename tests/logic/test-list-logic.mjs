#!/usr/bin/env node
// Tests for ListLogic.js. The file is plain JS with no QML types, so node can
// load it directly; qml6 in this environment swallows console output, which is
// why the logic tests run here rather than in QML.
//
//   node tests/logic/test-list-logic.mjs
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
const source = readFileSync(join(here, "..", "..", "ListLogic.js"), "utf8");
const Logic = new Function(
  source + "\nreturn { fold, tokens, haystack, matches, placeLabel, agentLabel, buildRows };"
)();

let checks = 0;
const failures = [];
function check(label, condition, detail = "") {
  checks += 1;
  if (condition) {
    console.log(`pass ${label}`);
  } else {
    failures.push(label);
    console.log(`FAIL ${label}${detail ? " — " + detail : ""}`);
  }
}

const locale = "en";
const agent = (overrides = {}) => ({
  key: "default/wZ:p1", name: "atlas migration", status: "working", agent: "vibe",
  repo: "atlas", cwd: "/home/user/projects/atlas", workspace: "wZ", tab: "wZ:t1",
  host: "", session: "default", paneId: "wZ:p1", terminalId: "", focused: false,
  backend: "herdr", ...overrides,
});

const sectionFor = (mode) => (a) => {
  if (mode === "repo") return String(a.repo || "none");
  if (mode === "program") return String(a.agent || "none");
  if (mode === "session") return Logic.placeLabel(a, "none");
  if (a.status === "blocked" || a.status === "error") return "Needs you";
  if (a.status === "working") return "Working";
  if (a.status === "done") return "Done";
  if (a.status === "idle") return "Idle";
  return "Other";
};

// Folding and tokenising.
check("fold lowercases", Logic.fold("Atlas", locale) === "atlas");
check("fold strips accents", Logic.fold("Átlás", locale) === "atlas", Logic.fold("Átlás", locale));
check("tokens split on whitespace",
  JSON.stringify(Logic.tokens("  atlas   api ", locale)) === JSON.stringify(["atlas", "api"]));

// Matching reads every field, not only the title.
const a = agent();
check("matches the name", Logic.matches(a, ["migration"], locale));
check("matches the program", Logic.matches(a, ["vibe"], locale));
check("matches the repo", Logic.matches(a, ["atlas"], locale));
check("matches the cwd", Logic.matches(a, ["projects"], locale));
check("matches the workspace", Logic.matches(a, ["wz"], locale));
check("matches the tab", Logic.matches(a, ["wz:t1"], locale));
check("rejects an absent token", !Logic.matches(a, ["beacon"], locale));
check("every token must match", !Logic.matches(a, ["atlas", "beacon"], locale));
check("all tokens present matches", Logic.matches(a, ["atlas", "vibe"], locale));
check("empty query matches everything", Logic.matches(a, [], locale));
check("accented title found without the accent",
  Logic.matches(agent({ name: "Café review" }), ["cafe"], locale));
check("shell-prompt titles still match the repo",
  Logic.matches(agent({ name: "atlas" }), ["atlas"], locale));

// Grouping.
const herd = [
  agent({ key: "k1", status: "blocked", repo: "atlas" }),
  agent({ key: "k2", status: "working", repo: "atlas" }),
  agent({ key: "k3", status: "idle", repo: "beacon", agent: "agy" }),
  agent({ key: "k4", status: "waiting-for-input", repo: "beacon", host: "vps", session: "work" }),
];

const attention = Logic.buildRows(herd, "", locale, sectionFor("attention"));
check("attention groups every row", attention.rows.length === 4);
check("attention labels blocked first", attention.rows[0].section === "Needs you", attention.rows[0].section);
check("attention counts per group",
  attention.counts["Needs you"] === 1 && attention.counts.Working === 1
    && attention.counts.Idle === 1 && attention.counts.Other === 1,
  JSON.stringify(attention.counts));
check("unclassified status falls in Other", attention.rows[3].section === "Other", attention.rows[3].section);

const byRepo = Logic.buildRows(herd, "", locale, sectionFor("repo"));
check("repo grouping labels repositories",
  byRepo.rows[0].section === "atlas" && byRepo.rows[2].section === "beacon");
check("repo counts", byRepo.counts.atlas === 2 && byRepo.counts.beacon === 2, JSON.stringify(byRepo.counts));

const bySession = Logic.buildRows(herd, "", locale, sectionFor("session"));
check("session grouping joins host and session", bySession.rows[3].section === "vps/work", bySession.rows[3].section);
check("session grouping falls back when empty", bySession.rows[0].section === "default", bySession.rows[0].section);

// Filtering is a function of the record.
const filtered = Logic.buildRows(herd, "beacon", locale, sectionFor("repo"));
check("filter narrows rows", filtered.rows.length === 2, String(filtered.rows.length));
check("filter keeps the lookup in step", Object.keys(filtered.lookup).length === 2);
check("multiple tokens intersect",
  Logic.buildRows(herd, "beacon agy", locale, sectionFor("repo")).rows.length === 1);
const none = Logic.buildRows(herd, "zzz", locale, sectionFor("repo"));
check("no match yields no rows", none.rows.length === 0 && none.signature === "");

// Rebuild signature: a status-only change must not rebuild the model. Repo
// grouping is used because a status change cannot move a row between repos.
const restated = herd.map((a) => ({
  ...a,
  status: a.status === "working" ? "idle" : "working",
  name: `${a.name} `,
}));
const stableA = Logic.buildRows(herd, "", locale, sectionFor("repo"));
const stableB = Logic.buildRows(restated, "", locale, sectionFor("repo"));
check("status-only change keeps the signature", stableA.signature === stableB.signature,
  `${stableA.signature} vs ${stableB.signature}`);
check("identity change rebuilds",
  Logic.buildRows(herd.map((a, i) => (i === 0 ? { ...a, key: "default/wZ:p9" } : a)), "", locale, sectionFor("repo")).signature
    !== stableA.signature);
// "atlas" matches every row here because the fixture names all say
// "atlas migration"; "beacon" is the token that actually narrows the herd.
check("a matching-everything filter keeps the signature",
  Logic.buildRows(herd, "atlas", locale, sectionFor("repo")).signature === stableA.signature);
const narrowed = Logic.buildRows(herd, "beacon", locale, sectionFor("repo"));
check("filter change rebuilds", narrowed.signature !== stableA.signature);
check("filter change narrows the rows", narrowed.rows.length === 2, String(narrowed.rows.length));
check("lookup carries records", stableA.lookup.k1.name === "atlas migration");

// Labels never come from the changing directory.
const wandered = agent({ cwd: "/home/user/projects/atlas/apps/api", repo: "atlas" });
check("label ignores the current directory",
  Logic.agentLabel(wandered, false, false, "Agent") === "atlas migration");
check("label prefixes the host when remote",
  Logic.agentLabel(agent({ host: "vps" }), true, false, "Agent") === "vps: atlas migration");
check("label prefixes the session when several",
  Logic.agentLabel(agent({ session: "work" }), false, true, "Agent") === "work: atlas migration");
check("label prefixes both",
  Logic.agentLabel(agent({ host: "vps", session: "work" }), true, true, "Agent") === "vps/work: atlas migration");
check("label falls back when nameless", Logic.agentLabel(agent({ name: "" }), false, false, "Agent") === "Agent");
check("place label joins host and session", Logic.placeLabel({ host: "vps", session: "work" }, "none") === "vps/work");
check("place label falls back", Logic.placeLabel({}, "none") === "none");

// Scale.
const big = Array.from({ length: 200 }, (_, i) => agent({
  key: `k${i}`,
  name: `task ${i}`,
  repo: `repo${i % 12}`,
  status: ["working", "idle", "blocked"][i % 3],
  agent: ["vibe", "agy", "codex"][i % 3],
}));
const started = performance.now();
const bigResult = Logic.buildRows(big, "repo7", locale, sectionFor("repo"));
const elapsed = performance.now() - started;
check("200 records filter", bigResult.rows.length > 0, String(bigResult.rows.length));
check("filter stays fast", elapsed < 50, `${elapsed.toFixed(1)}ms`);
console.log(`scale: 200 records filtered in ${elapsed.toFixed(1)}ms into ${bigResult.rows.length} rows`);

console.log(`\nRESULT checks=${checks} failures=${failures.length}`);
if (failures.length > 0) {
  console.log("failed:", failures.join(", "));
  process.exit(1);
}
