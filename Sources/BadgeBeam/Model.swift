import Foundation

func tr(_ ja: String, _ en: String) -> String {
    Language.japanese ? ja : en
}
private enum Language {
    static let japanese = Locale.preferredLanguages.first?.hasPrefix("ja") == true
}

struct AppRef: Identifiable, Codable, Equatable, Sendable {
    let name: String
    let path: String?
    var id: String { path ?? "name:" + name }
}

enum Tint: String, CaseIterable, Codable, Sendable {
    case blue, mint, orange, red, purple
    var label: String {
        switch self {
        case .blue: tr("ブルー", "Blue")
        case .mint: tr("ミント", "Mint")
        case .orange: tr("オレンジ", "Orange")
        case .red: tr("レッド", "Red")
        case .purple: tr("パープル", "Purple")
        }
    }
}

enum Pattern: String, CaseIterable, Codable, Sendable {
    case gentle, double, chase, ripple, steady
    var label: String {
        switch self {
        case .gentle: tr("ゆっくり", "Breathe")
        case .double: tr("ダブル", "Double pulse")
        case .chase: tr("流れる光", "Chase")
        case .ripple: tr("波紋", "Ripple")
        case .steady: tr("常時点灯", "Steady")
        }
    }
}

enum Tone: String, CaseIterable, Codable, Sendable {
    case glass = "Glass", ping = "Ping", pop = "Pop", submarine = "Submarine"
}

struct Watch: Identifiable, Codable, Equatable, Sendable {
    let app: AppRef
    var id: String { app.id }
    var light = true
    var sound = false
    var tint = Tint.blue
    var pattern = Pattern.gentle
    var tone = Tone.glass
    var repeatSeconds = 10
}

struct Preferences: Codable, Equatable, Sendable {
    static let intervals = [100, 250, 500, 1000, 2000, 5000]
    static let repeats = [5, 10, 30, 60]
    static let defaultInterval = 1000
    static let defaultVolume = 50
    var milliseconds = defaultInterval
    var volume = defaultVolume
    var watches: [Watch] = []

    var intervalText: String { Self.describe(milliseconds) }
    static func describe(_ ms: Int) -> String {
        let number = ms % 1000 == 0 ? String(ms / 1000) : String(Double(ms) / 1000)
        return number + tr(" 秒", " s")
    }

    static func load(_ store: UserDefaults) -> Self {
        guard let data = store.data(forKey: "settings.v1"),
              var prefs = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        var ids = Set<String>()
        prefs.watches = prefs.watches.filter { !$0.app.name.isEmpty && ids.insert($0.id).inserted }
        for i in prefs.watches.indices where !repeats.contains(prefs.watches[i].repeatSeconds) {
            prefs.watches[i].repeatSeconds = 10
        }
        return prefs
    }

    func save(_ store: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { store.set(data, forKey: "settings.v1") }
    }
}

extension Preferences {
    // Older preferences have no shared volume. Codable ignores their obsolete per-app rule.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let ms = try values.decodeIfPresent(Int.self, forKey: .milliseconds) ?? Self.defaultInterval
        milliseconds = Self.intervals.contains(ms) ? ms : Self.defaultInterval
        let percent = try values.decodeIfPresent(Int.self, forKey: .volume) ?? Self.defaultVolume
        volume = min(100, max(0, percent))
        watches = try values.decode([Watch].self, forKey: .watches)
    }
}

struct Badge: Codable, Equatable, Sendable {
    let text: String?
    init(_ raw: String?) {
        guard let raw, !raw.isEmpty else { text = nil; return }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = clean.isEmpty ? "•" : clean
    }
    var number: Int? {
        guard let text else { return nil }
        let digits = text.precomposedStringWithCompatibilityMapping.replacingOccurrences(of: ",", with: "")
        guard digits.allSatisfy(\.isNumber) else { return nil }
        return Int(digits)
    }
}

enum Reading: Codable, Equatable, Sendable {
    case value(Badge), missing, failed, unsupported
    var title: String {
        switch self {
        case .value(let badge): badge.text.map { tr("バッジ  ", "Badge  ") + $0 } ?? tr("バッジなし", "No badge")
        case .missing: tr("Dockに戻るまで待機", "Waiting for Dock icon")
        case .failed: tr("読み取りを再試行中", "Retrying")
        case .unsupported: tr("バッジ情報なし", "Badge unavailable")
        }
    }
}

// A failed lookup is distinct from an empty badge. Neither transient failures
// nor a Dock restart should dismiss a pending alert or lose its baseline.
struct BadgeState {
    enum Event: Equatable { case notify(String), clear }
    private(set) var previous: Badge?
    mutating func consume(_ reading: Reading) -> Event? {
        guard case .value(let badge) = reading else { return nil }
        defer { previous = badge }
        if badge.text == nil { return .clear }
        guard let previous, previous != badge else { return nil }
        if let a = previous.number, let b = badge.number, a >= b { return nil }
        return .notify((previous.text ?? "–") + " → " + (badge.text ?? "–"))
    }
}

struct HistoryEntry {
    let date: Date
    let app: String
    let change: String
}

struct MonitorState {
    private var baselines: [String: BadgeState] = [:]
    private(set) var readings: [String: Reading] = [:]
    private(set) var history: [HistoryEntry] = []
    private(set) var pending: Set<String> = []

    mutating func apply(_ values: [String: Reading], watches: [Watch]) {
        for watch in watches {
            let value = values[watch.id] ?? .missing
            guard readings[watch.id] != value else { continue }
            readings[watch.id] = value
            switch baselines[watch.id, default: BadgeState()].consume(value) {
            case .notify(let message):
                history.insert(HistoryEntry(date: Date(), app: watch.app.name, change: message), at: 0)
                if history.count > 12 { history.removeLast() }
                pending.insert(watch.id)
            case .clear: pending.remove(watch.id)
            case nil: break
            }
        }
    }

    mutating func resetReadings() { readings.removeAll(); baselines.removeAll() }
    mutating func forget(_ id: String) {
        readings[id] = nil
        baselines[id] = nil
        pending.remove(id)
    }
    mutating func acknowledge(_ id: String? = nil) {
        if let id { pending.remove(id) } else { pending.removeAll() }
    }
    mutating func clearHistory() { history.removeAll() }
}
