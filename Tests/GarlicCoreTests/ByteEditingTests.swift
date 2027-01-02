import XCTest
@testable import GarlicCore

final class ByteEditingTests:XCTestCase {
    private var folder=URL(fileURLWithPath:"/")
    override func setUpWithError()throws {
        folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    }
    override func tearDown() {try? FileManager.default.removeItem(at:folder)}
    private func file(_ bytes:[UInt8],_ name:String="save.dat")throws->URL {
        let url=folder.appendingPathComponent(name)
        try Data(bytes).write(to:url)
        return url
    }
    func testNumbersBothWays() {
        XCTAssertEqual(ByteValues.bytes("12,450",as:.int),[0xA2,0x30,0,0])
        XCTAssertEqual(ByteValues.bytes("12.450",as:.int,point:","),[0xA2,0x30,0,0])
        XCTAssertEqual(ByteValues.bytes("12 450",as:.int,big:true),[0,0,0x30,0xA2])
        XCTAssertEqual(ByteValues.text([0xA2,0x30,0,0,0,0,0,0],as:.long),"12450")
        XCTAssertEqual(ByteValues.text([0xFF,0xFF],as:.word),"65535")
        XCTAssertEqual(ByteValues.text([0xFF,0xFF],as:.word,signed:true),"-1")
        XCTAssertEqual(ByteValues.bytes("-1",as:.byte,signed:true),[0xFF])
        XCTAssertNil(ByteValues.bytes("-1",as:.byte))
        XCTAssertNil(ByteValues.bytes("256",as:.byte))
        XCTAssertNil(ByteValues.bytes("128",as:.byte,signed:true))
        XCTAssertEqual(ByteValues.bytes("-128",as:.byte,signed:true),[0x80])
        XCTAssertEqual(ByteValues.bytes("18446744073709551615",as:.long),Array(repeating:0xFF,count:8))
        XCTAssertNil(ByteValues.text([1,2,3],as:.int))
        XCTAssertNil(ByteValues.bytes("gold",as:.int))
        for value in ["12450","0.5","-3.25","1.1"] {
            XCTAssertEqual(ByteValues.text(ByteValues.bytes(value,as:.float) ?? [],as:.float),value)
            XCTAssertEqual(ByteValues.text(ByteValues.bytes(value,as:.double) ?? [],as:.double),value)
        }
        XCTAssertEqual(ByteValues.bytes("1,5",as:.float,point:","),ByteValues.bytes("1.5",as:.float))
        XCTAssertEqual(ByteValues.hex("0xA2 30 00"),[0xA2,0x30,0])
        XCTAssertNil(ByteValues.hex("A2 3"))
        XCTAssertEqual(ByteValues.address("0x1CDBC"),0x1CDBC)
    }
    func testChangesStayInMemoryUntilSaved()throws {
        let url=try file(Array(repeating:7,count:200_000))
        let bytes=try EditableBytes(url:url)
        XCTAssertTrue(bytes.write([1,2,3,4],at:65_534))
        XCTAssertFalse(bytes.write([1,2,3,4],at:65_534))
        XCTAssertFalse(bytes.write([1,2],at:199_999))
        XCTAssertEqual(bytes.read(65_533,6),[7,1,2,3,4,7])
        XCTAssertTrue(bytes.unsaved)
        XCTAssertEqual(try Data(contentsOf:url)[65_534],7)
        bytes.undo()
        XCTAssertFalse(bytes.unsaved);XCTAssertTrue(bytes.canRedo)
        bytes.redo()
        try bytes.save()
        XCTAssertFalse(bytes.unsaved)
        XCTAssertEqual([UInt8](try Data(contentsOf:url)[65_533..<65_539]),[7,1,2,3,4,7])
        XCTAssertEqual(try Data(contentsOf:url).count,200_000)
        // A saved change can still be taken back.
        bytes.undo()
        XCTAssertTrue(bytes.unsaved)
        try bytes.save()
        XCTAssertEqual(try Data(contentsOf:url),Data(repeating:7,count:200_000))
        XCTAssertEqual(bytes.read(199_998,20).count,2)
    }
    func testAFileChangedElsewhereIsNotOverwritten()throws {
        let url=try file([1,2,3,4])
        let bytes=try EditableBytes(url:url)
        bytes.write([9],at:0)
        try Data([5,5,5,5,5]).write(to:url)
        XCTAssertThrowsError(try bytes.save())
        XCTAssertEqual(try Data(contentsOf:url),Data([5,5,5,5,5]))
    }
    func testFindsNumbersInEverySize()throws {
        var data=[UInt8](repeating:0,count:9*1024*1024)
        func put(_ bytes:[UInt8]?,_ offset:Int) {for (index,byte) in (bytes ?? []).enumerated() {data[offset+index]=byte}}
        put(ByteValues.bytes("12450",as:.int),0x1CDBC)
        // Across the edge of two blocks.
        put(ByteValues.bytes("12450",as:.int),4*1024*1024-2)
        put(ByteValues.bytes("12450",as:.float),0x622C4)
        put(ByteValues.bytes("12450",as:.double),0x72000)
        put([0xA2,0x30,0x11,0x22],0x500)
        let url=try file(data)
        let found=try ByteSearch.find(ByteSearch.number("12,450"),in:url)
        XCTAssertEqual(found.hits.map(\.offset),[0x1CDBC,0x622C4,0x72000,4*1024*1024-2,0x500])
        XCTAssertEqual(found.hits.map(\.kind),[.value(.int),.value(.float),.value(.double),.value(.int),.value(.word)])
        XCTAssertFalse(found.more)
        // A change that is not saved yet is found too.
        let edited=try ByteSearch.find(ByteSearch.number("99999"),in:url,overlay:[10:0x9F,11:0x86,12:1,13:0])
        XCTAssertEqual(edited.hits.map(\.offset),[10])
    }
    func testFindsTextAndHex()throws {
        var data:[UInt8]=[0];data+=Array("Henry".utf8);data.append(0)
        for unit in "Henry".utf16 {data.append(UInt8(unit));data.append(0)}
        data+=[0xDE,0xAD]
        let url=try file(data)
        XCTAssertEqual(try ByteSearch.find(ByteSearch.words("Henry"),in:url).hits.map(\.offset),[1,7])
        XCTAssertEqual(try ByteSearch.find(ByteSearch.bytes("DE AD"),in:url).hits.map(\.offset),[17])
        XCTAssertTrue(try ByteSearch.find(ByteSearch.bytes("D"),in:url).hits.isEmpty)
        XCTAssertTrue(ByteSearch.number("Henry").isEmpty)
    }
    func testNarrowsToThePlaceThatFollowedTheGame()throws {
        func save(_ first:String,_ second:String,_ name:String)throws->URL {
            var data:[UInt8]=[9]
            data+=ByteValues.bytes(first,as:.int) ?? [];data+=ByteValues.bytes(second,as:.float) ?? []
            return try file(data,name)
        }
        let old=try save("12450","12450","old"),new=try save("11900","12450","new")
        let hits=try ByteSearch.find(ByteSearch.number("12450"),in:old).hits
        XCTAssertEqual(hits.count,2)
        XCTAssertEqual(try ByteSearch.narrow(hits,to:"11,900",in:new).map(\.offset),[1])
    }
    func testManyMatchesStopAtTheLimit()throws {
        let url=try file((0..<250_000).flatMap{_ in [UInt8(1),0,0,0]})
        let found=try ByteSearch.find(ByteSearch.number("1"),in:url)
        XCTAssertEqual(found.hits.count,ByteSearch.limit);XCTAssertTrue(found.more)
    }
}
final class SaveFilesTests:XCTestCase {
    func testListReplaceAndRestore()throws {
        let fm=FileManager.default,root=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer{try? fm.removeItem(at:root)}
        let folder=root.appendingPathComponent("save",isDirectory:true),staging=root.appendingPathComponent("staging",isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let entries=[("play.whs",Data("before".utf8)),("sce_sys/param.sfo",Data("system".utf8)),("chives.json",Data("{}".utf8))]
        let archive=root.appendingPathComponent("save.zip")
        try MadeUp.zip(entries,at:archive)
        try fm.removeItem(at:folder);try ZipArchive(archive).unpack(to:folder)
        let extracted=Date()
        var files=try SaveFiles.list(folder,changes:try SaveChanges.compare(archive:archive,folder:folder,extracted:nil))
        XCTAssertEqual(files.map(\.name),["chives.json","play.whs","param.sfo"])
        XCTAssertEqual(files.map(\.system),[true,false,true])
        let other=root.appendingPathComponent("mine.bin");try Data("after!".utf8).write(to:other)
        try SaveFiles.replace("play.whs",in:folder,with:other,staging:staging)
        XCTAssertEqual(try String(contentsOf:folder.appendingPathComponent("play.whs"),encoding:.utf8),"after!")
        let changes=try SaveChanges.compare(archive:archive,folder:folder,extracted:extracted)
        XCTAssertEqual(changes.map(\.path),["play.whs"])
        files=try SaveFiles.list(folder,changes:changes)
        XCTAssertEqual(files.first{$0.path=="play.whs"}?.state,.changed)
        try SaveFiles.restore("play.whs",in:folder,from:archive,staging:staging)
        XCTAssertEqual(try String(contentsOf:folder.appendingPathComponent("play.whs"),encoding:.utf8),"before")
        XCTAssertTrue(try SaveChanges.compare(archive:archive,folder:folder,extracted:nil).isEmpty)
        // A file that was never part of the save goes away again.
        try Data([1]).write(to:folder.appendingPathComponent("extra.bin"))
        try SaveFiles.restore("extra.bin",in:folder,from:archive,staging:staging)
        XCTAssertFalse(fm.fileExists(atPath:folder.appendingPathComponent("extra.bin").path))
        // A deleted file comes back.
        try fm.removeItem(at:folder.appendingPathComponent("play.whs"))
        try SaveFiles.restore("play.whs",in:folder,from:archive,staging:staging)
        XCTAssertTrue(fm.fileExists(atPath:folder.appendingPathComponent("play.whs").path))
        for path in ["../save.zip","/etc/passwd","a//b",""] {XCTAssertThrowsError(try SaveFiles.url(path,in:folder))}
    }
}
final class GameSendTests:XCTestCase {
    private func save(_ slot:String,_ state:GameSend.State,_ day:Double,original:Bool=true)->GameSend.Save {
        .init(id:UUID(),slot:slot,state:state,original:original,date:Date(timeIntervalSince1970:day*86400))
    }
    func testAllSavesOfTheVersionGo() {
        let untouched=save("a",.untouched,1),edited=save("d",.edited,1),ready=save("c",.ready,2),sent=save("B",.sent,2)
        let send=GameSend([untouched,edited,ready,sent])
        XCTAssertEqual(send.slots.map(\.id),["c","d","a","b"])
        XCTAssertEqual(send.slots.map(\.state),[.ready,.edited,.untouched,.sent])
        XCTAssertEqual(send.slots.map(\.canChoose),[true,true,false,true])
        XCTAssertEqual(send.edited.map(\.save.id),[edited.id])
        XCTAssertEqual(send.changed,3)
    }
    func testTheOriginalCanGoBackInstead() {
        let edited=save("Slot",.edited,3),other=save("z",.untouched,1)
        let send=GameSend([edited,other],back:["slot"])
        XCTAssertEqual(send.slots.map(\.id),["slot","z"],"the row stays where it is")
        XCTAssertEqual(send.slots[0].state,.untouched)
        XCTAssertTrue(send.slots[0].back)
        XCTAssertEqual(send.slots[0].save.id,edited.id)
        XCTAssertTrue(send.edited.isEmpty)
        XCTAssertEqual(send.changed,0)
        XCTAssertFalse(GameSend([other],back:["z"]).slots[0].back,"nothing to choose without changes")
    }
    func testASwappedSaveTakesThePlace() {
        let original=save("a",.untouched,5),swapped=save("A",.ready,3,original:false)
        XCTAssertEqual(GameSend([original,swapped]).slots.map(\.save.id),[swapped.id])
        XCTAssertEqual(GameSend([original,swapped],back:["a"]).slots.map(\.save.id),[original.id])
        // An extra slot has nothing to go back to.
        let extra=GameSend([save("new",.ready,3,original:false)],back:["new"])
        XCTAssertFalse(extra.slots[0].canChoose)
        XCTAssertEqual(extra.slots[0].state,.ready)
    }
    func testChangesNotSentYetWinOverSentOnes() {
        let sent=save("a",.sent,9),waiting=save("a",.edited,2,original:false)
        XCTAssertEqual(GameSend([sent,waiting]).slots.map(\.save.id),[waiting.id])
        XCTAssertTrue(GameSend([save("a",.untouched,1,original:false)]).slots.isEmpty)
    }
}
final class RememberedPriorityTests:XCTestCase {
    func testPriorityIsRemembered()throws {
        func answer(_ json:String)throws->GarlicAccount {try JSONDecoder().decode(GarlicAccount.self,from:Data(json.utf8))}
        let now=Date(timeIntervalSince1970:1_798_000_000),later=now.addingTimeInterval(86400*400)
        let until=ISO8601DateFormatter().string(from:now.addingTimeInterval(86400))
        let dated=RememberedPriority(try answer(#"{"username":"a","supporter":true,"supporter_until":"\#(until)"}"#),account:"k",now:now)
        XCTAssertEqual(dated?.active(for:"k",at:now),true);XCTAssertEqual(dated?.active(for:"k",at:later),false);XCTAssertEqual(dated?.active(for:"other",at:now),false)
        let renewing=RememberedPriority(try answer(#"{"username":"a","supporter":true,"supporter_until":"\#(until)","auto_renew":true}"#),account:"k",now:now)
        XCTAssertEqual(renewing?.active(for:"k",at:later),true)
        XCTAssertEqual(RememberedPriority(try answer(#"{"username":"a","supporter":true}"#),account:"k",now:now)?.active(for:"k",at:later),true)
        XCTAssertNil(RememberedPriority(try answer(#"{"username":"a","supporter":false}"#),account:"k",now:now))
    }
    func testRegionListFromTheOnlineList()throws {
        let json=#"[{"titleId":"PPSA21705_00","conceptId":10006210,"region":"UP","name":"Kingdom Come: Deliverance II","contentId":"UP4141-PPSA21705_00-GAME"},{"titleId":"PPSA21881_00","conceptId":10006210,"region":"JP","name":"Kingdom Come: Deliverance II","contentId":"JP1-PPSA21881_00-GAME"},{"titleId":"PPSA00001_00","conceptId":10006210,"region":"UP","name":"Kingdom Come Soundtrack","contentId":"UP1-PPSA00001_00-OST"},{"titleId":"PPSA00002_00","conceptId":"odd","region":"UP","name":"Odd","contentId":"x"},{"titleId":"PPSA00003_00","conceptId":5,"region":"UP","name":"Alone","contentId":"x-GAME"}]"#
        let table=try RegionList.table(from:Data(json.utf8),fewest:1)
        XCTAssertEqual(table,"PPSA21705\t10006210\tUS\tKingdom Come: Deliverance II\nPPSA21881\t10006210\tJP\tKingdom Come: Deliverance II\n")
        XCTAssertEqual(RegionNames(table:table).alternatives(for:"PPSA21705").map(\.id),["PPSA21881"])
        XCTAssertThrowsError(try RegionList.table(from:Data(json.utf8)))
    }
}
