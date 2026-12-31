// A made-up game: two rows with an item, a level, a mark that follows the level, and a rune. A new item always starts at level 1.
export const editor = { format: 1, name: "Example", version: "1.0", status: "beta", files: [{ id: "save", match: "*.sav", script: true, check: [] }], lists: {},
  groups: [{ name: "Bag", untested: true, icon: "bag", controls: [
    { id: "gold", name: "Gold", kind: "number", min: 0, max: 250, at: { script: "gold" } },
    { id: "rank", name: "Rank", kind: "info", at: { script: "rank" } },
    { id: "bag", name: "Bag", kind: "table", rows: { script: "bag" }, add: true, delete: true, columns: [
      { id: "item", name: "Item", kind: "choice", options: [{ value: 1, name: "Sword" }, { value: 2, name: "Axe" }, { value: 3, name: "Bow" }], at: { script: "item" } },
      { id: "quality", name: "Quality", kind: "choice", options: [{ value: 0, name: "Fine" }, { value: 1, name: "Divine" }], at: { script: "quality" } },
      { id: "level", name: "Level", kind: "number", min: 1, max: 99, all: true, allName: "Max Level", limits: "script", at: { script: "level" } },
      { id: "runes", name: "Runes", kind: "info", line: true, at: { script: "runes" } }] }] }] };
const at = (m, row) => 2 + Number(String(row).slice(1)) * 3;
export const script = {
  open: (b) => ({ b: b.slice() }), close: (m) => m.b, rows: (m) => Array.from({ length: (m.b.length - 2) / 3 }, (_, i) => ({ id: "r" + i, group: i ? "Bag" : "Hand" })),
  limits: () => ({ min: 1, max: 99, game: [1, 60] }),
  read: (m, n, row) => (n === "gold" ? m.b[0] : n === "rank" ? m.b[1] : n === "item" ? m.b[at(m, row)] : n === "level" ? m.b[at(m, row) + 1] : n === "quality" ? m.b[at(m, row) + 2] : m.b[at(m, row)] + " Runes"),
  write: (m, n, v, row) => {
    if (n === "gold") { m.b[0] = v; if (v > 100) m.b[1] = 9; } // the rank stays when the gold goes down again
    if (n === "item") { m.b[at(m, row)] = v; m.b[at(m, row) + 1] = 1; m.b[at(m, row) + 2] = 0; }
    if (n === "quality") { m.b[at(m, row) + 2] = v; if (!v && m.b[at(m, row) + 1] > 30) m.b[at(m, row) + 1] = 30; }
    if (n === "level") m.b[at(m, row) + 1] = v;
  },
  add: (m) => { m.b = Uint8Array.from([...m.b, 1, 1, 0]); return "r" + ((m.b.length - 2) / 3 - 1); },
  remove: (m, n, row) => { m.b = Uint8Array.from([...m.b].filter((_, i) => i < at(m, row) || i > at(m, row) + 2)); },
};
