import XCTest
@testable import Forge

/// Routine auto-update engine: same exercises, only weight / reps / rest change, the shared progression rule,
/// no data → unchanged, rest bounds, snapshot and Undo. Hevy is mocked: these tests never call the real API.
final class RoutineTuneTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func daysAgo(_ n: Double) -> Date { now.addingTimeInterval(-n * 86_400) }

    private func set(_ kg: Double?, _ reps: Int, type: String = "normal") -> HevySet {
        HevySet(index: nil, type: type, weightKg: kg, reps: reps, distanceMeters: nil, durationSeconds: nil, rpe: nil)
    }
    private func workout(_ id: String, _ ago: Double, _ ex: [(String, String, [HevySet])]) -> HevyWorkout {
        HevyWorkout(id: id, title: "Push", description: nil, startTime: daysAgo(ago), endTime: daysAgo(ago).addingTimeInterval(3600),
                    updatedAt: nil, exercises: ex.enumerated().map { i, e in
                        HevyExercise(index: i, title: e.1, notes: nil, exerciseTemplateId: e.0, supersetId: nil, sets: e.2)
                    })
    }

    /// Push: bench (warm-up + 3 × 80 kg × 8, rest 120, superset 1, notes), lateral raise (no history), dips (bodyweight).
    private func routine() -> [String: Any] {
        [
            "id": "r-push-1", "title": "Push", "notes": "Heavy day", "folder_id": 7,
            "exercises": [
                ["index": 0, "title": "Bench Press (Barbell)", "exercise_template_id": "T-BENCH", "superset_id": 1, "notes": "Pause reps",
                 "rest_seconds": 120,
                 "sets": [["index": 0, "type": "warmup", "weight_kg": 40.0, "reps": 10],
                          ["index": 1, "type": "normal", "weight_kg": 80.0, "reps": 8],
                          ["index": 2, "type": "normal", "weight_kg": 80.0, "reps": 8],
                          ["index": 3, "type": "normal", "weight_kg": 80.0, "reps": 8]]] as [String: Any],
                ["index": 1, "title": "Lateral Raise (Dumbbell)", "exercise_template_id": "T-LAT", "superset_id": NSNull(), "notes": NSNull(),
                 "rest_seconds": 60,
                 "sets": [["index": 0, "type": "normal", "weight_kg": 10.0, "rep_range": ["start": 12, "end": 15]]]] as [String: Any],
                ["index": 2, "title": "Triceps Dip", "exercise_template_id": "T-DIP", "superset_id": NSNull(), "notes": NSNull(),
                 "rest_seconds": 90,
                 "sets": [["index": 0, "type": "normal", "weight_kg": NSNull(), "reps": 10],
                          ["index": 1, "type": "dropset", "weight_kg": NSNull(), "reps": 6]]] as [String: Any],
            ],
        ]
    }

    private var history: [HevyWorkout] {
        [workout("w1", 3, [("T-BENCH", "Bench Press (Barbell)", [set(40, 10, type: "warmup"), set(80, 8), set(80, 8), set(80, 8)]),
                           ("T-DIP", "Triceps Dip", [set(nil, 10), set(nil, 11)])])]
    }

    // MARK: Engine

    func testUsesSharedRuleAndOnlyTouchesWorkingSets() throws {
        let d = RoutineTune.diff(routine: routine(), workouts: history, rest: [], lbs: false, now: now, calendar: utc)
        let bench = try XCTUnwrap(d.changes.first { $0.templateId == "T-BENCH" })
        // Same numbers as the shared rule (AutoProgression → ProgressionRule): hit 3×8 → +2.5 kg upper body.
        let rule = AutoProgression.suggest(sessions: Progression.sessions(title: "Bench Press (Barbell)", templateId: "T-BENCH", in: history),
                                           lbs: false, now: now, calendar: utc)
        XCTAssertEqual(rule?.weight, 82.5)
        XCTAssertEqual(bench.toKg, 82.5)
        XCTAssertEqual(bench.toReps, rule?.reps)
        XCTAssertEqual(bench.sets.map(\.index), [1, 2, 3])          // warm-up untouched
        XCTAssertNil(bench.toRest)                                  // no rest evidence → rest unchanged
        XCTAssertEqual(RoutineTune.line(bench, lbs: false), "Bench Press (Barbell) 80 → 82.5 kg × 8")
        // Dips (bodyweight): reps +1 on the working set, drop set untouched.
        let dip = try XCTUnwrap(d.changes.first { $0.templateId == "T-DIP" })
        XCTAssertEqual(dip.sets.map(\.index), [0])
        XCTAssertEqual(dip.sets.first?.newReps, 11)
        XCTAssertEqual(dip.sets.first?.newKg, nil)
    }

    func testNoRecentDataLeavesExerciseUnchanged() throws {
        let d = RoutineTune.diff(routine: routine(), workouts: history, rest: [], lbs: false, now: now, calendar: utc)
        XCTAssertEqual(d.noData, ["Lateral Raise (Dumbbell)"])
        XCTAssertFalse(d.changes.contains { $0.templateId == "T-LAT" })
        // Old history only (over 8 weeks) → nothing changes at all.
        let old = [workout("w0", 90, [("T-BENCH", "Bench Press (Barbell)", [set(80, 8)])])]
        let none = RoutineTune.diff(routine: routine(), workouts: old, rest: [], lbs: false, now: now, calendar: utc)
        XCTAssertTrue(none.isEmpty)
        XCTAssertTrue(RoutineTune.diff(routine: routine(), workouts: [], rest: [], lbs: false, now: now).isEmpty)
    }

    func testUpdateBodyKeepsExercisesOrderSupersetsNotesAndSets() throws {
        let r = routine()
        let d = RoutineTune.diff(routine: r, workouts: history, rest: [], lbs: false, now: now, calendar: utc)
        let body = try RoutineTune.updateBody(routine: r, diff: d)
        let before = try HevyWriter.routineUpdateBody(existing: r)
        XCTAssertTrue(RoutineTune.sameStructure(before, body))
        let out = try XCTUnwrap((body["routine"] as? [String: Any])?["exercises"] as? [[String: Any]])
        XCTAssertEqual(out.map { $0["exercise_template_id"] as? String }, ["T-BENCH", "T-LAT", "T-DIP"])
        XCTAssertEqual(out[0]["superset_id"] as? Int, 1)
        XCTAssertEqual(out[0]["notes"] as? String, "Pause reps")
        XCTAssertEqual((body["routine"] as? [String: Any])?["notes"] as? String, "Heavy day")
        let bench = try XCTUnwrap(out[0]["sets"] as? [[String: Any]])
        XCTAssertEqual(bench.count, 4)
        XCTAssertEqual(bench.map { $0["type"] as? String }, ["warmup", "normal", "normal", "normal"])
        XCTAssertEqual(bench.map { RoutineTune.num($0["weight_kg"]) }, [40, 82.5, 82.5, 82.5])
        // The lateral raise (no data) is byte-for-byte what Hevy had, rep range included.
        let lat = try XCTUnwrap(out[1]["sets"] as? [[String: Any]])
        XCTAssertEqual(RoutineTune.num(lat[0]["weight_kg"]), 10)
        XCTAssertEqual((lat[0]["rep_range"] as? [String: Any])?["end"] as? Int, 15)
        XCTAssertEqual(out[1]["rest_seconds"] as? Int, 60)
    }

    func testExcludedExerciseStaysAsItWas() throws {
        let r = routine()
        let d = RoutineTune.diff(routine: r, workouts: history, rest: [], lbs: false, now: now, calendar: utc)
        let bench = try XCTUnwrap(d.changes.first { $0.templateId == "T-BENCH" })
        let body = try RoutineTune.updateBody(routine: r, diff: d, excluding: [bench.id])
        let out = try XCTUnwrap((body["routine"] as? [String: Any])?["exercises"] as? [[String: Any]])
        XCTAssertEqual((out[0]["sets"] as? [[String: Any]])?.map { RoutineTune.num($0["weight_kg"]) }, [40, 80, 80, 80])
        XCTAssertEqual((out[2]["sets"] as? [[String: Any]])?.first.flatMap { RoutineTune.int($0["reps"]) }, 11)
    }

    func testRoutineThatChangedInHevyIsRefused() throws {
        let d = RoutineTune.diff(routine: routine(), workouts: history, rest: [], lbs: false, now: now, calendar: utc)
        var moved = routine()
        var list = moved["exercises"] as! [[String: Any]]
        list.swapAt(0, 1)
        moved["exercises"] = list
        XCTAssertThrowsError(try RoutineTune.updateBody(routine: moved, diff: d)) { XCTAssertEqual($0 as? RoutineTune.TuneError, .changedInHevy) }
    }

    func testSameStructureCatchesAnythingButWeightRepsRest() throws {
        let a = try HevyWriter.routineUpdateBody(existing: routine())
        var r = routine()
        var list = r["exercises"] as! [[String: Any]]
        list[0]["notes"] = "Other"
        r["exercises"] = list
        XCTAssertFalse(RoutineTune.sameStructure(a, try HevyWriter.routineUpdateBody(existing: r)))
        var r2 = routine()
        var l2 = r2["exercises"] as! [[String: Any]]
        l2[0]["rest_seconds"] = 150
        var s = l2[0]["sets"] as! [[String: Any]]
        s[1]["weight_kg"] = 85.0
        s[1]["reps"] = 6
        l2[0]["sets"] = s
        r2["exercises"] = l2
        XCTAssertTrue(RoutineTune.sameStructure(a, try HevyWriter.routineUpdateBody(existing: r2)))
    }

    func testPoundsUseFiveAndTenPoundSteps() throws {
        let lb = 1 / 2.20462
        let w = [workout("w1", 2, [("T-SQ", "Squat (Barbell)", [set(225 * lb, 5), set(225 * lb, 5)])])]
        let r: [String: Any] = ["id": "r-legs-1", "title": "Legs", "exercises": [
            ["title": "Squat (Barbell)", "exercise_template_id": "T-SQ", "rest_seconds": 150,
             "sets": [["type": "normal", "weight_kg": 225 * lb, "reps": 5], ["type": "normal", "weight_kg": 225 * lb, "reps": 5]]] as [String: Any]]]
        let c = try XCTUnwrap(RoutineTune.diff(routine: r, workouts: w, rest: [], lbs: true, now: now, calendar: utc).changes.first)
        XCTAssertEqual(RoutineTune.line(c, lbs: true), "Squat (Barbell) 225 → 235 lb × 5")
    }

    // MARK: Rest

    func testRestMovesOnlyOnEvidenceWithinBounds() {
        func samples(_ secs: [Int], days: [Double]) -> [RoutineTune.RestSample] {
            zip(secs, days).map { RoutineTune.RestSample(templateId: "T", date: daysAgo($1), seconds: $0) }
        }
        // No evidence, or too little → unchanged.
        XCTAssertNil(RoutineTune.restTarget(current: 120, samples: [], lift: .compound, now: now, calendar: utc))
        XCTAssertNil(RoutineTune.restTarget(current: 120, samples: samples([170, 170, 170], days: [1, 1, 1]), lift: .compound, now: now, calendar: utc))
        // Resting ~170 s on a compound: 120 → 150 (30 s max per update), then 150 → 180, never past 180.
        let long = samples([170, 175, 165, 300], days: [1, 1, 4, 4])
        XCTAssertEqual(RoutineTune.restTarget(current: 120, samples: long, lift: .compound, now: now, calendar: utc), 150)
        XCTAssertEqual(RoutineTune.restTarget(current: 150, samples: samples([240, 250, 260], days: [1, 2, 2]), lift: .compound, now: now, calendar: utc), 180)
        XCTAssertNil(RoutineTune.restTarget(current: 180, samples: samples([240, 250, 260], days: [1, 2, 2]), lift: .compound, now: now, calendar: utc))
        // Accessories stay 60–90 s.
        XCTAssertEqual(RoutineTune.restTarget(current: 60, samples: samples([150, 150, 150], days: [1, 2, 3]), lift: .accessory, now: now, calendar: utc), 90)
        XCTAssertEqual(RoutineTune.restTarget(current: 90, samples: samples([30, 30, 30], days: [1, 2, 3]), lift: .accessory, now: now, calendar: utc), 60)
        // A rest you set outside the bounds isn't pushed further out, and small differences don't count.
        XCTAssertNil(RoutineTune.restTarget(current: 240, samples: samples([300, 300, 300], days: [1, 2, 3]), lift: .compound, now: now, calendar: utc))
        XCTAssertNil(RoutineTune.restTarget(current: 120, samples: samples([122, 125, 127], days: [1, 2, 3]), lift: .compound, now: now, calendar: utc))
        // Off (0) stays off; old evidence doesn't count.
        XCTAssertNil(RoutineTune.restTarget(current: 0, samples: long, lift: .compound, now: now, calendar: utc))
        XCTAssertNil(RoutineTune.restTarget(current: 120, samples: samples([170, 170, 170], days: [80, 81, 82]), lift: .compound, now: now, calendar: utc))
    }

    func testRestEvidenceChangesRestInDiff() throws {
        let rest = [170, 175, 165].enumerated().map { RoutineTune.RestSample(templateId: "T-BENCH", date: daysAgo(Double(1 + $0.offset)), seconds: $0.element) }
        let d = RoutineTune.diff(routine: routine(), workouts: history, rest: rest, lbs: false, now: now, calendar: utc)
        let bench = try XCTUnwrap(d.changes.first { $0.templateId == "T-BENCH" })
        XCTAssertEqual(bench.toRest, 150)
        XCTAssertEqual(RoutineTune.line(bench, lbs: false), "Bench Press (Barbell) 80 → 82.5 kg × 8, rest 120 → 150 s")
        let body = try RoutineTune.updateBody(routine: routine(), diff: d)
        let out = try XCTUnwrap((body["routine"] as? [String: Any])?["exercises"] as? [[String: Any]])
        XCTAssertEqual(out.map { $0["rest_seconds"] as? Int }, [150, 60, 90])
    }

    func testRestSamplesFromCheckOffs() {
        let t0 = now
        func s(_ ex: Int, _ sec: Double, reps: Int = 8, timed: Bool = false) -> RoutineTune.DoneSet {
            .init(exercise: ex, templateId: "T\(ex)", doneAt: t0.addingTimeInterval(sec), reps: reps, timed: timed)
        }
        // 0 → 150 s: 150 − 24 s of work = 126 s rest. A set of another exercise in between breaks the pair.
        let out = RoutineTune.restSamples([s(0, 0), s(0, 150), s(1, 200), s(0, 300), s(0, 2000), s(2, 3000, timed: true), s(2, 3100, timed: true)])
        XCTAssertEqual(out.map(\.seconds), [126])
        XCTAssertEqual(out.first?.templateId, "T0")
    }

    func testCompoundOrAccessory() {
        XCTAssertEqual(RoutineTune.lift(title: "Bench Press (Barbell)"), .compound)
        XCTAssertEqual(RoutineTune.lift(title: "Romanian Deadlift (Dumbbell)"), .compound)
        XCTAssertEqual(RoutineTune.lift(title: "Lateral Raise (Dumbbell)"), .accessory)
        XCTAssertEqual(RoutineTune.lift(title: "Bicep Curl (Cable)"), .accessory)
    }

    // MARK: Gates

    func testDailyGate() {
        let fresh = now.addingTimeInterval(-60)
        XCTAssertTrue(RoutineTune.isDue(enabled: true, selectedCount: 1, lastRun: daysAgo(1), syncOK: true, lastSync: fresh, demo: false, now: now, calendar: utc))
        XCTAssertFalse(RoutineTune.isDue(enabled: false, selectedCount: 1, lastRun: nil, syncOK: true, lastSync: fresh, demo: false, now: now))
        XCTAssertFalse(RoutineTune.isDue(enabled: true, selectedCount: 0, lastRun: nil, syncOK: true, lastSync: fresh, demo: false, now: now))
        XCTAssertFalse(RoutineTune.isDue(enabled: true, selectedCount: 1, lastRun: nil, syncOK: false, lastSync: fresh, demo: false, now: now))
        XCTAssertFalse(RoutineTune.isDue(enabled: true, selectedCount: 1, lastRun: nil, syncOK: true, lastSync: daysAgo(1), demo: false, now: now))
        XCTAssertFalse(RoutineTune.isDue(enabled: true, selectedCount: 1, lastRun: nil, syncOK: true, lastSync: fresh, demo: true, now: now))
        XCTAssertFalse(RoutineTune.isDue(enabled: true, selectedCount: 1, lastRun: now.addingTimeInterval(-600), syncOK: true, lastSync: fresh, demo: false, now: now, calendar: utc))
    }

    func testAutoRunNeedsANewWorkout() {
        XCTAssertTrue(RoutineTune.hasNewWorkout(routine: routine(), workouts: history, since: nil))
        XCTAssertTrue(RoutineTune.hasNewWorkout(routine: routine(), workouts: history, since: daysAgo(5)))
        XCTAssertFalse(RoutineTune.hasNewWorkout(routine: routine(), workouts: history, since: daysAgo(1)))
        XCTAssertEqual(RoutineTune.newestWorkout(routine: routine(), workouts: history), daysAgo(3))
    }

    func testResolveRoutineByIdTitleOrOnlyMatch() {
        let list: [[String: Any]] = [["id": "a-1", "title": "Push A"], ["id": "b-1", "title": "Pull"], ["id": "c-1", "title": "Pull Heavy"]]
        XCTAssertEqual(RoutineTuneRunner.resolve("a-1", in: list)?["id"] as? String, "a-1")
        XCTAssertEqual(RoutineTuneRunner.resolve("push", in: list)?["id"] as? String, "a-1")
        XCTAssertEqual(RoutineTuneRunner.resolve("pull", in: list)?["id"] as? String, "b-1")
        XCTAssertNil(RoutineTuneRunner.resolve("legs", in: list))
        XCTAssertNil(RoutineTuneRunner.resolve("p", in: list))
    }

    // MARK: Runner with a mock Hevy

    final class MockHevy: RoutineHevyAPI {
        var stored: [String: [String: Any]] = [:]
        var puts: [(String, [String: Any])] = []
        var failPut = false
        func routines() async throws -> [[String: Any]] { Array(stored.values) }
        func routine(id: String) async throws -> [String: Any] {
            guard let r = stored[id] else { throw HevyWriter.WriteError.notFound("the routine") }
            return r
        }
        func updateRoutine(id: String, body: [String: Any]) async throws {
            if failPut { throw HevyWriter.WriteError.http(500, "") }
            puts.append((id, body))
            // Hevy keeps what was sent (plus id/title).
            var r = (body["routine"] as? [String: Any]) ?? [:]
            r["id"] = id
            stored[id] = r
        }
    }

    func testRunnerAppliesThenUndoRestoresTheSnapshot() async throws {
        let mock = MockHevy()
        mock.stored["r-push-1"] = routine()
        let runner = RoutineTuneRunner(api: mock)
        var saved: Data?
        let applied = try await runner.apply(routineId: "r-push-1", workouts: history, rest: [], lbs: false, now: now,
                                             beforeWrite: { saved = $0 })
        let a = try XCTUnwrap(applied)
        XCTAssertEqual(a.applied.count, 2)
        XCTAssertEqual(mock.puts.count, 1)
        XCTAssertEqual(saved, a.snapshot)
        XCTAssertTrue(RoutineTune.sameStructure(try HevyWriter.routineUpdateBody(existing: routine()), mock.puts[0].1))

        // Running again with the same history: already up to date, nothing sent.
        let again = try await runner.apply(routineId: "r-push-1", workouts: history, rest: [], lbs: false, now: now)
        XCTAssertNil(again)
        XCTAssertEqual(mock.puts.count, 1)

        try await runner.undo(routineId: "r-push-1", snapshot: a.snapshot)
        XCTAssertEqual(mock.puts.count, 2)
        let restored = try XCTUnwrap((mock.puts[1].1["routine"] as? [String: Any])?["exercises"] as? [[String: Any]])
        XCTAssertEqual((restored[0]["sets"] as? [[String: Any]])?.map { RoutineTune.num($0["weight_kg"]) }, [40, 80, 80, 80])
        XCTAssertEqual(restored.count, 3)
    }

    func testRunnerSendsNothingWhenGateSaysNoOrNoData() async throws {
        let mock = MockHevy()
        mock.stored["r-push-1"] = routine()
        let runner = RoutineTuneRunner(api: mock)
        let gated = try await runner.apply(routineId: "r-push-1", workouts: history, rest: [], lbs: false, now: now, gate: { _ in false })
        XCTAssertNil(gated)
        let empty = try await runner.apply(routineId: "r-push-1", workouts: [], rest: [], lbs: false, now: now)
        XCTAssertNil(empty)
        XCTAssertTrue(mock.puts.isEmpty)
    }

    func testPreviewedRunSendsOnlyWhatWasPreviewed() async throws {
        let mock = MockHevy()
        mock.stored["r-push-1"] = routine()
        let d = RoutineTune.diff(routine: routine(), workouts: history, rest: [], lbs: false, now: now, calendar: utc)
        let dip = try XCTUnwrap(d.changes.first { $0.templateId == "T-DIP" })
        let p = try await RoutineTuneRunner(api: mock).apply(routineId: "r-push-1", workouts: history, rest: [], lbs: false,
                                                             only: [dip.id], now: now)
        XCTAssertEqual(p?.applied.map(\.templateId), ["T-DIP"])
        let out = try XCTUnwrap((mock.puts.first?.1["routine"] as? [String: Any])?["exercises"] as? [[String: Any]])
        XCTAssertEqual((out[0]["sets"] as? [[String: Any]])?.map { RoutineTune.num($0["weight_kg"]) }, [40, 80, 80, 80])
        XCTAssertEqual((out[2]["sets"] as? [[String: Any]])?.first.flatMap { RoutineTune.int($0["reps"]) }, 11)
    }

    func testFailedPutStillLeavesSnapshot() async {
        let mock = MockHevy()
        mock.stored["r-push-1"] = routine()
        mock.failPut = true
        var saved: Data?
        do {
            _ = try await RoutineTuneRunner(api: mock).apply(routineId: "r-push-1", workouts: history, rest: [], lbs: false, now: now,
                                                             beforeWrite: { saved = $0 })
            XCTFail("should throw")
        } catch {}
        XCTAssertNotNil(saved)
        XCTAssertNoThrow(try RoutineTune.restoreBody(snapshot: saved ?? Data()))
        XCTAssertThrowsError(try RoutineTune.restoreBody(snapshot: Data("x".utf8)))
    }
}
