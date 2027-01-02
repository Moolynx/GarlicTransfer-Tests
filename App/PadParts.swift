import SwiftUI
import GarlicCore

/// The colours of the iPad pages, taken from the chosen theme.
struct PadLook {
    let ground:Color
    let raised:Color
    let accent:Color
    let button:Color
    let onButton:Color
    let covers:Bool
    var soft:Color {Color.primary.opacity(0.1)}
    var line:Color {Color.primary.opacity(0.09)}
}
/// What the iPad pages can ask the app to do.
struct PadActions {
    /// Import from the PS5.
    let download:()->Void
    let go:(PadPage)->Void
    /// For another account or region. Gets the game whose page it is, or nil for all games.
    let region:(String?)->Void
    /// Take a shared save into the app: to edit it here, or straight on to the upload.
    let bring:(SharedImport,_ edit:Bool)->Void
    let signIn:()->Void
    /// The PS5 status hangs below its button, and the activity below the clock.
    let dashboard:Binding<Bool>
    let activity:Binding<Bool>
    /// The same in a window of its own, where there is no button for it.
    let showActivity:()->Void
    /// All backups on GarlicSaves, and the one that is on its way.
    let showCloud:()->Void
    let showCloudJob:()->Void
    /// The window that looks at everything a transfer needs.
    let checkSetup:()->Void
    /// The window of what the PS5 is doing.
    let showTransfer:()->Void
    /// The window of what the app decrypts or encrypts.
    let showWork:()->Void
    /// Pick saves in the Files app. The app finds out what they are.
    let pickFiles:()->Void
    /// Send the saves of these games to the PS5. The window asks which copy when there are several.
    let send:(SendChoice)->Void
    /// The encrypted file of a save, for somewhere else. It is made first when there is none, or an old one.
    let exportEncrypted:(SaveEntry)->Void
    /// Opens a save in the editor. Without a path it is the newest file. An encrypted one is decrypted first.
    let open:(SaveEntry,String?)->Void
    let edit:(UUID,SaveFile)->Void
    let replace:(UUID,SaveFile)->Void
    /// Pick a file that is added to this decrypted save.
    let newFiles:(UUID)->Void
    let details:(SaveEntry)->Void
    /// The backups of a game. With a save, only that one is ticked when something comes back.
    let backups:(String,UUID?)->Void
    /// Ask before deleting.
    let ask:(AppQuestion)->Void
}
/// A line of a list with something to wait for in front: the mark sits in the middle of the first line of its text.
struct StepMark<Content:View>:View {
    @ViewBuilder let content:()->Content
    /// Half as high as a capital letter of the text beside it.
    @ScaledMetric(relativeTo:.callout) private var middle:CGFloat=5.6
    var body:some View {
        content().frame(width:22).alignmentGuide(.firstTextBaseline) {$0[VerticalAlignment.center]+middle}.accessibilityHidden(true)
    }
}
/// Beside the name of a save that the PS5 made by itself.
struct BackupTag:View {
    let look:PadLook
    var body:some View {
        Text("PS5 Backup").font(.caption.weight(.medium)).foregroundStyle(Color.secondary).lineLimit(1).fixedSize()
            .padding(.horizontal,8).padding(.vertical,3).background(Capsule().fill(look.soft))
    }
}
/// The grey line below a list, for what cannot be seen.
struct ListHint:View {
    let text:LocalizedStringKey
    var body:some View {
        Text(text).font(.footnote).foregroundStyle(Color.secondary).multilineTextAlignment(.center).frame(maxWidth:.infinity).padding(.vertical,24)
    }
}

/// A rounded button. The filled one is the step the page is about.
struct PillButton:View {
    /// The strong one is for a second step beside the filled one.
    enum Style {case filled,strong,soft,outline,plain}
    let title:LocalizedStringKey
    let look:PadLook
    var style:Style = .soft
    var height:CGFloat=ButtonHeight.normal
    var wide=false
    let action:()->Void
    @Environment(\.isEnabled) private var enabled
    private var ink:Color {
        guard enabled else{return .secondary}
        return style == .filled ? look.onButton : style == .strong ? look.ground : .primary
    }
    @ViewBuilder private var shape:some View {
        switch style {
        case .filled:Capsule().fill(enabled ? look.button : look.soft)
        case .strong:Capsule().fill(enabled ? Color.primary : look.soft)
        case .soft:Capsule().fill(look.soft)
        case .outline:Capsule().strokeBorder(Color.primary.opacity(enabled ? 0.3 : 0.12),lineWidth:1.5)
        case .plain:Color.clear
        }
    }
    var body:some View {
        Button(action:action) {
            Text(title).font(.system(.subheadline, weight: style == .filled || style == .strong ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(ink)
                .padding(.horizontal,style == .plain ? 0 : 18).frame(maxWidth:wide ? .infinity : nil,minHeight:height)
                .background {shape}.contentShape(Capsule().inset(by:min(0,(height-44)/2)))
        }.buttonStyle(.plain).hoverEffect(.highlight)
    }
}
/// Buttons side by side are all as wide as the widest of them, so that none of them looks more important for its words.
struct EvenRow:Layout {
    var spacing:CGFloat=12
    private func widest(_ views:Subviews)->CGFloat {views.map{$0.sizeThatFits(.unspecified).width}.max() ?? 0}
    private func share(_ whole:CGFloat,_ views:Subviews)->CGFloat {max(0,(whole-spacing*CGFloat(views.count-1))/CGFloat(max(1,views.count)))}
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ())->CGSize {
        let own=widest(subviews)*CGFloat(subviews.count)+spacing*CGFloat(max(0,subviews.count-1)),whole=min(own,proposal.width ?? own),one=share(whole,subviews)
        return CGSize(width:whole,height:subviews.map{$0.sizeThatFits(.init(width:one,height:nil)).height}.max() ?? 0)
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) {
        let one=share(bounds.width,subviews)
        for (index,view) in subviews.enumerated() {
            view.place(at:CGPoint(x:bounds.minX+CGFloat(index)*(one+spacing),y:bounds.midY),anchor:.leading,proposal:.init(width:one,height:bounds.height))
        }
    }
}
struct IconButton:View {
    let symbol:String
    let name:LocalizedStringKey
    var background:Color?
    let action:()->Void
    var body:some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:17,weight:.regular)).foregroundStyle(Color.secondary)
                .frame(width:44,height:44).background(Circle().fill(background ?? .clear)).contentShape(Circle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityLabel(Text(name))
    }
}
/// Points right when closed and down when open, in front of what it opens.
struct OpenArrow:View {
    let open:Bool
    let name:String
    let action:()->Void
    var body:some View {
        Button(action:action) {
            Image(systemName:"chevron.right").font(.system(size:12,weight:.semibold)).foregroundStyle(Color.secondary)
                .rotationEffect(.degrees(open ? 90 : 0)).frame(width:28,height:44).contentShape(Rectangle().inset(by:-6))
        }.buttonStyle(.plain)
            .accessibilityLabel(Text(LocalizedStringKey(open ? "Close" : "Open"))+Text(verbatim:" "+name))
    }
}
/// The dots, with everything that is not needed every day.
struct DotsLabel:View {
    var mark:Color?
    var body:some View {
        Image(systemName:"ellipsis").font(.system(size:17,weight:.medium)).foregroundStyle(Color.secondary)
            .frame(width:44,height:44).contentShape(Rectangle())
            .overlay(alignment:.topTrailing) {if let mark {Circle().fill(mark).frame(width:8,height:8).padding(6)}}
    }
}
struct SearchField:View {
    @Binding var text:String
    var focus:FocusState<Bool>.Binding
    let look:PadLook
    var hint:LocalizedStringKey="Search"
    var height:CGFloat=40
    var body:some View {
        HStack(spacing:8) {
            Image(systemName:"magnifyingglass").font(.system(size:15)).foregroundStyle(Color.secondary).accessibilityHidden(true)
            TextField(hint,text:$text).font(.subheadline).textInputAutocapitalization(.never).autocorrectionDisabled().focused(focus)
            if !text.isEmpty {
                Button {text=""} label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}
                    .buttonStyle(.plain).accessibilityLabel(Text("Clear search"))
            }
        }
        .padding(.horizontal,height>40 ? 18 : 14).frame(height:height).background(Capsule().fill(look.raised))
    }
}
/// What a save is doing, or what was last done with it.
struct EntryStatus:View {
    @ObservedObject var model:Model
    @ObservedObject var progress:WorkProgressStore
    let entry:SaveEntry
    let work:EntryWork?
    /// Said behind it, where the row has no columns.
    var after=""
    /// A few words, for the list.
    var brief=false
    private func running(_ work:EntryWork)->String {
        let step=progress.step(work.job)
        let percent=step.map{Int(($0.jobShare*100).rounded(.down))} ?? 0
        guard work.running,step != nil else{
            if work.running,model.consoleBusy {return "Starts when your PS5 is done"}
            switch work.operation {
            case .decrypt:return "Waiting to decrypt"
            case .encrypt:return "Waiting to encrypt"
            case .resign:return "Waiting to re-sign"
            }
        }
        if let left=progress.secondsLeft(work.job) {
            let title=WorkProgressStore.Kind(work.operation).title
            return "\(title), \(TransferWords.left(left))"
        }
        switch work.operation {
        case .decrypt:return "Decrypting, \(percent)%"
        case .encrypt:return "Encrypting, \(percent)%"
        case .resign:return "Re-signing, \(percent)%"
        }
    }
    private func resting()->String {
        switch entry.step {
        case .decrypt:return "Encrypted"
        case .edit:return brief ? "Decrypted" : "Decrypted, no changes yet"
        case .encrypt where entry.new:return "Not on your PS5 yet"
        case .encrypt where brief:return entry.changes==1 ? "Edited, 1 file" : "Edited, \(entry.changes) files"
        case .encrypt:return (entry.changes==1 ? "Edited, 1 file changed" : "Edited, \(entry.changes) files changed")
        case .upload:return brief ? "Ready to upload" : "Encrypted"
        case .done:return "Uploaded to PS5"
        }
    }
    var body:some View {
        if let work {Text(verbatim:running(work)).monospacedDigit()}
        else {Text(verbatim:resting()+after)}
    }
}
/// Problems and finished work, above the saves.
struct PadNotices:View {
    @ObservedObject var model:Model
    let look:PadLook
    let style:LibraryStyle
    let actions:PadActions
    /// The game whose page this is.
    var here:String?
    /// Files are changed on this device, and no window shows that.
    private static func preparing(_ model:Model)->Bool {model.filing>0 && model.offering==0 && model.localJob.job==nil && !model.status.isEmpty}
    static func needed(_ model:Model)->Bool {preparing(model) || model.problem != nil || model.finishedWork != nil}
    /// Changes when a card comes or goes. What lies below glides then.
    static func shown(_ model:Model)->[Bool] {
        [model.problem != nil,model.finishedWork != nil,preparing(model)]
    }
    private func card<Content:View>(@ViewBuilder _ content:()->Content)->some View {
        content().padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(RoundedRectangle(cornerRadius:Corner.card).fill(look.raised))
    }
    private func finished(_ work:FinishedWork)->Text {
        let count=work.saves.count
        let region=model.items.contains {work.saves.contains($0.id) && model.regionWords($0) != nil}
        let title=region ? Text("Region changed") : Text(LocalizedStringKey(work.operation.topic+" finished"))
        return title+Text(verbatim:" · ")+(count==1 ? Text("1 save") : Text("\(count) saves"))
    }
    @ViewBuilder private func next(_ work:FinishedWork)->some View {
        if work.operation == .decrypt {
            if work.saves.count==1,let entry=model.gameEntries().flatMap(\.entries).first(where:{$0.editable.map{work.saves.contains($0.id)} ?? false}) {
                PillButton(title:"Open",look:look,style:.plain) {actions.open(entry,nil)}
            } else {PillButton(title:"Show in Files",look:look,style:.plain) {model.showInFiles(work.saves)}}
        } else if let version=model.version(with:work.saves) {
            PillButton(title:"Upload to PS5",look:look,style:.plain) {actions.send(SendChoice(version))}
        }
        if let game=model.librarySaves().first(where:{work.saves.contains($0.id)})?.gameID,game != here {
            PillButton(title:"Show Game",look:look,style:.plain) {actions.go(.game(game))}
        }
    }
    private func done(_ work:FinishedWork)->some View {
        HStack(spacing:12) {
            Image(systemName:"checkmark").font(.system(size:15,weight:.semibold)).foregroundStyle(Tone.green).accessibilityHidden(true)
            finished(work).font(.subheadline.weight(.medium))
        }
    }
    private var dismiss:some View {
        IconButton(symbol:"xmark",name:"Dismiss") {model.dismissFinishedWork()}
    }
    var body:some View {
        VStack(spacing:12) {
            if model.problem != nil {card {ProblemCard(model:model,style:style,quiet:true)}}
            if let work=model.finishedWork {
                card {
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:12) {
                            done(work).fixedSize()
                            Spacer(minLength:8)
                            next(work).fixedSize()
                            dismiss
                        }
                        VStack(alignment:.leading,spacing:4) {
                            HStack(spacing:12) {done(work);Spacer(minLength:8);dismiss}
                            HStack(spacing:20) {next(work)}
                        }
                    }
                }
            }
            if Self.preparing(model) {
                card {
                    HStack(spacing:12) {
                        ProgressView()
                        Text(verbatim:model.status).font(.callout).lineLimit(2)
                        Spacer(minLength:8)
                        PillButton(title:"Cancel",look:look,style:.plain) {model.stopFiling()}
                    }
                }
            }
        }
    }
}
