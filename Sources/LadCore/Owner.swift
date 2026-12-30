import Darwin
import Foundation

/// Whose sound it is: a helper inside Chrome is Chrome. The same rules as in Puls.
public struct Owner: Hashable, Sendable {
    /// The outermost bundle.
    public let path: String

    /// `nil` for macOS itself and for commands without an app.
    public init?(path: String) {
        guard let end = path.range(of: ".app/"), !Self.isSystem(path) else { return nil }
        self.path = String(path[..<end.lowerBound]) + ".app"
    }

    private init(bundle: String) { path = bundle }

    public init?(pid: pid_t) {
        let own = Self.executable(pid)
        // A simulated app belongs to its simulator and not to whoever has started that one.
        if own.contains("/CoreSimulator/") {
            self.init(bundle: own.range(of: ".app/").map { String(own[..<$0.lowerBound]) + ".app" } ?? own)
            return
        }
        let head = Self.responsible?(pid) ?? 0
        let other = head > 0 && head != pid ? Self.executable(head) : ""
        self.init(path: other.isEmpty ? own : other)
    }

    /// Safari, Music and the like also come with macOS, but they are apps.
    private static func isSystem(_ path: String) -> Bool {
        if ["/System/Applications/", "/System/Cryptexes/App/", "/System/Volumes/Preboot/Cryptexes/App/"].contains(where: path.hasPrefix) { return false }
        return ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/"].contains(where: path.hasPrefix)
    }

    public static func executable(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private static let responsible = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: Responsible.self) }

    /// The command line, the program itself first.
    public static func arguments(_ pid: pid_t) -> [String] {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        return bytes[4..<size].split(separator: 0, omittingEmptySubsequences: true).dropFirst().prefix(count).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Tools start copies of Chrome of their own, hidden or with a separate profile. The one of the person has neither.
    public static func isPersonal(_ arguments: [String]) -> Bool {
        !arguments.contains { $0.hasPrefix("--headless") || $0.hasPrefix("--user-data-dir") || $0.hasPrefix("--remote-debugging") }
    }
}
