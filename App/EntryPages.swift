import SwiftUI
import GarlicCore

extension SaveFile {
    /// Without the folder that every file of the save is in.
    func shown(among files:[SaveFile])->String {
        guard let inner=files.first(where:{$0.path.hasSuffix("sce_sys/param.sfo")})?.path.dropLast("sce_sys/param.sfo".count),!inner.isEmpty,path.hasPrefix(inner) else{return path}
        return String(path.dropFirst(inner.count))
    }
}
extension SaveOrder {
    var title:LocalizedStringKey {
        switch self {
        case .name:return "Name"
        case .saved:return "Last Saved"
        case .size:return "Size"
        }
    }
}
extension GameVersion {
    /// The newest save first. Saves of the same age stay in the order of the PS5, and its own backups come last.
    var ordered:[SaveEntry] {
        let list=entries.enumerated().sorted{$0.element.saved==$1.element.saved ? $0.offset<$1.offset : $0.element.saved>$1.element.saved}.map(\.element)
        return list.filter{!$0.isBackup}+list.filter(\.isBackup)
    }
}
/// What a row offers when it is swiped. To the right is what keeps everything, to the left what
/// takes something away. The first one stands at the edge.
struct RowSwipes {
    struct Choice:Identifiable {
        enum Kind {case first,second,delete}
        let id:String
        let kind:Kind
        let action:()->Void
        var color:Color {
            switch kind {
            case .first:return Color(red:0.29,green:0.31,blue:0.34)
            case .second:return Color(red:0.39,green:0.41,blue:0.45)
            case .delete:return Tone.redButton
            }
        }
    }
    var right:[Choice]=[]
    var left:[Choice]=[]
}
@MainActor extension RowSwipes {
    /// Deleting always asks first.
    init(delete entries:[SaveEntry],_ question:@autoclosure ()->AppQuestion,model:Model,actions:PadActions) {
        guard model.canDelete(entries) else{return}
        let question=question()
        left=[Choice(id:"Delete",kind:.delete) {actions.ask(question)}]
    }
    /// A save. An encrypted one has no files to look at.
    init(_ entry:SaveEntry,model:Model,actions:PadActions,files:@escaping ()->Void) {
        self.init(delete:[entry],model.question(deleting:entry),model:model,actions:actions)
        if entry.editable != nil {right.append(Choice(id:"Files",kind:.first,action:files))}
        right.append(Choice(id:"Export",kind:.second) {actions.ask(model.exportQuestion(entry,actions))})
    }
    /// All saves of one date.
    init(_ version:GameVersion,model:Model,actions:PadActions) {
        self.init(delete:version.entries,model.question(deleting:version),model:model,actions:actions)
        right=[Choice(id:"Export",kind:.second) {actions.ask(model.exportQuestion(version,actions))}]
    }
    /// One file inside a decrypted save.
    init(_ file:SaveFile,of copy:UUID,model:Model,actions:PadActions) {
        let free = !model.isLocked(copy)
        if file.state == .removed {
            if free {left=[Choice(id:"Put Back",kind:.second) {model.undoFile(file.path,of:copy)}]}
            return
        }
        right=[Choice(id:"Show in Files",kind:.first) {model.showInFiles([copy])},Choice(id:"Export",kind:.second) {model.exportFile(file.path,of:copy)}]
        guard free else{return}
        let question=model.question(deleting:file,of:copy)
        left=[Choice(id:"Delete",kind:.delete) {actions.ask(question)}]
        if file.state != .same {left.append(Choice(id:"Undo Changes",kind:.second) {model.undoFile(file.path,of:copy)})}
        left.append(Choice(id:"Replace",kind:.first) {actions.replace(copy,file)})
    }
}
struct SwipedRow:ViewModifier {
    let swipes:RowSwipes?
    private func buttons(_ choices:[RowSwipes.Choice])->some View {
        ForEach(choices) {choice in Button(action:choice.action) {Text(LocalizedStringKey(choice.id))}.tint(choice.color)}
    }
    func body(content:Content)->some View {
        content
            .swipeActions(edge:.leading,allowsFullSwipe:false) {buttons(swipes?.right ?? [])}
            .swipeActions(edge:.trailing,allowsFullSwipe:false) {buttons(swipes?.left ?? [])}
    }
}
/// The rows are drawn by the page. The system list adds sliding and pulling.
struct PlainRows:ViewModifier {
    func body(content:Content)->some View {
        content.listStyle(.plain).environment(\.defaultMinListRowHeight,1).scrollContentBackground(.hidden)
    }
}
extension View {
    func plainRow(_ padding:CGFloat)->some View {
        listRowInsets(EdgeInsets(top:0,leading:padding,bottom:0,trailing:padding)).listRowSeparator(.hidden).listRowBackground(Color.clear)
    }
}
struct LockMark:View {
    let open:Bool
    var body:some View {
        Image(systemName:open ? "lock.open" : "lock").font(.system(size:13,weight:.medium)).foregroundStyle(open ? Color.primary : Color.secondary)
            .frame(width:18).accessibilityLabel(Text(LocalizedStringKey(open ? "Decrypted" : "Encrypted")))
    }
}
struct FileState:View {
    let file:SaveFile
    let look:PadLook
    var body:some View {
        switch file.state {
        case .same:EmptyView()
        case .changed:Text("Changed").foregroundStyle(look.accent)
        case .added:Text("Added").foregroundStyle(look.accent)
        case .removed:Text("Deleted").foregroundStyle(Color.secondary)
        }
    }
}
