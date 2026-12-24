import LocalAuthentication
import SwiftUI
import UIKit

/// Optional Face ID lock for the whole app (Settings → Data → Lock Forge with Face ID). Off by default.
/// Locks when the app goes to the background; asks for Face ID (or the passcode) when it comes back.
/// Stored on this device only. Per-area locks (`AreaLock`) still work on top of this.
@Observable
@MainActor
final class AppLock {
    static let key = "app.faceIDLock"
    static let shared = AppLock()

    private(set) var enabled = UserDefaults.standard.bool(forKey: AppLock.key)
    /// Starts locked when the lock is on, so a cold launch asks too.
    private(set) var locked = UserDefaults.standard.bool(forKey: AppLock.key)
    private var authenticating = false
    /// One automatic Face ID prompt per lock, so cancelling it doesn't bring it straight back.
    @ObservationIgnored private var promptPending = UserDefaults.standard.bool(forKey: AppLock.key)

    /// Turning the lock on or off needs a successful check first, so nobody can lock you out or switch it off.
    func setEnabled(_ on: Bool) async -> Bool {
        guard on != enabled else { return true }
        guard await authenticate(reason: on ? "Turn on the Forge lock" : "Turn off the Forge lock") else { return false }
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.key)
        if !on { locked = false }
        return true
    }

    func lock() { if enabled { locked = true; promptPending = true } }

    /// Called when the app becomes active: prompts once after each lock. The Unlock button prompts again.
    func autoUnlock() async {
        guard promptPending else { return }
        promptPending = false
        await unlock()
    }

    func unlock() async {
        guard locked, !authenticating else { return }
        authenticating = true
        defer { authenticating = false }
        if await authenticate(reason: "Unlock Forge") { locked = false }
    }

    private func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// The lock screen. It's shown in its own window above everything, so open sheets are covered too.
private struct AppLockScreen: View {
    let lock: AppLock
    var body: some View {
        VStack(spacing: DS.Space.l) {
            Image(systemName: "lock").font(.largeTitle.weight(DS.symbolWeight)).foregroundStyle(DS.Palette.secondary)
            Text("Forge is locked").font(DS.Typo.title)
            Button("Unlock") { Task { await lock.unlock() } }
                .buttonStyle(PrimaryButtonStyle())
                .frame(maxWidth: 240)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DS.Palette.background.ignoresSafeArea())
    }
}

/// Shows the lock window while locked and asks to unlock when the app becomes active.
private struct AppLockCover: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @State private var window: UIWindow?
    private var lock: AppLock { AppLock.shared }

    func body(content: Content) -> some View {
        content
            .task {
                sync(lock.locked)
                if phase == .active { await lock.autoUnlock() }
            }
            .onChange(of: lock.locked) { _, locked in sync(locked) }
            .onChange(of: phase) { _, new in
                if new == .background { lock.lock() }
                if new == .active { Task { await lock.autoUnlock() } }
            }
    }

    private func sync(_ locked: Bool) {
        if locked, window == nil,
           let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            let w = UIWindow(windowScene: scene)
            w.windowLevel = .alert + 1
            w.rootViewController = UIHostingController(rootView: AppLockScreen(lock: lock))
            w.makeKeyAndVisible()
            window = w
        } else if !locked, let w = window {
            w.isHidden = true
            window = nil
        }
    }
}

extension View {
    /// Whole-app Face ID lock (no effect unless turned on in Settings).
    func appLock() -> some View { modifier(AppLockCover()) }
}
