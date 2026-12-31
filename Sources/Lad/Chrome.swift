import AppKit
import LadCore

/// Talks to the person's own Chrome.
///
/// By the number of the process and never by name: with several copies running, macOS hands a message for “Google Chrome” to any of them.
/// Everything here waits for an answer, so it is only called on the queue of `MusicPage`.
enum Chrome {
    enum Problem: Error, Equatable { case closed, noTab, notAllowed, noScripts, silent, other(Int) }

    struct Tab: Equatable { let window: Int, tab: Int }

    static let bundle = "com.google.Chrome"

    /// Whether macOS lets this process talk to Chrome.
    static func greet() throws { _ = try windows(process()) }

    static func process() throws -> pid_t {
        let all = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).map(\.processIdentifier)
        guard let own = all.first(where: { Owner.isPersonal(Owner.arguments($0)) }) else { throw Problem.closed }
        return own
    }

    /// The addresses are asked for in one message per window; nothing runs inside the other tabs.
    static func find(_ part: String, in pid: pid_t) throws -> Tab {
        let count = Int(try windows(pid).int32Value)
        for window in 1...max(1, count) where count > 0 {
            let list = try send("core", "getd", to: pid, direct: property("URL ", of: element("CrTb", all, of: element("cwin", .init(int32: Int32(window)), of: nil))))
            for index in 1...max(1, list.numberOfItems) where list.numberOfItems > 0 {
                if list.atIndex(index)?.stringValue?.contains(part) == true { return Tab(window: window, tab: index) }
            }
        }
        throw Problem.noTab
    }

    static func run(_ script: String, in tab: Tab, of pid: pid_t) throws -> String {
        let answer = try send("CrSu", "ExJa", to: pid, direct: specifier(tab), more: ["JvSc": .init(string: script)])
        return answer.stringValue ?? ""
    }

    static func activeTab(ofWindow window: Int, in pid: pid_t) throws -> Int {
        Int(try send("core", "getd", to: pid, direct: property("acTI", of: element("cwin", .init(int32: Int32(window)), of: nil))).int32Value)
    }

    static func show(_ tab: Int, ofWindow window: Int, in pid: pid_t) throws {
        _ = try send("core", "setd", to: pid, direct: property("acTI", of: element("cwin", .init(int32: Int32(window)), of: nil)), more: ["data": .init(int32: Int32(tab))])
    }

    private static func specifier(_ tab: Tab) -> NSAppleEventDescriptor {
        element("CrTb", .init(int32: Int32(tab.tab)), of: element("cwin", .init(int32: Int32(tab.window)), of: nil))
    }

    private static func windows(_ pid: pid_t) throws -> NSAppleEventDescriptor {
        if ChromeAccess.isRefusedForCheck { throw Problem.notAllowed }
        return try send("core", "cnte", to: pid, direct: .null(), more: ["kocl": .init(typeCode: code("cwin"))])
    }

    // MARK: The words of Apple events

    private static func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private static var all: NSAppleEventDescriptor {
        var value = code("all ")
        return NSAppleEventDescriptor(descriptorType: code("abso"), bytes: &value, length: 4)!
    }

    private static func object(_ want: String, _ form: String, _ data: NSAppleEventDescriptor, of container: NSAppleEventDescriptor?) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(.init(typeCode: code(want)), forKeyword: code("want"))
        record.setDescriptor(.init(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(data, forKeyword: code("seld"))
        record.setDescriptor(container ?? .null(), forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj "))!
    }

    private static func element(_ kind: String, _ which: NSAppleEventDescriptor, of container: NSAppleEventDescriptor?) -> NSAppleEventDescriptor {
        object(kind, "indx", which, of: container)
    }

    private static func property(_ name: String, of container: NSAppleEventDescriptor?) -> NSAppleEventDescriptor {
        object("prop", "prop", .init(typeCode: code(name)), of: container)
    }

    private static func send(_ suite: String, _ event: String, to pid: pid_t, direct: NSAppleEventDescriptor, more: [String: NSAppleEventDescriptor] = [:]) throws -> NSAppleEventDescriptor {
        let message = NSAppleEventDescriptor(eventClass: code(suite), eventID: code(event), targetDescriptor: .init(processIdentifier: pid), returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        message.setParam(direct, forKeyword: code("----"))
        for (key, value) in more { message.setParam(value, forKeyword: code(key)) }
        let reply: NSAppleEventDescriptor
        do { reply = try message.sendEvent(options: [.waitForReply, .neverInteract], timeout: 6) } catch { throw problem((error as NSError).code) }
        if let number = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value, number != 0 { throw problem(Int(number)) }
        return reply.paramDescriptor(forKeyword: code("----")) ?? .null()
    }

    private static func problem(_ code: Int) -> Problem {
        switch code {
        case -1743, -1744: .notAllowed
        case -600, -609: .closed
        case -1712: .silent
        case -1719, -1728: .noTab
        // Chrome: “Executing JavaScript through AppleScript is turned off.”
        case 12: .noScripts
        default: .other(code)
        }
    }
}
