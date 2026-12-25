import SwiftUI

/// "Start job timer" / "Stop job timer" on the job screen (hooked into LBJobSheet with one line).
/// Running, it shows the elapsed time here, on the Lock Screen and in the Dynamic Island.
struct LBJobTimerButton: View {
    let job: LBJob
    @MainActor private var timer: LawnJobTimer { LawnJobTimer.shared }

    var body: some View {
        let running = timer.isRunning(job.id)
        Button {
            Task {
                if running {
                    await timer.stop()
                } else {
                    await timer.start(jobId: job.id, customer: job.customer, service: job.service, price: job.price)
                }
                DS.Haptics.success()
            }
        } label: {
            HStack {
                Text(running ? "Stop job timer" : "Start job timer")
                Spacer()
                if running, let start = timer.startedAt {
                    Text(timerInterval: start...Date.distantFuture, countsDown: false)
                        .monospacedDigit().foregroundStyle(DS.Palette.secondary)
                } else if let last = timer.lastDuration(job.id) {
                    Text("Last \(Duration.seconds(last).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))")
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
            }
        }
        .accessibilityHint(running ? "Stops timing this job" : "Times this job on the Lock Screen")
    }
}
