import SwiftUI
import GarlicCore

/// Where the page with all games was left. A row is found again by its name, a poster by how far the page was scrolled.
enum GamesPlace {
    case row(String,CGFloat)
    case scrolled(CGFloat)
}

/// The games as rows, with the same facts as on their posters. Their saves are on the page of the game.
struct GamesList:View {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    let games:[GameEntries]
    let look:PadLook
    let style:LibraryStyle
    let actions:PadActions
    let sort:GameSort
    let turned:Bool
    let choose:(GameSort)->Void
    let picking:Bool
    @Binding var picked:Set<UUID>
    let pull:PullStore
    let flight:CoverFlight
    /// Tells the flight of a cover where it begins.
    let lift:(GameEntries,CGRect)->Void
    /// Nobody sees the list look for its place.
    @State private var settled=true
    @State private var room=CGSize(width:1000,height:700)
    /// Where the list begins on the screen.
    @State private var top:CGFloat=0

    private struct Columns {
        var status:CGFloat=0
        var date:CGFloat=0
        var size:CGFloat=0
        /// No columns at all. The status is under the name.
        var none=false
    }
    private var padding:CGFloat {room.width<700 ? 20 : 40}
    /// A small part of the screen.
    private var narrow:Bool {room.width<560}
    /// Narrow windows drop the date column, then all of them.
    private var columns:Columns {
        let wide=room.width-padding*2
        if wide<620 {return Columns(none:true)}
        if wide<820 {return Columns(status:wide*0.26,size:wide*0.13)}
        return Columns(status:wide*0.18,date:wide*0.17,size:wide*0.09)
    }
    private func title(_ name:LocalizedStringKey,_ value:GameSort)->some View {
        Button {choose(value)} label:{
            HStack(spacing:4) {
                Text(name)
                if sort==value {Image(systemName:turned ? "arrow.up" : "arrow.down").font(.system(size:10,weight:.semibold)).accessibilityHidden(true)}
            }.foregroundStyle(sort==value ? Color.primary : Color.secondary).frame(minHeight:34).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint(Text("Sorts the list")).accessibilityAddTraits(sort==value ? .isSelected : [])
    }
    /// The parts every row has: name, status, date and size, and room for the arrow.
    private func row<Name:View,Status:View,Day:View,Size:View,End:View>(@ViewBuilder name:()->Name,@ViewBuilder status:()->Status,@ViewBuilder date:()->Day,@ViewBuilder size:()->Size,@ViewBuilder end:()->End)->some View {
        let columns=columns
        return HStack(spacing:12) {
            name().frame(maxWidth:.infinity,alignment:.leading)
            if columns.status>0 {status().frame(width:columns.status,alignment:.leading)}
            if columns.date>0 {date().frame(width:columns.date,alignment:.leading)}
            if columns.size>0 {size().monospacedDigit().frame(width:columns.size,alignment:.trailing)}
            end().frame(width:12)
        }.font(.subheadline).lineLimit(1)
    }
    private var heading:some View {
        row {title("Name",.name)} status:{Text("Status")} date:{title("Last Saved",.saved)} size:{title("Size",.size)} end:{Color.clear.frame(height:1)}
            .font(.footnote).foregroundStyle(.secondary).frame(height:34)
    }
    private func edited(_ game:GameEntries)->Int {game.tops.filter{$0.step == .encrypt}.count}
    private func status(_ game:GameEntries)->String {
        let tops=game.tops,count=tops.count,saves=count==1 ? "1 save" : "\(count) saves"
        let edited=edited(game),ready=tops.filter{$0.step == .upload}.count,open=tops.filter{$0.editable != nil}.count
        if edited>0 {return saves+", \(edited) edited"}
        if ready>0 {return saves+", \(ready) ready to upload"}
        if tops.allSatisfy({$0.step == .done}) {return saves+", sent"}
        return saves+(open==0 ? ", encrypted" : open==count ? ", decrypted" : ", \(open) decrypted")
    }
    private func gameRow(_ game:GameEntries)->some View {
        // Earlier copies are only ticked on the page of the game.
        let ids=Set(game.tops.map(\.id)),state=SaveTicks.state(ids,ticked:picked,available:ids),ink=edited(game)>0 ? look.accent : Color.secondary
        func toggle() {picked=SaveTicks.toggled(ids,ticked:picked,available:ids)}
        return row {
            HStack(spacing:14) {
                if picking {SaveTickButton(state:state,name:game.name,look:look,action:toggle)}
                CoverPicture(titleID:game.id,accent:look.accent,enabled:look.covers,width:40,height:50,corner:Corner.small,picture:library.pictures[game.id]).flies(flight,game.id)
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:game.name).font(.callout.weight(.medium)).foregroundStyle(.primary).lineLimit(narrow ? 2 : 1).multilineTextAlignment(.leading)
                    Group {
                        if columns.none {
                            ViewThatFits(in:.horizontal) {
                                HStack(spacing:10) {GameBadge(id:game.id);Text(verbatim:status(game)).foregroundStyle(ink)}
                                Text(verbatim:status(game)).foregroundStyle(ink)
                            }
                        } else {GameBadge(id:game.id)}
                    }.font(.footnote).foregroundStyle(.secondary)
                }
            }
        } status:{Text(verbatim:status(game)).foregroundStyle(ink)} date:{Text(verbatim:model.when(game.saved)).foregroundStyle(.secondary)}
        size:{Text(verbatim:model.size(model.room(game))).foregroundStyle(.secondary)}
        end:{Image(systemName:"chevron.right").font(.system(size:12,weight:.semibold)).foregroundStyle(.tertiary).opacity(picking ? 0 : 1).accessibilityHidden(true)}
        .padding(.vertical,narrow ? 8 : 0).frame(minHeight:66)
        // Rows that are ticked stand out a little.
        .background(Rectangle().fill(picking && state == .on ? look.raised : Color.clear)).contentShape(Rectangle())
        .onTapGesture(coordinateSpace:.global) {place in
            if picking {toggle()} else {
                leave(game.id,place)
                if let cover=cover(at:place) {lift(game,cover)}
                actions.go(.game(game.id))
            }
        }
        .contextMenu {if !picking {PanelMenuLines(lines:gameLines(model,game,actions))}}
        .accessibilityElement(children:picking ? .contain : .combine).accessibilityAddTraits(picking ? [] : .isButton)
    }

    // MARK: Going back to the same place

    /// Remembers which row was tapped and how far down it stood.
    private func leave(_ row:String,_ place:CGPoint) {library.place=pull.isAtTop ? nil : .row(row,place.y-top)}
    /// Where the cover of the row is that somebody tapped. It begins the row and stands in its middle.
    private func cover(at place:CGPoint)->CGRect? {
        guard let table=pull.scroll as? UICollectionView,let path=table.indexPathForItem(at:table.convert(place,from:nil)),let cell=table.cellForItem(at:path) else{return nil}
        let row=cell.convert(cell.bounds,to:nil)
        return CGRect(x:row.minX+padding,y:row.midY-25,width:40,height:50)
    }
    private func comeBack(_ scroll:ScrollViewProxy) {
        guard case .row(let row,let height)?=library.place else{return}
        library.place=nil
        settled=false
        Task {
            // A list only knows top, middle and bottom. The rest of the way goes unseen.
            scroll.scrollTo(row,anchor:.top)
            await pull.lower {min(height,room.height-60)-25}
            settled=true
        }
    }

    var body:some View {
        ScrollViewReader {(scroll:ScrollViewProxy) in
            List {
                PullRoom(store:pull).plainRow(0)
                if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions).transition(Motion.card).padding(.vertical,8).plainRow(padding)}
                heading.plainRow(padding)
                ForEach(games) {game in
                    gameRow(game).overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}
                        .modifier(SwipedRow(swipes:picking ? nil : RowSwipes(delete:game.entries,model.question(deleting:game.entries,named:game.name),model:model,actions:actions)))
                        .plainRow(padding)
                }
                if games.isEmpty {ContentUnavailableView("Nothing matches your search",systemImage:"magnifyingglass").padding(.top,60).frame(maxWidth:.infinity).plainRow(padding)}
                else {ListHint(text:picking ? "Tick what you want." : "Tap a game to see its saves. Hold it for more.").plainRow(padding)}
            }
            .modifier(PlainRows()).animation(Motion.glide,value:PadNotices.shown(model)).opacity(settled ? 1 : 0)
            .overlay(alignment:.top) {PullWords(store:pull,look:look)}
            .onAppear {comeBack(scroll)}
        }
        .onGeometryChange(for:CGRect.self) {space in space.frame(in:.global)} action:{value in room=value.size;top=value.minY}
    }
}
