import SwiftUI
import GarlicCore

/// The user's own saves of a game, as last downloaded for one PS5 user.
struct OwnSaves:Identifiable {
    let id:String
    let date:Date
    let user:String
    let name:String
    /// Who a shared save will belong to.
    let account:String?
    let files:[PS5File]
    /// The slots, by SharedSaves.key.
    var slots:Set<String> {Set(files.map{SharedSaves.key($0.name)})}
}
/// Somebody a shared save can be made for.
struct SharedOwner:Identifiable {
    let id:String
    let name:String
    let account:String
    let own:OwnSaves?
}
/// A shared save on its way into the app.
struct SharedImport {
    let slots:[SharedSlot]
    let title:String
    /// The user's version of the game.
    let game:String
    /// Nil when nobody knows it. Then it can only be kept here.
    let owner:SharedOwner?
    /// It was shared for another version of the game.
    let moves:Bool
    /// What the parts are in, to be deleted once they were taken in.
    let place:URL
}
extension Model {
    /// The games the PS5 had when it was last connected, and those in the app.
    var myGames:Set<String> {Set((gamesOnPS5+gamesHere).filter(GameID.isPS5))}

    /// Newest first, one for each PS5 user.
    func ownSaves(_ game:String)->[OwnSaves] {
        let groups=Dictionary(grouping:downloads.filter{$0.game==game && $0.cloud != true}){$0.folder+"|"+$0.user}
        let all=groups.map {(id:String,mine:[PS5File])->OwnSaves in
            let accounts=Set(mine.compactMap(\.account)).filter(AccountID.belongsToSomebody)
            return OwnSaves(id:id,date:mine.map(\.arrived).max() ?? .distantPast,user:mine[0].user,name:mine[0].userName,
                            account:accounts.count==1 ? accounts.first : nil,files:mine)
        }.sorted{$0.date>$1.date}
        var seen=Set<String>()
        return all.filter{seen.insert($0.user).inserted}
    }
    /// Everybody a save of this game can be for: the users of the PS5, or else the saved accounts.
    /// Those with own saves here come first.
    func sharedOwners(_ game:String)->[SharedOwner] {
        let own=ownSaves(game),hidden=UserDefaults.standard.bool(forKey:"privacyMode")
        var owners=own.compactMap {(saves:OwnSaves)->SharedOwner? in
            guard let account=saves.account ?? consoleUsers.first(where:{$0.id==saves.user})?.account else{return nil}
            return SharedOwner(id:saves.user,name:saves.name,account:account.lowercased(),own:saves)
        }
        for user in consoleUsers where !owners.contains(where:{$0.id==user.id}) {
            if let account=user.account,AccountID.belongsToSomebody(account) {owners.append(SharedOwner(id:user.id,name:user.name,account:account.lowercased(),own:own.first{$0.user==user.id}))}
        }
        if owners.isEmpty {
            owners=accounts.accounts.map{SharedOwner(id:$0.accountID,name:name(of:$0,privacy:false),account:$0.accountID.lowercased(),own:nil)}
        }
        return owners.enumerated().map{SharedOwner(id:$1.id,name:hidden || $1.name.isEmpty ? "User \($0+1)" : $1.name,account:$1.account,own:$1.own)}
    }
    /// The version of a game somebody has, when a save was shared for another one. The game itself when
    /// it is theirs, or when they have none.
    func myVersion(of game:String)->String {
        let mine=myGames
        guard !mine.contains(game) else{return game}
        let others=GameTitles.regions.alternatives(for:game).map(\.id).filter(mine.contains)
        let here=Set(gamesHere)
        return others.first(where:here.contains) ?? others.first ?? game
    }
}

/// What the community page is looking at. Kept while the app runs, so going back and
/// forth does not ask GarlicSaves for the same list again.
@MainActor final class CommunityStore:ObservableObject {
    /// How many saves were shared for a game, and when GarlicSaves said so.
    private struct Known:Codable {
        let count:Int
        let asked:Date
        var fresh:Bool {let age=Date().timeIntervalSince(asked);return age>=0 && age<24*3600}
    }
    /// By game. The app remembers it for a day.
    @Published private var known:[String:Known]=[:]
    /// The game that is being asked about.
    @Published private(set) var asking:String?
    /// The order of the list. It does not change while games are being looked up, or the rows would jump.
    @Published private(set) var shared:Set<String>=[]
    @Published private(set) var game:String?
    @Published private(set) var saves:[CommunitySave]=[]
    @Published private(set) var loading=false
    @Published private(set) var problem:String?
    @Published var chosen:CommunitySave?
    /// The chosen save is on its way, and this many of its bytes have arrived.
    @Published private(set) var arrived:Int64?
    private var speed=TransferSpeed()
    /// By the number of a shared save. It never changes, so GarlicSaves is only asked once.
    @Published private var sizes:[Int:Int64]=[:]
    /// Games found by name.
    @Published private(set) var found:[GameFinder.Game]=[]
    private var task:Task<Void,Never>?
    private var getting:Task<Void,Never>?
    private var sizing:Task<Void,Never>?
    private var looking:Task<Void,Never>?
    private var waiting:[String]=[]
    private var finding:Task<Void,Never>?
    private var lists:[String:[CommunitySave]]=[:]
    private static let file=URL.cachesDirectory.appendingPathComponent("SharedSaves.json")
    private static let sizeFile=URL.cachesDirectory.appendingPathComponent("SharedSizes.json")

    init() {
        if let data=try? Data(contentsOf:Self.sizeFile),let saved=try? JSONDecoder().decode([Int:Int64].self,from:data) {sizes=saved}
        guard let data=try? Data(contentsOf:Self.file),let saved=try? JSONDecoder().decode([String:Known].self,from:data) else{return}
        known=saved.filter(\.value.fresh)
        sort()
    }
    private func sort() {shared=Set(known.filter{$0.value.count>0}.keys)}
    private func keep(_ count:Int,for game:String) {
        known[game]=Known(count:count,asked:Date())
        try? JSONEncoder().encode(known).write(to:Self.file,options:.atomic)
    }
    /// Nil when nobody knows yet.
    func count(_ game:String)->Int? {known[game]?.count}
    var fetching:Bool {arrived != nil}
    /// How far the download is, once the size is known.
    func progress(_ save:CommunitySave,_ words:(Int64)->String)->String {
        guard let arrived else{return ""}
        guard let bytes=size(save),bytes>0 else{return "Downloading"}
        return TransferWords.line(arrived,bytes,speed:speed.bytesPerSecond,left:speed.secondsRemaining(total:bytes),words)
    }
    /// Nil while nobody knows it.
    func size(_ save:CommunitySave)->Int64? {sizes[save.id]}

    // MARK: Games

    /// Asks which of these games have shared saves, one after the other.
    func look(_ games:[String],model:Model) {
        let new=games.filter{known[$0]?.fresh != true && !waiting.contains($0) && asking != $0}
        guard model.signedIn,!new.isEmpty else{return}
        waiting+=new
        guard looking==nil else{return}
        looking=Task { [weak self] in
            while let self,!self.waiting.isEmpty,!Task.isCancelled {
                let next=self.waiting.removeFirst()
                self.asking=next
                do {self.keep(try await (UICheckSeed.pretends ? UICheckSeed.shared(next) : model.garlic.communitySaves(title:next,firstPageOnly:true)).count,for:next)} catch {
                    // One failed look must not hide a game. Stop asking for now.
                    self.waiting=[]
                    if self.problem==nil,self.game==nil {self.problem=error.localizedDescription}
                }
                self.asking=nil
            }
            self?.looking=nil
            self?.sort()
        }
    }
    /// Another search began, so nobody has to know about the games of the last one.
    func find(_ text:String,mine:Set<String>) {
        finding?.cancel()
        waiting.removeAll{!mine.contains($0)}
        guard text.trimmingCharacters(in:.whitespaces).count>=2 else{found=[];return}
        finding=Task { [weak self] in
            try? await Task.sleep(nanoseconds:250_000_000)
            guard !Task.isCancelled else{return}
            let games=await Task.detached(priority:.userInitiated) {GameTitles.finder.find(text,without:mine)}.value
            if !Task.isCancelled {self?.found=games}
        }
    }

    // MARK: The saves of one game

    func open(_ value:String?,model:Model) {
        clear()
        game=value;saves=[];problem=nil;loading=false
        guard let value,model.signedIn else{return}
        if let list=lists[value] {saves=list;measure(model);return}
        loading=true
        task=Task { [weak self] in
            do {
                let list=try await UICheckSeed.pretends ? UICheckSeed.shared(value) : model.garlic.communitySaves(title:value)
                guard !Task.isCancelled,let self,self.game==value else{return}
                self.lists[value]=list;self.saves=list;self.keep(list.count,for:value)
                self.loading=false
                self.measure(model)
            } catch {
                guard !Task.isCancelled,let self,self.game==value else{return}
                self.problem=error.localizedDescription;self.loading=false
            }
        }
    }
    func again(_ games:[String],model:Model) {
        problem=nil
        if let game {lists[game]=nil;open(game,model:model)}
        look(games,model:model)
    }
    private func clear() {
        task?.cancel();task=nil;sizing?.cancel();sizing=nil;getting?.cancel()
        chosen=nil
    }

    // MARK: Sizes and the download

    /// Asks how big the saves of the game are, one after the other. None of them is downloaded for that.
    private func measure(_ model:Model) {
        let new=saves.filter{sizes[$0.id]==nil}
        sizing?.cancel()
        guard !new.isEmpty else{return}
        sizing=Task { [weak self] in
            for save in new {
                // Without an answer nothing stands there. Asking again and again would not help.
                guard !Task.isCancelled,let bytes=try? await (UICheckSeed.pretends ? UICheckSeed.sizes[save.id] : model.garlic.communitySaveSize(save)) else{return}
                self?.know(bytes,save)
            }
        }
    }
    private func know(_ bytes:Int64,_ save:CommunitySave) {
        guard sizes[save.id] != bytes else{return}
        sizes[save.id]=bytes
        try? JSONEncoder().encode(sizes).write(to:Self.sizeFile,options:.atomic)
    }
    private func makeFolder()throws->URL {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("SharedSave-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:Disk.unlockedOnce)
        return folder
    }
    /// Downloads the chosen save and hands over its parts. Whoever gets them deletes the folder.
    func get(_ model:Model,then use:@escaping @MainActor ([SharedSlot],URL)->Void) {
        guard getting==nil,let save=chosen,let game else{return}
        // The archive, its files, and what is made from them.
        if let bytes=size(save),let trouble=model.roomProblem(bytes*3) {problem=trouble;return}
        problem=nil;arrived=0;speed=TransferSpeed()
        model.gettingShared=true
        getting=Task { [weak self] in
            var folder:URL?
            do {
                guard let place=try self?.makeFolder() else{return}
                folder=place
                let zip=place.appendingPathComponent("shared.zip"),files=place.appendingPathComponent("files",isDirectory:true)
                if UICheckSeed.pretends {try await UICheckSeed.slowly {self?.arrived=$0};try UICheckSeed.sharedZIP(zip,save.titleID)} else {try await model.garlic.downloadCommunitySave(save,to:zip) {done,total in
                    await MainActor.run {
                        guard let self,self.arrived != nil else{return}
                        self.speed.add(bytes:done,at:ProcessInfo.processInfo.systemUptime)
                        self.arrived=done
                        if total>0 {self.know(total,save)}
                    }
                }}
                let slots=try await aside(.userInitiated) {()throws->[SharedSlot] in
                    let slots=try SharedSaves.unpack(zip,game:game,to:files)
                    try? FileManager.default.removeItem(at:zip)
                    return slots
                }
                try Task.checkCancellation()
                self?.over(model)
                use(slots,place)
            } catch {
                if let folder {try? FileManager.default.removeItem(at:folder)}
                if !(error is CancellationError),!Task.isCancelled {self?.problem=error.localizedDescription}
                self?.over(model)
            }
        }
    }
    private func over(_ model:Model) {getting=nil;arrived=nil;model.gettingShared=false}
    /// Ends the download. What has arrived is deleted, and the save stays picked.
    func stop() {getting?.cancel()}
}

/// Saves that other players shared: the games on the left, what was shared for one of them on the right.
/// A small window shows the games first and the saves after a tap.
struct CommunityPage:View {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    @ObservedObject var store:CommunityStore
    let look:PadLook
    let style:LibraryStyle
    let actions:PadActions
    @Environment(\.ask) private var ask
    /// The save that is on its way is added here, not uploaded.
    @State private var adding=false
    @State private var search=""
    @State private var room=CGSize(width:1000,height:700)
    @FocusState private var searching:Bool
    private var padding:CGFloat {room.width<700 ? 20 : 40}
    private var both:Bool {room.width>=700}
    private var gamesWidth:CGFloat {min(382,max(280,room.width*0.33))}
    private var looking:Bool {!search.trimmingCharacters(in:.whitespaces).isEmpty}
    private var low:Bool {searching && room.height<640}

    // MARK: Top

    private var top:some View {
        let inside = !both && store.game != nil
        return HStack(spacing:6) {
            Button {if inside {store.open(nil,model:model)} else {actions.go(.games)}} label:{
                HStack(spacing:7) {
                    Image(systemName:"chevron.left").font(.system(size:15,weight:.medium))
                    Text(inside ? "Community" : "Games").font(.callout).lineLimit(1)
                }.foregroundStyle(.secondary).padding(.trailing,12).frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain).hoverEffect(.highlight).keyboardShortcut("[",modifiers:.command).fixedSize()
            Spacer(minLength:0)
            ViewThatFits(in:.horizontal) {
                TopButtons(model:model,look:look,actions:actions)
                TopButtons(model:model,look:look,actions:actions,console:.icon)
                TopButtons(model:model,look:look,actions:actions,console:.icon,short:true)
                TopButtons(model:model,look:look,actions:actions,console:.icon,short:true,packed:true)
                TopButtons(model:model,look:look,actions:actions,console:.none,short:true,packed:true)
            }
        }
    }
    private var header:some View {
        VStack(alignment:.leading,spacing:5) {
            Text("Import from Community").font(.system(room.width<560 ? .title3 : .title2,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
            Text("Saves other players shared").font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,20).padding(.vertical,16)
        .background(RoundedRectangle(cornerRadius:Corner.card).fill(look.raised))
    }
    private var line:some View {Rectangle().fill(look.line).frame(height:1)}
    @ViewBuilder private var trouble:some View {
        if let text=store.problem {
            HStack(spacing:12) {
                Image(systemName:"exclamationmark.triangle").foregroundStyle(Tone.orange).accessibilityHidden(true)
                Text(verbatim:text).font(.subheadline).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:8)
                PillButton(title:"Try Again",look:look) {store.again(Array(model.myGames),model:model)}
            }.padding(.leading,18).padding(.trailing,12).padding(.vertical,10).background(RoundedRectangle(cornerRadius:Corner.card).fill(look.raised))
        }
    }

    // MARK: Games

    private func about(_ game:String)->String {
        guard let count=store.count(game) else{return store.asking==game ? "checking…" : ""}
        return count==0 ? "no shared saves" : count==1 ? "1 shared save" : count>=100 ? "100 or more shared saves" : "\(count) shared saves"
    }
    private func facts(_ game:String)->some View {
        let about=about(game)
        return HStack(spacing:0) {
            GameBadge(id:game)
            if !about.isEmpty {Text(verbatim:", "+about)}
        }.lineLimit(1).foregroundStyle(.secondary)
    }
    private func gameRow(_ id:String,_ name:String)->some View {
        let on=both && store.game==id
        return Button {searching=false;if store.game != id {store.open(id,model:model)}} label:{
            HStack(spacing:13) {
                CoverPicture(titleID:id,accent:look.accent,enabled:look.covers,width:34,height:43,corner:Corner.small,picture:library.pictures[id])
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:name).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
                    facts(id).font(.footnote)
                }
                Spacer(minLength:0)
                if !both {Image(systemName:"chevron.right").font(.system(size:12,weight:.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)}
            }
            // Nobody has shared a save for it.
            .opacity(store.count(id)==0 ? 0.45 : 1)
            .padding(.horizontal,12).padding(.vertical,8).frame(minHeight:62)
            .background(RoundedRectangle(cornerRadius:Corner.row).fill(on ? look.soft : Color.clear)).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityAddTraits(on ? .isSelected : []).disabled(store.fetching)
            .onAppear {store.look([id],model:model)}
    }
    private var games:some View {
        let mine=model.myGames.map{(id:$0,name:GameTitles.name($0))}.filter{!looking || WordSearch.finds(search,in:[$0.name,$0.id])}.sorted {a,b in
            let x=store.shared.contains(a.id),y=store.shared.contains(b.id)
            if x != y {return x}
            let order=a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id<b.id : order == .orderedAscending
        }
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                ForEach(mine,id:\.id) {game in gameRow(game.id,game.name)}
                if looking,!store.found.isEmpty {
                    Text("Other Games").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal,12).padding(.top,mine.isEmpty ? 10 : 16).padding(.bottom,8).accessibilityAddTraits(.isHeader)
                    ForEach(store.found) {game in gameRow(game.id,game.name)}
                }
                if mine.isEmpty,store.found.isEmpty || !looking {
                    Text(looking ? "No game has that name." : "Connect to your PS5 once to see your games here. You can search for any game now.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth:.infinity).padding(.horizontal,20).padding(.vertical,40)
                }
            }.padding(8)
        }
        .scrollDismissesKeyboard(.immediately).opacity(store.fetching ? 0.45 : 1)
        .modifier(PanelCard(look:look)).accessibilityElement(children:.contain).accessibilityLabel(Text("Games"))
    }

    // MARK: Shared saves

    /// Where the chosen save goes, and what that means for the saves somebody has.
    private struct Way {
        let game:String
        let owners:[SharedOwner]
        /// It was shared for another version of the game.
        let moves:Bool
        let onPS5:Bool
        /// Nobody knows who it could be for.
        var nobody:Bool {owners.isEmpty}
        /// The only copy of the user's own save is on the PS5.
        var warns:Bool {onPS5 && owners.allSatisfy{$0.own==nil}}
    }
    private func way(_ shared:String)->Way {
        let game=model.myVersion(of:shared),owners=model.sharedOwners(game)
        return Way(game:game,owners:owners,moves:game != shared,onPS5:model.gamesOnPS5.contains(game))
    }
    private func points(_ score:Int)->some View {
        Text(verbatim:abs(score)==1 ? "\(score) point" : "\(score) points").font(.subheadline).foregroundStyle(score<0 ? Tone.red : Color.secondary).monospacedDigit().fixedSize()
    }
    private func saveRow(_ save:CommunitySave)->some View {
        let on=store.chosen==save
        return Button {store.chosen=on ? nil : save} label:{
            HStack(alignment:.firstTextBaseline,spacing:14) {
                Image(systemName:on ? "largecircle.fill.circle" : "circle").font(.system(size:21)).foregroundStyle(on ? look.accent : Color.secondary).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:save.title).font(.callout.weight(.medium)).foregroundStyle(Color.primary)
                    if !save.about.isEmpty {Text(verbatim:save.about).font(.subheadline).foregroundStyle(.secondary).lineLimit(on ? nil : 3)}
                }.multilineTextAlignment(.leading)
                Spacer(minLength:12)
                VStack(alignment:.trailing,spacing:5) {
                    if let bytes=store.size(save) {Text(verbatim:model.size(bytes)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()}
                    points(save.score)
                }.fixedSize()
            }.fixedSize(horizontal:false,vertical:true).padding(.vertical,14).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    /// Some games have several versions in one region. Then only the ID tells them apart.
    private func moving(_ mine:String,_ shared:String)->LocalizedStringKey {
        let names=GameTitles.regions
        guard let own=names.entry(for:mine)?.region,own != names.entry(for:shared)?.region else{return "Prepare makes it fit your version, \(mine). Some games may not load it."}
        return "Prepare changes its region to \(own.versionName.replacingOccurrences(of:" version",with:"")). Some games may not load it."
    }
    private func strip(_ text:LocalizedStringKey,_ button:LocalizedStringKey)->some View {
        let tight=room.width<460
        let words=HStack(alignment:.firstTextBaseline,spacing:12) {
            Image(systemName:"exclamationmark.triangle").font(.system(size:16)).foregroundStyle(Tone.orange).accessibilityHidden(true)
            Text(text).font(.subheadline).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
        }
        let get=PillButton(title:button,look:look,wide:tight,action:actions.download).disabled(model.importObstacle != nil)
        return Group {
            // In the narrowest windows there is no room beside the words.
            if tight {VStack(alignment:.leading,spacing:10) {words;get}} else {HStack(spacing:12) {words;get.fixedSize()}}
        }.padding(.leading,20).padding(.trailing,16).padding(.vertical,10)
    }
    /// Asks who it is for when there are several, and only then gets the save.
    private func go(_ way:Way,edit:Bool) {
        guard way.owners.count>1 else{return get(way,way.owners.first,edit:edit)}
        ask(AppQuestion(title:"Who Is It For?",message:"Your PS5 has several users.",choices:way.owners.map {owner in
            let detail=owner.own != nil ? "Your own save has a copy here." : edit || !way.onPS5 ? "" : "No copy here. The upload may replace their save permanently."
            return .init(id:owner.id,title:owner.name,detail:detail)
        }) {id in get(way,way.owners.first{$0.id==id},edit:edit)})
    }
    private func get(_ way:Way,_ owner:SharedOwner?,edit:Bool) {
        let title=store.chosen?.title ?? ""
        adding=edit
        store.get(model) {slots,place in
            let parts=SharedPlan(slots,mine:owner?.own?.slots ?? []).parts
            actions.bring(SharedImport(slots:slots.filter{parts.contains($0.id)},title:title,game:way.game,owner:owner,moves:way.moves,place:place),edit)
        }
    }
    @ViewBuilder private func bar(_ shared:String,_ way:Way)->some View {
        let ready=store.chosen != nil,wide=room.width>=960
        if let save=store.chosen,store.fetching {
            line
            HStack(spacing:16) {
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:store.progress(save){model.size($0)}).font(.subheadline.weight(.semibold)).monospacedDigit()
                    Text(adding ? "Then it is added to this \(Here.device), to be edited." : "Then it is encrypted, and the upload shows what it replaces.").font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.frame(maxWidth:.infinity,alignment:.leading)
                RedButton(title:"Stop") {store.stop()}
            }.padding(.leading,20).padding(.trailing,16).padding(.vertical,14)
        } else {
            if store.chosen != nil,way.nobody {line;strip("Connect to your PS5 once to choose the account.","Import from PS5")}
            else if store.chosen != nil,way.warns {line;strip("You have no copy of your own save. The upload may replace it permanently.","Download My Save")}
            line
            let words=VStack(alignment:.leading,spacing:4) {
                Text(verbatim:store.chosen?.title ?? "Pick a shared save").font(.subheadline.weight(.semibold)).lineLimit(1)
                Group {
                    if way.moves {Text(moving(way.game,shared))}
                    else {Text("Prepare encrypts it for your account and opens the upload. Import lets you edit it first.")}
                }.font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            // In a narrow window they share the whole line.
            let side=wide ? AnyLayout(EvenRow(spacing:10)) : AnyLayout(HStackLayout(spacing:10)),buttons=side {
                PillButton(title:"Import",look:look,wide:true) {go(way,edit:true)}.disabled(!ready)
                PillButton(title:"Prepare for My PS5",look:look,style:.filled,wide:true) {go(way,edit:false)}.disabled(!ready || way.nobody || !model.signedIn)
            }
            Group {
                if wide {HStack(spacing:18) {words.frame(maxWidth:.infinity,alignment:.leading);buttons.fixedSize()}}
                else {VStack(alignment:.leading,spacing:12) {words;buttons}}
            }.padding(.leading,20).padding(.trailing,16).padding(.vertical,14)
        }
    }
    private func saves(_ game:String)->some View {
        let way=way(game)
        return VStack(alignment:.leading,spacing:0) {
            VStack(alignment:.leading,spacing:5) {
                Text(verbatim:GameTitles.name(game)).font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
                facts(game).font(.subheadline)
            }.padding(.horizontal,20).padding(.vertical,16)
            line.padding(.horizontal,20)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:0) {
                    ForEach(store.saves) {save in
                        saveRow(save)
                        if save != store.saves.last {line}
                    }
                    if store.loading {ProgressView().frame(maxWidth:.infinity,minHeight:160)}
                    else if store.saves.isEmpty,store.problem==nil {
                        Text("There are no shared saves for this game yet.\nIf you have a file, use Import from Files.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth:.infinity).padding(.vertical,60)
                    }
                }.padding(.horizontal,20)
            }.frame(maxHeight:.infinity).disabled(store.fetching).opacity(store.fetching ? 0.45 : 1)
            if !store.saves.isEmpty {bar(game,way)}
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .modifier(PanelCard(look:look)).accessibilityElement(children:.contain).accessibilityLabel(Text("Shared saves"))
    }
    private var nothing:some View {
        Text("Pick a game to see its shared saves.").font(.subheadline).foregroundStyle(.secondary)
            .frame(maxWidth:.infinity,maxHeight:.infinity).modifier(PanelCard(look:look))
    }
    private var signIn:some View {
        VStack(spacing:16) {
            Text("Sign in to GarlicSaves to see shared saves.").font(.callout).multilineTextAlignment(.center)
            PillButton(title:"Sign In",look:look,style:.filled,action:actions.signIn)
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity).modifier(PanelCard(look:look))
    }

    // MARK: Page

    @ViewBuilder private var panels:some View {
        if !model.signedIn {signIn}
        else if both {
            HStack(spacing:12) {
                games.frame(width:gamesWidth)
                if let game=store.game {saves(game)} else {nothing}
            }
        }
        else if let game=store.game {saves(game)} else {games}
    }
    var body:some View {
        let alone = !both && store.game != nil
        VStack(spacing:0) {
            top.padding(.horizontal,padding).padding(.top,14).padding(.bottom,4)
            VStack(spacing:12) {
                if !alone {
                    // With the keyboard there is no room for everything.
                    if !low {header}
                    if model.signedIn {SearchField(text:$search,focus:$searching,look:look,hint:"Search any PS5 game",height:44).disabled(store.fetching).opacity(store.fetching ? 0.45 : 1)}
                }
                trouble
                if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions).transition(Motion.card)}
                panels
            }.padding(.horizontal,padding).padding(.top,8).padding(.bottom,16).animation(Motion.glide,value:PadNotices.shown(model))
        }
        .frame(minWidth:0,maxWidth:.infinity)
        .onGeometryChange(for:CGSize.self) {space in space.size} action:{value in room=value}
        .onAppear {store.look(Array(model.myGames),model:model)}
        .onChange(of:model.signedIn) {_,on in if on {store.look(Array(model.myGames),model:model)}}
        .onChange(of:search) {_,text in store.find(text,mine:model.myGames)}
        .background {Button("Search") {searching=true}.keyboardShortcut("f",modifiers:.command).opacity(0).accessibilityHidden(true).allowsHitTesting(false)}
    }
}
