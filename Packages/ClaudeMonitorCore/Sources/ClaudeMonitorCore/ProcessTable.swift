import Darwin
import Foundation

/// A process, named by its PID and its start time. A PID with a different start time is a different process.
public struct ProcessIdentity: Hashable, Sendable {
    public var pid: Int32
    public var startedAt: Date

    public init(pid: Int32, startedAt: Date) {
        self.pid = pid
        self.startedAt = startedAt
    }
}

/// The kernel data of one process that the background scan reads.
public struct ProcessEntry: Equatable, Sendable {
    public var identity: ProcessIdentity
    public var processGroupID: Int32
    public var isSessionLeader: Bool
    /// The foreground process group of the controlling terminal. `nil` when the process has no controlling terminal.
    public var terminalForegroundGroupID: Int32?

    public init(
        identity: ProcessIdentity,
        processGroupID: Int32,
        isSessionLeader: Bool,
        terminalForegroundGroupID: Int32?
    ) {
        self.identity = identity
        self.processGroupID = processGroupID
        self.isSessionLeader = isSessionLeader
        self.terminalForegroundGroupID = terminalForegroundGroupID
    }
}

/// Read access to the process table.
public protocol ProcessTable {
    /// The PIDs of the direct children of the process. Empty when no such process exists.
    func childPIDs(of pid: Int32) -> [Int32]
    /// The kernel data of the process, or `nil` when no such process exists.
    func entry(pid: Int32) -> ProcessEntry?
    /// The command line arguments of the process, or `nil` when the kernel does not give them.
    func arguments(pid: Int32) -> [String]?
    /// The current folder of the process, or `nil` when the kernel does not give it.
    func currentDirectory(pid: Int32) -> String?
    /// The path of the file that the process has as its standard output, or `nil` when the standard output is not a file.
    func standardOutputPath(pid: Int32) -> String?
}

/// Reads the process table from the kernel with `proc_listchildpids`, `proc_pidinfo`, `proc_pidfdinfo`, and `sysctl`.
public struct SystemProcessTable: ProcessTable {
    public init() {}

    public func childPIDs(of pid: Int32) -> [Int32] {
        var capacity = 64
        while true {
            var pids = [Int32](repeating: 0, count: capacity)
            let count = Int(proc_listchildpids(pid, &pids, Int32(capacity * MemoryLayout<Int32>.size)))
            guard count > 0 else { return [] }
            if count < capacity { return Array(pids.prefix(count)) }
            capacity *= 2
        }
    }

    public func entry(pid: Int32) -> ProcessEntry? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let startedAt = Date(
            timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000
        )
        let hasTerminal = info.pbi_flags & UInt32(PROC_FLAG_CONTROLT) != 0 && info.e_tdev != UInt32.max
        return ProcessEntry(
            identity: ProcessIdentity(pid: pid, startedAt: startedAt),
            processGroupID: Int32(bitPattern: info.pbi_pgid),
            isSessionLeader: info.pbi_flags & UInt32(PROC_FLAG_SLEADER) != 0,
            terminalForegroundGroupID: hasTerminal ? Int32(bitPattern: info.e_tpgid) : nil
        )
    }

    public func arguments(pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var length = 0
        guard sysctl(&mib, 3, nil, &length, nil, 0) == 0, length > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 3, &buffer, &length, nil, 0) == 0 else { return nil }
        buffer = Array(buffer.prefix(length))

        let argc = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        let pathStart = MemoryLayout<Int32>.size
        guard let pathEnd = buffer[pathStart...].firstIndex(of: 0) else { return nil }
        // The kernel pads the executable path and its NUL byte with NUL bytes to a multiple of the pointer size.
        let pointerSize = MemoryLayout<UnsafeRawPointer>.size
        var index = pathStart + (pathEnd - pathStart + 1 + pointerSize - 1) / pointerSize * pointerSize

        var result: [String] = []
        while result.count < argc, index < buffer.count {
            let end = buffer[index...].firstIndex(of: 0) ?? buffer.count
            result.append(String(decoding: buffer[index..<end], as: UTF8.self))
            index = end + 1
        }
        return result.count == argc ? result : nil
    }

    public func currentDirectory(pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return path(of: info.pvi_cdir)
    }

    public func standardOutputPath(pid: Int32) -> String? {
        var info = vnode_fdinfowithpath()
        let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        guard proc_pidfdinfo(pid, STDOUT_FILENO, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { return nil }
        return path(of: info.pvip)
    }

    private func path(of info: vnode_info_path) -> String? {
        let path = withUnsafeBytes(of: info.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }
}
