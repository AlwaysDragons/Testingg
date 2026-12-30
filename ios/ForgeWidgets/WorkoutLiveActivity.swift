import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// The in-progress workout on the Lock Screen and in the Dynamic Island: the next set (exercise,
// weight × reps, "Set 2 of 3"), a big rest countdown while resting, a progress bar, and buttons to add
// 15 s of rest or log the set (LogWorkoutSetIntent / AddRestTimeIntent, run in the app).
// Started by ForgeLiveActivity in the app. Older states without the set fields still draw (no buttons).

struct WorkoutLiveActivity: Widget {
    static let tint = LAStyle.workoutTint

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            WorkoutLockScreenView(attributes: context.attributes, state: context.state, tint: Self.tint)
                .widgetURL(URL(string: "forge://workout"))
        } dynamicIsland: { context in
            let a = context.attributes
            let s = context.state
            let now = Date()
            let resting = LiveActivityFormat.isResting(restEndsAt: s.restEndsAt, now: now)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LABadge(symbol: resting ? "timer" : "dumbbell.fill", tint: Self.tint, size: 40).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    LAIslandCenter(label: LiveActivityFormat.exerciseLine(s.exercise), tint: Self.tint) {
                        Text(LiveActivityText.workoutHeadline(resting: false, setText: s.setText, setLabel: s.setLabel,
                                                              setsDone: s.setsDone, totalSets: s.totalSets))
                            .monospacedDigit()
                    }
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

/// Lock Screen card (shared hero style): "Workout · Push day", a big "Rest 1:30" countdown while resting
/// (else the next set, "140 × 10"), "Bench Press · **Set 2 of 3**", the rest / sets bar, and a strip with
/// "3/12 sets" plus "+15" and "Log set 2". Same intents and behavior as before; only the look changed.
private struct WorkoutLockScreenView: View {
    let attributes: WorkoutActivityAttributes
    let state: WorkoutActivityAttributes.ContentState
    let tint: Color

    var body: some View {
        let now = Date()
        let resting = LiveActivityFormat.isResting(restEndsAt: state.restEndsAt, now: now)
        let hasButtons = resting || state.nextSetId != nil
        LAHeroCard(glyph: "dumbbell.fill", label: "Workout · " + attributes.title, tint: tint, showsChevron: !hasButtons) {
            if resting, let end = state.restEndsAt {
                LAHeadlineTimer(prefix: "Rest", range: LiveActivityFormat.countdownRange(to: end, now: now), tint: tint)
            } else {
                Text(LiveActivityText.workoutHeadline(resting: false, setText: state.setText, setLabel: state.setLabel,
                                                      setsDone: state.setsDone, totalSets: state.totalSets))
                    .monospacedDigit()
            }
        } secondary: {
            LAStyle.line(LiveActivityText.workoutSecondary(exercise: state.exercise, setLabel: state.setLabel,
                                                           resting: resting, setText: state.setText))
        } badge: {
            VStack(alignment: .trailing, spacing: 0) {
                Text("Elapsed").font(.caption2).foregroundStyle(.secondary)
                Text(timerInterval: attributes.startedAt...Date.distantFuture, countsDown: false)
                    .font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
                    .multilineTextAlignment(.trailing).frame(maxWidth: 90, alignment: .trailing)
            }
        } bar: {
            WorkoutProgressBar(state: state, resting: resting, tint: tint)
        } strip: {
            Text(LiveActivityText.workoutStrip(setsDone: state.setsDone, totalSets: state.totalSets, title: ""))
                .monospacedDigit()
            if hasButtons {
                Spacer(minLength: 4)
                if resting {
                    Button(intent: AddRestTimeIntent(seconds: 15)) {
                        LAStripButton(title: "+15", tint: tint, filled: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add 15 seconds of rest")
                }
                if let id = state.nextSetId {
                    Button(intent: LogWorkoutSetIntent(setId: id)) {
                        LAStripButton(title: LiveActivityFormat.logButtonTitle(state.setLabel), symbol: "checkmark", tint: tint)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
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
