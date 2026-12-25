import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// Live Activities / Dynamic Island: the YMCA shift in progress and the Lawn Bros job timer.
// Pay and customer names are privacySensitive (hidden on the Lock Screen while locked).

struct ShiftLiveActivity: Widget {
    private static let tint = Color(.sRGB, red: 0.25, green: 0.55, blue: 0.95, opacity: 1)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShiftActivityAttributes.self) { context in
            let a = context.attributes
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.jobName).font(.headline)
                        Text("\(money3(context.state.earned)) of \(money3(a.pay)) · as of \(context.state.asOf.formatted(date: .omitted, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary).privacySensitive()
                    }
                    Spacer()
                    Text(timerInterval: Date()...max(Date(), a.end), countsDown: true)
                        .font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                        .multilineTextAlignment(.trailing).frame(maxWidth: 110)
                }
                ProgressView(timerInterval: a.start...max(a.start.addingTimeInterval(1), a.end), countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .tint(Self.tint)
            }
            .padding()
            .widgetURL(URL(string: "forge://pay"))
        } dynamicIsland: { context in
            let a = context.attributes
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label(a.jobName, systemImage: "figure.pool.swim").font(.caption).lineLimit(1) }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: Date()...max(Date(), a.end), countsDown: true).monospacedDigit().frame(width: 72)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(timerInterval: a.start...max(a.start.addingTimeInterval(1), a.end), countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                            .tint(Self.tint)
                        Text("\(money3(context.state.earned)) earned of \(money3(a.pay)) est. · ends \(a.end.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2).foregroundStyle(.secondary).privacySensitive()
                    }
                }
            } compactLeading: {
                Image(systemName: "figure.pool.swim").foregroundStyle(Self.tint)
            } compactTrailing: {
                Text(timerInterval: Date()...max(Date(), a.end), countsDown: true).monospacedDigit().frame(width: 48)
            } minimal: {
                Image(systemName: "figure.pool.swim").foregroundStyle(Self.tint)
            }
            .widgetURL(URL(string: "forge://pay"))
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
