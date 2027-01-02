// Made up for the tap tests. No real game.
const word = (n) => ["Oak", "Iron", "Silver", "Golden", "Old", "Fine"][n % 6] + " " + ["Sword", "Axe", "Bow", "Helmet", "Shield", "Ring", "Cloak"][n % 7] + " " + (n + 1);
export const editor = {
  format: 1, name: "Example Quest", version: "1.3", status: "beta",
  files: [{ id: "save", match: "autosave*.whs", script: true, check: [{ offset: 0, is: "45 58 51 4A" }], known: [{ find: "text:\"version\":3" }], summary: "script" }],
  filters: [{ tag: "dlc", name: "Show DLC Items", on: false }, { tag: "small", name: "Show Small Places", on: true }],
  stats: [{ id: "damage", name: "Damage" }, { id: "weight", name: "Weight", low: true }],
  lists: { items: "script", perks: "script" },
  groups: [
    { name: "Quick Changes", icon: "bolt", controls: [
      { id: "ready", name: "Ready for Anything", kind: "action", detail: "Full money and strength", do: [{ set: "gold", to: "max" }, { set: "strength", to: "max" }] },
      { id: "repair-all", name: "Repair Everything", kind: "action", detail: "Full condition for all items", do: [{ run: "repair-all" }] },
      { id: "nothing", name: "Finish the Tournament", kind: "action", do: [{ run: "nothing" }] },
      { id: "map", name: "Show the Whole Map", kind: "switch", detail: "All regions are discovered", untested: true, warning: "Some quests may give away their places.", at: { script: "map" } },
    ] },
    { name: "Hero", area: "Hero", icon: "person", help: "Values the game shows under Player. Food and potions still change them for a while.",
      sections: { Attributes: { all: true, help: "The game adds 10 to every level during the prologue. These are the levels without it.", note: { text: "Works in every chapter", tone: "good" } } }, controls: [
      { id: "hero", name: "Name", kind: "text", pattern: "[A-Za-z ]*", at: { script: "name" } },
      { id: "gold", name: "Gold", kind: "number", section: "Money", min: 0, max: 999999, at: { script: "gold" } },
      { id: "strength", name: "Strength", kind: "number", section: "Attributes", min: 0, max: 1000, game: [1, 30], at: { script: "strength" } },
      { id: "agility", name: "Agility", kind: "number", section: "Attributes", min: 0, max: 1000, game: [1, 30], at: { script: "agility" } },
      { id: "speed", name: "Speed", kind: "number", section: "Attributes", look: "slider", step: 0.1, min: 0, max: 10, tried: [0, 3], note: { text: "Above 3, the game may be unstable", tone: "warning" }, help: "How fast the hero walks.", at: { script: "speed" } },
      { id: "difficulty", name: "Difficulty", kind: "choice", section: "Game", note: { text: "Can end the current quest", tone: "danger" }, options: [{ value: 0, name: "Easy" }, { value: 1, name: "Normal" }, { value: 2, name: "Hard", detail: "Enemies take less damage" }], at: { script: "difficulty" } },
      { id: "weapon", name: "Weapon", kind: "choice", section: "Game", list: "items", at: { script: "weapon" } },
      { id: "played", name: "Play Time", kind: "time", section: "Game", unit: "seconds", max: 3599999, at: { script: "played" } },
      { id: "colour", section: "Game", name: "Colour of the Cloak", kind: "colour", at: { script: "gold" } },
      { id: "number", name: "Save Number", kind: "info", section: "Game", at: { script: "n" } },
    ] },
    { name: "Items", area: "Hero", icon: "bag", controls: [
      { id: "items", name: "Carried", kind: "table", detail: "Everything in the bag", rows: { script: "items" }, add: true, delete: true, columns: [
        { id: "item", name: "Item", kind: "choice", list: "items", at: { script: "item" } },
        { id: "amount", name: "Amount", kind: "number", min: 1, max: 99, at: { script: "amount" } },
        { id: "quality", name: "Quality", kind: "choice", options: "script", at: { script: "quality" } },
        { id: "condition", name: "Condition", kind: "number", min: 0, max: 100, game: [0, 100], all: true, unit: "%", at: { script: "condition" } },
        { id: "repair", name: "Repair", kind: "action", run: "repair" },
      ] },
    ] },
    { name: "Gear", area: "Hero", icon: "shield", controls: [
      { id: "add-gear", name: "Add All Gear", kind: "action", detail: "Everything the hero does not have", do: [{ run: "repair-all" }] },
      ...["worn", "bag"].map((id) => ({ id, name: { worn: "Worn", bag: "In the Bag" }[id], kind: "table", detail: { worn: "Take it off in the game to delete it" }[id], help: "Only for this test.", rows: { script: id }, delete: id === "bag", untestedDelete: id === "bag", columns: [
        { id: "piece", name: "Item", ...(id === "worn" ? { kind: "choice", options: "script" } : { kind: "info" }), at: { script: "piece" } },
        { id: "quality", name: "Quality", kind: "choice", options: "script", at: { script: "quality" } },
        { id: "level", name: "Level", kind: "number", min: 1, max: 99, game: [1, 13], all: true, allName: "Max Level", at: { script: "level" } },
        ...["Type", "Attack", "Speed", "Stun", "Critical Chance", "Weight"].map((name, i) => ({ id: "s" + i, name, kind: "info", at: { script: "s" + i } })),
        { id: "gems", name: "Gems", kind: "info", line: true, at: { script: "gems" } },
        { id: "gem", name: "Gem 1", kind: "choice", list: "items", at: { script: "gem" } },
      ] })),
      { id: "shop", name: "In the Shop", kind: "table", when: { script: "shop-open" }, why: "Only after the tournament", rows: { script: "shop" }, columns: [{ id: "piece", name: "Item", kind: "info", at: { script: "piece" } }] },
    ] },
    { name: "Recipes", area: "Hero", icon: "book", controls: [{ id: "recipes", name: "Known", kind: "table", rows: { script: "recipes" }, add: true, delete: true, once: true, columns: [{ id: "recipe", name: "Recipe", kind: "choice", list: "items", at: { script: "recipe" } }] }] },
    { name: "Collection", area: "Hero", icon: "ship", controls: [{ id: "looks", name: "Not in Use", kind: "table", rows: { script: "looks" }, delete: true, columns: [{ id: "look", name: "Item", kind: "info", at: { script: "look" } }, { id: "sort", name: "Type", kind: "info", at: { script: "sort" } }] }] },
    { name: "Perks", area: "Hero", icon: "star", controls: [{ id: "perks", name: "Perks", kind: "flags", list: "perks", at: { script: "perk" } }] },
    { name: "World", area: "World", icon: "map", untested: true, controls: [
      { id: "places", name: "Places", kind: "table", detail: "By region", rows: { script: "places" }, columns: [
        { id: "place", name: "Place", kind: "info", at: { script: "place" } },
        { id: "known", name: "State", kind: "choice", options: [{ value: 0, name: "Hidden" }, { value: 1, name: "Seen" }, { value: 2, name: "Discovered" }], at: { script: "known" } },
      ] },
      { id: "quests", name: "Quests", kind: "table", status: "beta", help: "The names of the steps are the developers', partly in Czech.", rows: { script: "quests" }, columns: [
        { id: "quest", name: "Quest", kind: "info", at: { script: "quest" } },
        { id: "steps", name: "Steps", kind: "table", rows: { script: "steps" }, columns: [
          { id: "step", name: "Step", kind: "info", at: { script: "step" } },
          { id: "done", name: "Done", kind: "switch", at: { script: "done" } },
        ] },
      ] },
    ] },
  ],
};
const text = new TextDecoder(), bytes = new TextEncoder();
const read = (b) => JSON.parse(text.decode(b.subarray(4)).trimEnd());
const SORTS = (id) => { const i = Number(id.slice(1)); return i < 50 ? "Tattoos" : i < 62 ? "Hair and Beards" : i < 80 ? "Longship" : "God Favours"; };
const item = (m, row) => m.items.find((x) => x.id === row);
export const script = {
  open(b) { const m = read(b); m.size = b.length; m.items ??= Array.from({ length: 26 }, (_, i) => ({ id: i, item: (i * 5) % 40, amount: 1 + i % 9, quality: 1 + i % 3, condition: 40 + i * 2 }));
    m.agility ??= 9; m.speed ??= 1.5; m.known ??= {}; m.done ??= {}; m.perks ??= [1, 4, 40]; m.next ??= 100; m.recipes ??= [1, 2, 3];
    m.gear ??= Object.fromEntries(Array.from({ length: 18 }, (_, i) => ["g" + i, { n: i, quality: 1 + i % 3, level: [13, 10, 13, 9, 7, 4][i % 6], gem: i }])); m.looks ??= Array.from({ length: 90 }, (_, i) => "l" + i); return m; },
  close(m) { const { size, ...rest } = m, out = bytes.encode("EXQJ" + JSON.stringify(rest)); const all = new Uint8Array(Math.max(size, out.length)).fill(32); all.set(out); return all; },
  read(m, name, row) {
    if (["map", "name", "gold", "strength", "agility", "speed", "difficulty", "weapon", "played", "n"].includes(name)) return m[name];
    if (name !== "perk" && String(row)[0] === "g") { const g = m.gear[row], i = g.n; return { piece: g.n < 4 ? g.piece ?? i * 3 + 1 : word(i * 3 + 1), level: g.level, quality: g.quality, gem: g.gem, gems: i % 4 ? i % 4 + (i % 4 === 1 ? " Gem" : " Gems") : "No Gems", s0: ["Dane Axe", "Great Sword", "Light Shield"][i % 3], s1: 100 + i, s2: 31 + i, s3: 127 - i, s4: 59 + i, s5: 21 }[name]; }
    if (["item", "amount", "quality", "condition"].includes(name)) return item(m, row)[name];
    if (name === "perk") return m.perks.includes(row);
    if (name === "recipe") return Number(row.slice(1));
    if (name === "look") return "Look " + (Number(row.slice(1)) + 1); if (name === "sort") return SORTS(row);
    if (name === "place") return row.includes("/") ? "Town " + row.split("/")[1] : "Region " + row;
    if (name === "known") return row.includes("/") ? m.known[row] ?? 0 : null;
    if (name === "quest") return ["Wedding Crashers", "The Jaunt", "Laboratores"][row]; if (name === "step") return "Step " + (Number(row.split("/")[1]) + 1);
    if (name === "done") return !!m.done[row];
  },
  write(m, name, value, row) {
    if (name === "recipe") { m.recipes = m.recipes.map((x) => x === Number(row.slice(1)) ? value : x); return; }
    if (String(row)[0] === "g") { const g = m.gear[row]; if (name === "piece") g.level = 1; g[name] = value; return; }
    if (["item", "amount", "quality", "condition"].includes(name)) item(m, row)[name] = value;
    else if (name === "perk") m.perks = value ? [...m.perks, row].sort((a, b) => a - b) : m.perks.filter((x) => x !== row);
    else if (name === "known") m.known[row] = value; else if (name === "done") m.done[row] = value; else m[name] = value;
  },
  options(m, name) { if (name === "piece") return script.list("items").slice(0, 30); return [{ value: 1, name: "Poor" }, { value: 2, name: "Good" }, { value: 3, name: "Excellent" }]; },
  rows(m, name, outer) {
    if (name === "shop") return [];
    if (name === "items") return m.items.map((x) => ({ id: x.id, ...(x.id === 0 ? { delete: false } : x.id === 1 ? { delete: "This belongs to a quest that may not finish." } : {}) }));
    if (name === "worn" || name === "bag") return Object.keys(m.gear).filter((k) => (m.gear[k].n < 4) === (name === "worn")).map((id) => ({ id }));
    if (name === "recipes") return m.recipes.map((x) => ({ id: "r" + x }));
    if (name === "looks") return m.looks.map((id) => ({ id, group: SORTS(id) }));
    if (name === "places") return ["A", "B"].flatMap((r) => [{ id: r, level: 0 }, ...Array.from({ length: 35 }, (_, i) => ({ id: r + "/" + (i + 1), level: 1, ...(i % 5 === 4 ? { tag: "small" } : {}) }))]);
    if (name === "quests") return [0, 1, 2]; if (name === "steps") return Array.from({ length: 4 + outer }, (_, i) => outer + "/" + i);
  },
  add(m, name, value) { if (name === "recipes") { m.recipes.push(value); return "r" + value; } const id = m.next++; m.items.push({ id, item: value, amount: 1, quality: 1, condition: 100 }); return id; },
  remove(m, name, row) { if (name === "recipes") { m.recipes = m.recipes.filter((x) => "r" + x !== row); return; } if (name === "looks") { m.looks = m.looks.filter((x) => x !== row); return; } if (name === "bag") { delete m.gear[row]; return; } m.items = m.items.filter((x) => x.id !== row); },
  run(m, name, row) { if (name === "repair") { item(m, row).condition = 100; return "Repaired"; } if (name === "repair-all") { const n = m.items.filter((x) => x.condition < 100).length; m.items.forEach((x) => { x.condition = 100; }); return `Repaired ${n} items`; } },
  can(m, name, row) { if (name === "nothing") return "The tournament has not started"; if (name === "repair") return item(m, row).condition < 100 ? true : "Already in full condition"; return m.items.some((x) => x.condition < 100) ? true : "Nothing to repair"; },
  summary(b) { const m = read(b); return { name: m.quest, detail: `${Math.floor(m.played / 3600)} h ${Math.floor(m.played / 60) % 60} min`, order: m.n }; },
  list(name) {
    if (name === "items") return Array.from({ length: 40 }, (_, i) => ({ value: i, name: word(i), group: ["Weapons", "Clothes"][i < 20 ? 0 : 1], ...(i % 10 === 9 ? { tag: "dlc" } : {}), ...(i === 2 ? { note: { text: "Breaks quickly", tone: "warning" } } : {}), ...(i === 3 ? { warning: "Give this to the smith only after his quest." } : {}), stats: { damage: (i * 7) % 50, weight: 1 + i % 6 } }));
    return Array.from({ length: 60 }, (_, i) => ({ value: i, name: "Perk " + (i + 1), group: ["Strength", "Speech", "Stealth"][Math.floor(i / 20)], detail: "What perk " + (i + 1) + " does" }));
  },
};
