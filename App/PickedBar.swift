import SwiftUI
import GarlicCore

/// Several saves at once. One button says what it does next, and why it cannot.
struct PickedBar:View {
    @ObservedObject var model:Model
    let entries:[SaveEntry]
    /// Single files of other saves.
    var files:[(entry:SaveEntry,files:[SaveFile])]=[]
    /// Every game on the page.
    let games:[GameEntries]
    /// On the page of one game nobody has to be told that it is one.
    var here=false
    let look:PadLook
    let actions:PadActions
    /// Two rows, with icons for words.
    let narrow:Bool
    let done:()->Void

    /// The ticked saves of one game.
    private struct Pick {
        let game:GameEntries
        let entries:[SaveEntry]
        /// The one copy of the game all of them are in.
        var version:GameVersion? {
            let ids=Set(entries.map(\.id)),found=game.versions.filter{version in version.entries.contains{ids.contains($0.id)}}
            return found.count==1 ? found[0] : nil
        }
        /// The PS5 takes the saves of a copy together, so the others go, too.
        var isPart:Bool {version.map{$0.entries.count>entries.count} ?? false}
        var isNewest:Bool {Set(entries.map(\.id))==Set(game.tops.map(\.id))}
    }
    private var picks:[Pick] {
        let ids=Set(entries.map(\.id))
        return games.compactMap {game in
            let mine=game.entries.filter{ids.contains($0.id)}
            return mine.isEmpty ? nil : Pick(game:game,entries:mine)
        }
    }

    // MARK: What comes next

    private var locked:Set<UUID> {Set(entries.filter{$0.step == .decrypt}.compactMap(\.original).filter{$0.blocked==nil}.map(\.id))}
    /// Work that is not on the PS5 yet goes first. Encrypting is part of the upload.
    private func uploads(_ locked:Set<UUID>)->Bool {locked.isEmpty || entries.contains(where:\.waiting)}
    private var decryptObstacle:String? {
        if !model.signedIn {return "Sign in to GarlicSaves to decrypt them."}
        return model.canDecrypt ? nil : "The list of your saves could not be read."
    }
    private func uploadObstacle(_ picks:[Pick])->String? {
        if model.isLocked(entries) {return "Wait until the jobs of these saves are done."}
        return picks.count>1 && picks.contains{!GameID.isPS5($0.game.id)} ? "The game of some saves is unknown. Upload those one at a time." : nil
    }
    private func upload(_ picks:[Pick]) {
        var choice=SendChoice()
        for pick in picks {
            choice.games.append(pick.game.id)
            choice.ticked[pick.game.id]=Set(pick.entries.map(\.id))
            if let version=pick.version {
                choice.versions[pick.game.id]=version.id
                choice.back[pick.game.id]=model.left(pick.game,version,choice.ticked[pick.game.id])
            }
        }
        actions.send(choice)
        done()
    }

    // MARK: Words

    private var fileCount:Int {files.reduce(0){$0+$1.files.count}}
    private func count(_ picks:[Pick])->String {
        let saves=entries.count==1 ? "1 save" : "\(entries.count) saves",files=fileCount==1 ? "1 file" : "\(fileCount) files"
        if fileCount>0 {return entries.isEmpty ? files : saves+", "+files}
        if entries.isEmpty {return "Nothing selected"}
        return here ? saves : (picks.count==1 ? "1 game, " : "\(picks.count) games, ")+saves
    }
    /// The PS5 takes all saves of a copy, so the ones without a tick go as it made them.
    private func company(_ picks:[Pick])->String? {
        guard picks.contains(where:\.isPart) else{return nil}
        var edited=0,others=0
        for pick in picks {
            guard let version=pick.version else{return nil}
            let parts=model.sendSet(pick.game,version,back:model.left(pick.game,version,Set(pick.entries.map(\.id))) ?? []).parts
            let changed=parts.filter{$0.state != .untouched}.count
            edited+=changed;others+=parts.count-changed
        }
        if edited==0 {return others==1 ? "1 save, unchanged" : "All \(others) saves are unchanged"}
        let words=edited==1 ? "1 save with your edits" : "\(edited) saves with your edits"
        return others==0 ? words : words+(others==1 ? ", the other one is unchanged" : ", the other \(others) are unchanged")
    }
    private func detail(_ picks:[Pick],_ locked:Set<UUID>)->String {
        if fileCount>0 {return "Upload and Decrypt take whole saves only"}
        guard !entries.isEmpty else{return here ? "Tap what you want to select." : "Tick the games you want."}
        if let obstacle=uploads(locked) ? uploadObstacle(picks) : decryptObstacle {return obstacle}
        if uploads(locked),let company=company(picks) {return company}
        let size=model.size(entries.reduce(Int64(0)){$0+$1.bytes}),edited=entries.filter{$0.step == .encrypt}.count
        let words:String
        if uploads(locked),picks.contains(where:\.isPart) {words=picks.count==1 ? "All saves of a game go to the PS5 together" : "All saves of each game go to the PS5 together"}
        else if edited>0 {words="\(edited) edited"}
        else if locked.count==entries.count {words=entries.count==1 ? "Still encrypted" : "All still encrypted"}
        else if picks.allSatisfy(\.isNewest) {words=picks.count==1 ? "The newest saves" : "The newest saves of each game"}
        else {words=locked.isEmpty ? "Decrypted" : "\(locked.count) still encrypted"}
        return words+", "+size
    }

    // MARK: Buttons

    @ViewBuilder private func mark(_ name:LocalizedStringKey,_ symbol:String)->some View {
        if narrow {
            Image(systemName:symbol).font(.system(size:17,weight:.regular)).frame(width:44,height:44).contentShape(Rectangle()).accessibilityLabel(Text(name))
        } else {
            Text(name).font(.subheadline.weight(.medium)).frame(minHeight:44).contentShape(Rectangle())
        }
    }
    private func tool(_ name:LocalizedStringKey,_ symbol:String,off:Bool,_ action:@escaping ()->Void)->some View {
        Button(action:action) {mark(name,symbol)}.buttonStyle(.plain).foregroundStyle(off ? Color.secondary : Color.primary).disabled(off)
    }
    private var export:some View {
        PanelButton(look:look,lines:{
            let originals=Set(entries.compactMap{$0.original?.id}),copies=entries.compactMap{$0.editable?.id}
            return [PanelLine("Originals from PS5 (\(originals.count))",off:originals.isEmpty ? "" : nil) {model.exportOriginals(originals,name:"Saves")},
                    PanelLine("Decrypted Files (\(copies.count))",off:copies.isEmpty ? "" : nil) {model.exportDecrypted(copies,name:"Saves")}]
        }) {_ in mark("Export","square.and.arrow.up")}.foregroundStyle(Color.primary)
    }
    private func decrypts(_ locked:Set<UUID>)->LocalizedStringKey {locked.count==1 ? "Decrypt 1 Save" : "Decrypt \(locked.count) Saves"}
    private func exportFiles() {
        let some=files.compactMap {(entry:SaveEntry,files:[SaveFile])->(copy:UUID,paths:Set<String>?)? in entry.editable.map{($0.id,Set(files.map(\.path)))}}
        let whole=entries.compactMap {(entry:SaveEntry)->(copy:UUID,paths:Set<String>?)? in entry.editable.map{($0.id,nil)}}
        model.exportFiles(some+whole,and:entries.filter{$0.editable==nil}.compactMap{$0.original?.id},name:files[0].entry.title)
    }
    @ViewBuilder private func tools(_ picks:[Pick],_ locked:Set<UUID>)->some View {
        if fileCount>0 {
            let off=files.contains{model.isLocked([$0.entry])}
            tool("Delete","trash",off:off || !entries.isEmpty && !model.canDelete(entries)) {
                actions.ask(model.question(deleting:files.compactMap{one in one.entry.editable.map{($0.id,one.files)}},and:entries))
            }
            tool("Export","square.and.arrow.up",off:false,exportFiles)
        } else if !entries.isEmpty {
            tool("Delete","trash",off:!model.canDelete(entries)) {actions.ask(model.question(deleting:entries,named:entries.count==1 ? "1 save" : "\(entries.count) saves"))}
            export
            // The other thing that could be done with them.
            if !uploads(locked) {tool("Upload","arrow.up.to.line",off:uploadObstacle(picks) != nil) {upload(picks)}}
            else if !locked.isEmpty {tool(decrypts(locked),"lock.open",off:decryptObstacle != nil) {model.decrypt(locked);done()}}
        }
    }
    @ViewBuilder private func next(_ picks:[Pick],_ locked:Set<UUID>)->some View {
        if fileCount>0 {EmptyView()}
        else if uploads(locked) {
            PillButton(title:"Upload to PS5",look:look,style:.filled,wide:narrow) {upload(picks)}.disabled(entries.isEmpty || uploadObstacle(picks) != nil)
        } else {
            PillButton(title:decrypts(locked),look:look,style:.filled,wide:narrow) {model.decrypt(locked);done()}.disabled(decryptObstacle != nil)
        }
    }
    var body:some View {
        let picks=picks,locked=locked
        let words=VStack(alignment:.leading,spacing:3) {
            Text(verbatim:count(picks)).font(.callout.weight(.medium)).monospacedDigit()
            Text(verbatim:detail(picks,locked)).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
        }
        Group {
            if narrow {
                VStack(spacing:10) {
                    HStack(spacing:0) {words;Spacer(minLength:8);tools(picks,locked)}.frame(minHeight:44)
                    next(picks,locked)
                }.padding(.horizontal,20).padding(.vertical,12)
            } else {
                HStack(spacing:24) {words;Spacer(minLength:0);tools(picks,locked);next(picks,locked).fixedSize()}.padding(.horizontal,32)
            }
        }
        .frame(minHeight:76).background(look.raised.ignoresSafeArea(edges:[.horizontal,.bottom]))
        .overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}
    }
}
