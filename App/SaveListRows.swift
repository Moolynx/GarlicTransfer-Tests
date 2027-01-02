import SwiftUI
import GarlicCore

/// A round tick, on a row or on a poster.
struct TickMark:View {
    let state:SaveTicks.State
    let look:PadLook
    var size:CGFloat=26
    /// On a picture the empty circle needs something dark behind it.
    var onPicture=false
    private var full:Bool {state == .on || state == .partial}
    var body:some View {
        ZStack {
            Circle().fill(full ? look.button : onPicture ? Color.black.opacity(0.45) : Color.clear)
            if full {Image(systemName:state == .on ? "checkmark" : "minus").font(.system(size:size*0.46,weight:.bold)).foregroundStyle(look.onButton)}
            else {Circle().strokeBorder(onPicture ? Color.white.opacity(0.9) : Color.secondary.opacity(state == .off ? 0.9 : 0.35),lineWidth:1.6)}
        }.frame(width:size,height:size)
    }
    static func words(_ state:SaveTicks.State)->LocalizedStringKey {
        switch state {
        case .unavailable:return "Unavailable"
        case .off:return "Not selected"
        case .partial:return "Partly selected"
        case .on:return "Selected"
        }
    }
}
/// Takes the place of a tick when something is done and cannot be picked any more.
struct DoneMark:View {
    let look:PadLook
    var size:CGFloat=26
    var body:some View {
        Circle().fill(Tone.green).frame(width:size,height:size)
            .overlay {Image(systemName:"checkmark").font(.system(size:size*0.46,weight:.bold)).foregroundStyle(look.raised)}
    }
}
struct SaveTickButton:View {
    let state:SaveTicks.State
    let name:String
    let look:PadLook
    /// As high as its row, where a tap beside the circle does something else.
    var height:CGFloat=44
    let action:()->Void
    var body:some View {
        Button(action:action) {TickMark(state:state,look:look,size:22).frame(width:32,height:28).contentShape(Rectangle().size(width:48,height:height).offset(x:-8,y:(28-height)/2))}
            .buttonStyle(.borderless).disabled(state == .unavailable)
            .accessibilityLabel(Text(verbatim:name)).accessibilityValue(Text(TickMark.words(state)))
    }
}
