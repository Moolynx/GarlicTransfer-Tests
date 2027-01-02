import SwiftUI
import UIKit
import GarlicCore

@MainActor final class EditorModel:ObservableObject {
    enum Look:CaseIterable {case number,text,hex}
    enum Panel {case value,search}
    private(set) var bytes:EditableBytes?
    private(set) var copy:UUID
    private(set) var path:String
    @Published private(set) var title:String
    @Published private(set) var problem:String?
    /// Goes up with every change, so the table draws again.
    @Published private(set) var revision=0
    @Published private(set) var cursor=0
    @Published private(set) var kind:ValueKind = .int
    /// Longer than a number when a text or hex match is chosen.
    @Published private(set) var marked:Int?
    @Published private(set) var jump=0
    @Published var big=false
    @Published var signed=false
    @Published var mode:Look = .number
    @Published var query=""
    @Published private(set) var hits:[ByteSearch.Hit]=[]
    @Published private(set) var more=false
    @Published private(set) var searched=""
    @Published private(set) var searching=false
    @Published var notice:String?
    private var was:(offset:Int,kind:ValueKind,text:String)?
    private var task:Task<Void,Never>?
    let point:Character=(Locale.current.decimalSeparator ?? ".").first ?? "."

    init(copy:UUID,path:String="",title:String="") {self.copy=copy;self.path=path;self.title=title}
    var name:String {path.split(separator:"/").last.map(String.init) ?? path}
    var count:Int {bytes?.count ?? 0}
    var length:Int {marked ?? kind.size}
    func open(_ url:URL,copy id:UUID,path file:String,title text:String) {
        do {
            bytes=try EditableBytes(url:url)
            copy=id;path=file;title=text;problem=nil;was=nil;cursor=0;marked=nil
        } catch {problem=error.localizedDescription}
        revision+=1;jump+=1
    }
    func fail(_ text:String) {problem=text}
    func select(_ offset:Int,kind value:ValueKind?=nil,length:Int?=nil,scroll:Bool=false) {
        guard offset>=0,offset<count else{return}
        cursor=offset;marked=length
        if let value {kind=value}
        if scroll {jump+=1}
    }
    func value(_ kind:ValueKind,at offset:Int?=nil)->String? {
        bytes.flatMap{ByteValues.text($0.read(offset ?? cursor,kind.size),as:kind,big:big,signed:signed)}
    }
    /// 12450 becomes 12,450 or 12 450, whatever the iPad uses.
    func shown(_ text:String)->String {
        if let number=Int64(text) {return number.formatted()}
        if let number=UInt64(text) {return number.formatted()}
        return text.contains("e") ? text : text.replacingOccurrences(of:".",with:String(point))
    }
    var words:String {
        let part=bytes?.read(cursor,8) ?? []
        return String(part.map{(32..<127).contains($0) ? Character(UnicodeScalar($0)) : "·"})
    }
    var previous:String? {
        guard let was,was.offset==cursor,was.kind==kind,let now=value(kind),now != was.text else{return nil}
        return shown(was.text)
    }
    /// False when the text does not fit there.
    func change(_ kind:ValueKind,to text:String)->Bool {
        guard let bytes,let new=ByteValues.bytes(text,as:kind,point:point,big:big,signed:signed),cursor+new.count<=count else{return false}
        let old=value(kind)
        if bytes.write(new,at:cursor),let old,was?.offset != cursor || was?.kind != kind {was=(cursor,kind,old)}
        self.kind=kind;marked=nil;revision+=1
        return true
    }
    func change(words text:String)->Bool {
        let new=Array(text.utf8)
        guard let bytes,!new.isEmpty,cursor+new.count<=count else{return false}
        bytes.write(new,at:cursor);marked=new.count;revision+=1
        return true
    }
    func undo() {if let edit=bytes?.undo() {select(edit.offset,length:edit.old.count,scroll:true);revision+=1}}
    func redo() {if let edit=bytes?.redo() {select(edit.offset,length:edit.new.count,scroll:true);revision+=1}}
    func save()->Bool {
        do {try bytes?.save();revision+=1;return true}
        catch {notice=error.localizedDescription;return false}
    }
    private var patterns:[ByteSearch.Pattern] {
        switch mode {
        case .number:return ByteSearch.number(query,point:point,big:big)
        case .text:return ByteSearch.words(query)
        case .hex:return ByteSearch.bytes(query)
        }
    }
    func search() {
        task?.cancel();hits=[];more=false;searched=""
        let patterns=patterns,text=query
        guard let bytes,!text.isEmpty else{searching=false;return}
        guard !patterns.isEmpty else{notice=mode == .hex ? "Type pairs such as A2 30." : "Type a number.";searching=false;return}
        searching=true
        let url=bytes.url,overlay=bytes.overlay
        task=Task { [weak self] in
            let work=Task.detached(priority:.userInitiated){try ByteSearch.find(patterns,in:url,overlay:overlay)}
            let found=try? await withTaskCancellationHandler(operation:{try await work.value},onCancel:{work.cancel()})
            guard !Task.isCancelled,let self else{return}
            self.searching=false
            self.show(found?.hits ?? [],more:found?.more ?? false,for:text)
        }
    }
    func show(_ list:[ByteSearch.Hit],more many:Bool,for text:String) {
        hits=list;more=many;searched=text
        if let first=list.first {choose(first)}
    }
    func choose(_ hit:ByteSearch.Hit) {
        if case .value(let kind)=hit.kind {select(hit.offset,kind:kind,scroll:true)} else {select(hit.offset,length:hit.length,scroll:true)}
    }
    func go(to text:String)->Bool {
        guard let place=ByteValues.address(text),place<count else{return false}
        select(place,scroll:true)
        return true
    }
}

// MARK: The bytes
private struct HexMetrics {
    let font:UIFont
    let cell:CGFloat
    let columns:Int
    let row:CGFloat=26
    init(width:CGFloat) {
        // 16 bytes a row when there is room, or else 8.
        columns=width>=560 ? 16 : 8
        let letters=CGFloat(columns==16 ? 78 : 45),size=min(15,max(10,(width-28)/letters/0.602))
        font=UIFont.monospacedSystemFont(ofSize:size,weight:.regular)
        cell=("0" as NSString).size(withAttributes:[.font:font]).width
    }
    func byte(_ index:Int)->CGFloat {14+cell*(10+CGFloat(index)*3+(index>=8 ? 1 : 0))}
    func letter(_ index:Int)->CGFloat {byte(columns-1)+cell*(4+CGFloat(index))}
    func index(at x:CGFloat)->Int? {
        for index in 0..<columns where x>=byte(index)-cell*0.5 && x<byte(index)+cell*2.5 {return index}
        for index in 0..<columns where x>=letter(index) && x<letter(index)+cell {return index}
        return nil
    }
}
private final class HexCell:UITableViewCell {
    final class Canvas:UIView {
        var paint:((CGRect)->Void)?
        override func draw(_ rect:CGRect) {paint?(bounds)}
    }
    let canvas=Canvas()
    override init(style:UITableViewCell.CellStyle,reuseIdentifier:String?) {
        super.init(style:style,reuseIdentifier:reuseIdentifier)
        backgroundColor = .clear;selectionStyle = .none
        canvas.backgroundColor = .clear;canvas.contentMode = .redraw;canvas.frame=contentView.bounds;canvas.autoresizingMask=[.flexibleWidth,.flexibleHeight]
        contentView.addSubview(canvas)
    }
    required init?(coder:NSCoder) {nil}
}
/// The bytes of the file. Only the rows on screen are read.
private struct HexTable:UIViewRepresentable {
    @ObservedObject var editor:EditorModel
    let look:PadLook
    let width:CGFloat
    func makeCoordinator()->Keeper {Keeper(editor)}
    func makeUIView(context:Context)->UITableView {
        let table=UITableView(frame:.zero,style:.plain)
        table.backgroundColor = .clear;table.separatorStyle = .none;table.estimatedRowHeight=0
        table.dataSource=context.coordinator;table.delegate=context.coordinator
        table.register(HexCell.self,forCellReuseIdentifier:"row")
        table.addGestureRecognizer(UITapGestureRecognizer(target:context.coordinator,action:#selector(Keeper.tapped(_:))))
        // One thing for VoiceOver. Sixty thousand rows would bring it to a halt.
        table.isAccessibilityElement=true;table.accessibilityElements=[]
        table.accessibilityLabel="Bytes of the file"
        context.coordinator.table=table
        return table
    }
    func updateUIView(_ table:UITableView,context:Context) {
        let keeper=context.coordinator
        keeper.accent=UIColor(look.accent);keeper.ground=UIColor(look.ground)
        keeper.show(width:width,revision:editor.revision,jump:editor.jump)
    }
    @MainActor final class Keeper:NSObject,UITableViewDataSource,UITableViewDelegate {
        /// A table cannot hold every row of a very large file, so it shows a part
        /// that moves along while scrolling.
        private static let window=60_000
        let editor:EditorModel
        weak var table:UITableView?
        var accent=UIColor.systemYellow
        var ground=UIColor.systemBackground
        private var metrics=HexMetrics(width:640)
        private var width:CGFloat=0
        private var base=0
        private var revision = -1
        private var jump = -1
        init(_ editor:EditorModel) {self.editor=editor}
        private var total:Int {(editor.count+metrics.columns-1)/metrics.columns}
        private var rows:Int {min(Self.window,max(0,total-base))}
        func show(width value:CGFloat,revision number:Int,jump count:Int) {
            guard let table else{return}
            if value != width {width=value;metrics=HexMetrics(width:value);table.rowHeight=metrics.row;base=0;table.reloadData();jump = -1}
            else if number != revision {table.reloadData()}
            else {table.visibleCells.forEach{($0 as? HexCell)?.canvas.setNeedsDisplay()}}
            revision=number
            if jump != count {jump=count;reveal(editor.cursor/metrics.columns)}
        }
        private func reveal(_ row:Int,_ tries:Int=0) {
            guard let table,total>0 else{return}
            // A table without a height would put the first row behind its top.
            guard table.bounds.height>metrics.row*4 || tries>20 else{DispatchQueue.main.async {[weak self] in self?.reveal(row,tries+1)};return}
            if row<base || row>=base+rows {
                base=max(0,min(row-Self.window/2,total-Self.window));table.reloadData()
            }
            table.layoutIfNeeded()
            let path=IndexPath(row:row-base,section:0)
            if table.indexPathsForVisibleRows?.dropFirst(2).dropLast(3).contains(path) != true {table.scrollToRow(at:path,at:.middle,animated:false)}
        }
        func scrollViewDidScroll(_ view:UIScrollView) {
            guard let table,total>Self.window else{return}
            let top=Int(view.contentOffset.y/metrics.row),step=Self.window/3
            var move=0
            if top>Self.window-step/2,base+Self.window<total {move=min(step,total-Self.window-base)}
            else if top<step/2,base>0 {move = -min(step,base)}
            guard move != 0 else{return}
            base+=move
            table.reloadData()
            view.contentOffset.y-=CGFloat(move)*metrics.row
        }
        func tableView(_ table:UITableView,numberOfRowsInSection section:Int)->Int {rows}
        func tableView(_ table:UITableView,cellForRowAt path:IndexPath)->UITableViewCell {
            let cell=table.dequeueReusableCell(withIdentifier:"row",for:path) as? HexCell ?? HexCell(style:.default,reuseIdentifier:"row")
            let start=(base+path.row)*metrics.columns
            cell.canvas.paint={[weak self] _ in self?.paint(start)}
            cell.canvas.setNeedsDisplay()
            return cell
        }
        private func paint(_ start:Int) {
            guard let bytes=editor.bytes else{return}
            let line=bytes.read(start,metrics.columns),top=(metrics.row-metrics.font.lineHeight)/2
            func write(_ text:String,_ x:CGFloat,_ color:UIColor) {(text as NSString).draw(at:CGPoint(x:x,y:top),withAttributes:[.font:metrics.font,.foregroundColor:color])}
            let here=editor.cursor/metrics.columns*metrics.columns==start
            write(String(format:"%08X",start),14,here ? .label : .secondaryLabel)
            // One light box behind everything that is chosen.
            let first=max(start,editor.cursor),last=min(start+line.count,editor.cursor+editor.length)-1
            let edited=bytes.isChanged(editor.cursor) || (first<=last && (first...last).contains{bytes.isChanged($0)})
            if first<=last {
                (edited ? accent.withAlphaComponent(0.28) : UIColor.label).setFill()
                let left=metrics.byte(first-start)-4,right=metrics.byte(last-start)+metrics.cell*2+4
                UIBezierPath(roundedRect:CGRect(x:left,y:2,width:right-left,height:metrics.row-4),cornerRadius:4).fill()
            }
            for (index,byte) in line.enumerated() {
                let place=start+index,chosen=first<=last && place>=first && place<=last,changed=bytes.isChanged(place)
                let color:UIColor=changed ? accent : (chosen && !edited ? ground : (byte==0 && !chosen ? .tertiaryLabel : .label))
                write(String(format:"%02X",byte),metrics.byte(index),color)
                let letter=(32..<127).contains(byte)
                write(letter ? String(UnicodeScalar(byte)) : "·",metrics.letter(index),changed ? accent : (letter ? .secondaryLabel : .tertiaryLabel))
            }
        }
        @objc func tapped(_ gesture:UITapGestureRecognizer) {
            guard let table else{return}
            let point=gesture.location(in:table)
            guard let path=table.indexPathForRow(at:point),let index=metrics.index(at:point.x) else{return}
            editor.select((base+path.row)*metrics.columns+index)
        }
    }
}
private struct HexHeading:View {
    let width:CGFloat
    var body:some View {
        let metrics=HexMetrics(width:width)
        Canvas {context,size in
            func write(_ text:Text,_ x:CGFloat) {context.draw(text.font(Font(metrics.font as CTFont)).foregroundStyle(.secondary),at:CGPoint(x:x,y:size.height/2),anchor:.leading)}
            write(Text("Address"),14)
            for index in 0..<metrics.columns {write(Text(verbatim:String(format:" %X",index)),metrics.byte(index))}
            write(Text("Text"),metrics.letter(0))
        }.frame(height:34).accessibilityHidden(true)
    }
}

// MARK: The value at one place
private struct ValueRow:View {
    let name:LocalizedStringKey
    let value:String
    let on:Bool
    let look:PadLook
    let choose:()->Void
    let commit:(String)->Bool
    @State private var typing=false
    @State private var text=""
    @State private var wrong=false
    @FocusState private var focus:Bool
    private func finish() {
        guard typing else{return}
        if text==value || commit(text) {typing=false;wrong=false} else {wrong=true}
    }
    var body:some View {
        HStack(spacing:10) {
            Text(name).font(.footnote).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
            Spacer(minLength:8)
            if typing {
                TextField("",text:$text).focused($focus).multilineTextAlignment(.trailing).font(.subheadline.weight(.medium)).monospacedDigit()
                    .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit(finish)
                    .foregroundStyle(wrong ? Tone.red : Color.primary)
                    .padding(.horizontal,12).frame(maxWidth:150).frame(height:34).overlay {RoundedRectangle(cornerRadius:Corner.small).strokeBorder(wrong ? Tone.red : Color.secondary,lineWidth:1)}
                    .onChange(of:focus) {_,now in if !now {finish();typing=false;wrong=false}}
                    .onChange(of:text) {_,_ in wrong=false}
            } else {
                Text(verbatim:value).font(.system(.subheadline, weight: on ? .medium : .regular)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal,on ? 12 : 0).frame(height:34).overlay {if on {RoundedRectangle(cornerRadius:Corner.small).strokeBorder(Color.secondary.opacity(0.7),lineWidth:1)}}
            }
        }
        .frame(minHeight:44).overlay(alignment:.bottom) {Rectangle().fill(look.line).frame(height:1)}.contentShape(Rectangle())
        .onTapGesture {guard !typing,value != "–" else{return};choose();text=value;typing=true;DispatchQueue.main.async {focus=true}}
        .accessibilityElement(children:.combine).accessibilityAddTraits(.isButton)
    }
}
private struct TwoWay:View {
    let name:LocalizedStringKey
    let first:LocalizedStringKey
    let second:LocalizedStringKey
    let look:PadLook
    @Binding var on:Bool
    private func half(_ title:LocalizedStringKey,_ value:Bool)->some View {
        Button {on=value} label:{
            Text(title).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(on==value ? Color.primary : Color.secondary)
                .frame(maxWidth:.infinity,minHeight:34).background {if on==value {Capsule().fill(look.soft)}}.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on==value ? .isSelected : [])
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text(name).font(.footnote).foregroundStyle(.secondary)
            HStack(spacing:0) {half(first,false);half(second,true)}.padding(3).background(Capsule().fill(look.soft.opacity(0.5)))
        }
    }
}

/// Every byte of a file: look for a value and change it. The page around it saves.
struct HexEditor:View {
    @ObservedObject var model:Model
    @ObservedObject var editor:EditorModel
    let look:PadLook
    /// In a narrow window the two sides come one at a time.
    @Binding var panel:EditorModel.Panel?
    let ask:(AppQuestion)->Void
    @State private var width:CGFloat=1194
    @State private var place=""
    @State private var wrongPlace=false
    @State private var narrowing=false
    @FocusState private var finding:Bool
    /// From this width on, both sides are always there.
    static let room:CGFloat=1000
    private var wide:Bool {width>=Self.room}
    private var changed:Bool {editor.bytes?.unsaved == true}
    private func name(_ kind:ValueKind)->LocalizedStringKey {
        switch kind {
        case .byte:return "8-bit"
        case .word:return "16-bit"
        case .int:return "32-bit"
        case .long:return "64-bit"
        case .float:return "Float 32-bit"
        case .double:return "Float 64-bit"
        }
    }
    private var value:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                Text("At \(String(format:"%08X",editor.cursor))").font(.subheadline.weight(.semibold)).monospacedDigit()
                Group {
                    if let old=editor.previous {Text("Was \(old)").foregroundStyle(look.accent)} else {Text("Tap a value to change it").foregroundStyle(.secondary)}
                }.font(.footnote).padding(.top,6).padding(.bottom,10)
                Rectangle().fill(look.line).frame(height:1)
                ForEach(ValueKind.allCases,id:\.self) {kind in
                    ValueRow(name:name(kind),value:editor.value(kind).map(editor.shown) ?? "–",on:editor.kind==kind && editor.marked==nil,look:look,
                             choose:{editor.select(editor.cursor,kind:kind)},commit:{text in editor.change(kind,to:text)}).id("\(kind)-\(editor.cursor)")
                }
                ValueRow(name:"Text",value:editor.words,on:false,look:look,choose:{},commit:{text in editor.change(words:text)}).id("text-\(editor.cursor)")
                TwoWay(name:"Byte order",first:"Little-endian",second:"Big-endian",look:look,on:$editor.big).padding(.top,22)
                TwoWay(name:"Can be negative",first:"No",second:"Yes",look:look,on:$editor.signed).padding(.top,18)
            }.padding(.horizontal,22).padding(.vertical,22)
        }.scrollDismissesKeyboard(.interactively)
    }
    private func tab(_ mode:EditorModel.Look,_ name:LocalizedStringKey)->some View {
        Button {editor.mode=mode} label:{
            Text(name).font(.footnote.weight(.medium)).lineLimit(1).foregroundStyle(editor.mode==mode ? Color.primary : Color.secondary)
                .frame(maxWidth:.infinity,minHeight:34).background {if editor.mode==mode {Capsule().fill(look.soft)}}.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(editor.mode==mode ? .isSelected : [])
    }
    private func kind(_ hit:ByteSearch.Hit)->LocalizedStringKey {
        switch hit.kind {
        case .value(let kind):return name(kind)
        case .text:return "Text"
        case .hex:return "Hex"
        }
    }
    private func row(_ hit:ByteSearch.Hit)->some View {
        let on=editor.cursor==hit.offset
        let now:String
        if case .value(let kind)=hit.kind {now=editor.value(kind,at:hit.offset).map(editor.shown) ?? ""} else {now=""}
        let touched=(hit.offset..<hit.offset+hit.length).contains{editor.bytes?.isChanged($0) == true}
        return Button {editor.choose(hit);if !wide {panel=nil}} label:{
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text(verbatim:String(format:"%08X",hit.offset)).font(.footnote).monospacedDigit().foregroundStyle(Color.primary)
                    Text(kind(hit)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength:8)
                Text(verbatim:now).font(.footnote).monospacedDigit().foregroundStyle(touched ? look.accent : Color.primary).lineLimit(1)
            }.padding(.horizontal,12).frame(minHeight:52).background {if on {RoundedRectangle(cornerRadius:Corner.row).fill(look.soft)}}.contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.horizontal,-12).accessibilityAddTraits(on ? .isSelected : [])
    }
    private var search:some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                Text("Search").font(.subheadline.weight(.semibold)).padding(.bottom,12).accessibilityAddTraits(.isHeader)
                HStack(spacing:8) {
                    Image(systemName:"magnifyingglass").font(.system(size:14)).foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField(LocalizedStringKey(editor.mode == .number ? "A number you see in the game" : (editor.mode == .text ? "A name or a word" : "A2 30 00 00")),text:$editor.query)
                        .font(.subheadline).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search).focused($finding).onSubmit {editor.search()}
                    if editor.searching {ProgressView().controlSize(.small)}
                }.padding(.horizontal,14).frame(height:44).overlay {RoundedRectangle(cornerRadius:Corner.small).strokeBorder(look.line.opacity(2),lineWidth:1)}
                HStack(spacing:0) {tab(.number,"Number");tab(.text,"Text");tab(.hex,"Hex")}
                    .padding(3).background(Capsule().fill(look.soft.opacity(0.5))).padding(.top,10)
                if !editor.searched.isEmpty {
                    HStack {
                        (editor.hits.count==1 ? Text("1 match") : (editor.more ? Text("More than \(editor.hits.count) matches") : Text("\(editor.hits.count) matches"))).font(.footnote).foregroundStyle(.secondary)
                        Spacer(minLength:8)
                        if editor.mode == .number,editor.hits.count>1 {PillButton(title:"Refine Search",look:look,style:.plain,height:ButtonHeight.row) {narrowing=true}}
                    }.frame(minHeight:44).padding(.top,14)
                    ForEach(editor.hits.prefix(300)) {hit in row(hit)}
                    if editor.hits.count>300 {Text("The first 300 are listed.").font(.caption).foregroundStyle(.secondary).padding(.top,10)}
                }
                Text("Go To").font(.subheadline.weight(.semibold)).padding(.top,28).padding(.bottom,12).accessibilityAddTraits(.isHeader)
                TextField("Address, such as 1CDBC",text:$place).font(.subheadline).textInputAutocapitalization(.characters).autocorrectionDisabled().submitLabel(.go)
                    .foregroundStyle(wrongPlace ? Tone.red : Color.primary).padding(.horizontal,14).frame(height:44).background(RoundedRectangle(cornerRadius:Corner.small).fill(look.soft.opacity(0.6)))
                    .onSubmit {wrongPlace = !editor.go(to:place);if !wrongPlace && !wide {panel=nil}}.onChange(of:place) {_,_ in wrongPlace=false}
            }.padding(.horizontal,22).padding(.vertical,22)
        }.scrollDismissesKeyboard(.interactively)
    }
    private var bytes:some View {
        GeometryReader {space in
            VStack(spacing:0) {
                HexHeading(width:space.size.width)
                HexTable(editor:editor,look:look,width:space.size.width)
            }
        }
    }
    private func side<Content:View>(_ content:Content,_ size:CGFloat)->some View {content.frame(width:size).frame(maxHeight:.infinity).background(look.raised).clipShape(RoundedRectangle(cornerRadius:Corner.card))}
    var body:some View {
        VStack(spacing:0) {
            if let problem=editor.problem {
                ContentUnavailableView {Label("This file cannot be opened",systemImage:"doc")} description:{Text(verbatim:problem)}.frame(maxHeight:.infinity)
            } else {
                HStack(spacing:14) {
                    if wide {side(value,236)}
                    bytes.padding(.vertical,6).background(look.raised).clipShape(RoundedRectangle(cornerRadius:Corner.card))
                    if wide {side(search,264)}
                }
                .overlay(alignment:panel == .value ? .leading : .trailing) {
                    if !wide,let panel {
                        ZStack(alignment:panel == .value ? .leading : .trailing) {
                            Color.black.opacity(0.4).clipShape(RoundedRectangle(cornerRadius:Corner.card)).onTapGesture {self.panel=nil}.accessibilityHidden(true)
                            if panel == .value {side(value,min(300,width*0.85))} else {side(search,min(320,width*0.85))}
                        }.transition(.opacity)
                    }
                }.comes(panel != nil)
            }
        }
        .background {Button("Search") {if !wide {panel = .search};finding=true}.keyboardShortcut("f",modifiers:.command).opacity(0).accessibilityHidden(true)}
        .onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in width=value}
        .onChange(of:editor.big) {_,_ in if editor.mode == .number,!editor.searched.isEmpty {editor.search()}}
        .onChange(of:editor.notice) {_,notice in if let notice {ask(.notice("Editor",notice));editor.notice=nil}}
        .sheet(isPresented:$narrowing) {
            NarrowWindow(model:model,editor:editor,look:look,unsaved:changed) {narrowing=false}
        }
    }
}
/// Compare with a newer save, so only the places that followed the game are left.
private struct NarrowWindow:View {
    @ObservedObject var model:Model
    @ObservedObject var editor:EditorModel
    let look:PadLook
    let unsaved:Bool
    let close:()->Void
    @State private var chosen:UUID?
    @State private var number=""
    @State private var working=false
    @State private var note:String?
    private var saves:[SaveEntry] {
        let root=model.rootSave(editor.copy),all=model.gameEntries()
        guard let game=all.first(where:{$0.entries.contains{$0.id==root}}) else{return []}
        return game.entries.filter{$0.id != root && $0.editable != nil}.sorted{$0.saved>$1.saved}
    }
    private func step(_ index:Int,_ text:LocalizedStringKey,@ViewBuilder _ more:()->some View)->some View {
        HStack(alignment:.top,spacing:16) {
            Text(index,format:.number).font(.footnote.weight(.medium)).frame(width:28,height:28).background(Circle().fill(look.soft))
            VStack(alignment:.leading,spacing:12) {Text(text).font(.callout).padding(.top,4);more()}
            Spacer(minLength:0)
        }
    }
    private func find() {
        guard let entry=saves.first(where:{$0.id==chosen}),let copy=entry.editable?.id else{return}
        let hits=editor.hits,text=number,point=editor.point,big=editor.big,name=editor.path,from=editor.copy
        working=true;note=nil
        Task {
            defer{working=false}
            do {
                let mine=try await model.shelves.folder(of: from),folder=try await model.shelves.folder(of: copy)
                let work=Task.detached(priority:.userInitiated) {()->(String,[ByteSearch.Hit])? in
                    let old=try SaveFiles.list(mine,changes:[]),new=try SaveFiles.list(folder,changes:[])
                    guard let wanted=old.first(where:{$0.path==name})?.shown(among:old),let file=new.first(where:{$0.shown(among:new)==wanted}) else{return nil}
                    return (file.path,try ByteSearch.narrow(hits,to:text,point:point,big:big,in:SaveFiles.url(file.path,in:folder)))
                }
                guard let found=try await work.value else{note="That save has no file with this name.";return}
                guard !found.1.isEmpty else{note="No place holds the new number. The game may store it in another way.";return}
                editor.open(try SaveFiles.url(found.0,in:folder),copy:copy,path:found.0,title:entry.title)
                editor.query=text
                editor.show(found.1,more:false,for:text)
                close()
            } catch {note=error.localizedDescription}
        }
    }
    var body:some View {
        VStack(spacing:0) {
            WindowTitle(title:"Refine Search",close:close) {EmptyView()}
            ScrollView {
                VStack(alignment:.leading,spacing:26) {
                    Text("\(editor.searched) is in \(editor.hits.count) places. This finds the one that counts.").font(.subheadline).foregroundStyle(.secondary)
                    step(1,"Spend or earn some in the game, then save.") {EmptyView()}
                    step(2,"Import the save again, decrypt it and pick it here.") {
                        if saves.isEmpty {Text("There is no other decrypted save of this game yet.").font(.footnote).foregroundStyle(.secondary)}
                        else {
                            PanelButton(look:look,inside:true,lines:{
                                saves.map{entry in PanelLine(entry.title,model.when(entry.saved),id:entry.id.uuidString,mark:entry.id==chosen ? .tick : nil) {chosen=entry.id}}
                            }) {_ in
                                HStack {
                                    let entry=saves.first{$0.id==chosen}
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(verbatim:entry?.title ?? "Choose a save").font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
                                        if let entry {Text("Saved \(model.when(entry.saved,inside:true))").font(.footnote).foregroundStyle(.secondary)}
                                    }
                                    Spacer(minLength:8)
                                    Image(systemName:"chevron.down").font(.system(size:12,weight:.semibold)).foregroundStyle(.secondary)
                                }.padding(.horizontal,16).frame(minHeight:56).background(RoundedRectangle(cornerRadius:Corner.row).fill(look.soft)).contentShape(Rectangle())
                            }
                        }
                    }
                    step(3,"Type the number you see now.") {
                        TextField("",text:$number).font(.body).monospacedDigit().keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
                            .padding(.horizontal,16).frame(width:200,height:48).overlay {RoundedRectangle(cornerRadius:Corner.row).strokeBorder(Color.secondary.opacity(0.6),lineWidth:1)}
                    }
                    if unsaved {WindowNote(text:Text("Save your changes first. The editor continues with the save you pick."),look:look)}
                    if let note {WindowNote(text:Text(verbatim:note),look:look)}
                }.padding(.horizontal,26).padding(.vertical,12)
            }
            PillButton(title:"Find the Ones That Match",look:look,style:.filled,height:ButtonHeight.main,wide:true,action:find)
                .disabled(chosen==nil || number.isEmpty || unsaved || working).padding(.horizontal,26).padding(.top,12).padding(.bottom,22)
        }
        .background(look.raised.ignoresSafeArea()).modifier(WindowSize())
        .onAppear {if chosen==nil {chosen=saves.first?.id}}
    }
}
