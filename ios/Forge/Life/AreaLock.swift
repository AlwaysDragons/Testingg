import Foundation
import LocalAuthentication
import Observation

/// Face ID lock per area (`areas.config.locked`). Unlocked areas stay open until the app goes to the background.
@Observable
@MainActor
final class AreaLock {
    private(set) var unlocked: Set<UUID> = []

    static func isLocked(_ area: Area) -> Bool { area.config["locked"]?.bool ?? false }

    func isOpen(_ area: Area) -> Bool { !Self.isLocked(area) || unlocked.contains(area.id) }

    func unlock(_ area: Area) async -> Bool {
        guard Self.isLocked(area) else { return true }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        let epoch = lockEpoch
        let ok = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock \(area.name)")) ?? false
        // The app went to the background while Face ID was up: that lock wins, the area stays locked.
        guard ok, epoch == lockEpoch else { return false }
        unlocked.insert(area.id)
        return true
    }

    /// Bumped by every `lockAll()`, so an unlock that finishes after it can't reopen an area.
    @ObservationIgnored private var lockEpoch = 0

    func lockAll() {
        lockEpoch += 1
        unlocked = []
    }
}
