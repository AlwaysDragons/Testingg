import SwiftUI

/// Top of Gym → Today, only when something is off: the last Hevy sync failed (with Try again), or the
/// last good sync is more than 2 days old. Nothing shows when the sync is fine.
struct GymSyncStatusSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.hasHevy, !model.demoMode, !model.isSyncing {
            if let error = model.errorMessage, error.hasPrefix("Hevy") {
                Section {
                    DSErrorState(title: "Workouts didn't sync", message: error, compact: true) {
                        await model.refreshAll()
                    }
                }
                .listRowBackground(DS.Palette.surface)
            } else if let note = HevySyncPolicy.staleNote(lastSync: model.lastHevySync) {
                Section {
                    HStack(spacing: DS.Space.s) {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(DS.Palette.secondary)
                            .accessibilityHidden(true)
                        Text(note + ". Pull to refresh.").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
    }
}
