import Foundation

/// One file inside a decrypted save.
public struct SaveFile:Identifiable,Equatable,Sendable {
    public enum State:Sendable {case same,changed,added,removed}
    public let path:String
    public let bytes:Int64
    public let state:State
    /// Needed by the PS5 or by GarlicSaves. Changing one breaks the save.
    public let system:Bool
    /// When it was last saved. Nil when nobody knows.
    public let date:Date?
    public var id:String {path}
    public var name:String {path.split(separator:"/").last.map(String.init) ?? path}
    public init(path:String,bytes:Int64,state:State,system:Bool,date:Date?=nil) {
        self.path=path;self.bytes=bytes;self.state=state;self.system=system;self.date=date
    }
}
public enum SaveFiles {
    public static func isSystem(_ path:String)->Bool {
        let parts=path.split(separator:"/")
        return parts.contains("sce_sys") || parts.last=="chives.json"
    }
    /// Every file of the save, by name, with what was done to it.
    /// - Parameter dates: when the untouched files were last saved.
    public static func list(_ folder:URL,changes:[SaveChange],dates:[String:Date]=[:])throws->[SaveFile] {
        let keys:Set<URLResourceKey>=[.isRegularFileKey,.fileSizeKey,.contentModificationDateKey]
        guard let walker=FileManager.default.enumerator(at:folder,includingPropertiesForKeys:Array(keys)) else{throw GarlicError.told("Save folder unavailable.")}
        let root=folder.standardizedFileURL.path+"/"
        let known=Dictionary(changes.map{($0.path,$0.kind)},uniquingKeysWith:{first,_ in first})
        var files:[SaveFile]=[]
        for case let url as URL in walker {
            try Task.checkCancellation()
            guard files.count<20000 else{throw GarlicError.told("Workspace has too many entries")}
            let values=try url.resourceValues(forKeys:keys),full=url.standardizedFileURL.path
            guard values.isRegularFile==true,full.hasPrefix(root),url.lastPathComponent != ".DS_Store" else{continue}
            let path=String(full.dropFirst(root.count))
            if path.hasPrefix("__MACOSX/") {continue}
            let state:SaveFile.State
            switch known[path] {
            case .added:state = .added
            case .changed:state = .changed
            default:state = .same
            }
            files.append(SaveFile(path:path,bytes:Int64(values.fileSize ?? 0),state:state,system:isSystem(path),date:state == .same ? dates[path] : values.contentModificationDate))
        }
        files+=changes.filter{$0.kind == .removed}.map{SaveFile(path:$0.path,bytes:Int64($0.before),state:.removed,system:isSystem($0.path))}
        return files.sorted{$0.path.localizedStandardCompare($1.path) == .orderedAscending}
    }
    /// The place of a file in the folder. Never outside of it.
    public static func url(_ path:String,in folder:URL)throws->URL {
        let parts=path.split(separator:"/",omittingEmptySubsequences:false)
        guard !path.isEmpty,!path.contains("\\"),!parts.contains(where:{$0.isEmpty || $0=="." || $0==".."}) else{throw GarlicError.told("Invalid save path")}
        var current=folder
        for part in parts {
            current=current.appendingPathComponent(String(part))
            if (try? current.resourceValues(forKeys:[.isSymbolicLinkKey]))?.isSymbolicLink==true {throw GarlicError.told("Invalid save path")}
        }
        return current
    }
    /// Put another file in its place. The name stays, because the game looks for it.
    public static func replace(_ path:String,in folder:URL,with source:URL,staging:URL)throws {
        let target=try url(path,in:folder),fm=FileManager.default
        guard try source.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile==true else{throw GarlicError.told("Choose a file, not a folder.")}
        try fm.createDirectory(at:staging,withIntermediateDirectories:true)
        let fresh=staging.appendingPathComponent(UUID().uuidString)
        defer{try? fm.removeItem(at:fresh)}
        try fm.copyItem(at:source,to:fresh)
        try put(fresh,at:target)
    }
    /// The folders of a save a new file can go to. Empty text is the save itself.
    public static func folders(_ files:[SaveFile])->[String] {
        let homes=Set(files.filter{!$0.system && $0.state != .removed}.map{$0.path.split(separator:"/").dropLast().joined(separator:"/")})
        return homes.isEmpty ? [""] : homes.sorted{$0.localizedStandardCompare($1) == .orderedAscending}
    }
    /// Where a new file would go.
    public static func path(_ name:String,in home:String)->String {home.isEmpty ? name : home+"/"+name}
    /// Puts a file into the save under its own name. One that is there already is replaced.
    public static func add(_ source:URL,to home:String,in folder:URL,staging:URL)throws {
        let path=path(source.lastPathComponent,in:home),target=try url(path,in:folder),fm=FileManager.default
        guard !isSystem(path),!source.lastPathComponent.hasPrefix(".") else{throw GarlicError.told("The PS5 needs its own files as they are. Choose another file.")}
        guard try source.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile==true else{throw GarlicError.told("Choose a file, not a folder.")}
        try Disk.makeFolder(staging)
        let fresh=staging.appendingPathComponent(UUID().uuidString)
        defer{try? fm.removeItem(at:fresh)}
        try fm.copyItem(at:source,to:fresh)
        try put(fresh,at:target)
    }
    private static func put(_ fresh:URL,at target:URL)throws {
        let fm=FileManager.default
        // The change has to look new, or it would not be noticed.
        try fm.setAttributes([.modificationDate:Date()],ofItemAtPath:fresh.path)
        try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
        // Takes the old file's place in one step, or leaves it as it was.
        guard rename(fresh.path,target.path)==0 else{throw GarlicError.told("The file could not be put in the save.")}
    }
    /// One ZIP with some files of several saves.
    /// - Parameters:
    ///   - parts: where they stand in the ZIP, and which ones. Nil means all of them.
    ///   - others: more files, by name.
    public static func pack(_ parts:[(shelf:String,folder:URL,paths:Set<String>?)],and others:[(name:String,file:URL)],to zip:URL)throws {
        var items:[ZipArchive.Item]=[]
        for part in parts {
            if let paths=part.paths {for path in paths.sorted() {items.append(.init(part.shelf+path,try url(path,in:part.folder)))}}
            else {for one in try SaveFolder.parts(of:part.folder) {items.append(.init(part.shelf+one.path,one.file))}}
        }
        try ZipArchive.pack(items+others.map{.init($0.name,$0.file)},to:zip,smaller:true)
    }
    /// Put back one untouched file from the archive the folder came from.
    public static func restore(_ path:String,in folder:URL,from archive:URL,staging:URL)throws {
        let target=try url(path,in:folder),fm=FileManager.default
        guard try ZipArchive(archive).files.contains(where:{$0.name==path}) else {
            // It was not part of the save, so undoing it means taking it away.
            if fm.fileExists(atPath:target.path) {try fm.removeItem(at:target)}
            return
        }
        let place=staging.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:place,withIntermediateDirectories:true)
        defer{try? fm.removeItem(at:place)}
        try ZipArchive(archive).unpack(to:place,only:path)
        try put(place.appendingPathComponent(path),at:target)
    }
}
