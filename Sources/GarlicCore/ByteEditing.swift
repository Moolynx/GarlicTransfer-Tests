import Foundation

/// How the bytes at one place can be read.
public enum ValueKind:String,CaseIterable,Hashable,Sendable {
    case byte,word,int,long,float,double
    public var size:Int {
        switch self {
        case .byte:return 1
        case .word:return 2
        case .int,.float:return 4
        case .long,.double:return 8
        }
    }
    public var decimal:Bool {self == .float || self == .double}
}
/// Turns bytes into numbers people can read, and back.
public enum ByteValues {
    private static func whole(_ bytes:ArraySlice<UInt8>,big:Bool)->UInt64 {
        (big ? Array(bytes) : bytes.reversed()).reduce(UInt64(0)){$0<<8 | UInt64($1)}
    }
    private static func split(_ value:UInt64,_ size:Int,big:Bool)->[UInt8] {
        let little=(0..<size).map{UInt8(truncatingIfNeeded:value>>(UInt64($0)*8))}
        return big ? little.reversed() : little
    }
    /// Nil when there are not enough bytes left in the file.
    public static func text(_ bytes:[UInt8],as kind:ValueKind,big:Bool=false,signed:Bool=false)->String? {
        guard bytes.count>=kind.size else{return nil}
        let value=whole(bytes[bytes.startIndex..<bytes.startIndex+kind.size],big:big)
        switch kind {
        case .float:return plain(Double(Float(bitPattern:UInt32(value))),short:"\(Float(bitPattern:UInt32(value)))")
        case .double:return plain(Double(bitPattern:value),short:"\(Double(bitPattern:value))")
        default:
            guard signed else{return String(value)}
            let shift=UInt64(64-kind.size*8)
            return String(Int64(bitPattern:value<<shift)>>Int64(shift))
        }
    }
    private static func plain(_ value:Double,short:String)->String {
        if value.isNaN {return "NaN"}
        if value.isInfinite {return value<0 ? "-∞" : "∞"}
        return short.hasSuffix(".0") ? String(short.dropLast(2)) : short
    }
    /// Numbers are typed the way the game shows them: 12,450 or 12.450 or 12 450.
    public static func clean(_ text:String,point:Character=".",decimal:Bool)->String {
        var result=""
        for character in text.trimmingCharacters(in:.whitespacesAndNewlines) {
            if character.isNumber || character=="-" || character=="+" || character=="e" || character=="E" {result.append(character)}
            else if character==point && decimal {result.append(".")}
            else if ",.'’_ \u{A0}\u{202F}".contains(character) {continue}
            else {return ""}
        }
        return result
    }
    /// Nil when the text is not a number or does not fit.
    public static func bytes(_ text:String,as kind:ValueKind,point:Character=".",big:Bool=false,signed:Bool=false)->[UInt8]? {
        let number=clean(text,point:point,decimal:kind.decimal)
        switch kind {
        case .float:
            guard let value=Float(number),value.isFinite else{return nil}
            return split(UInt64(value.bitPattern),4,big:big)
        case .double:
            guard let value=Double(number),value.isFinite else{return nil}
            return split(value.bitPattern,8,big:big)
        default:
            let bits=UInt64(kind.size*8)
            if number.hasPrefix("-") {
                guard signed,let value=Int64(number),kind == .long || value >= -(Int64(1)<<Int64(bits-1)) else{return nil}
                return split(UInt64(bitPattern:value),kind.size,big:big)
            }
            guard let value=UInt64(number) else{return nil}
            let most:UInt64=signed ? (UInt64(1)<<(bits-1))-1 : (kind == .long ? .max : (UInt64(1)<<bits)-1)
            return value<=most ? split(value,kind.size,big:big) : nil
        }
    }
    /// "A2 30 00", "a23000" and "0xA2 0x30" all mean the same.
    public static func hex(_ text:String)->[UInt8]? {
        let digits=text.replacingOccurrences(of:"0x",with:"",options:.caseInsensitive).filter{!$0.isWhitespace && $0 != ","}
        guard !digits.isEmpty,digits.count%2==0,digits.count<=512 else{return nil}
        var result:[UInt8]=[],rest=digits[...]
        while !rest.isEmpty {
            guard let byte=UInt8(rest.prefix(2),radix:16) else{return nil}
            result.append(byte);rest=rest.dropFirst(2)
        }
        return result
    }
    public static func address(_ text:String)->Int? {
        let value=text.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:"0x",with:"",options:.caseInsensitive)
        return value.isEmpty ? nil : Int(value,radix:16)
    }
}
/// One change that can be taken back.
public struct ByteEdit:Equatable,Sendable {
    public let offset:Int
    public let old:[UInt8]
    public let new:[UInt8]
}
/// A file whose bytes can be changed but never added or removed. Changes stay in
/// memory until they are saved, and only the parts on screen are read.
public final class EditableBytes {
    public let url:URL
    public let count:Int
    private let input:FileHandle
    private var stamp:Date?
    private var changed:[Int:UInt8]=[:]
    private var done:[ByteEdit]=[]
    private var undone:[ByteEdit]=[]
    private var block:(start:Int,bytes:[UInt8])=(0,[])
    private static let blockSize=65536

    public init(url:URL)throws {
        let values=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard values.isRegularFile==true,values.isSymbolicLink != true else{throw GarlicError.told("This is not a file that can be edited.")}
        self.url=url;count=values.fileSize ?? 0
        input=try FileHandle(forReadingFrom:url)
        stamp=Self.date(url)
    }
    deinit {try? input.close()}
    private static func date(_ url:URL)->Date? {
        (try? FileManager.default.attributesOfItem(atPath:url.path))?[.modificationDate] as? Date
    }
    public var unsaved:Bool {!changed.isEmpty}
    public var canUndo:Bool {!done.isEmpty}
    public var canRedo:Bool {!undone.isEmpty}
    public var overlay:[Int:UInt8] {changed}
    public func isChanged(_ offset:Int)->Bool {changed[offset] != nil}
    private func disk(_ offset:Int)->UInt8? {
        guard offset>=0,offset<count else{return nil}
        if offset<block.start || offset>=block.start+block.bytes.count {
            let start=offset/Self.blockSize*Self.blockSize
            guard (try? input.seek(toOffset:UInt64(start))) != nil,let data=try? input.read(upToCount:Self.blockSize) else{return nil}
            block=(start,[UInt8](data))
        }
        let index=offset-block.start
        return index<block.bytes.count ? block.bytes[index] : nil
    }
    /// The bytes as they will be saved. Shorter at the end of the file.
    public func read(_ offset:Int,_ length:Int)->[UInt8] {
        guard offset>=0,length>0 else{return []}
        var result:[UInt8]=[];result.reserveCapacity(length)
        for place in offset..<min(count,offset+length) {
            guard let byte=changed[place] ?? disk(place) else{break}
            result.append(byte)
        }
        return result
    }
    private func put(_ bytes:[UInt8],_ offset:Int) {
        for (index,byte) in bytes.enumerated() {
            let place=offset+index
            changed[place]=disk(place)==byte ? nil : byte
        }
    }
    /// False when nothing changes or the bytes do not fit in the file.
    @discardableResult public func write(_ bytes:[UInt8],at offset:Int)->Bool {
        guard offset>=0,!bytes.isEmpty,offset+bytes.count<=count else{return false}
        let old=read(offset,bytes.count)
        guard old.count==bytes.count,old != bytes else{return false}
        done.append(ByteEdit(offset:offset,old:old,new:bytes));undone=[]
        put(bytes,offset)
        return true
    }
    @discardableResult public func undo()->ByteEdit? {
        guard let edit=done.popLast() else{return nil}
        put(edit.old,edit.offset);undone.append(edit)
        return edit
    }
    @discardableResult public func redo()->ByteEdit? {
        guard let edit=undone.popLast() else{return nil}
        put(edit.new,edit.offset);done.append(edit)
        return edit
    }
    /// Only the changed bytes are written, so a large save is stored at once.
    public func save()throws {
        guard !changed.isEmpty else{return}
        let size=try FileManager.default.attributesOfItem(atPath:url.path)[.size] as? NSNumber
        guard size?.intValue==count,Self.date(url)==stamp else{throw GarlicError.told("This file was changed somewhere else. Close the editor and open it again.")}
        let output=try FileHandle(forUpdating:url)
        do {
            var run:[UInt8]=[],start=0
            for place in changed.keys.sorted() {
                if place != start+run.count {
                    if !run.isEmpty {try output.seek(toOffset:UInt64(start));try output.write(contentsOf:Data(run))}
                    run=[];start=place
                }
                run.append(changed[place] ?? 0)
            }
            if !run.isEmpty {try output.seek(toOffset:UInt64(start));try output.write(contentsOf:Data(run))}
            try output.synchronize();try output.close()
        } catch {try? output.close();throw error}
        changed=[:];block=(0,[]);stamp=Self.date(url)
    }
}

/// Finds a number, a text or bytes anywhere in a file.
public enum ByteSearch {
    public enum Kind:Hashable,Sendable {case value(ValueKind),text,hex}
    public struct Hit:Identifiable,Hashable,Sendable {
        public let offset:Int
        public let length:Int
        public let kind:Kind
        public var id:String {"\(offset)-\(kind)"}
        public init(offset:Int,length:Int,kind:Kind) {self.offset=offset;self.length=length;self.kind=kind}
    }
    public struct Found:Sendable {
        public let hits:[Hit]
        /// There were more than fit in the list.
        public let more:Bool
    }
    public struct Pattern:Sendable {
        let bytes:[UInt8]
        let kind:Kind
        /// Not a match when the two bytes after it hold more of the number.
        var short=false
    }
    public static let limit=200_000
    /// Whole numbers are looked for in every size that can hold them.
    public static func number(_ text:String,point:Character=".",big:Bool=false)->[Pattern] {
        var result:[Pattern]=[]
        let negative=text.trimmingCharacters(in:.whitespaces).hasPrefix("-")
        func add(_ kind:ValueKind,short:Bool=false) {
            guard let bytes=ByteValues.bytes(text,as:kind,point:point,big:big,signed:negative),!result.contains(where:{$0.bytes==bytes}) else{return}
            result.append(Pattern(bytes:bytes,kind:.value(kind),short:short))
        }
        let cleaned=ByteValues.clean(text,point:point,decimal:true)
        guard let value=Double(cleaned) else{return []}
        if value.rounded()==value && !cleaned.contains(".") {
            add(.int)
            if result.isEmpty {add(.long)}
            // Small numbers fit in two bytes almost anywhere, so they come last.
            if abs(value)>=256 {add(.word,short:true)}
        }
        add(.float);add(.double)
        return result
    }
    public static func words(_ text:String)->[Pattern] {
        guard !text.isEmpty else{return []}
        var result=[Pattern(bytes:Array(text.utf8),kind:.text)]
        let wide=text.utf16.flatMap{[UInt8(truncatingIfNeeded:$0),UInt8(truncatingIfNeeded:$0>>8)]}
        if wide != result[0].bytes {result.append(Pattern(bytes:wide,kind:.text))}
        return result
    }
    public static func bytes(_ text:String)->[Pattern] {ByteValues.hex(text).map{[Pattern(bytes:$0,kind:.hex)]} ?? []}

    /// `overlay` holds changes that are not saved yet.
    public static func find(_ patterns:[Pattern],in url:URL,overlay:[Int:UInt8]=[:])throws->Found {
        guard let longest=patterns.map(\.bytes.count).max() else{return Found(hits:[],more:false)}
        let input=try FileHandle(forReadingFrom:url)
        defer{try? input.close()}
        let total=Int(try input.seekToEnd()),step=4*1024*1024
        var hits:[Hit]=[],later:[Hit]=[],start=0
        let places=overlay.keys.sorted()
        while start<total {
            try Task.checkCancellation()
            // Blocks overlap, so a match across two of them is not missed.
            try input.seek(toOffset:UInt64(start))
            guard let data=try input.read(upToCount:step+longest+2),!data.isEmpty else{break}
            var block=[UInt8](data)
            for place in places where place>=start && place<start+block.count {block[place-start]=overlay[place] ?? 0}
            for pattern in patterns {
                try scan(block,for:pattern,upTo:min(step,block.count)) {index in
                    let hit=Hit(offset:start+index,length:pattern.bytes.count,kind:pattern.kind)
                    if pattern.short {later.append(hit)} else {hits.append(hit)}
                    return hits.count+later.count<limit*2
                }
            }
            if hits.count>=limit {break}
            start+=step
        }
        // A number inside a larger match is the same number.
        let taken=Set(hits.map(\.offset))
        let all=hits.sorted{$0.offset<$1.offset}+later.filter{!taken.contains($0.offset)}.sorted{$0.offset<$1.offset}
        return Found(hits:Array(all.prefix(limit)),more:all.count>limit || start<total && hits.count>=limit)
    }
    private static func scan(_ block:[UInt8],for pattern:Pattern,upTo end:Int,_ match:(Int)->Bool)throws {
        let bytes=pattern.bytes,size=bytes.count
        guard size>0,block.count>=size else{return}
        // Zeros are everywhere in a save, so look for another byte first.
        let key=bytes.firstIndex{$0 != 0} ?? 0
        try block.withUnsafeBytes {(raw:UnsafeRawBufferPointer)throws->Void in
            guard let base=raw.baseAddress else{return}
            var from=key,checked=0
            let last=min(end-1,block.count-size)+key
            while from<=last,let found=memchr(base+from,Int32(bytes[key]),last-from+1) {
                let place=base.distance(to:UnsafeRawPointer(found)),index=place-key
                let same=bytes.withUnsafeBytes {(wanted:UnsafeRawBufferPointer)->Bool in wanted.baseAddress.map{memcmp($0,base+index,size)==0} ?? false}
                if same,!match(index) {return}
                from=place+1
                checked+=1
                if checked&0xFFFFF==0 {try Task.checkCancellation()}
            }
        }
    }
    /// The places that held the old number and now hold the new one. The save has
    /// to keep its layout, which most games do.
    public static func narrow(_ hits:[Hit],to text:String,point:Character=".",big:Bool=false,in url:URL)throws->[Hit] {
        let file=try EditableBytes(url:url)
        let negative=text.trimmingCharacters(in:.whitespaces).hasPrefix("-")
        var wanted:[ValueKind:[UInt8]]=[:]
        for kind in ValueKind.allCases {wanted[kind]=ByteValues.bytes(text,as:kind,point:point,big:big,signed:negative)}
        var result:[Hit]=[]
        for (index,hit) in hits.enumerated() {
            if index&0xFFF==0 {try Task.checkCancellation()}
            guard case .value(let kind)=hit.kind,let bytes=wanted[kind],file.read(hit.offset,bytes.count)==bytes else{continue}
            result.append(hit)
        }
        return result
    }
}
