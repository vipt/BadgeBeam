import Foundation
import ServiceManagement

enum LoginState: String, Codable, Sendable {
    case off, on, needsApproval
}

@MainActor
protocol LoginService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginService {}

@MainActor
struct LoginItem {
    private let service: any LoginService
    private let store: UserDefaults
    private let initializedKey = "didInitializeOpenAtLogin"

    init(service: any LoginService = SMAppService.mainApp, store: UserDefaults = .standard) {
        self.service = service
        self.store = store
    }

    var state: LoginState {
        switch service.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        default: .off
        }
    }

    // Remember only the one-time default. macOS owns the actual setting,
    // including changes made outside BadgeBeam.
    func applyDefaultIfNeeded() throws {
        guard !store.bool(forKey: initializedKey) else { return }
        store.set(true, forKey: initializedKey)
        // A first launch can report .notFound before the login item has a record.
        switch service.status {
        case .notRegistered, .notFound: try service.register()
        default: break
        }
    }

    func setEnabled(_ enabled: Bool) throws {
        store.set(true, forKey: initializedKey)
        let current = state
        if enabled && current == .off {
            try service.register()
        } else if !enabled && current != .off {
            try service.unregister()
        }
    }
}
