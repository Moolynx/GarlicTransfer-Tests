import SwiftUI
import UniformTypeIdentifiers
import GarlicCore

/// How big the covers are. They always fill the page, so their size is a number of columns.
enum CoverSize:Int,CaseIterable {
    case small,medium,large,huge
    static let key="coverWidth"
    /// About as wide as somebody wants them, on every page. Before, there were four sizes.
    static var usual:Double {[120,165,255,350][min(3,max(0,UserDefaults.standard.object(forKey:"posterSize") as? Int ?? 2))]}
    /// What goes with a cover this wide: its words and corners.
    init(_ width:CGFloat,narrow:Bool) {self=width<(narrow ? 92 : 145) ? .small : width<(narrow ? 130 : 210) ? .medium : width<300 ? .large : .huge}
}
/// The columns a page has room for.
struct CoverColumns {
    let page:CGFloat
    let narrow:Bool
    static func gap(_ narrow:Bool)->CGFloat {narrow ? 16 : 24}
    private var gap:CGFloat {Self.gap(narrow)}
    var fewest:Int {max(1,Int((page/420).rounded(.up)))}
    var most:Int {max(fewest,Int((page+gap)/((narrow ? 78 : 112)+gap)))}
    func width(_ count:Int)->CGFloat {max(1,(page-CGFloat(count-1)*gap)/CGFloat(count))}
    /// The number of columns whose covers come closest to this width.
    func count(for width:CGFloat)->Int {
        (fewest...most).min {abs(log(self.width($0)/max(1,width)))<abs(log(self.width($1)/max(1,width)))} ?? fewest
    }
}

/// The first page: every game as covers, or as a compact list.
struct GamesPage:View {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    let look:PadLook
    let style:LibraryStyle
    let actions:PadActions
    let flight:CoverFlight
    @AppStorage("gamesAsList") private var asList=false
    @AppStorage("gamesSort") private var sort:GameSort = .saved
    @AppStorage("gamesSortTurned") private var turned=false
    @State private var search=""
    @AppStorage(CoverSize.key) private var wanted=CoverSize.usual
    /// Two fingers on the covers. The page does not watch it, so nothing is counted or sorted again while they move.
    @State private var zooming=CoverZooming()
    /// How high the words below a cover are, by the size of the covers.
    @State private var words:[CoverSize:CGFloat]=[:]
    @StateObject private var pull=PullStore()
    @State private var picking=false
    @State private var picked:Set<UUID>=[]
    @State private var dropTarget=false
    @State private var measured:CGFloat?
    /// Right from the first moment, so that nothing moves while the page comes.
    private var width:CGFloat {measured ?? (flight.window.width>0 ? flight.window.width : 1000)}
    @FocusState private var searching:Bool
    @AppStorage("downloadGameCovers") private var coversOn=true
    @ObservedObject private var regions=GameRegions.shared
    /// A small part of the screen.
    private var narrow:Bool {width<560}

    private func matches(_ entry:SaveEntry,_ words:[Substring])->Bool {
        let text=[entry.title,entry.slot,entry.game,entry.gameID,entry.owner].joined(separator:" ")
        return words.allSatisfy{text.localizedStandardContains($0)}
    }
    private func found(_ games:[GameEntries])->[GameEntries] {
        let words=search.split(separator:" ")
        if words.isEmpty {return games}
        return games.compactMap{game in game.only{matches($0,words)}}
    }

    /// In the order of the page.
    private func shown(_ games:[GameEntries])->[GameEntries] {sort.sorted(games,turned:turned,room:{model.room($0)})}

    // MARK: Top of the page
    private var title:some View {
        Text("Games").font(.title.weight(.semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
    }
    private func show(list:Bool) {
        asList=list
    }
    private func half(_ name:LocalizedStringKey,_ symbol:String,_ list:Bool)->some View {
        Button {show(list:list)} label:{
            Image(systemName:symbol).font(.system(size:15,weight:.medium)).foregroundStyle(asList==list ? Color.primary : Color.secondary)
                .frame(width:44,height:36)
                .background {if asList==list {Capsule().fill(look.soft)}}
                .contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityLabel(Text(name)).accessibilityAddTraits(asList==list ? .isSelected : [])
    }
    private var toggle:some View {
        HStack(spacing:0) {half("Covers","square.grid.2x2",false);half("List","list.bullet",true)}
            .padding(3).background(Capsule().fill(look.raised)).fixedSize()
    }
    private var layout:CoverColumns {CoverColumns(page:max(100,width-2*padding),narrow:narrow)}
    private func size(_ columns:Int)->CoverSize {CoverSize(layout.width(columns),narrow:narrow)}
    private func rowGap(_ size:CoverSize)->CGFloat {CoverColumns.gap(narrow)+(size == .small ? 0 : 4)}
    private func grid(_ columns:Int,_ items:Int)->CoverGrid {
        let size=size(columns)
        return CoverGrid(items:items,columns:columns,width:layout.width(columns),gap:CoverColumns.gap(narrow),margin:padding,words:words[size] ?? 0,rowGap:rowGap(size),top:pull.gridTop,end:PullStore.gridEnd)
    }
    /// What the page looks like right now, for the covers that change their size.
    /// - Parameter touch: where the fingers are. Without them, the row at the top stays.
    private func stage(_ touch:CGPoint?)->(CoverZooming.Stage,Int)? {
        let layout=layout,games=shown(found(model.gameEntries())),now=layout.count(for:wanted)-layout.fewest,grids=(layout.fewest...layout.most).map{self.grid($0,games.count)}
        guard let screen=pull.scroll?.bounds.size,words.count==CoverSize.allCases.count,!games.isEmpty,!pull.isPulled else{return nil}
        let offset=pull.offset,grid=grids[now],line=max(0,((offset-grid.top)/grid.row+0.35).rounded(.down))
        // A row that is almost gone does not count.
        let place=touch ?? CGPoint(x:padding+1,y:grid.top+line*grid.row+1-offset)
        guard let zoom=CoverZoom(grids:grids,now:now,offset:offset,screen:screen,touch:place,middle:touch==nil ? screen.width/2 : nil) else{return nil}
        let work=model.entryWork(),sizes=(layout.fewest...layout.most).map(size)
        return (CoverZooming.Stage(zoom:zoom,games:games,face:{face($0,work,$1)},size:{sizes[$0]}),now)
    }
    /// One column more or less.
    private func resize(_ step:Int) {
        guard !asList else{return}
        zooming.step(step,pull:pull,keep:{wanted=$0}) {stage(nil)}
    }
    private func canResize(_ step:Int)->Bool {let next=layout.count(for:wanted)+step;return next>=layout.fewest && next<=layout.most}
    private func choose(_ value:GameSort) {
        // The same one again turns the order around.
        if sort==value {turned.toggle()} else {sort=value;turned=false}
    }
    private var sortLines:[PanelLine] {
        // The same one again turns the order around, so the arrow says which way it goes.
        var lines=GameSort.allCases.map {value in PanelLine(value.title,mark:sort==value ? turned ? .up : .down : nil) {choose(value)}}
        if !asList {
            lines.append(PanelLine("Smaller Covers",off:canResize(1) ? nil : "",apart:true,stays:true) {resize(1)})
            lines.append(PanelLine("Bigger Covers",off:canResize(-1) ? nil : "",stays:true) {resize(-1)})
        }
        return lines
    }
    /// - Parameter short: without the word.
    private func sortMenu(short:Bool=false)->some View {
        PanelButton(look:look,lines:{sortLines}) {open in
            HStack(spacing:8) {
                Image(systemName:"arrow.up.arrow.down").font(.system(size:short ? 16 : 13,weight:.medium))
                if !short {
                    Text(verbatim:sort.title).font(.footnote).lineLimit(1)
                    Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold))
                }
            }.foregroundStyle(open ? Color.primary : Color.secondary).padding(.horizontal,8).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
        }.accessibilityLabel(Text("Sort")).accessibilityValue(Text(verbatim:sort.title)).fixedSize()
    }
    /// How the games are shown. Only in the menu when the top of the page has no room for it.
    private var viewLines:[PanelLine] {
        [PanelLine("Covers","","square.grid.2x2",mark:asList ? nil : .tick) {show(list:false)},PanelLine("List","","list.bullet",mark:asList ? .tick : nil) {show(list:true)},
         PanelLine("Select","","checkmark.circle",apart:true) {select()}]
    }
    private func select() {picking=true;picked=[]}
    private var selectButton:some View {
        Button(action:select) {Text("Select").font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).padding(.horizontal,8).frame(minHeight:44).contentShape(Rectangle())}
            .buttonStyle(.plain).hoverEffect(.highlight).fixedSize()
    }
    /// Only while saves are being ticked.
    private func pickButtons(_ all:Set<UUID>)->some View {
        HStack(spacing:22) {
            PillButton(title:picked.isSuperset(of:all) ? "Select None" : "Select All",look:look,style:.plain) {picked=picked.isSuperset(of:all) ? [] : picked.union(all)}
            PillButton(title:"Done",look:look,style:.plain) {picking=false;picked=[]}
        }.fixedSize()
    }
    /// Always asks for the same width, so typing does not change the page.
    private var searchField:some View {
        SearchField(text:$search,focus:$searching,look:look).frame(minWidth:150,idealWidth:150,maxWidth:.infinity)
    }
    /// Everything in one row.
    private func wideHeader(empty:Bool,all:Set<UUID>,console:TopButtons.Console)->some View {
        HStack(spacing:6) {
            title.fixedSize().padding(.trailing,10);toggle
            if !empty {sortMenu()}
            if picking {Spacer(minLength:10);pickButtons(all)}
            else {
                if !empty {selectButton}
                Spacer(minLength:6)
                if !empty {SearchField(text:$search,focus:$searching,look:look).frame(minWidth:130,idealWidth:130,maxWidth:200)}
                TopButtons(model:model,look:look,actions:actions,console:console)
            }
        }
    }
    private func twoRows(empty:Bool,all:Set<UUID>,console:TopButtons.Console,short:Bool)->some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:6) {
                title.fixedSize().padding(.trailing,8);toggle
                Spacer(minLength:8)
                if picking {pickButtons(all)} else {TopButtons(model:model,look:look,actions:actions,console:console,short:short)}
            }
            if !empty {
                HStack(spacing:6) {
                    searchField;sortMenu()
                    if !picking {selectButton}
                }
            }
        }
    }
    /// For narrow windows. What has no room is behind the dots.
    private func narrowHeader(empty:Bool,all:Set<UUID>)->some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:6) {
                title.minimumScaleFactor(0.6)
                Spacer(minLength:0)
                if picking {pickButtons(all)}
                else {TopButtons(model:model,look:look,actions:actions,console:.icon,short:true,packed:true,lines:{empty ? [] : viewLines})}
            }
            if !empty {HStack(spacing:4) {searchField;sortMenu(short:true)}}
        }
    }
    private func header(empty:Bool,all:Set<UUID>)->some View {
        ViewThatFits(in:.horizontal) {
            wideHeader(empty:empty,all:all,console:.words)
            wideHeader(empty:empty,all:all,console:.icon)
            twoRows(empty:empty,all:all,console:.words,short:false)
            twoRows(empty:empty,all:all,console:.icon,short:false)
            twoRows(empty:empty,all:all,console:.icon,short:true)
            narrowHeader(empty:empty,all:all)
        }
    }

    // MARK: Covers
    private func face(_ game:GameEntries,_ work:[UUID:EntryWork],_ size:CoverSize)->GameFace {
        let ids=Set(game.tops.map(\.id)),working=game.entries.contains{work[$0.id]?.running == true}
        return GameFace(game:game,headline:working ? "Working" : gameHeadline(game,model:model),waiting:working || !game.waiting.isEmpty,bytes:model.size(model.room(game)),
                        size:size,narrow:narrow,look:look,picture:library.pictures[game.id],ticked:picking ? SaveTicks.state(ids,ticked:picked,available:ids) : nil)
    }
    private func tile(_ game:GameEntries,_ index:Int,_ grid:CoverGrid,_ face:GameFace)->some View {
        GameTile(model:model,face:face,actions:actions,flight:flight) {
            // The fingers that zoomed also touched covers. Letting go of them opens nothing.
            guard !zooming.isBusy else{return}
            if picking {
                let ids=Set(game.tops.map(\.id))
                picked=SaveTicks.toggled(ids,ticked:picked,available:ids)
            } else {
                library.place = .scrolled(pull.offset)
                if let scroll=pull.scroll {lift(game,index,grid.items,scroll.convert(grid.cover(index),to:nil),face.corner)}
                actions.go(.game(game.id))
            }
        }
    }
    /// The covers follow two fingers.
    private var pinching:some Gesture {
        MagnifyGesture(minimumScaleDelta:0.01).onChanged {value in
            zooming.move(value.magnification,pull:pull,keep:{wanted=$0}) {stage(value.startLocation)}
        }.onEnded {_ in zooming.letGo()}
    }
    /// One of each size that nobody sees, to know how high its words are.
    private func ruler(_ game:GameEntries)->some View {
        ZStack {
            ForEach(CoverSize.allCases,id:\.self) {size in
                GameWords(face:face(game,[:],size)).frame(width:220).fixedSize().onGeometryChange(for:CGFloat.self) {space in space.size.height} action:{height in if words[size] != height {words[size]=height}}
            }
        }.hidden().accessibilityHidden(true)
    }
    private func covers(_ games:[GameEntries],_ work:[UUID:EntryWork])->some View {
        let layout=layout,count=layout.count(for:wanted),size=self.size(count),grid=self.grid(count,games.count),gap=CoverColumns.gap(narrow)
        return ScrollView {
            VStack(spacing:0) {
                PullRoom(store:pull)
                VStack(alignment:.leading,spacing:narrow ? 18 : 26) {
                    if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions).transition(Motion.card)}
                    LazyVGrid(columns:Array(repeating:GridItem(.fixed(layout.width(count)),spacing:gap,alignment:.top),count:count),alignment:.leading,spacing:rowGap(size)) {
                        ForEach(Array(games.enumerated()),id:\.element.id) {index,game in
                            tile(game,index,grid,face(game,work,size)).frame(height:words[size].map{grid.coverHeight+$0},alignment:.top)
                        }
                    }
                    // Another number of columns is there at once. Otherwise everything would fly to its new place.
                    .transaction(value:count) {$0.animation=nil}
                    .onGeometryChange(for:CGFloat.self) {space in space.frame(in:.named("covers")).minY} action:{top in pull.gridTop=top}
                    if games.isEmpty {ContentUnavailableView.search(text:search)}
                }.padding(.horizontal,padding).padding(.top,14).padding(.bottom,PullStore.gridEnd).animation(Motion.glide,value:PadNotices.shown(model))
            }.coordinateSpace(.named("covers"))
        }
        .modifier(CoverLock(zooming:zooming))
        .background {if let game=games.first {ruler(game)}}
        .overlay(alignment:.top) {PullWords(store:pull,look:look)}
        .overlay {
            CoverStage(zooming:zooming,ground:look.ground,aboveTop:(pull.isOpen ? PullStore.room : 0)+14) {
                if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions).padding(.horizontal,padding)}
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity).clipped().contentShape(Rectangle())
        .simultaneousGesture(pinching)
        .onAppear {
            if case .scrolled(let offset)?=library.place {pull.back=offset}
            library.place=nil
        }
        .onDisappear {zooming.drop()}
    }

    // MARK: Opening a game

    private func order(_ index:Int,_ games:Int)->CoverFlight.Page {.init(index:index,games:games,list:asList,notices:PadNotices.needed(model))}
    private func lift(_ game:GameEntries,_ index:Int,_ games:Int,_ place:CGRect,_ corner:CGFloat) {
        flight.leave(.init(game:game.id,place:place,corner:corner,page:order(index,games)),picture:library.pictures[game.id])
    }
    private func lookAgain(_ covers:Bool) async->String? {
        await model.lookAgain()
        return covers ? GameCovers.shared.pulled(model.librarySaves().map(\.gameID)+model.gamesOnPS5) : nil
    }

    // MARK: Page
    private var dropHint:some View {
        RoundedRectangle(cornerRadius:Corner.card).strokeBorder(look.accent.opacity(0.7),lineWidth:2)
            .background(look.accent.opacity(0.05),in:RoundedRectangle(cornerRadius:Corner.card))
            .overlay {
                Label("Drop saves to add them",systemImage:"tray.and.arrow.down").font(.body.weight(.medium))
                    .padding(16).background(.regularMaterial,in:Capsule())
            }.padding(12).allowsHitTesting(false)
    }
    private var shortcuts:some View {
        ZStack {
            Button("Covers") {show(list:false)}.keyboardShortcut("1",modifiers:.command)
            Button("List") {show(list:true)}.keyboardShortcut("2",modifiers:.command)
            Button("Search") {searching=true}.keyboardShortcut("f",modifiers:.command)
            Button("Settings") {actions.go(.settings)}.keyboardShortcut(",",modifiers:.command)
            Button("Smaller Covers") {resize(1)}.keyboardShortcut("-",modifiers:.command)
            Button("Bigger Covers") {resize(-1)}.keyboardShortcut("+",modifiers:.command)
            Button("Bigger Covers") {resize(-1)}.keyboardShortcut("=",modifiers:.command)
        }.opacity(0).accessibilityHidden(true).allowsHitTesting(false)
    }
    @ViewBuilder private func content(_ all:[GameEntries])->some View {
        let games=shown(found(all)),work=model.entryWork()
        if all.isEmpty {
            StartPage(model:model,look:look,style:style,actions:actions,narrow:narrow)
        } else if asList {
            GamesList(model:model,library:library,games:games,look:look,style:style,actions:actions,sort:sort,turned:turned,choose:choose,picking:picking,picked:$picked,pull:pull,flight:flight) {game,place in
                lift(game,games.firstIndex{$0.id==game.id} ?? 0,games.count,place,Corner.small)
            }
        } else {covers(games,work)}
    }
    private var padding:CGFloat {width<700 ? 20 : 40}
    var body:some View {
        let all=model.gameEntries()
        let entries=all.flatMap(\.entries),visible=Set(found(all).flatMap(\.tops).map(\.id))
        VStack(spacing:0) {
            VStack(spacing:0) {
                header(empty:all.isEmpty,all:visible).padding(.horizontal,padding).padding(.top,narrow ? 16 : 22).padding(.bottom,6)
                content(all)
            }
            VStack(spacing:0) {
                if picking {PickedBar(model:model,entries:entries.filter{picked.contains($0.id)},games:all,look:look,actions:actions,narrow:narrow) {picking=false;picked=[]}.transition(Motion.bar)}
            }.comes(picking)
        }
        // The width of the window, also when something in it is wider for a moment.
        .frame(minWidth:0,maxWidth:.infinity)
        .onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in if let measured,measured != value {zooming.drop()};measured=value}
        .overlay {ZStack {if dropTarget {dropHint.transition(Motion.card)}}.comes(dropTarget)}
        .background {shortcuts}
        .onDrop(of:[UTType.item,UTType.folder],isTargeted:$dropTarget) {(providers:[NSItemProvider])->Bool in
            model.importDropped(providers,operation:nil)
        }
        .task {await model.forgetRemovedFolders();model.refreshLibrary()}
        .task {await regions.read()}
        .onReceive(NotificationCenter.default.publisher(for:.init("uiSelect"))) {_ in picking=true;picked=Set(all.filter{["PPSA21705","PPSA14251"].contains($0.id)}.flatMap(\.tops).map(\.id))}
        .onChange(of:model.asked) {_,_ in picked=[]}
        .onChange(of:coversOn,initial:true) {_,on in pull.hasCovers=on}
        .onAppear {
            pull.refresh={covers in await lookAgain(covers)}
            flight.arrives {id in
                let games=shown(found(model.gameEntries()))
                return games.firstIndex{$0.id==id}.map{order($0,games.count)}
            }
        }
    }
}
/// What a game needs, in a few words.
@MainActor func gameHeadline(_ game:GameEntries,model:Model)->String {
    let tops=game.tops,edited=tops.filter{$0.step == .encrypt}.count,ready=tops.filter{$0.step == .upload}.count,total=tops.count
    if edited>0 {return "\(edited) edited"}
    if ready>0 {return "\(ready) ready to upload"}
    if tops.allSatisfy({$0.step == .done}) {return "Uploaded to PS5"}
    return total==1 ? "1 save" : "\(total) saves"
}
/// How many saves are open for editing and how many are still locked.
struct LockCount:View {
    let game:GameEntries
    var color:Color = .secondary
    private func part(_ symbol:String,_ count:Int,_ alone:Bool)->some View {
        HStack(spacing:3) {
            Image(systemName:symbol).font(.system(size:11,weight:.semibold))
            if !alone {Text(count,format:.number).font(.footnote).monospacedDigit()}
        }
    }
    var body:some View {
        let tops=game.tops,open=tops.filter{$0.editable != nil}.count,locked=tops.count-open
        HStack(spacing:8) {
            if open>0 {part("lock.open",open,locked==0)}
            if locked>0 {part("lock",locked,open==0)}
        }.foregroundStyle(color).accessibilityElement(children:.ignore)
            .accessibilityLabel(Text("\(open) decrypted, \(locked) encrypted"))
    }
}
/// Before the first save: what to do, in order.
private struct StartPage:View {
    @ObservedObject var model:Model
    let look:PadLook
    let style:LibraryStyle
    let actions:PadActions
    let narrow:Bool
    private func step(_ number:Int,_ title:LocalizedStringKey,_ detail:LocalizedStringKey,done:Bool,next:Bool,_ button:LocalizedStringKey,enabled:Bool=true,_ action:@escaping ()->Void)->some View {
        RoomStack(narrow:narrow,below:14,beside:14) {
            HStack(spacing:18) {
                Group {
                    if done {Image(systemName:"checkmark").font(.system(size:15,weight:.semibold)).foregroundStyle(Tone.green)}
                    else {Text(number,format:.number).font(.callout.weight(.medium)).foregroundStyle(.secondary)}
                }.frame(width:38,height:38).background(Circle().fill(look.soft))
                VStack(alignment:.leading,spacing:3) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
            }
            if !done {PillButton(title:button,look:look,style:next ? .filled : .plain,wide:narrow && next,action:action).layoutPriority(1).disabled(!enabled)}
        }.padding(20).background(RoundedRectangle(cornerRadius:Corner.card).fill(look.raised))
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                PadNotices(model:model,look:look,style:style,actions:actions)
                step(1,"Pair Your PS5","Required to transfer saves between your PS5 and this \(Here.device).",done:model.isPaired,next:!model.isPaired,"Pair") {actions.go(.console)}
                step(2,"Sign in to GarlicSaves","GarlicSaves decrypts and encrypts your saves.",done:model.signedIn,next:model.isPaired && !model.signedIn,"Sign In",actions.signIn)
                step(3,"Import Your Saves","Your PS5 keeps its own copy.",done:false,next:model.isPaired && model.signedIn,"Import",enabled:model.importObstacle==nil,actions.download)
                Text("Already have save files? Drop them anywhere on this page.").font(.subheadline).foregroundStyle(.secondary).padding(.top,6)
            }.frame(maxWidth:760).padding(narrow ? 20 : 40).frame(maxWidth:.infinity).animation(Motion.glide,value:PadNotices.shown(model))
        }
    }
}
