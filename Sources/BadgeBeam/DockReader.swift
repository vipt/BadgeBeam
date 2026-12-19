import AppKit
import ApplicationServices

enum Access: Codable, Equatable, Sendable {
    case checking, permission, retrying, ready
}

struct Snapshot: Sendable {
    var access: Access
    var apps: [AppRef]?
    var readings: [String: Reading] = [:]
}

// AX objects remain on this actor. Only the chosen icons are retained between
// polls. Revalidate identity on every poll, even between full enumerations.
actor DockReader {
    private var process: pid_t?
    private var icons: [String: AXUIElement] = [:]
    private var ids = Set<String>()
    private var nextScan = ContinuousClock.now

    func reset() {
        icons.removeAll()
        process = nil
        ids.removeAll()
        nextScan = .now
    }

    func read(_ requested: [AppRef], refresh: Bool) -> Snapshot {
        autoreleasepool {
            guard AXIsProcessTrusted() else {
                reset()
                return Snapshot(access: .permission)
            }
            guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
                .first(where: { !$0.isTerminated }) else {
                reset()
                return Snapshot(access: .retrying)
            }
            let selected = Set(requested.map(\.id))
            let pid = dock.processIdentifier
            var snapshot = Snapshot(access: .ready)
            if refresh || pid != process || ids != selected || ContinuousClock.now >= nextScan {
                guard let pairs = discover(pid), !Task.isCancelled else {
                    reset()
                    return Snapshot(access: .retrying)
                }
                process = pid
                ids = selected
                let groups = Dictionary(grouping: pairs, by: { $0.0.id })
                let unique = pairs.filter { groups[$0.0.id]?.count == 1 }
                icons = Dictionary(uniqueKeysWithValues: unique.compactMap { app, element in
                    selected.contains(app.id) ? (app.id, element) : nil
                })
                snapshot.apps = unique.map(\.0)
                nextScan = .now + .seconds(icons.count == selected.count ? 15 : 2)
            }
            for app in requested {
                guard !Task.isCancelled else { return Snapshot(access: .retrying) }
                guard let icon = icons[app.id] else { snapshot.readings[app.id] = .missing; continue }
                let matches = app.path.map { path(icon) == $0 } ??
                    (attribute(icon, kAXTitleAttribute) as? String == app.name)
                guard matches else {
                    icons[app.id] = nil
                    nextScan = .now
                    snapshot.readings[app.id] = .missing
                    continue
                }
                let result = badge(icon)
                if result == .failed { nextScan = min(nextScan, .now + .seconds(2)) }
                snapshot.readings[app.id] = result
            }
            return snapshot
        }
    }

    private func discover(_ pid: pid_t) -> [(AppRef, AXUIElement)]? {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.35)
        guard let groups = attribute(root, kAXChildrenAttribute) as? [AXUIElement],
              let list = groups.first(where: { attribute($0, kAXRoleAttribute) as? String == kAXListRole }),
              let items = attribute(list, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        var result: [(AppRef, AXUIElement)] = []
        for item in items {
            if Task.isCancelled { return nil }
            guard attribute(item, kAXSubroleAttribute) as? String == kAXApplicationDockItemSubrole,
                  let name = attribute(item, kAXTitleAttribute) as? String, !name.isEmpty else { continue }
            result.append((AppRef(name: name, path: path(item)), item))
        }
        return result.isEmpty ? nil : result
    }

    private func path(_ item: AXUIElement) -> String? {
        let raw = attribute(item, kAXURLAttribute)
        let url = (raw as? URL) ?? (raw as? String).flatMap(URL.init(string:))
        guard let url, url.isFileURL else { return nil }
        return url.standardizedFileURL.path
    }

    private func attribute(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success else { return nil }
        return value
    }

    private func badge(_ item: AXUIElement) -> Reading {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(item, "AXStatusLabel" as CFString, &value) {
        case .success:
            if let label = value as? String { return .value(Badge(label)) }
            if let n = value as? NSNumber { return .value(Badge(n.stringValue)) }
            return value == nil ? .value(Badge(nil)) : .failed
        case .noValue: return .value(Badge(nil))
        case .attributeUnsupported: return .unsupported
        default: return .failed
        }
    }
}
