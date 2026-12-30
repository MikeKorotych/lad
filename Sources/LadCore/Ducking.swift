import Foundation

/// Who listens to a microphone and who sounds at this moment.
public struct Listener: Equatable, Sendable {
    public var name: String
    /// It also plays something: a conversation, not a dictation.
    public var isSounding: Bool

    public init(name: String, isSounding: Bool) { (self.name, self.isSounding) = (name, isSounding) }
}

/// Music steps back while somebody talks, and returns by itself.
public struct Ducking: Equatable, Sendable {
    public enum Reason: Equatable, Sendable { case call(String), dictation(String) }

    public struct Rules: Codable, Equatable, Sendable {
        public var onCalls = true, onDictation = true
        /// What stays of the music.
        public var rest = 0.2
        public init() {}
    }

    /// A microphone that is opened for a moment is not a conversation yet; a pause between two phrases is not its end.
    public static let patience = 0.4, farewell = 2.0

    public private(set) var reason: Reason?
    private var since: Date?
    private var quietSince: Date?
    /// Somebody has turned the music back up by hand: it stays so until this conversation is over.
    private var isWaved = false

    public init() {}

    public var isActive: Bool { reason != nil && !isWaved }

    /// When to look again, even if nothing changes until then.
    public var isWaiting: Bool { reason == nil ? since != nil : quietSince != nil }

    public mutating func look(_ listeners: [Listener], rules: Rules, now: Date = Date()) {
        let found = Self.reason(listeners, rules)
        guard let found else {
            since = nil
            guard reason != nil else { return }
            let start = quietSince ?? now
            quietSince = start
            if now.timeIntervalSince(start) >= Self.farewell { (reason, quietSince, isWaved) = (nil, nil, false) }
            return
        }
        quietSince = nil
        if reason != nil { reason = found; return }
        let start = since ?? now
        since = start
        if now.timeIntervalSince(start) >= Self.patience { (reason, since) = (found, nil) }
    }

    public mutating func wave() { if reason != nil { isWaved = true } }

    private static func reason(_ listeners: [Listener], _ rules: Rules) -> Reason? {
        if rules.onCalls, let call = listeners.first(where: \.isSounding) { return .call(call.name) }
        if rules.onDictation, let dictation = listeners.first(where: { !$0.isSounding }) { return .dictation(dictation.name) }
        return nil
    }
}
