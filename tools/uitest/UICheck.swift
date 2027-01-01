import SwiftUI
import GarlicCore

/// Temporary: puts the app into each state for the simulator pictures. Never merged.
@MainActor extension Model {
    func uiCheckProblem() {
        problem=PlainProblem.explain(GarlicError.answered(400,"File too large"))
    }
    /// Three saves are decrypted, one is on its way.
    /// GarlicSaves gave up on one save.
    func uiCheckTrouble() {
        uiCheckWork()
        guard let last=workRun?.items.last else{return}
        var trace=WorkTrace();let start=Date().addingTimeInterval(-60),mb:Int64=1048576
        trace.tell(.parts(0,of:52),at:start);trace.tell(WorkStep(.uploading,done:0,total:512*mb),at:start);trace.tell(WorkStep(.uploading,done:210*mb,total:512*mb),at:start.addingTimeInterval(30));trace.tell(.parts(21,of:52),at:start.addingTimeInterval(30))
        for n in 1...5 {trace.tell(.again(part:22,tries:n,because:"GarlicSaves answered 503"),at:start.addingTimeInterval(30+Double(n)))}
        trace.tell(.stopped("GarlicSaves answered 503: Service Unavailable"),at:start.addingTimeInterval(38))
        workProgress.end();workProgress.traces=[last:trace];worker=nil;queue=[];settle()
        workRun=WorkRun(items:[last])
        problem=PlainProblem.explain(GarlicError.answered(503,"Service Unavailable"))
    }
    /// An import runs, jobs wait, and so does an upload.
    func uiCheckQueue() {
        timed=true;worker=Task{};queue=items.filter(\.isOpen).map(\.id);settle()
        uiCheckTransfer("copying")
        nextTransfers=[NextTransfer(kind:.send(SendChoice("PPSA14251")),game:"PPSA14251",title:"Upload Mafia: The Old Country")]
    }
    func uiCheckWork(coming:Bool=false,upload:Bool=false) {
        let ids=items.filter{$0.operation == .decrypt && gameID(of:$0.id)=="PPSA21705" && $0.source != nil && ($0.finished.map{$0.timeIntervalSinceNow > -1000} ?? true)}.sorted{$0.isDone && !$1.isDone}.map(\.id)
        // Nothing really runs, and the system is not asked for anything.
        timed=true;worker=Task{};queue=items.filter{ids.contains($0.id) && !$0.isDone}.map(\.id);if upload {errands=[Errand(operation:.decrypt,saves:[],upload:true,jobs:Set(ids))]};settle()
        workRun=WorkRun(items:ids)
        for words in ["Queue: Starting with up to 3 jobs.","Accepted one decrypt job for 3 saves.","Sending to GarlicSaves","Verified and separated 3 results from one decrypt job."] {workLines.append(LogLine(date:Date(),topic:"Decrypt",words:words))}
        workProgress.begin(.decrypt);workProgress.count(finished:ids.count-1,total:ids.count,subject:"Kingdom Come: Deliverance II")
        if coming,let last=ids.last {
            var trace=WorkTrace();let start=Date().addingTimeInterval(-168),mb:Int64=1048576
            workRun=WorkRun(items:[last]);workProgress.begin(.decrypt);workProgress.count(finished:0,total:1,subject:"Kingdom Come: Deliverance II")
            trace.tell(.parts(0,of:52),at:start);trace.tell(WorkStep(.uploading,done:0,total:512*mb),at:start);trace.tell(.again(part:9,tries:1,because:"GarlicSaves answered 503"),at:start.addingTimeInterval(9));trace.tell(WorkStep(.uploading,done:512*mb,total:512*mb),at:start.addingTimeInterval(70))
            trace.tell(.place(3,of:9),at:start.addingTimeInterval(71));trace.tell(WorkStep(.waiting),at:start.addingTimeInterval(71));trace.tell(WorkStep(.processing),at:start.addingTimeInterval(83));trace.tell(WorkStep(.downloading),at:start.addingTimeInterval(124))
            workProgress.traces=[last:trace]
            Task {for step in 0..<400 {workProgress.update(last,WorkStep(.downloading,done:(140+Int64(step)*3)*mb,total:512*mb),.decrypt);try? await Task.sleep(nanoseconds:500_000_000)}}
            return
        }
        if let last=ids.last {
            workProgress.update(last,WorkStep(.uploading,done:100*1048576,total:507*1048576),.decrypt)
            Task {for step in 0..<400 {workProgress.update(last,WorkStep(.uploading,done:(112+Int64(step)*2)*1048576,total:507*1048576),.decrypt);try? await Task.sleep(nanoseconds:500_000_000)}}
        }
    }
    private func lines(_ words:[String]) {
        transferLines=words.enumerated().map{LogLine(date:Date().addingTimeInterval(Double($0-words.count)*6),topic:"PS5",words:$1,problem:$1.hasPrefix("[App] Your PS5 did") ? true : nil)}
        transferStep=words.last{!$0.hasPrefix("[")} ?? ""
    }
    func uiCheckGames() {
        let games:[(String,Int64,Int)]=[("PPSA21705",2019,0),("PPSA08664",2076,0),("PPSA14251",13,0),("PPSA02225",28,0),("PPSA01284",40,0),("PPSA01325",120,0),("PPSA01628",77,1),("PPSA01411",9,1),
            ("PPSA03284",55,0),("PPSA04609",12,0),("PPSA07950",31,0),("PPSA10664",400,0),("PPSA01341",18,0),("PPSA05664",5200,0)]
        let users=[("1a2b3c4d","Player One"),("2b3c4d5e","Guest")]
        consoleUsers=[PS5User(id:"0x"+users[0].0,name:users[0].1,uuid:nil,account:"81985529216486895")!,PS5User(id:"0x"+users[1].0,name:users[1].1,uuid:nil,account:nil)!]
        downloadEntries=games.enumerated().map {(index:Int,game:(String,Int64,Int))->PS5Game in
            PS5Game(id:UInt32(index+1),game:game.0,user:consoleUsers[game.2],size:game.1*1048576,folder:"")
        }
    }
    func uiCheckTransfer(_ screen:String) {
        let mb:Int64=1048576
        switch screen {
        case "connecting","power":
            transferring=true;transferKind = .get;getPhase = .connecting
            lines(["[GarlicSaves] Checking the queue of GarlicSaves","[GarlicSaves] GarlicSaves has 4 jobs waiting","Connecting to your PS5","[PS5] Asking for session keys","[PS5] GarlicSaves works on the session keys","Waiting for your PS5 to accept"])
            getStep=1;getWantsPower=screen=="power"
        case "pick","pickcovers","pickmore":
            transferring=true;transferKind = .get;uiCheckGames();getPhase = .choosing
            if screen=="pickmore" {getGames=[GetGame(id:3,titleID:"PPSA14251",size:13*mb,state:.done)]}
        case "copying","bar":
            transferring=true;transferKind = .get;uiCheckGames();getPhase = .copying
            getGames=[GetGame(id:3,titleID:"PPSA14251",size:13*mb,state:.done),GetGame(id:1,titleID:"PPSA21705",size:2019*mb,state:.copying),GetGame(id:2,titleID:"PPSA08664",size:2076*mb)]
            gotBefore=13*mb
            lines(["Connecting to your PS5","[PS5] Asking for session keys","Waiting for your PS5 to accept","Your PS5 accepted. Opening its saves","Reading the list of saves","[PS5] List of saves: 18432 bytes.","[PS5] Your PS5 has saves of 14 games.","[PS5] Importing PPSA14251, 13.6 MB.","[PS5] Importing PPSA21705, 2.12 GB."])
            transferCounter.begin(4108*mb)
            Task {for step in 0..<400 {transferCounter.moved(812*mb+Int64(step)*4*mb);try? await Task.sleep(nanoseconds:500_000_000)}}
        case "closing":transferring=true;transferKind = .get;finishGetting=true;getPhase = .closing
        case "arrived":
            getPhase = .arrived
            sessionDownloads=Set(downloads.filter{["PPSA08664","PPSA14251","PPSA21705"].contains($0.game)}.map(\.id))
        case "getproblem":
            lines(["Connecting to your PS5","[PS5] No answer on port 1004","[App] Your PS5 did not respond."])
            transferProblem=PlainProblem.transfer(LinkError.unreachable("the PS5 did not respond"))
        case "steps","waitbar":
            transferring=true;transferKind = .send;sendPhase = .ready
            sendSubject=SendSubject(games:[.init(id:1,titleID:"PPSA21705",sizes:[507,498,501,512,1].map{UInt64($0*mb)})],user:"Player One")
            lines(["Checking your saves","[GarlicSaves] Checking the queue of GarlicSaves","[GarlicSaves] GarlicSaves has 4 jobs waiting","[App] Prepared 5 files of 1 game, 2117074944 bytes.","[PS5] Ready. The PS5 can come over IPv4.","Waiting for your PS5"])
            transferCounter.begin(2019*mb)
        case "sending":
            uiCheckTransfer("steps");sendSubject?.order=[1];sendConnected=true;sendPhase = .sending
            Task {for step in 0..<400 {transferCounter.moved(1100*mb+Int64(step)*6*mb);try? await Task.sleep(nanoseconds:500_000_000)}}
        case "stepsmany":
            uiCheckTransfer("steps")
            sendSubject=SendSubject(games:[.init(id:1,titleID:"PPSA21705",sizes:[507,498,501,512,1].map{UInt64($0*mb)}),.init(id:2,titleID:"PPSA14251",sizes:[UInt64(12*mb),UInt64(mb)])],user:"Player One")
        case "sendingmany":
            uiCheckTransfer("stepsmany");sendSubject?.order=[2,1];sendConnected=true;sendPhase = .sending
            Task {for step in 0..<400 {transferCounter.moved(700*mb+Int64(step)*6*mb);try? await Task.sleep(nanoseconds:500_000_000)}}
        case "sent":sendSubject=SendSubject(games:[.init(id:1,titleID:"PPSA21705",sizes:[1])],user:"Player One",order:[1]);sendPhase = .sent
        default:break
        }
    }
}
