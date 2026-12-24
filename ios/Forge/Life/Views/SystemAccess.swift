import EventKit
import UIKit

/// Calendar / Reminders access that iOS won't ask for again (denied or restricted): the only fix is the
/// Settings app, so "Connect" buttons open it instead of silently doing nothing.
enum SystemAccess {
    static func isDenied(_ type: EKEntityType) -> Bool {
        let s = EKEventStore.authorizationStatus(for: type)
        return s == .denied || s == .restricted
    }

    @MainActor
    static func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
