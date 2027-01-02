import SwiftUI
import GarlicCore

/// One save, whatever has been done with it. The PS5 original, its editable copy
/// and the encrypted result are copies of the same save.
struct SaveEntry:Identifiable {
    /// The save all the copies came from.
    let id:UUID
    let title:String
    let slot:String
    let owner:String
    let gameID:String
    let game:String
    /// A copy the PS5 made by itself, in case the save breaks.
    var isBackup:Bool {SaveInfo.isBackup(slot)}
    /// Newest first.
    let copies:[LibrarySave]
    let step:SaveNextStep
    /// When the game last saved, or else when the save arrived here.
    let saved:Date
    let downloaded:Date
    let edited:Date?
    let changes:Int
    let bytes:Int64
    func copy(_ kind:LibrarySave.Kind)->LibrarySave? {copies.first{$0.kind==kind}}
    var original:LibrarySave? {copy(.original)}
    var editable:LibrarySave? {copy(.decrypted)}
    var result:LibrarySave? {copy(.encrypted)}
    /// Changes that are not on the PS5 yet.
    var waiting:Bool {step == .encrypt || step == .upload}
    /// A shared save that nobody has edited. It is not on the PS5 either.
    var new:Bool {step == .encrypt && edited==nil}
    var newest:LibrarySave {copies[0]}
}
/// The saves of a game that came here together. They go back together too.
struct GameVersion:Identifiable {
    enum Source {
        /// Copied from the PS5.
        case console
        /// Added from the Files app.
        case files
        /// Added from the Files app, already encrypted, to be sent as it is.
        case encrypted
        /// Shared by somebody else.
        case community
        /// Made here for another version of the game, or for another account.
        case region,account
    }
    let id:String
    let game:String
    let source:Source
    let date:Date
    /// Which user of the PS5 it belongs to: the PS5's own number and the name.
    let owner:String
    let user:String
    /// Nothing newer came after it. The others are earlier copies.
    let latest:Bool
    let entries:[SaveEntry]
    /// It came back from a backup in the cloud.
    var cloud=false
    var bytes:Int64 {entries.reduce(Int64(0)){$0+$1.bytes}}
    var edited:Int {entries.filter{$0.step == .encrypt}.count}
    var ready:Int {entries.filter{$0.step == .upload}.count}
}
struct GameEntries:Identifiable {
    let id:String
    let name:String
    /// Newest first.
    let versions:[GameVersion]
    var entries:[SaveEntry] {versions.flatMap(\.entries)}
    var current:[GameVersion] {versions.filter(\.latest)}
    var earlier:[GameVersion] {versions.filter{!$0.latest}}
    /// The saves to look at first.
    var tops:[SaveEntry] {current.flatMap(\.entries)}
    var older:[SaveEntry] {earlier.flatMap(\.entries)}
    /// Every save once, earlier copies too. What a game really takes is Model.room.
    var bytes:Int64 {versions.reduce(Int64(0)){$0+$1.bytes}}
    var saved:Date {entries.map(\.saved).max() ?? .distantPast}
    var added:Date {entries.map(\.downloaded).max() ?? .distantPast}
    /// Changes that are not on the PS5 yet.
    var waiting:[SaveEntry] {entries.filter(\.waiting)}
    /// Whose saves they are only has to be said when there are several users.
    var shared:Bool {Set(versions.filter{$0.source == .console}.map(\.owner)).count>1}
    /// Only some of the saves, such as those that match a search.
    func only(_ wanted:(SaveEntry)->Bool)->GameEntries? {
        let left=versions.compactMap {(version:GameVersion)->GameVersion? in
            let entries=version.entries.filter(wanted)
            guard !entries.isEmpty else{return nil}
            return GameVersion(id:version.id,game:version.game,source:version.source,date:version.date,owner:version.owner,user:version.user,latest:version.latest,entries:entries,cloud:version.cloud)
        }
        return left.isEmpty ? nil : GameEntries(id:id,name:name,versions:left)
    }
}
/// How the games are sorted, in both views.
enum GameSort:String,CaseIterable {
    case saved,attention,name,size,added
    var title:String {
        switch self {
        case .saved:return "Last Saved"
        case .attention:return "Needs Attention"
        case .name:return "Name"
        case .size:return "Size"
        case .added:return "Added Here"
        }
    }
    /// - Parameter room: how much of the storage a game takes.
    func sorted(_ games:[GameEntries],turned:Bool,room:(GameEntries)->Int64)->[GameEntries] {
        let list=games.sorted {(a:GameEntries,b:GameEntries)->Bool in
            // Two versions of one game have the same name. They must not change places all the time.
            func byName()->Bool {
                let order=a.name.localizedStandardCompare(b.name)
                return order == .orderedSame ? a.id<b.id : order == .orderedAscending
            }
            switch self {
            case .name:return byName()
            case .saved:return a.saved==b.saved ? byName() : a.saved>b.saved
            case .added:return a.added==b.added ? byName() : a.added>b.added
            case .size:
                let x=room(a),y=room(b)
                return x==y ? byName() : x>y
            case .attention:
                let x=a.waiting.count,y=b.waiting.count
                return x==y ? (a.saved==b.saved ? byName() : a.saved>b.saved) : x>y
            }
        }
        return turned ? list.reversed() : list
    }
}
/// The save to carry on with: work that is not on the PS5 yet.
func unfinishedEntry(_ entries:[SaveEntry])->SaveEntry? {
    let waiting=entries.filter{[.encrypt,.upload,.edit].contains($0.step)}
    func rank(_ entry:SaveEntry)->Int {entry.step == .edit ? 0 : 1}
    func used(_ entry:SaveEntry)->Date {max(entry.newest.date,entry.edited ?? .distantPast)}
    return waiting.max {(a:SaveEntry,b:SaveEntry)->Bool in rank(a)==rank(b) ? used(a)<used(b) : rank(a)<rank(b)}
}
/// What a save is waiting for while a job runs or stands in line.
struct EntryWork:Equatable {
    /// The job that reports progress. Several saves can share one.
    let job:UUID
    let operation:GarlicCore.Operation
    let running:Bool
}

extension Model {
    /// Every game with its saves, the most recently used first.
    func gameEntries()->[GameEntries] {
        let hidden=UserDefaults.standard.bool(forKey:"privacyMode")
        if let known=gamesCache,known.hidden==hidden {return known.games}
        let games=readGameEntries()
        gamesCache=(hidden,games)
        return games
    }
    private func readGameEntries()->[GameEntries] {
        var order:[UUID]=[],families:[UUID:[LibrarySave]]=[:]
        for save in librarySaves() {
            if families[save.root]==nil {order.append(save.root)}
            families[save.root,default:[]].append(save)
        }
        let entries=order.compactMap{root in families[root].map{entry(root,$0)}}
        let games:[String:[SaveEntry]]=Dictionary(grouping:entries,by:\.gameID)
        let originals=Dictionary(downloads.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        let jobs=Dictionary(items.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        let list=games.map {(id:String,mine:[SaveEntry])->GameEntries in
            GameEntries(id:id,name:mine[0].game,versions:versions(id,mine,originals,jobs))
        }
        func used(_ game:GameEntries)->Date {game.entries.map{max($0.newest.date,$0.edited ?? .distantPast)}.max() ?? .distantPast}
        return list.sorted {(a:GameEntries,b:GameEntries)->Bool in
            let x=used(a),y=used(b)
            return x==y ? (a.name,a.id)<(b.name,b.id) : x>y
        }
    }
    /// Puts saves back together that came together.
    private func versions(_ game:String,_ entries:[SaveEntry],_ originals:[UUID:PS5File],_ jobs:[UUID:WorkItem])->[GameVersion] {
        struct Group {
            let source:GameVersion.Source
            var date:Date
            var owner=""
            var user=""
            var cloud=false
            var entries:[SaveEntry]=[]
        }
        var order:[String]=[],groups:[String:Group]=[:]
        for entry in entries {
            var key:String,group:Group
            if let base=place(of:entry,originals,jobs) {
                key="ps5/"+base.user+"/"+base.folder
                group=Group(source:.console,date:base.arrived,owner:base.user,user:base.userName,cloud:base.cloud == true)
            } else if entry.newest.root != entry.newest.origin,let item=jobs[entry.id] {
                // Several saves that were made for the same account at once.
                key="made/"+item.batch.uuidString+"/"+item.account.lowercased()
                group=Group(source:item.game==nil ? .account : .region,date:item.finished ?? item.added)
            } else {
                let item=jobs[entry.id],session=item?.picked ?? entry.id
                key="files/"+session.uuidString
                group=Group(source:item?.community == true ? .community : item?.cameEncrypted == true ? .encrypted : .files,date:item?.added ?? entry.downloaded)
            }
            key=game+"/"+key
            if let known=groups[key] {group.date=max(known.date,group.date);group.entries=known.entries} else {order.append(key)}
            group.entries.append(entry)
            groups[key]=group
        }
        let sorted=order.compactMap{key in groups[key].map{(key:key,group:$0)}}.sorted{$0.group.date>$1.group.date}
        // The newest copy of each user of the PS5, and what was added after it.
        // Imported saves without a game have nothing to do with each other.
        let newest=sorted.first{$0.group.source == .console && !$0.group.cloud}?.group.date
        var users=Set<String>()
        return sorted.enumerated().map {(index:Int,item:(key:String,group:Group))->GameVersion in
            let group=item.group,latest:Bool
            if game=="imported" {latest=true}
            else if group.source == .console,!group.cloud {latest=users.insert(group.owner).inserted}
            else if let newest {latest=group.date>newest}
            else {latest=index==0}
            // The PS5's own backups come after the saves people play with.
            let list=group.entries.sorted {(a:SaveEntry,b:SaveEntry)->Bool in
                if a.isBackup != b.isBackup {return b.isBackup}
                let order=SaveInfo.plain(a.slot).localizedStandardCompare(SaveInfo.plain(b.slot))
                if order != .orderedSame {return order == .orderedAscending}
                return a.original==nil && b.original != nil
            }
            return GameVersion(id:item.key,game:game,source:group.source,date:group.date,owner:group.owner,user:group.user,latest:latest,entries:list,cloud:group.cloud)
        }
    }
    /// The save on the PS5 that this one is, or that it takes the place of.
    private func place(of entry:SaveEntry,_ originals:[UUID:PS5File],_ jobs:[UUID:WorkItem])->PS5File? {
        if let file=originals[entry.id] {return file}
        let made=entry.result.flatMap{jobs[$0.id]} ?? jobs[entry.id]
        // A shared save goes as a whole, so it is a version of its own.
        guard made?.community != true,jobs[entry.id]?.community != true else{return nil}
        return made?.replaces.flatMap{originals[$0]} ?? made?.joins.flatMap{originals[$0]}
    }
    /// "Today, 4:12 pm" or "23 Dec 2026, 9:02 pm": when a group came here.
    func moment(_ date:Date)->String {
        guard date != .distantPast else{return "Date unknown"}
        let formatter=DateFormatter()
        formatter.doesRelativeDateFormatting=true
        formatter.dateStyle = .medium;formatter.timeStyle = .short
        return formatter.string(from:date)
    }
    /// Where saves are from, when it was not simply the PS5. With several users it says whose they are.
    func origin(of version:GameVersion,user:Bool)->String? {
        if isForeign(version) {return "From another account"}
        if version.cloud {return "From Cloud"}
        switch version.source {
        case .console:return user && !UserDefaults.standard.bool(forKey:"privacyMode") ? version.user : nil
        case .files:return "From Files"
        case .community:return "From Community"
        case .encrypted:return "From Files, encrypted"
        case .region:return "Region changed"
        case .account:return "For another account"
        }
    }
    /// "3 saves, 1 edited"
    func words(_ version:GameVersion,user:Bool)->String {
        let count=version.entries.count
        var parts=[origin(of:version,user:user)].compactMap{$0}
        parts.append((count==1 ? "1 save" : "\(count) saves"))
        let new=version.entries.filter(\.new).count,edited=version.edited-new
        if new>0 {parts.append("\(new) new")}
        if edited>0 {parts.append("\(edited) edited")}
        if version.ready>0 {parts.append("\(version.ready) ready to upload")}
        return parts.joined(separator:", ")
    }
    private func entry(_ root:UUID,_ copies:[LibrarySave])->SaveEntry {
        let original=copies.first{$0.kind == .original}
        let editable=copies.first{$0.kind == .decrypted}
        let base=original ?? copies[copies.count-1]
        let facts=journey(of:root,in:copies)
        // The PS5 does not have a shared save, whether somebody edits it or not.
        let changed=facts.edited ?? (original==nil && line[root]?.community == true ? facts.decrypted : nil)
        return SaveEntry(id:root,title:title(of:base),slot:base.slot,owner:base.owner,gameID:base.gameID,game:base.game,copies:copies,
                         step:SaveNextStep.next(decrypted:facts.decrypted,edited:changed,encrypted:facts.encrypted,uploaded:facts.uploaded,passed:editable.flatMap{library.uploaded($0.id)}),
                         saved:original?.saved ?? base.date,downloaded:base.date,edited:facts.edited,
                         changes:editable.flatMap{library.changes[$0.id]?.count} ?? 0,bytes:base.bytes)
    }
    /// Jobs that are not finished, by the save they belong to.
    func entryWork()->[UUID:EntryWork] {
        var work:[UUID:EntryWork]=[:]
        for item in items where !item.isDone && item.passing != true {
            let root=family(of:item)
            work[root]=EntryWork(job:item.leader ?? item.id,operation:item.operation,running:queue.contains(item.id))
        }
        // Somebody asked for it just now, and its files are not ready yet.
        let asked=errands.filter{!$0.saves.isEmpty}
        guard !asked.isEmpty else{return work}
        let roots=Dictionary(librarySaves().map{($0.id,$0.root)},uniquingKeysWith:{first,_ in first})
        for errand in asked {
            for id in errand.saves where line[id]?.isOpen != true {
                let root=roots[id] ?? rootSave(id)
                if work[root] == nil {work[root]=EntryWork(job:id,operation:errand.operation,running:true)}
            }
        }
        return work
    }
    /// Deleting an entry removes the original with everything made from it.
    func deletable(_ entries:[SaveEntry])->Set<UUID> {
        var ids=Set<UUID>()
        for entry in entries {
            if let original=entry.original {ids.insert(original.id)} else {ids.formUnion(entry.copies.map(\.id))}
        }
        return ids
    }
    /// Downloaded from the user's own PS5, not a file somebody else made.
    func cameFromConsole(_ id:UUID)->Bool {
        let root=rootSave(id)
        return downloads.contains{$0.id==root}
    }
    /// The account these decrypted saves came from, when it is known and the same
    /// for all. A file from someone else belongs to their account, so that one is
    /// only used when the user has saved it.
    func originalAccount(of ids:Set<UUID>)->String? {
        let owners=items.filter{ids.contains($0.id)}.map {(item:WorkItem)->String in
            if let owner=item.owner,AccountID.valid(owner) {return owner.lowercased()}
            // The save itself does not say. The PS5 did, when it was downloaded.
            let root=rootSave(item.id)
            return downloads.first{$0.id==root}?.account ?? ""
        }
        guard !owners.isEmpty,owners.count==ids.count,Set(owners).count==1,let owner=owners.first,
              AccountID.belongsToSomebody(owner) else{return nil}
        guard ids.allSatisfy({cameFromConsole($0)}) || accounts.accounts.contains(where:{$0.accountID.lowercased()==owner})
                || consoleUsers.contains(where:{$0.account?.lowercased()==owner}) else{return nil}
        return owner
    }
    /// Everything a game takes on this device: what came from the PS5, what was made from it, and the
    /// folders in the Files app. The same number as on the storage page.
    func room(_ game:GameEntries)->Int64 {library.room(game.id) ?? game.bytes}
    func size(_ bytes:Int64)->String {ByteCountFormatter.string(fromByteCount:bytes,countStyle:.binary)}
    /// "Today, 8:14 pm", "Yesterday, 9:02 am", then a plain date.
    func when(_ date:Date,time:Bool=true,inside:Bool=false)->String {
        guard date != .distantPast else{return ""}
        let formatter=DateFormatter()
        formatter.doesRelativeDateFormatting=true
        formatter.dateStyle = .medium
        let calendar=Calendar.current
        let recent=calendar.isDateInToday(date) || calendar.isDateInYesterday(date)
        formatter.timeStyle=time && recent ? .short : .none
        let text=formatter.string(from:date)
        // "Today" starts with a small letter in the middle of a sentence.
        return inside && recent ? text.prefix(1).lowercased()+text.dropFirst() : text
    }
}
