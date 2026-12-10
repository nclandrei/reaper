import SwiftUI
import Combine

@MainActor
final class ProcessListViewModel: ObservableObject {
    /// What the last sample found. Everything a sample changes is set together, with this
    /// last, and the views are told once. While the panel is closed they are not told at
    /// all: nobody is looking, and working the hidden views out again at every sample was
    /// most of what a closed Reaper cost. They catch up when the panel opens.
    var groups: [ProcessGroup] = [] {
        willSet { if !isPanelHidden { objectWillChange.send() } }
    }

    /// Top groups for heatmap display, capped to avoid clutter
    var appGroups: [ProcessGroup] {
        Array(groups.prefix(8))
    }
    @Published var searchText = ""
    @Published var sortOrder: SortOrder = .threat
    var systemStats = SystemStats()
    @Published var expandedGroups: Set<pid_t> = []
    var cpuHistory: [Double] = []
    var memoryHistory: [Double] = []
    /// Recent CPU samples per group, oldest first, one per refresh tick.
    private(set) var groupHistory: [pid_t: [Double]] = [:]
    private(set) var lastSample = Date()
    /// True while the panel is closed, so its views can stop animating.
    @Published var isPanelHidden = false
    /// How many samples `groupHistory` has taken since launch.
    private(set) var sampleCount = 0
    /// The CPU each group has spent while unattended, by group, as of `lastSample`.
    private(set) var burns: [pid_t: Burn] = [:]
    /// The group that burns the most unattended, for the menu bar: its level and its icon.
    /// It is found among all the groups, and not only those a search has left in `groups`.
    private(set) var worstBurn: (level: Double, icon: NSImage)?
    private var burnTracker = BurnTracker()
    let groupHistorySize = 31

    private let historySize = 20
    private let monitor = ProcessMonitor()
    private var timer: Timer?
    private let ownPID = getpid()
    /// When each background process that is listed on its own last used enough to be listed.
    private var lastNotable: [pid_t: Date] = [:]
    /// How long a background process stays listed after that.
    private static let lingering: TimeInterval = 30
    private var cancellables = Set<AnyCancellable>()
    private let sampling = DispatchQueue(label: "com.reaper.sampling", qos: .userInitiated)
    private var isSampling = false

    @AppStorage("refreshInterval") var refreshInterval: Double = 2.0 {
        didSet { startTimer() }
    }

    init() {
        startTimer()

        $searchText
            .dropFirst()
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
    }

    deinit {
        timer?.invalidate()
    }

    func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        refresh()
    }

    /// Takes a sample and shows it. Reading every process takes tens of milliseconds, a few
    /// frames of an animation, so that is done off the main thread, one sample at a time.
    func refresh() {
        guard !isSampling else { return }
        isSampling = true
        let monitor = monitor
        sampling.async {
            let processes = monitor.refresh()
            let stats = SystemStats.current()
            Task { @MainActor [weak self] in
                self?.isSampling = false
                self?.show(processes, stats: stats, at: Date())
            }
        }
    }

    private func show(_ processes: [ProcessInfo], stats: SystemStats, at now: Date) {
        systemStats = stats

        cpuHistory.append(systemStats.totalCPU)
        if cpuHistory.count > historySize { cpuHistory.removeFirst() }
        let memPct = systemStats.totalMemory > 0
            ? Double(systemStats.usedMemory) / Double(systemStats.totalMemory) * 100.0 : 0
        memoryHistory.append(memPct)
        if memoryHistory.count > historySize { memoryHistory.removeFirst() }

        var grouped = buildGroups(from: processes, at: now)
        recordHistory(for: grouped, at: now)
        grouped = applySearch(to: grouped)
        grouped = applySorting(to: grouped)

        withAnimation(.easeOut(duration: 0.15)) {
            groups = grouped
        }
    }

    private func recordHistory(for groups: [ProcessGroup], at now: Date) {
        // Search and post-kill refreshes land between ticks; sample only on the tick.
        guard groupHistory.isEmpty || now.timeIntervalSince(lastSample) >= refreshInterval * 0.9 else { return }
        var history: [pid_t: [Double]] = [:]
        for group in groups {
            history[group.id] = Array(((groupHistory[group.id] ?? []) + [group.totalCPU]).suffix(groupHistorySize))
        }
        groupHistory = history
        sampleCount += 1
        lastSample = now

        // With Reaper's own panel in front, the app that was in front before it still is.
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        burnTracker.record(
            Dictionary(groups.map { ($0.id, $0.totalCPU) }, uniquingKeysWith: { first, _ in first }),
            frontmost: front == ownPID ? nil : front, at: now
        )
        burns = burnTracker.burns
        worstBurn = Burn.worst(of: burns).flatMap { worst in
            groups.first { $0.id == worst.id }.map { (worst.level, $0.shownIcon) }
        }
    }

    func toggleExpanded(_ groupID: pid_t) {
        withAnimation(.easeOut(duration: 0.15)) {
            if expandedGroups.contains(groupID) {
                expandedGroups.remove(groupID)
            } else {
                expandedGroups.insert(groupID)
            }
        }
    }

    func killProcess(pid: pid_t) {
        _ = ProcessKiller.forceKill(pid: pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refresh()
        }
    }

    func forceKillProcess(pid: pid_t) {
        _ = ProcessKiller.forceKill(pid: pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refresh()
        }
    }

    func killGroup(_ group: ProcessGroup) {
        _ = ProcessKiller.killGroup(group)
        // Drop it from the list now; the refresh brings it back if the kill failed.
        withAnimation(.easeOut(duration: 0.2)) {
            groups.removeAll { $0.id == group.id }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refresh()
        }
    }

    // MARK: - Grouping

    private func buildGroups(from processes: [ProcessInfo], at now: Date) -> [ProcessGroup] {
        let filtered = processes.filter { $0.pid != ownPID }
        let processByPID = Dictionary(filtered.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })

        let apps = filtered.filter { $0.isApp }
        let nonApps = filtered.filter { !$0.isApp }

        var assigned = Set<pid_t>()
        var groups: [ProcessGroup] = []

        for app in apps {
            var children = [app]
            assigned.insert(app.pid)

            // Match helpers by walking parent PID chain
            for helper in nonApps where !assigned.contains(helper.pid) {
                if isChild(helper, of: app.pid, processByPID: processByPID) {
                    children.append(helper)
                    assigned.insert(helper.pid)
                }
            }

            // Fallback: bundle ID prefix matching
            if let appBundle = app.bundleIdentifier {
                for helper in nonApps where !assigned.contains(helper.pid) {
                    if let helperBundle = helper.bundleIdentifier,
                       helperBundle.hasPrefix(appBundle) {
                        children.append(helper)
                        assigned.insert(helper.pid)
                    }
                }
            }

            groups.append(ProcessGroup(
                id: app.pid,
                name: app.name,
                icon: app.icon,
                children: children,
                isApp: true
            ))
        }

        // Background processes — show individually if they use notable resources. One that
        // has been listed stays for a while after it goes quiet, so a process that hovers
        // around the limits does not come and go with every refresh.
        let unassigned = nonApps.filter { !assigned.contains($0.pid) }
        let cpuThreshold = 1.0
        let memThreshold: UInt64 = 100 * 1_048_576
        var notable: [pid_t: Date] = [:]

        for process in unassigned {
            let isNotable = process.cpu >= cpuThreshold || process.memory >= memThreshold
            guard let seen = isNotable ? now : lastNotable[process.pid],
                  now.timeIntervalSince(seen) <= Self.lingering else { continue }
            notable[process.pid] = seen
            groups.append(ProcessGroup(
                id: process.pid,
                name: Self.friendlyName(for: process),
                icon: process.icon,
                children: [process],
                isApp: false
            ))
        }
        lastNotable = notable

        return groups
    }

    private func isChild(_ process: ProcessInfo, of parentPID: pid_t, processByPID: [pid_t: ProcessInfo]) -> Bool {
        var visited = Set<pid_t>()
        var current = process.parentPID

        while current > 0 && !visited.contains(current) {
            if current == parentPID { return true }
            visited.insert(current)
            current = processByPID[current]?.parentPID ?? 0
        }

        return false
    }

    // MARK: - Name Resolution

    /// Maps version-like or cryptic process names to friendly names using the path
    private static let pathNameMap: [(pattern: String, name: String)] = [
        ("claude", "Claude Code"),
        ("cursor", "Cursor"),
        ("copilot", "Copilot"),
        ("windsurf", "Windsurf"),
        ("docker", "Docker"),
        ("postgres", "PostgreSQL"),
        ("mysql", "MySQL"),
        ("redis", "Redis"),
        ("nginx", "nginx"),
        ("node", "Node.js"),
        ("python", "Python"),
        ("ruby", "Ruby"),
    ]

    private static func friendlyName(for process: ProcessInfo) -> String {
        let name = process.name

        // If name looks like a version number (e.g. "2.1.58") or is very short/cryptic, try path
        let looksLikeVersion = name.range(of: #"^\d+[\.\d]*$"#, options: .regularExpression) != nil
        let isCryptic = name.count <= 3 && !name.contains(where: { $0.isUppercase })

        if looksLikeVersion || isCryptic, let path = process.path {
            let lowPath = path.lowercased()
            for (pattern, friendlyName) in pathNameMap {
                if lowPath.contains(pattern) {
                    return friendlyName
                }
            }
        }

        return name
    }

    // MARK: - Search & Sort

    private func applySearch(to groups: [ProcessGroup]) -> [ProcessGroup] {
        guard !searchText.isEmpty else { return groups }
        let query = searchText.lowercased()
        return groups.compactMap { group in
            if group.name.lowercased().contains(query) {
                return group
            }
            let matched = group.children.filter { $0.matchesSearch(query) }
            guard !matched.isEmpty else { return nil }
            var g = group
            g.children = matched
            return g
        }
    }

    private func applySorting(to groups: [ProcessGroup]) -> [ProcessGroup] {
        let sortChildren: ([ProcessInfo]) -> [ProcessInfo] = { children in
            switch self.sortOrder {
            case .threat: return children.sorted { $0.cpu > $1.cpu }
            case .cpu:    return children.sorted { $0.cpu > $1.cpu }
            case .memory: return children.sorted { $0.memory > $1.memory }
            case .name:   return children.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
            }
        }

        var sorted: [ProcessGroup]
        switch sortOrder {
        case .threat: sorted = groups.sorted { $0.threatScore > $1.threatScore }
        case .cpu:    sorted = groups.sorted { $0.totalCPU > $1.totalCPU }
        case .memory: sorted = groups.sorted { $0.totalMemory > $1.totalMemory }
        case .name:   sorted = groups.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        }

        return sorted.map { var g = $0; g.children = sortChildren(g.children); return g }
    }
}
