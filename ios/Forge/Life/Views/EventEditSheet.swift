import EventKit
import EventKitUI
import SwiftUI

/// The system event editor (`EKEventEditViewController`) in a sheet: edit an existing event, or review a prefilled
/// new one (a concert) and tap Add yourself. Nothing is saved unless you tap Add / Done in it.
/// On iOS 17 a new event can be added this way even without calendar access (the editor runs outside the app).
struct EventEditSheet: UIViewControllerRepresentable {
    enum Source {
        case existing(EKEvent, EKEventStore)
        case draft(ConcertCalendarDraft)
    }

    let source: Source
    /// true when the event was saved (or deleted from inside the editor).
    var onDone: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let vc = EKEventEditViewController()
        switch source {
        case .existing(let event, let store):
            vc.eventStore = store
            vc.event = event
        case .draft(let d):
            let store = EKEventStore()
            let e = EKEvent(eventStore: store)
            e.title = d.title
            e.startDate = d.start
            e.endDate = d.end
            e.isAllDay = d.isAllDay
            e.location = d.location.isEmpty ? nil : d.location
            e.notes = d.notes
            vc.eventStore = store
            vc.event = e
            context.coordinator.store = store   // the editor doesn't retain a store we made here
        }
        vc.editViewDelegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: EKEventEditViewController, context: Context) {}

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let onDone: (Bool) -> Void
        var store: EKEventStore?
        init(onDone: @escaping (Bool) -> Void) { self.onDone = onDone }

        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            onDone(action == .saved || action == .deleted)
        }
    }
}

/// Identifiable wrapper so `.sheet(item:)` can present the editor for a concert draft.
struct ConcertDraftBox: Identifiable {
    let id = UUID()
    let draft: ConcertCalendarDraft
}
