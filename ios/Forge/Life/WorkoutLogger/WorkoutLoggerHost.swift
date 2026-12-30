import SwiftUI

extension View {
    /// Hosts the workout logger over the whole app: the live screen (full screen) and, when minimized,
    /// a mini-bar above the tab bar that reopens it. Also schedules the rest alert when the app goes to the background.
    func workoutLoggerHost() -> some View { modifier(WorkoutLoggerHost()) }
}

struct WorkoutLoggerHost: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        let session = WorkoutSession.shared
        content
            .overlay(alignment: .bottom) {
                if session.workout != nil && !session.isPresented {
                    WorkoutMiniBar()
                        .padding(.horizontal, DS.Space.m)
                        .padding(.bottom, 56)   // sits just above the tab bar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(DS.Motion.standard, value: session.isPresented)
            .fullScreenCover(isPresented: Binding(get: { session.isPresented }, set: { session.isPresented = $0 })) {
                LiveWorkoutView().environment(model)
            }
            // Finished workouts Hevy didn't take yet: retry on launch and whenever the network comes back.
            .task { session.enableAutoRetry(model: model) }
            .onChange(of: phase) { _, new in
                if new == .background { session.scheduleRestNotification() }
                if new == .active { session.didBecomeActive() }
            }
    }
}

/// Minimized workout: title, elapsed time (or rest countdown). Tap to resume.
struct WorkoutMiniBar: View {
    var body: some View {
        let session = WorkoutSession.shared
        if let w = session.workout {
            Button { session.isPresented = true } label: {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    HStack(spacing: DS.Space.sm) {
                        Image(systemName: "dumbbell.fill")
                            .foregroundStyle(DS.Palette.area(.gym))
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            Text(WorkoutLogMath.defaultTitle(startedAt: w.startedAt, routine: w.routineTitle))
                                .font(DS.Typo.bodyEmphasis).dsLineLimit(1)
                            Text(SiriSpeech.count(WorkoutLogMath.doneSets(w), "set"))
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        }
                        Spacer(minLength: DS.Space.s)
                        if let end = session.restEndsAt {
                            Label(WorkoutLogMath.clock(Int(max(0, end.timeIntervalSince(ctx.date)).rounded(.up))), systemImage: "timer")
                                .font(DS.Typo.smallNumber).foregroundStyle(DS.Palette.area(.gym))
                        } else {
                            Text(WorkoutLogMath.clock(Int(ctx.date.timeIntervalSince(w.startedAt))))
                                .font(DS.Typo.smallNumber)
                        }
                        Image(systemName: "chevron.up").foregroundStyle(DS.Palette.secondary)
                    }
                    .padding(.horizontal, DS.Space.m)
                    .frame(minHeight: 56)
                }
                .foregroundStyle(DS.Palette.primary)
                .dsGlass(in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous), interactive: true)
                .contentShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            }
            .buttonStyle(PressableCardStyle())
            .accessibilityLabel("Workout in progress")
            .accessibilityValue(WorkoutMiniBarText.spoken(title: WorkoutLogMath.defaultTitle(startedAt: w.startedAt, routine: w.routineTitle),
                                                          sets: WorkoutLogMath.doneSets(w), restEndsAt: session.restEndsAt, now: Date()))
            .accessibilityHint("Opens the workout")
        }
    }
}

/// What VoiceOver reads for the mini-bar (the visible clock ticks every second, so it isn't read).
enum WorkoutMiniBarText {
    static func spoken(title: String, sets: Int, restEndsAt: Date?, now: Date) -> String {
        var parts = [title, sets == 1 ? "1 set logged" : "\(sets) sets logged"]
        if let end = restEndsAt {
            let left = Int(max(0, end.timeIntervalSince(now)).rounded(.up))
            if left > 0 { parts.append(left >= 60 ? "rest \(left / 60) min \(left % 60) s left" : "rest \(left) s left") }
        }
        return parts.joined(separator: ", ")
    }
}
