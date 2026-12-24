import EventKit
import EventKitUI
import SwiftUI

/// One calendar event, opened from Home's calendar row. Uses the system event screen (time, location,
/// notes, invitees), read-only; editing stays in the Calendar app. If the event is gone, says so.
struct EventDetailHost: View {
    @Environment(CalendarService.self) private var calendar
    @Environment(\.selectTab) private var selectTab
    let eventId: String

    var body: some View {
        if let event = calendar.ekEvent(for: eventId) {
            EventKitDetail(event: event)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(event.title ?? "Event")
                .navigationBarTitleDisplayMode(.inline)
        } else {
            EmptyState(symbol: "calendar", title: "Event not found",
                       message: "It may have been moved or deleted in Calendar.",
                       actionTitle: "Open Today") { selectTab(.today) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .dsScreen()
                .navigationTitle("Event")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// `EKEventViewController` in SwiftUI.
private struct EventKitDetail: UIViewControllerRepresentable {
    let event: EKEvent

    func makeUIViewController(context: Context) -> EKEventViewController {
        let vc = EKEventViewController()
        vc.event = event
        vc.allowsEditing = false
        vc.allowsCalendarPreview = true
        return vc
    }

    func updateUIViewController(_ vc: EKEventViewController, context: Context) {
        if vc.event != event { vc.event = event }
    }
}
