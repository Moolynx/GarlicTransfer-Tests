import Foundation

/// What one save job is doing now. Byte counts are only known while data moves.
public struct WorkStep:Equatable,Sendable {
    public enum Stage:Sendable {case preparing,uploading,waiting,processing,downloading}
    public let stage:Stage
    public let done:Int64
    public let total:Int64
    public init(_ stage:Stage,done:Int64=0,total:Int64=0) {
        self.stage=stage
        self.total=max(0,total)
        self.done=total>0 ? min(max(0,done),total) : max(0,done)
    }
    public var fraction:Double? {total>0 ? Double(done)/Double(total) : nil}
    /// Rough share of a GarlicSaves job completed so far. The server reports no
    /// percentage while a save waits or is processed, so that part is one step.
    public var jobShare:Double {
        switch stage {
        case .preparing:return 0
        case .uploading:return 0.45*(fraction ?? 0)
        case .waiting:return 0.45
        case .processing:return 0.5
        case .downloading:return 0.55+0.45*(fraction ?? 0)
        }
    }
}
public enum WorkOverall {
    /// Progress of a whole batch, from 0 to 1. One job that holds several saves
    /// adds its share once for each of them.
    public static func fraction(finished:Int,total:Int,shares:[Double])->Double {
        guard total>0 else{return 0}
        let active=shares.reduce(0){$0+max(0,$1)}
        return min(1,max(0,(Double(max(0,finished))+active)/Double(total)))
    }
}
/// Recent speed, measured over a short window so that a stall shows up quickly.
public struct TransferSpeed:Sendable {
    private struct Sample:Sendable {let time:TimeInterval;let bytes:Int64}
    private var samples:[Sample]=[]
    private let window:TimeInterval
    public init(window:TimeInterval=8) {self.window=window}
    public mutating func add(bytes:Int64,at time:TimeInterval) {
        if let last=samples.last,bytes<last.bytes || time<last.time {samples=[]}
        samples.append(Sample(time:time,bytes:bytes))
        // Keep one sample from before the window, so there is always a span to measure.
        while samples.count>2,samples[1].time<=time-window {samples.removeFirst()}
    }
    public var bytesPerSecond:Double? {
        guard let first=samples.first,let last=samples.last,last.time-first.time>=1,last.bytes>first.bytes else{return nil}
        return Double(last.bytes-first.bytes)/(last.time-first.time)
    }
    public func secondsRemaining(total:Int64)->Int? {
        guard let speed=bytesPerSecond,let last=samples.last,total>last.bytes else{return nil}
        let seconds=(Double(total-last.bytes)/speed).rounded(.up)
        return seconds<360_000 ? Int(seconds) : nil
    }
}
/// The line every transfer has, in its window, at the bottom and in the activity.
public enum TransferWords {
    /// "309 of 498 MB, 7 MB/s, about 30 seconds left"
    /// - Parameter short: "309 of 498 MB, 7 MB/s, 30 s left"
    public static func line(_ done:Int64,_ total:Int64,speed:Double?,left seconds:Int?,short:Bool=false,_ size:(Int64)->String)->String {
        var parts=[total>0 ? WorkTrace.Step.amount(min(done,total),total,size) : size(done)]
        if let speed {parts.append(size(Int64(speed))+"/s")}
        if let seconds {parts.append(left(seconds,short:short))}
        return parts.joined(separator:", ")
    }
    /// "about 30 seconds left", "about 6 minutes left". Rounded, so the words do not change all the time.
    public static func left(_ seconds:Int,short:Bool=false)->String {
        if short {return seconds<90 ? "\(seconds<12 ? max(1,seconds) : (seconds+2)/5*5) s left" : seconds<5400 ? "\((seconds+30)/60) min left" : "\((seconds+1800)/3600) h left"}
        if seconds<=1 {return "about 1 second left"}
        if seconds<90 {return "about \(seconds<12 ? seconds : (seconds+2)/5*5) seconds left"}
        if seconds<5400 {return "about \((seconds+30)/60) minutes left"}
        return "about \((seconds+1800)/3600) hours left"
    }
}
public enum WorkClock {
    /// 0:45, 12:05 or 1:02:03
    public static func text(_ seconds:Int)->String {
        let value=max(0,seconds),hours=value/3600,minutes=value/60%60,rest=value%60
        return hours>0 ? String(format:"%d:%02d:%02d",hours,minutes,rest) : String(format:"%d:%02d",minutes,rest)
    }
}
