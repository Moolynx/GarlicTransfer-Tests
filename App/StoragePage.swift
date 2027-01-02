import SwiftUI
import GarlicCore

/// What each game uses, down to the single copy, and a careful way to free some.
struct StoragePage:View {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    let look:PadLook
    let updateFiles:()->Void
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var open:Set<String>=[]
    @State private var question:AppQuestion?
    @State private var looking=false
    @State private var width:CGFloat=700
    private var narrow:Bool {width<560}
    private static let colors:[Color]=[Color(red:0.48,green:0.61,blue:0.79),Color(red:0.80,green:0.60,blue:0.36),Color(red:0.45,green:0.67,blue:0.55)]
    private struct Copy:Identifiable {
        let id:UUID
        let title:String
        let detail:String
        let bytes:Int64
    }
    private struct Old {
        var saves=Set<UUID>()
        var bytes:Int64=0
    }
    private var old:Old {
        var result=Old()
        // A backup only holds the edited saves, so it needs the copy with all the others.
        let needed=model.backups.isEmpty ? [] : Set(model.gameEntries().flatMap(\.versions).filter{!model.backups(of:$0).isEmpty}.flatMap(\.entries).map(\.id))
        for game in Set(model.librarySaves().filter{$0.kind == .original}.map(\.gameID)) {
            let found=model.olderDownloads(game:game,keep:1,but:needed)
            result.saves.formUnion(found.saves);result.bytes+=found.bytes
        }
        return result
    }
    private var free:Int64? {Model.freeSpace}
    private func names(_ kind:StoredPart.Kind)->LocalizedStringKey {
        switch kind {
        case .original:return "From Your PS5"
        case .decrypted:return "Decrypted"
        case .encrypted:return "Encrypted"
        }
    }
    private func amount(_ game:GameStorage,_ kind:StoredPart.Kind)->Int64 {
        switch kind {
        case .original:return game.originals
        case .decrypted:return game.editable
        case .encrypted:return game.results
        }
    }
    private func total(_ kind:StoredPart.Kind)->Int64 {library.storage.reduce(Int64(0)){$0+amount($1,kind)}}
    private func bar(_ parts:[Int64],height:CGFloat)->some View {
        GeometryReader {space in
            let whole=max(Double(parts.reduce(0,+)),1)
            HStack(spacing:1) {
                ForEach(parts.indices,id:\.self) {index in
                    if parts[index]>0 {Self.colors[index].frame(width:max(2,(space.size.width-2)*Double(parts[index])/whole))}
                }
            }
        }.frame(height:height).clipShape(Capsule()).accessibilityHidden(true)
    }
    private var key:some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:24) {keys}
            VStack(alignment:.leading,spacing:6) {keys}
        }
    }
    @ViewBuilder private var keys:some View {
        ForEach([StoredPart.Kind.original,.decrypted,.encrypted],id:\.self) {kind in
            HStack(spacing:8) {
                Circle().fill(Self.colors[kind.rawValue]).frame(width:8,height:8).accessibilityHidden(true)
                Text(names(kind)).foregroundStyle(.secondary);Text(verbatim:model.size(total(kind))).monospacedDigit()
            }.font(.footnote)
        }
    }
    private func ask(_ ids:Set<UUID>,_ title:String,_ bytes:Int64,_ detail:String) {
        question=AppQuestion(title:"Delete \(title)?",message:model.size(bytes)+". "+"Nothing on your PS5 is touched.",answers:[
            .init(title:"Delete",detail:detail,final:true) {
                Task {await model.delete(ids);model.measureStorage()}
            }])
    }
    private func copies(_ game:GameStorage,_ kind:StoredPart.Kind)->[Copy] {
        let saves=Dictionary(model.librarySaves().map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        return library.parts.filter{$0.game==game.id && $0.kind==kind}.compactMap {(part:StoredPart)->Copy? in
            guard let save=saves[part.id] else{return nil}
            let detail:String
            if kind == .decrypted {
                detail=library.edited[save.id].map{"Edited \(model.when($0,time:false,inside:true))"} ?? "No changes yet"
            } else {detail=model.when(save.date)}
            return Copy(id:save.id,title:model.title(of:save),detail:detail,bytes:part.bytes)
        }
    }
    private func gone(_ kind:StoredPart.Kind)->String {
        switch kind {
        case .original:return "The untouched copy is deleted, with everything made from it"
        case .decrypted:return "Your edits are deleted. The untouched copy from your PS5 stays."
        case .encrypted:return "Your edits stay. It can be encrypted again."
        }
    }
    private func slide(_ allowed:Bool,_ action:@escaping ()->Void)->some ViewModifier {StorageSlide(allowed:allowed && model.canManageSaves,action:action)}
    private func turn(_ key:String) {withAnimation(Motion.glide) {if open.remove(key)==nil {open.insert(key)}}}
    @ViewBuilder private func row(_ game:GameStorage)->some View {
        let ids=Set(library.parts.filter{$0.game==game.id}.map(\.id)).intersection(model.deletable)
        HStack(spacing:8) {
            OpenArrow(open:open.contains(game.id),name:game.game) {turn(game.id)}
            CoverPicture(titleID:game.id,accent:look.accent,enabled:look.covers,width:34,height:42,corner:Corner.small,picture:library.pictures[game.id])
            VStack(alignment:.leading,spacing:8) {
                Text(verbatim:game.game).font(.callout.weight(.semibold)).lineLimit(1)
                if narrow {bar([game.originals,game.editable,game.results],height:4)}
            }.padding(.leading,4)
            Spacer(minLength:12)
            if !narrow {bar([game.originals,game.editable,game.results],height:5).frame(width:120)}
            Text(verbatim:model.size(game.total)).font(.subheadline).monospacedDigit().frame(width:80,alignment:.trailing)
        }.frame(minHeight:58).contentShape(Rectangle()).onTapGesture {turn(game.id)}
            .modifier(slide(!ids.isEmpty) {ask(ids,game.game,game.total,"The untouched copies are deleted permanently, too")})
        if open.contains(game.id) {
            ForEach([StoredPart.Kind.original,.decrypted,.encrypted],id:\.self) {kind in
                if amount(game,kind)>0 {part(game,kind)}
            }
        }
    }
    @ViewBuilder private func part(_ game:GameStorage,_ kind:StoredPart.Kind)->some View {
        let key=game.id+"-\(kind.rawValue)",list=copies(game,kind)
        HStack(spacing:8) {
            OpenArrow(open:open.contains(key),name:game.game) {turn(key)}
            Circle().fill(Self.colors[kind.rawValue]).frame(width:8,height:8).accessibilityHidden(true)
            Text(names(kind)).font(.subheadline)
            (list.count==1 ? Text("1 copy") : Text("\(list.count) copies")).font(.footnote).foregroundStyle(.secondary)
            Spacer(minLength:12)
            Text(verbatim:model.size(amount(game,kind))).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
        }.padding(.leading,38).frame(minHeight:46).contentShape(Rectangle()).onTapGesture {turn(key)}
        if open.contains(key) {
            ForEach(list) {copy in
                HStack(spacing:10) {
                    Text(verbatim:copy.title).font(.subheadline).lineLimit(1).truncationMode(.middle)
                    Text(verbatim:copy.detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength:12)
                    Text(verbatim:model.size(copy.bytes)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }.padding(.leading,90).frame(minHeight:44)
                    .modifier(slide(model.deletable.contains(copy.id)) {ask([copy.id],copy.title,copy.bytes,gone(kind))})
            }
        }
    }
    private func freeUp(_ old:Old)->some View {
        HStack(spacing:16) {
            VStack(alignment:.leading,spacing:4) {
                Text("Free Up \(model.size(old.bytes))").font(.callout.weight(.medium))
                (old.saves.count==1 ? Text("1 earlier copy you haven't edited or renamed") : Text("\(old.saves.count) earlier copies you haven't edited or renamed")).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength:8)
            PillButton(title:"Review",look:look,style:.plain) {looking=true}
        }.padding(.horizontal,18).padding(.vertical,8).background(RoundedRectangle(cornerRadius:Corner.row).fill(look.raised))
    }
    var body:some View {
        let old=old,used=library.storage.reduce(Int64(0)){$0+$1.total}
        List {
            Group {
                HStack {
                    if library.measuring && library.storage.isEmpty {ProgressView().controlSize(.small)}
                    else {Text(verbatim:model.size(used)).fontWeight(.medium)+Text(verbatim:" ")+Text("used").foregroundStyle(.secondary)}
                    Spacer(minLength:12)
                    if let free {Text("\(model.size(free)) free").foregroundStyle(.secondary)}
                }.font(.subheadline).padding(.bottom,8)
                bar([total(.original),total(.decrypted),total(.encrypted)],height:9)
                key.padding(.vertical,12)
                if !old.saves.isEmpty {freeUp(old).padding(.bottom,14)}
                ForEach(library.storage) {game in row(game).overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}}
                if !model.backups.isEmpty {
                    HStack {
                        Text("Backups").font(.callout.weight(.semibold))
                        Text("In the Files app, the last \(GameBackups.most) of each game").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength:12)
                        Text(verbatim:model.size(model.backups.reduce(Int64(0)){$0+$1.bytes})).font(.subheadline).monospacedDigit()
                    }.frame(minHeight:58).overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}
                }
                HStack {
                    VStack(alignment:.leading,spacing:4) {
                        Text("Temporary Files").font(.callout.weight(.semibold))
                        Text("Deleted automatically after each job").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength:12)
                    Text(verbatim:model.tempBytes==0 ? "None" : model.size(model.tempBytes)).font(.subheadline).monospacedDigit()
                    PillButton(title:"Delete",look:look,height:ButtonHeight.row) {Task {await model.deleteTempFiles()}}
                        .disabled(model.tempBytes==0 || !model.canDeleteTempFiles).padding(.leading,8)
                }.frame(minHeight:64).overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}
                if library.storage.isEmpty && !library.measuring {ContentUnavailableView("No saves yet",systemImage:"internaldrive").frame(maxWidth:.infinity).padding(.top,40)}
                Button(action:updateFiles) {
                    Text(LocalizedStringKey(model.shelving ? "Updating…" : "Copy Missing Saves to the Files App")).font(.subheadline).foregroundStyle(.secondary).frame(minHeight:56)
                }.buttonStyle(.plain).disabled(model.shelving)
            }.listRowInsets(EdgeInsets(top:0,leading:sizeClass == .compact ? 18 : 40,bottom:0,trailing:sizeClass == .compact ? 18 : 40)).listRowSeparator(.hidden).listRowBackground(Color.clear)
        }
        .listStyle(.plain).environment(\.defaultMinListRowHeight,1).scrollContentBackground(.hidden)
        .background(look.ground.ignoresSafeArea()).navigationTitle("Storage").navigationBarTitleDisplayMode(.inline)
        .refreshable {await model.lookAgain()}
        .onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in width=value}
        .asks($question, look)
        .sheet(isPresented:$looking) {OldCopiesWindow(model:model,look:look,ids:old.saves) {looking=false}.modifier(AskRoom(look:look))}
        .task {await model.measureTempFiles();await model.lookForBackups();await model.forgetRemovedFolders();model.refreshLibrary();model.measureStorage()}
        .onChange(of:model.downloads.count) {_,_ in model.measureStorage()}
    }
}
private struct StorageSlide:ViewModifier {
    let allowed:Bool
    let action:()->Void
    func body(content:Content)->some View {
        content.swipeActions(edge:.trailing,allowsFullSwipe:false) {if allowed {Button(action:action) {Text("Delete")}.tint(Tone.redButton)}}
    }
}
/// The earlier copies that can go, to look at before anything is deleted.
private struct OldCopiesWindow:View {
    @ObservedObject var model:Model
    let look:PadLook
    let ids:Set<UUID>
    let close:()->Void
    @State private var chosen:Set<UUID>=[]
    @Environment(\.ask) private var ask
    private var saves:[LibrarySave] {model.librarySaves().filter{ids.contains($0.id)}}
    private var bytes:Int64 {saves.filter{chosen.contains($0.id)}.reduce(Int64(0)){$0+$1.bytes}}
    var body:some View {
        VStack(spacing:0) {
            WindowTitle(title:"Earlier Copies",close:close) {EmptyView()}
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    Text("Older downloads of saves you have a newer copy of. You never edited or renamed them, and no backup needs them.").font(.subheadline).foregroundStyle(.secondary).padding(.bottom,14)
                    ForEach(saves) {save in
                        HStack(spacing:10) {
                            SaveTickButton(state:chosen.contains(save.id) ? .on : .off,name:model.title(of:save),look:look) {if chosen.contains(save.id) {chosen.remove(save.id)} else {chosen.insert(save.id)}}
                            VStack(alignment:.leading,spacing:4) {
                                HStack(spacing:8) {
                                    Text(verbatim:model.title(of:save)).font(.subheadline.weight(.medium)).lineLimit(1)
                                    if save.isBackup {BackupTag(look:look)}
                                }
                                Text(verbatim:save.game+", "+model.when(save.date,inside:true)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength:8)
                            Text(verbatim:model.size(save.bytes)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }.frame(minHeight:58).overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}
                    }
                }.padding(.horizontal,26).padding(.vertical,8)
            }
            VStack(spacing:12) {
                PillButton(title:chosen.count==1 ? "Delete 1 Copy" : "Delete \(chosen.count) Copies",look:look,style:.filled,height:ButtonHeight.main,wide:true) {
                    let ids=chosen
                    ask(AppQuestion(title:ids.count==1 ? "Delete 1 Earlier Copy?" : "Delete \(ids.count) Earlier Copies?",message:"Nothing on your PS5 is touched.",answers:[
                        .init(title:ids.count==1 ? "Delete 1 Copy" : "Delete \(ids.count) Copies",detail:"Frees \(model.size(bytes)). This cannot be undone.",final:true) {
                            close()
                            Task {await model.delete(ids);model.measureStorage()}
                        }]))
                }
                    .disabled(chosen.isEmpty || !model.canManageSaves || !chosen.isSubset(of:model.deletable))
                Text("Deleted copies cannot be brought back. Your current saves stay.").font(.footnote).foregroundStyle(.secondary)
            }.padding(.horizontal,26).padding(.top,12).padding(.bottom,20)
        }
        .background(look.raised.ignoresSafeArea()).modifier(WindowSize())
        .onAppear {chosen=ids}
    }
}
