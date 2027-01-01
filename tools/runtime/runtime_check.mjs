// runtime_check.mjs FILE: tries the engine of the app (EditorRuntime.js) with a made-up game. What is shown, what is counted and what is saved always have to be the same.
import fs from "node:fs"; import path from "node:path"; import url from "node:url"; import os from "node:os";
const here = path.dirname(url.fileURLToPath(import.meta.url)), copy = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "rt")), "runtime.mjs");
fs.copyFileSync(process.argv[2], copy);
const START = [50, 3, 1, 50, 1, 2, 7, 0]; let disk = Uint8Array.from(START), bad = 0;
globalThis.window = globalThis; globalThis.fetch = async () => ({ ok: true, arrayBuffer: async () => disk.slice().buffer }); await import(url.pathToFileURL(copy));
const g = globalThis.garlic, j = (x) => JSON.parse(x), is = (name, got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) { bad++; console.log("WRONG", name, "\n  got ", JSON.stringify(got), "\n  want", JSON.stringify(want)); } };
await g.load(url.pathToFileURL(path.join(here, "bag.mjs")).href);
const open = async () => { disk = Uint8Array.from(START); await g.open("x", "a.sav"); };
const seen = async () => { const p = j(await g.page()), c = p.groups[0].controls; return { gold: c[0].value, rank: c[1].value, rows: j(await g.rows(["bag"])).map((r) => [r.cells.item, r.cells.level, r.cells.quality]), changes: p.changes, undo: p.undo }; };
const set = (what, value, row) => g.change({ do: "set", path: row ? ["bag", what] : [what], value, ...(row ? { row } : {}) }).then(j);
const rows = async () => (await seen()).rows, count = async () => (await seen()).changes;

await open(); await set("item", 2, "r0"); is("axe", (await rows())[0], [2, 1, 0]); await set("item", 1, "r0"); is("the sword is back as it was", [(await rows())[0], await count()], [[1, 50, 1], 0]);
await g.back(false); is("undo brings the axe", (await rows())[0], [2, 1, 0]); await g.back(true); is("redo", [(await rows())[0], await count()], [[1, 50, 1], 0]);
await open(); await set("level", 60, "r0"); await set("item", 3, "r0"); await set("item", 1, "r0"); is("the level from before the swap stays", [(await rows())[0], await count()], [[1, 60, 1], 1]);
await open(); await set("level", 60, "r0"); await set("item", 3, "r0"); await set("level", 9, "r0"); await set("item", 1, "r0"); is("a level typed on the other item goes with it", [(await rows())[0], await count()], [[1, 50, 1], 0]);
await open(); await set("item", 2, "r0"); await set("level", 9, "r0"); await set("item", 3, "r0"); is("a third item starts afresh", [(await rows())[0], await count()], [[3, 1, 0], 1]);
await open(); await set("item", 2, "r0"); await set("level", 9, "r1"); await set("item", 1, "r0"); is("other rows stay", [await rows(), await count()], [[[1, 50, 1], [2, 9, 0]], 1]);
await open(); await set("gold", 200); await set("gold", 50); is("what followed the gold is back", await seen(), { gold: 50, rank: 3, rows: [[1, 50, 1], [2, 7, 0]], changes: 0, undo: 2 });
await open(); await set("gold", 50); is("the same value is no change", [await count(), (await seen()).undo], [0, 0]);
await open(); is("too much is refused", [!!(await set("gold", 251)).error, await count()], [true, 0]); await set("gold", 60); is("refused the second time, too", [!!(await set("gold", 251)).error, (await seen()).gold, await count()], [true, 60, 1]);
await open(); await g.change({ do: "max", path: ["bag", "level"], rows: ["r0", "r1"] }); is("max", (await rows()).map((r) => r[1]), [60, 60]);
{ const p = j(await g.page()), c = p.groups[0].controls[2]; is("new fields", [p.groups[0].untested, c.columns[2].allName, c.columns[3].line, j(await g.rows(["bag"]))[0].cells.runes], [true, "Max Level", true, "1 Runes"]); }

// Many random changes. After each one, the page shows exactly what the original with the steps shows, and that is what is saved.
let seed = 7; const pick = (n) => { seed = (seed * 1103515245 + 12345) % 2147483648; return Math.floor(seed / 65536) % n; };
for (let run = 0; run < 60; run++) {
  await open(); const first = await seen(); let last;
  for (let i = 0; i < 40; i++) {
    const n = (await rows()).length, row = "r" + pick(n || 1), what = pick(12);
    if (what < 3) await set("item", 1 + pick(3), row); else if (what < 6) await set("level", 1 + pick(60), row); else if (what < 7) await set("quality", pick(2), row); else if (what < 8) await set("gold", pick(250));
    else if (what === 8) await g.change({ do: "add", path: ["bag"], value: null }); else if (what === 9 && n > 1) await g.change({ do: "remove", path: ["bag"], row }); else if (what === 10) await g.back(false); else last = await g.back(true);
    if (run % 2 && i < 39) continue; // every second run keeps its Undo until the end
    if (run % 2) { for (let k = 0; k < 50; k++) await g.back(true); const now = await seen(); for (let k = 0; k < 50; k++) await g.back(false); is(`run ${run}, all undone`, await seen(), { ...first, undo: 0 }); for (let k = 0; k < 50; k++) await g.back(true); is(`run ${run}, all redone`, await seen(), now); }
    const now = await seen(), again = await g.change({ do: "set", path: ["gold"], value: now.gold }).then(j); await g.resume(again.steps); const fresh = await seen(); is(`run ${run}, step ${i}`, [fresh.gold, fresh.rank, fresh.rows, fresh.changes], [now.gold, now.rank, now.rows, now.changes]);
    if (bad) process.exit(1);
  }
  const kept = await seen(), done = j(await g.finish()); is("saves", !!done.error, false); is("the same after saving", (await seen()).rows, kept.rows);
}
await open(); await set("item", 2, "r0"); await set("level", 9, "r1"); const before = await rows(); j(await g.finish()); disk = Uint8Array.from(atob(g.part(0, 99)), (c) => c.charCodeAt(0)); await g.kept(); is("saved", [await rows(), await count()], [before, 0]);
// Things that exist only once, with Add All. Two are on the belt and one is worn, so three are missing, and only two fit.
{ await g.load(url.pathToFileURL(path.join(here, "belt.mjs")).href); const BELT = [0x42, 7, 5, 2, 1, 2, 0, 0, 0x10, 0x27, 0, 0];
  const again = async (b = BELT) => { disk = Uint8Array.from(b); return j(await g.open("x", "a.belt")); }, belt = async () => j(await g.rows(["belt"])).map((r) => r.cells.item), control = async (id) => j(await g.page()).groups[0].controls.find((c) => c.id === id);
  await again(); const c = await control("belt"); is("what is there already", [c.once, c.had.toSorted()], [true, [1, 2, 5]]); is("a single tried value", (await control("luck")).limits, { min: 0, max: 99, usual: [7, 7], tried: true });
  let said = j(await g.change({ do: "adds", path: ["belt"], values: [1, 2, 3, 4, 5, 6] })); is("only what fits", [said.said, said.changes, await belt()], ["Only 2 of 3 fit", 1, [1, 2, 3, 4]]);
  said = j(await g.change({ do: "adds", path: ["belt"], values: [6] })); is("a full belt", [said.error, said.changes, await belt()], ["No more entries fit.", 1, [1, 2, 3, 4]]);
  await g.back(false); is("one Undo for all", [await belt(), j(await g.page()).changes], [[1, 2], 0]); await g.back(true); is("and one Redo", await belt(), [1, 2, 3, 4]);
  await again([0x42, 7, 5, 1, 1, 0, 0, 0, 0, 0, 0, 0]); said = j(await g.change({ do: "adds", path: ["belt"], values: [2, 3] })); is("everything fits", [said.said, await belt()], ["", [1, 2, 3]]); is("saves", j(await g.finish()).error, undefined);
  disk = Uint8Array.from(BELT); is("a date as a number", j(await g.summaries([{ url: "x", name: "a.belt" }])), [{ name: "7", detail: "", order: null, saved: 10000 }]); }
console.log(bad ? `${bad} wrong` : "The engine is fine"); process.exit(bad ? 1 : 0);
