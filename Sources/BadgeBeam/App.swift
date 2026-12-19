import AppKit
import ApplicationServices
import ServiceManagement

@main @MainActor
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let reader = DockReader()
    private let loginItem = LoginItem()
    private let output = Output()
    private var polling: Task<Void, Never>?
    private var previewEnd: Task<Void, Never>?
    private var item: NSStatusItem?
    private var settings: SettingsSession?
    private var preview: Watch?
    private(set) var prefs = Preferences.load(.standard)
    private(set) var state = MonitorState()
    private(set) var apps: [AppRef] = []
    private(set) var access = Access.checking
    private(set) var paused = false
    var testing: Bool { preview != nil }

    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let delegate: any NSApplicationDelegate
        if CommandLine.arguments.dropFirst().first == SettingsSession.argument {
            delegate = Editor()
        } else {
            delegate = App()
        }
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        item = status
        do { try loginItem.applyDefaultIfNeeded() }
        catch { NSLog("BadgeBeam login registration failed: %@", error.localizedDescription) }
        NotificationCenter.default.addObserver(self, selector: #selector(redraw),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(redraw),
                           name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        if !AXIsProcessTrusted() { access = .permission }
        else if prefs.watches.isEmpty { access = .ready }
        updateItem()
        let defaults = UserDefaults.standard
        let welcomed = defaults.bool(forKey: "didShowWelcome") ||
            defaults.object(forKey: "NSWindow Frame BadgeBeamSettings") != nil
        if (prefs.watches.isEmpty || access == .permission) && !welcomed {
            showSettings()
        } else {
            restart()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        settings?.close()
        polling?.cancel()
        previewEnd?.cancel()
        output.update(Signals())
        if let item { NSStatusBar.system.removeStatusItem(item) }
    }

    @objc private func redraw() { output.redraw() }
    @objc private func wake() { restart() }

    // One cancellable loop for the entire selection. A slow Dock can never
    // enqueue a backlog of reads, even at the shortest interval.
    func restart() {
        polling?.cancel()
        polling = nil
        let selected = paused ? [] : prefs.watches.map(\.app)
        let ms = prefs.milliseconds
        let listing = settings != nil
        guard listing || !selected.isEmpty else {
            Task { [reader] in await reader.reset() }
            return
        }
        polling = Task(priority: .utility) { [weak self, reader] in
            var refresh = true
            while !Task.isCancelled {
                let result = await reader.read(selected, refresh: refresh)
                guard !Task.isCancelled, self != nil else { return }
                self?.receive(result)
                if selected.isEmpty && result.access == .ready { break }
                refresh = false
                let delay = result.access == .ready ? ms : 2000
                do { try await Task.sleep(for: .milliseconds(delay), tolerance: .milliseconds(min(60, delay / 10))) }
                catch { return }
            }
        }
    }

    private func receive(_ result: Snapshot) {
        let changed = access != result.access
        access = result.access
        let old = state.pending
        var dirty = changed
        if let list = result.apps, settings != nil, list != apps { apps = list; dirty = true }
        if access == .permission && !apps.isEmpty { apps = []; dirty = true }
        if access == .ready && !paused && state.readings != result.readings {
            state.apply(result.readings, watches: prefs.watches)
            dirty = true
        }
        guard dirty else { return }
        if old != state.pending { syncOutput() }
        updateItem()
        refreshSettings()
    }

    var statusText: String {
        if paused { return tr("監視を休止中", "Paused") }
        switch access {
        case .permission: return tr("アクセシビリティの許可が必要です", "Accessibility permission needed")
        case .retrying: return tr("Dock に再接続中…", "Reconnecting to Dock…")
        case .checking: return tr("Dock を確認中…", "Checking Dock…")
        case .ready:
            let total = prefs.watches.count
            if total == 0 { return tr("監視するアプリを追加してください", "Add an app to start watching") }
            let watching = state.readings.values.filter { if case .value = $0 { true } else { false } }.count
            let count = watching == total ? "\(total)" : "\(watching)/\(total)"
            return tr("\(count) 件を監視中", "Watching \(count)") + "  ·  " + prefs.intervalText
        }
    }

    private func updateItem() {
        guard let button = item?.button else { return }
        let count = state.pending.count
        let symbol = count > 0 || testing ? "bell.badge.fill" :
            paused ? "pause.circle" : access == .permission ? "exclamationmark.circle" : "bell.badge"
        if button.identifier?.rawValue != symbol {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "BadgeBeam")
            button.identifier = .init(symbol)
            button.imagePosition = .imageLeading
        }
        button.title = count == 0 ? "" : " \(count)"
        button.toolTip = "BadgeBeam — " + statusText
        button.setAccessibilityLabel("BadgeBeam " + statusText)
    }

    func add(_ app: AppRef) {
        guard !prefs.watches.contains(where: { $0.id == app.id }) else { return }
        var watch = Watch(app: app)
        watch.tint = Tint.allCases[prefs.watches.count % Tint.allCases.count]
        prefs.watches.append(watch)
        save()
        restart()
    }

    func remove(_ id: String) {
        prefs.watches.removeAll { $0.id == id }
        if prefs.watches.isEmpty { paused = false }
        state.forget(id)
        if preview?.id == id { endPreview() }
        save()
        restart()
    }

    func update(_ watch: Watch) {
        guard let i = prefs.watches.firstIndex(where: { $0.id == watch.id }) else { return }
        prefs.watches[i] = watch
        if preview?.id == watch.id { endPreview() }
        save()
    }

    func interval(_ ms: Int) {
        guard Preferences.intervals.contains(ms), ms != prefs.milliseconds else { return }
        prefs.milliseconds = ms
        save()
        restart()
    }

    private func save() {
        prefs.save(.standard)
        syncOutput()
        updateItem()
        refreshSettings()
    }

    @objc func togglePause() {
        guard !prefs.watches.isEmpty else { return }
        paused.toggle()
        state.resetReadings()
        updateItem()
        refreshSettings()
        restart()
    }

    func test(_ watch: Watch) {
        if testing { endPreview(); return }
        preview = watch
        syncOutput()
        updateItem()
        refreshSettings()
        previewEnd = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            self?.endPreview()
        }
    }

    private func endPreview() {
        previewEnd?.cancel()
        previewEnd = nil
        preview = nil
        syncOutput()
        updateItem()
        refreshSettings()
    }

    private func syncOutput() {
        var active = prefs.watches.filter { state.pending.contains($0.id) }
        if let preview { active.append(preview) }
        output.update(Signals(active, volume: prefs.volume))
    }

    @objc func confirmAll() {
        state.acknowledge()
        endPreview()
    }

    @objc private func confirmOne(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        state.acknowledge(id)
        syncOutput()
        updateItem()
        refreshSettings()
    }

    @objc private func clearHistory() { state.clearHistory() }

    @objc func showSettings() {
        if let settings { settings.raise(); restart(); return }
        do {
            let session = try SettingsSession()
            settings = session
            session.start { [weak self] in self?.handle($0) } ended: { [weak self] in self?.dismissed() }
            refreshSettings()
            restart()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func refreshSettings() {
        guard let settings else { return }
        settings.display(EditorState(prefs: prefs, access: access, paused: paused, testing: testing,
                                     statusText: statusText, apps: apps, readings: state.readings,
                                     pending: state.pending, login: loginItem.state))
    }

    private func handle(_ action: EditorAction) {
        switch action {
        case .add(let id):
            if let ref = apps.first(where: { $0.id == id }) { add(ref) }
        case .remove(let id): remove(id)
        case .update(let watch):
            guard prefs.watches.contains(where: { $0.app == watch.app }),
                  Preferences.repeats.contains(watch.repeatSeconds) else { return }
            update(watch)
        case .interval(let ms): interval(ms)
        case .volume(let percent):
            guard (0...100).contains(percent), percent != prefs.volume else { return }
            prefs.volume = percent
            save()
        case .setLogin(let enabled): setLogin(enabled)
        case .refreshLogin: refreshSettings()
        case .togglePause: togglePause()
        case .confirmAll: confirmAll()
        case .test(let id):
            if let watch = prefs.watches.first(where: { $0.id == id }) { test(watch) }
        case .reload: restart()
        case .authorize:
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
            restart()
        }
    }

    private func dismissed() {
        settings?.close()
        settings = nil
        UserDefaults.standard.set(true, forKey: "didShowWelcome")
        apps = []
        if testing { endPreview() }
        if paused || prefs.watches.isEmpty { restart() }
    }

    @objc private func login(_ sender: NSMenuItem) {
        setLogin(sender.state != .on)
    }

    private func setLogin(_ enabled: Bool) {
        defer { refreshSettings() }
        do {
            try loginItem.setEnabled(enabled)
        } catch {
            if !enabled || loginItem.state != .needsApproval {
                NSAlert(error: error).runModal()
                return
            }
        }
        if enabled && loginItem.state == .needsApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ label: String, _ selector: Selector? = nil, _ symbol: String? = nil, key: String = "") -> NSMenuItem {
            let entry = NSMenuItem(title: label, action: selector, keyEquivalent: key)
            if let symbol { entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            entry.target = self
            menu.addItem(entry)
            return entry
        }
        _ = add("BadgeBeam    " + statusText)
        if !state.pending.isEmpty || testing {
            menu.addItem(.separator())
            _ = add(tr("すべて確認して停止", "Acknowledge all"), #selector(confirmAll), "checkmark.circle.fill")
            for watch in prefs.watches where state.pending.contains(watch.id) {
                let entry = add(watch.app.name + tr(" を確認", " · Acknowledge"), #selector(confirmOne(_:)), "checkmark")
                entry.representedObject = watch.id
            }
        }
        if !prefs.watches.isEmpty {
            menu.addItem(.separator())
            for watch in prefs.watches {
                _ = add(watch.app.name + "    " + (paused ? tr("休止中", "Paused") :
                    access == .ready ? state.readings[watch.id]?.title ?? "…" : "–"))
            }
        }
        menu.addItem(.separator())
        _ = add(tr("監視設定…", "Settings…"), #selector(showSettings), "slider.horizontal.3", key: ",")
        if !prefs.watches.isEmpty {
            _ = add(paused ? tr("監視を再開", "Resume") : tr("監視を休止", "Pause"),
                    #selector(togglePause), paused ? "play" : "pause")
        }
        if !state.history.isEmpty {
            let history = NSMenu()
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm:ss"
            for event in state.history {
                history.addItem(withTitle: "\(formatter.string(from: event.date))   \(event.app)   \(event.change)",
                                action: nil, keyEquivalent: "")
            }
            history.addItem(.separator())
            history.addItem(withTitle: tr("履歴を消去", "Clear history"), action: #selector(clearHistory),
                            keyEquivalent: "").target = self
            add(tr("通知履歴", "History"), nil, "clock").submenu = history
        }
        let loginState = loginItem.state
        let title = loginState == .needsApproval ? tr("ログイン項目の許可…", "Approve login item…") :
            tr("ログイン時に開く", "Open at Login")
        add(title, #selector(login(_:))).state = loginState == .on ? .on : .off
        menu.addItem(.separator())
        _ = add(tr("BadgeBeam を終了", "Quit BadgeBeam"), #selector(quit), nil, key: "q")
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
