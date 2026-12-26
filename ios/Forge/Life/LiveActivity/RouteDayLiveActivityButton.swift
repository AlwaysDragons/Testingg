import SwiftUI

/// "Start route" / "End route" on the Route day sheet: puts the route on the Lock Screen and in the
/// Dynamic Island (next stop, "Job 2 of 5", earned today, a Done button). Shown for today's route only.
struct LBRouteLiveActivityButton: View {
    let day: String
    /// Booked jobs in driving order.
    let jobIds: [String]
    let accent: Color

    @State private var note: String?
    @MainActor private var controller: RouteDayActivityController { RouteDayActivityController.shared }

    var body: some View {
        let running = controller.isRunning(day: day)
        let isToday = day == LawnBrosLogic.day(Date())
        Group {
            if running || (isToday && !jobIds.isEmpty) {
                Button {
                    toggle(running: running)
                } label: {
                    Label(running ? "End route" : "Start route", systemImage: running ? "stop.circle" : "play.circle")
                        .foregroundStyle(running ? DS.Palette.secondary : accent)
                }
                .accessibilityHint(running ? "Removes the route from the Lock Screen" : "Shows the next stop on the Lock Screen")
                if let note {
                    Text(note).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
            }
        }
        .onChange(of: jobIds) { controller.update(day: day, jobIds: jobIds) }
    }

    private func toggle(running: Bool) {
        if running {
            controller.stop()
            note = nil
            return
        }
        if !LiveActivityPrefs.isOn(.routeDay) {
            note = "Route day is off in Settings → Live Activities."
        } else if !LiveActivityHub.systemEnabled {
            note = "Live Activities are off for Forge in iOS Settings."
        } else if controller.start(day: day, jobIds: jobIds) {
            note = "On your Lock Screen. Mark jobs done there or here."
        } else {
            note = "Couldn't start the route."
        }
    }
}
