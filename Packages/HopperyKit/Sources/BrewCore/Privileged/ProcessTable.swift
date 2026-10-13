//
//  ProcessTable.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.10.26.
//

import Darwin
import Foundation

/// Facts about running processes: parent, owner, executable. Used by the helper to check who started the `sudo`
/// that asks for a password, and by hoppery-askpass to tell whether it runs under HopperyAgent.
public enum ProcessTable {
    /// The parent of `pid`, nil when the process is gone.
    public static func parent(of pid: pid_t) -> pid_t? {
        info(pid).map { $0.kp_eproc.e_ppid }
    }

    /// The user that owns `pid` (its effective user), nil when the process is gone.
    public static func owner(of pid: pid_t) -> uid_t? {
        info(pid).map { $0.kp_eproc.e_ucred.cr_uid }
    }

    /// The executable's path, nil when the process is gone.
    public static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The parent, grandparent, … of `pid` (not `pid` itself), stopping at launchd or after `limit` steps.
    public static func ancestors(of pid: pid_t, limit: Int = 16,
                                 parent: (pid_t) -> pid_t? = ProcessTable.parent(of:)) -> [pid_t] {
        var result: [pid_t] = []
        var current = parent(pid)
        while let process = current, process > 1, result.count < limit, !result.contains(process) {
            result.append(process)
            current = parent(process)
        }
        return result
    }

    private static func info(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }
}
