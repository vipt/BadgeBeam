import AppKit
import QuartzCore

extension Tint {
    var color: NSColor {
        switch self {
        case .blue: .init(srgbRed: 0.08, green: 0.49, blue: 1, alpha: 1)
        case .mint: .init(srgbRed: 0.00, green: 0.78, blue: 0.62, alpha: 1)
        case .orange: .init(srgbRed: 1, green: 0.52, blue: 0.04, alpha: 1)
        case .red: .init(srgbRed: 1, green: 0.19, blue: 0.28, alpha: 1)
        case .purple: .init(srgbRed: 0.63, green: 0.32, blue: 1, alpha: 1)
        }
    }
}

struct Beam: Equatable {
    let tint: Tint
    let pattern: Pattern
}

struct Signals: Equatable {
    var beams: [Beam] = []
    var sounds: [Tone: Int] = [:]
    let gain: Float

    init(_ watches: [Watch] = [], volume: Int = Preferences.defaultVolume) {
        gain = Float(min(100, max(0, volume))) / 100
        for watch in watches {
            let beam = Beam(tint: watch.tint, pattern: watch.pattern)
            if watch.light && !beams.contains(beam) { beams.append(beam) }
            if watch.sound && gain > 0 {
                sounds[watch.tone] = min(sounds[watch.tone] ?? Int.max, watch.repeatSeconds)
            }
        }
    }
}

@MainActor final class EdgePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    // Four narrow strips avoid a persistent, full-resolution, full-screen backing store.
    init(frame: CGRect, edge: Int, beams: [Beam], reduce: Bool) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        canHide = false
        isExcludedFromWindowsMenu = true
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        setFrame(frame, display: false)
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        let root = CALayer()
        root.frame = view.bounds
        view.layer = root
        view.wantsLayer = true
        view.setAccessibilityElement(false)
        contentView = view
        let strip = CALayer()
        strip.bounds = CGRect(x: 0, y: 0, width: max(frame.width, frame.height),
                              height: min(frame.width, frame.height))
        strip.position = CGPoint(x: frame.width / 2, y: frame.height / 2)
        strip.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(edge) * .pi / 2))
        root.addSublayer(strip)
        let width = strip.bounds.width / CGFloat(beams.count)
        for (i, beam) in beams.enumerated() {
            let part = CALayer()
            part.frame = CGRect(x: CGFloat(i) * width, y: 0, width: width, height: strip.bounds.height)
            part.masksToBounds = true
            strip.addSublayer(part)
            Self.draw(on: part, beam: beam, reduce: reduce)
        }
    }

    private static func draw(on layer: CALayer, beam: Beam, reduce: Bool) {
        let color = beam.tint.color
        let halo = CAGradientLayer()
        halo.frame = layer.bounds
        halo.startPoint = CGPoint(x: 0.5, y: 0)
        halo.endPoint = CGPoint(x: 0.5, y: 1)
        halo.colors = [1.0, 1, 0.44, 0.10, 0].map { color.withAlphaComponent($0).cgColor }
        halo.locations = [0, 0.16, 0.36, 0.68, 1]
        layer.addSublayer(halo)
        let line = CALayer()
        line.backgroundColor = NSColor.white.withAlphaComponent(0.76).cgColor
        line.frame = CGRect(x: 0, y: 1, width: layer.bounds.width, height: 1.5)
        layer.addSublayer(line)
        guard !reduce else { return }
        let animation: CAAnimation
        switch beam.pattern {
        case .steady: return
        case .gentle, .double:
            let pulse = CAKeyframeAnimation(keyPath: "opacity")
            pulse.values = beam.pattern == .gentle ? [1, 0.38, 1] : [0.32, 1, 0.4, 1, 0.32, 0.32]
            pulse.keyTimes = beam.pattern == .gentle ? [0, 0.5, 1] : [0, 0.12, 0.25, 0.38, 0.6, 1]
            pulse.duration = beam.pattern == .gentle ? 2.8 : 2.3
            pulse.calculationMode = .cubic
            animation = pulse
        case .chase:
            let band = CAGradientLayer()
            let w = layer.bounds.width * 0.33
            band.frame = CGRect(x: -w, y: 0, width: w, height: 7)
            band.startPoint = CGPoint(x: 0, y: 0.5)
            band.endPoint = CGPoint(x: 1, y: 0.5)
            band.colors = [NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
            layer.addSublayer(band)
            let flow = CABasicAnimation(keyPath: "position.x")
            flow.fromValue = -w / 2
            flow.toValue = layer.bounds.width + w / 2
            flow.duration = 1.55
            flow.repeatCount = .infinity
            band.add(flow, forKey: "flow")
            return
        case .ripple:
            let wave = CALayer()
            wave.backgroundColor = color.cgColor
            wave.frame = CGRect(x: 0, y: 0, width: layer.bounds.width, height: 4)
            layer.addSublayer(wave)
            let move = CABasicAnimation(keyPath: "position.y")
            move.fromValue = 3
            move.toValue = layer.bounds.height
            move.duration = 1.6
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = move.duration
            let group = CAAnimationGroup()
            group.animations = [move, fade]
            group.duration = move.duration
            group.repeatCount = .infinity
            wave.add(group, forKey: "wave")
            return
        }
        animation.repeatCount = .infinity
        layer.add(animation, forKey: "pulse")
    }
}

@MainActor final class Output {
    private var panels: [EdgePanel] = []
    private var current = Signals()
    private var timer: Task<Void, Never>?
    private var sound: NSSound?
    private var playing: Tone?
    private var last: [Tone: ContinuousClock.Instant] = [:]
    private var available = ContinuousClock.now

    func update(_ signals: Signals) {
        let old = current
        current = signals
        if old.beams != signals.beams { redraw() }
        if old.gain != signals.gain { sound?.volume = signals.gain }
        guard old.sounds != signals.sounds else { return }
        if let playing, signals.sounds[playing] == nil {
            sound?.stop()
            sound = nil
            self.playing = nil
        }
        last = last.filter { signals.sounds[$0.key] != nil }
        if signals.sounds.isEmpty { available = .now }
        advance()
    }

    func redraw() {
        panels.forEach { $0.close() }
        panels.removeAll()
        guard !current.beams.isEmpty else { return }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for screen in NSScreen.screens {
            let f = screen.frame
            let t: CGFloat = 32
            let edges = [
                CGRect(x: f.minX, y: f.minY, width: f.width, height: t),
                CGRect(x: f.maxX - t, y: f.minY, width: t, height: f.height),
                CGRect(x: f.minX, y: f.maxY - t, width: f.width, height: t),
                CGRect(x: f.minX, y: f.minY, width: t, height: f.height)
            ]
            for (i, rect) in edges.enumerated() {
                let panel = EdgePanel(frame: rect, edge: i, beams: current.beams, reduce: reduce)
                panels.append(panel)
                panel.orderFrontRegardless()
            }
        }
    }

    private func advance() {
        timer?.cancel()
        timer = nil
        let now = ContinuousClock.now
        let due = current.sounds.mapValues { Duration.seconds($0) }.map { tone, delay in
            (tone, last[tone].map { $0 + delay } ?? now)
        }.min { $0.1 < $1.1 }
        guard let (tone, when) = due else { return }
        if when <= now, available <= now, sound?.isPlaying != true {
            sound = NSSound(named: NSSound.Name(tone.rawValue))
            playing = tone
            sound?.volume = current.gain
            sound?.play()
            last[tone] = now
            available = now + .seconds(1)
            advance()
            return
        }
        let deadline = max(when, available, now + .milliseconds(150))
        timer = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            self?.advance()
        }
    }
}
