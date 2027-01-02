import Foundation

/// Reads the text a game stores with a save, such as the title it shows on the
/// console. Read-only: unknown or damaged files simply give no text.
public enum SaveInfo {
    public static func fields(_ data:Data)->[String:String] {
        let b=[UInt8](data)
        func u16(_ p:Int)->Int {Int(b[p])|Int(b[p+1])<<8}
        func u32(_ p:Int)->Int {u16(p)|u16(p+2)<<16}
        guard b.count>=20,b.count<=65536,Array(b[0..<4])==[0,80,83,70] else{return [:]}
        let keys=u32(8),values=u32(12),count=u32(16)
        guard count>0,count<=256,20+count*16<=b.count,keys>=20+count*16,keys<values,values<=b.count else{return [:]}
        var result:[String:String]=[:]
        for index in 0..<count {
            let p=20+index*16
            let key=keys+u16(p),format=u16(p+2),length=u32(p+4),start=values+u32(p+12)
            // 0x0204 is text. Numbers and binary values are not names.
            guard format==0x0204,key<values,length>0,length<=4096,start<=b.count-length,
                  let end=b[key..<values].firstIndex(of:0),end>key,
                  let name=String(bytes:b[key..<end],encoding:.ascii) else{continue}
            let bytes=b[start..<start+length].prefix{$0 != 0}
            guard let text=String(bytes:bytes,encoding:.utf8) else{continue}
            result[name]=text
        }
        return result
    }
    /// The most specific text available. The main title is only the game's name.
    public static func name(_ fields:[String:String])->String? {
        func clean(_ key:String)->String? {
            guard let value=fields[key] else{return nil}
            let text=value.components(separatedBy:.controlCharacters).joined(separator:" ")
                .split(separator:" ").joined(separator:" ")
            return text.isEmpty ? nil : String(text.prefix(120))
        }
        // Some games repeat the title or the file name, which says nothing new.
        let known=Set([clean("MAINTITLE"),clean("SAVEDATA_DIRECTORY")].compactMap{$0?.lowercased()})
        for key in ["SUBTITLE","DETAIL"] {
            if let text=clean(key),!known.contains(text.lowercased()) {return text}
        }
        return nil
    }
    private static let spare="sce_bu_"
    /// The PS5 keeps a second copy of many saves, with "sce_bu_" in front of the name.
    public static func isBackup(_ slot:String)->Bool {
        let text=slot.lowercased()
        return text.hasPrefix(spare) || text.hasPrefix("sdimg_"+spare)
    }
    /// The file name without what the PS5 puts in front of it.
    public static func plain(_ slot:String)->String {
        var text=slot
        for start in ["sdimg_",spare] where text.lowercased().hasPrefix(start) {text=String(text.dropFirst(start.count))}
        return text
    }
    /// "sdimg_StoryProgression" reads as "Story Progression". Only for showing:
    /// the slot itself keeps its name everywhere else.
    public static func tidy(_ slot:String)->String {
        var text=plain(slot)
        // Codes are not words. Leave them alone.
        guard !text.isEmpty,text.count<=48,text.range(of:"^[0-9A-Fa-f]{12,}$",options:.regularExpression)==nil else{return slot}
        text=text.replacingOccurrences(of:"[_-]+",with:" ",options:.regularExpression)
            .replacingOccurrences(of:"([a-z])([A-Z])",with:"$1 $2",options:.regularExpression)
            .replacingOccurrences(of:"([A-Za-z])([0-9]+)(?= |$)",with:"$1 $2",options:.regularExpression)
        let words=text.split(separator:" ").map {(word:Substring)->String in word.prefix(1).uppercased()+word.dropFirst()}
        return words.isEmpty ? slot : words.joined(separator:" ")
    }
    public static func name(at folder:URL)->String? {
        let file=folder.appendingPathComponent("sce_sys/param.sfo")
        guard let size=(try? file.resourceValues(forKeys:[.fileSizeKey]))?.fileSize,size<=65536,
              let data=try? Data(contentsOf:file) else{return nil}
        return name(fields(data))
    }
}
