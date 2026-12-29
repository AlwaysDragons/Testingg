import SwiftUI

/// Your Hevy exercise library: search, filter by muscle group, recent exercises first.
/// Multi-select adds every picked exercise in tap order; single-select (Replace) picks one and closes.
struct ExerciseLibraryView: View {
    let title: String
    let multiSelect: Bool
    let onPick: ([HevyExerciseTemplate]) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var muscle: String?
    @State private var selected: [String] = []

    var body: some View {
        // Sorting the library and walking the history once per change of either, not on every keystroke.
        let cache = ExerciseLibraryCache.shared
        let _ = cache.refresh(templates: model.templates, workouts: model.workouts)
        let all = cache.sorted
        let filtered = Self.filter(all, search: search, muscle: muscle)
        let recent = (search.isEmpty && muscle == nil) ? cache.recentIds.compactMap { model.templates[$0] } : []
        let muscles = cache.muscles
        NavigationStack {
            List {
                if !muscles.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: DS.Space.s) {
                                chip("All", isOn: muscle == nil) { muscle = nil }
                                ForEach(muscles, id: \.self) { m in
                                    chip(Self.muscleName(m), isOn: muscle == m) { muscle = (muscle == m) ? nil : m }
                                }
                            }
                            .padding(.horizontal, DS.Space.m)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                }
                if all.isEmpty {
                    Section {
                        EmptyState(symbol: "dumbbell", title: "No exercise library yet",
                                   message: model.hasHevy ? "Sync Hevy to load your exercises." : "Add your Hevy API key in Settings to load your exercises.")
                    }
                    .listRowBackground(DS.Palette.surface)
                }
                if !recent.isEmpty {
                    Section { ForEach(recent, id: \.id) { row($0) } } header: { SectionHeader(title: "Recent") }
                        .listRowBackground(DS.Palette.surface)
                }
                if !filtered.isEmpty {
                    Section { ForEach(filtered, id: \.id) { row($0) } } header: { SectionHeader(title: recent.isEmpty ? "Exercises" : "All exercises") }
                        .listRowBackground(DS.Palette.surface)
                } else if !all.isEmpty {
                    Section { Text("No exercise matches.").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
                        .listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercise")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if multiSelect {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(selected.isEmpty ? "Add" : "Add (\(selected.count))") {
                            onPick(selected.compactMap { model.templates[$0] })
                            dismiss()
                        }
                        .fontWeight(.semibold)
                        .disabled(selected.isEmpty)
                    }
                }
            }
        }
    }

    private func row(_ t: HevyExerciseTemplate) -> some View {
        let isOn = selected.contains(t.id)
        return Button {
            if multiSelect {
                if isOn { selected.removeAll { $0 == t.id } } else { selected.append(t.id) }
                DS.Haptics.selection()
            } else {
                onPick([t])
                dismiss()
            }
        } label: {
            ListRow(title: t.title, subtitle: t.primaryMuscleGroup.map(Self.muscleName)) {
                if multiSelect {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isOn ? DS.Palette.area(.gym) : DS.Palette.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func chip(_ text: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            DSChip(text, color: isOn ? DS.Palette.area(.gym) : DS.Palette.secondary, style: isOn ? .solid : .tinted)
                .frame(minHeight: DS.Layout.minTouch)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    static func muscleName(_ raw: String) -> String {
        MuscleGroup(rawValue: raw)?.display ?? raw.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// Every word of the search must appear in the title; muscle matches primary or secondary groups.
    static func filter(_ list: [HevyExerciseTemplate], search: String, muscle: String?) -> [HevyExerciseTemplate] {
        let words = HevyWriter.normalizedTitle(search).split(separator: " ")
        return list.filter { t in
            if let m = muscle, t.primaryMuscleGroup != m, !(t.secondaryMuscleGroups ?? []).contains(m) { return false }
            guard !words.isEmpty else { return true }
            let title = HevyWriter.normalizedTitle(t.title)
            return words.allSatisfy { title.contains($0) }
        }
    }
}

/// The library sorted by title, its muscle groups and your recent exercises, rebuilt only when the
/// library or the workout count changes (the sheet's body runs on every keystroke and tap).
@MainActor
final class ExerciseLibraryCache {
    static let shared = ExerciseLibraryCache()

    private(set) var sorted: [HevyExerciseTemplate] = []
    private(set) var muscles: [String] = []
    private(set) var recentIds: [String] = []
    private var templateKey: Set<String>?
    private var workoutKey: (count: Int, newest: Date?)?

    func refresh(templates: [String: HevyExerciseTemplate], workouts: [HevyWorkout]) {
        let tKey = Set(templates.keys)
        if tKey != templateKey {
            templateKey = tKey
            sorted = templates.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            muscles = Array(Set(sorted.compactMap(\.primaryMuscleGroup))).sorted()
        }
        let newest = workouts.map(\.startTime).max()
        if workoutKey?.count != workouts.count || workoutKey?.newest != newest {
            workoutKey = (workouts.count, newest)
            recentIds = WorkoutLogMath.recentTemplateIds(workouts)
        }
    }
}
