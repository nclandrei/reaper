import XCTest
@testable import Reaper

final class BurnTrackerTests: XCTestCase {

    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let app: pid_t = 100
    private let daemon: pid_t = 200

    /// Samples every two seconds from `from` through `to` seconds after `start`.
    private func run(
        _ tracker: inout BurnTracker, from: TimeInterval, to: TimeInterval, usage: [pid_t: Double], frontmost: pid_t?
    ) {
        for second in stride(from: from, through: to, by: 2) {
            tracker.record(usage, frontmost: frontmost, at: start.addingTimeInterval(second))
        }
    }

    // MARK: - Attention

    func testAppInFrontNeverBurnsHoweverHardItWorks() {
        var tracker = BurnTracker()
        run(&tracker, from: 0, to: 600, usage: [app: 400], frontmost: app)
        XCTAssertEqual(tracker.burns[app]?.cores ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(tracker.burns[app]?.severity, .calm)
        XCTAssertNil(tracker.burns[app]?.since)
    }

    func testBackgroundProcessAtTwoCoresBecomesCulprit() {
        var tracker = BurnTracker()
        run(&tracker, from: 0, to: 180, usage: [daemon: 200], frontmost: app)
        // 2 cores × (1 − e^(−180/120)) = 1.554
        XCTAssertEqual(tracker.burns[daemon]?.cores ?? 0, 1.554, accuracy: 0.01)
        XCTAssertEqual(tracker.burns[daemon]?.severity, .culprit)
    }

    func testProcessPinningExactlyOneCoreCatchesFireAndTurnsFullyRed() {
        var tracker = BurnTracker()
        // 1 core × (1 − e^(−t/120)) is 0.487 at 80 s, 0.600 at 110 s and 0.865 at 240 s.
        run(&tracker, from: 0, to: 80, usage: [daemon: 100], frontmost: app)
        XCTAssertEqual(tracker.burns[daemon]?.severity, .suspect)
        run(&tracker, from: 82, to: 110, usage: [daemon: 100], frontmost: app)
        XCTAssertEqual(tracker.burns[daemon]?.severity, .culprit)
        run(&tracker, from: 112, to: 240, usage: [daemon: 100], frontmost: app)
        XCTAssertEqual(Burn.level(cores: tracker.burns[daemon]?.cores ?? 0), 2, accuracy: 0.001)
    }

    func testBurningIsTimedFromTheSampleThatMadeItSuspect() {
        var tracker = BurnTracker()
        run(&tracker, from: 0, to: 180, usage: [daemon: 200], frontmost: app)
        // 2 × (1 − e^(−t/120)) passes 0.3 between the samples at 18 s (0.279) and 20 s (0.307).
        XCTAssertEqual(tracker.burns[daemon]?.since, start.addingTimeInterval(20))
    }

    func testAppKeepsAMinuteOfGraceAfterLeavingTheFront() {
        var tracker = BurnTracker()
        run(&tracker, from: 0, to: 0, usage: [app: 200], frontmost: app)
        run(&tracker, from: 2, to: 50, usage: [app: 200], frontmost: daemon)
        XCTAssertEqual(tracker.burns[app]?.cores ?? -1, 0, accuracy: 0.001)

        run(&tracker, from: 52, to: 240, usage: [app: 200], frontmost: daemon)
        XCTAssertEqual(tracker.burns[app]?.severity, .culprit)
    }

    func testUsingTheAppForgivesItWithinSeconds() {
        var tracker = BurnTracker()
        run(&tracker, from: 0, to: 180, usage: [daemon: 200], frontmost: app)
        // 1.554 × e^(−20/6) = 0.055
        run(&tracker, from: 182, to: 200, usage: [daemon: 200], frontmost: daemon)
        XCTAssertEqual(tracker.burns[daemon]?.cores ?? 1, 0.055, accuracy: 0.01)
        XCTAssertEqual(tracker.burns[daemon]?.severity, .calm)
        XCTAssertNil(tracker.burns[daemon]?.since)
    }

    func testReaperInFrontLeavesTheLastAppAttended() {
        var tracker = BurnTracker()
        run(&tracker, from: 0, to: 0, usage: [app: 300], frontmost: app)
        run(&tracker, from: 2, to: 300, usage: [app: 300], frontmost: nil)
        XCTAssertEqual(tracker.burns[app]?.cores ?? -1, 0, accuracy: 0.001)
    }

    // MARK: - Wavering

    func testBurningDoesNotFlickerWhileCPUWavers() {
        var tracker = BurnTracker()
        // On fire: 2 cores × (1 − e^(−180/120)) = 1.554.
        run(&tracker, from: 0, to: 180, usage: [daemon: 200], frontmost: app)
        XCTAssertEqual(tracker.burns[daemon]?.severity, .culprit)

        // Down to 0.5 + 1.054 × e^(−120/30) = 0.519: under where it caught, with flames left.
        run(&tracker, from: 182, to: 300, usage: [daemon: 50], frontmost: app)
        XCTAssertEqual(tracker.burns[daemon]?.cores ?? 0, 0.519, accuracy: 0.01)
        XCTAssertEqual(tracker.burns[daemon]?.severity, .culprit)

        // Down to 0.4 + 0.119 × e^(−60/30) = 0.416: the flames are gone, and so is the word.
        run(&tracker, from: 302, to: 360, usage: [daemon: 40], frontmost: app)
        XCTAssertEqual(tracker.burns[daemon]?.severity, .suspect)

        // Back up to 0.5 − 0.084 × e^(−120/120) = 0.469: not enough to catch again.
        run(&tracker, from: 362, to: 480, usage: [daemon: 50], frontmost: app)
        XCTAssertEqual(tracker.burns[daemon]?.cores ?? 0, 0.469, accuracy: 0.01)
        XCTAssertEqual(tracker.burns[daemon]?.severity, .suspect)
    }

    func testSuspectKeepsItsTimeUntilItsColorIsGone() {
        var tracker = BurnTracker()
        // 0.35 × (1 − e^(−300/120)) = 0.321: a suspect.
        run(&tracker, from: 0, to: 300, usage: [daemon: 35], frontmost: app)
        let since = tracker.burns[daemon]?.since
        XCTAssertEqual(tracker.burns[daemon]?.severity, .suspect)

        // Down to 0.27 + 0.051 × e^(−60/30) = 0.277: under a suspect, still colored.
        run(&tracker, from: 302, to: 360, usage: [daemon: 27], frontmost: app)
        XCTAssertEqual(tracker.burns[daemon]?.cores ?? 0, 0.277, accuracy: 0.005)
        XCTAssertEqual(tracker.burns[daemon]?.since, since)
        XCTAssertEqual(tracker.burns[daemon]?.severity, .suspect)

        // Down to 0.277 × e^(−60/30) = 0.037: the color is gone.
        run(&tracker, from: 362, to: 420, usage: [daemon: 0], frontmost: app)
        XCTAssertNil(tracker.burns[daemon]?.since)
        XCTAssertEqual(tracker.burns[daemon]?.severity, .calm)
    }

    // MARK: - Time

    func testBriefSpikeStaysCalm() {
        var tracker = BurnTracker()
        run(&tracker, from: 0, to: 4, usage: [daemon: 150], frontmost: app)
        run(&tracker, from: 6, to: 60, usage: [daemon: 1], frontmost: app)
        XCTAssertEqual(tracker.burns[daemon]?.severity, .calm)
        XCTAssertLessThan(tracker.burns[daemon]?.cores ?? 1, 0.05)
    }

    func testNothingIsCountedAcrossASleep() {
        var tracker = BurnTracker()
        run(&tracker, from: 0, to: 0, usage: [daemon: 800], frontmost: app)
        tracker.record([daemon: 800], frontmost: app, at: start.addingTimeInterval(8 * 3600))
        XCTAssertEqual(tracker.burns[daemon]?.cores ?? -1, 0, accuracy: 0.001)
    }

    func testGroupThatExitsIsForgotten() {
        var tracker = BurnTracker()
        run(&tracker, from: 0, to: 180, usage: [daemon: 200], frontmost: app)
        run(&tracker, from: 182, to: 182, usage: [app: 5], frontmost: app)
        XCTAssertNil(tracker.burns[daemon])
    }

    // MARK: - Level

    func testLevelIsZeroAtRestOneAtSuspectAndTwoAtCulprit() {
        XCTAssertEqual(Burn.level(cores: 0.24), 0, accuracy: 0.001)
        XCTAssertEqual(Burn.level(cores: 0.3), 1, accuracy: 0.001)
        XCTAssertEqual(Burn.level(cores: 0.55), 1.5, accuracy: 0.001)
        XCTAssertEqual(Burn.level(cores: 0.8), 2, accuracy: 0.001)
        XCTAssertEqual(Burn.level(cores: 6), 2, accuracy: 0.001)
    }

    func testLevelGlidesFromTheSampleBeforeToTheLatest() {
        let burn = Burn(cores: 0.8, coresBefore: 0.3)
        XCTAssertEqual(burn.level(progress: 0), 1, accuracy: 0.001)
        XCTAssertEqual(burn.level(progress: 0.5), 1.5, accuracy: 0.001)
        XCTAssertEqual(burn.level(progress: 3), 2, accuracy: 0.001)
    }

    // MARK: - Worst

    func testWorstIsTheGroupThatBurnsTheMostCores() {
        // Both are culprits, so their levels are the same, and the cores decide.
        let worst = Burn.worst(of: [app: Burn(cores: 0.9), daemon: Burn(cores: 3), 300: Burn(cores: 0.2)])
        XCTAssertEqual(worst?.id, daemon)
        XCTAssertEqual(worst?.level ?? -1, 2, accuracy: 0.001)
    }

    func testWorstGivesTheLevelOfAGroupThatIsOnlyASuspect() {
        let worst = Burn.worst(of: [app: Burn(cores: 0.1), daemon: Burn(cores: 0.3)])
        XCTAssertEqual(worst?.id, daemon)
        XCTAssertEqual(worst?.level ?? -1, 1, accuracy: 0.001)
    }

    func testWorstOfNoGroupsIsNothing() {
        XCTAssertNil(Burn.worst(of: [:]))
    }
}
