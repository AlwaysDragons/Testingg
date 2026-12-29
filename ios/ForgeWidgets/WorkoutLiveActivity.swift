import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// The in-progress workout on the Lock Screen and in the Dynamic Island: the next set (exercise,
// weight × reps, "Set 2 of 3"), a big rest countdown while resting, a progress bar, and buttons to add
// 15 s of rest or log the set (LogWorkoutSetIntent / AddRestTimeIntent, run in the app).
// Started by ForgeLiveActivity in the app. Older states without the set fields still draw (no buttons).

struct WorkoutLiveActivity: Widget {
    static let tint = Color(.sRGB, red: 0.30, green: 0.56, blue: 1.0, opacity: 1)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            WorkoutLockScreenView(attributes: context.attributes, state: context.state, tint: Self.tint)
                .activityBackgroundTint(Color.black.opacity(0.88))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string: "forge://workout"))
        } dynamicIsland: { context in
            let a = context.attributes
            let s = context.state
            let now = Date()
            let resting = LiveActivityFormat.isResting(restEndsAt: s.restEndsAt, now: now)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LiveActivityFormat.exerciseLine(s.exercise))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Text(s.setText ?? LiveActivityFormat.setsLabel(done: s.setsDone, total: s.totalSets))
                            .font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.6)
                        if let label = s.setLabel {
                            Text(label).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    WorkoutClock(attributes: a, state: s, resting: resting, now: now, tint: Self.tint,
                                 size: 22, labelColor: .secondary, idleColor: .primary)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    WorkoutButtonsRow(state: s, resting: resting, tint: Self.tint, secondary: Color.gray.opacity(0.35))
                }
            } compactLeading: {
                if let short = LiveActivityFormat.compactSetLabel(s.setLabel) {
                    Text(short).font(.caption.weight(.semibold)).monospacedDigit().lineLimit(1)
                } else {
                    Image(systemName: resting ? "timer" : "dumbbell.fill").foregroundStyle(Self.tint)
                }
            } compactTrailing: {
                if resting, let end = s.restEndsAt {
                    Text(timerInterval: LiveActivityFormat.countdownRange(to: end, now: now), countsDown: true)
                        .monospacedDigit().foregroundStyle(Self.tint).frame(width: 44)
                } else {
                    Text(timerInterval: a.startedAt...Date.distantFuture, countsDown: false)
                        .monospacedDigit().frame(width: 48)
                }
            } minimal: {
                Image(systemName: resting ? "timer" : "dumbbell.fill").foregroundStyle(Self.tint)
            }
            .widgetURL(URL(string: "forge://workout"))
        }
    }
}

/// Lock Screen banner: next set on the left, rest countdown (or elapsed) on the right, a progress bar,
/// then "+15" and "Log set 2".
private struct WorkoutLockScreenView: View {
    let attributes: WorkoutActivityAttributes
    let state: WorkoutActivityAttributes.ContentState
    let tint: Color

    var body: some View {
        let now = Date()
        let resting = LiveActivityFormat.isResting(restEndsAt: state.restEndsAt, now: now)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LiveActivityFormat.exerciseLine(state.exercise))
                        .font(.subheadline).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    Text(state.setText ?? LiveActivityFormat.setsLabel(done: state.setsDone, total: state.totalSets))
                        .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                    if let label = state.setLabel {
                        Text(label).font(.caption).foregroundStyle(.white.opacity(0.6))
                    }
                }
                Spacer(minLength: 8)
                WorkoutClock(attributes: attributes, state: state, resting: resting, now: now, tint: tint,
                             size: 34, labelColor: .white.opacity(0.6), idleColor: .white)
            }

            WorkoutProgressBar(state: state, resting: resting, tint: tint)

            WorkoutButtonsRow(state: state, resting: resting, tint: tint, secondary: Color.white.opacity(0.18))
        }
        .padding()
    }
}

/// "Rest" + accent countdown while resting, else "Elapsed" + the workout clock.
private struct WorkoutClock: View {
    let attributes: WorkoutActivityAttributes
    let state: WorkoutActivityAttributes.ContentState
    let resting: Bool
    let now: Date
    let tint: Color
    let size: CGFloat
    let labelColor: Color
    let idleColor: Color

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            if resting, let end = state.restEndsAt {
                Text("Rest").font(.caption).foregroundStyle(labelColor)
                Text(timerInterval: LiveActivityFormat.countdownRange(to: end, now: now), countsDown: true)
                    .font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(tint).multilineTextAlignment(.trailing).frame(maxWidth: size * 3.4, alignment: .trailing)
            } else {
                Text("Elapsed").font(.caption).foregroundStyle(labelColor)
                Text(timerInterval: attributes.startedAt...Date.distantFuture, countsDown: false)
                    .font(.system(size: size * 0.7, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(idleColor).multilineTextAlignment(.trailing).frame(maxWidth: size * 3.4, alignment: .trailing)
            }
        }
    }
}

/// Rest draining while resting (needs restStartedAt), otherwise sets done / planned.
private struct WorkoutProgressBar: View {
    let state: WorkoutActivityAttributes.ContentState
    let resting: Bool
    let tint: Color

    var body: some View {
        if resting, let range = LiveActivityFormat.restRange(start: state.restStartedAt, end: state.restEndsAt) {
            ProgressView(timerInterval: range, countsDown: true, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                .tint(tint)
        } else if state.totalSets > 0 {
            ProgressView(value: LiveActivityFormat.setsProgress(done: state.setsDone, total: state.totalSets))
                .tint(tint)
        }
    }
}

/// "+15" (while resting) and the wide "Log set 2" (when there's an open set). Nothing when neither applies.
private struct WorkoutButtonsRow: View {
    let state: WorkoutActivityAttributes.ContentState
    let resting: Bool
    let tint: Color
    let secondary: Color

    var body: some View {
        // "+15" fills the row on its own once every set is done.
        let plusWidth: CGFloat? = state.nextSetId == nil ? CGFloat.infinity : nil
        if resting || state.nextSetId != nil {
            HStack(spacing: 8) {
                if resting {
                    Button(intent: AddRestTimeIntent(seconds: 15)) {
                        Text("+15").font(.subheadline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(.white)
                            .frame(minWidth: 56)
                            .frame(maxWidth: plusWidth)
                            .padding(.vertical, 8)
                            .background(secondary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                if let id = state.nextSetId {
                    Button(intent: LogWorkoutSetIntent(setId: id)) {
                        Text(LiveActivityFormat.logButtonTitle(state.setLabel))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(tint, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
