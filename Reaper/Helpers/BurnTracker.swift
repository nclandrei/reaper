import Foundation

/// How much CPU a process group has spent while nobody was using it. This, and not the
/// CPU or memory it has right now, is what makes a group something to reap.
struct Burn: Equatable {
    /// Cores averaged over the last few minutes while the group was unattended.
    var cores: Double = 0
    /// The same figure one sample earlier, so a view can glide between the two.
    var coresBefore: Double = 0
    /// When `cores` last rose to `suspectCores`. It stays until its color has gone, so a
    /// group that wavers around `suspectCores` keeps its time.
    var since: Date?
    /// Whether it is on fire. It catches at `burningLevel` and goes out only under
    /// `flameLevel`, so it does not flicker while the group's CPU wavers.
    var isBurning = false

    /// The cores from which a group is a suspect, and at which it is fully red.
    /// `cores` only approaches the CPU a process holds, so the second is under one core:
    /// a process that pins exactly one core gets there in about three minutes.
    static let suspectCores = 0.3
    static let culpritCores = 0.8
    /// On the `level` scale: where the flames begin, and where a group counts as burning.
    static let flameLevel = 1.3
    static let burningLevel = 1.5

    enum Severity: Int, Comparable {
        case calm, suspect, culprit

        static func < (lhs: Severity, rhs: Severity) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    var severity: Severity {
        isBurning ? .culprit : since != nil ? .suspect : .calm
    }

    /// The heat the hold and reap effects are drawn in.
    var heat: HeatLevel {
        switch severity {
        case .calm: .cool
        case .suspect: .warm
        case .culprit: .critical
        }
    }

    /// `cores` as a color position: 0 at rest, 1 at a suspect and 2 at a culprit, starting
    /// to leave 0 a little under a suspect so the color arrives without a jump.
    static func level(cores: Double) -> Double {
        let onset = suspectCores * 0.8
        if cores <= onset { return 0 }
        if cores < suspectCores { return (cores - onset) / (suspectCores - onset) }
        return 1 + min(1, (cores - suspectCores) / (culpritCores - suspectCores))
    }

    /// The level `progress` of the way from the sample before to the latest one.
    func level(progress: Double) -> Double {
        Self.level(cores: coresBefore + (cores - coresBefore) * min(1, max(0, progress)))
    }

    /// The group that burns the most cores unattended, and its level. Two culprits have
    /// the same level, so the cores decide between them.
    static func worst(of burns: [pid_t: Burn]) -> (id: pid_t, level: Double)? {
        burns.max { ($0.value.cores, $1.key) < ($1.value.cores, $0.key) }
            .map { ($0.key, $0.value.level(progress: 1)) }
    }
}

/// Follows which app is in front and what every group's CPU is, one sample at a time, and
/// keeps a `Burn` for each group.
struct BurnTracker {
    /// How long after leaving the front an app still counts as attended.
    static let grace: TimeInterval = 60
    /// How fast `Burn.cores` follows unattended CPU up and down, and how fast it is
    /// forgiven once the app is used: the time to cover about two thirds of the distance.
    static let rise: TimeInterval = 120
    static let fall: TimeInterval = 30
    static let forgive: TimeInterval = 6
    /// A gap between samples longer than this means the Mac slept. Nothing is counted for it.
    static let longestGap: TimeInterval = 30

    private(set) var burns: [pid_t: Burn] = [:]
    private var lastUsed: [pid_t: Date] = [:]
    private var lastSample: Date?
    private var front: pid_t?

    /// Takes one sample. `usage` is CPU in percent of a core by group, and `frontmost` is
    /// the group in front, or nil to leave the last one there, as when Reaper itself is.
    mutating func record(_ usage: [pid_t: Double], frontmost: pid_t?, at now: Date) {
        if let frontmost { front = frontmost }
        if let front { lastUsed[front] = now }
        let gap = lastSample.map { now.timeIntervalSince($0) } ?? 0
        let seconds = gap > Self.longestGap ? 0 : max(0, gap)
        lastSample = now

        var next: [pid_t: Burn] = [:]
        for (id, cpu) in usage {
            var burn = burns[id] ?? Burn()
            let isAttended = lastUsed[id].map { now.timeIntervalSince($0) < Self.grace } ?? false
            let goal = isAttended ? 0 : max(0, cpu) / 100
            let time = isAttended ? Self.forgive : goal > burn.cores ? Self.rise : Self.fall
            burn.coresBefore = burn.cores
            burn.cores += (goal - burn.cores) * (1 - exp(-seconds / time))
            let level = Burn.level(cores: burn.cores)
            if burn.cores >= Burn.suspectCores {
                burn.since = burn.since ?? now
            } else if level <= 0 {
                burn.since = nil
            }
            if level >= Burn.burningLevel {
                burn.isBurning = true
            } else if level < Burn.flameLevel {
                burn.isBurning = false
            }
            next[id] = burn
        }
        burns = next
        lastUsed = lastUsed.filter { usage[$0.key] != nil }
    }
}
