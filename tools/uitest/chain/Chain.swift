import Foundation
import SQLite3
@testable import GarlicCore

/// Temporary: a PS5 inside the app and a made-up GarlicSaves on the Mac, so that the real app can go all the way. Never merged.
enum Chain {
    static let on = ProcessInfo.processInfo.arguments.contains("-chain")
    static let server = URL(string: "http://127.0.0.1:8099")!
    static let console = NearbyPS5(host: Fake.console.hostID, address: "127.0.0.1", name: "PS5-123", firmware: "13600007")
    static let signIn = SignIn(key: "key", installation: "installation", name: "tester")
    private static let lock = NSLock()

    static func note(_ words: String) {
        let url = URL(fileURLWithPath: "/tmp/shots/notes.txt"), line = Data(("PS5 " + words + "\n").utf8)
        lock.lock(); defer { lock.unlock() }
        if let file = try? FileHandle(forWritingTo: url) { file.seekToEndOfFile(); file.write(line); try? file.close() } else { try? line.write(to: url) }
    }

    static func image(_ size: Int, _ seed: UInt8) -> Data {
        var block = Data((0..<65_536).map { UInt8(truncatingIfNeeded: ($0 &* 31 &+ Int(seed)) ^ ($0 >> 8)) }), data = Data()
        while data.count < size { data += block; block[7] = block[7] &+ 1 }
        data = data.prefix(size)
        data[0] = 2
        data.replaceSubrange(0x800..<0x808, with: Data("pfsSKKey".utf8))
        return data
    }

    static let folder = "/user/home/1a2b3c4d/savedata_prospero/PPSA12345/"
    static let saves: [(path: String, bytes: Data)] = [(folder + "sdimg_playline0", image(12_000_000, 1)), (folder + "sdimg_playline1", image(3_000_000, 2)), (folder + "sdimg_settings", image(1_000_000, 3)),
        ("/user/home/1a2b3c4d/savedata_prospero/PPSA99999/sdimg_other", image(2_500_000, 4)), ("/user/home/1a2b3c4d/savedata_prospero/PPSA99999/sdimg_sce_bu_other", image(2_500_000, 4))]

    static func list() -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), user = 0x1A2B3C4D
        var db: OpaquePointer?
        sqlite3_open(url.path, &db)
        for text in ["CREATE TABLE user_info_tbl(user_id INTEGER,user_name TEXT,online_id TEXT,uuid TEXT,login TEXT,account_id INTEGER,a,b,c,d,e,f,g,h)",
                     "INSERT INTO user_info_tbl VALUES(\(user),'Moo','moo_online','','moo@login',1311768467463790320,0,0,0,0,0,0,0,0)",
                     "CREATE TABLE dir_entry_info_tbl(id INTEGER,path TEXT,x,target_type INTEGER,y,z,w,actual_size INTEGER,transfer_size INTEGER,required_size INTEGER,v)",
                     "INSERT INTO dir_entry_info_tbl VALUES(44,'\(folder)',1,3,0,'','',16000000,1,1,0)",
                     "INSERT INTO dir_entry_info_tbl VALUES(45,'/user/home/1a2b3c4d/savedata_prospero/PPSA99999/',1,3,0,'','',5000000,1,1,0)",
                     "CREATE TABLE users_savedata_tbl(user_id,title_id,path_to_title_id,size,bu_size,a,b,c,d)", "INSERT INTO users_savedata_tbl VALUES(\(user),'PPSA20539','PPSA12345',1,1,1,1,0,1)",
                     "CREATE TABLE app_info_tbl(a)", "CREATE TABLE app_service_ac_tbl(a)", "CREATE TABLE app_service_fgc_tbl(a)", "CREATE TABLE capture_info_tbl(a)"] {
            if sqlite3_exec(db, text, nil, nil, nil) != SQLITE_OK { note("WRONG list " + String(cString: sqlite3_errmsg(db))) }
        }
        sqlite3_close(db)
        return (try? Data(contentsOf: url)) ?? Data()
    }

    // MARK: The PS5 that has saves

    private static var sender: FakeSender?
    static func getting() throws -> PS5Transfers.Place {
        lock.lock(); defer { lock.unlock() }
        if sender == nil {
            let ps5 = try FakeSender()
            ps5.list = list()
            ps5.files = saves
            sender = ps5
            Task.detached {
                while true {
                    do { try await ps5.run().value; note("a transfer from the PS5 is over, finished: \(ps5.finished)") } catch {
                        if !"\(error)".contains("nobody came") { note("sender: \(error)") }
                        try? await Task.sleep(nanoseconds: 200_000_000)
                    }
                }
            }
        }
        return PS5Transfers.Place(console: Fake.console, route: Fake.route, ports: sender!.ports)
    }

    // MARK: The PS5 that wants them back

    /// The first time, the PS5 also wants its console settings.
    private static var wantsSettings = ProcessInfo.processInfo.arguments.contains("-consoleSettings")
    static func sending() throws -> PS5Transfers.Place {
        var ports = LinkPorts()
        ports.command = try freePort(); ports.data = try freePort(); ports.search = try freePort(datagram: true)
        let ps5 = FakeReceiver(ports)
        Task.detached {
            do {
                try await ps5.stop.run {
                    var wait = LinkWait(400)
                    note("looks around: " + ((try ps5.search("SRCH")) == nil ? "nobody" : "found the iPad"))
                    _ = try ps5.search("LAUNCH4")
                    let command = try ps5.call(ports.command)
                    note("is connected")
                    try ps5.approve(command)
                    let data = try ps5.call(ports.data)
                    if wantsSettings {
                        wantsSettings = false
                        _ = try data.ask(0xB4, Data(little: UInt32(0x0202_0000)) + Data(little: UInt32(7)) + Data(little: UInt64(4)), &wait)
                        note((try? data.receive(&wait)) == nil ? "ok got no console settings" : "WRONG got console settings")
                        return
                    }
                    let ask = try data.ask(0xB2, Data(little: UInt32(1)) + Data(little: UInt32(1)), &wait)
                    let list = try PS5List(try data.answer(to: 0xB2, ask, limit: 10_000_000, &wait).body)
                    note("gets a list: " + list.games.map { "\($0.game) of \($0.user.name), \($0.size) bytes" }.joined(separator: "; "))
                    for game in list.games {
                        for (path, bytes) in try ps5.fetch(game.id, over: data).files.sorted(by: { $0.key < $1.key }) {
                            let mine = saves.first { $0.path == path }
                            note("got \(path.split(separator: "/").last ?? "") \(bytes.count) bytes, " + (mine == nil ? "NOT KNOWN" : mine!.bytes == bytes ? "untouched" : mine!.bytes.count == bytes.count ? "changed" : "OTHER SIZE"))
                        }
                    }
                    let end = try data.ask(0xB3, Data(), &wait)
                    note("said goodbye: \(try data.answer(to: 0xB3, end, limit: 0, &wait).result)")
                }
            } catch { note("receiver: \(error)") }
        }
        return PS5Transfers.Place(console: Fake.console, route: Fake.route, ports: ports)
    }
}

func XCTAssertEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, _ words: String = "") {
    do { let one = try a(), two = try b(); if one != two { Chain.note("WRONG \(one) is not \(two) \(words)".prefix(300).description) } } catch { Chain.note("WRONG \(error)") }
}
func XCTFail(_ words: String = "") { Chain.note("WRONG " + words) }
