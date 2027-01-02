import SwiftUI
import GarlicCore

/// One line of a menu, with a few words about what it does.
struct MenuLine:View {
    let title:LocalizedStringKey
    var detail:Text?
    let symbol:String
    var role:ButtonRole?
    let action:()->Void
    init(_ title:LocalizedStringKey,_ detail:Text?=nil,symbol:String,role:ButtonRole?=nil,action:@escaping ()->Void) {
        self.title=title;self.detail=detail;self.symbol=symbol;self.role=role;self.action=action
    }
    var body:some View {
        Button(role:role,action:action) {
            Text(title)
            if let detail {detail}
            Image(systemName:symbol)
        }.tint(role == .destructive ? Tone.red : Color.primary)
    }
}
extension Model {
    private func remove(_ ids:Set<UUID>,_ backups:[GameBackup]=[]) {Task {await delete(ids,and:backups)}}
    private var kept:String {"Nothing on your PS5 is touched."}
    func canDelete(_ entries:[SaveEntry])->Bool {
        let ids=deletable(entries)
        return canManageSaves && !ids.isEmpty && ids.isSubset(of:deletable)
    }
    func question(deleting entry:SaveEntry)->AppQuestion {
        let made=Set(entry.copies.filter{$0.kind != .original}.map(\.id)),all=deletable([entry]),lost=backups(goingWith:[entry])
        // Something for another account or region was made from this one.
        let also=librarySaves().contains{$0.origin==entry.id && $0.root != entry.id}
        let message=also ? kept+" "+"What you made from it for another account or region is deleted, too." : kept
        var answers:[AppQuestion.Answer]=[]
        if entry.original != nil && !made.isEmpty {
            answers.append(.init(title:(entry.edited==nil ? "Delete the Decrypted Copy" : "Delete My Edits"),detail:"Keeps the untouched copy from your PS5",final:false) {[weak self] in self?.remove(made)})
        }
        answers.append(.init(title:(answers.isEmpty ? "Delete" : "Delete Everything"),
                             detail:(entry.original==nil ? "There is no untouched copy of this save on this \(Here.device)" : "The untouched copy is deleted permanently, too")+words(lost),final:true) {[weak self] in self?.remove(all,lost)})
        return AppQuestion(title:"Delete \(entry.title)?",message:message,answers:answers)
    }
    func question(deleting version:GameVersion)->AppQuestion {
        question(deleting:version.entries,named:"the Saves from \(when(version.date,inside:true))")
    }
    private func words(_ lost:[GameBackup])->String {lost.isEmpty ? "" : lost.count==1 ? ". 1 backup is deleted, too." : ". \(lost.count) backups are deleted, too."}
    /// - Parameter note: what stays although somebody might not expect it.
    func question(deleting entries:[SaveEntry],named name:String,note:String="")->AppQuestion {
        let ids=deletable(entries),count=entries.count,lost=backups(goingWith:entries)
        let bytes=size(entries.reduce(Int64(0)){$0+$1.bytes})
        return AppQuestion(title:"Delete \(name)?",message:(count==1 ? "1 save, \(bytes) on this \(Here.device)." : "\(count) saves, \(bytes) on this \(Here.device).")+note+" "+kept,answers:[
            .init(title:"Delete",detail:"The untouched copies are deleted permanently, too"+words(lost),final:true) {[weak self] in self?.remove(ids,lost)}])
    }
    /// The whole game, or only its earlier copies.
    func question(deletingAllOf game:GameEntries)->AppQuestion {
        let older=earlierCopies(game),current=game.tops.count
        guard !older.free.isEmpty,canDelete(older.free) else{return question(deleting:game.entries,named:game.name)}
        let stay=older.needed.isEmpty ? "" : older.needed.count==1 ? ", and 1 earlier copy that your backups need" : ", and \(older.needed.count) earlier copies that your backups need"
        let some=deletable(older.free),all=deletable(game.entries),lost=backups(goingWith:older.free),gone=backups(goingWith:game.entries)
        return AppQuestion(title:"What Do You Want to Delete?",message:kept,answers:[
            .init(title:"Earlier Copies",detail:(current==1 ? "Your current save stays" : "Your \(current) current saves stay")+stay,final:true) {[weak self] in self?.remove(some,lost)},
            .init(title:"This Game",detail:"All its saves, edits and backups on this \(Here.device)",final:true) {[weak self] in self?.remove(all,gone)}])
    }
    func question(deleting file:SaveFile,of copy:UUID)->AppQuestion {
        let back=file.state != .added
        return AppQuestion(title:"Delete \(file.name)?",message:(back ? "The save may not load without it. Undo Changes brings it back." : "You added this file. It cannot be brought back."),answers:[
            .init(title:"Delete",detail:kept,final:true) {[weak self] in self?.deleteFile(file.path,of:copy)}])
    }
    /// Some files of decrypted saves, and whole saves with them.
    func question(deleting files:[(copy:UUID,files:[SaveFile])],and entries:[SaveEntry])->AppQuestion {
        let all=files.flatMap(\.files),count=all.count,added=all.filter{$0.state == .added}.count,lost=backups(goingWith:entries),ids=deletable(entries)
        let what=count==1 ? "1 File" : "\(count) Files",saves=entries.count==1 ? "1 Save" : "\(entries.count) Saves",title=entries.isEmpty ? what : "\(saves) and \(what)"
        var words=files.count==1 ? "The save may not load without \(count==1 ? "it" : "them")." : "The saves may not load without them."
        if added<count {words+=" Undo Changes brings \(count-added==1 ? "it" : "them") back."}
        if added>0 {words+=added==count ? " You added \(count==1 ? "it" : "them"), so nothing brings \(count==1 ? "it" : "them") back." : added==1 ? " The one you added cannot be brought back." : " The \(added) you added cannot be brought back."}
        let paths=Dictionary(files.map{($0.copy,Set($0.files.map(\.path)))},uniquingKeysWith:{$0.union($1)})
        return AppQuestion(title:"Delete \(title)?",message:words,answers:[
            .init(title:"Delete",detail:entries.isEmpty ? kept : "The untouched copies of whole saves are deleted permanently, too"+self.words(lost),final:true) {[weak self] in self?.deleteFiles(paths,and:ids,lost)}])
    }
    /// The job a save is waiting for, to take it out of the line.
    func waitingJob(of entry:SaveEntry)->WorkItem? {items.first{!$0.isDone && family(of:$0)==entry.id}}
    func export(_ entry:SaveEntry,_ kind:LibrarySave.Kind) {
        switch kind {
        case .original:if let copy=entry.original {exportOriginals([copy.id],name:entry.slot)}
        case .decrypted:if let copy=entry.editable {exportDecrypted([copy.id],name:entry.title)}
        case .encrypted:if let copy=entry.result {exportResult(copy.id)}
        }
    }
    func exportResult(_ id:UUID) {
        guard let source=resultFile(id) else{return}
        Task {
            await offer {folder in
                let file=folder.appendingPathComponent(source.lastPathComponent)
                try await aside(.userInitiated) {try FileManager.default.copyItem(at:source,to:file)}
                return file
            }
        }
    }
}

/// What can be done with one file inside a decrypted save. Tapping it opens the editor.
struct FileMenu:View {
    @ObservedObject var model:Model
    let file:SaveFile
    let copy:UUID
    let actions:PadActions
    private var blocked:Bool {model.isLocked(copy)}
    var body:some View {
        if file.state == .removed {
            MenuLine("Put Back",symbol:"arrow.uturn.backward") {model.undoFile(file.path,of:copy)}.disabled(blocked)
        } else {
            Section {
                MenuLine("Show in Files",symbol:"folder") {model.showInFiles([copy])}
                MenuLine("Export",symbol:"square.and.arrow.up") {model.exportFile(file.path,of:copy)}
            }
            Section {
                MenuLine("Replace",symbol:"arrow.left.arrow.right") {actions.replace(copy,file)}.disabled(blocked)
                if file.state != .same {MenuLine("Undo Changes",symbol:"arrow.uturn.backward") {model.undoFile(file.path,of:copy)}.disabled(blocked)}
            }
            Section {
                MenuLine("Delete",symbol:"trash",role:.destructive) {actions.ask(model.question(deleting:file,of:copy))}.disabled(blocked)
            }
        }
    }
}
/// The rare facts about a save, away from the everyday page.
struct SaveFacts:View {
    @AppStorage("privacyMode") private var privacyMode=false
    @ObservedObject var model:Model
    let entry:SaveEntry
    let look:PadLook
    let close:()->Void
    @State private var name=""
    private func keep() {
        let text=name.trimmingCharacters(in:.whitespacesAndNewlines),own=model.library.gameName(entry.id) ?? ""
        // Its own name needs no other.
        if text != (model.library.label(entry.id) ?? own) {model.library.setLabel(text==own ? "" : text,for:entry.id)}
    }
    private func fact(_ name:LocalizedStringKey,_ value:String)->some View {
        HStack {
            Text(name).foregroundStyle(.secondary);Spacer(minLength:12);Text(verbatim:value).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
        }.font(.callout).frame(minHeight:48).overlay(alignment:.bottom) {Rectangle().fill(look.line).frame(height:1)}
    }
    /// Whose save it is, as the decrypted files say.
    @ViewBuilder private func account(_ id:String)->some View {
        if let saved=model.accounts.accounts.first(where:{$0.accountID.lowercased()==id.lowercased()}) {fact("PSN Account",saved.name)}
        fact("Account ID",id)
    }
    var body:some View {
        VStack(spacing:0) {
            WindowTitle(title:"Details",close:close) {EmptyView()}
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    Text("Name").font(.footnote.weight(.medium)).foregroundStyle(.secondary).accessibilityHidden(true)
                    HStack(spacing:10) {
                        TextField("Name",text:$name).font(.body.weight(.medium)).autocorrectionDisabled().submitLabel(.done).onSubmit(keep)
                        Image(systemName:"pencil").font(.system(size:15)).foregroundStyle(.secondary).accessibilityHidden(true)
                    }.padding(.horizontal,16).frame(minHeight:48).background(RoundedRectangle(cornerRadius:Corner.row).fill(look.soft)).padding(.top,8)
                    Text("Only changes the name in this app. The save itself is not touched.").font(.footnote).foregroundStyle(.secondary).padding(.top,8).padding(.bottom,10)
                    fact("Game",entry.game)
                    if entry.gameID != "imported" {fact("Game ID",entry.gameID)}
                    if let own=GameRegions.shared.owner(of:entry.gameID) {fact("Your Version",own)}
                    fact("Last Saved",model.when(entry.saved))
                    fact("Added Here",model.when(entry.downloaded))
                    fact("Size",model.size(entry.bytes))
                    fact("Name on the PS5",entry.slot)
                    if !privacyMode && !entry.owner.isEmpty {fact("PS5 user",entry.owner)}
                    if !privacyMode,let copy=entry.editable,let id=model.items.first(where:{$0.id==copy.id})?.owner {account(id)}
                }.padding(.horizontal,26).padding(.bottom,26)
            }
        }.background(look.raised.ignoresSafeArea()).modifier(WindowSize())
        .onAppear {name=entry.title}.onDisappear(perform:keep)
    }
}
