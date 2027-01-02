import Foundation

/// What goes back to the PS5 for one version of a game: everything that came over
/// together. The PS5 takes a game's saves as one set, so it is always all of them.
public struct GameSend:Equatable,Sendable {
    public enum State:Equatable,Sendable {
        /// As the PS5 made it. Decrypting alone does not change that.
        case untouched
        /// Changed before and already on the PS5.
        case sent
        /// Changed, and it still has to be encrypted.
        case edited
        /// Changed and encrypted, waiting to be sent.
        case ready
        public var waiting:Bool {self == .edited || self == .ready}
    }
    public struct Save:Equatable,Identifiable,Sendable {
        public let id:UUID
        /// The name the PS5 knows the save by.
        public let slot:String
        public let state:State
        /// The copy from the PS5 is still here.
        public let original:Bool
        public let date:Date
        public init(id:UUID,slot:String,state:State,original:Bool,date:Date) {
            self.id=id;self.slot=slot.lowercased();self.state=state;self.original=original;self.date=date
        }
    }
    /// One place on the PS5. It holds one save, so only one of two copies can go.
    public struct Slot:Equatable,Identifiable,Sendable {
        public let id:String
        public let changed:Save?
        public let original:Save?
        /// The user wants the copy from the PS5 back instead of the changed one.
        public let back:Bool
        public var canChoose:Bool {changed != nil && original != nil}
        /// The save that goes, and what it goes as.
        public var save:Save {(back ? original : changed ?? original)!}
        public var state:State {back || changed==nil ? .untouched : changed!.state}
    }
    public let slots:[Slot]
    public var edited:[Slot] {slots.filter{$0.state == .edited}}
    public var changed:Int {slots.filter{$0.state != .untouched}.count}

    /// `back` names the slots whose copy from the PS5 should go. Changes that were
    /// not sent yet stand first, whatever was chosen for them, so no row jumps.
    public init(_ saves:[Save],back:Set<String>=[]) {
        slots=Dictionary(grouping:saves,by:\.slot).compactMap {(name:String,group:[Save])->Slot? in
            let changed=group.filter{$0.state != .untouched}.max {(a:Save,b:Save)->Bool in
                a.state.waiting==b.state.waiting ? a.date<b.date : !a.state.waiting
            }
            let original=group.filter(\.original).max{$0.date<$1.date}
            guard changed != nil || original != nil else{return nil}
            return Slot(id:name,changed:changed,original:original,back:original != nil && changed != nil && back.contains(name))
        }.sorted {(a:Slot,b:Slot)->Bool in
            let x=a.changed?.state.waiting ?? false,y=b.changed?.state.waiting ?? false
            return x==y ? a.id.localizedStandardCompare(b.id) == .orderedAscending : x
        }
    }
}
/// The last good answer about Priority, for when GarlicSaves cannot be asked.
public struct RememberedPriority:Codable,Equatable,Sendable {
    /// Whose answer it was, never shown or sent.
    public let account:String
    public let until:Date?
    public let renews:Bool
    /// Nil when the server said there is no Priority.
    public init?(_ answer:GarlicAccount,account:String,now:Date=Date()) {
        guard answer.hasPriority(at:now) else{return nil}
        self.account=account;until=answer.supporterUntil;renews=answer.renews ?? false
    }
    /// A plan that renews itself does not end because the check could not be made.
    public func active(for account:String,at now:Date=Date())->Bool {
        guard account==self.account else{return false}
        return renews || until.map{$0>now} ?? true
    }
}
