import SwiftUI
import GarlicCore

/// The one place that knows what is running. It feeds the status strip and the
/// system's background popup, and is separate from Model so that frequent
/// updates redraw only the strip.
@MainActor final class WorkProgressStore:ObservableObject {
    enum Kind {
        case decrypt,encrypt,resign
        init(_ operation:GarlicCore.Operation) {
            switch operation {
            case .decrypt:self = .decrypt
            case .encrypt:self = .encrypt
            case .resign:self = .resign
            }
        }
        var title:String {
            switch self {
            case .decrypt:return "Decrypting"
            case .encrypt:return "Encrypting"
            case .resign:return "Re-signing"
            }
        }
    }
    struct Display:Equatable {
        var title:String
        /// The same without the game, for a window that shows the game itself.
        var short:String
        var detail:String
        /// What happens to the save that runs, in a few words.
        var brief:String
        /// The figures alone, for the window that shows every save.
        var figures:String
        /// How many saves were started together.
        var count:Int
        /// Progress of the part that is moving now. Nil while a save waits.
        var current:Double?
        /// Progress of everything that was started together.
        var overall:Double
    }
    @Published private(set) var display:Display?
    var onChange:((Display)->Void)?
    var localize:((String)->String)?

    private struct Entry {
        var step:WorkStep
        var note:String
        var since:Date
        var saves=1
        var speed=TransferSpeed()
        var kind:Kind
    }
    /// Something runs, or is made ready.
    private(set) var isOn=false
    /// What the saves are made ready for, before the first of them runs.
    private var kind:Kind?
    private var subject=""
    private var finished=0
    private var total=0
    private var entries:[UUID:Entry]=[:]
    private var order:[UUID]=[]
    private var highest=0.0
    /// What happened to each job, for Details. It stays after the work is over, until something else begins.
    private(set) var traces:[UUID:WorkTrace]=[:]
    private var ticker:Task<Void,Never>?

    /// Files are made ready, and nothing else runs.
    func prepare(_ operation:GarlicCore.Operation,total count:Int) {
        begin(operation)
        total=max(1,count)
        refresh()
    }
    func begin(_ operation:GarlicCore.Operation?=nil) {
        end()
        isOn=true;kind=operation.map(Kind.init);total=1
        // Keeps the elapsed time moving, and tells the system that background
        // work is alive while the server is busy.
        ticker=Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:1_000_000_000)
                guard !Task.isCancelled else{return}
                self?.refresh()
            }
        }
    }
    func end() {
        ticker?.cancel();ticker=nil
        // Whatever still ran was paused.
        for (id,trace) in traces where !trace.isOver {traces[id]?.pause()}
        isOn=false;kind=nil;subject="";finished=0;total=0;entries=[:];order=[];highest=0
        if display != nil {display=nil}
    }
    func count(finished done:Int,total count:Int,subject name:String="") {
        guard isOn else{return}
        // With more to do, the share that is done is a smaller one.
        if count>total {highest=0}
        finished=max(0,done);total=max(1,count);subject=name
        refresh()
    }
    func forgetTraces() {traces=[:]}
    func update(_ id:UUID,_ news:WorkNews) {traces[id,default:WorkTrace()].tell(news)}
    /// All of it came back, and is being looked at.
    func check(_ id:UUID) {traces[id]?.check()}
    func update(_ id:UUID,_ step:WorkStep,_ operation:GarlicCore.Operation,note:String="",saves:Int=1) {
        guard isOn else{return}
        kind=Kind(operation)
        traces[id,default:WorkTrace()].tell(step)
        var entry=entries[id] ?? Entry(step:step,note:note,since:Date(),saves:saves,kind:Kind(operation))
        if entry.step.stage != step.stage {
            entry.since=Date();entry.speed=TransferSpeed()
        } else if step.total>0,step.total==entry.step.total,step.done<entry.step.done {
            return // A late report must not move the bar backwards.
        }
        entry.step=step;entry.note=note;entry.saves=saves
        if step.done>0 {entry.speed.add(bytes:step.done,at:ProcessInfo.processInfo.systemUptime)}
        if entries[id]==nil {order.append(id)}
        entries[id]=entry
        refresh()
    }
    /// How far one job is, for its own row.
    func step(_ id:UUID)->WorkStep? {entries[id]?.step}
    /// The same in a few words: "309 of 498 MB, 7 MB/s, about 30 seconds left".
    /// - Parameter short: "30 s left", where there is less room.
    func brief(_ id:UUID,short:Bool=false)->String? {entries[id].map {brief($0,short:short)}}
    private func brief(_ entry:Entry,short:Bool=false)->String {
        let step=entry.step
        switch step.stage {
        case .preparing:return "Preparing"
        case .waiting:return entry.note.isEmpty ? "In the queue" : entry.note
        case .processing:return "Processing on GarlicSaves"
        case .uploading,.downloading:return line(entry,short:short)
        }
    }
    /// A save is being packed, maybe together with others that wait.
    var isPreparing:Bool {entries.values.contains{$0.step.stage == .preparing}}
    /// Only while the result comes back; before that nobody knows.
    func secondsLeft(_ id:UUID)->Int? {
        guard let entry=entries[id],entry.step.stage == .downloading else{return nil}
        return entry.speed.secondsRemaining(total:entry.step.total)
    }
    func remove(_ id:UUID) {
        guard entries.removeValue(forKey:id) != nil else{return}
        order.removeAll{$0==id}
        if traces[id]?.isOver == false {traces[id]?.finish()}
        refresh()
    }
    private func text(_ value:String)->String {localize?(value) ?? value}
    private func size(_ bytes:Int64)->String {ByteCountFormatter.string(fromByteCount:bytes,countStyle:.binary)}

    private func line(_ entry:Entry,short:Bool=false)->String {
        let step=entry.step
        guard step.total>0 else{return step.stage == .uploading ? "Uploading" : "Downloading"}
        return TransferWords.line(step.done,step.total,speed:entry.speed.bytesPerSecond,left:entry.speed.secondsRemaining(total:step.total),short:short,size)
    }
    /// Prefer a save whose data is moving, because that is what has numbers.
    private var shown:Entry? {
        let active=order.compactMap{entries[$0]}
        return active.first{$0.step.fraction != nil} ?? active.first{$0.step.stage == .processing} ?? active.first
    }
    private func detail(_ entry:Entry)->String {
        let step=entry.step
        let elapsed=WorkClock.text(Int(Date().timeIntervalSince(entry.since)))
        switch step.stage {
        case .preparing:return entry.note.isEmpty ? text("Preparing…") : text(entry.note)
        case .waiting,.processing:
            return text(entry.note.isEmpty ? "Processing…" : entry.note)+" · "+elapsed
        case .uploading,.downloading:
            var parts:[String]=[]
            if let fraction=step.fraction {
                let percent=Int((fraction*100).rounded(.down))
                parts.append(text(step.stage == .uploading ? "Uploading to GarlicSaves, \(percent)%" : "Downloading from GarlicSaves, \(percent)%"))
                parts.append(size(step.done)+" / "+size(step.total))
            } else {
                parts.append(text(step.stage == .uploading ? "Uploading…" : "Downloading…"))
                if step.done>0 {parts.append(size(step.done))}
            }
            if let speed=entry.speed.bytesPerSecond {parts.append(size(Int64(speed))+"/s")}
            if let left=entry.speed.secondsRemaining(total:step.total) {parts.append(text(TransferWords.left(left)))}
            return parts.joined(separator:" · ")
        }
    }
    private func figures(_ entry:Entry)->String {
        let step=entry.step,elapsed=WorkClock.text(Int(Date().timeIntervalSince(entry.since)))
        switch step.stage {
        case .preparing:return "Preparing"
        case .waiting:return (entry.note.isEmpty ? "In the queue" : entry.note)+", "+elapsed
        case .processing:return "Processing on GarlicSaves, "+elapsed
        case .uploading,.downloading:
            return line(entry)
        }
    }
    private func refresh() {
        guard isOn else{return}
        let shares=entries.values.map{entry->Double in
            entry.step.jobShare*Double(entry.saves)
        }
        highest=max(highest,WorkOverall.fraction(finished:finished,total:total,shares:shares))
        let entry=shown
        var title=text((entry?.kind ?? kind)?.title ?? "Working")
        var short=title
        if !subject.isEmpty {title+=" · "+subject}
        if total>1 {
            let count=text("\(min(finished,total)) of \(total) done")
            title+=" · "+count;short+=" · "+count
        }
        let now=entry.map{figures($0)} ?? "Preparing"
        let next=Display(title:title,short:short,detail:entry.map{detail($0)} ?? text("Preparing…"),brief:entry.map{brief($0)} ?? "Preparing",
                         figures:total>1 ? "\(min(finished,total)) of \(total) done, "+now.prefix(1).lowercased()+now.dropFirst() : now,count:total,
                         current:entry?.step.fraction,overall:highest)
        guard next != display else{return}
        display=next
        onChange?(next)
    }
}

