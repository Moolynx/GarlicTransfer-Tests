// Made up. One thing is worn, up to four are on the belt, and each of them exists only once.
const LIST = ["Axe", "Bow", "Cap", "Dagger", "Elixir", "Flute"].map((name, i) => ({ value: i + 1, name }));
export const editor = {
  format: 1, name: "Belt", version: "1.0", status: "beta",
  files: [{ id: "belt", match: "*.belt", check: [{ offset: 0, is: "42" }], summary: { name: "title", saved: "when" } }],
  lists: { things: LIST },
  groups: [{ name: "Hero", controls: [
    { id: "luck", name: "Luck", kind: "number", min: 0, max: 99, tried: 7, at: { offset: 1, type: "u8" } },
    { id: "title", name: "Title", kind: "info", at: { offset: 1, type: "u8" } },
    { id: "when", name: "Saved", kind: "info", at: { offset: 8, type: "u32" } },
    { id: "worn", name: "Worn", kind: "table", rows: { offset: 2, size: 1, most: 1, empty: { offset: 0, type: "u8", is: 0 } }, columns: [{ id: "item", name: "Item", kind: "choice", list: "things", at: { offset: 0, type: "u8" } }] },
    { id: "belt", name: "Belt", kind: "table", rows: { offset: 4, size: 1, most: 4, count: { offset: 3, type: "u8" } }, add: { new: "01" }, delete: true, once: ["worn"], columns: [{ id: "item", name: "Item", kind: "choice", list: "things", at: { offset: 0, type: "u8" } }] },
  ] }],
};
