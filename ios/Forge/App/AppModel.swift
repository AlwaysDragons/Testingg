import Foundation
import Observation
import UIKit

@Observable
@MainActor
final class AppModel {
    // Data
    var workouts: [HevyWorkout] = []
    var templates: [String: HevyExerciseTemplate] = [:]
    var health = HealthData()
    private(set) var analysis = Analysis.empty
    private(set) var readiness: Readiness?
    private(set) var plan: [DayPlan] = []

    // Sync state
    var isSyncing = false
    var syncStatus = ""
    var lastHevySync: Date?
    var errorMessage: String?

    // Coach
    var chat: [ClaudeClient.Message] = []
    var isThinking = false
    var dailyBrief: String?
    var dailyBriefDate: Date?

    // Settings (UserDefaults-backed)
    var useLbs: Bool { didSet { defaults.set(useLbs, forKey: "useLbs"); recompute() } }
    var autoSchedule: Bool { didSet { defaults.set(autoSchedule, forKey: "autoSchedule"); recompute() } }
    var manualDays: Set<Int> { didSet { defaults.set(Array(manualDays), forKey: "manualDays"); recompute() } }
    var amenities: Set<Modality> { didSet { defaults.set(amenities.map(\.rawValue), forKey: "amenities"); recompute() } }
    var aiModel: String { didSet { defaults.set(aiModel, forKey: "aiModel") } }
    var goals: String { didSet { defaults.set(goals, forKey: "goals") } }
    var demoMode: Bool { didSet { defaults.set(demoMode, forKey: "demoMode") } }

    // Keys (Keychain-backed)
    var hevyKey: String { didSet { Keychain.set(hevyKey, for: "hevy") } }
    var claudeKey: String { didSet { Keychain.set(claudeKey, for: "claude") } }

    private let defaults = UserDefaults.standard
    private let healthKit = HealthKitManager()

    init() {
        let d = UserDefaults.standard
        useLbs = d.object(forKey: "useLbs") as? Bool ?? true
        autoSchedule = d.object(forKey: "autoSchedule") as? Bool ?? true
        manualDays = Set(d.array(forKey: "manualDays") as? [Int] ?? [2, 3, 5, 6])
        amenities = Set((d.array(forKey: "amenities") as? [String] ?? Modality.allCases.map(\.rawValue)).compactMap(Modality.init))
        aiModel = d.string(forKey: "aiModel") ?? ClaudeClient.models[0].id
        goals = d.string(forKey: "goals") ?? ""
        demoMode = d.object(forKey: "demoMode") as? Bool ?? false
        hevyKey = Keychain.get("hevy")
        claudeKey = Keychain.get("claude")
        loadCache()
        if cacheLocked {
            // Launched in the background while the iPhone is locked (a reminder's Done button, the briefing
            // refresh): the cache is protected until unlock. Read it then; never show demo data over it.
            watchForUnlock()
        } else if workouts.isEmpty && health.isEmpty && hevyKey.isEmpty {
            loadDemo()
        }
        recompute()
        RoutineAutoUpdate.shared.model = self
    }

    var resolver: MuscleResolver { MuscleResolver(templates: templates) }
    var trainingDays: Set<Int> { autoSchedule ? Analyzer.inferredTrainingDays(countedWorkouts) : manualDays }
    var hasHevy: Bool { !hevyKey.isEmpty }
    var hasClaude: Bool { !claudeKey.isEmpty }

    func recompute() {
        analysis = Analyzer.analyze(countedWorkouts, resolver: resolver)
        readiness = Readiness.compute(health: health, analysis: analysis)
        plan = RecoveryPlanner.plan(trainingDays: trainingDays, workouts: countedWorkouts, resolver: resolver, amenities: amenities,
                                    readiness: readiness, lastSleepHours: health.sleepHours.latest?.value)
    }

    // MARK: - Sync

    func refreshAll(full: Bool = false) async {
        guard !isSyncing else { return }
        isSyncing = true
        errorMessage = nil
        defer { isSyncing = false; syncStatus = "" }

        var hevyOK = false
        if hasHevy {
            if demoMode { workouts = []; templates = [:]; demoMode = false }
            let before = lastHevySync
            await syncHevy(full: full)
            hevyOK = lastHevySync != nil && lastHevySync != before
        }
        await syncHealth()
        recompute()
        saveCache()
        // Routine auto-update (Gym, off by default): once a day, only right after a good Hevy sync.
        if hevyOK { Task { await RoutineAutoUpdate.shared.runDailyIfDue(model: self, syncOK: true) } }
    }

    private func syncHevy(full: Bool) async {
        let client = HevyClient(apiKey: hevyKey)
        do {
            if templates.isEmpty || full {
                syncStatus = "Loading exercise library…"
                let t = try await client.allTemplates()
                templates = Dictionary(t.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            }
            syncStatus = "Syncing workouts…"
            workouts = try await client.syncWorkouts(existing: workouts, full: full) { page, total in
                Task { @MainActor in self.syncStatus = "Syncing workouts \(page)/\(total)…" }
            }
            lastHevySync = Date()
        } catch {
            errorMessage = HevySyncPolicy.message(error, cachedWorkouts: workouts.count)   // plain sentence, still starts with "Hevy"
        }
    }

    private func syncHealth() async {
        guard healthKit.isAvailable else { return }
        do {
            syncStatus = "Reading Apple Health…"
            try await healthKit.requestAuthorization()
            let h = await healthKit.fetchAll()
            if !h.isEmpty || !demoMode { health = h }
        } catch {
            errorMessage = "Health: " + error.localizedDescription
        }
    }

    func loadDemo() {
        demoMode = true
        workouts = DemoData.workouts()
        health = DemoData.health()
        templates = [:]
        recompute()
    }

    func clearData() {
        workouts = []; templates = [:]; health = HealthData(); chat = []; dailyBrief = nil
        lastHevySync = nil; demoMode = false
        try? FileManager.default.removeItem(at: cacheURL)
        recompute()
    }

    // MARK: - AI

    private func systemPrompt() -> String {
        CoachContext.systemPrompt(workouts: countedWorkouts, health: health, analysis: analysis, readiness: readiness,
                                  plan: plan, resolver: resolver, lbs: useLbs, goals: goals)
    }

    func ask(_ text: String) async {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !isThinking else { return }
        chat.append(.init(role: "user", content: q))
        isThinking = true
        defer { isThinking = false }
        do {
            var history = Array(chat.filter { !$0.content.hasPrefix("⚠️") }.suffix(20))
            while history.first?.role == "assistant" { history.removeFirst() }
            let reply = try await ClaudeClient(apiKey: claudeKey, model: aiModel)
                .send(system: systemPrompt(), messages: history)
            chat.append(.init(role: "assistant", content: reply))
        } catch {
            chat.append(.init(role: "assistant", content: "⚠️ " + error.localizedDescription))
        }
    }

    func generateDailyBrief() async {
        guard !isThinking else { return }
        isThinking = true
        defer { isThinking = false }
        do {
            dailyBrief = try await ClaudeClient(apiKey: claudeKey, model: aiModel).send(
                system: systemPrompt(),
                messages: [.init(role: "user", content: "Give me today's brief in under 120 words: readiness verdict, the exact workout focus or rest, one key lift target, and my OneLife recovery protocol for today.")],
                maxTokens: 600)
            dailyBriefDate = Date()
        } catch {
            dailyBrief = "⚠️ " + error.localizedDescription
        }
    }

    // MARK: - Cache

    private struct Cache: Codable {
        var workouts: [HevyWorkout]
        var templates: [HevyExerciseTemplate]
        var health: HealthData
        var lastHevySync: Date?
    }

    private var cacheURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("forge-cache.json")
    }

    /// The cache file is there but couldn't be read yet (protected until the first unlock after launch).
    /// While true, `saveCache` writes nothing, so a partial copy never replaces the real one.
    @ObservationIgnored private(set) var cacheLocked = false
    @ObservationIgnored private var unlockObserver: NSObjectProtocol?

    private func loadCache() {
        let url = cacheURL
        guard let data = try? Data(contentsOf: url) else {
            // There but unreadable: almost always the lock (the file is protected until unlock).
            // `UIApplication.shared` isn't touched here: this runs while the app is still being created.
            cacheLocked = FileManager.default.fileExists(atPath: url.path)
            return
        }
        guard let c = try? JSONCoding.cacheDecoder.decode(Cache.self, from: data) else { return }
        workouts = c.workouts
        templates = Dictionary(c.templates.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        health = c.health
        lastHevySync = c.lastHevySync
    }

    private func watchForUnlock() {
        unlockObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.cacheUnlocked() }
        }
        // Already unlocked (the file was unreadable for another reason): settle it once launch is done.
        Task { @MainActor [weak self] in
            if UIApplication.shared.isProtectedDataAvailable { self?.cacheUnlocked() }
        }
    }

    /// After a locked launch, once the iPhone is unlocked: fill in whatever a sync hasn't already brought in.
    private func cacheUnlocked() {
        guard cacheLocked else { return }
        let read = (try? Data(contentsOf: cacheURL)).flatMap { try? JSONCoding.cacheDecoder.decode(Cache.self, from: $0) }
        // Still locked (the notification came early): wait for the next one.
        if read == nil, !UIApplication.shared.isProtectedDataAvailable { return }
        cacheLocked = false
        if let o = unlockObserver { NotificationCenter.default.removeObserver(o) }
        unlockObserver = nil
        if let c = read {
            if workouts.isEmpty {
                workouts = c.workouts
                if templates.isEmpty { templates = Dictionary(c.templates.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
                lastHevySync = lastHevySync ?? c.lastHevySync
            }
            if health.isEmpty { health = c.health }
        } else if workouts.isEmpty && health.isEmpty && hevyKey.isEmpty {
            loadDemo()
        }
        recompute()
    }

    /// The last cache write; each write waits for the one before, so an older copy never lands last.
    @ObservationIgnored private var cacheWrite: Task<Void, Never>?

    /// Encodes and writes off the main thread (a long workout history made every refresh stutter).
    /// Same file, same contents as before.
    func saveCache() {
        guard !demoMode, !cacheLocked else { return }
        let c = Cache(workouts: workouts, templates: Array(templates.values), health: health, lastHevySync: lastHevySync)
        let url = cacheURL
        let previous = cacheWrite
        cacheWrite = Task.detached(priority: .utility) {
            await previous?.value
            if let data = try? JSONCoding.cacheEncoder.encode(c) {
                try? data.write(to: url, options: [.atomic, .completeFileProtection])
            }
        }
    }
}
