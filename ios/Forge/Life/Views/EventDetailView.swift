import EventKit
import EventKitUI
import SwiftUI

/// One calendar event, opened from Home's calendar row or Today's timeline. Uses the system event screen (time,
/// location, notes, invitees); Edit (calendars that allow changes) opens the system editor. If the event is gone, says so.
struct EventDetailHost: View {
    @Environment(CalendarService.self) private var calendar
    @Environment(\.selectTab) private var selectTab
    let eventId: String
    @State private var editing = false
    /// Bumped after an edit so the detail re-reads the saved event.
    @State private var version = 0

    var body: some View {
        if let event = calendar.ekEvent(for: eventId) {
            EventKitDetail(event: event)
                .id(version)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(event.title ?? "Event")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if event.calendar?.allowsContentModifications == true {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Edit") { editing = true }
                                .frame(minHeight: DS.Layout.minTouch)
                                .accessibilityHint("Change the time, title or place in Calendar")
                        }
                    }
                }
                .sheet(isPresented: $editing) {
                    EventEditSheet(source: .existing(event, calendar.eventStore)) { changed in
                        editing = false
                        if changed { DS.Haptics.success(); calendar.reload(); version += 1 }
                    }
                    .ignoresSafeArea()
                }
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
