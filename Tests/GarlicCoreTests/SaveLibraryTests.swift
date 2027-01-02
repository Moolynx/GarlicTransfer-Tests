import XCTest
@testable import GarlicCore

final class SaveInfoTests:XCTestCase {
    /// Builds a small param.sfo from text fields.
    private func sfo(_ fields:[(String,String)])->Data {
        func le(_ value:Int,_ width:Int)->[UInt8] {(0..<width).map {(byte:Int)->UInt8 in UInt8((value>>(8*byte)) & 255)}}
        var keys:[UInt8]=[],values:[UInt8]=[],index:[UInt8]=[]
        for (key,text) in fields {
            let bytes=Array(text.utf8)+[0]
            for (value,width) in [(keys.count,2),(0x0204,2),(bytes.count,4),(bytes.count+4,4),(values.count,4)] {index+=le(value,width)}
            keys+=Array(key.utf8)+[0];values+=bytes+[0,0,0,0]
        }
        while keys.count%4 != 0 {keys.append(0)}
        let start=20+index.count
        var header:[UInt8]=[0,80,83,70]
        for value in [0x101,start,start+keys.count,fields.count] {header+=le(value,4)}
        return Data(header+index+keys+values)
    }
    func testReadsTextFields() {
        let fields=SaveInfo.fields(sfo([("DETAIL","Trosky castle"),("MAINTITLE","Kingdom Come"),("SUBTITLE","Before Trosky")]))
        XCTAssertEqual(fields["DETAIL"],"Trosky castle")
        XCTAssertEqual(fields["SUBTITLE"],"Before Trosky")
        XCTAssertEqual(SaveInfo.name(fields),"Before Trosky")
    }
    func testFallsBackAndSkipsTheGameName() {
        XCTAssertEqual(SaveInfo.name(["MAINTITLE":"Game","SUBTITLE":"Game","DETAIL":"Chapter 9"]),"Chapter 9")
        XCTAssertEqual(SaveInfo.name(["SUBTITLE":"  ","DETAIL":"Line one\nLine two"]),"Line one Line two")
        XCTAssertNil(SaveInfo.name(["MAINTITLE":"Game"]))
        XCTAssertNil(SaveInfo.name([:]))
    }
    func testDamagedFilesGiveNothing() {
        let good=sfo([("SUBTITLE","Name")])
        XCTAssertTrue(SaveInfo.fields(Data()).isEmpty)
        XCTAssertTrue(SaveInfo.fields(Data(repeating:255,count:200)).isEmpty)
        // Cutting the file anywhere must never crash.
        for length in 0..<good.count {_=SaveInfo.fields(good.prefix(length))}
        var huge=good;huge[16]=255;huge[17]=255
        XCTAssertTrue(SaveInfo.fields(huge).isEmpty)
    }
}

final class SaveChangesTests:XCTestCase {
    func testFindsEditedAddedAndRemovedFiles()throws {
        let fm=FileManager.default,root=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? fm.removeItem(at:root)}
        let zip=root.appendingPathComponent("save.zip"),folder=root.appendingPathComponent("save",isDirectory:true)
        let files=[("chives.json","{}"),("sce_sys/param.sfo","info"),("data/slot.bin","original"),("data/gone.bin","x")]
        try MadeUp.zip(files.map{($0.0,Data($0.1.utf8))},at:zip)
        try ZipArchive(zip).unpack(to:folder)
        XCTAssertEqual(try SaveChanges.compare(archive:zip,folder:folder,extracted:nil),[])
        XCTAssertEqual(try SaveChanges.compare(archive:zip,folder:folder,extracted:Date().addingTimeInterval(60)),[])
        // Same length, different contents.
        try Data("0riginal".utf8).write(to:folder.appendingPathComponent("data/slot.bin"))
        try Data("new".utf8).write(to:folder.appendingPathComponent("data/mod.bin"))
        try Data("junk".utf8).write(to:folder.appendingPathComponent(".DS_Store"))
        try fm.removeItem(at:folder.appendingPathComponent("data/gone.bin"))
        let changes=try SaveChanges.compare(archive:zip,folder:folder,extracted:Date().addingTimeInterval(-60))
        XCTAssertEqual(changes,[
            SaveChange(path:"data/gone.bin",kind:.removed,before:1,after:0),
            SaveChange(path:"data/mod.bin",kind:.added,before:0,after:3),
            SaveChange(path:"data/slot.bin",kind:.changed,before:8,after:8)])

        // Encrypted like this. Only touching a file afterwards is no edit, changing it is.
        let now=Date(),later=now.addingTimeInterval(60),packed=SaveChanges.Packed(sum:try SaveChanges.sum(changes,in:folder),date:now)
        XCTAssertEqual(SaveChanges.edited(changes,in:folder,newest:later,packed:packed),now)
        XCTAssertEqual(SaveChanges.edited(changes,in:folder,newest:now.addingTimeInterval(-60),packed:packed),now.addingTimeInterval(-60))
        XCTAssertEqual(SaveChanges.edited(changes,in:folder,newest:later,packed:nil),later)
        try Data("1riginal".utf8).write(to:folder.appendingPathComponent("data/slot.bin"))
        XCTAssertEqual(SaveChanges.edited(changes,in:folder,newest:later,packed:packed),later)
    }
}

final class SaveLibraryRulesTests:XCTestCase {
    private func day(_ value:Double)->Date {Date(timeIntervalSince1970:value*86400)}
    func testNextStepFollowsTheNewestFact() {
        XCTAssertEqual(SaveNextStep.next(decrypted:nil,edited:nil,encrypted:nil,uploaded:nil),.decrypt)
        XCTAssertEqual(SaveNextStep.next(decrypted:day(1),edited:nil,encrypted:nil,uploaded:nil),.edit)
        XCTAssertEqual(SaveNextStep.next(decrypted:day(1),edited:day(2),encrypted:nil,uploaded:nil),.encrypt)
        XCTAssertEqual(SaveNextStep.next(decrypted:day(1),edited:day(2),encrypted:day(3),uploaded:nil),.upload)
        XCTAssertEqual(SaveNextStep.next(decrypted:day(1),edited:day(2),encrypted:day(3),uploaded:day(4)),.done)
        // Edited again after encrypting: the encrypted copy is out of date.
        XCTAssertEqual(SaveNextStep.next(decrypted:day(1),edited:day(5),encrypted:day(3),uploaded:day(4)),.encrypt)
    }
    func testCleanUpKeepsTheNewestCopyOfEverySave() {
        let old=UUID(),edited=UUID(),newest=UUID(),onlyCopy=UUID()
        let copies=[SaveCleanup.Copy(id:old,slot:"slot0",date:day(1)),
                    SaveCleanup.Copy(id:newest,slot:"slot0",date:day(9)),
                    SaveCleanup.Copy(id:edited,slot:"slot0",date:day(5)),
                    SaveCleanup.Copy(id:onlyCopy,slot:"slot1",date:day(0))]
        XCTAssertEqual(SaveCleanup.removable(copies,keep:1,protected:[edited]),[old])
        XCTAssertEqual(SaveCleanup.removable(copies,keep:1,protected:[]),[old,edited])
        XCTAssertEqual(SaveCleanup.removable(copies,keep:2,protected:[]),[old])
        // Never removes the last copy, even when asked to keep none.
        XCTAssertEqual(SaveCleanup.removable(copies,keep:0,protected:[]),[old,edited])
        XCTAssertEqual(SaveCleanup.removable([],keep:1,protected:[]),[])
    }
    func testOnlyInterruptionsResumeByThemselves() {
        XCTAssertEqual(AutoResume.reason(for:CancellationError(),expired:true),.backgroundEnded)
        XCTAssertNil(AutoResume.reason(for:CancellationError(),expired:false))
        XCTAssertEqual(AutoResume.reason(for:URLError(.networkConnectionLost),expired:false),.connectionLost)
        XCTAssertNil(AutoResume.reason(for:URLError(.badServerResponse),expired:false))
        XCTAssertEqual(AutoResume.reason(for:GarlicError.notSent("The network connection was lost."),expired:false),.connectionLost)
        XCTAssertNil(AutoResume.reason(for:GarlicError.turnedAway(400,"File too large"),expired:false))
        XCTAssertNil(AutoResume.reason(for:GarlicError.unclear("status 502"),expired:false))
        XCTAssertTrue(AutoResume.allowed(attempts:0,waiting:1,unconfirmed:0))
        XCTAssertFalse(AutoResume.allowed(attempts:AutoResume.limit,waiting:1,unconfirmed:0))
        XCTAssertFalse(AutoResume.allowed(attempts:0,waiting:1,unconfirmed:1))
        XCTAssertFalse(AutoResume.allowed(attempts:0,waiting:0,unconfirmed:0))
    }
}

final class PlainProblemTests:XCTestCase {
    func testTooLargeNamesTheLimit() {
        let problem=PlainProblem.explain(GarlicError.turnedAway(400,"File too large: sdimg_playline0 is 507MB, max is 64MB"))
        XCTAssertEqual(problem.title,"This save is too large for GarlicSaves at the moment")
        XCTAssertTrue(problem.advice.contains("64 MB"))
        XCTAssertTrue(problem.canRetry)
        XCTAssertTrue(problem.technical.contains("507MB"))
    }
    func testCommonFailures() {
        XCTAssertFalse(PlainProblem.explain(GarlicError.answered(401,"no")).canRetry)
        XCTAssertTrue(PlainProblem.explain(GarlicError.answered(503,"busy")).title.contains("has a problem"))
        XCTAssertEqual(PlainProblem.explain(URLError(.notConnectedToInternet)).title,"You are offline")
        XCTAssertTrue(PlainProblem.explain(URLError(.timedOut)).title.contains("reached"))
        // A save that may have arrived must not offer a blind retry.
        XCTAssertFalse(PlainProblem.explain(GarlicError.unclear("the connection broke")).canRetry)
        let unknown=PlainProblem.explain(GarlicError.told("Odd message"))
        XCTAssertEqual(unknown.technical,"Odd message")
        XCTAssertTrue(unknown.canRetry)
    }
    func testSlotNamesReadAsWords() {
        for (slot,name) in [("sdimg_playline3","Playline 3"),("sdimg_StoryProgression","Story Progression"),("suckerpunchUser4","Suckerpunch User 4"),
                            ("sdimg_SAVEDATA00","SAVEDATA 00"),("sdimg_ff7rebirth_autosave","Ff7rebirth Autosave"),("0123456789ABCDEF","0123456789ABCDEF"),("sdimg_","sdimg_"),("sdimg_sce_bu_playline3","Playline 3"),("sce_bu_StoryProgression","Story Progression")] {
            XCTAssertEqual(SaveInfo.tidy(slot),name)
        }
    }
    func testKnowsTheCopiesThePS5Makes() {
        for slot in ["sdimg_sce_bu_SAVE0","SDIMG_SCE_BU_x","sce_bu_SAVE0"] {XCTAssertTrue(SaveInfo.isBackup(slot),slot)}
        for slot in ["sdimg_SAVE0","my_sce_bu_x","backup",""] {XCTAssertFalse(SaveInfo.isBackup(slot),slot)}
        XCTAssertEqual(SaveInfo.plain("sdimg_sce_bu_SAVE0"),SaveInfo.plain("sdimg_SAVE0"))
    }
}
