import Foundation
import AppKit

final class ProcessMonitor {
    private var previousSamples: [pid_t: (cpuTime: UInt64, timestamp: TimeInterval)] = [:]
    /// What each process was started as, by its pid and name. Asking the kernel for it is
    /// the slowest part of a sample, and the answer stays the same while the name does.
    private var paths: [pid_t: (name: String, path: String?)] = [:]
    /// Each app's icon, by its pid and bundle. Loading one is slow, and it does not change.
    private var icons: [pid_t: (bundle: String?, icon: NSImage?)] = [:]
    private let machTimeToNanos: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    func refresh() -> [ProcessInfo] {
        let uid = getuid()
        let rawProcs = enumerateProcesses(uid: uid)
        let now = Date().timeIntervalSince1970
        let runningApps = NSWorkspace.shared.runningApplications
        let appsByPID = Dictionary(
            runningApps.map { ($0.processIdentifier, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var result: [ProcessInfo] = []

        for raw in rawProcs {
            let cpuTime = raw.cpuUser + raw.cpuSystem
            var cpuPercent = 0.0

            if let prev = previousSamples[raw.pid] {
                let dt = now - prev.timestamp
                if dt > 0 {
                    let delta = cpuTime >= prev.cpuTime ? cpuTime - prev.cpuTime : 0
                    let deltaNanos = Double(delta) * machTimeToNanos
                    cpuPercent = (deltaNanos / 1_000_000_000.0) / dt * 100.0
                    cpuPercent = max(0, min(cpuPercent, 10000))
                }
            }

            previousSamples[raw.pid] = (cpuTime, now)

            let app = appsByPID[raw.pid]
            let isApp = app?.activationPolicy == .regular
            var icon: NSImage?
            if let app {
                if let known = icons[raw.pid], known.bundle == app.bundleIdentifier, known.icon != nil {
                    icon = known.icon
                } else {
                    icon = Self.rasterized(app.icon)
                    icons[raw.pid] = (app.bundleIdentifier, icon)
                }
            }

            var processPath: String?
            if app == nil {
                if let known = paths[raw.pid], known.name == raw.name {
                    processPath = known.path
                } else {
                    processPath = executablePath(for: raw.pid)
                    paths[raw.pid] = (raw.name, processPath)
                }
            }

            result.append(ProcessInfo(
                pid: raw.pid,
                name: app?.localizedName ?? raw.name,
                cpu: cpuPercent,
                memory: raw.memory,
                icon: icon,
                isApp: isApp,
                parentPID: raw.parentPID,
                bundleIdentifier: app?.bundleIdentifier,
                path: processPath
            ))
        }

        let activePIDs = Set(rawProcs.map(\.pid))
        previousSamples = previousSamples.filter { activePIDs.contains($0.key) }
        paths = paths.filter { activePIDs.contains($0.key) }
        icons = icons.filter { activePIDs.contains($0.key) }

        return result
    }

    // MARK: - Private

    /// An app's icon drawn once, here off the main thread, into a bitmap as big as the panel
    /// ever shows it. The icon as it comes asks the icon service for a picture each time it
    /// is drawn at a new size, and waits for the answer: on the main thread, that held up the
    /// panel's first frame by a fifth of a second.
    private static func rasterized(_ icon: NSImage?) -> NSImage? {
        guard let icon else { return nil }
        let points: CGFloat = 64, pixels = 128
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return icon }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        icon.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        rep.size = NSSize(width: points, height: points)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    /// Returns the executable path and arguments for a process using KERN_PROCARGS2.
    /// This is the same approach Activity Monitor uses to show full command info.
    private func executablePath(for pid: pid_t) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }

        // First 4 bytes: argc
        let argc = buffer.withUnsafeBufferPointer {
            $0.baseAddress!.withMemoryRebound(to: Int32.self, capacity: 1) { $0.pointee }
        }

        // After argc: null-terminated exec_path, then padding nulls, then argv[0..argc-1]
        var offset = 4

        // Skip exec_path
        while offset < size && buffer[offset] != 0 { offset += 1 }
        // Skip trailing nulls
        while offset < size && buffer[offset] == 0 { offset += 1 }

        // Collect up to argc args (but cap at 4 to avoid huge strings)
        var args: [String] = []
        let maxArgs = min(Int(argc), 4)
        for _ in 0..<maxArgs {
            guard offset < size else { break }
            let start = offset
            while offset < size && buffer[offset] != 0 { offset += 1 }
            if let arg = String(bytes: buffer[start..<offset], encoding: .utf8) {
                args.append(arg)
            }
            offset += 1 // skip null
        }

        return args.isEmpty ? nil : args.joined(separator: " ")
    }

    private struct RawProcess {
        let pid: pid_t
        let parentPID: pid_t
        let name: String
        let cpuUser: UInt64
        let cpuSystem: UInt64
        let memory: UInt64
    }

    private func enumerateProcesses(uid: uid_t) -> [RawProcess] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(uid)]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }

        let count = size / MemoryLayout<kinfo_proc>.stride
        var kprocs = [kinfo_proc](repeating: kinfo_proc(), count: count)
        guard sysctl(&mib, 4, &kprocs, &size, nil, 0) == 0 else { return [] }

        let actual = size / MemoryLayout<kinfo_proc>.stride
        var results: [RawProcess] = []
        results.reserveCapacity(actual)

        for i in 0..<actual {
            let kp = kprocs[i]
            let pid = kp.kp_proc.p_pid
            guard pid > 0 else { continue }

            var nameBuffer = [CChar](repeating: 0, count: 256)
            proc_name(pid, &nameBuffer, 256)
            let name = String(cString: nameBuffer)
            guard !name.isEmpty else { continue }

            var taskInfo = proc_taskinfo()
            let infoSize = Int32(MemoryLayout<proc_taskinfo>.size)
            let ret = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, infoSize)
            guard ret == infoSize else { continue }

            results.append(RawProcess(
                pid: pid,
                parentPID: kp.kp_eproc.e_ppid,
                name: name,
                cpuUser: taskInfo.pti_total_user,
                cpuSystem: taskInfo.pti_total_system,
                memory: taskInfo.pti_resident_size
            ))
        }

        return results
    }
}
