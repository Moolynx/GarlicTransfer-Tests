import SwiftUI
import GarlicCore

/// How a game looks among the covers.
struct GameFace {
    let game:GameEntries
    let headline:String
    /// Something has to be done, or is being done.
    let waiting:Bool
    let bytes:String
    let size:CoverSize
    let narrow:Bool
    let look:PadLook
    let picture:URL?
    /// While games are being ticked.
    let ticked:SaveTicks.State?
    var small:Bool {size == .small}
    var corner:CGFloat {small ? 9 : narrow || size == .medium ? 12 : 14}
    var isOn:Bool {ticked == .on || ticked == .partial}
}
/// The cover of a game, with its ticks and locks.
struct GameCoverFace:View {
    let face:GameFace
    /// Only what is known already, for covers that move.
    var still=false
    @ViewBuilder private var picture:some View {
        if still {CoverStill(titleID:face.game.id,enabled:face.look.covers,picture:face.picture).clipShape(RoundedRectangle(cornerRadius:face.corner))}
        else {CoverPicture(titleID:face.game.id,accent:face.look.accent,enabled:face.look.covers,width:nil,height:nil,corner:face.corner,picture:face.picture)}
    }
    var body:some View {
        picture.aspectRatio(CoverGrid.shape,contentMode:.fit)
            .overlay {if face.isOn {RoundedRectangle(cornerRadius:face.corner).strokeBorder(face.look.button,lineWidth:3)}}
            .overlay(alignment:.topLeading) {if let ticked=face.ticked {TickMark(state:ticked,look:face.look,size:face.small ? 22 : 28,onPicture:true).padding(face.small ? 7 : 10)}}
            .overlay(alignment:.topTrailing) {
                if !face.small {
                    LockCount(game:face.game,color:.white).padding(.horizontal,10).frame(minHeight:30)
                        .background(Capsule().fill(Color.black.opacity(0.62))).padding(8)
                }
            }
    }
}
/// What stands below a cover.
struct GameWords:View {
    let face:GameFace
    private var status:some View {Text(verbatim:face.headline).foregroundStyle(face.waiting ? face.look.accent : Color.secondary).lineLimit(1)}
    private var bytes:some View {Text(verbatim:face.bytes).monospacedDigit().lineLimit(1)}
    /// How it stands, which version it is and its size. Without room for all of it the ID goes, then the flag, then the size.
    private var facts:some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:7) {status;GameBadge(id:face.game.id);Spacer(minLength:0);bytes}
            HStack(spacing:7) {status;GameBadge(id:face.game.id,short:true);Spacer(minLength:0);bytes}
            HStack(spacing:7) {status;Spacer(minLength:0);bytes}
            status
        }
    }
    var body:some View {
        let small=face.small,middle=face.narrow || face.size == .medium
        VStack(alignment:.leading,spacing:4) {
            Text(verbatim:face.game.name).font(.system(small ? .caption : middle ? .subheadline : .callout,weight:.medium)).foregroundStyle(.primary)
                // Every row is as high as the others.
                .lineLimit(small ? 2 : 1,reservesSpace:small).multilineTextAlignment(.leading)
            // The smallest covers only have room for the name.
            if !small {facts.font(.system(middle ? .footnote : .subheadline)).foregroundStyle(.secondary)}
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,small ? 7 : 10)
    }
}
/// A game among the covers, to tap.
struct GameTile:View {
    @ObservedObject var model:Model
    let face:GameFace
    let actions:PadActions
    let flight:CoverFlight
    let tap:()->Void
    @ObservedObject private var regions=GameRegions.shared
    private var spoken:String {[face.game.name,face.headline,face.bytes,regions.words(face.game.id)].filter{!$0.isEmpty}.joined(separator:", ")}
    var body:some View {
        Button(action:tap) {VStack(alignment:.leading,spacing:0) {GameCoverFace(face:face).flies(flight,face.game.id);GameWords(face:face)}.contentShape(Rectangle())}
            .buttonStyle(.plain).hoverEffect(.lift)
            .contextMenu {if face.ticked==nil {PanelMenuLines(lines:gameLines(model,face.game,actions))}}
            .accessibilityElement(children:.ignore).accessibilityLabel(Text(verbatim:spoken))
            .accessibilityAddTraits(face.isOn ? [.isButton,.isSelected] : .isButton).accessibilityValue(face.ticked.map{Text(TickMark.words($0))} ?? Text(verbatim:""))
    }
}
