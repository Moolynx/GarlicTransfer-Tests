import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A save that someone shared on GarlicSaves.
public struct CommunitySave:Identifiable,Hashable,Sendable {
    public let id:Int
    public let titleID:String
    public let title:String
    public let about:String
    public let score:Int
    public init(id:Int,titleID:String,title:String,about:String,score:Int) {
        self.id=id;self.titleID=titleID;self.title=title;self.about=about;self.score=score
    }
}
struct CommunityPage:Decodable {
    struct Entry:Decodable {
        let id:Int
        let title_id:String
        let title:String?
        let description:String?
        let score:Double?
        private enum Key:String,CodingKey {case id,title_id,title,description,score}
        init(from decoder:Decoder)throws {
            let values=try decoder.container(keyedBy:Key.self)
            id=try values.decode(Int.self,forKey:.id)
            title_id=try values.decode(String.self,forKey:.title_id)
            title=try values.decodeIfPresent(String.self,forKey:.title)
            description=try values.decodeIfPresent(String.self,forKey:.description)
            score=try? values.decodeIfPresent(Double.self,forKey:.score)
        }
    }
    let entries:[Entry]
    let has_next:Bool?
}
extension GarlicSaves {
    /// The files of a shared save may be 2 GB together. Its archive is never much bigger than they are.
    static let sharedArchiveLimit=SharedSaves.maxBytes+16*1024*1024

    private func sharedRequest(_ path:String,title:String,page:Int?=nil)throws->URLRequest {
        var request=request(path)
        guard let url=request.url,var parts=URLComponents(url:url,resolvingAgainstBaseURL:false) else{throw GarlicError.told("Invalid GarlicSaves address.")}
        parts.queryItems=[URLQueryItem(name:"title_id",value:title)]+(page.map{[URLQueryItem(name:"page",value:String($0))]} ?? [])
        guard let full=parts.url else{throw GarlicError.told("Invalid GarlicSaves address.")}
        request.url=full
        return request
    }
    private func sharedCheck(_ answer:Answer)throws {
        if answer.status==404 {throw GarlicError.told("GarlicSaves has no shared saves to offer, or this one was removed.")}
        try accept(answer)
    }
    /// Saves other people shared for exactly this game, best first.
    public func communitySaves(title:String,firstPageOnly:Bool=false)async throws->[CommunitySave] {
        guard GameID.isPS5(title) else{throw GarlicError.told("Choose a PS5 game first.")}
        var found:[CommunitySave]=[],seen=Set<Int>()
        for page in 1...100 {
            try Task.checkCancellation()
            let answer=try await ask(sharedRequest("api/v1/savedb",title:title,page:page),patience:20)
            try sharedCheck(answer)
            let reply=try read(CommunityPage.self,from:answer)
            for entry in reply.entries where entry.id>0 && entry.title_id==title && seen.insert(entry.id).inserted {
                found.append(CommunitySave(id:entry.id,titleID:title,title:Self.tidy(entry.title,120) ?? title,
                                           about:Self.tidy(entry.description,600) ?? "",score:Int(max(-1e9,min(1e9,entry.score ?? 0)))))
            }
            if firstPageOnly || reply.has_next != true || reply.entries.isEmpty {break}
        }
        return found.sorted {(a:CommunitySave,b:CommunitySave)->Bool in a.score==b.score ? a.id<b.id : a.score>b.score}
    }
    private static func tidy(_ text:String?,_ limit:Int)->String? {
        guard let text else{return nil}
        let words=text.components(separatedBy:.controlCharacters).joined(separator:" ").split(separator:" ").joined(separator:" ")
        return words.isEmpty ? nil : String(words.prefix(limit))
    }
    /// How big a shared save is, without getting it: only its first byte is asked for, and the
    /// connection ends with the answer. Nil when GarlicSaves does not say.
    public func communitySaveSize(_ save:CommunitySave)async throws->Int64? {
        var request=try sharedRequest("api/v1/savedb/\(save.id)/download",title:save.titleID)
        request.timeoutInterval=20
        request.setValue("bytes=0-0",forHTTPHeaderField:"Range")
        #if canImport(FoundationNetworking)
        let (_,response)=try await session.data(for:request)
        #else
        let (bytes,response)=try await session.bytes(for:request)
        bytes.task.cancel()
        #endif
        return (response as? HTTPURLResponse).flatMap{Self.wholeSize($0.statusCode,range:$0.value(forHTTPHeaderField:"Content-Range"),length:$0.value(forHTTPHeaderField:"Content-Length"))}
    }
    /// "bytes 0-0/1469432" names the whole size. A server that ignores the range sends it as the length.
    static func wholeSize(_ status:Int,range:String?,length:String?)->Int64? {
        let words=status==206 ? range?.split(separator:"/").last.map(String.init) : status==200 ? length : nil
        return words.flatMap{Int64($0.trimmingCharacters(in:.whitespaces))}.flatMap{$0>0 ? $0 : nil}
    }
    public func downloadCommunitySave(_ save:CommunitySave,to destination:URL,progress:@escaping TransferProgress={_,_ in})async throws {
        let request=try sharedRequest("api/v1/savedb/\(save.id)/download",title:save.titleID)
        let meter=Meter()
        let (file,response)=try await meter.following(progress,{$0.received},while:{try await session.download(for:request,delegate:meter)})
        defer{try? FileManager.default.removeItem(at:file)}
        guard let http=response as? HTTPURLResponse else{throw GarlicError.told("Missing HTTP response")}
        let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        if !(200..<300).contains(http.statusCode) {
            try sharedCheck(Answer(status:http.statusCode,body:Disk.start(of:file,65536),http:http))
        }
        guard size<=Self.sharedArchiveLimit,ZipArchive.isZip(file) else {
            throw GarlicError.told("GarlicSaves did not return a usable save.")
        }
        try Task.checkCancellation()
        let fm=FileManager.default
        if fm.fileExists(atPath:destination.path) {try fm.removeItem(at:destination)}
        try fm.moveItem(at:file,to:destination)
    }
}

/// One part of a shared save. Each becomes its own save on the PS5.
public struct SharedSlot:Identifiable,Hashable,Sendable {
    /// Compares slots without the PS5's prefix or capital letters.
    public let id:String
    /// The file name the PS5 uses.
    public let fileName:String
    public let folder:URL
    /// What the game says about the save, if anything.
    public let about:String?
    public let bytes:Int64
    public var name:String {SharedSaves.readable(fileName)}
    /// Someone else's settings are rarely wanted.
    public var holdsSettings:Bool {SharedSaves.holdsSettings(id)}
}
/// What of a shared save is taken. It goes whole: a save often needs all of its parts.
/// Only settings are left out when there are own ones.
public struct SharedPlan:Equatable,Sendable {
    public let parts:Set<String>
    /// The user has settings of their own, and keeps them.
    public let keepsSettings:Bool
    /// - Parameter mine: the slots of the user's own saves of the game, by SharedSaves.key.
    public init(_ shared:[SharedSlot],mine:Set<String>) {
        let saves=shared.filter{!$0.holdsSettings}
        // Nothing but settings was shared, so they are what somebody wanted.
        keepsSettings = !saves.isEmpty && mine.contains(where:SharedSaves.holdsSettings)
        parts=Set((keepsSettings ? saves : shared).map(\.id))
    }
}
public enum SharedSaves {
    static let maxFiles=2000
    static let maxBytes=2*1024*1024*1024
    public static func holdsSettings(_ slot:String)->Bool {
        ["setting","config","option","preference","keybind"].contains(where:slot.contains)
    }
    public static func key(_ name:String)->String {
        let lower=name.lowercased()
        return lower.hasPrefix("sdimg_") ? String(lower.dropFirst(6)) : lower
    }
    /// "sdimg_StoryProgression" reads "Story Progression".
    public static func readable(_ name:String)->String {
        let short=name.lowercased().hasPrefix("sdimg_") ? String(name.dropFirst(6)) : name
        var text="",last:Character=" "
        for letter in short {
            if letter=="_" {text.append(" ");last=" ";continue}
            if letter.isUppercase && (last.isLowercase || last.isNumber) {text.append(" ")}
            text.append(letter);last=letter
        }
        return text.split(separator:" ").joined(separator:" ")
    }
    /// A ZIP with a save's own notes in it has been decrypted already.
    public static func isDecrypted(_ file:URL)->Bool {
        guard let names=try? ZipArchive(file).files else{return false}
        return names.contains{$0.name.split(separator:"/").suffix(2)==["sce_sys","param.sfo"]}
    }
    /// Unpack a shared archive and find its saves. Files may be loose or in one
    /// folder for each save. Anything unclear is refused, never guessed.
    public static func unpack(_ archive:URL,game:String,to folder:URL)throws->[SharedSlot] {
        let zip=try ZipArchive(archive),listed=zip.files
        guard !listed.isEmpty,listed.count<=maxFiles,listed.reduce(0,{$0+$1.size})<=maxBytes else {
            throw GarlicError.told("This shared save has too many files or is too large.")
        }
        guard listed.contains(where:{$0.name.split(separator:"/").suffix(2).map(String.init)==["sce_sys","param.sfo"]}) else {
            throw GarlicError.told("This file is not a decrypted save. Add encrypted saves with Files to Decrypt instead.")
        }
        try zip.unpack(to:folder)
        let kept=listed.filter{!SaveFolder.isLeftover($0.name)},names=kept.map{$0.name.split(separator:"/")}
        let roots=names.filter{$0.count>=2 && $0.suffix(2)==["sce_sys","param.sfo"]}.map{Array($0.dropLast(2))}
        func root(of file:[Substring])->Int? {
            let matching=roots.indices.filter{file.count>roots[$0].count && Array(file.prefix(roots[$0].count))==roots[$0]}
            return matching.count==1 ? matching[0] : nil
        }
        var sizes=[Int64](repeating:0,count:roots.count)
        for file in kept {
            let parts=file.name.split(separator:"/")
            guard let index=root(of:parts) else{throw GarlicError.told("This shared save mixes files from several saves.")}
            sizes[index]+=Int64(file.size)
        }
        var slots:[SharedSlot]=[]
        for (index,parts) in roots.enumerated() {
            let place=parts.reduce(folder){$0.appendingPathComponent(String($1),isDirectory:true)}
            let sfo=try ParamSFO(at:place.appendingPathComponent("sce_sys/param.sfo"))
            guard FileManager.default.fileExists(atPath:place.appendingPathComponent("sce_sys/keystone").path) else {
                throw GarlicError.told("This shared save is incomplete.")
            }
            guard sfo.game==game else{throw GarlicError.told("This save is for another game or region (\(sfo.game ?? "unknown")), not \(game).")}
            struct Notes:Decodable {let encrypted_name:String?}
            let notes=(try? Data(contentsOf:place.appendingPathComponent("chives.json"))).flatMap{try? JSONDecoder().decode(Notes.self,from:$0)}
            let fields=SaveInfo.fields(sfo.bytes)
            let stored=notes?.encrypted_name ?? fields["SAVEDATA_DIRECTORY"] ?? ""
            let file=stored.lowercased().hasPrefix("sdimg_") ? stored : "sdimg_"+stored
            guard !stored.isEmpty,PS5Image.isSlot(file) else{throw GarlicError.told("The slot of this shared save is unknown.")}
            guard !slots.contains(where:{$0.id==key(file)}) else{throw GarlicError.told("This shared save holds the same slot twice.")}
            slots.append(SharedSlot(id:key(file),fileName:file,folder:place,about:SaveInfo.name(fields),bytes:sizes[index]))
        }
        return slots.sorted {(a:SharedSlot,b:SharedSlot)->Bool in
            // Largest first: that is where the progress is.
            a.bytes==b.bytes ? a.id<b.id : a.bytes>b.bytes
        }
    }
    /// What a shared save says about its version of the game.
    public static func sample(_ slot:SharedSlot)throws->RegionChange.Sample {
        let key=try Data(contentsOf:slot.folder.appendingPathComponent(SaveFolder.key))
        guard let game=try ParamSFO(at:slot.folder.appendingPathComponent(SaveFolder.facts)).game,RegionChange.isKey(key) else{throw GarlicError.told("The key of this save is damaged.")}
        return .init(game:game,key:key)
    }
    /// One slot as GarlicSaves wants it, with the new owner already filled in, so
    /// the account of the person who shared it is never sent on.
    /// - Parameters:
    ///   - account: nil when nobody knows yet who it is for. Then it belongs to nobody.
    ///   - game: the user's own version of the game, when the save was shared for another one.
    ///   - key: the key of a save that this version made. Without it the save keeps its own, which many games accept.
    ///   - whole: writes the notes a complete save has, when they are missing, so that it can be edited here.
    public static func pack(_ slot:SharedSlot,account:String?,game:String?=nil,key:Data?=nil,whole:Bool=false,to destination:URL)throws {
        if let account {guard AccountID.belongsToSomebody(account) else{throw GarlicError.told("Choose the account this save is for.")}}
        let place=slot.folder.appendingPathComponent(SaveFolder.facts),notes=slot.folder.appendingPathComponent(SaveFolder.notes)
        var sfo=try ParamSFO(at:place)
        guard let shared=sfo.game else{throw ParamSFO.damaged}
        let target=game ?? shared
        if target != shared {
            sfo=try sfo.moved(to:target)
            // These belong to the old encrypted file. GarlicSaves makes new ones.
            for name in RegionChange.leftovers {try? FileManager.default.removeItem(at:slot.folder.appendingPathComponent(name))}
            if let key {
                guard RegionChange.isKey(key) else{throw GarlicError.told("The key of the other save is damaged.")}
                try key.write(to:slot.folder.appendingPathComponent(SaveFolder.key),options:.atomic)
            }
        }
        try sfo.owned(by:account ?? "0000000000000000").bytes.write(to:place,options:.atomic)
        let read=(try? Data(contentsOf:notes)).flatMap{try? JSONSerialization.jsonObject(with:$0) as? [String:Any]}
        if var facts=read {
            if facts["title_id"] != nil,facts["title_id"] as? String != target {
                facts["title_id"]=target
                try JSONSerialization.data(withJSONObject:facts,options:.sortedKeys).write(to:notes,options:.atomic)
            }
        } else if whole {
            let facts:[String:Any]=["schema_version":1,"platform":"PS5","title_id":target,"encrypted_name":slot.fileName]
            try JSONSerialization.data(withJSONObject:facts,options:.sortedKeys).write(to:notes,options:.atomic)
        }
        try ZipArchive.pack(SaveFolder.parts(of:slot.folder).map{ZipArchive.Item($0.path,$0.file)},to:destination,smaller:true)
    }
}
