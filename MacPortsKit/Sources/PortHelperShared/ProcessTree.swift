//
//  ProcessTree.swift
//  MacPortsKit
//
//  Stopping a running `port` command together with everything it started. Used by the privileged helper.
//

import Foundation

public enum ProcessTree {
	
	/// Every process descended from the given one, found through the kernel's process list.
	public static func descendants(of root: pid_t) -> [pid_t] {
		var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
		var size = 0
		guard sysctl(&name, 3, nil, &size, nil, 0) == 0 else { return [] }
		// Leave room for processes that start between the two calls.
		var processes = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 32)
		size = processes.count * MemoryLayout<kinfo_proc>.stride
		guard sysctl(&name, 3, &processes, &size, nil, 0) == 0 else { return [] }
		
		var children = [pid_t: [pid_t]]()
		for process in processes.prefix(size / MemoryLayout<kinfo_proc>.stride) {
			children[process.kp_eproc.e_ppid, default: []].append(process.kp_proc.p_pid)
		}
		var found = [pid_t]()
		var queue = [root]
		while let next = queue.popLast() {
			for child in children[next] ?? [] where child != root && !found.contains(child) {
				found.append(child)
				queue.append(child)
			}
		}
		return found
	}
	
	/// Stops a process and its descendants: first as Control-C would, then by force if they are still there after the grace period. Blocks until done.
	///
	/// The process must lead its own process group, as processes started with `Process` do. The group is never signalled otherwise.
	public static func stop(_ root: pid_t, grace: TimeInterval = 10) {
		guard root > 1 else { return }
		// Collected before signalling: once a parent exits, its children can no longer be traced to it.
		var targets = Set([root] + descendants(of: root))
		let ownsGroup = getpgid(root) == root && root != getpgrp()
		
		func signalAll(_ signal: Int32) {
			if ownsGroup { kill(-root, signal) }
			for pid in targets { kill(pid, signal) }
		}
		
		signalAll(SIGINT)
		let deadline = Date().addingTimeInterval(grace)
		while Date() < deadline {
			for pid in targets { targets.formUnion(descendants(of: pid)) }
			targets = targets.filter { isRunning($0) }
			if targets.isEmpty { return }
			usleep(100_000)
		}
		signalAll(SIGKILL)
	}
	
	/// Whether a process exists and has not exited. An exited process waiting to be collected does not count.
	public static func isRunning(_ pid: pid_t) -> Bool {
		var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
		var info = kinfo_proc()
		var size = MemoryLayout<kinfo_proc>.stride
		guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return false }
		return Int32(info.kp_proc.p_stat) != SZOMB
	}
	
}
