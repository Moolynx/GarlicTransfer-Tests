import SwiftUI
import GarlicCore

/// Every window has the same size on iPad, whatever its step is.
struct WindowSize:ViewModifier {
    func body(content:Content)->some View {
        if #available(iOS 18.0,*) {content.presentationSizing(WindowSizing()).onAppear {WindowWatch.size()}} else {content}
    }
}
@available(iOS 18.0,*) private struct WindowSizing:PresentationSizing {
    func proposedSize(for root:PresentationSizingRoot,context:PresentationSizingContext)->ProposedViewSize {ProposedViewSize(width:720,height:700)}
}
/// The name of a window and the way out of it.
struct WindowTitle<Extra:View>:View {
    let title:LocalizedStringKey
    let close:()->Void
    @ViewBuilder let extra:()->Extra
    var body:some View {
        HStack(spacing:6) {
            Text(title).font(.title3.weight(.semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength:8)
            extra()
            IconButton(symbol:"xmark",name:"Close",action:close).padding(.trailing,-12)
        }.padding(.horizontal,26).padding(.top,16).padding(.bottom,8)
    }
}
/// A note that should be read before going on.
struct WindowNote:View {
    let text:Text
    let look:PadLook
    var body:some View {
        HStack(alignment:.firstTextBaseline,spacing:10) {
            Image(systemName:"exclamationmark.triangle").font(.system(size:14)).foregroundStyle(Tone.orange).accessibilityHidden(true)
            text.font(.subheadline).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
        }.padding(14).background(RoundedRectangle(cornerRadius:Corner.row).fill(look.soft))
    }
}

/// What goes to the PS5 for one version of a game, and in what state each save is.
struct SendSet {
    /// What is done with a save of somebody else before it goes.
    enum Need {
        case none
        /// Its edits are encrypted for the user, or the encrypted save is signed for the user.
        case encrypt,resign
        /// It is for another version of the game, so it is decrypted and encrypted again.
        case move
    }
    struct Part:Identifiable {
        /// The place on the PS5.
        let id:String
        let entry:SaveEntry
        let state:GameSend.State
        /// There is an edited save and the one from the PS5, so the user can choose.
        let choice:Bool
        /// The one from the PS5 was chosen.
        let back:Bool
        /// The copy from the PS5 that goes, or whose place the save takes.
        let file:PS5File?
        /// What goes instead of the copy from the PS5.
        let result:WorkItem?
        let bytes:Int64
        var need=Need.none
        /// The copy that was made for this upload.
        var signed:WorkItem?
        /// "From another account", when it is not the user's own.
        var stranger:String?
        /// What that copy is made from.
        var origin:UUID? {
            switch state {
            case .edited:return entry.editable?.id
            case .ready,.sent:return result?.id
            case .untouched:return file?.id
            }
        }
    }
    let game:GameEntries
    let version:GameVersion
    var parts:[Part]
    /// It did not come from this PS5, so the PS5 has no place for it yet.
    var outside=false
    /// The account such saves go to. Nil while somebody has to choose.
    var target:String?
    /// The version of the game on the PS5, when these saves are for another one.
    var moved:String?
    var bytes:Int64 {parts.reduce(Int64(0)){$0+$1.bytes}}
    /// The PS5 takes no more than this in one go. A part of a game must never go alone.
    var tooBig:Bool {!PS5Record.fits(bytes)}
    /// The game all of them are for. The files from outside do not always say it, so somebody may have to choose.
    var chosen:String?
    var title:String? {moved ?? (GameID.isPS5(game.id) ? game.id : chosen)}
    var toEncrypt:Set<UUID> {Set(parts.filter{$0.state == .edited && $0.need == .none}.compactMap{$0.entry.editable?.id})}
    /// Saves of somebody else that still have to be signed for the user.
    var toSign:[Part] {parts.filter{$0.need != .none && $0.signed==nil}}
    var isReady:Bool {toEncrypt.isEmpty && toSign.isEmpty}
    var strangers:Bool {parts.contains{$0.stranger != nil}}
    var results:[WorkItem] {parts.filter{$0.state != .untouched}.compactMap(\.result)}
    var originals:[PS5File] {parts.filter{$0.state == .untouched}.compactMap(\.file)}
    /// What is noted down as sent: the changed saves and those that were put back,
    /// or everything when nothing was changed.
    var record:Set<UUID> {
        // An edited save without a result of its own went with a copy that is deleted afterwards.
        let changed=Set(results.map(\.id)).union(parts.filter(\.back).compactMap{$0.file?.id}).union(passed.keys)
        return changed.isEmpty ? Set(originals.map(\.id)) : changed
    }
    /// Edited saves that go as a copy, and when it was made. Later edits are not in it.
    var passed:[UUID:Date] {
        Dictionary(parts.compactMap{part in part.state == .edited ? part.signed.flatMap{copy in part.entry.editable.map{($0.id,copy.added)}} : nil},uniquingKeysWith:{first,_ in first})
    }
    /// Who the saves belong to, as far as the app knows.
    var accounts:Set<String> {
        if outside {return Set([target].compactMap{$0})}
        let made=Set(results.map{$0.account.lowercased()})
        return made.isEmpty ? Set(originals.compactMap{$0.account?.lowercased()}) : made
    }
}
/// What somebody wants to send. Kept outside the window, so nothing is lost while it is hidden.
struct SendChoice:Equatable {
    /// The games, in the order they were ticked.
    var games:[String]=[]
    /// By game, the copy of it. Without one the window asks, or takes the newest one of several games.
    var versions:[String:String]=[:]
    /// By game, the saves that go as the PS5 made them, although they were edited here.
    var back:[String:Set<String>]=[:]
    /// By game, the saves that were ticked. The edits of all others stay here.
    var ticked:[String:Set<UUID>]=[:]
    /// The game of saves that do not say it themselves.
    var title:String?
    /// Who saves from outside are for, when somebody picked it.
    var account:String?
    init() {}
    init(_ game:String) {games=[game]}
    init(_ version:GameVersion) {games=[version.game];versions=[version.game:version.id]}
}
/// One upload can take several games, as long as they are for the same user.
extension Array where Element==SendSet {
    var saves:Int {reduce(0){$0+$1.parts.count}}
    var bytes:Int64 {reduce(Int64(0)){$0+$1.bytes}}
    var tooBig:Bool {!PS5Record.fits(bytes)}
    var toEncrypt:Set<UUID> {reduce(into:Set<UUID>()){$0.formUnion($1.toEncrypt)}}
    var isReady:Bool {allSatisfy(\.isReady)}
    var outside:Bool {contains(where:\.outside)}
    var passed:[UUID:Date] {reduce(into:[:]){$0.merge($1.passed){first,_ in first}}}
    var record:Set<UUID> {reduce(into:Set<UUID>()){$0.formUnion($1.record)}}
    var accounts:Set<String> {reduce(into:Set<String>()){$0.formUnion($1.accounts)}}
    /// The users of the PS5 they were copied from.
    var owners:Set<String> {Set(filter{$0.version.source == .console && !$0.outside}.map(\.version.owner))}
    var severalUsers:Bool {count>1 && (accounts.count>1 || owners.count>1)}
}
extension Model {
    /// Sort out one version of a game for sending. `back` names the saves that go as
    /// the PS5 made them, although there is a changed one.
    func sendSet(_ game:GameEntries,_ version:GameVersion,back:Set<String>)->SendSet {
        let originals=Dictionary(downloads.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        let jobs=Dictionary(items.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        let entries=Dictionary(version.entries.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        guard version.source == .console else {
            // These never were on the PS5 as they are, so all of them have to be encrypted.
            var parts=version.entries.map {(entry:SaveEntry)->SendSet.Part in
                let state:GameSend.State=entry.step == .upload ? .ready : entry.step == .done ? .sent : .edited
                // The user's own save whose place a shared one takes.
                let own=version.source == .community ? (jobs[entry.id]?.replaces).flatMap{originals[$0]} : nil
                return SendSet.Part(id:entry.id.uuidString,entry:entry,state:state,choice:false,back:false,file:own,result:entry.result.flatMap{jobs[$0.id]},bytes:entry.bytes)
            }
            if version.source == .community {parts+=ownSettings(game,with:parts,originals,jobs)}
            return SendSet(game:game,version:version,parts:parts)
        }
        func place(_ entry:SaveEntry)->PS5File? {
            originals[entry.id] ?? (entry.result.flatMap{jobs[$0.id]?.replaces} ?? jobs[entry.id]?.replaces).flatMap{originals[$0]}
        }
        let saves=version.entries.map {(entry:SaveEntry)->GameSend.Save in
            let state:GameSend.State
            switch entry.step {
            case .encrypt:state = .edited
            case .upload:state = .ready
            case .done:state = entry.result != nil ? .sent : entry.edited != nil ? .edited : .untouched
            case .decrypt,.edit:state = .untouched
            }
            return GameSend.Save(id:entry.id,slot:place(entry)?.name ?? entry.slot,state:state,original:entry.original != nil,date:max(entry.newest.date,entry.edited ?? .distantPast))
        }
        let parts=GameSend(saves,back:back).slots.compactMap {(slot:GameSend.Slot)->SendSet.Part? in
            guard let entry=entries[slot.save.id] else{return nil}
            let file=place(entry)
            return SendSet.Part(id:slot.id,entry:entry,state:slot.state,choice:slot.canChoose,back:slot.back,file:file,result:entry.result.flatMap{jobs[$0.id]},
                                bytes:file.map{Int64(clamping:$0.size)} ?? entry.bytes)
        }
        return SendSet(game:game,version:version,parts:parts)
    }
    /// A shared save takes the place of everything. Only the settings of the same user stay.
    private func ownSettings(_ game:GameEntries,with parts:[SendSet.Part],_ originals:[UUID:PS5File],_ jobs:[UUID:WorkItem])->[SendSet.Part] {
        let going=Set(parts.map{SharedSaves.key($0.entry.slot)})
        guard going.contains(where:{!SharedSaves.holdsSettings($0)}),!going.contains(where:SharedSaves.holdsSettings) else{return []}
        let account=parts.compactMap{($0.result?.account ?? jobs[$0.entry.id]?.owner).flatMap{$0.isEmpty ? nil : $0.lowercased()}}.first
        for version in game.versions where version.source == .console {
            let mine=version.entries.compactMap {(entry:SaveEntry)->SendSet.Part? in
                guard let file=originals[entry.id],SharedSaves.holdsSettings(SharedSaves.key(file.name)),account==nil || file.account?.lowercased()==account else{return nil}
                return SendSet.Part(id:entry.id.uuidString,entry:entry,state:.untouched,choice:false,back:false,file:file,result:nil,bytes:Int64(clamping:file.size))
            }
            if !mine.isEmpty {return mine}
        }
        return []
    }
    /// The places whose copy from the PS5 goes, because somebody ticked other saves than the edited ones there.
    func left(_ game:GameEntries,_ version:GameVersion,_ ticked:Set<UUID>?)->Set<String>? {
        guard let ticked,version.entries.contains(where:{ticked.contains($0.id)}) else{return nil}
        return Set(sendSet(game,version,back:[]).parts.filter{$0.choice && !ticked.contains($0.entry.id)}.map(\.id))
    }
    /// The one group of a game these saves are in. Nil when they are not together.
    func version(with ids:Set<UUID>)->GameVersion? {
        guard !ids.isEmpty else{return nil}
        let found=gameEntries().flatMap(\.versions).filter{version in version.entries.contains{entry in entry.copies.contains{ids.contains($0.id)}}}
        return found.count==1 ? found[0] : nil
    }
    /// Copies the saves into one package, as the PS5 expects them. Everything is
    /// checked again. Nothing goes to the PS5 here.
    func prepareUpload(_ sets: [SendSet]) async throws -> UploadPackage {
        guard let console = selectedConsole else { throw GarlicError.told("Your PS5 was not found on the network.") }
        guard !sets.isEmpty, sets.allSatisfy({ !$0.parts.isEmpty }), sets.isReady else { throw GarlicError.told("Some saves are not encrypted yet.") }
        guard !sets.tooBig else { throw GarlicError.told("These saves are more than 4 GB together.") }
        guard sets.accounts.count <= 1 else { throw GarlicError.told("These saves are for different accounts. Upload them one account at a time.") }
        let games = try sets.map { set -> (game: UploadGame, manifests: Set<URL>) in
            guard let title = set.title else { throw GarlicError.told("Choose the game these saves are for.") }
            let saves = try set.parts.map { part -> UploadSave in
                // For another version of the game, nothing of the old save counts but its name.
                let original = set.moved == nil ? part.file : nil
                if part.state == .untouched, part.need == .none {
                    guard let file = part.file else { throw GarlicError.told("The copy of \(part.entry.title) is missing.") }
                    return UploadSave(file: url(of: file), original: file, untouched: true, moved: set.outside)
                }
                guard let item = part.need == .none ? part.result : part.signed, let result = result(of: item) else { throw GarlicError.told("The encrypted copy of \(part.entry.title) is missing.") }
                return UploadSave(file: result, original: original, moved: set.outside)
            }
            // With a shared save, or one from elsewhere, it is not the list this PS5 sent.
            return (UploadGame(id: title, saves: saves), set.version.source == .console && !set.outside ? Set(saves.compactMap { $0.original.map { manifest(of: $0) } }) : [])
        }
        let account = sets.accounts.first, memory = try PS5Memory.load(console.host, in: ps5Folder), root = home.appendingPathComponent("Upload", isDirectory: true)
        return try await aside {
            // How the PS5 closed the list of files, when all saves of a game came in one go.
            let ready = games.map { game, manifests -> UploadGame in
                var game = game
                if manifests.count == 1, let file = manifests.first { game.end = try? JSONDecoder().decode(PS5Transfers.Manifest.self, from: Data(contentsOf: file)).end }
                return game
            }
            return try UploadPackage.make(ready, account: account, memory: memory, in: root)
        }
    }
}
/// One game on the PS5, to tick.
struct ConsoleGameTile:View {
    @ObservedObject var model:Model
    let entry:PS5Game
    /// Shown when saves of several users are listed together.
    let user:String?
    let on:Bool
    let look:PadLook
    let toggle:()->Void
    private var fits:Bool {PS5Record.fits(entry.size)}
    private var done:Bool {model.importedEntries.contains(entry.id)}
    private var detail:String {
        if done {return "Imported just now"}
        guard fits else{return "Too large to upload"}
        return ([model.size(entry.size)]+(user.map{[$0]} ?? [])).joined(separator:", ")
    }
    var body:some View {
        Button(action:toggle) {
            VStack(alignment:.leading,spacing:3) {
                CoverPicture(titleID:entry.game,accent:look.accent,enabled:look.covers,width:nil,height:nil,corner:Corner.small,picture:model.library.pictures[entry.game])
                    .aspectRatio(0.8,contentMode:.fit)
                    .overlay {RoundedRectangle(cornerRadius:Corner.small).strokeBorder(on ? look.button : Color.clear,lineWidth:3)}
                    .overlay(alignment:.topLeading) {Group {if done {DoneMark(look:look)} else {TickMark(state:on ? .on : .off,look:look,onPicture:true)}}.padding(10)}
                Text(verbatim:entry.name).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading).padding(.top,7)
                Text(verbatim:detail).font(.footnote).foregroundStyle(done ? Tone.green : Color.secondary).lineLimit(1)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).hoverEffect(.highlight).disabled(!fits || done).opacity(fits ? 1 : 0.45)
        .accessibilityLabel(Text(verbatim:entry.name+", "+detail)).accessibilityAddTraits(on ? .isSelected : [])
    }
}
