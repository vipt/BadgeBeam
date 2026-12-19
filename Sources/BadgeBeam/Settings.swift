import AppKit

private final class Canvas: NSView {
    override var isFlipped: Bool { true }
}

// Track the percentage live, but write preferences only once per drag.
private final class VolumeSlider: NSSlider {
    private(set) var isDragging = false

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        super.mouseDown(with: event)
        isDragging = false
        sendAction(action, to: target)
    }
}

@MainActor
final class Settings: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private var app: EditorState
    private let send: (EditorAction) -> Void
    private let window: NSWindow
    private let body = Canvas()
    private let sidebar = Canvas()
    private let detail = Canvas()
    private let table = NSTableView()
    private let openAtLogin = NSSwitch()
    private let allowLogin = NSButton()
    private let volume = VolumeSlider()
    private let percentage = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let pause = NSButton()
    private let confirm = NSButton()
    private var focus: String?
    private var page = ""
    private var rendering = false
    private var oldRows: [Watch] = []
    private var oldReadings: [String: Reading] = [:]
    private var oldPaused: Bool?
    private var oldPending = Set<String>()
    private var oldTest = false
    private var oldMuted = false
    private var selected: Watch? { app.prefs.watches.first { $0.id == focus } }
    private let accent = NSColor.systemIndigo

    init(state: EditorState, send: @escaping (EditorAction) -> Void) {
        app = state
        self.send = send
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 452),
                          styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: true)
        super.init()
        window.title = tr("BadgeBeam の設定", "BadgeBeam Settings")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = body
        window.center()
        window.setFrameAutosaveName("BadgeBeamSettings")
        focus = app.prefs.watches.first?.id
    }

    func show() {
        refresh(force: true)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func display(_ state: EditorState) {
        let changed = app.prefs.watches != state.prefs.watches ||
            app.prefs.milliseconds != state.prefs.milliseconds
        app = state
        refresh(force: changed)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // The user may have changed Login Items in System Settings.
        send(.refreshLogin)
    }

    func windowWillClose(_ notification: Notification) {
        window.delegate = nil
    }

    private func place(_ view: NSView, in host: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        view.frame = NSRect(x: x, y: y, width: w, height: h)
        host.addSubview(view)
    }

    @discardableResult
    private func label(_ text: String, in host: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat,
                       _ size: CGFloat = 13, _ weight: NSFont.Weight = .regular,
                       _ color: NSColor = .labelColor, height: CGFloat = 22) -> NSTextField {
        let v = NSTextField(labelWithString: text)
        v.font = .systemFont(ofSize: size, weight: weight)
        v.textColor = color
        v.lineBreakMode = .byTruncatingTail
        place(v, in: host, x, y, w, height)
        return v
    }

    private func separator(_ host: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat = 1) {
        let rule = NSBox()
        rule.boxType = .separator
        place(rule, in: host, x, y, width, height)
    }

    @discardableResult
    private func button(_ title: String, _ action: Selector, in host: NSView, _ x: CGFloat, _ y: CGFloat,
                        _ width: CGFloat, symbol: String? = nil, reuse: NSButton? = nil) -> NSButton {
        let b = reuse ?? NSButton()
        b.title = title
        b.target = self
        b.action = action
        b.bezelStyle = .rounded
        if let symbol {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            b.imagePosition = .imageLeading
            b.imageScaling = .scaleProportionallyDown
        }
        place(b, in: host, x, y, width, 32)
        return b
    }

    private func icon(_ ref: AppRef, in host: NSView, _ x: CGFloat, _ y: CGFloat, _ side: CGFloat) {
        let image = NSImageView()
        image.image = ref.path.map { NSWorkspace.shared.icon(forFile: $0) } ??
            NSImage(systemSymbolName: "app", accessibilityDescription: nil)
        image.imageScaling = .scaleProportionallyUpOrDown
        place(image, in: host, x, y, side, side)
    }

    func refresh(force: Bool = false) {
        guard !rendering else { return }
        rendering = true
        defer { rendering = false }
        let prefs = app.prefs
        let newPage = app.access == .permission ? "permission" : "main"
        let rebuild = force || page != newPage
        if selected == nil { focus = prefs.watches.first?.id }
        if rebuild {
            page = newPage
            body.subviews = []
            if page == "permission" { showPermission() } else { layout() }
        }
        openAtLogin.state = app.login == .on ? .on : .off
        openAtLogin.isHidden = app.login == .needsApproval
        allowLogin.isHidden = !openAtLogin.isHidden
        guard page == "main" else { return }
        status.stringValue = app.statusText
        status.textColor = app.access == .retrying ? .systemOrange : .secondaryLabelColor
        pause.title = app.paused ? tr("再開", "Resume") : tr("休止", "Pause")
        pause.isEnabled = !prefs.watches.isEmpty
        confirm.isHidden = app.pending.isEmpty && !app.testing
        if rebuild || oldRows != prefs.watches || oldPaused != app.paused ||
            oldReadings != app.readings || oldPending != app.pending {
            oldRows = prefs.watches
            oldReadings = app.readings
            oldPaused = app.paused
            oldPending = app.pending
            table.reloadData()
            if let row = prefs.watches.firstIndex(where: { $0.id == focus }) {
                table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                table.scrollRowToVisible(row)
            }
        }
        if !volume.isDragging {
            volume.integerValue = prefs.volume
            percentage.stringValue = "\(prefs.volume)%"
        }
        let muted = prefs.volume == 0
        if rebuild || oldTest != app.testing || oldMuted != muted {
            oldMuted = muted
            oldTest = app.testing
            showDetail()
        }
    }

    private func showPermission() {
        let logo = NSImageView()
        logo.image = NSApplication.shared.applicationIconImage
        logo.imageScaling = .scaleProportionallyUpOrDown
        place(logo, in: body, 312, 38, 96, 96)
        label(tr("Dock のバッジを読み取る", "Read badges in your Dock"), in: body,
              30, 148, 660, 23, .semibold, height: 34).alignment = .center
        let message = tr("「アクセシビリティ」で BadgeBeam をオンにすると、監視するアプリを選べます。",
                         "Allow BadgeBeam in Accessibility to choose the apps you want to watch.")
        label(message, in: body, 20, 196, 680, 14).alignment = .center
        label(tr("画面収録は不要です。メッセージの本文にはアクセスしません。",
                 "No screen recording. Message content stays private."),
              in: body, 20, 221, 680, 13, .regular, .secondaryLabelColor).alignment = .center
        let allow = button(tr("アクセシビリティ設定を開く", "Open Accessibility Settings"),
                           #selector(authorize), in: body, 225, 264, 270, symbol: "lock.open")
        allow.keyEquivalent = "\r"
        let hint = tr("一覧にない場合は、Finder から BadgeBeam を設定の一覧にドラッグしてください。",
                      "If missing, drag BadgeBeam from Finder into the Accessibility list.")
        label(hint, in: body, 22, 331, 676, 12, .regular, .secondaryLabelColor).alignment = .center
        button(tr("Finder で表示", "Show in Finder"), #selector(reveal), in: body, 264, 362, 192)
        loginRow(in: body, x: 257, y: 406)
    }

    private func loginRow(in host: NSView, x: CGFloat, y: CGFloat) {
        let title = tr("ログイン時に開く", "Open at Login")
        label(title, in: host, x, y + 4, 106, 13, .medium)
        openAtLogin.target = self
        openAtLogin.action = #selector(loginChanged(_:))
        openAtLogin.setAccessibilityLabel(title)
        openAtLogin.toolTip = tr("Mac にログインすると、メニューバーで BadgeBeam を起動します。",
                                 "Start BadgeBeam in the menu bar when you log in.")
        place(openAtLogin, in: host, x + 161, y, 40, 26)
        button(tr("許可する…", "Allow…"), #selector(approveLogin), in: host, x + 110, y - 3, 98, reuse: allowLogin)
        allowLogin.toolTip = tr("システム設定でログイン項目の許可が必要です。",
                                "Approve this login item in System Settings.")
        allowLogin.setAccessibilityLabel(allowLogin.toolTip)
    }

    @objc private func loginChanged(_ sender: NSSwitch) {
        send(.setLogin(sender.state == .on))
    }

    @objc private func approveLogin() { send(.setLogin(true)) }

    @objc private func authorize() {
        send(.authorize)
    }

    @objc private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    private func layout() {
        let prefs = app.prefs
        sidebar.subviews = []
        place(sidebar, in: body, 0, 0, 242, 452)
        let bg = NSVisualEffectView()
        bg.material = .sidebar
        bg.state = .active
        place(bg, in: sidebar, 0, 0, 242, 452)
        separator(body, 242, 0, 1, 452)
        label(tr("監視するアプリ", "Watched apps"), in: sidebar, 18, 22, 151, 16, .semibold)
        let add = button("", #selector(addMenu(_:)), in: sidebar, 183, 16, 45, symbol: "plus")
        add.imagePosition = .imageOnly
        add.toolTip = tr("Dock から追加", "Add from Dock")
        add.setAccessibilityLabel(add.toolTip)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .fullWidth
        table.rowHeight = 51
        table.allowsEmptySelection = false
        table.intercellSpacing = NSSize(width: 0, height: 3)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        if table.tableColumns.isEmpty {
            let column = NSTableColumn(identifier: .init("app"))
            column.width = 222
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        scroll.documentView = table
        place(scroll, in: sidebar, 10, 62, 222, 216)
        table.sizeLastColumnToFit()
        separator(sidebar, 16, 282, 210)
        label(tr("全アプリ共通", "All apps"), in: sidebar, 18, 289, 208, 12, .semibold, .secondaryLabelColor)
        loginRow(in: sidebar, x: 18, y: 312)
        label(tr("監視間隔", "Check every"), in: sidebar, 18, 348, 93, 13, .medium)
        let interval = NSPopUpButton()
        interval.addItems(withTitles: Preferences.intervals.map(Preferences.describe))
        interval.selectItem(withTitle: prefs.intervalText)
        interval.target = self
        interval.action = #selector(intervalChanged(_:))
        interval.setAccessibilityLabel(tr("監視間隔", "Polling interval"))
        place(interval, in: sidebar, 113, 342, 113, 29)
        label(tr("通知音量", "Alert volume"), in: sidebar, 18, 383, 135, 13, .medium)
        percentage.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        percentage.alignment = .right
        percentage.textColor = .secondaryLabelColor
        place(percentage, in: sidebar, 157, 384, 65, 20)
        volume.minValue = 0
        volume.maxValue = 100
        volume.isContinuous = true
        volume.target = self
        volume.action = #selector(volumeChanged(_:))
        volume.setAccessibilityLabel(tr("全アプリ共通の通知音量", "Alert volume for all apps"))
        place(volume, in: sidebar, 17, 406, 208, 24)
        place(detail, in: body, 244, 0, 476, 371)
        separator(body, 244, 370, 476)
        status.font = .systemFont(ofSize: 12, weight: .medium)
        status.lineBreakMode = .byTruncatingTail
        place(status, in: body, 269, 403, 212, 23)
        button(tr("すべて確認", "Dismiss all"), #selector(ack), in: body, 474, 394, 120, reuse: confirm)
        button("", #selector(togglePause), in: body, 595, 394, 103, reuse: pause)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { app.prefs.watches.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard app.prefs.watches.indices.contains(row) else { return nil }
        let watch = app.prefs.watches[row]
        let cell = Canvas(frame: CGRect(x: 0, y: 0, width: 222, height: 51))
        icon(watch.app, in: cell, 8, 9, 33)
        label(watch.app.name, in: cell, 51, 6, 143, 13, .semibold)
        let subtitle = app.paused ? tr("休止中", "Paused") :
            app.readings[watch.id]?.title ?? tr("確認中…", "Checking…")
        label(subtitle, in: cell, 51, 26, 159, 11, .regular, .secondaryLabelColor)
        if app.pending.contains(watch.id) {
            label("●", in: cell, 196, 15, 20, 12, .bold, watch.tint.color)
        }
        cell.toolTip = watch.app.path
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !rendering, app.prefs.watches.indices.contains(table.selectedRow) else { return }
        focus = app.prefs.watches[table.selectedRow].id
        showDetail()
    }

    @objc private func addMenu(_ sender: NSButton) {
        let menu = NSMenu()
        let watches = Set(app.prefs.watches.map(\.id))
        let names = Dictionary(grouping: app.apps, by: \.name)
        for appRef in app.apps.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            let name = (names[appRef.name]?.count ?? 0) > 1 ? (appRef.path ?? appRef.name) : appRef.name
            let option = menu.addItem(withTitle: name, action: #selector(chooseApp(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = appRef.id
            if watches.contains(appRef.id) { option.state = .on; option.action = nil }
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(withTitle: tr("一覧を更新", "Refresh Dock list"), action: #selector(reload),
                     keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.isFlipped ? sender.bounds.height : 0), in: sender)
    }

    @objc private func reload() { send(.reload) }
    @objc private func chooseApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let ref = app.apps.first(where: { $0.id == id }) else { return }
        focus = id
        send(.add(ref.id))
    }
    @objc private func intervalChanged(_ sender: NSPopUpButton) { send(.interval(Preferences.intervals[sender.indexOfSelectedItem])) }
    @objc private func volumeChanged(_ sender: VolumeSlider) {
        let value = Int(sender.doubleValue.rounded())
        percentage.stringValue = "\(value)%"
        if !sender.isDragging { send(.volume(value)) }
    }
    @objc private func removeApp() { if let focus { send(.remove(focus)) } }
    @objc private func togglePause() { send(.togglePause) }
    @objc private func ack() { send(.confirmAll) }
    @objc private func test() { if let selected { send(.test(selected.id)) } }
}

private extension Settings {
    func showDetail() {
        detail.subviews = []
        guard let watch = selected else {
            let image = NSImageView()
            image.image = NSImage(systemSymbolName: "app.badge", accessibilityDescription: nil)
            image.symbolConfiguration = .init(pointSize: 46, weight: .regular)
            image.contentTintColor = accent
            place(image, in: detail, 186, 77, 104, 68)
            label(tr("最初のアプリを追加", "Watch your first app"), in: detail,
                  10, 159, 456, 21, .semibold, height: 30).alignment = .center
            label(tr("Dock のバッジの出現・増加を光や音でお知らせします。", "Get an alert when a badge appears or increases."),
                  in: detail, 14, 201, 448, 13, .regular, .secondaryLabelColor).alignment = .center
            button(tr("Dock から追加", "Add from Dock"), #selector(addMenu(_:)), in: detail,
                   140, 243, 196, symbol: "plus").keyEquivalent = "\r"
            return
        }
        icon(watch.app, in: detail, 24, 17, 46)
        label(watch.app.name, in: detail, 81, 27, 237, 19, .semibold, height: 28)
        button(tr("監視から外す", "Remove"), #selector(removeApp), in: detail, 321, 25, 130)
        separator(detail, 25, 79, 424)
        label(tr("バッジの出現・増加を通知", "Notify when a badge appears or increases"),
              in: detail, 25, 101, 430, 14, .semibold)
        label(tr("バッジが消えると、このアプリの通知だけが止まります。", "Clearing the badge stops only this app’s alert."),
              in: detail, 25, 130, 430, 12, .regular, .secondaryLabelColor)
        separator(detail, 25, 168, 424)
        let light = toggle(tr("外枠", "Glow"), watch.light, 189, #selector(lightChanged(_:)))
        light.setAccessibilityLabel(tr("全画面の外枠発光", "Glow on every display"))
        let colors = popup(Tint.allCases.map(\.label), Tint.allCases.firstIndex(of: watch.tint) ?? 0,
                           145, 187, 142, watch.light, tr("色", "Color"), #selector(tintChanged(_:)))
        for (option, tint) in zip(colors.itemArray, Tint.allCases) {
            let color = tint.color
            option.image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { _ in
                color.setFill()
                NSBezierPath(ovalIn: NSRect(x: 1, y: 1, width: 12, height: 12)).fill()
                return true
            }
        }
        _ = popup(Pattern.allCases.map(\.label), Pattern.allCases.firstIndex(of: watch.pattern) ?? 0,
                  294, 187, 160, watch.light, tr("発光パターン", "Pattern"), #selector(patternChanged(_:)))
        _ = toggle(tr("通知音", "Sound"), watch.sound, 237, #selector(soundChanged(_:)))
        _ = popup(Tone.allCases.map(\.rawValue), Tone.allCases.firstIndex(of: watch.tone) ?? 0,
                  145, 235, 142, watch.sound, tr("音色", "Tone"), #selector(toneChanged(_:)))
        _ = popup(Preferences.repeats.map { tr("\($0) 秒ごと", "Every \($0) s") },
                  Preferences.repeats.firstIndex(of: watch.repeatSeconds) ?? 1,
                  294, 235, 160, watch.sound, tr("繰り返し間隔", "Sound interval"), #selector(repeatChanged(_:)))
        separator(detail, 25, 282, 424)
        let muted = watch.sound && app.prefs.volume == 0
        let active = watch.light || (watch.sound && !muted)
        let hint = muted ? tr("通知音量が0%のため消音中", "Alert volume is set to 0%") :
            active ? tr("4秒間テスト", "Preview for 4 seconds") : tr("メニューバーのみに通知", "Menu bar alerts only")
        label(hint, in: detail, 25, 313, 245, 12, .medium, .secondaryLabelColor)
        let preview = button(app.testing ? tr("テスト停止", "Stop preview") : tr("通知をテスト", "Test alert"),
                             #selector(test), in: detail, 278, 304, 175, symbol: app.testing ? "stop.fill" : "play.fill")
        preview.isEnabled = active || app.testing
    }

    func toggle(_ title: String, _ checked: Bool, _ y: CGFloat, _ action: Selector) -> NSSwitch {
        label(title, in: detail, 25, y + 4, 68, 13, .medium)
        let control = NSSwitch()
        control.state = checked ? .on : .off
        control.target = self
        control.action = action
        control.setAccessibilityLabel(title)
        place(control, in: detail, 91, y, 40, 26)
        return control
    }

    func popup(_ titles: [String], _ index: Int, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
               _ enabled: Bool, _ label: String, _ action: Selector) -> NSPopUpButton {
        let control = NSPopUpButton()
        control.addItems(withTitles: titles)
        control.selectItem(at: index)
        control.target = self
        control.action = action
        control.isEnabled = enabled
        control.setAccessibilityLabel(label)
        place(control, in: detail, x, y, width, 30)
        return control
    }

    func modify(_ change: (inout Watch) -> Void) {
        guard var watch = selected else { return }
        change(&watch)
        send(.update(watch))
    }

    @objc func lightChanged(_ s: NSSwitch) { modify { $0.light = s.state == .on } }
    @objc func soundChanged(_ s: NSSwitch) { modify { $0.sound = s.state == .on } }
    @objc func tintChanged(_ s: NSPopUpButton) { modify { $0.tint = Tint.allCases[s.indexOfSelectedItem] } }
    @objc func patternChanged(_ s: NSPopUpButton) { modify { $0.pattern = Pattern.allCases[s.indexOfSelectedItem] } }
    @objc func toneChanged(_ s: NSPopUpButton) { modify { $0.tone = Tone.allCases[s.indexOfSelectedItem] } }
    @objc func repeatChanged(_ s: NSPopUpButton) { modify { $0.repeatSeconds = Preferences.repeats[s.indexOfSelectedItem] } }
}
