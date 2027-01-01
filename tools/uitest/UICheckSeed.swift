import UIKit
import GarlicCore

/// Temporary: made-up saves for the simulator pictures. Never merged.
@MainActor enum UICheckSeed {
    nonisolated static var active:Bool {ProcessInfo.processInfo.arguments.contains("-uiCheck")}
    nonisolated static let account="0123456789abcdef"
    nonisolated static let console=NearbyPS5(host:"001122334455",address:"192.168.1.20",name:"PS5-123",firmware:"11.00")
    nonisolated static var screen:String {
        let words=ProcessInfo.processInfo.arguments
        guard let at=words.firstIndex(of:"-uiScreen"),at+1<words.count else{return ""}
        return words[at+1]
    }
    /// A parameter file with every field a shared save needs.
    static func fullSFO(_ slot:String,_ about:String,_ sharedGame:String="PPSA21705")->Data {
        func le(_ value:Int,_ width:Int)->[UInt8] {(0..<width).map {(byte:Int)->UInt8 in UInt8((value>>(8*byte)) & 255)}}
        func words(_ value:String)->[UInt8] {Array(value.utf8)+[0]}
        var fields:[(String,Int,[UInt8],Int)]=[]
        fields.append(("ACCOUNT_ID",0x0004,[UInt8](repeating:7,count:8),8))
        fields.append(("MAINTITLE",0x0204,words("Kingdom Come: Deliverance II"),128))
        fields.append(("SAVEDATA_BLOCKS",0x0004,le(2048,8),8))
        fields.append(("SAVEDATA_DIRECTORY",0x0204,words(slot),64))
        fields.append(("SUBTITLE",0x0204,words(about),128))
        fields.append(("TITLE_ID",0x0204,words(sharedGame),12))
        var keys:[UInt8]=[],data:[UInt8]=[],index:[UInt8]=[]
        for (key,kind,value,room) in fields {
            index+=le(keys.count,2);index+=le(kind,2)
            for number in [value.count,room,data.count] {index+=le(number,4)}
            keys+=Array(key.utf8);keys.append(0)
            data+=value;data+=[UInt8](repeating:0,count:max(0,room-value.count))
        }
        while keys.count%4 != 0 {keys.append(0)}
        let start=20+index.count
        var out:[UInt8]=[0,80,83,70]
        for value in [0x101,start,start+keys.count,fields.count] {out+=le(value,4)}
        out+=index;out+=keys;out+=data
        return Data(out)
    }
    /// The chain asks the made-up GarlicSaves instead.
    nonisolated static var pretends:Bool {active && !Chain.on}
    static func shared(_ game:String)->[CommunitySave] {
        func save(_ id:Int,_ title:String,_ about:String,_ score:Int)->CommunitySave {CommunitySave(id:id,titleID:game,title:title,about:about,score:score)}
        switch game {
        case "PPSA21705":return [save(1,"100% complete, all quests","Finished save with every side quest, all maps and codex pages. Henry level 30, before the point of no return.",41),
                                 save(2,"Start of Kuttenberg","Just arrived, 12,000 groschen and good armour.",12),save(3,"Hardcore, Trosky done","",3)]
        case "PPSA21704":return [save(4,"Kuttenberg, all shops open","",9),save(5,"Henry level 30","",-2)]
        case "PPSA21564":return [save(6,"All bots rescued","",5)]
        case "PPSA08330":return [save(7,"Story complete, everything maxed","",1)]
        default:return []
        }
    }
    static let sizes:[Int:Int64]=[1:1_503_238_553,2:440_401_920,3:536_870_912,4:618_659_840,5:209_715_200,6:3_145_728,7:92_274_688]
    /// A download that takes long enough to be stopped.
    static func slowly(_ tell:@MainActor (Int64)->Void)async throws {
        guard ProcessInfo.processInfo.arguments.contains("-slowShare") else{return}
        for step in 1...100 {await tell(Int64(step)*15_032_385);try await Task.sleep(nanoseconds:400_000_000)}
    }
    static func sharedZIP(_ file:URL,_ sharedGame:String)throws {
        let fm=FileManager.default
        var files:[(name:String,url:URL)]=[]
        for (slot,about,size) in [("playline0","Playline 1, day 48",6_000_000),("playline4","Playline 5, before the siege",5_000_000),("settings","Game settings",20_000)] {
            let folder=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
            try fm.createDirectory(at:folder,withIntermediateDirectories:true)
            let notes=Data("{\"schema_version\":1,\"platform\":\"PS5\",\"title_id\":\"\(sharedGame)\",\"encrypted_name\":\"sdimg_\(slot)\",\"original_image_size_bytes\":12000000}".utf8)
            for (name,data) in [("chives.json",notes),("sce_sys/param.sfo",fullSFO(slot,about,sharedGame)),("sce_sys/keystone",Data(count:96)),("game.whs",Data(count:size))] {
                let url=folder.appendingPathComponent(name.replacingOccurrences(of:"/",with:"_"))
                try data.write(to:url);files.append((name:slot+"/"+name,url:url))
            }
        }
        try ZipArchive.pack(files.map{ZipArchive.Item($0.name,$0.url)},to:file)
    }
    static func sfo(_ name:String)->Data {
        func le(_ value:Int,_ width:Int)->[UInt8] {(0..<width).map {(byte:Int)->UInt8 in UInt8((value>>(8*byte)) & 255)}}
        let text=Array(name.utf8)+[0],key=Array("SUBTITLE".utf8)+[0,0,0,0]
        var out:[UInt8]=[0,80,83,70]
        for value in [0x101,36,36+key.count,1] {out+=le(value,4)}
        out+=le(0,2);out+=le(0x0204,2)
        for value in [text.count,text.count,0] {out+=le(value,4)}
        return Data(out+key+text)
    }
    /// Something that looks like a save, with 12,450 in a few places.
    static func bytes(_ count:Int)->Data {
        var out=[UInt8](repeating:0,count:count),seed:UInt32=7
        for index in 0..<min(count,700_000) {
            seed=seed&*1103515245&+12345
            let pick=UInt8((seed>>16)&255)
            out[index]=pick<60 ? 0 : (pick<200 ? 65+pick%58 : pick)
        }
        for place in [0x1CDBC,0x38958] {for (index,byte) in [UInt8(0xA2),0x30,0,0].enumerated() {out[place+index]=byte}}
        for (index,byte) in (ByteValues.bytes("12450",as:.float) ?? []).enumerated() {out[0x622C4+index]=byte}
        return Data(out)
    }
    /// A save the made-up editor can read.
    static func quest(_ n:Int)->Data {
        let name=["Last Rites","Easy Riders","Fortuna","Laboratores","The Jaunt","Wedding Crashers"][min(5,n/62)]
        var data=Data("EXQJ{\"version\":\(n%50==0 ? 4 : 3),\"n\":\(n),\"quest\":\"\(name)\",\"played\":\(n*170),\"map\":false,\"name\":\"Mira\",\"gold\":\(n*10),\"strength\":12,\"difficulty\":1,\"weapon\":7}".utf8)
        data.append(Data(repeating:32,count:9000+n*37%900-data.count))
        return data
    }
    static func write(_ directory:URL,_ documents:URL)throws {
        let fm=FileManager.default
        if ProcessInfo.processInfo.arguments.contains("-keep") {return}
        try? fm.removeItem(at:directory)
        for name in ["Downloads","Decrypted","Encrypted"] {try? fm.removeItem(at:documents.appendingPathComponent(name))}
        try fm.createDirectory(at:directory,withIntermediateDirectories:true)
        if screen=="start" || Chain.on {return}
        let user="1a2b3c4d",kcd="PPSA21705",ff7="PPSA08664",mb=UInt64(1048576)
        var files:[PS5File]=[]
        func session(_ game:String,_ age:Double,_ saves:[(String,UInt64)])throws {
            let folder=UUID().uuidString,picked=UUID(),date=Date().addingTimeInterval(-age),root=directory.appendingPathComponent("Downloads/"+folder,isDirectory:true)
            try fm.createDirectory(at:root,withIntermediateDirectories:true)
            var batch:[PS5File]=[]
            for (name,size) in saves {
                let id=UUID()
                try Data(count:3_000_000).write(to:root.appendingPathComponent(id.uuidString))
                batch.append(PS5File(id:id,name:name,game:game,user:user,userName:"Player One",account:account,console:"001122334455",session:picked,arrived:date,folder:folder,
                                     size:name=="sdimg_playline3" ? 3_000_000 : size*mb,sum:"35bce4eae54ec8e6cc2868baa8d157914d6ae2858811b4cc0c078c94460fa26f",record:Data()))
            }
            try JSONEncoder().encode(PS5Transfers.Manifest(saves:batch,end:Data())).write(to:root.appendingPathComponent(PS5Transfers.Manifest.name))
            files+=batch
        }
        try session(kcd,600,[("sdimg_playline0",507),("sdimg_playline1",498),("sdimg_playline2",501),("sdimg_playline3",512),("sdimg_settings",1)])
        let extra:[(String,Double,[(String,UInt64)])]=[("PPSA03028",3_000_000,[("sdimg_Career",40),("sdimg_sce_bu_Career",40)]),("PPSA01325",3_100_000,[("sdimg_a",20)]),("PPSA01628",3_200_000,[("sdimg_b",20)]),("PPSA03284",3_300_000,[("sdimg_c",20)]),("PPSA07950",3_400_000,[("sdimg_d",20)]),("PPSA10664",3_500_000,[("sdimg_e",20)])]
        //,3_000_000,[("sdimg_Career",40),("sdimg_sce_bu_Career",40)])
        try session(kcd,90_000,[("sdimg_playline0",490),("sdimg_playline1",488)])
        try session(kcd,260_000,[("sdimg_playline0",489),("sdimg_playline1",486)])
        try session(ff7,172_000,[("sdimg_ff7rebirth_autosave_with_a_long_name",1040),("sdimg_ff7rebirth_manual",1036)])
        try session("PPSA14251",400_000,[("sdimg_StoryProgression",12),("sdimg_UserSettings",1)])
        try session("PPSA02225",700_000,[("sdimg_suckerpunchUser4",28)])
        try session("PPSA99999",900_000,[("sdimg_unknown_game",10)])
        for one in extra {try session(one.0,one.1,one.2)}
        var items:[WorkItem]=[]
        /// Files below a folder, as a ZIP in the place where a result belongs.
        func result(_ id:UUID,_ content:[(String,Data)],dates:[String:Date]=[:])throws->String {
            let inside=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true),place=directory.appendingPathComponent("Work/\(id.uuidString)/result",isDirectory:true)
            try fm.createDirectory(at:inside,withIntermediateDirectories:true);try fm.createDirectory(at:place,withIntermediateDirectories:true)
            // Written through the disk: the simulator reports no free memory.
            let parts=try content.enumerated().map {(index:Int,part:(String,Data))throws->ZipArchive.Item in
                let url=inside.appendingPathComponent("\(index)");try part.1.write(to:url);return ZipArchive.Item(part.0,url,date:dates[part.0])
            }
            try ZipArchive.pack(parts,to:place.appendingPathComponent("save.zip"))
            return "result/save.zip"
        }
        func add(_ file:PS5File,_ operation:GarlicCore.Operation,done:Bool,name:String="",megabytes:Int=0,age:Double=0,parent:UUID?=nil,batch:UUID?=nil)throws->UUID {
            var item=WorkItem(operation,slot:file.name,input:operation == .decrypt ? file.name : "save.zip",account:operation == .decrypt ? "" : account,source:parent ?? file.id,added:Date().addingTimeInterval(-age-60))
            if let batch {item.batch=batch}
            if done {
                item.state = .done;item.finished=Date().addingTimeInterval(-age)
                if operation == .decrypt {
                    // The first save has as many files as the ones of the real game, with their dates.
                    let many=name.hasPrefix("Trosky region, day 12") ? (13...372).filter{$0%30 != 24}.map{(String(format:"autosave%03d.whs",$0),quest($0))} : []
                    let dates=Dictionary(uniqueKeysWithValues:many.enumerated().map{($1.0,Date(timeIntervalSinceNow:-1500-Double(many.count-$0)*460))})
                    item.output=try result(item.id,many+[("chives.json",Data("{}".utf8)),("sce_sys/param.sfo",sfo(name)),("sce_sys/keystone",Data(count:96)),("playline0.whs",bytes(megabytes*1_000_000)),("slot.json",Data("{}".utf8))],dates:dates)
                    item.owner=account
                } else {
                    let place=directory.appendingPathComponent("Work/\(item.id.uuidString)/result",isDirectory:true)
                    try fm.createDirectory(at:place,withIntermediateDirectories:true);try Data(count:megabytes*1_000_000).write(to:place.appendingPathComponent(file.name))
                    item.output="result/"+file.name
                }
            } else {
                let place=directory.appendingPathComponent("Work/\(item.id.uuidString)",isDirectory:true)
                try fm.createDirectory(at:place,withIntermediateDirectories:true);try Data(count:4096).write(to:place.appendingPathComponent(item.input))
            }
            items.append(item);return item.id
        }
        let day=UUID(),older=UUID()
        // Something from the Files app, which says itself which game it is for.
        var friend=WorkItem(.decrypt,slot:"sdimg_playline4",input:"sdimg_playline4",added:Date().addingTimeInterval(-300))
        friend.output=try result(friend.id,[("sce_sys/param.sfo",fullSFO("playline4","From a friend, day 60")),("playline4.whs",Data(count:900_000))])
        friend.state = .done;friend.picked=UUID();friend.finished=friend.added;friend.owner="fedcba9876543210";friend.game=kcd
        items.append(friend)
        _=try add(files[0],.decrypt,done:true,name:"Trosky region, day 12",megabytes:8,age:400,batch:day)
        _=try add(files[1],.decrypt,done:true,name:"Wedding feast, before the duel",megabytes:7,age:400,batch:day)
        let first=try add(files[2],.decrypt,done:true,name:"Kuttenberg, main quest",megabytes:9,age:400,batch:day)
        let rebirth=try add(files[9],.decrypt,done:true,name:"Chapter 9: The Planet Stirs",megabytes:14,age:170_000,batch:older)
        _=try add(files[2],.encrypt,done:true,megabytes:9,age:200,parent:first,batch:UUID())
        _=try add(files[9],.encrypt,done:true,megabytes:14,age:160_000,parent:rebirth,batch:UUID())
        // Work on an earlier copy, so its group starts open.
        let past=try add(files[5],.decrypt,done:true,name:"Trosky region, day 9",megabytes:6,age:80_000,batch:UUID())
        if ["sendold","gameold"].contains(screen) {_=try add(files[5],.encrypt,done:true,megabytes:6,age:70_000,parent:past,batch:UUID())}
        if ["paused","work","getting","connectedwork","trouble","queue"].contains(screen) {_=try add(files[4],.decrypt,done:false,batch:day)}
        if screen=="queue" {_=try add(files[3],.decrypt,done:false,batch:day);_=try add(files[9],.encrypt,done:false,parent:rebirth)}
        if screen=="failed" {
            _=try add(files[4],.decrypt,done:false,batch:day);items[items.count-1].state = .failed;items[items.count-1].trouble="GarlicSaves could not mount this save"
            _=try add(files[3],.decrypt,done:false,batch:day)
        }
        try JSONEncoder().encode(WorkLine(items)).write(to:directory.appendingPathComponent("work.json"))
        try JSONSerialization.data(withJSONObject:["accounts":[["id":UUID().uuidString,"name":"Main account","accountID":account],["id":UUID().uuidString,"name":"Second account","accountID":"00000000000000ab"]]]).write(to:directory.appendingPathComponent("accounts.json"))
    }
    static func animate(_ work:WorkProgressStore) {
        guard ProcessInfo.processInfo.arguments.contains("-uiCheckProgress") else{return}
        let id=UUID(),total=Int64(507*1048576)
        work.begin(.decrypt)
        work.count(finished:1,total:3,subject:"Kingdom Come: Deliverance II")
        Task {
            for step in 0..<40 {
                work.update(id,WorkStep(.uploading,done:min(total,total*45/100+Int64(step)*4_000_000),total:total),.decrypt)
                try? await Task.sleep(nanoseconds:500_000_000)
            }
        }
    }
    /// Change two files the way an editor would, once the folders exist.
    static func edit(_ model:Model)async {
        let targets=model.librarySaves().filter{$0.kind == .decrypted && ["sdimg_playline0","sdimg_playline1"].contains($0.slot)}
        for save in targets {
            for _ in 0..<60 {
                if let folder=try? await model.shelves.folder(of:save.id) {
                    try? Data("{\"money\":99999}".utf8).write(to:folder.appendingPathComponent("slot.json"))
                    if save.slot=="sdimg_playline0" {try? Data(count:2048).write(to:folder.appendingPathComponent("notes.bin"))}
                    break
                }
                try? await Task.sleep(nanoseconds:300_000_000)
            }
        }
        model.refreshLibrary();model.measureStorage()
        // A busy Mac needs longer.
        for _ in 0..<60 {try? await Task.sleep(nanoseconds:500_000_000);if model.library.edited.count>=min(2,targets.count) {break}}
    }
}
final class UICheckDelegate:NSObject,UIApplicationDelegate {
    func application(_ application:UIApplication,supportedInterfaceOrientationsFor window:UIWindow?)->UIInterfaceOrientationMask {
        ProcessInfo.processInfo.arguments.contains("-uiLandscape") ? .landscapeRight : .portrait
    }
}

/// Writes down how wide the window in front is while it changes its size, so that a test can tell a glide from a jump.
@MainActor enum WindowWatch {
    static func look(_ words:String) {
        guard UICheckSeed.active else{return}
        Task {
            var seen:[String]=[];let start=Date()
            while Date().timeIntervalSince(start)<2 {
                if let window=UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene}).first?.keyWindow,let view=window.rootViewController?.presentedViewController?.view,let now=view.layer.presentation(),let all=window.layer.presentation() {
                    let wide="\(Int(now.convert(now.bounds,to:all).width))";if seen.last != wide {seen.append(wide)}
                }
                try? await Task.sleep(nanoseconds:8_000_000)
            }
            Chain.note("window in \(words): "+seen.joined(separator:", "))
        }
    }
}
