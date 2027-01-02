import SwiftUI
import GarlicCore

/// The dates somebody opened or closed. Without that, the current saves are open and earlier copies are closed.
struct OpenDates {
    private static let key="openDates"
    /// By version, whether it is open. The ones that were touched last are at the end.
    private var said:[(id:String,open:Bool)]
    init() {
        said=(UserDefaults.standard.stringArray(forKey:Self.key) ?? []).map {($0.dropFirst().description,$0.hasPrefix("+"))}
    }
    /// - Parameter anyway: whether it is open as long as nobody said anything.
    func isOpen(_ id:String,anyway:Bool)->Bool {said.last{$0.id==id}?.open ?? anyway}
    mutating func turn(_ id:String,open:Bool) {
        said=Array((said.filter{$0.id != id}+[(id,open)]).suffix(300))
        UserDefaults.standard.set(said.map{($0.open ? "+" : "-")+$0.id},forKey:Self.key)
    }
}

/// One game: its saves by the day they came here. A tap on a save opens it, and its files have a page of their own.
struct GamePage:View {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    @ObservedObject var editors:EditorStore
    let gameID:String
    let look:PadLook
    let style:LibraryStyle
    let actions:PadActions
    let flight:CoverFlight
    @State private var picking=false
    @State private var picks=GamePicks()
    /// The save whose files are shown.
    @State private var opened:UUID?
    @State private var search=""
    @FocusState private var searching:Bool
    @State private var measured:CGSize?
    /// Right from the first moment, so that nothing moves while the page comes.
    private var room:CGSize {measured ?? (flight.window.width>0 ? flight.window : CGSize(width:1000,height:700))}
    private var padding:CGFloat {room.width<700 ? 20 : 40}
    private var narrow:Bool {room.width<560}
    /// The buttons of the game stand below its name.
    private var below:Bool {room.width<900}
    private var looking:Bool {!search.trimmingCharacters(in:.whitespaces).isEmpty}

    // MARK: Getting ready

    private func version(of entry:SaveEntry,_ game:GameEntries)->GameVersion? {game.versions.first{$0.entries.contains{$0.id==entry.id}}}
    private func isOpen(_ version:GameVersion,_ game:GameEntries)->Bool {
        library.dates.isOpen(version.id,anyway:version.latest || version.entries.contains{$0.id==library.chosen[gameID]})
    }
    /// Lists the files of the saves that can be seen, and finds out what the newest ones are about.
    private func read() {
        guard let game=model.gameEntries().first(where:{$0.id==gameID}) else{return}
        let all=(game.current+game.earlier).filter{searching || looking || isOpen($0,game)}.flatMap(\.entries).filter{$0.editable != nil}
        var wanted:[(file:SaveFile,entry:SaveEntry)]=[]
        for entry in all {
            guard let copy=entry.editable?.id else{continue}
            if library.files[copy]==nil {model.listFiles(copy);continue}
            let files=library.present(copy)
            if searching || looking {wanted+=files.map{($0,entry)}} else if let file=editors.newest(files,of:entry) {wanted.append((file,entry))}
        }
        if !wanted.isEmpty {editors.look(wanted,model:model)}
    }

    // MARK: Top

    private var back:some View {
        Button {actions.go(.games)} label:{
            HStack(spacing:7) {
                Image(systemName:"chevron.left").font(.system(size:15,weight:.medium))
                Text("Games").font(.callout).lineLimit(1)
            }.foregroundStyle(.secondary).padding(.trailing,12).frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).keyboardShortcut("[",modifiers:.command).fixedSize()
    }
    /// The PS5, the activity and the settings, as on every page. The rest is about this game.
    private var top:some View {
        HStack(spacing:6) {
            back
            Spacer(minLength:0)
            ViewThatFits(in:.horizontal) {
                TopButtons(model:model,look:look,actions:actions,own:true)
                TopButtons(model:model,look:look,actions:actions,console:.icon,own:true)
                TopButtons(model:model,look:look,actions:actions,console:.none,packed:true,own:true)
            }
        }
    }
    private func facts(_ game:GameEntries)->some View {
        let count=game.tops.count,earlier=game.entries.count-count,saved=model.when(game.saved,inside:true)
        // The same number as in the list of games. Earlier copies of the same saves count for themselves.
        var text=count==1 ? "1 save" : "\(count) saves"
        if earlier>0 && !narrow {text+=earlier==1 ? ", 1 earlier copy" : ", \(earlier) earlier copies"}
        text+=", "+model.size(model.room(game))
        if !narrow && !saved.isEmpty {text+=", last saved "+saved}
        return Text(verbatim:text)
    }
    /// What is not on the PS5 yet. Nil when nothing is left to do.
    private func missing(_ game:GameEntries)->String? {
        let waiting=game.waiting,files=waiting.filter{$0.step == .encrypt && !$0.new}.reduce(0){$0+max(1,$1.changes)}
        guard !waiting.isEmpty else{return nil}
        if files>0 {return files==1 ? "1 file changed, not on your PS5 yet" : "\(files) files changed, not on your PS5 yet"}
        return waiting.count==1 ? "1 save is not on your PS5 yet" : "\(waiting.count) saves are not on your PS5 yet"
    }
    private func names(_ game:GameEntries)->some View {
        VStack(alignment:.leading,spacing:5) {
            Text(verbatim:game.name).font(.system(narrow ? .title3 : .title2,weight:.semibold)).lineLimit(2).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
            Group {
                if let missing=missing(game) {Text(verbatim:missing).foregroundStyle(look.accent)}
                else if GameBadge.shows(game.id) {
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:0) {GameBadge(id:game.id);Text(verbatim:", ");facts(game)}
                        VStack(alignment:.leading,spacing:4) {GameBadge(id:game.id);facts(game)}
                    }
                } else {facts(game)}
            }.font(.subheadline).foregroundStyle(.secondary)
        }
    }
    private func pill(_ title:LocalizedStringKey,_ open:Bool,wide:Bool)->some View {
        HStack(spacing:8) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
            Image(systemName:"chevron.down").font(.system(size:11,weight:.semibold)).foregroundStyle(Color.secondary)
        }.padding(.horizontal,18).frame(maxWidth:wide ? .infinity : nil,minHeight:ButtonHeight.normal).background(Capsule().fill(open ? Color.primary.opacity(0.18) : look.soft)).contentShape(Capsule())
            .accessibilityElement(children:.ignore).accessibilityLabel(Text(title))
    }
    @ViewBuilder private func buttons(_ game:GameEntries)->some View {
        if picking {
            let all=Set(game.entries.map(\.id)),full=picks.saves.isSuperset(of:all)
            HStack(spacing:10) {
                if opened==nil {PillButton(title:full ? "Select None" : "Select All",look:look,style:.plain) {picks=GamePicks();if !full {picks.turn(all)}}.padding(.horizontal,6)}
                PillButton(title:"Done",look:look) {stopPicking()}
            }
        } else {
            let left=missing(game) != nil
            // Gold only when there is something the PS5 does not have.
            let upload=PillButton(title:"Upload to PS5",look:look,style:left ? .filled : .soft,wide:below) {actions.send(SendChoice(game.id))}
            VStack(spacing:10) {
                HStack(spacing:10) {
                    PanelButton(look:look,lines:{getLines(model,actions)}) {pill("Get Saves",$0,wide:narrow)}.fixedSize(horizontal:!narrow,vertical:true)
                    PanelButton(look:look,lines:{gameLines(model,game,actions) {opened=nil;picking=true;picks=GamePicks()}}) {pill("Manage",$0,wide:narrow)}.fixedSize(horizontal:!narrow,vertical:true)
                    if !narrow {upload}
                }
                if narrow {upload}
            }
        }
    }
    private func header(_ game:GameEntries)->some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:narrow ? 14 : 18) {
                CoverPicture(titleID:game.id,accent:look.accent,enabled:look.covers,width:56,height:70,corner:Corner.small,picture:library.pictures[game.id])
                    .flies(flight,game.id).onGeometryChange(for:CGRect.self) {space in space.frame(in:.global)} action:{place in flight.stands(game.id,at:place)}
                    .onDisappear {flight.stands(game.id,at:nil)}
                names(game)
                Spacer(minLength:0)
                if !below {buttons(game).fixedSize().layoutPriority(1)}
            }
            if below {buttons(game)}
        }
        .padding(14).padding(.trailing,narrow ? 0 : 6).background(RoundedRectangle(cornerRadius:Corner.card).fill(look.raised))
    }
    private func stopPicking() {picking=false;picks=GamePicks()}

    // MARK: The saves by date

    private func tick(_ ids:Set<UUID>,_ name:String,height:CGFloat=44)->some View {
        SaveTickButton(state:picks.state(ids),name:name,look:look,height:height) {picks.turn(ids)}
    }
    private func dots(_ name:String,_ lines:@escaping ()->[PanelLine])->some View {
        PanelButton(look:look,lines:lines) {open in
            DotsLabel().background(Circle().fill(open ? Color.primary.opacity(0.18) : look.soft)).contentShape(Circle())
        }.accessibilityLabel(Text(verbatim:"More for "+name))
    }
    private var line:some View {Rectangle().fill(look.line).frame(height:1)}
    private func dayRow(_ version:GameVersion,_ game:GameEntries,open:Bool)->some View {
        let name=model.moment(version.date),ids=Set(version.entries.map(\.id)),origin=model.origin(of:version,user:game.shared),count=version.entries.count,edited=version.edited
        let words=[origin,count==1 ? "1 save" : "\(count) saves"].compactMap{$0}.joined(separator:", ")
        let inside=Text(verbatim:words).foregroundStyle(.secondary)+Text(verbatim:edited>0 ? ", \(edited) edited" : "").foregroundStyle(look.accent)
        func turn() {withAnimation(Motion.glide) {library.dates.turn(version.id,open:!open)};read()}
        return HStack(spacing:14) {
            HStack(spacing:14) {
                Image(systemName:"chevron.right").font(.system(size:13,weight:.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0)).frame(width:14).accessibilityHidden(true)
                if picking {tick(ids,name)}
                if narrow {
                    VStack(alignment:.leading,spacing:3) {Text(verbatim:name).font(.callout.weight(.semibold));inside.font(.footnote)}
                } else {Text(verbatim:name).font(.callout.weight(.semibold)).layoutPriority(1);inside.font(.subheadline)}
                Spacer(minLength:8)
                if !narrow {Text(verbatim:model.size(version.bytes)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()}
            }.lineLimit(1).frame(minHeight:60).contentShape(Rectangle()).onTapGesture(perform:turn)
                .accessibilityElement(children:picking ? .contain : .combine).accessibilityAddTraits([.isHeader,.isButton]).accessibilityValue(Text(LocalizedStringKey(open ? "Open" : "Closed"))).accessibilityAction {turn()}
            if !picking {dots(name) {dayLines(model,version,actions)}}
        }.padding(.leading,22).padding(.trailing,16).overlay(alignment:.top) {line}
    }
    /// What the newest file is about, and what was done with the save.
    private func about(_ entry:SaveEntry,_ work:EntryWork?)->Text {
        guard let copy=entry.editable else{return Text(entry.step == .decrypt ? "This save is encrypted" : entry.step == .done ? "Uploaded to PS5" : "Encrypted, ready to upload")}
        let summary=editors.newest(library.present(copy.id),of:entry).flatMap{editors.summary($0,of:entry)}
        let words=summary.map{$0.detail.isEmpty ? $0.name : $0.name+", "+$0.detail} ?? "Decrypted, "+model.size(entry.bytes)
        switch entry.step {
        case .encrypt where entry.new:return Text(verbatim:words)+Text(verbatim:", not on your PS5 yet").foregroundStyle(look.accent)
        case .encrypt:return Text(verbatim:words)+Text(verbatim:entry.changes==1 ? ", 1 file changed" : ", \(entry.changes) files changed").foregroundStyle(look.accent)
        case .upload:return Text(verbatim:words)+Text(verbatim:", ready to upload").foregroundStyle(look.accent)
        case .done:return Text(verbatim:words+", uploaded to PS5")
        case .decrypt,.edit:return Text(verbatim:words)
        }
    }
    private func showFiles(_ entry:SaveEntry) {
        stopPicking();search="";searching=false;library.chosen[gameID]=entry.id
        if let copy=entry.editable?.id {model.listFiles(copy)}
        opened=entry.id
    }
    private func menu(_ entry:SaveEntry,_ version:GameVersion,_ work:EntryWork?,files:Bool=true)->[PanelLine] {
        if let work {return workLines(model,entry,work,actions)}
        return saveLines(model,entry,version,actions,files:files ? {showFiles(entry)} : nil)
    }
    private func saveRow(_ entry:SaveEntry,_ version:GameVersion,_ work:EntryWork?)->some View {
        HStack(spacing:14) {
            HStack(spacing:14) {
                if picking {tick([entry.id],entry.title,height:66)} else {LockMark(open:entry.editable != nil)}
                VStack(alignment:.leading,spacing:4) {
                    HStack(spacing:10) {
                        Text(verbatim:entry.title).font(.callout.weight(.medium)).truncationMode(.middle)
                        if entry.isBackup {BackupTag(look:look)}
                    }
                    Group {
                        if let work {EntryStatus(model:model,progress:model.workProgress,entry:entry,work:work)} else {about(entry,work)}
                    }.font(.subheadline).foregroundStyle(.secondary)
                }.lineLimit(narrow ? 3 : 1).padding(.vertical,narrow ? 8 : 0)
                Spacer(minLength:0)
                if !picking,entry.editable != nil {Image(systemName:"chevron.right").font(.system(size:13,weight:.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)}
            }.frame(minHeight:66).contentShape(Rectangle())
                .onTapGesture {if picking {picks.turn([entry.id])} else {library.chosen[gameID]=entry.id;actions.open(entry,nil)}}
                .accessibilityElement(children:picking ? .contain : .combine).accessibilityAddTraits(.isButton)
            if !picking {dots(entry.title) {menu(entry,version,work)}}
        }
        .padding(.trailing,16).overlay(alignment:.top) {line}.padding(.leading,narrow ? 30 : 50)
        .onDrag {model.dragItem(entry.newest)}
        .contextMenu {if !picking {PanelMenuLines(lines:menu(entry,version,work))}}
    }
    private func tree(_ game:GameEntries,_ work:[UUID:EntryWork])->some View {
        List {
            if game.versions.count>1 {
                Text("Every time you get your saves, the app keeps the ones from before.").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal,22).frame(minHeight:54).plainRow(0)
            }
            ForEach(game.current+game.earlier) {version in
                let open=isOpen(version,game)
                dayRow(version,game,open:open).modifier(SwipedRow(swipes:picking ? nil : RowSwipes(version,model:model,actions:actions))).plainRow(0)
                ForEach(open ? version.ordered : []) {entry in
                    saveRow(entry,version,work[entry.id]).modifier(SwipedRow(swipes:picking || work[entry.id] != nil ? nil : RowSwipes(entry,model:model,actions:actions) {showFiles(entry)})).plainRow(0)
                }
            }
        }
        .modifier(PlainRows()).refreshable {await model.lookAgain()}
        .modifier(PanelCard(look:look)).accessibilityElement(children:.contain).accessibilityLabel(Text("Saves by date"))
    }

    // MARK: Searching

    private struct Found:Identifiable {
        let file:SaveFile
        let entry:SaveEntry
        let date:Date
        let summary:FileSummary?
        var id:String {entry.id.uuidString+file.path}
    }
    /// Every file that matches, whatever date it came with. The same file in several copies of a save is there once.
    private func found(_ game:GameEntries)->[Found] {
        var known=Set<String>(),list:[Found]=[]
        for version in game.current+game.earlier {
            for entry in version.ordered {
                guard let copy=entry.editable?.id else{continue}
                for file in library.present(copy) {
                    let summary=editors.summary(file,of:entry)
                    guard WordSearch.finds(search,in:[file.name,summary?.name ?? "",summary?.detail ?? "",entry.title]) else{continue}
                    if file.state == .same,let date=file.date,!known.insert([entry.slot,file.path,String(file.bytes),String(date.timeIntervalSince1970)].joined(separator:"|")).inserted {continue}
                    list.append(Found(file:file,entry:entry,date:file.date ?? entry.saved,summary:summary))
                }
            }
        }
        return list.sorted{$0.date==$1.date ? $0.file.path.localizedStandardCompare($1.file.path) == .orderedDescending : $0.date>$1.date}
    }
    private func foundRow(_ one:Found)->some View {
        Button {searching=false;actions.open(one.entry,one.file.path)} label:{
            HStack(spacing:14) {
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:one.summary?.name ?? one.file.name).font(.callout.weight(.medium)).foregroundStyle(Color.primary).truncationMode(.middle)
                    Text(verbatim:([one.summary?.detail,one.entry.title,model.when(one.date,inside:true)].compactMap{$0}.filter{!$0.isEmpty}).joined(separator:", ")).font(.subheadline).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer(minLength:0)
                FileState(file:one.file,look:look).font(.subheadline.weight(.medium))
                if !narrow,one.summary != nil {Text(verbatim:one.file.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth:160,alignment:.leading)}
                Image(systemName:"chevron.right").font(.system(size:13,weight:.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }.padding(.horizontal,22).frame(minHeight:64).contentShape(Rectangle())
        }.buttonStyle(.plain).overlay(alignment:.top) {line}
    }
    private func results(_ game:GameEntries)->some View {
        let list=found(game),waiting=editors.isReading || game.entries.contains{$0.editable.map{library.files[$0.id]==nil && !library.missing.contains($0.id)} ?? false}
        return List {
            Text(verbatim:list.isEmpty ? waiting ? "Searching…" : "Nothing found" : list.count==1 ? "1 file" : "\(list.count) files").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal,22).frame(minHeight:54).plainRow(0)
            ForEach(list.prefix(400)) {foundRow($0).plainRow(0)}
            if game.entries.contains(where:{$0.editable==nil}) {ListHint(text:"Encrypted saves can’t be searched until you decrypt them.").plainRow(20)}
        }.modifier(PlainRows()).scrollDismissesKeyboard(.immediately).modifier(PanelCard(look:look))
    }

    // MARK: Page

    /// The ticked files that are still there, by save.
    private func pickedFiles(_ game:GameEntries?)->[(entry:SaveEntry,files:[SaveFile])] {
        (game?.entries ?? []).compactMap {entry in
            guard let paths=picks.files[entry.id],let copy=entry.editable else{return nil}
            let files=library.present(copy.id).filter{paths.contains($0.path)}
            return files.isEmpty ? nil : (entry,files)
        }
    }
    private func content(_ game:GameEntries)->some View {
        let entry=opened.flatMap{id in game.entries.first{$0.id==id && $0.editable != nil}},work=model.entryWork()
        return VStack(spacing:12) {
            // With the keyboard there is no room for everything.
            if !(searching && room.height<640) {header(game)}
            HStack(spacing:12) {
                if entry != nil {
                    Button {opened=nil;search="";stopPicking()} label:{
                        HStack(spacing:6) {
                            Image(systemName:"chevron.left").font(.system(size:14,weight:.medium))
                            Text("All Saves").font(.subheadline.weight(.medium)).lineLimit(1)
                        }.foregroundStyle(Color.primary).padding(.leading,14).padding(.trailing,20).frame(minHeight:44).background(Capsule().fill(look.raised)).contentShape(Capsule())
                    }.buttonStyle(.plain).hoverEffect(.highlight)
                }
                SearchField(text:$search,focus:$searching,look:look,hint:entry != nil ? "Search the files of this save" : "Search all saves of this game",height:44)
            }
            if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions,here:game.id).transition(Motion.card)}
            if let entry,let version=version(of:entry,game) {
                FilesPanel(model:model,library:library,entry:entry,date:model.moment(version.date),work:work[entry.id],search:search,look:look,actions:actions,picks:picking ? $picks : nil,
                           menu:{menu(entry,version,work[entry.id],files:false)},select:{picking=true;picks=GamePicks()}) {searching=false}
            } else if looking {results(game)} else {tree(game,work)}
        }.padding(.horizontal,padding).padding(.top,8).padding(.bottom,picking ? 12 : 16)
            .animation(Motion.glide,value:PadNotices.shown(model))
    }
    var body:some View {
        let game=model.gameEntries().first{$0.id==gameID}
        VStack(spacing:0) {
            VStack(spacing:0) {
                top.padding(.horizontal,padding).padding(.top,14).padding(.bottom,4)
                if let game {content(game)}
                else {
                    ContentUnavailableView {Label("No saves for this game",systemImage:"gamecontroller")} actions:{
                        PillButton(title:"Import from PS5",look:look,style:.filled,action:actions.download).disabled(model.importObstacle != nil)
                    }.frame(maxHeight:.infinity)
                }
            }
            VStack(spacing:0) {
                if picking {PickedBar(model:model,entries:(game?.entries ?? []).filter{picks.saves.contains($0.id)},files:pickedFiles(game),games:game.map{[$0]} ?? [],here:true,look:look,actions:actions,narrow:narrow,done:stopPicking).transition(Motion.bar)}
            }.comes(picking)
        }
        // The size of the window, also when something in it is wider for a moment.
        .frame(minWidth:0,maxWidth:.infinity)
        .onGeometryChange(for:CGSize.self) {space in space.size} action:{value in measured=value}
        .task {
            read()
            await model.forgetRemovedFolders();model.refreshLibrary()
            // Looks for an editor of this game, so the saves can say what they are about.
            _=await editors.prepare(gameID)
            read()
        }
        .background {Button("Search") {searching=true}.keyboardShortcut("f",modifiers:.command).opacity(0).accessibilityHidden(true).allowsHitTesting(false)}
        .onChange(of:model.asked) {_,_ in picks=GamePicks()}
        .onChange(of:searching || looking) {_,_ in read()}
        // The editor can come later, such as after a time without internet.
        .onChange(of:editors.info(for:gameID)) {_,_ in read()}
        .onReceive(library.$files.debounce(for:.milliseconds(250),scheduler:RunLoop.main)) {_ in read()}
        .onChange(of:model.finishedWork) {_,_ in read()}
    }
}
/// A part of a page with its own corners.
struct PanelCard:ViewModifier {
    let look:PadLook
    func body(content:Content)->some View {
        content.background(look.raised).clipShape(RoundedRectangle(cornerRadius:Corner.card))
    }
}

/// All files of one save.
private struct FilesPanel:View {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    let entry:SaveEntry
    /// When it came here.
    let date:String
    let work:EntryWork?
    let search:String
    let look:PadLook
    let actions:PadActions
    /// What is ticked while somebody selects.
    let picks:Binding<GamePicks>?
    let menu:()->[PanelLine]
    let select:()->Void
    /// Called before a file opens, so the keyboard does not come back afterwards.
    let leaving:()->Void
    @AppStorage("gamePageOrder") private var order=SaveOrder.saved
    @AppStorage("gamePageTurned") private var turned=false
    @State private var width:CGFloat=700
    /// There is room for the dates in a column.
    private var columns:Bool {width>=600}
    private static let dates:CGFloat=176,sizes:CGFloat=74
    private var looking:Bool {!search.trimmingCharacters(in:.whitespaces).isEmpty}

    // MARK: The save

    private var facts:String {
        let saved=model.when(entry.saved,inside:true),size=model.size(entry.bytes)
        return ([date,saved.isEmpty ? size : "last saved "+saved+", "+size]+[count].compactMap{$0}).joined(separator:", ")
    }
    /// How many files there are, were found or are selected. Nil while nobody can look inside.
    private var count:String? {
        guard let copy=entry.editable?.id,library.files[copy] != nil else{return nil}
        let all=library.present(copy).count
        if let picks=picks?.wrappedValue {
            if picks.saves.contains(entry.id) {return all==1 ? "the only file selected" : "all \(all) files selected"}
            if let some=picks.files[entry.id]?.count {return "\(some) of \(all) files selected"}
        }
        if looking {
            let found=library.found(search,in:copy).count
            return found==1 ? "1 file found" : "\(found) files found"
        }
        return all==1 ? "1 file" : "\(all) files"
    }
    private var names:some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:8) {
                Text(verbatim:entry.title).font(.headline).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                if entry.isBackup {BackupTag(look:look)}
            }
            Group {
                if entry.editable != nil,let work {EntryStatus(model:model,progress:model.workProgress,entry:entry,work:work)}
                else {Text(verbatim:facts)}
            }.font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
        }
    }
    private func pill(_ name:LocalizedStringKey)->some View {
        Text(name).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1).padding(.horizontal,16).frame(minHeight:44)
            .background(Capsule().fill(look.soft)).contentShape(Capsule())
    }
    private var buttons:some View {
        HStack(spacing:8) {
            if work != nil {PillButton(title:"Show Progress",look:look,action:actions.showWork)}
            else {
                if picks==nil,let copy=entry.editable {
                    Button {leaving();actions.newFiles(copy.id)} label:{pill("Add File")}.buttonStyle(.plain).hoverEffect(.highlight).disabled(model.isLocked(copy.id))
                }
                Button {leaving();actions.ask(model.exportQuestion(entry,actions))} label:{pill("Export")}.buttonStyle(.plain).hoverEffect(.highlight)
            }
            if picks==nil {
                PanelButton(look:look,lines:{[PanelLine("Select Files","","checkmark.circle") {select()}]+menu()}) {open in DotsLabel().background(Circle().fill(open ? Color.primary.opacity(0.18) : look.soft))}.accessibilityLabel(Text("More"))
            }
        }.fixedSize()
    }
    private var header:some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:12) {names.frame(minWidth:210,maxWidth:.infinity,alignment:.leading);buttons}
            VStack(alignment:.leading,spacing:12) {names;buttons}.frame(maxWidth:.infinity,alignment:.leading)
        }.padding(.leading,20).padding(.trailing,16).padding(.vertical,16)
    }

    // MARK: Its files

    private func choose(_ next:SaveOrder) {
        // The same one again turns the order around.
        if order==next {turned.toggle()} else {order=next;turned=false}
    }
    private func title(_ value:SaveOrder)->some View {
        Button {choose(value)} label:{
            HStack(spacing:4) {
                Text(value.title)
                if order==value {Image(systemName:turned ? "arrow.up" : "arrow.down").font(.system(size:10,weight:.semibold)).accessibilityHidden(true)}
            }.lineLimit(1).fixedSize().foregroundStyle(order==value ? Color.primary : Color.secondary).frame(minHeight:38).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint(Text("Sorts the files")).accessibilityAddTraits(order==value ? .isSelected : [])
    }
    private func tick(_ state:SaveTicks.State,_ name:String,_ paths:[String],_ copy:UUID,height:CGFloat)->some View {
        SaveTickButton(state:state,name:name,look:look,height:height) {turn(paths,copy)}
    }
    private func turn(_ paths:[String],_ copy:UUID) {picks?.wrappedValue.turn(paths,of:entry.id,all:library.present(copy).map(\.path))}
    /// - Parameter shown: what the circle in front takes, all files or those that a search found.
    private func titles(_ copy:UUID,_ shown:[String])->some View {
        HStack(spacing:12) {
            if let picks {tick(picks.wrappedValue.state(shown,of:entry.id),"All Files",shown,copy,height:38)}
            title(.name)
            Spacer(minLength:0)
            title(.saved).frame(width:columns ? Self.dates : nil,alignment:.leading)
            title(.size).frame(width:Self.sizes,alignment:.trailing)
        }.font(.footnote).padding(.horizontal,20)
    }
    private var line:some View {Rectangle().fill(look.line).frame(height:1).padding(.horizontal,20)}
    private func small(_ text:String)->some View {
        Text(verbatim:text).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    }
    /// When a file was saved, or nothing when nobody knows.
    private func day(_ file:SaveFile)->String {file.date.map{model.moment($0)} ?? ""}
    private func fileRow(_ file:SaveFile,_ copy:UUID,_ all:[SaveFile])->some View {
        let day=day(file),there=file.state != .removed,name=file.shown(among:all)
        return HStack(spacing:12) {
            if let picks {
                if there {tick(picks.wrappedValue.state([file.path],of:entry.id),name,[file.path],copy,height:columns ? 46 : 54)} else {Color.clear.frame(width:32,height:1)}
            }
            if picks==nil || columns {Image(systemName:"doc").font(.system(size:15)).foregroundStyle(.secondary).frame(width:18).accessibilityHidden(true)}
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:10) {
                    Text(verbatim:name).foregroundStyle(there ? Color.primary : Color.secondary).lineLimit(1).truncationMode(.middle)
                    if columns {FileState(file:file,look:look).lineLimit(1).layoutPriority(1)}
                }.font(.subheadline)
                // A long name needs the whole line.
                if !columns,!day.isEmpty || file.state != .same {
                    // Side by side when the whole date fits, or else below each other.
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:8) {
                            FileState(file:file,look:look)
                            if !day.isEmpty {Text(verbatim:day).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()}
                        }.lineLimit(1).fixedSize()
                        VStack(alignment:.leading,spacing:3) {
                            if file.state != .same {FileState(file:file,look:look).lineLimit(1)}
                            if !day.isEmpty {small(day)}
                        }
                    }.font(.footnote)
                }
            }
            Spacer(minLength:0)
            if columns {small(day).frame(width:Self.dates,alignment:.leading)}
            small(model.size(file.bytes)).frame(width:Self.sizes,alignment:.trailing)
        }
        .frame(minHeight:columns ? 46 : 54).contentShape(Rectangle())
        .onTapGesture {
            guard there else{return}
            if picks != nil {turn([file.path],copy)} else {leaving();actions.edit(copy,file)}
        }
        .accessibilityElement(children:picks==nil ? .combine : .contain).accessibilityAddTraits(.isButton)
        .contextMenu {if picks==nil {FileMenu(model:model,file:file,copy:copy,actions:actions)}}
    }
    private func systemRow(_ bytes:Int64)->some View {
        HStack(spacing:12) {
            Image(systemName:"folder").font(.system(size:15)).frame(width:18).accessibilityHidden(true)
            Text(columns ? "System files, needed by the PS5" : "System files").font(.subheadline).lineLimit(1)
            Spacer(minLength:0)
            small(model.size(bytes))
        }.foregroundStyle(.secondary).opacity(0.75).frame(minHeight:46)
    }
    @ViewBuilder private func files(_ copy:UUID)->some View {
        if let all=library.files[copy] {
            let shown=order.sorted(library.found(search,in:copy),turned:turned),system=looking ? [] : all.filter(\.system)
            line
            titles(copy,shown.filter{$0.state != .removed}.map(\.path))
            List {
                ForEach(shown,id:\.path) {file in
                    fileRow(file,copy,all).overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}
                        .modifier(SwipedRow(swipes:picks==nil ? RowSwipes(file,of:copy,model:model,actions:actions) : nil)).plainRow(20)
                }
                if !system.isEmpty {systemRow(system.reduce(Int64(0)){$0+$1.bytes}).overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}.plainRow(20)}
                if shown.isEmpty,looking {Text("No file has that name.").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth:.infinity,minHeight:80).plainRow(20)}
            }
            .modifier(PlainRows()).scrollDismissesKeyboard(.immediately).refreshable {await model.lookAgain()}
        } else {
            Group {
                if library.missing.contains(copy) {Text("The files of this save are missing.").font(.subheadline).foregroundStyle(.secondary)} else {ProgressView()}
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    var body:some View {
        VStack(spacing:0) {
            header
            // Another save begins at its top again.
            if let copy=entry.editable {VStack(spacing:0) {files(copy.id)}.id(copy.id)}
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        .modifier(PanelCard(look:look)).onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in width=value}
        .accessibilityElement(children:.contain).accessibilityLabel(Text("Files"))
    }
}
