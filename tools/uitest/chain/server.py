"""A made-up GarlicSaves for the screen tests. It knows nothing of the real one but its addresses and answers."""
import glob, hashlib, io, json, os, re, struct, sys, threading, time, uuid, zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

jobs, uploads, lock = {}, {}, threading.Lock()
LOG = open(sys.argv[2], "a") if len(sys.argv) > 2 else sys.stderr
SLOW = float(sys.argv[3]) if len(sys.argv) > 3 else 1.0
fail_next = {"n": 0}
# Backups in the cloud. A part takes longer when a test wants to stop it.
CLOUD_PART, clouds, hold = 4 * 1024 * 1024, {}, {"s": 0.6}
# What a test says about the account: its plan, the room it uses in the cloud, and whether the free queue is closed.
plan = {}


def backup(game, account, saves):
    files = [(name, image(name, size, name.encode())) for name, size in saves]
    head = json.dumps({"title": game, "owner": hashlib.sha256(account.encode()).hexdigest(), "files": [{"name": n, "size": len(d)} for n, d in files]}).encode()
    data = b"GS1!" + struct.pack(">I", len(head)) + head + b"".join(d for _, d in files)
    return data + hashlib.sha256(data).digest()


def stored(name, game, data, made, state="ready"):
    key = uuid.uuid4().hex
    clouds[key] = {"name": name, "title_id": game, "data": data, "size": len(data) if data else 0, "created_at": made, "state": state, "parts": {}}
    return key


def looked(data):
    """What another app finds in a backup."""
    length = struct.unpack(">I", data[4:8])[0]
    head = json.loads(data[8:8 + length])
    good = data[:4] == b"GS1!" and hashlib.sha256(data[:-32]).digest() == data[-32:] and 8 + length + sum(f["size"] for f in head["files"]) + 32 == len(data)
    return ("good" if good else "WRONG"), head["title"], head["owner"][:8], [f["name"] for f in head["files"]]


EDITORS = {}
for place in glob.glob(os.path.join(os.path.dirname(os.path.abspath(__file__)), "*.js")):
    data = open(place, "rb").read()
    EDITORS[hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()] = (os.path.basename(place), data)

def log(*words):
    print(time.strftime("%H:%M:%S"), *words, file=LOG, flush=True)


def sfo(game, account):
    fields = [("ACCOUNT_ID", 0x0004, bytes.fromhex(account)), ("MAINTITLE", 0x0204, b"Made-up Game\0"), ("SUBTITLE", 0x0204, b"Day 12\0"), ("TITLE_ID", 0x0204, game.encode() + b"\0")]
    names = values = index = b""
    for name, kind, value in fields:
        index += struct.pack("<HHIII", len(names), kind, len(value), len(value) + 2, len(values))
        names += name.encode() + b"\0"
        values += value + b"\0\0"
    start = 20 + len(index)
    return b"\0PSF" + bytes([1, 1, 0, 0]) + struct.pack("<III", start, start + len(names), len(fields)) + index + names + values


def image(name, size, inside):
    data = bytearray(hashlib.sha256(inside).digest() * (size // 32 + 1))[:size]
    data[0] = 2
    data[0x800:0x808] = b"pfsSKKey"
    return bytes(data)


def decrypt(files):
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as z:
        for name, data in files:
            assert data[0x800:0x808] == b"pfsSKKey", f"{name} is no save"
            game = "PPSA99999" if "other" in name else "PPSA08330" if "gow" in name else "PPSA12346" if "region" in name else "PPSA12345"
            note = {"schema_version": 1, "platform": "PS5", "title_id": game, "encrypted_name": name, "original_image_size_bytes": len(data)}
            z.writestr(name + "/chives.json", json.dumps(note))
            z.writestr(name + "/data/slot.bin", hashlib.sha256(data).hexdigest().encode() + struct.pack("<i", 12450) + b"x" * 4000)
            z.writestr(name + "/sce_sys/keystone", b"k" * 96)
            z.writestr(name + "/sce_sys/param.sfo", sfo(game, "efcdab8967452301" if "gow" in name or "region" in name else "f0debc9a78563412"))
    return out.getvalue()


def resign(files, account):
    """Encrypted saves, signed for somebody else. They keep their name and size."""
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as z:
        for name, data in files:
            assert data[0x800:0x808] == b"pfsSKKey", f"{name} is no encrypted save"
            z.writestr(name, image(name, len(data), b"signed for " + account.encode()))
            log("  resign", name, "for", account[:2])
    return out.getvalue()


def encrypt(files, account):
    """The files are ZIPs of folders, or one ZIP with all of them."""
    out, saves = io.BytesIO(), {}
    def look(data):
        with zipfile.ZipFile(io.BytesIO(data)) as z:
            for entry in z.namelist():
                if entry.lower().endswith(".zip"): look(z.read(entry))
            for note in [n for n in z.namelist() if n.endswith("chives.json")]:
                home, info = note[: -len("chives.json")], json.loads(z.read(note))
                inside = b"".join(n[len(home):].encode() + z.read(n) for n in sorted(z.namelist()) if n.startswith(home) and not n.endswith("/"))
                saves[info["encrypted_name"]] = (info["original_image_size_bytes"], inside)
                if b"\7" * 8 in inside: log("  WRONG, still says who shared it")
                log("  encrypt", info["title_id"], "key", inside.split(b"keystone")[1][:1].decode(), info["encrypted_name"], "for", account[:2] + "…", "sha", hashlib.sha256(inside).hexdigest()[:8], "99999" if struct.pack("<i", 99999) in inside else "as it was")
    for _, data in files: look(data)
    assert saves, "no save inside"
    with zipfile.ZipFile(out, "w") as z:
        for name, (size, inside) in saves.items(): z.writestr(name, image(name, size, inside))
    return out.getvalue()


# What people shared. The second game is the first one from another region.
SHARED = {"PPSA12345": [(1, "100% complete, all quests", "Everything is done.", 41), (2, "Start of Kuttenberg", None, 12)], "PPSA12346": [(5, "The other region", "Done over there.", 9), (6, "Not so good", "", -2)],
          "PPSA99999": [(7, "Everything unlocked", "", 5)], "PPSA08330": [(8, "Story complete", "", 1)]}


def shared(game):
    out = io.BytesIO()
    slots = {"PPSA99999": [("sdimg_other", 2_500_000)], "PPSA08330": [("sdimg_gow1", 4_000_000)]}.get(game, [("sdimg_playline0", 12_000_000), ("sdimg_playline4", 5_000_000), ("sdimg_settings", 1_000_000)])
    with zipfile.ZipFile(out, "w") as z:
        for index, (name, size) in enumerate(slots):
            z.writestr(name + "/chives.json", json.dumps({"schema_version": 1, "platform": "PS5", "title_id": game, "encrypted_name": name, "original_image_size_bytes": size}))
            z.writestr(name + "/game.whs", b"shared" * (3000 - index * 500))
            z.writestr(name + "/sce_sys/keystone", b"s" * 96)
            z.writestr(name + "/sce_sys/param.sfo", sfo(game, "0707070707070707"))
    return out.getvalue()


def unpack(name, data):
    if data[:4] == b"PK\x03\x04":
        with zipfile.ZipFile(io.BytesIO(data)) as z: return [(n.split("/")[-1], z.read(n)) for n in z.namelist() if not n.endswith("/")]
    return [(name, data)]


class Garlic(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *words): pass

    def body(self):
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            data = b""
            while True:
                size = int(self.rfile.readline().strip() or b"0", 16)
                if size == 0: self.rfile.readline(); return data
                data += self.rfile.read(size); self.rfile.readline()
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))

    def give(self, value, status=200, kind="application/json"):
        data = value if isinstance(value, bytes) else json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.split("?")[0]
        # The folder "Editors", the way GitHub answers.
        if path == "/editors/contents/Editors":
            files = [{"name": name, "sha": sha, "size": len(data), "type": "file"} for sha, (name, data) in EDITORS.items()]
            tag = '"' + "-".join(EDITORS) + '"'
            log("editors", "unchanged" if self.headers.get("If-None-Match") == tag else "list")
            if self.headers.get("If-None-Match") == tag: self.send_response(304); self.end_headers(); return
            body = json.dumps(files).encode(); self.send_response(200); self.send_header("ETag", tag); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body); return
        if path.startswith("/editors/git/blobs/"):
            name, data = EDITORS.get(path.split("/")[-1], (None, None))
            log("editor", name)
            return self.give(data, kind="application/octet-stream") if data else self.give({"message": "Not Found"}, 404)
        if path == "/api/v1/stats":
            return self.give({"queued": 4, "workers_online": 9, "timestamp": time.time(), "free_queued": 0 if plan.get("closed") else 3, "free_running": 1, "free_queue_closed": bool(plan.get("closed")), "priority_queued": 1, "priority_running": 2, "online_now": 31, "total_users": 900,
                              "stats": {"done": 90, "failed": 10, "total": 100, "spm": 2.5}, "op_stats": [{"operation": "decrypt", "done": 50, "failed": 5, "total": 55}]})
        if path == "/api/v1/account":
            return self.give(plan.get("account") or {"username": "tester", "supporter": True, "supporter_until": "2030-01-01T00:00:00Z", "subscription_type": "monthly"}) if self.headers.get("X-Worker-Key") else self.give({"error": "no key"}, 401)
        part = re.fullmatch(r"/api/v1/jobs/(\w+)(/result)?", path)
        if part and part[1] in jobs:
            job = jobs[part[1]]
            if self.headers.get("X-Job-Token") != "token-" + part[1]: return self.give({"error": "wrong token"}, 403)
            if part[2]: log("result of", part[1], len(job["result"])); return self.give(job["result"], kind="application/octet-stream")
            age = time.time() - job["made"]
            if job["keys"]: return self.give({"status": "done"})
            if age < 1 * SLOW: return self.give({"status": "queued", "queue_position": 3, "queue_total": 9})
            if age < 3 * SLOW: return self.give({"status": "running", "logs": [{"msg": "Mounting"}]})
            return self.give({"status": "failed", "error": job["error"]} if job["error"] else {"status": "done", "logs": [{"msg": "Mounting"}, {"msg": "Done"}]})
        if path.startswith("/api/v1/savedb"):
            if not self.headers.get("X-Worker-Key"): return self.give({"error": "sign in"}, 401)
            game = re.search(r"title_id=(\w+)", self.path)[1]
            part = re.fullmatch(r"/api/v1/savedb/(\d+)/download", path)
            if part:
                if int(part[1]) not in [one[0] for one in SHARED.get(game, [])]: return self.give({"error": "not found"}, 404)
                log("savedb download", part[1], game)
                return self.give(shared(game), kind="application/zip")
            log("savedb list", game)
            return self.give({"entries": [{"id": i, "title": t, "title_id": game, "description": d, "platform": "ps5", "score": s} for i, t, d, s in SHARED.get(game, [])], "has_next": False})
        if path == "/api/v1/cloud/list":
            log("cloud list")
            if "used" in plan: return self.give({"write": plan["used"] is not None, "backups": [{"id": "e" * 32, "title_id": "CUSA00001", "name": "a.gsbackup", "size_bytes": plan["used"], "state": "ready", "created_at": "2026-12-04T23:05:00Z"}] if plan["used"] else []})
            return self.give({"write": True, "backups": [{"id": k, "title_id": c["title_id"], "name": c["name"], "size_bytes": c["size"], "state": c["state"], "created_at": c["created_at"]} for k, c in clouds.items()]})
        part = re.fullmatch(r"/pilot/(\w+)", path)
        if part and part[1] in clouds:
            if self.headers.get("X-Worker-Key"): log("WRONG, the storage got the sign-in")
            data, span = clouds[part[1]]["data"], re.fullmatch(r"bytes=0-(\d+)", self.headers.get("Range", ""))
            log("cloud get", part[1][:4], self.headers.get("Range", "all"))
            if not span: time.sleep(hold["s"] * 3); return self.give(data, kind="application/octet-stream")
            some = data[:int(span[1]) + 1]
            self.send_response(206)
            self.send_header("Content-Range", f"bytes 0-{len(some) - 1}/{len(data)}")
            self.send_header("Content-Length", str(len(some)))
            self.end_headers()
            try: self.wfile.write(some)
            except OSError: pass
            return
        log("?", path)
        self.give({"error": "not found"}, 404)

    def do_PUT(self):
        path, body = self.path.split("?")[0], self.body()
        part = re.fullmatch(r"/pilot/(\w+)", path)
        if self.headers.get("X-Worker-Key"): log("WRONG, the storage got the sign-in")
        if not part or part[1] not in clouds: log("cloud part for nobody"); return self.give(b"", 404)
        number = int(re.search(r"part=(\d+)", self.path)[1])
        time.sleep(hold["s"])
        if fail_next.get("part") == number: fail_next["part"] = None; log("cloud part", number, "refused once"); return self.give(b"", 503)
        clouds[part[1]]["parts"][number] = body
        log("cloud part", number, len(body))
        self.give(b"")

    def do_POST(self):
        path, body = self.path.split("?")[0], self.body()
        if not self.headers.get("X-Worker-Key"): return self.give({"error": "sign in"}, 401)
        if path == "/test/region":
            stored("PPSA12346.gsbackup", "PPSA12346", backup("PPSA12346", "0123456789abcdef", [("sdimg_region", 2_000_000)]), "2026-12-04T23:05:00.000Z")
            return self.give({"ok": True})
        if path == "/test/plan":
            plan.clear(); plan.update(json.loads(body)); log("plan", json.dumps(plan)); return self.give({"ok": True})
        if path == "/test/slow": globals()["SLOW"] = float(body or b"1"); return self.give({"ok": True})
        if path == "/test/hold": hold["s"] = float(body or b"0.6"); return self.give({"ok": True})
        if path == "/api/v1/cloud/start":
            ask = json.loads(body)
            key = stored(ask["name"], ask["title_id"], b"", time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime()), "uploading")
            clouds[key]["size"] = ask["size"]
            log("cloud start", ask["name"], ask["size"])
            return self.give({"id": key, "part_size": CLOUD_PART, "urls": [f"http://127.0.0.1:{sys.argv[1]}/pilot/{key}?part={i}" for i in range(-(-ask["size"] // CLOUD_PART))]})
        part = re.fullmatch(r"/api/v1/cloud/(finish|delete|download)", path)
        if part:
            key = json.loads(body)["id"]
            if key not in clouds: return self.give({"error": "Backup not found."}, 404)
            log("cloud", part[1], clouds[key]["name"])
            if part[1] == "delete": del clouds[key]; return self.give({"ok": True})
            if part[1] == "download": return self.give({"url": f"http://127.0.0.1:{sys.argv[1]}/pilot/{key}"})
            up = clouds[key]
            up["data"] = b"".join(up["parts"][i] for i in sorted(up["parts"]))
            if len(up["data"]) != up["size"]: log("WRONG size", len(up["data"]), up["size"]); return self.give({"error": "incomplete"}, 400)
            up["state"] = "ready"
            log("cloud has", *looked(up["data"]))
            return self.give({"ok": True})
        if path == "/test/fail": fail_next["n"] = int(body or b"1"); return self.give({"ok": True})
        if path == "/api/upload/init":
            ask, name = json.loads(body), str(uuid.uuid4())
            uploads[name] = {"name": ask["filename"], "size": ask["total_size"], "parts": {}}
            log("upload", ask["filename"], ask["total_size"])
            return self.give({"upload_id": name})
        part = re.fullmatch(r"/api/upload/([\w-]+)/chunk/(\d+)", path)
        if part:
            uploads[part[1]]["parts"][int(part[2])] = body
            time.sleep(0.2 * SLOW)
            return self.give({"ok": True, "index": int(part[2])})
        part = re.fullmatch(r"/api/upload/([\w-]+)/complete", path)
        if part:
            up = uploads[part[1]]
            up["data"] = b"".join(up["parts"][i] for i in sorted(up["parts"]))
            assert len(up["data"]) == up["size"]
            return self.give({"ok": True, "upload_id": part[1]})
        if path == "/api/v1/jobs":
            mark = re.search(r"boundary=\"?([^\";]+)", self.headers["Content-Type"])[1].encode()
            fields, files = {}, []
            for piece in body.split(b"--" + mark)[1:-1]:
                head, data = piece[2:-2].split(b"\r\n\r\n", 1)
                name = re.search(rb'name="([^"]*)"', head)[1].decode()
                file = re.search(rb'filename="([^"]*)"', head)
                if file: files.append((file[1].decode(), data))
                else: fields[name] = data.decode()
            for name in json.loads(fields.get("upload_ids", "[]")): files.append((uploads[name]["name"], uploads[name]["data"]))
            kind, error, result = fields["operation"], None, b""
            try:
                if kind == "ppr_derive":
                    a, b = bytes.fromhex(fields["client_value"]), bytes.fromhex(fields["server_value"])
                    one, two = hashlib.sha256(a + b).hexdigest(), hashlib.sha256(b + a).hexdigest()
                    result = json.dumps({"key1": one[:32], "nonce1": one[32:40], "key2": two[:32], "nonce2": two[32:40]}).encode()
                elif kind == "decrypt": result = decrypt([f for name, data in files for f in unpack(name, data)])
                elif kind == "encrypt": result = encrypt(files, fields["account_id"])
                else: result = resign([f for name, data in files for f in unpack(name, data)], fields["account_id"])
            except Exception as problem: error = f"{type(problem).__name__}: {problem}"
            if kind != "ppr_derive" and fail_next["n"] > 0: fail_next["n"] -= 1; error = "mount error"
            with lock:
                name = f"job_{len(jobs)}"
                jobs[name] = {"made": time.time(), "result": result, "error": error, "keys": kind == "ppr_derive"}
            log(name, kind, [(n, len(d)) for n, d in files], error or "")
            return self.give({"job_id": name, "job_token": "token-" + name})
        log("?", path)
        self.give({"error": "not found"}, 404)


# One of somebody else, and one another app made for a PS4 game.
stored("PPSA08330.gsbackup", "PPSA08330", backup("PPSA08330", "0123456789abcdef", [("sdimg_gow1", 3_000_000)]), "2026-12-02T23:05:00.000Z")
stored("CUSA12345.gsbackup", "CUSA12345", b"x" * 100, "2026-12-03T23:05:00.000Z")
fail_next["part"] = 1

ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Garlic).serve_forever()
