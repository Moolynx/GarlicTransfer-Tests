import Foundation

/// What to offer next for a save, from the newest facts about it.
public enum SaveNextStep:Equatable,Sendable {
    case decrypt,edit,encrypt,upload,done
    public static func next(decrypted:Date?,edited:Date?,encrypted:Date?,uploaded:Date?,passed:Date?=nil)->SaveNextStep {
        guard decrypted != nil || encrypted != nil else{return .decrypt}
        // It went to the PS5 with a copy that was only made for that.
        if let edited,let passed,passed>=max(edited,encrypted ?? .distantPast) {return .done}
        if let edited,edited>(encrypted ?? .distantPast) {return .encrypt}
        if let encrypted {return (uploaded ?? .distantPast)>=encrypted ? .done : .upload}
        return .edit
    }
}
/// Which older downloads a clean-up may remove.
public enum SaveCleanup {
    public struct Copy:Equatable,Sendable {
        public let id:UUID
        /// The same save on the console, for example a user and a slot name.
        public let slot:String
        public let date:Date
        public init(id:UUID,slot:String,date:Date) {self.id=id;self.slot=slot;self.date=date}
    }
    /// Keeps the newest copies of every save. A save that was downloaded once is
    /// never removed, however old it is.
    public static func removable(_ copies:[Copy],keep:Int,protected:Set<UUID>)->Set<UUID> {
        var result=Set<UUID>()
        for group in Dictionary(grouping:copies,by:\.slot).values {
            let sorted=group.sorted{$0.date==$1.date ? $0.id.uuidString<$1.id.uuidString : $0.date>$1.date}
            result.formUnion(sorted.dropFirst(max(1,keep)).map(\.id))
        }
        return result.subtracting(protected)
    }
}
/// When interrupted work may continue without being asked again.
public enum AutoResume {
    public enum Reason:Equatable,Sendable {case backgroundEnded,connectionLost}
    public static let limit=3
    public static func reason(for error:Error,expired:Bool)->Reason? {
        if expired {return .backgroundEnded}
        // An upload that broke before a job existed is safe to send again. A
        // reply from the server, such as "too large", is not a lost connection.
        if case .notSent? = error as? GarlicError {return .connectionLost}
        return error is URLError && GarlicSaves.isPassing(error) ? .connectionLost : nil
    }
    /// Never continue past a submission whose outcome is unknown.
    public static func allowed(attempts:Int,waiting:Int,unconfirmed:Int)->Bool {
        attempts<limit && waiting>0 && unconfirmed==0
    }
}
