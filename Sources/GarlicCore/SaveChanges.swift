import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

public struct SaveChange:Equatable,Sendable,Identifiable {
    public enum Kind:Sendable {case added,removed,changed}
    public let path:String
    public let kind:Kind
    public let before:Int
    public let after:Int
    public var id:String {path}
    public init(path:String,kind:Kind,before:Int,after:Int) {
        self.path=path;self.kind=kind;self.before=before;self.after=after
    }
}
/// Compares an editable save folder with the untouched archive it came from.
public enum SaveChanges {
    private static let keys:Set<URLResourceKey>=[.isDirectoryKey,.isRegularFileKey,.fileSizeKey,.contentModificationDateKey,.attributeModificationDateKey]

    /// Files whose dates are not newer than `extracted` cannot have been edited
    /// or replaced since, so their contents are not read again.
    public static func compare(archive:URL,folder:URL,extracted:Date?)throws->[SaveChange] {
        var original=Dictionary(try ZipArchive(archive).files.map{($0.name,$0)},uniquingKeysWith:{first,_ in first})
        let root=folder.standardizedFileURL.path+"/"
        guard let walker=FileManager.default.enumerator(at:folder,includingPropertiesForKeys:Array(keys)) else {
            throw GarlicError.told("Save folder unavailable.")
        }
        var changes:[SaveChange]=[],count=0
        for case let url as URL in walker {
            try Task.checkCancellation()
            count+=1
            guard count<=20000 else{throw GarlicError.told("Workspace has too many entries")}
            let values=try url.resourceValues(forKeys:keys)
            guard values.isRegularFile==true else{continue}
            let full=url.standardizedFileURL.path
            guard full.hasPrefix(root) else{continue}
            let path=String(full.dropFirst(root.count))
            // Finder and Files leave these behind. They are not part of a save.
            if url.lastPathComponent==".DS_Store" || path.hasPrefix("__MACOSX/") {continue}
            let size=values.fileSize ?? 0
            guard let before=original.removeValue(forKey:path) else {
                changes.append(SaveChange(path:path,kind:.added,before:0,after:size));continue
            }
            if before.size != size {
                changes.append(SaveChange(path:path,kind:.changed,before:before.size,after:size));continue
            }
            if let extracted,let written=values.contentModificationDate,let moved=values.attributeModificationDate,
               max(written,moved)<=extracted {continue}
            if try checksum(url) != before.checksum {
                changes.append(SaveChange(path:path,kind:.changed,before:before.size,after:size))
            }
        }
        changes+=original.values.map{SaveChange(path:$0.name,kind:.removed,before:$0.size,after:0)}
        return changes.sorted{$0.path.localizedStandardCompare($1.path) == .orderedAscending}
    }
    /// One line for all edits together. Two saves from the same archive with the same line are the same.
    public static func sum(_ changes:[SaveChange],in folder:URL)throws->String {
        var hash=SHA256()
        for change in changes.sorted(by:{$0.path<$1.path}) {
            let file=change.kind == .removed ? "" : try LinkFile.read(SaveFiles.url(change.path,in:folder)).sha256
            hash.update(data:Data("\(change.path)\n\(file)\n".utf8))
        }
        return hash.finalize().map{String(format:"%02x",$0)}.joined()
    }
    /// What a save was like when it was encrypted.
    public struct Packed:Codable,Equatable,Sendable {
        public let sum:String
        public let date:Date
        public init(sum:String,date:Date) {self.sum=sum;self.date=date}
    }
    /// When a save was edited last. iPadOS and other apps may touch a file without changing it, which makes its date
    /// newer. As long as the edits are those that were encrypted, that does not count.
    public static func edited(_ changes:[SaveChange],in folder:URL,newest:Date,packed:Packed?)->Date {
        guard let packed,newest>packed.date,(try? sum(changes,in:folder))==packed.sum else{return newest}
        return packed.date
    }
    static func checksum(_ url:URL)throws->UInt32 {
        let input=try FileHandle(forReadingFrom:url)
        defer{try? input.close()}
        var value:UInt32=0
        while let chunk=try input.read(upToCount:Disk.part),!chunk.isEmpty {
            try Task.checkCancellation()
            value=Disk.crc(chunk,after:value)
        }
        return value
    }
}
