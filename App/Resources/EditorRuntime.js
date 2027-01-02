// Runs the editors of the folder "Editors" in a web view without a page and without internet.
// The reader below is the one of the test tool in the Editor Guide, so both follow the same rules.
"use strict";
(() => {
// ---------- Reader: what the app does with an editor ----------
const SIZE = { u8: 1, i8: 1, u16: 2, i16: 2, u32: 4, i32: 4, f32: 4, u64: 8, i64: 8, f64: 8 };
const CALL = { u8: "Uint8", i8: "Int8", u16: "Uint16", i16: "Int16", u32: "Uint32", i32: "Int32", f32: "Float32", u64: "BigUint64", i64: "BigInt64", f64: "Float64" };
const RANGE = { u8: [0, 255], i8: [-128, 127], u16: [0, 65535], i16: [-32768, 32767], u32: [0, 4294967295], i32: [-2147483648, 2147483647] };
const KINDS = ["switch", "number", "choice", "flags", "text", "time", "table", "action", "info"];
const PLACES = ["offset", "find", "path", "script"];
const num = (x) => (typeof x === "string" ? Number(x) : x);
const hex = (s) => s.trim().split(/\s+/).map((b) => (b === "??" ? null : parseInt(b, 16)));
const view = (b) => new DataView(b.buffer, b.byteOffset, b.byteLength);
const same = (a, b) => a.length === b.length && a.every((x, i) => x === b[i]);
const isPlace = (a) => PLACES.some((k) => k in a);
const join = (list) => { const all = new Uint8Array(list.reduce((n, p) => n + p.length, 0)); let at = 0; for (const p of list) { all.set(p, at); at += p.length; } return all; };

// ---------- What the reader needs from the system ----------
const flow = async (stream, bytes) => {
  const input = stream.writable.getWriter(); input.write(bytes).catch(() => {}); input.close().catch(() => {});
  return new Uint8Array(await new Response(stream.readable).arrayBuffer());
};
const FORMAT = { zlib: "deflate", gzip: "gzip", deflate: "deflate-raw" };
const crcTable = Uint32Array.from({ length: 256 }, (_, n) => { for (let k = 0; k < 8; k++) n = n & 1 ? 0xEDB88320 ^ (n >>> 1) : n >>> 1; return n >>> 0; });
const turn = (x, n) => (x << n) | (x >>> (32 - n));
// The message with its end, as 32-bit words.
const padded = (b, big) => {
  const all = new Uint8Array(((b.length + 8 >> 6) + 1) * 64), v = new DataView(all.buffer), bits = b.length * 8; all.set(b); all[b.length] = 128;
  if (big) { v.setUint32(all.length - 8, Math.floor(bits / 4294967296)); v.setUint32(all.length - 4, bits >>> 0); } else { v.setUint32(all.length - 8, bits >>> 0, true); v.setUint32(all.length - 4, Math.floor(bits / 4294967296), true); }
  return v;
};
const spread = (list, big) => { const out = new Uint8Array(list.length * 4), v = new DataView(out.buffer); list.forEach((x, i) => v.setUint32(i * 4, x >>> 0, !big)); return out; };
const md5 = (b) => {
  const v = padded(b, false), S = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21], K = Array.from({ length: 64 }, (_, i) => Math.floor(Math.abs(Math.sin(i + 1)) * 4294967296)); let h = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476];
  for (let at = 0; at < v.byteLength; at += 64) {
    let [a, b1, c, d] = h;
    for (let i = 0; i < 64; i++) {
      const [f, g] = i < 16 ? [(b1 & c) | (~b1 & d), i] : i < 32 ? [(d & b1) | (~d & c), (5 * i + 1) % 16] : i < 48 ? [b1 ^ c ^ d, (3 * i + 5) % 16] : [c ^ (b1 | ~d), (7 * i) % 16];
      const next = (b1 + turn((a + f + K[i] + v.getUint32(at + g * 4, true)) | 0, S[(i >> 4) * 4 + i % 4])) | 0; a = d; d = c; c = b1; b1 = next;
    }
    h = [h[0] + a | 0, h[1] + b1 | 0, h[2] + c | 0, h[3] + d | 0];
  }
  return spread(h, false);
};
const sha1 = (b) => {
  const v = padded(b, true), w = new Int32Array(80); let h = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0];
  for (let at = 0; at < v.byteLength; at += 64) {
    let [a, b1, c, d, e] = h;
    for (let i = 0; i < 80; i++) {
      w[i] = i < 16 ? v.getInt32(at + i * 4) : turn(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
      const [f, k] = i < 20 ? [(b1 & c) | (~b1 & d), 0x5A827999] : i < 40 ? [b1 ^ c ^ d, 0x6ED9EBA1] : i < 60 ? [(b1 & c) | (b1 & d) | (c & d), 0x8F1BBCDC] : [b1 ^ c ^ d, 0xCA62C1D6];
      const next = (turn(a, 5) + f + e + k + w[i]) | 0; e = d; d = c; c = turn(b1, 30); b1 = a; a = next;
    }
    h = [h[0] + a | 0, h[1] + b1 | 0, h[2] + c | 0, h[3] + d | 0, h[4] + e | 0];
  }
  return spread(h, true);
};
const primes = (count) => { const list = []; for (let n = 2; list.length < count; n++) if (list.every((p) => n % p)) list.push(n); return list; };
const part = (x) => Math.floor((x - Math.floor(x)) * 4294967296);
const K256 = primes(64).map((p) => part(Math.cbrt(p))), H256 = primes(8).map((p) => part(Math.sqrt(p)));
const sha256 = (b) => {
  const v = padded(b, true), w = new Int32Array(64), right = (x, n) => (x >>> n) | (x << (32 - n)); let h = H256.slice();
  for (let at = 0; at < v.byteLength; at += 64) {
    let [a, b1, c, d, e, f, g, i1] = h;
    for (let i = 0; i < 64; i++) {
      w[i] = i < 16 ? v.getInt32(at + i * 4) : (w[i - 16] + (right(w[i - 15], 7) ^ right(w[i - 15], 18) ^ (w[i - 15] >>> 3)) + w[i - 7] + (right(w[i - 2], 17) ^ right(w[i - 2], 19) ^ (w[i - 2] >>> 10))) | 0;
      const x = (i1 + (right(e, 6) ^ right(e, 11) ^ right(e, 25)) + ((e & f) ^ (~e & g)) + K256[i] + w[i]) | 0, y = ((right(a, 2) ^ right(a, 13) ^ right(a, 22)) + ((a & b1) ^ (a & c) ^ (b1 & c))) | 0;
      i1 = g; g = f; f = e; e = (d + x) | 0; d = c; c = b1; b1 = a; a = (x + y) | 0;
    }
    h = [a, b1, c, d, e, f, g, i1].map((x, i) => (x + h[i]) | 0);
  }
  return spread(h, true);
};
// AES, one block after the other.
const twice = (x) => (x << 1) ^ (x & 128 ? 0x11B : 0), times = (a, b) => { let out = 0; for (; b; b >>= 1) { if (b & 1) out ^= a; a = twice(a); } return out; };
const BOX = new Uint8Array(256), BACK = new Uint8Array(256);
{ let p = 1, q = 1; do { p = (p ^ twice(p)) & 255; q ^= q << 1; q ^= q << 2; q ^= q << 4; q &= 255; if (q & 128) q ^= 9; BOX[p] = q ^ (q << 1 | q >> 7) ^ (q << 2 | q >> 6) ^ (q << 3 | q >> 5) ^ (q << 4 | q >> 4) ^ 99; } while (p !== 1); BOX[0] = 99; BOX.forEach((x, i) => { BACK[x] = i; }); }
const M = Object.fromEntries([2, 3, 9, 11, 13, 14].map((n) => [n, Uint8Array.from({ length: 256 }, (_, x) => times(x, n))]));
const expand = (key) => {
  const n = key.length / 4, rounds = n + 6, w = new Uint8Array(16 * (rounds + 1)); w.set(key); let r = 1;
  for (let i = n; i < 4 * (rounds + 1); i++) {
    let t = w.slice(i * 4 - 4, i * 4);
    if (i % n === 0) { t = Uint8Array.of(BOX[t[1]] ^ r, BOX[t[2]], BOX[t[3]], BOX[t[0]]); r = twice(r) & 255; } else if (n > 6 && i % n === 4) t = t.map((x) => BOX[x]);
    for (let k = 0; k < 4; k++) w[i * 4 + k] = w[(i - n) * 4 + k] ^ t[k];
  }
  return { w, rounds };
};
const lock = ({ w, rounds }, s) => {
  for (let i = 0; i < 16; i++) s[i] ^= w[i];
  for (let r = 1; r <= rounds; r++) {
    const t = new Uint8Array(16); for (let i = 0; i < 16; i++) t[i] = BOX[s[(i + (i % 4) * 4) % 16]];
    for (let c = 0; c < 16; c += 4) for (let k = 0; k < 4; k++) s[c + k] = (r === rounds ? t[c + k] : M[2][t[c + k]] ^ M[3][t[c + (k + 1) % 4]] ^ t[c + (k + 2) % 4] ^ t[c + (k + 3) % 4]) ^ w[r * 16 + c + k];
  }
};
const unlock = ({ w, rounds }, s) => {
  for (let r = rounds; r > 0; r--) {
    const t = s.map((x, i) => x ^ w[r * 16 + i]), u = new Uint8Array(16);
    for (let c = 0; c < 16; c += 4) for (let k = 0; k < 4; k++) u[c + k] = r === rounds ? t[c + k] : M[14][t[c + k]] ^ M[11][t[c + (k + 1) % 4]] ^ M[13][t[c + (k + 2) % 4]] ^ M[9][t[c + (k + 3) % 4]];
    for (let i = 0; i < 16; i++) s[(i + (i % 4) * 4) % 16] = BACK[u[i]];
  }
  for (let i = 0; i < 16; i++) s[i] ^= w[i];
};
const sys = {
  unpack: async (kind, b) => {
    if (!FORMAT[kind]) throw new Error("This kind of packing is not known.");
    try { return await flow(new DecompressionStream(FORMAT[kind]), b); } catch (e) {
      // Some games fill the rest of the file with zeros.
      let end = b.length; while (end > 0 && b[end - 1] === 0) end--;
      for (let more = 0; end < b.length && more < 5 && end + more < b.length; more++) try { return await flow(new DecompressionStream(FORMAT[kind]), b.subarray(0, end + more)); } catch { /* one more zero belongs to it */ }
      throw new Error("The content of this file could not be unpacked.");
    }
  },
  pack: async (kind, b) => { if (!FORMAT[kind]) throw new Error("This kind of packing is not known."); return flow(new CompressionStream(FORMAT[kind]), b); },
  hash: (kind, b) => {
    const four = (n) => Uint8Array.of(n >>> 24, n >>> 16 & 255, n >>> 8 & 255, n & 255);
    if (kind === "crc32") { let c = 0xFFFFFFFF; for (let i = 0; i < b.length; i++) c = crcTable[(c ^ b[i]) & 255] ^ (c >>> 8); return four((c ^ 0xFFFFFFFF) >>> 0); }
    if (kind === "adler32") { let x = 1, y = 0; for (const v of b) { x = (x + v) % 65521; y = (y + x) % 65521; } return four((y * 65536 + x) >>> 0); }
    if (kind.startsWith("sum")) return four(b.reduce((n, v) => (n + v) >>> 0, 0));
    const make = { md5, sha1, sha256 }[kind]; if (!make) throw new Error("This kind of checksum is not known."); return make(b);
  },
  base64: (text) => Uint8Array.from(atob(text), (c) => c.charCodeAt(0)),
  cipher: (layer, b, open) => {
    if (b.length % 16) throw new Error("The content of this file could not be decrypted.");
    const key = expand(Uint8Array.from(hex(layer.key))), cbc = layer.kind === "aes-cbc", out = Uint8Array.from(b); let last = cbc ? Uint8Array.from(hex(layer.iv)) : null;
    for (let at = 0; at < out.length; at += 16) {
      const s = out.subarray(at, at + 16), was = open ? s.slice() : null;
      if (open) { unlock(key, s); if (cbc) { for (let i = 0; i < 16; i++) s[i] ^= last[i]; last = was; } }
      else { if (cbc) for (let i = 0; i < 16; i++) s[i] ^= last[i]; lock(key, s); if (cbc) last = s; }
    }
    return out;
  },
};

// The place of a value in JSON text, so that everything else stays as it is.
function locate(text, want) {
  let i = 0;
  const space = () => { while (/\s/.test(text[i])) i++; };
  const string = () => { const from = i++; while (text[i] !== '"') i += text[i] === "\\" ? 2 : 1; i++; return JSON.parse(text.slice(from, i)); };
  const skip = () => {
    space(); const from = i, parts = [];
    if (text[i] === '"') string();
    else if (text[i] === "{" || text[i] === "[") {
      const list = text[i++] === "["; space();
      while (text[i] !== "}" && text[i] !== "]") {
        let key = parts.length; if (!list) { key = string(); space(); i++; }
        parts.push({ key, ...skip() }); space(); if (text[i] === ",") { i++; space(); }
      }
      i++;
    } else while (i < text.length && !/[\s,}\]]/.test(text[i])) i++;
    return { from, to: i, parts };
  };
  let node = skip();
  for (const key of want.replace(/\[(\d+)\]/g, ".$1").split(".").filter(Boolean)) { node = node.parts.find((p) => String(p.key) === key); if (!node) return null; }
  return node;
}

function find(b, pattern, nth) {
  const want = pattern.startsWith("text:") ? [...new TextEncoder().encode(pattern.slice(5))] : hex(pattern), hits = [];
  for (let i = 0; i + want.length <= b.length; i++) if (want.every((x, k) => x === null || x === b[i + k])) { hits.push(i + want.length); if (nth ? hits.length === nth : hits.length > 1) break; }
  return nth ? hits[nth - 1] : hits.length === 1 ? hits[0] : undefined;
}

// Not a mistake of the player: the file is simply not one for this editor.
const unfit = (text) => Object.assign(new Error(text), { unfit: true });
const words = (v) => (typeof v === "bigint" ? `${v}n` : JSON.stringify(v));

class Save {
  static async open(module, file, raw) { const s = await Save.unpacked(module, file, raw); await s.start(); return s; }
  static async unpacked(module, file, raw) {
    const s = new Save(); Object.assign(s, { editor: module.editor, script: module.script, file, json: file.layout === "json", lists: {} });
    s.app = { unpack: sys.unpack, pack: sys.pack, hash: sys.hash, base64: sys.base64, file: file.id, log: () => {}, list: (n) => s.lists[n] };
    s.levels = [Uint8Array.from(raw)];
    for (const layer of file.layers || []) {
      const b = s.levels.at(-1), from = num(layer.from || 0), body = b.subarray(from);
      let out;
      if (layer.kind === "xor") { const key = hex(layer.key); out = body.map((x, i) => x ^ key[i % key.length]); }
      else if (layer.kind.startsWith("aes")) out = sys.cipher(layer, body, true);
      else if (layer.kind === "base64") out = sys.base64(new TextDecoder().decode(body).trim());
      else out = await sys.unpack(layer.kind, body);
      s.levels.push(Uint8Array.from(out));
    }
    s.b = s.levels.at(-1); return s;
  }
  async start() {
    const s = this, file = s.file;
    for (const [name, list] of Object.entries(s.editor.lists || {})) s.lists[name] = list === "script" ? await s.script.list(name, s.app) : list;
    if (s.json) JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(s.b));
    for (const c of file.check) if (!s.passes(c)) throw unfit("check not passed: " + JSON.stringify(c));
    if (file.versions) { s.version = Object.keys(file.versions).find((k) => file.versions[k].every((c) => s.passes(c))); if (!s.version) { if (!file.otherwise) throw unfit("unknown version of the save"); s.version = file.otherwise; s.warning = "unknown version, opened as " + file.otherwise; } }
    if (file.known && !file.known.every((c) => s.passes(c))) s.warning = "unknown version";
    for (const c of file.checksums || []) if (!same(s.stored(c), s.sum(c))) throw unfit(`the ${c.kind} checksum is not correct`);
    if (file.script) {
      s.model = await s.script.open(s.b, s.app);
      const fine = s.script.check ? await s.script.check(s.model) : true;
      if (fine?.warning) s.warning = fine.warning; else if (fine !== true) throw new Error(fine);
    }
  }
  level(n) { return n === undefined || n >= this.levels.length - 1 ? this.b : this.levels[n]; }
  passes(c) {
    const b = this.level(c.layer);
    if (c.size) return b.length >= c.size[0] && b.length <= c.size[1];
    if (c.path) return locate(new TextDecoder().decode(b), c.path) !== null;
    if (c.find) return find(b, c.find, 1) !== undefined;
    let o = num(c.offset); if (o < 0) o += b.length;
    if (c.in) return o + SIZE[c.type] <= b.length && c.in.includes(Number(view(b)["get" + CALL[c.type]](o, !(c.big ?? this.file.big))));
    return hex(c.is).every((x, k) => x === null || b[o + k] === x);
  }
  sum(c) {
    const b = this.level(c.layer), out = sys.hash(c.kind, b.subarray(num(c.from), c.to === "end" ? b.length : num(c.to)));
    if (!c.at.type) return out;
    const n = view(out).getUint32(0), size = SIZE[c.at.type], to = new Uint8Array(size);
    view(to)["set" + CALL[c.at.type]](0, c.kind === "sum8" ? n & 255 : c.kind === "sum16" ? n & 65535 : n, !(c.at.big ?? this.file.big)); return to;
  }
  stored(c) { const b = this.level(c.layer); let o = num(c.at.offset); if (o < 0) o += b.length; return b.subarray(o, o + this.sum(c).length); }
  store(c) { const b = this.level(c.layer); let o = num(c.at.offset); if (o < 0) o += b.length; b.set(this.sum(c), o); }

  // One value
  places(at) { const a = Array.isArray(at) ? at : isPlace(at) ? [at] : [at[this.version]]; return a.filter(Boolean); }
  spot(a, base) {
    let o = a.find ? find(this.b, a.find, a.nth) : num(a.offset); if (o === undefined) return;
    if (!a.find) o = o < 0 ? this.b.length + o : base + o;
    if (a.follow) o = Number(view(this.b)["get" + CALL[a.follow]](o, !(a.big ?? this.file.big)));
    o += a.plus || 0; return o >= 0 && o < this.b.length ? o : undefined;
  }
  async get(c, row, extra) {
    const [a] = this.places(c.at); if (!a) return;
    if (a.script) return this.script.read(this.model, a.script, extra ?? row);
    if (this.json) { const text = new TextDecoder().decode(this.b), n = locate(text, (row === undefined ? "" : row + ".") + a.path); return n ? JSON.parse(text.slice(n.from, n.to)) : undefined; }
    const o = this.spot(a, row || 0); if (o === undefined) return;
    if (a.type === "bit") { const n = (a.bit || 0) + (extra || 0); return this.b[o + (n >> 3)] >> (n & 7) & 1; }
    if (a.type === "text") { const s = this.b.subarray(o, o + a.bytes), text = new TextDecoder(a.encoding === "utf16" ? "utf-16le" : "utf-8").decode(s), end = text.indexOf("\0"); return end < 0 ? text : text.slice(0, end); }
    const v = view(this.b)["get" + CALL[a.type]](o + (extra || 0), !(a.big ?? this.file.big)); return typeof v === "bigint" && v <= 9007199254740991n && v >= -9007199254740991n ? Number(v) : v;
  }
  async put(c, value, row, extra) {
    for (const a of this.places(c.at)) {
      if (a.script) { await this.script.write(this.model, a.script, value, extra ?? row); continue; }
      if (this.json) { const text = new TextDecoder().decode(this.b), n = locate(text, (row === undefined ? "" : row + ".") + a.path); this.b = new TextEncoder().encode(text.slice(0, n.from) + JSON.stringify(value) + text.slice(n.to)); continue; }
      const o = this.spot(a, row || 0);
      if (a.type === "bit") { const n = (a.bit || 0) + (extra || 0), i = o + (n >> 3); this.b[i] = value ? this.b[i] | 1 << (n & 7) : this.b[i] & ~(1 << (n & 7)); continue; }
      if (a.type === "text") {
        const s = a.encoding === "utf16" ? Uint8Array.from([...value].flatMap((ch) => [...ch].flatMap((_, i) => [ch.charCodeAt(i) & 255, ch.charCodeAt(i) >> 8]))) : new TextEncoder().encode(value);
        if (s.length > a.bytes) throw new Error("This text is too long."); this.b.fill(0, o, o + a.bytes); this.b.set(s, o); continue;
      }
      if (RANGE[a.type] && (value < RANGE[a.type][0] || value > RANGE[a.type][1])) throw new Error(`${value} does not fit in ${a.type}.`);
      view(this.b)["set" + CALL[a.type]](o + (extra || 0), a.type.endsWith("64") && a.type[0] !== "f" ? BigInt(Math.round(value)) : value, !(a.big ?? this.file.big));
    }
  }
  // What the player sees
  async show(c, row) {
    const v = await this.get(c, row); if (v === undefined || v === null) return v;
    if (c.kind === "switch") return typeof v === "boolean" ? v : v === (c.on ?? 1);
    if (!c.store) return v;
    return Number(((Number(v) - (c.store.plus || 0)) / (c.store.times || 1)).toPrecision(12));
  }
  async set(c, value, row) {
    if (c.kind === "switch") value = c.at.script || this.json && typeof (await this.get(c, row)) === "boolean" ? !!value : value ? c.on ?? 1 : c.off ?? 0;
    if (c.kind === "number" || c.kind === "time") { const { min = 0, max } = await this.limits(c, row); if (value < min || value > max) throw new Error(`${value} is outside ${min} to ${max}.`); if (c.store) { value = value * (c.store.times || 1) + (c.store.plus || 0); if (!this.places(c.at)[0].type?.startsWith("f")) value = Math.round(value); } }
    await this.put(c, value, row);
  }
  async limits(c, row) { const l = c.limits === "script" ? await this.script.limits(this.model, c.at.script, row) : c; return l?.tried === undefined || Array.isArray(l.tried) ? l : { ...l, tried: [l.tried, l.tried] }; }
  // For actions: the limit of the game, if the control goes further than the game does.
  async usual(c, which) { const l = await this.limits(c), usual = l.game || l.tried; return usual ? usual[which === "min" ? 0 : 1] : l[which] ?? 0; }
  async options(c, row) { return c.options === "script" ? this.script.options(this.model, c.at.script, row) : c.options || this.lists[c.list]; }
  // Tables. A table inside a row gets the ID of that row as parent.
  async list(c, parent) {
    const r = c.rows; if (r.script) return (await this.script.rows(this.model, r.script, parent)).map((x) => (x !== null && typeof x === "object" ? x : { id: x }));
    if (this.json) { const p = (parent === undefined ? "" : parent + ".") + r.path; return (locate(new TextDecoder().decode(this.b), p)?.parts || []).map((_, i) => ({ id: `${p}[${i}]` })); }
    const n = r.count ? await this.get({ at: r.count }, parent) : r.most, first = (parent || 0) + num(r.offset), all = [];
    for (let i = 0; i < n; i++) { const o = first + i * r.size; if (!r.empty || await this.get({ at: { ...r.empty, offset: num(r.empty.offset) } }, o) !== r.empty.is) all.push({ id: o }); }
    return all;
  }
  async rows(c, parent) { return (await this.list(c, parent)).map((x) => x.id); }
  async add(c, value, parent) {
    const r = c.rows; if (r.script) return this.script.add(this.model, r.script, value, parent);
    const list = await this.rows(c, parent); if (r.most && list.length >= r.most) throw new Error("No more entries fit.");
    let row;
    if (this.json) { const p = (parent === undefined ? "" : parent + ".") + r.path, text = new TextDecoder().decode(this.b), n = locate(text, p), at = n.parts.at(-1)?.to ?? n.from + 1; this.b = new TextEncoder().encode(text.slice(0, at) + (n.parts.length ? "," : "") + JSON.stringify(c.add.new) + text.slice(at)); row = `${p}[${n.parts.length}]`; }
    else {
      const first = (parent || 0) + num(r.offset); row = first + list.length * r.size;
      if (r.count) await this.put({ at: r.count }, list.length + 1, parent); else for (row = first; list.includes(row); row += r.size);
      this.b.set(hex(c.add.new), row);
    }
    if (value !== undefined) await this.set(c.columns[0], value, row); return row;
  }
  // With `once`: what is there already, also in the other tables it names.
  async had(c, parent) {
    const all = [], more = (Array.isArray(c.once) ? c.once : []).map((id) => this.editor.groups.flatMap((g) => g.controls).find((x) => x.id === id));
    for (const t of [c, ...more]) for (const row of await this.rows(t, t === c ? parent : undefined)) { const v = await this.show(t.columns[0], row); if (v !== undefined && v !== null) all.push(v); }
    return all;
  }
  async addAll(c, values, parent) {
    const had = new Set(await this.had(c, parent)), want = values.filter((v) => !had.has(v)), most = c.rows.script ? undefined : c.rows.most, room = most ? most - (await this.rows(c, parent)).length : want.length;
    if (want.length && room < 1) throw new Error("No more entries fit.");
    for (const v of want.slice(0, room)) await this.add(c, v, parent);
    return room < want.length ? `Only ${room} of ${want.length} fit` : "";
  }
  async remove(c, row, parent) {
    const r = c.rows; if (r.script) return this.script.remove(this.model, r.script, row, parent);
    if (this.json) { const text = new TextDecoder().decode(this.b), p = locate(text, row.replace(/\[\d+\]$/, "")).parts, i = Number(/\[(\d+)\]$/.exec(row)[1]); const [from, to] = p.length === 1 ? [p[0].from, p[0].to] : i ? [p[i - 1].to, p[i].to] : [p[0].from, p[1].from]; this.b = new TextEncoder().encode(text.slice(0, from) + text.slice(to)); return; }
    if (!r.count) { this.b.fill(0, row, row + r.size); return; }
    const n = (await this.rows(c, parent)).length, end = (parent || 0) + num(r.offset) + n * r.size; this.b.copyWithin(row, row + r.size, end); this.b.fill(0, end - r.size, end); await this.put({ at: r.count }, n - 1, parent);
  }
  // In a row, `when` looks at the columns of the same row first.
  async holds(w, row, columns = []) {
    if (!w) return true; if (w.all) { for (const x of w.all) if (!(await this.holds(x, row, columns))) return false; return true; }
    if (w.any) { for (const x of w.any) if (await this.holds(x, row, columns)) return true; return false; }
    if (w.script) return (await this.script.read(this.model, w.script, row)) === true;
    const own = columns.find((x) => x.id === w.id), v = own ? await this.show(own, row) : await this.show(this.editor.groups.flatMap((g) => g.controls).find((x) => x.id === w.id));
    return (w.is === undefined || v === w.is) && (w.not === undefined || v !== w.not) && (w.least === undefined || v >= w.least) && (w.most === undefined || v <= w.most);
  }
  // true: possible, a text: why not, null: does not exist in this row
  async can(name, row) { return this.script?.can ? this.script.can(this.model, name, row) : true; }
  async controls(usable) {
    const all = [];
    for (const g of this.editor.groups) if ((g.file || this.editor.files[0].id) === this.file.id && await this.holds(g.when)) for (const c of g.controls) if (!usable || await this.holds(c.when)) all.push(c);
    return all;
  }
  async act(c) {
    for (const step of c.do) {
      if (step.run) { await this.run(step.run); continue; }
      const t = (await this.controls()).find((x) => x.id === step.set); if (!t) continue;
      if (t.kind === "flags") for (const e of this.lists[t.list]) await this.flag(t, e.value, step.to === "on");
      else await this.set(t, step.to === "on" ? true : step.to === "off" ? false : step.to === "max" || step.to === "min" ? await this.usual(t, step.to) : step.to);
    }
  }
  async run(name, row) { const said = await this.script.run(this.model, name, row); if (said !== undefined && typeof said !== "string") throw new Error(`run "${name}" has to return a text or nothing`); return said; }
  async flag(c, value, on) { await this.put(c, c.at.script ? !!on : on ? 1 : 0, undefined, value); }
  // What the list of saves shows for this file. A script reads it from the file alone, without opening it.
  static async summary(module, file, raw) {
    const s = await Save.unpacked(module, file, raw), x = await module.script.summary(s.b, s.app); return x;
  }
  async summed() {
    const c = this.file.summary, all = this.editor.groups.flatMap((g) => g.controls), one = async (id) => { const k = all.find((x) => x.id === id), v = await this.show(k); return k.kind === "choice" ? (await this.options(k)).find((e) => e.value === v)?.name : v; };
    const detail = []; for (const id of [c.detail || []].flat()) detail.push(await one(id));
    return { name: String(await one(c.name) ?? ""), detail: detail.filter((x) => x !== undefined && x !== null).join(", "), ...(c.saved ? { saved: await one(c.saved) } : {}), ...(c.order ? { order: await one(c.order) } : {}) };
  }
  // Everything the page shows, to compare before and after. Rows are named by their place, or by their ID.
  async values(byId) {
    const all = {};
    const table = async (c, parent, name) => {
      let i = 0;
      for (const { id: row } of await this.list(c, parent)) {
        const here = `${name} > ${byId ? row : i + 1}`; i++;
        for (const k of c.columns) if (k.kind === "table") await table(k, row, `${here} > ${k.id}`); else if (k.kind !== "action") all[`${here} > ${k.id}`] = await this.holds(k.when, row, c.columns) ? await this.show(k, row) : null;
      }
      all[`${name} > rows`] = i;
    };
    for (const c of await this.controls()) {
      if (c.kind === "flags") for (const e of this.lists[c.list]) all[`${c.id} > ${e.name}`] = !!(await this.get(c, undefined, e.value));
      else if (c.kind === "table") await table(c, undefined, c.id);
      else if (c.at) all[c.id] = await this.show(c);
    }
    return all;
  }
  async finish() {
    if (this.file.script) this.b = await this.script.close(this.model, this.app);
    this.levels[this.levels.length - 1] = this.b;
    const sums = (n) => { for (const c of this.file.checksums || []) if ((c.layer ?? this.levels.length - 1) === n) this.store(c); };
    for (let i = this.levels.length - 1; i >= 0; i--) {
      sums(i); if (!i) break;
      const layer = this.file.layers[i - 1], from = num(layer.from || 0), plain = this.level(i), before = this.levels[i - 1].slice(0, from); let body;
      if (layer.kind === "xor") { const key = hex(layer.key); body = plain.map((x, k) => x ^ key[k % key.length]); }
      else if (layer.kind.startsWith("aes")) body = sys.cipher(layer, plain, false);
      else if (layer.kind === "base64") body = new TextEncoder().encode(btoa(Array.from(plain, (x) => String.fromCharCode(x)).join("")));
      else body = await sys.pack(layer.kind, plain);
      for (const [k, n] of [["unpacked", plain.length], ["packed", body.length]]) if (layer[k]) view(before)["set" + CALL[layer[k].type]](num(layer[k].offset), n, !(layer[k].big ?? this.file.big));
      this.levels[i - 1] = join([before, body]);
    }
    return this.levels.length === 1 ? this.b : this.levels[0];
  }
}

// ---------- What the app asks for ----------
const plain = (value) => JSON.stringify(value, (_, v) => (typeof v === "bigint" ? String(v) : v));
const sentence = (e) => { const t = String(e?.message || e).trim(); return t ? t[0].toUpperCase() + t.slice(1) + (/[.!?]$/.test(t) ? "" : ".") : "This did not work."; };
const fits = (f, name) => new RegExp("^" + f.match.replace(/[.+^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*").replace(/\?/g, ".") + "$", "i").test(name);
const differ = (a, b) => [...new Set([...Object.keys(a), ...Object.keys(b)])].filter((k) => words(a[k]) !== words(b[k]));
const bytesAt = async (url) => { const answer = await fetch(url); if (!answer.ok) throw new Error("The file could not be read."); return new Uint8Array(await answer.arrayBuffer()); };
let module, file, raw, save, steps = [], past = [], future = [], ready = null;

const all = () => module.editor.groups.flatMap((g) => g.controls);
const control = (path) => path.slice(1).reduce((c, id) => c.columns.find((k) => k.id === id), all().find((c) => c.id === path[0]));
const holder = (path) => (path.length > 1 ? control(path.slice(0, -1)) : null);
const nameOf = (list, v) => list?.find((x) => x.value === v)?.name;
const reopen = async () => { save = await Save.open(module, file, raw); };

/** One step of the player. The same steps always give the same result. */
async function carryOut(s) {
  const c = control(s.path);
  switch (s.do) {
    case "set": await save.set(c, s.value, s.row); return;
    case "flag": await save.flag(c, s.value, s.on); return;
    case "flags": for (const v of s.values) await save.flag(c, v, s.on); return;
    case "add": return save.add(c, s.value === null ? undefined : s.value, s.outer ?? undefined);
    case "adds": return save.addAll(c, s.values, s.outer ?? undefined);
    case "remove": await save.remove(c, s.row, s.outer ?? undefined); return;
    case "max": {
      // A section names its controls, a column its rows. Whatever is higher already stays.
      let count = 0; const targets = s.rows ? s.rows.map((row) => [c, row]) : s.ids.map((id) => [control([id]), undefined]), beside = s.rows ? holder(s.path).columns : [];
      for (const [k, row] of targets) {
        if (k.when && !(await save.holds(k.when, row, beside))) continue; const now = await save.show(k, row); if (now === undefined || now === null) continue;
        const l = await save.limits(k, row), top = (l.game || l.tried)?.[1]; if (top === undefined || Number(now) >= top) continue; await save.set(k, top, row); count++;
      }
      return count;
    }
    case "run": if (s.row !== undefined && s.row !== null) return save.run(c.run, s.row); { const said = []; for (const d of c.do) { if (d.run) { if (await save.can(d.run) === true) said.push(await save.run(d.run)); } else await save.act({ do: [d] }); } return said.filter(Boolean).join(", "); }
  }
}
// The app gets large numbers as text, so they are compared the way it sees them.
const sets = (s) => s.do === "set" || s.do === "flag", alike = (was, s) => plain(was) === plain(s.do === "flag" ? s.on : s.value);
const present = async (s) => (s.do === "flag" ? !!(await save.get(control(s.path), undefined, s.value)) : save.show(control(s.path), s.row));
/** Opens the original again and repeats the steps. One that changes nothing any more is left out. */
async function replay(list = steps) {
  await reopen(); const kept = [];
  for (const s of list) {
    if (!sets(s)) { await carryOut(s); kept.push(s); continue; }
    const was = await present(s); if (alike(was, s)) continue;
    await carryOut(s); kept.push({ ...s, was });
  }
  steps = kept;
}
const target = (s) => `${s.path.join("/")}|${s.row ?? ""}|${s.do === "flag" ? words(s.value) : ""}`;
/** Another item in a row starts afresh, so what was changed on the last one goes with it. */
const belongs = (s, to) => to.path.length > 1 && holder(to.path).columns[0].id === to.path.at(-1) && control(to.path).kind === "choice"
  && s.path.length === to.path.length && s.path.slice(0, -1).join("/") === to.path.slice(0, -1).join("/") && words(s.row) === words(to.row);

async function stateOf(c, tagged) {
  const s = { id: c.id, kind: c.kind, name: c.name }; for (const k of ["detail", "status", "warning", "unit", "look", "step", "add", "delete", "all", "list", "pattern", "section", "help", "note", "allName", "untested", "untestedDelete"]) if (c[k] !== undefined) s[k] = k === "add" ? true : c[k];
  if (c.kind === "table") { s.columns = c.columns.map(column); s.count = (await save.list(c)).length; if (c.once) { s.once = true; s.had = await save.had(c); } }
  if (c.when && !(await save.holds(c.when))) { s.off = c.why || "Not possible in this save"; return s; }
  if (c.kind === "table") return s;
  if (c.kind === "action") {
    let able = c.do.some((d) => d.set), why; for (const d of c.do) if (d.run) { const can = await save.can(d.run); if (can === true) able = true; else why ??= can; }
    if (!able) s.off = why || "Nothing to do"; return s;
  }
  if (c.kind === "flags") { s.on = []; for (const e of save.lists[c.list]) if (await save.get(c, undefined, e.value)) s.on.push(e.value); return s; }
  const v = await save.show(c);
  if (v === undefined || v === null) { s.off = c.kind === "info" ? "" : save.places(c.at).length ? "Not found in this save" : "Not in this version of the game"; return s; }
  s.value = v; if (c.at && !Array.isArray(c.at) && c.at.type === "text") s.bytes = c.at.bytes;
  if (c.kind === "number" || c.kind === "time") { const l = await save.limits(c); s.limits = { min: l.min ?? 0, max: l.max, usual: l.game || l.tried, tried: !l.game && !!l.tried }; }
  if (c.kind === "choice") { const o = c.list ? null : await save.options(c); if (o) s.options = o; s.shown = nameOf(o || save.lists[c.list], v) ?? null; }
  return s;
}
const column = (k) => ({ id: k.id, kind: k.kind, name: k.name, ...(k.detail ? { detail: k.detail } : {}), ...(k.warning ? { warning: k.warning } : {}), ...(k.unit ? { unit: k.unit } : {}), ...(k.step ? { step: k.step } : {}), ...(k.look ? { look: k.look } : {}), ...(k.list ? { list: k.list } : {}), ...(k.note ? { note: k.note } : {}), ...(k.help ? { help: k.help } : {}), ...(k.all ? { all: true } : {}), ...(k.allName ? { allName: k.allName } : {}), ...(k.untested ? { untested: true } : {}), ...(k.untestedDelete ? { untestedDelete: true } : {}), ...(k.line ? { line: true } : {}), ...(k.add ? { add: true } : {}), ...(k.once ? { once: true } : {}), ...(k.delete ? { delete: true } : {}), ...(k.columns ? { columns: k.columns.map(column) } : {}) });

window.garlic = {
  /** Reads an editor. Everything about it that does not depend on a save. */
  async load(url) {
    module = await import(url); file = raw = save = undefined; steps = []; past = []; future = [];
    const e = module.editor; if (!e || e.format !== 1) throw new Error("This editor needs a newer version of the app.");
    return plain({ name: e.name, version: e.version || "", status: e.status || "beta", filters: e.filters || [], stats: e.stats || [], summary: e.files.some((f) => f.summary), files: e.files.map((f) => ({ match: f.match, name: f.name || "" })) });
  },
  /** What the files are, for the list of saves. Null where the editor does not know the file. */
  async summaries(files) {
    const out = [];
    for (const f of files) try {
      const fit = module.editor.files.find((x) => fits(x, f.name)); if (!fit?.summary) { out.push(null); continue; }
      const bytes = await bytesAt(f.url), x = fit.summary === "script" ? await Save.summary(module, fit, bytes) : await (await Save.open(module, fit, bytes)).summed();
      out.push(x?.name ? { name: String(x.name), detail: String(x.detail ?? ""), order: typeof x.order === "number" ? x.order : null, saved: x.saved || null } : null);
    } catch { out.push(null); }
    return plain(out);
  },
  /** Opens a file. It says why when the editor cannot change it. */
  async open(url, name) {
    steps = []; past = []; future = []; ready = null; save = undefined; file = module.editor.files.find((x) => fits(x, name)); if (!file) return plain({ no: "The editor of this game is not made for this file." });
    raw = await bytesAt(url);
    try { await reopen(); } catch (e) { const no = e?.unfit ? "This file is not one that the editor of this game can change." : sentence(e); save = undefined; return plain({ no }); }
    return plain({ warning: save.warning ? "This version of the game is not known to the editor yet. Values may be wrong." : "" });
  },
  async list(name) { return plain(save.lists[name] || []); },
  /** All groups with the values they have now. */
  async page() {
    const groups = [], tagged = {}, own = module.editor.files[0].id;
    for (const f of module.editor.filters || []) if (f.script) { tagged[f.tag] = {}; for (const n of Object.keys(save.lists)) tagged[f.tag][n] = await save.script.tagged(save.model, f.tag, n); }
    for (const g of module.editor.groups) {
      if ((g.file || own) !== file.id || !(await save.holds(g.when))) continue;
      const controls = []; for (const c of g.controls) controls.push(await stateOf(c));
      const ids = new Set(g.controls.map((c) => c.id)); const more = {}; for (const k of ["area", "icon", "help", "note", "untested", "sections"]) if (g[k]) more[k] = g[k];
      groups.push({ name: g.name, detail: g.detail || "", ...more, controls, changes: steps.filter((s) => ids.has(s.path[0])).length });
    }
    return plain({ groups, tagged, changes: steps.length, undo: past.length, redo: future.length });
  },
  /** The rows of a table. A table inside a row gets the ID of that row. */
  async rows(path, outer) {
    const c = control(path), rows = [];
    for (const r of await save.list(c, outer ?? undefined)) {
      const row = { id: r.id, level: r.level || 0, cells: {}, names: {}, counts: {}, buttons: {} }; for (const k of ["group", "tag"]) if (r[k] !== undefined) row[k] = r[k];
      if (r.delete === false) row.stays = true; else if (typeof r.delete === "string") row.ask = r.delete;
      for (const k of c.columns) {
        if (!(await save.holds(k.when, r.id, c.columns))) continue;
        if (k.kind === "table") { const inner = await save.list(k, r.id), count = {}; for (const x of inner) count[x.tag ?? ""] = (count[x.tag ?? ""] || 0) + 1; row.counts[k.id] = count; continue; }
        if (k.kind === "action") { const can = await save.can(k.run, r.id); if (can !== null && can !== undefined) row.buttons[k.id] = can === true ? "" : String(can); continue; }
        const v = await save.show(k, r.id); if (v === undefined || v === null) continue; row.cells[k.id] = v;
        if (k.kind === "choice") { const name = nameOf(k.list ? save.lists[k.list] : await save.options(k, r.id), v); if (name) row.names[k.id] = name; }
      }
      rows.push(row);
    }
    return plain(rows);
  },
  /** Limits and choices of one cell, only when somebody changes it. */
  async cell(path, row) {
    const c = control(path); if (c.kind === "choice") return plain({ options: c.list ? null : await save.options(c, row) });
    const l = await save.limits(c, row); return plain({ limits: { min: l.min ?? 0, max: l.max, usual: l.game || l.tried, tried: !l.game && !!l.tried } });
  },
  async change(step) {
    ready = null; const key = target(step), before = steps; let last = -1, said;
    if (sets(step)) for (let i = steps.length - 1; i >= 0 && sets(steps[i]); i--) if (target(steps[i]) === key) { last = i; break; }
    try {
      if (last < 0) {
        if (sets(step)) { step.was = await present(step); if (alike(step.was, step)) return plain({ said: "", changes: steps.length, steps: plain(steps) }); }
        said = await carryOut(step);
        if (step.do === "max" && !said) return plain({ said: "Nothing is below the limit of the game", changes: steps.length });
        steps = [...steps, step];
      } else if (save.places(control(step.path).at).some((a) => a.script)) {
        // A script can change more than this one value, and nobody knows how to take that back. So the original is opened again.
        await replay([...steps.filter((s, i) => i !== last && !(i > last && belongs(s, step))), step]);
      } else {
        await carryOut(step); const was = steps[last].was;
        steps = alike(was, step) ? steps.filter((_, i) => i !== last) : steps.map((s, i) => (i === last ? { ...step, was } : s));
      }
      if (plain(steps) !== plain(before)) { past.push(before); if (past.length > 200) past.shift(); future = []; }
      return plain({ said: typeof said === "string" && (step.do === "run" || step.do === "adds") ? said : "", row: step.do === "add" ? said : null, changes: steps.length, steps: plain(steps) });
    } catch (e) { const error = sentence(e); steps = before; try { await replay(); } catch { steps = []; await reopen(); } return plain({ error, changes: steps.length }); }
  },
  /** One change back, or forward again. The original is opened again and the other changes are repeated. */
  async back(forward) {
    const from = forward ? future : past, to = forward ? past : future; if (!from.length) return plain({ changes: steps.length, steps: plain(steps) });
    ready = null; to.push(steps); steps = from.pop(); await replay(); return plain({ changes: steps.length, steps: plain(steps) });
  },
  /** The changes of an earlier time, after the web view had to start again. */
  async resume(text) { steps = JSON.parse(text); past = []; future = []; ready = null; try { await replay(); } catch (e) { steps = []; await reopen(); return plain({ error: sentence(e), changes: 0 }); } return plain({ changes: steps.length, steps: plain(steps) }); },
  /** The finished file, opened again and compared before the app may keep it. */
  async finish() {
    const before = await save.values(), count = steps.length; let bytes, after;
    try { bytes = await save.finish(); after = await (await Save.open(module, file, bytes)).values(); } catch (e) { await replay(); return plain({ error: "The changed file could not be read again, so nothing was saved. " + sentence(e) }); }
    const lost = differ(before, after); await replay();
    if (lost.length) { const c = all().find((x) => x.id === lost[0].split(" > ")[0]); return plain({ error: `${c?.name || lost[0]} was not the same after saving, so nothing was saved.` }); }
    ready = Uint8Array.from(bytes); return plain({ size: ready.length, changes: count });
  },
  part(from, count) { const b = ready.subarray(from, from + count); let text = ""; for (let i = 0; i < b.length; i += 32768) text += String.fromCharCode.apply(null, b.subarray(i, i + 32768)); return btoa(text); },
  /** The app has stored it, so this is the file from now on. */
  async kept() { raw = ready; ready = null; steps = []; past = []; future = []; await reopen(); return plain({ changes: 0 }); },
};
})();
