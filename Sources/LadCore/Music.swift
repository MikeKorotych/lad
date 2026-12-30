import Foundation

public struct Track: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var artist: String
    public var art: String?
    public var length: String?
    public init(id: String, title: String, artist: String, art: String? = nil, length: String? = nil) {
        (self.id, self.title, self.artist, self.art, self.length) = (id, title, artist, art, length)
    }
}

public struct Playlist: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var note: String
    public var art: String?
    /// What the page adds to start the list mixed up. Not every list can do that.
    public var shuffle: String?
    public init(id: String, title: String, note: String, art: String? = nil, shuffle: String? = nil) { (self.id, self.title, self.note, self.art, self.shuffle) = (id, title, note, art, shuffle) }
}

/// What the page of YouTube Music tells about itself.
public struct Playing: Codable, Equatable, Sendable {
    public var title: String
    public var artist: String
    public var art: String?
    public var isPlaying: Bool
    public var time: Double
    public var length: Double
    public var isLiked: Bool
    /// The sound has really started: Chrome does not load it in a tab that nobody has seen yet.
    public var isLoaded: Bool
    public var isSignedIn: Bool
    public init(title: String, artist: String, art: String? = nil, isPlaying: Bool, time: Double, length: Double, isLiked: Bool = false, isLoaded: Bool = true, isSignedIn: Bool = true) {
        (self.title, self.artist, self.art, self.isPlaying, self.time) = (title, artist, art, isPlaying, time)
        (self.length, self.isLiked, self.isLoaded, self.isSignedIn) = (length, isLiked, isLoaded, isSignedIn)
    }
}

public struct Queue: Codable, Equatable, Sendable {
    public var tracks: [Track]
    public var current: Int
    public init(tracks: [Track] = [], current: Int = -1) { (self.tracks, self.current) = (tracks, current) }
}

public enum Clock {
    public static func text(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let whole = Int(seconds), hours = whole / 3600
        let tail = String(format: hours > 0 ? "%02d:%02d" : "%d:%02d", whole / 60 % 60, whole % 60)
        return hours > 0 ? "\(hours):\(tail)" : tail
    }
}
