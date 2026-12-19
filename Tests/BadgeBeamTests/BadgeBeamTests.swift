import XCTest
import AppKit
import ServiceManagement
@testable import BadgeBeam

final class BadgeBeamTests: XCTestCase {
    private let a = Watch(app: AppRef(name: "A", path: "/Applications/A.app"))
    private let b = Watch(app: AppRef(name: "B", path: "/Applications/B.app"))

    private func sample(_ text: String?) -> Reading { .value(Badge(text)) }

    func testBaselineAndChanges() {
        var state = BadgeState()
        XCTAssertNil(state.consume(sample("9")))
        XCTAssertNil(state.consume(sample("8")))
        XCTAssertEqual(state.consume(sample("10")), .notify("8 → 10"))
        XCTAssertNil(state.consume(sample("１０")))
        XCTAssertEqual(state.consume(sample(nil)), .clear)
        XCTAssertEqual(state.consume(sample(" ")), .notify("– → •"))
        XCTAssertEqual(state.consume(sample("2")), .notify("• → 2"))
        XCTAssertNil(state.consume(sample("1")))
        XCTAssertEqual(state.consume(sample(nil)), .clear)
        XCTAssertEqual(Badge("１,２３４").number, 1234)
    }

    func testUnknownReadDoesNotClear() {
        var state = MonitorState()
        state.apply([a.id: sample(nil)], watches: [a])
        state.apply([a.id: sample("4")], watches: [a])
        for value in [Reading.missing, .unsupported, .failed] {
            state.apply([a.id: value], watches: [a])
            XCTAssertEqual(state.pending, [a.id])
        }
        state.apply([a.id: sample("4")], watches: [a])
        XCTAssertEqual(state.history.count, 1)
        state.apply([a.id: sample(nil)], watches: [a])
        XCTAssertTrue(state.pending.isEmpty)
    }

    func testIndependentAppsAndAcknowledgement() {
        var state = MonitorState()
        let both = [a, b]
        state.apply([a.id: sample("1"), b.id: sample(nil)], watches: both)
        state.apply([b.id: sample("1"), a.id: sample("2")], watches: both.reversed())
        XCTAssertEqual(state.pending, [a.id, b.id])
        state.clearHistory()
        XCTAssertEqual(state.pending.count, 2)
        state.apply([a.id: sample(nil), b.id: sample("1")], watches: both)
        XCTAssertEqual(state.pending, [b.id])
        state.acknowledge(b.id)
        state.apply([b.id: sample("1")], watches: [b])
        XCTAssertTrue(state.pending.isEmpty)
        state.apply([b.id: sample("2")], watches: [b])
        state.forget(b.id)
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertNil(state.readings[b.id])
    }

    func testDecreaseIsSilentAndResetResetsBaseline() {
        var state = MonitorState()
        state.apply([a.id: sample("12")], watches: [a])
        state.apply([a.id: sample("9")], watches: [a])
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertTrue(state.history.isEmpty)
        state.apply([a.id: sample("10")], watches: [a])
        XCTAssertEqual(state.history.first?.change, "9 → 10")
        state.apply([a.id: sample("6")], watches: [a])
        XCTAssertEqual(state.pending, [a.id])
        state.apply([a.id: sample(nil)], watches: [a])
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertEqual(state.history.count, 1)
        state.resetReadings()
        state.apply([a.id: sample("44")], watches: [a])
        XCTAssertTrue(state.pending.isEmpty)
        state.apply([a.id: sample("45")], watches: [a])
        state.resetReadings()
        state.apply([a.id: sample(nil)], watches: [a])
        XCTAssertTrue(state.pending.isEmpty)
    }

    func testHistoryBound() {
        var state = MonitorState()
        for i in 0...5000 {
            state.apply([a.id: sample(String(i))], watches: [a])
        }
        XCTAssertEqual(state.history.count, 12)
        XCTAssertEqual(state.history.first?.change, "4999 → 5000")
        XCTAssertEqual(state.readings.count, 1)
    }

    func testSharedEffects() {
        var first = a, second = b
        first.sound = true
        second.sound = true
        second.repeatSeconds = 5
        XCTAssertEqual(Signals([first, second]).beams.count, 1)
        XCTAssertEqual(Signals([first, second]).sounds, [.glass: 5])
        second.pattern = .chase
        second.tone = .pop
        XCTAssertEqual(Signals([first, second]).beams.count, 2)
        XCTAssertEqual(Signals([first, second]).sounds, [.glass: 10, .pop: 5])
        second.sound = false
        second.light = false
        XCTAssertEqual(Signals([second]), Signals())
    }

    func testSharedVolumeAndMute() {
        var first = a, second = b
        first.sound = true
        second.sound = true
        second.tone = .pop
        let both = [first, second]
        XCTAssertEqual(Signals(both).gain, 0.5)
        let quiet = Signals(both, volume: 17)
        XCTAssertEqual(quiet.gain, 0.17)
        XCTAssertEqual(quiet.sounds, [.glass: 10, .pop: 10])
        let muted = Signals(both, volume: 0)
        XCTAssertTrue(muted.sounds.isEmpty)
        XCTAssertEqual(muted.beams, quiet.beams)
        XCTAssertEqual(Signals(both, volume: 100).gain, 1)
    }

    func testLegacySettingsPreserveAppsAndUseGlobalVolume() throws {
        let suite = "BadgeBeamTests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let old = """
        {"milliseconds":500,"watches":[
            {"app":{"name":"A","path":"/Applications/A.app"},"rule":"all","light":false,
             "sound":true,"tint":"mint","pattern":"double","tone":"Ping","repeatSeconds":30},
            {"app":{"name":"B","path":"/Applications/B.app"},"rule":"incoming","light":true,
             "sound":false,"tint":"blue","pattern":"gentle","tone":"Glass","repeatSeconds":10}
        ]}
        """
        store.set(Data(old.utf8), forKey: "settings.v1")
        var prefs = Preferences.load(store)
        let first = Watch(app: a.app, light: false, sound: true, tint: .mint,
                          pattern: .double, tone: .ping, repeatSeconds: 30)
        XCTAssertEqual(prefs.watches, [first, b])
        XCTAssertEqual(prefs.milliseconds, 500)
        XCTAssertEqual(prefs.volume, 50)
        for level in [0, 1, 35, 50, 99, 100] {
            prefs.volume = level
            prefs.save(store)
            XCTAssertEqual(Preferences.load(store), prefs)
        }
        let data = try XCTUnwrap(store.data(forKey: "settings.v1"))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("rule"))
        XCTAssertEqual(json.components(separatedBy: "\"volume\"").count, 2)
        for (bad, safe) in [(-1, 0), (101, 100)] {
            prefs.volume = bad
            prefs.save(store)
            XCTAssertEqual(Preferences.load(store).volume, safe)
        }
    }

    func testSettingsAndIdentity() throws {
        let suite = "BadgeBeamTests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        var prefs = Preferences.load(store)
        XCTAssertEqual(prefs.milliseconds, 1000)
        XCTAssertEqual(prefs.volume, 50)
        let other = Watch(app: AppRef(name: "A", path: "/Other/A.app"))
        prefs.watches = [a, other]
        prefs.watches[1].pattern = .double
        for interval in Preferences.intervals {
            prefs.milliseconds = interval
            prefs.save(store)
            XCTAssertEqual(Preferences.load(store), prefs)
        }
        prefs.watches.append(a)
        prefs.milliseconds = 0
        prefs.watches[1].repeatSeconds = -1
        prefs.save(store)
        let safe = Preferences.load(store)
        XCTAssertEqual(safe.watches.count, 2)
        XCTAssertEqual(safe.milliseconds, 1000)
        XCTAssertEqual(safe.watches[1].repeatSeconds, 10)
        let data = try XCTUnwrap(store.data(forKey: "settings.v1"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("history"))
        store.set(Data("not-json".utf8), forKey: "settings.v1")
        XCTAssertEqual(Preferences.load(store), Preferences())
    }

    @MainActor func testPanelDoesNotStealInputOrStayAlive() async {
        _ = NSApplication.shared
        weak var released: EdgePanel?
        autoreleasepool {
            let panel = EdgePanel(frame: CGRect(x: 0, y: 0, width: 980, height: 32), edge: 0,
                                  beams: Pattern.allCases.map { Beam(tint: .mint, pattern: $0) }, reduce: false)
            released = panel
            XCTAssertFalse(panel.canBecomeKey)
            XCTAssertTrue(panel.ignoresMouseEvents)
            panel.close()
        }
        XCTAssertNil(released)
    }

    @MainActor func testSettingsRelease() async {
        _ = NSApplication.shared
        weak var released: Settings?
        autoreleasepool {
            let settings = Settings(state: EditorState()) { _ in }
            settings.refresh(force: true)
            settings.refresh(force: true)
            released = settings
        }
        XCTAssertNil(released)
    }
}

extension BadgeBeamTests {
    @MainActor func testWindowStateWithoutHistory() throws {
        _ = NSApplication.shared
        let input = EditorState(prefs: Preferences(watches: [a, b]), access: .ready, paused: false,
                                testing: false, statusText: "2", apps: [a.app, b.app],
                                readings: [a.id: sample("22"), b.id: .missing], pending: [b.id], login: .needsApproval)
        let packet = try JSONEncoder().encode(EditorUpdate.display(input))
        XCTAssertEqual(try JSONDecoder().decode(EditorUpdate.self, from: packet), .display(input))
        XCTAssertFalse(String(decoding: packet, as: UTF8.self).contains("history"))
        let settings = Settings(state: EditorState(access: .permission)) { _ in XCTFail("Rendering must not edit preferences") }
        settings.refresh(force: true)
        settings.display(input)
        settings.display(EditorState(access: .permission))
        settings.display(input)
    }

    @MainActor func testSettingsRoundTripAndEOF() async throws {
        let updates = Pipe(), actions = Pipe()
        let main = PipeChannel<EditorAction, EditorUpdate>(input: actions.fileHandleForReading,
                                                           output: updates.fileHandleForWriting)
        let child = PipeChannel<EditorUpdate, EditorAction>(input: updates.fileHandleForReading,
                                                            output: actions.fileHandleForWriting)
        var received: [EditorAction] = []
        var finished = false
        main.start(receive: { received.append($0) }, ended: { finished = true })
        child.start(receive: { update in
            guard case .display(let state) = update else { return }
            XCTAssertEqual(state.apps.count, 1000)
            child.send(.interval(250))
            child.send(.volume(42))
            child.send(.setLogin(false))
            child.send(.refreshLogin)
            child.send(.add("one\ntwo"))
            child.send(.togglePause)
        }, ended: {})
        defer { main.close() }
        main.send(.display(EditorState(apps: Array(repeating: a.app, count: 1000))))
        for _ in 0..<200 {
            if received.count == 6 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        child.close()
        for _ in 0..<100 {
            if finished { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(received, [.interval(250), .volume(42), .setLogin(false), .refreshLogin,
                                  .add("one\ntwo"), .togglePause])
        XCTAssertTrue(finished)
    }
}

@MainActor
private final class FakeLoginService: LoginService {
    enum Failure: Error { case denied }
    var status: SMAppService.Status = .notRegistered
    var calls: [Bool] = []
    var fail = false
    func register() throws {
        calls.append(true)
        if fail { throw Failure.denied }
        status = .enabled
    }
    func unregister() throws {
        calls.append(false)
        if fail { throw Failure.denied }
        status = .notRegistered
    }
}

extension BadgeBeamTests {
    @MainActor func testLoginDefaultsOnOnceAndStaysOffAfterOptOut() throws {
        let suite = "BadgeBeamTests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let service = FakeLoginService()
        let item = LoginItem(service: service, store: store)
        try item.applyDefaultIfNeeded()
        XCTAssertEqual(item.state, .on)
        try item.setEnabled(true)
        try item.setEnabled(false)
        try LoginItem(service: service, store: store).applyDefaultIfNeeded()
        XCTAssertEqual(item.state, .off)
        XCTAssertEqual(service.calls, [true, false])
        try item.setEnabled(true)
        XCTAssertEqual(item.state, .on)
        XCTAssertEqual(service.calls, [true, false, true])
    }

    @MainActor func testFirstLaunchWithoutLoginRecord() throws {
        let suite = "BadgeBeamTests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let service = FakeLoginService()
        service.status = .notFound
        let item = LoginItem(service: service, store: store)
        try item.applyDefaultIfNeeded()
        XCTAssertEqual(service.calls, [true])
        XCTAssertEqual(item.state, .on)
        try item.setEnabled(false)
        service.status = .notFound
        try item.applyDefaultIfNeeded()
        XCTAssertEqual(service.calls, [true, false])
    }

    @MainActor func testExistingRegistrationAndSystemChangesAreRespected() throws {
        for status in [SMAppService.Status.enabled, .requiresApproval] {
            let suite = "BadgeBeamTests." + UUID().uuidString
            let store = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { store.removePersistentDomain(forName: suite) }
            let service = FakeLoginService()
            service.status = status
            let item = LoginItem(service: service, store: store)
            try item.applyDefaultIfNeeded()
            service.status = .requiresApproval
            try item.setEnabled(true)
            XCTAssertEqual(item.state, .needsApproval)
            service.status = .enabled
            XCTAssertEqual(item.state, .on)
            service.status = .notRegistered
            try item.applyDefaultIfNeeded()
            XCTAssertEqual(item.state, .off)
            XCTAssertTrue(service.calls.isEmpty)
        }
    }

    @MainActor func testLoginFailureDoesNotReportSuccessOrLoop() throws {
        let suite = "BadgeBeamTests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let service = FakeLoginService()
        service.fail = true
        let item = LoginItem(service: service, store: store)
        XCTAssertThrowsError(try item.applyDefaultIfNeeded())
        try item.applyDefaultIfNeeded()
        XCTAssertEqual(item.state, .off)
        XCTAssertEqual(service.calls, [true])
        service.fail = false
        try item.setEnabled(true)
        service.fail = true
        XCTAssertThrowsError(try item.setEnabled(false))
        XCTAssertEqual(item.state, .on)
    }
}
