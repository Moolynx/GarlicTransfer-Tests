import SwiftUI
import UniformTypeIdentifiers
import GarlicCore

/// One save as the lists show it: a PS5 original, its editable copy or an encrypted result.
struct LibrarySave:Identifiable,Hashable {
    enum Kind:Hashable {case original,decrypted,encrypted}
    let id:UUID
    let kind:Kind
    /// The save this is a copy of. One made for another account or region is a
    /// save of its own.
    let root:UUID
    /// The first save this one came from. A label or name belongs to all of them.
    let origin:UUID
    let slot:String
    let gameID:String
    let game:String
    let owner:String
    let account:String?
    let date:Date
    /// When the game last saved it, as the PS5 records it.
    var saved:Date?=nil
    let bytes:Int64
    let session:String
    /// Why an original cannot be chosen, if it cannot.
    let blocked:String?
    /// A copy the PS5 made by itself, in case the save breaks.
    var isBackup:Bool {SaveInfo.isBackup(slot)}
}
struct GameStorage:Identifiable,Equatable {
    let id:String
    let game:String
    var originals:Int64=0
    var editable:Int64=0
    var results:Int64=0
    var total:Int64 {originals+editable+results}
}
/// What one save uses, for the storage page.
struct StoredPart:Identifiable,Equatable,Sendable {
    enum Kind:Int,Sendable {case original,decrypted,encrypted}
    let id:UUID
    let game:String
    let kind:Kind
    let bytes:Int64
}
/// Encrypted saves from outside, waiting to hear what to do with them.
struct ImportQuestion:Identifiable {
    let id=UUID()
    let files:[URL]
    let folder:URL
}
/// Facts about saves that are not part of the queue: labels, names, edits and sizes.
@MainActor final class SaveLibraryStore:ObservableObject {
    private struct Stored:Codable {
        var labels:[UUID:String]=[:]
        var names:[UUID:String]=[:]
        var uploads:[UUID:Date]=[:]
        /// The game IDs that files say they belong to.
        var games:[UUID:String]?=[:]
        /// The edits that were encrypted last, by decrypted save.
        var packed:[UUID:SaveChanges.Packed]?=[:]
        /// What each game took when somebody last looked, so there is a number before the next look is over.
        var room:[String:Int64]?=[:]
    }
    struct Editable:Sendable {
        let id:UUID
        let root:UUID
        let archive:URL
        let folder:URL
        let extracted:Date?
        var game=""
        /// Its files are on screen, so they are listed again too.
        var listed=false
        /// When the PS5 saved it last, and when it came here.
        var saved:Date?
        var arrived:Date?
        /// The edits that were encrypted last.
        var packed:SaveChanges.Packed?
        var dates:[String:Date] {SaveDates.real(SaveDates.written(in:archive),saved:saved,arrived:arrived)}
    }
    struct Measured:Sendable {
        enum Part:Sendable {case original,editable,result}
        let game:String
        let title:String
        let part:Part
        let url:URL
        let save:UUID
    }
    @Published private var stored=Stored()
    @Published private(set) var changes:[UUID:[SaveChange]]=[:]
    @Published private(set) var edited:[UUID:Date]=[:]
    /// The files of decrypted saves that were opened on a page.
    @Published private(set) var files:[UUID:[SaveFile]]=[:]
    /// Saves whose files are on screen, also while their folder is still being made.
    var opened=Set<UUID>()
    /// Saves without a folder in the Files app, so nothing can be listed.
    @Published private(set) var missing=Set<UUID>()
    /// Where the page with all games was left, to go back to the same place.
    var place:GamesPlace?
    /// The save that was looked at last, by game. Its page shows it again.
    var chosen:[String:UUID]=[:]
    /// Which dates of the games are open.
    @Published var dates=OpenDates()
    @Published private(set) var parts:[StoredPart]=[]
    /// The picture some games keep inside their saves, by game.
    @Published private(set) var pictures:[String:URL]=[:]
    @Published private(set) var storage:[GameStorage]=[]
    @Published private(set) var measuring=false
    private var file:URL?
    private var refreshTask:Task<Void,Never>?
    private var measureTask:Task<Void,Never>?

    func load(from root:URL) {
        let url=root.appendingPathComponent("save-library.json")
        file=url
        if let data=try? Data(contentsOf:url),let value=try? JSONDecoder().decode(Stored.self,from:data) {stored=value}
    }
    private func write() {
        guard let file,let data=try? JSONEncoder().encode(stored) else{return}
        try? data.write(to:file,options:.atomic)
    }
    /// The files of a save that people know, those of the PS5 left out, or only what a search finds.
    func found(_ words:String,in copy:UUID)->[SaveFile] {
        let own=(files[copy] ?? []).filter{!$0.system}
        return words.trimmingCharacters(in:.whitespaces).isEmpty ? own : own.filter{WordSearch.finds(words,in:[$0.name])}
    }
    /// The files of a save that can be ticked. A deleted one only stands there to be put back.
    func present(_ copy:UUID)->[SaveFile] {(files[copy] ?? []).filter{!$0.system && $0.state != .removed}}
    func label(_ root:UUID)->String? {stored.labels[root]}
    func gameName(_ root:UUID)->String? {stored.names[root]}
    func setLabel(_ text:String,for root:UUID) {
        let value=String(text.trimmingCharacters(in:.whitespacesAndNewlines).prefix(80))
        stored.labels[root]=value.isEmpty ? nil : value
        write()
    }
    func gameID(_ id:UUID)->String? {stored.games?[id]}
    func setGames(_ found:[UUID:String]) {
        guard !found.isEmpty else{return}
        stored.games=(stored.games ?? [:]).merging(found) {_,new in new}
        write()
    }
    func room(_ game:String)->Int64? {stored.room?[game]}
    func uploaded(_ id:UUID)->Date? {stored.uploads[id]}
    func packed(_ id:UUID)->SaveChanges.Packed? {stored.packed?[id]}
    /// The same edits for another account change nothing, so their first date stays.
    func recordPacked(_ id:UUID,_ packed:SaveChanges.Packed) {
        guard stored.packed?[id]?.sum != packed.sum else{return}
        stored.packed=(stored.packed ?? [:]).merging([id:packed]){_,new in new}
        write()
    }
    /// - Parameter passed: when the copy was made that went instead of an edited save.
    func recordUpload(_ ids:Set<UUID>,passed:[UUID:Date]=[:]) {
        let now=Date()
        for id in ids {stored.uploads[id]=passed[id] ?? now}
        write()
    }
    /// Forget saves that no longer exist.
    func prune(_ known:Set<UUID>) {
        func count()->Int {stored.labels.count+stored.names.count+stored.uploads.count+(stored.games?.count ?? 0)+(stored.packed?.count ?? 0)}
        let before=count()
        stored.labels=stored.labels.filter{known.contains($0.key)}
        stored.names=stored.names.filter{known.contains($0.key)}
        stored.uploads=stored.uploads.filter{known.contains($0.key)}
        stored.games=stored.games?.filter{known.contains($0.key)}
        stored.packed=stored.packed?.filter{known.contains($0.key)}
        if count() != before {write()}
    }
    private struct Finding:Sendable {
        let id:UUID
        let root:UUID
        let name:String?
        let changes:[SaveChange]?
        let edited:Date?
        let picture:URL?
        let files:[SaveFile]?
    }
    nonisolated private static func inspect(_ save:Editable)->Finding {
        let changes=try? SaveChanges.compare(archive:save.archive,folder:save.folder,extracted:save.extracted)
        var newest:Date?
        for change in changes ?? [] {
            let url=change.kind == .removed ? save.folder.appendingPathComponent(change.path).deletingLastPathComponent() : save.folder.appendingPathComponent(change.path)
            let date=(try? url.resourceValues(forKeys:[.contentModificationDateKey,.attributeModificationDateKey]))
                .flatMap{[$0.contentModificationDate,$0.attributeModificationDate].compactMap{$0}.max()}
            newest=[newest,date].compactMap{$0}.max()
        }
        let picture=save.folder.appendingPathComponent("sce_sys/icon0.png")
        let bytes=(try? picture.resourceValues(forKeys:[.fileSizeKey]))?.fileSize ?? 0
        return Finding(id:save.id,root:save.root,name:SaveInfo.name(at:save.folder),changes:changes,
                       edited:changes.flatMap{$0.isEmpty ? nil : SaveChanges.edited($0,in:save.folder,newest:newest ?? Date(),packed:save.packed)},picture:(1...8_000_000).contains(bytes) ? picture : nil,
                       files:save.listed ? try? SaveFiles.list(save.folder,changes:changes ?? [],dates:save.dates) : nil)
    }
    func refresh(_ saves:[Editable]) {
        refreshTask?.cancel()
        refreshTask=Task { [weak self] in
            for save in saves {
                let work=Task.detached(priority:.utility){Self.inspect(save)}
                let finding=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
                guard !Task.isCancelled,let self else{return}
                if let found=finding.changes,self.changes[finding.id] != found {self.changes[finding.id]=found}
                if finding.changes != nil,self.edited[finding.id] != finding.edited {self.edited[finding.id]=finding.edited}
                if let files=finding.files,self.files[finding.id] != files {self.setFiles(files,for:finding.id)}
                if let picture=finding.picture,self.pictures[save.game]==nil {self.pictures[save.game]=picture}
                if let name=finding.name,self.stored.names[finding.root] != name {
                    self.stored.names[finding.root]=name;self.write()
                }
            }
            guard !Task.isCancelled,let self else{return}
            let ids=Set(saves.map(\.id))
            self.pictures=self.pictures.filter{FileManager.default.fileExists(atPath:$0.value.path)}
            self.changes=self.changes.filter{ids.contains($0.key)}
            self.files=self.files.filter{ids.contains($0.key)}
            self.edited=self.edited.filter{ids.contains($0.key)}
        }
    }
    func setFiles(_ list:[SaveFile],for id:UUID) {files[id]=list;missing.remove(id)}
    func miss(_ id:UUID) {if files[id]==nil {missing.insert(id)}}
    nonisolated private static func size(_ url:URL)->Int64 {
        let keys:Set<URLResourceKey>=[.isDirectoryKey,.fileSizeKey]
        guard let values=try? url.resourceValues(forKeys:keys) else{return 0}
        if values.isDirectory != true {return Int64(values.fileSize ?? 0)}
        var total:Int64=0
        guard let walker=FileManager.default.enumerator(at:url,includingPropertiesForKeys:Array(keys)) else{return 0}
        for case let item as URL in walker {
            if Task.isCancelled {return total}
            total+=Int64((try? item.resourceValues(forKeys:keys))?.fileSize ?? 0)
        }
        return total
    }
    nonisolated private static func measure(_ files:[Measured])->(games:[GameStorage],parts:[StoredPart]) {
        var games:[String:GameStorage]=[:],order:[UUID]=[],parts:[UUID:StoredPart]=[:]
        for file in files {
            if Task.isCancelled {break}
            var game=games[file.game] ?? GameStorage(id:file.game,game:file.title)
            let bytes=size(file.url),kind:StoredPart.Kind
            switch file.part {
            case .original:game.originals+=bytes;kind = .original
            case .editable:game.editable+=bytes;kind = .decrypted
            case .result:game.results+=bytes;kind = .encrypted
            }
            games[file.game]=game
            if parts[file.save]==nil {order.append(file.save)}
            parts[file.save]=StoredPart(id:file.save,game:file.game,kind:kind,bytes:(parts[file.save]?.bytes ?? 0)+bytes)
        }
        let sorted=games.values.sorted {(a:GameStorage,b:GameStorage)->Bool in a.total==b.total ? a.game<b.game : a.total>b.total}
        return (sorted,order.compactMap{parts[$0]})
    }
    func measure(_ files:[Measured]) {
        measureTask?.cancel();if !measuring {measuring=true}
        measureTask=Task { [weak self] in
            let work=Task.detached(priority:.utility){Self.measure(files)}
            let result=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
            guard !Task.isCancelled,let self else{return}
            if self.storage != result.games {self.storage=result.games}
            if self.parts != result.parts {self.parts=result.parts}
            self.measuring=false
            let room=Dictionary(result.games.map{($0.id,$0.total)},uniquingKeysWith:{first,_ in first})
            if self.stored.room != room {self.stored.room=room;self.write()}
        }
    }
}

enum LibraryDrag {
    static let own="com.moolynx.garlictransfer.save"
    static func makeFolder()throws->URL {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("SaveDrag-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:Disk.unlockedOnce)
        return folder
    }
    static func copy(_ provider:NSItemProvider,to folder:URL)async->URL? {
        let types=provider.registeredTypeIdentifiers
        guard let type=types.first(where:{UTType($0)?.conforms(to:.item) == true}) ?? types.first else{return nil}
        return await withCheckedContinuation {result in
            _=provider.loadFileRepresentation(forTypeIdentifier:type) {url,_ in
                guard let url else{result.resume(returning:nil);return}
                // It is gone again when this is over, so a folder is packed here, too.
                result.resume(returning:try? SaveImport.take(url,to:folder))
            }
        }
    }
}

extension Model {
    private var itemIndex: [UUID: WorkItem] { Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
    private var originalIndex: [UUID: PS5File] { Dictionary(downloads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }

    /// Every save, newest first. Kept until something about them changes.
    func librarySaves() -> [LibrarySave] {
        if let saves = librarySavesCache { return saves }
        let saves = readLibrarySaves()
        librarySavesCache = saves
        return saves
    }

    private func readLibrarySaves() -> [LibrarySave] {
        let jobs = itemIndex, originals = originalIndex
        let taken = Dictionary(items.filter { $0.operation == .decrypt && $0.passing != true }.compactMap { job in job.source.map { ($0, job.isDone ? "Decrypted" : "In the queue") } }, uniquingKeysWith: { _, last in last })
        var result = downloads.map { file in
            LibrarySave(id: file.id, kind: .original, root: file.id, origin: file.id, slot: file.name, gameID: file.game, game: file.gameName, owner: file.userName, account: nil,
                        date: file.arrived, saved: PS5Record.saved(file.record), bytes: Int64(clamping: file.size),
                        session: file.session.uuidString,
                        blocked: taken[file.id] ?? (file.size > UInt64(GarlicSaves.largestSave) || file.size == 0 ? "Too large" : nil))
        }
        for item in items where item.isDone && item.passing != true {
            let origin = line.origin(of: item.id), root = family(of: item.id, jobs, originals)
            // A shared save has no original of its own, but it has a place.
            let source = originals[origin] ?? item.replaces.flatMap { originals[$0] }
            let owner = root != origin ? nil : source ?? item.joins.flatMap { originals[$0] }
            let game = gameID(of: item.id, originals), account = item.operation == .decrypt ? item.owner : item.account
            let bytes = self.result(of: item).flatMap { try? Disk.size(of: $0) } ?? 0
            result.append(LibrarySave(id: item.id, kind: item.operation == .decrypt ? .decrypted : .encrypted, root: root, origin: origin, slot: source?.name ?? item.slot,
                                      gameID: game ?? "imported", game: game.map { GameTitles.name($0) } ?? "Added Saves", owner: owner?.userName ?? "", account: account.flatMap { AccountID.valid($0) ? $0.lowercased() : nil },
                                      date: item.finished ?? item.added, bytes: Int64(bytes), session: item.batch.uuidString, blocked: nil))
        }
        return result.sorted { a, b in a.date == b.date ? a.slot.localizedStandardCompare(b.slot) == .orderedAscending : a.date > b.date }
    }

    /// The game of a save: what the save before it says, or what is written in its files.
    func gameID(of id: UUID) -> String? { gameID(of: id, originalIndex) }
    private func gameID(of id: UUID, _ originals: [UUID: PS5File]) -> String? { line.game(of: id) { originals[$0]?.game } ?? library.gameID(line.origin(of: id)) }
    /// The user's label, then the name the game stores, then the PS5 file name.
    func title(of save:LibrarySave)->String {
        if UserDefaults.standard.bool(forKey:"privacyMode") {return save.slot}
        return library.label(save.root) ?? library.label(save.origin) ?? library.gameName(save.origin) ?? SaveInfo.tidy(save.slot)
    }
    /// A file name with the save's own name in front, when it has one.
    func saveName(_ id:UUID,file:String)->String {
        let root=rootSave(id)
        guard !UserDefaults.standard.bool(forKey:"privacyMode"),let name=library.label(root) ?? library.gameName(root) else{return file}
        return name+" · "+file
    }
    func rootSave(_ id: UUID) -> UUID { line.origin(of: id) }

    /// The save a result is a copy of: the nearest one that was made for another account
    /// or region, or else the first one.
    private func family(of id: UUID, _ jobs: [UUID: WorkItem], _ originals: [UUID: PS5File]) -> UUID {
        var next = id
        for _ in items {
            guard let item = jobs[next], !goesElsewhere(item, jobs, originals), let source = item.source else { break }
            next = source
        }
        return next
    }

    private func goesElsewhere(_ item: WorkItem, _ jobs: [UUID: WorkItem], _ originals: [UUID: PS5File]) -> Bool {
        guard item.operation != .decrypt, item.replaces == nil, item.joins == nil, let source = item.source else { return false }
        if let target = GameID.read(item.game), gameID(of: source, originals) != target { return true }
        // A file from somebody else belongs to them until it is encrypted for the user.
        guard let file = originals[line.origin(of: source)] else { return false }
        let parent = jobs[source], owners = [parent?.operation == .decrypt ? parent?.owner : parent?.account, file.account]
        guard let owner = owners.compactMap({ $0?.lowercased() }).first(where: AccountID.belongsToSomebody) else { return false }
        return owner != item.account.lowercased()
    }

    /// The save a job works on, also while it is still waiting.
    func family(of item: WorkItem) -> UUID { family(of: item.isDone ? item.id : item.source ?? item.id, itemIndex, originalIndex) }

    /// How far one save has come, across all of its copies.
    func journey(of root:UUID,in saves:[LibrarySave])->(decrypted:Date?,edited:Date?,encrypted:Date?,uploaded:Date?,original:Bool) {
        let family=saves.filter{$0.root==root}
        let editable=family.filter{$0.kind == .decrypted}
        let results=family.filter{$0.kind == .encrypted}
        // Once the original went back, the changed save is not on the PS5 any more.
        let sent=results.compactMap{library.uploaded($0.id)}.max(),back=family.filter{$0.kind == .original}.compactMap{library.uploaded($0.id)}.max()
        return (editable.map(\.date).max(),editable.compactMap{library.edited[$0.id]}.max(),results.map(\.date).max(),
                sent.flatMap{date in date<(back ?? .distantPast) ? nil : date},family.contains{$0.kind == .original})
    }
    /// Look for edits and names again. Cheap when nothing changed.
    func refreshLibrary() {
        let done = items.filter { $0.isDone && $0.operation == .decrypt && $0.passing != true }
        let games = Dictionary(librarySaves().map { ($0.id, $0.gameID) }, uniquingKeysWith: { first, _ in first })
        Task {
            var saves: [SaveLibraryStore.Editable] = []
            for item in done {
                guard let archive = result(of: item), let folder = try? await shelves.folder(of: item.id) else { continue }
                let source = download(item)
                saves.append(.init(id: item.id, root: rootSave(item.id), archive: archive, folder: folder, extracted: await shelves.date(of: item.id), game: games[item.id] ?? "",
                                   listed: library.files[item.id] != nil || library.opened.contains(item.id), saved: source.flatMap { PS5Record.saved($0.record) }, arrived: source?.arrived ?? item.added, packed: library.packed(item.id)))
            }
            library.refresh(saves)
            measureStorage()
        }
    }

    /// The files under a decrypted save, read when its row is opened.
    func listFiles(_ copy:UUID) {
        guard library.files[copy]==nil else{return}
        library.opened.insert(copy)
        Task {
            // A save that has just been decrypted gets its folder a moment later.
            var place:URL?
            for turn in 0..<20 {
                if turn>0 {try? await Task.sleep(nanoseconds:500_000_000)}
                guard library.files[copy]==nil else{return}
                place=try? await shelves.folder(of: copy)
                if place != nil {break}
            }
            guard let folder=place,let item=line[copy],let archive=result(of: item) else{library.miss(copy);return}
            let changes=library.changes[copy] ?? [],source=download(item)
            let save=SaveLibraryStore.Editable(id:copy,root:rootSave(copy),archive:archive,folder:folder,extracted:nil,saved:source.flatMap{PS5Record.saved($0.record)},arrived:source?.arrived ?? item.added)
            let work=Task.detached(priority:.userInitiated){try? SaveFiles.list(folder,changes:changes,dates:save.dates)}
            if let list=await work.value {library.setFiles(list,for:copy)} else {library.miss(copy)}
        }
    }
    func measureStorage() {
        let saves=librarySaves(),jobs=itemIndex,originals=originalIndex
        Task {
            var files:[SaveLibraryStore.Measured]=[]
            for save in saves {
                switch save.kind {
                case .original:
                    if let file=originals[save.id] {files.append(.init(game:save.gameID,title:save.game,part:.original,url:url(of: file),save:save.id))}
                case .decrypted:
                    if let item=jobs[save.id],let url=result(of: item) {files.append(.init(game:save.gameID,title:save.game,part:.editable,url:url,save:save.id))}
                    if let folder=try? await shelves.folder(of: save.id) {files.append(.init(game:save.gameID,title:save.game,part:.editable,url:folder,save:save.id))}
                case .encrypted:
                    if let item=jobs[save.id],let url=result(of: item) {files.append(.init(game:save.gameID,title:save.game,part:.result,url:url,save:save.id))}
                }
            }
            library.measure(files)
        }
    }
    /// Older downloads of a game that can go. The newest copies of every save,
    /// and saves that were edited, named or queued, are never offered.
    func olderDownloads(game:String,keep:Int,but needed:Set<UUID>=[])->(saves:Set<UUID>,bytes:Int64) {
        let saves=librarySaves()
        let originals=saves.filter{$0.kind == .original && $0.gameID==game}
        let editedRoots=Set(saves.filter{library.edited[$0.id] != nil}.map(\.root))
        let labelled=Set(originals.filter{library.label($0.root) != nil}.map(\.id))
        let queued=Set(items.filter{!$0.isDone}.compactMap(\.source))
        // A save for another account or region goes when the one it was made of goes.
        let sources=Set(saves.filter{$0.root != $0.origin}.map(\.origin))
        let kept=needed.union(editedRoots).union(sources).union(labelled).union(queued).union(Set(originals.map(\.id)).subtracting(deletable))
        // A backup from the cloud is no newer copy, although it came later.
        let cloud=Set(downloads.filter{$0.cloud == true}.map(\.id))
        let copies:[SaveCleanup.Copy]=originals.map {(save:LibrarySave)->SaveCleanup.Copy in
            SaveCleanup.Copy(id:save.id,slot:(cloud.contains(save.id) ? "cloud/" : "")+save.owner.lowercased()+"/"+save.slot.lowercased(),date:save.date)
        }
        let ids=SaveCleanup.removable(copies,keep:keep,protected:kept)
        // A decrypted save is there twice: its folder, and the untouched archive to compare it with.
        var bytes:Int64=0
        for save in saves where ids.contains(save.root) {bytes+=save.kind == .decrypted ? 2*save.bytes : save.bytes}
        return (ids,bytes)
    }
    func resultFile(_ id:UUID)->URL? {items.first{$0.id==id && $0.isDone}.flatMap{result(of: $0)}}
    /// A save dragged out of a list, for the Files app or another window.
    func dragItem(_ save:LibrarySave)->NSItemProvider {
        let provider=NSItemProvider()
        provider.suggestedName=save.slot
        // Lets the lists ignore their own saves when they are dropped back.
        provider.registerDataRepresentation(forTypeIdentifier:LibraryDrag.own,visibility:.ownProcess) {done in done(Data(),nil);return nil}
        switch save.kind {
        case .original:
            guard let file=downloads.first(where:{$0.id==save.id}) else{return provider}
            let url=url(of: file)
            provider.registerFileRepresentation(forTypeIdentifier:UTType.data.identifier,fileOptions:[],visibility:.all) {done in done(url,false,nil);return nil}
        case .encrypted:
            guard let url=resultFile(save.id) else{return provider}
            provider.registerFileRepresentation(forTypeIdentifier:UTType.data.identifier,fileOptions:[],visibility:.all) {done in done(url,false,nil);return nil}
        case .decrypted:
            let id=save.id,folders=shelves
            provider.registerFileRepresentation(forTypeIdentifier:UTType.zip.identifier,fileOptions:[],visibility:.all) {done in
                Task.detached(priority:.userInitiated) {
                    do {
                        let save=try SaveFolder.one(in:await folders.folder(of:id))
                        let folder=try LibraryDrag.makeFolder(),zip=folder.appendingPathComponent("save.zip")
                        try save.pack(to:zip)
                        done(zip,false,nil)
                        // Leave the receiving app time to copy a large file.
                        try? await Task.sleep(nanoseconds:300_000_000_000)
                        try? FileManager.default.removeItem(at:folder)
                    } catch {done(nil,false,error)}
                }
                return nil
            }
        }
        return provider
    }
    /// Files dropped into the app are copied first, because the originals are only
    /// readable while they are being handed over. Without an operation, a save
    /// that is already decrypted is encrypted and anything else is decrypted.
    func importDropped(_ providers:[NSItemProvider],operation wanted:GarlicCore.Operation?)->Bool {
        guard !providers.isEmpty,!providers.contains(where:{$0.hasItemConformingToTypeIdentifier(LibraryDrag.own)}) else{return false}
        pickingFiles=true
        Task {
            defer{pickingFiles=false}
            guard let folder=try? LibraryDrag.makeFolder() else{return}
            var files:[URL]=[]
            for (index,provider) in providers.enumerated() {
                if let file=await LibraryDrag.copy(provider,to:folder.appendingPathComponent("\(index)",isDirectory:true)) {files.append(file)}
            }
            sortOut(files,in:folder,operation:wanted)
        }
        return true
    }
    /// Files picked in the Files app. The app finds out what they are.
    func importPicked(_ urls:[URL]) {
        guard !urls.isEmpty else{return}
        pickingFiles=true
        importTask=Task {
            defer{pickingFiles=false;importTask=nil}
            guard let folder=try? LibraryDrag.makeFolder() else{return}
            localJob.begin(importJob(urls))
            localJob.step(0,bytes:importBytes(urls))
            let counter=localJob.meter()
            let copies=try? await aside(.userInitiated) {()->[URL] in
                try Disk.$counter.withValue(counter) {
                try urls.enumerated().compactMap {(index:Int,url:URL)->URL? in
                    do {return try PickedFile.take(url,to:folder.appendingPathComponent("\(index)",isDirectory:true))}
                    catch is CancellationError {throw CancellationError()} catch {return nil}
                }
                }
            }
            localJob.end()
            guard let copies,!Task.isCancelled else{try? FileManager.default.removeItem(at:folder);return}
            sortOut(copies,in:folder,operation:nil)
        }
    }
    /// The steps of taking files in, for their window.
    func importJob(_ files:[URL])->LocalJob {
        let bytes=importBytes(files)
        return LocalJob(kind:.importing,name:files.count==1 ? files[0].lastPathComponent : "\(files.count) files",about:bytes>0 ? size(bytes) : "",
                        rows:["Copying from Files","Unpacking","Checking the saves"].enumerated().map{.init(id:$0.offset,title:$0.element)})
    }
    func importBytes(_ files:[URL])->Int64 {
        files.reduce(Int64(0)) {sum,file in
            let open=file.startAccessingSecurityScopedResource()
            defer{if open {file.stopAccessingSecurityScopedResource()}}
            return sum+SaveImport.bytes(of:file)
        }
    }
    private func sortOut(_ files:[URL],in folder:URL,operation wanted:GarlicCore.Operation?) {
        Task {
            @MainActor func stop(_ title:String,_ message:String) {
                try? FileManager.default.removeItem(at:folder)
                fileNotice=FileNotice(title:title,message:message)
            }
            if files.isEmpty {stop("Could not read that","Use save files, ZIPs, or folders with saves in them.");return}
            let dropped=files
            let kinds=await Task.detached(priority:.userInitiated) {dropped.map{SharedSaves.isDecrypted($0)}}.value
            let op:GarlicCore.Operation
            if let wanted {op=wanted}
            else if Set(kinds).count>1 {
                stop("Two kinds of save","Add encrypted and decrypted saves separately.");return
            } else {op=kinds.first == true ? .encrypt : .decrypt}
            let standard=accounts[accounts.defaultID]?.accountID
            if op != .decrypt && standard==nil {
                stop("Save an account first","Add your PSN account in Settings, then add the save again.");return
            }
            let question=ImportQuestion(files:files,folder:folder)
            // Only the person knows whether an encrypted save is meant to stay like that.
            if wanted==nil,op == .decrypt {importQuestion=question;return}
            add(question,op == .decrypt ? .decrypt : op == .encrypt ? .encrypt(standard ?? "") : .resign(standard ?? ""))
        }
    }
    /// The answer to an import question.
    func add(_ question:ImportQuestion,_ adding:Adding,then:@escaping @MainActor (Set<UUID>)->Void={_ in}) {
        let task=addFiles(question.files,adding) { [self] ids in
            then(ids)
            if startsAtOnce,case .decrypt=adding {goOn(Array(ids))}
        }
        // The import reads the copies while it runs.
        Task {await task?.value;drop(question)}
    }
    func drop(_ question:ImportQuestion) {try? FileManager.default.removeItem(at:question.folder)}
}
