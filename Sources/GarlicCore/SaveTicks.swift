import Foundation

/// Tick box rules for grouped saves. A parent only covers the saves below it
/// that can be chosen, so a queued or oversized save never blocks "all".
public enum SaveTicks {
    public enum State:Equatable,Sendable {case unavailable,off,partial,on}

    public static func state(_ ids:Set<UUID>,ticked:Set<UUID>,available:Set<UUID>)->State {
        let choices=ids.intersection(available)
        guard !choices.isEmpty else{return .unavailable}
        let count=choices.intersection(ticked).count
        if count==0 {return .off}
        return count==choices.count ? .on : .partial
    }
    /// A partly ticked parent fills up first; a full one clears.
    public static func toggled(_ ids:Set<UUID>,ticked:Set<UUID>,available:Set<UUID>)->Set<UUID> {
        let choices=ids.intersection(available)
        guard !choices.isEmpty else{return ticked}
        return choices.isSubset(of:ticked) ? ticked.subtracting(choices) : ticked.union(choices)
    }
}
/// What is ticked on the page of a game: whole saves, and of others only some files.
public struct GamePicks:Equatable,Sendable {
    public private(set) var saves:Set<UUID>=[]
    /// The files by save, never all of them. Then the save itself is ticked.
    public private(set) var files:[UUID:Set<String>]=[:]
    public init() {}
    public var count:Int {files.values.reduce(0){$0+$1.count}}
    public func has(_ path:String,of save:UUID)->Bool {saves.contains(save) || files[save]?.contains(path) == true}
    /// Partly, too, when only some files of a save are ticked.
    public func state(_ ids:Set<UUID>)->SaveTicks.State {
        let state=SaveTicks.state(ids,ticked:saves,available:ids)
        return state == .off && ids.contains{files[$0] != nil} ? .partial : state
    }
    public func state(_ paths:[String],of save:UUID)->SaveTicks.State {
        guard !paths.isEmpty else{return .unavailable}
        let count=paths.filter{has($0,of:save)}.count
        return count==0 ? .off : count==paths.count ? .on : .partial
    }
    /// Whole saves: a full group clears, and any other one fills up.
    public mutating func turn(_ ids:Set<UUID>) {
        saves=SaveTicks.toggled(ids,ticked:saves,available:ids)
        for id in ids {files[id]=nil}
    }
    /// Some files of a save.
    /// - Parameter all: every file it has.
    public mutating func turn(_ paths:[String],of save:UUID,all:[String]) {
        let before=Set(all).intersection(saves.contains(save) ? Set(all) : files[save] ?? []),some=Set(paths)
        let now=some.isSubset(of:before) ? before.subtracting(some) : before.union(some)
        saves.remove(save)
        files[save]=nil
        if now.count==all.count {saves.insert(save)} else if !now.isEmpty {files[save]=now}
    }
}
