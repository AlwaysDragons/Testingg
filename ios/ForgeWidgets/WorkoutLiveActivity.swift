import ActivityKit
import SwiftUI
import WidgetKit

// The in-progress workout on the Lock Screen and in the Dynamic Island: elapsed time, current exercise,
// sets done / planned, and a big rest countdown while resting. Started by ForgeLiveActivity in the app.

struct WorkoutLiveActivity: Widget {
    private static let tint = Color(.sRGB, red: 0.30, green: 0.56, blue: 1.0, opacity: 1)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            WorkoutLockScreenView(attributes: context.attributes, state: context.state, tint: Self.tint)
                .activityBackgroundTint(Color.black.opacity(0.88))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string: "forge://gym"))
        } dynamicIsland: { context in
            let a = context.attributes
            let s = context.state
            let now = Date()
            let resting = LiveActivityFormat.isResting(restEndsAt: s.restEndsAt, now: now)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(a.title).lineLimit(1)
                    } icon: {
                        Image(systemName: "dumbbell.fill").foregroundStyle(Self.tint)
                    }
                    .font(.caption)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: a.startedAt...Date.distantFuture, countsDown: false)
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing).frame(width: 64)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .lastTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(LiveActivityFormat.exerciseLine(s.exercise))
                                .font(.headline).lineLimit(1)
                            Text(LiveActivityFormat.setsLabel(done: s.setsDone, total: s.totalSets))
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer()
                        if resting, let end = s.restEndsAt {
                            VStack(alignment: .trailing, spacing: 0) {
                                Text("Rest").font(.caption2).foregroundStyle(.secondary)
                                Text(timerInterval: LiveActivityFormat.countdownRange(to: end, now: now), countsDown: true)
                                    .font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                                    .foregroundStyle(Self.tint).multilineTextAlignment(.trailing).frame(width: 90)
                            }
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: resting ? "timer" : "dumbbell.fill").foregroundStyle(Self.tint)
            } compactTrailing: {
                if resting, let end = s.restEndsAt {
                    Text(timerInterval: LiveActivityFormat.countdownRange(to: end, now: now), countsDown: true)
                        .monospacedDigit().foregroundStyle(Self.tint).frame(width: 48)
                } else {
                    Text(timerInterval: a.startedAt...Date.distantFuture, countsDown: false)
                        .monospacedDigit().frame(width: 48)
                }
            } minimal: {
                Image(systemName: resting ? "timer" : "dumbbell.fill").foregroundStyle(Self.tint)
            }
            .widgetURL(URL(string: "forge://gym"))
        }
    }
}

/// Lock Screen banner: header (title + elapsed), then either the rest countdown or the exercise, then sets.
private struct WorkoutLockScreenView: View {
    let attributes: WorkoutActivityAttributes
    let state: WorkoutActivityAttributes.ContentState
    let tint: Color

    var body: some View {
        let now = Date()
        let resting = LiveActivityFormat.isResting(restEndsAt: state.restEndsAt, now: now)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label {
                    Text(attributes.title).lineLimit(1)
                } icon: {
                    Image(systemName: "dumbbell.fill").foregroundStyle(tint)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                Spacer()
                Text(timerInterval: attributes.startedAt...Date.distantFuture, countsDown: false)
                    .font(.system(.title3, design: .rounded, weight: .bold)).monospacedDigit()
                    .foregroundStyle(.white).multilineTextAlignment(.trailing).frame(maxWidth: 110)
            }

            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LiveActivityFormat.exerciseLine(state.exercise))
                        .font(.headline).foregroundStyle(.white).lineLimit(1)
                    Text(LiveActivityFormat.setsLabel(done: state.setsDone, total: state.totalSets))
                        .font(.caption).foregroundStyle(.white.opacity(0.6)).monospacedDigit()
                }
                Spacer()
                if resting, let end = state.restEndsAt {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("Rest").font(.caption).foregroundStyle(.white.opacity(0.6))
                        Text(timerInterval: LiveActivityFormat.countdownRange(to: end, now: now), countsDown: true)
                            .font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(tint).multilineTextAlignment(.trailing).frame(maxWidth: 130)
                    }
                }
            }

            if state.totalSets > 0 {
                ProgressView(value: LiveActivityFormat.setsProgress(done: state.setsDone, total: state.totalSets))
                    .tint(tint)
            }
        }
        .padding()
    }
}
