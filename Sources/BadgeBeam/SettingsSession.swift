import AppKit

// Only UI state crosses the anonymous pipes. The menu bar process owns the
// preferences, AX objects, badge baselines, history and active alerts.
struct EditorState: Codable, Equatable {
    var prefs = Preferences()
    var access = Access.checking
    var paused = false
    var testing = false
    var statusText = ""
    var apps: [AppRef] = []
    var readings: [String: Reading] = [:]
    var pending: Set<String> = []
    var login = LoginState.off
}

enum EditorAction: Codable, Equatable {
    case add(String), remove(String), update(Watch), interval(Int), volume(Int)
    case setLogin(Bool), refreshLogin
    case togglePause, confirmAll, test(String), reload, authorize
}

enum EditorUpdate: Codable, Equatable {
    case display(EditorState)
    case raise
}

// Each endpoint has just one ordered reader and writer. The reader suspends
// between lines. Writes never block either application's main thread.
@MainActor
final class PipeChannel<Incoming: Decodable, Outgoing: Encodable> {
    private let input: FileHandle
    private let output: FileHandle
    private let writer = DispatchQueue(label: "org.badgebeam.settings.write")
    private var reader: DispatchSourceRead?
    private var buffer = Data()

    init(input: FileHandle, output: FileHandle) {
        self.input = input
        self.output = output
        // A normal close may race the other endpoint's final write.
        _ = fcntl(output.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    func start(receive: @escaping @MainActor (Incoming) -> Void, ended: @escaping @MainActor () -> Void) {
        let fd = input.fileDescriptor
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        reader = source
        source.setCancelHandler { [input] in try? input.close() }
        source.setEventHandler { [weak self] in
            guard let self, let reader = self.reader, !reader.isCancelled else { return }
            do {
                // One consumer owns this descriptor. A short read can split a
                // JSON line anywhere, including within a multibyte character.
                var chunk = [UInt8](repeating: 0, count: 16384)
                let n = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
                if n == -1 && (errno == EAGAIN || errno == EINTR) { return }
                if n > 0 {
                    buffer.append(contentsOf: chunk.prefix(n))
                    while let end = buffer.firstIndex(of: 0x0a) {
                        let packet = try JSONDecoder().decode(Incoming.self, from: buffer[..<end])
                        buffer.removeSubrange(...end)
                        receive(packet)
                    }
                    if buffer.count < 4 * 1024 * 1024 { return }
                }
            } catch { /* End this session if the other endpoint failed. */ }
            close()
            ended()
        }
        source.resume()
    }

    func send(_ value: Outgoing) {
        guard var line = try? JSONEncoder().encode(value) else { return }
        line.append(0x0a)
        writer.async { [output, line] in try? output.write(contentsOf: line) }
    }

    func close() {
        guard let source = reader else { return }
        reader = nil
        source.cancel()
        buffer = Data()
        writer.async { [output] in try? output.close() }
    }
}

// A second invocation of the very same executable, only while the window
// is in use. Closing it reclaims AppKit's view, font and image caches.
@MainActor
final class SettingsSession {
    static let argument = "--settings-window"
    private let process = Process()
    private let channel: PipeChannel<EditorAction, EditorUpdate>

    init() throws {
        let updates = Pipe(), actions = Pipe()
        channel = PipeChannel(input: actions.fileHandleForReading, output: updates.fileHandleForWriting)
        process.executableURL = Bundle.main.executableURL
        process.arguments = [Self.argument]
        process.standardInput = updates
        process.standardOutput = actions
        try process.run()
    }

    func start(receive: @escaping @MainActor (EditorAction) -> Void, ended: @escaping @MainActor () -> Void) {
        channel.start(receive: receive, ended: ended)
    }
    func display(_ state: EditorState) { channel.send(.display(state)) }
    func raise() { channel.send(.raise) }
    func close() { channel.close() }
}

@MainActor final class Editor: NSObject, NSApplicationDelegate {
    private let channel = PipeChannel<EditorUpdate, EditorAction>(
        input: .standardInput, output: .standardOutput)
    private var settings: Settings?

    func applicationDidFinishLaunching(_ notification: Notification) {
        channel.start { [weak self] update in
            guard let self else { return }
            switch update {
            case .display(let state):
                if let settings { settings.display(state) }
                else {
                    let panel = Settings(state: state) { [weak self] action in self?.channel.send(action) }
                    settings = panel
                    panel.show()
                }
            case .raise: settings?.show()
            }
        } ended: { NSApp.terminate(nil) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings?.show()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { channel.close() }
}
