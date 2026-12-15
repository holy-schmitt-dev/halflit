import ServiceManagement

/// The system's login item registration. Tests use a fake.
@MainActor protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
    func openLoginItemsSettings()
}

/// Halflit itself as a login item, through SMAppService.mainApp (docs/SPEC.md 4.4).
///
/// This only works from a bundled, signed Halflit.app. Run from `swift build` output there is no app
/// bundle to register, so register() throws and the toggle shows the error.
@MainActor struct MainAppLoginItem: LoginItemService {
    var status: SMAppService.Status { SMAppService.mainApp.status }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
    func openLoginItemsSettings() { SMAppService.openSystemSettingsLoginItems() }
}

enum LoginItemState: Equatable, Sendable {
    case off
    case on
    /// Registered, but the user has to allow it in System Settings.
    case needsApproval
    case failed(String)

    static let approvalMessage = "Allow Halflit in System Settings > General > Login Items."

    var isOn: Bool { self == .on || self == .needsApproval }

    var message: String? {
        switch self {
        case .off, .on: nil
        case .needsApproval: Self.approvalMessage
        case .failed(let reason): "Could not change Open at Login: \(reason)"
        }
    }
}

/// Open at Login. Off by default: nothing is registered until the user turns it on.
@MainActor final class LoginItem {
    private let service: any LoginItemService

    init(service: any LoginItemService) { self.service = service }

    var state: LoginItemState {
        switch service.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        default: .off
        }
    }

    /// Registers or unregisters. When macOS wants the user's approval, opens Login Items settings.
    func setEnabled(_ enabled: Bool) -> LoginItemState {
        do {
            if enabled { try service.register() } else { try service.unregister() }
        } catch {
            if enabled, service.status == .requiresApproval {
                service.openLoginItemsSettings()
                return .needsApproval
            }
            return .failed(error.localizedDescription)
        }
        let result = state
        if enabled, result == .needsApproval { service.openLoginItemsSettings() }
        return result
    }
}
