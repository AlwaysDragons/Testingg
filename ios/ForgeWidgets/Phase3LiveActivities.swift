import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// Live Activities / Dynamic Island: the YMCA shift in progress and the Lawn Bros job timer.
// Pay and customer names are privacySensitive (hidden on the Lock Screen while locked).

struct ShiftLiveActivity: Widget {
    private static let tint = LAStyle.shiftTint

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShiftActivityAttributes.self) { context in
            ShiftLockScreenView(attributes: context.attributes, state: context.state, tint: Self.tint)
                .widgetURL(URL(string: "forge://pay"))
        } dynamicIsland: { context in
            let a = context.attributes
            let now = Date()
            let phase = LiveActivityText.shiftPhase(start: a.start, end: a.end, now: now)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label(a.jobName, systemImage: "figure.pool.swim").font(.caption).lineLimit(1) }
                DynamicIslandExpandedRegion(.trailing) {
                    switch phase {
                    case .upcoming: Text(timerInterval: now...a.start, countsDown: true).monospacedDigit().frame(width: 72)
                    case .running: Text(timerInterval: now...max(now, a.end), countsDown: true).monospacedDigit().frame(width: 72)
                    case .over: Text("Done").font(.caption.weight(.semibold)).foregroundStyle(Self.tint)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(timerInterval: a.start...max(a.start.addingTimeInterval(1), a.end), countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                            .tint(Self.tint)
                        Text(ShiftLockScreenView.islandLine(a, context.state, phase: phase))
                            .font(.caption2).foregroundStyle(.secondary).privacySensitive()
                    }
                }
            } compactLeading: {
                Image(systemName: "figure.pool.swim").foregroundStyle(Self.tint)
            } compactTrailing: {
                switch phase {
                case .upcoming: Text(timerInterval: now...a.start, countsDown: true).monospacedDigit().frame(width: 48)
                case .running: Text(timerInterval: now...max(now, a.end), countsDown: true).monospacedDigit().frame(width: 48)
                case .over: Image(systemName: "checkmark").foregroundStyle(Self.tint)
                }
            } minimal: {
                Image(systemName: "figure.pool.swim").foregroundStyle(Self.tint)
            }
            .widgetURL(URL(string: "forge://pay"))
        }
    }
}

/// The shift card: job, "$33.23 of $47.40 · as of 10:48 AM", "Ends 12:00 PM", time left on the right and a
/// bar that fills by itself through the shift. Before the shift: a countdown to the start. After: "Done".
struct ShiftLockScreenView: View {
    let attributes: ShiftActivityAttributes
    let state: ShiftActivityAttributes.ContentState
    let tint: Color

    var body: some View {
        let a = attributes
        let now = Date()
        let phase = LiveActivityText.shiftPhase(start: a.start, end: a.end, now: now)
        LACard(title: a.jobName, subtitle: Self.payLine(a, state, phase: phase), caption: Self.timeLine(a, phase: phase), isPrivate: true) {
            switch phase {
            case .upcoming: LATimer(range: now...a.start, countsDown: true, label: "Starts in")
            case .running: LATimer(range: now...max(now, a.end), countsDown: true)
            case .over: LAValue(text: "Done", tint: tint)
            }
        } bar: {
            LATimeBar(range: a.start...max(a.start.addingTimeInterval(1), a.end), tint: tint)
        } footer: {
            EmptyView()
        }
    }

    /// "$33.23 of $47.40 · as of 10:48 AM"; once over, the whole estimate.
    static func payLine(_ a: ShiftActivityAttributes, _ s: ShiftActivityAttributes.ContentState, phase: LiveActivityText.ShiftPhase) -> String {
        switch phase {
        case .upcoming: return String(format: "$%.2f est.", max(0, a.pay))
        case .running: return LiveActivityText.shiftMoney(earned: s.earned, pay: a.pay) + " · as of " + LiveActivityText.time(s.asOf)
        case .over: return String(format: "$%.2f earned (est.)", max(0, a.pay))
        }
    }

    /// "Starts 10:00 AM" / "Ends 12:00 PM" / "Ended 12:00 PM".
    static func timeLine(_ a: ShiftActivityAttributes, phase: LiveActivityText.ShiftPhase) -> String {
        switch phase {
        case .upcoming: return "Starts " + LiveActivityText.time(a.start) + " · ends " + LiveActivityText.time(a.end)
        case .running: return "Ends " + LiveActivityText.time(a.end)
        case .over: return "Ended " + LiveActivityText.time(a.end)
        }
    }

    static func islandLine(_ a: ShiftActivityAttributes, _ s: ShiftActivityAttributes.ContentState, phase: LiveActivityText.ShiftPhase) -> String {
        switch phase {
        case .upcoming: return timeLine(a, phase: phase)
        case .running: return LiveActivityText.shiftMoney(earned: s.earned, pay: a.pay) + " · ends " + LiveActivityText.time(a.end)
        case .over: return payLine(a, s, phase: phase)
        }
    }
}

struct LawnJobLiveActivity: Widget {
    private static let tint = Color(.sRGB, red: 0.25, green: 0.65, blue: 0.42, opacity: 1)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LawnJobActivityAttributes.self) { context in
            let a = context.attributes
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lawn Bros job").font(.caption).foregroundStyle(.secondary)
                    Text(a.customer).font(.headline).privacySensitive()
                    Text(a.service).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let price = LiveActivityFormat.jobPrice(a.price) {
                        Text(money3(price)).font(.subheadline.weight(.semibold)).monospacedDigit().privacySensitive()
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Text(timerInterval: context.state.startedAt...Date.distantFuture, countsDown: false)
                        .font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                        .multilineTextAlignment(.trailing).frame(maxWidth: 110).foregroundStyle(Self.tint)
                    Button(intent: StopLawnJobTimerIntent()) { Label("Stop", systemImage: "stop.fill").font(.caption) }
                        .tint(Self.tint)
                }
            }
            .padding()
            .widgetURL(WidgetDeepLinkURL.make("lawnbros", "job", a.jobId))
        } dynamicIsland: { context in
            let a = context.attributes
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label(a.customer, systemImage: "leaf").font(.caption).lineLimit(1).privacySensitive() }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: context.state.startedAt...Date.distantFuture, countsDown: false).monospacedDigit().frame(width: 72)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(a.service).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if let price = LiveActivityFormat.jobPrice(a.price) {
                            Text(money3(price)).font(.caption.weight(.semibold)).monospacedDigit().privacySensitive()
                        }
                        Spacer()
                        Button(intent: StopLawnJobTimerIntent()) { Label("Stop", systemImage: "stop.fill").font(.caption) }.tint(Self.tint)
                    }
                }
            } compactLeading: {
                Image(systemName: "leaf").foregroundStyle(Self.tint)
            } compactTrailing: {
                Text(timerInterval: context.state.startedAt...Date.distantFuture, countsDown: false).monospacedDigit().frame(width: 48)
            } minimal: {
                Image(systemName: "leaf").foregroundStyle(Self.tint)
            }
            .widgetURL(WidgetDeepLinkURL.make("lawnbros", "job", a.jobId))
        }
    }
}
