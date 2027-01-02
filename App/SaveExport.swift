import SwiftUI
import UIKit
import GarlicCore

struct SaveExportRequest:Identifiable {
    let id=UUID()
    let file:URL
    /// Private temporary folder that holds only this export.
    let folder:URL
}
struct FileNotice:Identifiable {
    let id=UUID()
    let title:String
    let message:String
}
enum SaveExportFiles {
    struct Source:Sendable {
        let url:URL
        let name:String
        let group:String
    }
    private static let prefix="SaveExport-"
    static func name(_ value:String)->String {
        let forbidden=CharacterSet(charactersIn:"/\\\0").union(.controlCharacters)
        let clean=value.replacingOccurrences(of:":",with:".").components(separatedBy:forbidden).joined(separator:"-")
            .trimmingCharacters(in:.whitespacesAndNewlines)
        let short=String(clean.prefix(100))
        return short.isEmpty || short=="." || short==".." ? "Saves" : short
    }
    static func makeFolder()throws->URL {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(prefix+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:Disk.unlockedOnce)
        return folder
    }
    /// Private downloads are stored under random names. Copy them under their
    /// PS5 names, in one folder when there is more than one.
    static func copyOriginals(_ sources:[Source],title:String,into folder:URL)throws->URL {
        let fm=FileManager.default
        if sources.count==1 {
            let target=folder.appendingPathComponent(sources[0].name)
            try fm.copyItem(at:sources[0].url,to:target)
            return target
        }
        let root=folder.appendingPathComponent(name(title),isDirectory:true)
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        let grouped=Set(sources.map(\.group)).count>1
        for source in sources {
            var parent=root
            if grouped {
                parent=root.appendingPathComponent(name(source.group),isDirectory:true)
                try fm.createDirectory(at:parent,withIntermediateDirectories:true)
            }
            var target=parent.appendingPathComponent(source.name),copy=2
            while fm.fileExists(atPath:target.path) {
                target=parent.appendingPathComponent("\(copy)",isDirectory:true)
                try fm.createDirectory(at:target,withIntermediateDirectories:true)
                target=target.appendingPathComponent(source.name)
                copy+=1
            }
            try fm.copyItem(at:source.url,to:target)
        }
        return root
    }
}
/// The normal share window: AirDrop, Files, Mail and other apps.
struct ShareWindow:UIViewControllerRepresentable {
    let file:URL
    let onFinish:(Bool)->Void
    func makeUIViewController(context:Context)->UIActivityViewController {
        let window=UIActivityViewController(activityItems:[file],applicationActivities:nil)
        window.completionWithItemsHandler={_,completed,_,_ in onFinish(completed)}
        return window
    }
    func updateUIViewController(_ controller:UIActivityViewController,context:Context){}
}
