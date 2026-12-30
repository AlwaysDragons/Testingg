import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// Live Activities / Dynamic Island: the YMCA shift in progress and the Lawn Bros job timer, in the shared
// hero card (LiveActivityStyle.swift). Pay and customer names are privacySensitive (hidden while locked).
// Timers and bars are Text(timerInterval:) / ProgressView(timerInterval:), so they move without updates.

struct ShiftLiveActivity: Widget {
    private static let tint = LAStyle.shiftTint
    private static let glyph = "figure.pool.swim"

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShiftActivityAttributes.self) { context in
            ShiftLockScreenView(attributes: context.attributes, state: context.state, tint: Self.tint)
                .widgetURL(URL(string: "forge://pay"))
        } dynamicIsland: { context in
            let a = context.attributes, s = context.state
            let now = Date()
            let phase = LiveActivityText.shiftPhase(start: a.start, end: a.end, now: now)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LABadge(symbol: Self.glyph, tint: Self.tint, size: 40).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    LAIslandCenter(label: a.jobName, tint: Self.tint) {
                        if phase == .upcoming {
                            LAHeadlineTimer(prefix: "Starts in", range: LiveActivityFormat.countdownRange(to: a.start, now: now))
                        } else {
                            Text(LiveActivityText.shiftHeadline(phase: phase, earned: s.earned, pay: a.pay)).privacySensitive()
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ShiftTrailing(attributes: a, phase: phase, now: now, tint: Self.tint, width: 64)
                        .font(.callout.weight(.semibold)).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        LATimeBar(range: a.start...max(a.start.addingTimeInterval(1), a.end), tint: Self.tint)
                        LAStyle.line(LiveActivityText.shiftSecondary(phase: phase, start: a.start, end: a.end))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: Self.glyph).foregroundStyle(Self.tint)
            } compactTrailing: {
                ShiftTrailing(attributes: a, phase: phase, now: now, tint: Self.tint, width: 48)
            } minimal: {
                Image(systemName: phase == .over ? "checkmark" : Self.glyph).foregroundStyle(Self.tint)
            }
            .widgetURL(URL(string: "forge://pay"))
        }
    }
}

/// Countdown to the start, time left, or a check once over.
private struct ShiftTrailing: View {
    let attributes: ShiftActivityAttributes
    let phase: LiveActivityText.ShiftPhase
    let now: Date
    let tint: Color
    let width: CGFloat

    var body: some View {
        switch phase {
        case .upcoming:
            Text(timerInterval: LiveActivityFormat.countdownRange(to: attributes.start, now: now), countsDown: true)
                .monospacedDigit().multilineTextAlignment(.trailing).frame(width: width)
        case .running:
            Text(timerInterval: LiveActivityFormat.countdownRange(to: attributes.end, now: now), countsDown: true)
                .monospacedDigit().multilineTextAlignment(.trailing).foregroundStyle(tint).frame(width: width)
        case .over:
            Image(systemName: "checkmark").foregroundStyle(tint)
        }
    }
}

/// The shift card: "YMCA · Learn & Play", "Earning $15.46", "Ends **12:00 PM**", a bar that fills by
/// itself through the shift, and "$15.46 of $47.40 · as of 9:18 AM" + time left in the strip.
/// Before the shift: "Starts in 12:40"; after it: "Earned $47.40".
struct ShiftLockScreenView: View {
    let attributes: ShiftActivityAttributes
    let state: ShiftActivityAttributes.ContentState
    let tint: Color

    var body: some View {
        let a = attributes
        let now = Date()
        let phase = LiveActivityText.shiftPhase(start: a.start, end: a.end, now: now)
        LAHeroCard(glyph: "figure.pool.swim", label: "YMCA · " + a.jobName, tint: tint) {
            if phase == .upcoming {
                LAHeadlineTimer(prefix: "Starts in", range: LiveActivityFormat.countdownRange(to: a.start, now: now))
            } else {
                Text(LiveActivityText.shiftHeadline(phase: phase, earned: state.earned, pay: a.pay)).privacySensitive()
            }
        } secondary: {
            LAStyle.line(LiveActivityText.shiftSecondary(phase: phase, start: a.start, end: a.end))
        } badge: {
            LABadge(symbol: phase == .over ? "checkmark" : "figure.pool.swim", tint: tint)
        } bar: {
            LATimeBar(range: a.start...max(a.start.addingTimeInterval(1), a.end), tint: tint)
        } strip: {
            HStack(spacing: 6) {
                Text(LiveActivityText.shiftStrip(phase: phase, earned: state.earned, pay: a.pay, asOf: state.asOf))
                    .privacySensitive()
                if phase == .running {
                    Spacer(minLength: 4)
                    Text(timerInterval: LiveActivityFormat.countdownRange(to: a.end, now: now), countsDown: true)
                        .monospacedDigit().multilineTextAlignment(.trailing).foregroundStyle(tint)
                        .frame(maxWidth: 70, alignment: .trailing)
                }
            }
        }
    }
}

// MARK: - Lawn Bros job

/// "Lawn Bros · Job", "Dave · Lawn Mowing", "Started **9:05 AM** · $45", the elapsed time in the badge
/// area, and "Next: Sarah · 10:30 AM" with a Stop button in the strip. Started from the job row / sheet,
/// or when the job is marked In progress (if turned on); ended when it's marked done.
struct LawnJobLiveActivity: Widget {
    private static let tint = LAStyle.lawnJobTint

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LawnJobActivityAttributes.self) { context in
            let a = context.attributes, s = context.state
            LAHeroCard(glyph: "leaf.fill", label: "Lawn Bros · Job", tint: Self.tint, showsChevron: false) {
                Text(LiveActivityText.lawnJobHeadline(customer: a.customer, service: a.service)).privacySensitive()
            } secondary: {
                LAStyle.line(LiveActivityText.lawnJobSecondary(startedAt: s.startedAt, price: a.price))
            } badge: {
                VStack(alignment: .trailing, spacing: 0) {
                    Text("Elapsed").font(.caption2).foregroundStyle(.secondary)
                    Text(timerInterval: s.startedAt...Date.distantFuture, countsDown: false)
                        .font(LAStyle.bigFont).monospacedDigit().foregroundStyle(Self.tint)
                        .multilineTextAlignment(.trailing).frame(maxWidth: 96, alignment: .trailing)
                }
            } bar: {
                EmptyView()
            } strip: {
                Text(s.nextJob ?? "Tap to open the job").privacySensitive()
                Spacer(minLength: 4)
                Button(intent: StopLawnJobTimerIntent()) {
                    LAStripButton(title: "Stop", symbol: "stop.fill", tint: Self.tint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop the job timer")
            }
            .widgetURL(WidgetDeepLinkURL.make("lawnbros", "job", a.jobId))
        } dynamicIsland: { context in
            let a = context.attributes, s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LABadge(symbol: "leaf.fill", tint: Self.tint, size: 40).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    LAIslandCenter(label: "Lawn Bros · Job", tint: Self.tint) {
                        Text(LiveActivityText.lawnJobHeadline(customer: a.customer, service: a.service)).privacySensitive()
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: s.startedAt...Date.distantFuture, countsDown: false)
                        .font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(Self.tint)
                        .multilineTextAlignment(.trailing).frame(width: 64).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        LAStyle.line(LiveActivityText.lawnJobSecondary(startedAt: s.startedAt, price: a.price))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
                        Spacer()
                        Button(intent: StopLawnJobTimerIntent()) {
                            LAStripButton(title: "Stop", symbol: "stop.fill", tint: Self.tint)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } compactLeading: {
                Image(systemName: "leaf.fill").foregroundStyle(Self.tint)
            } compactTrailing: {
                Text(timerInterval: s.startedAt...Date.distantFuture, countsDown: false)
                    .monospacedDigit().multilineTextAlignment(.trailing).frame(width: 48)
            } minimal: {
                Image(systemName: "leaf.fill").foregroundStyle(Self.tint)
            }
            .widgetURL(WidgetDeepLinkURL.make("lawnbros", "job", a.jobId))
        }
    }
}
