//
//  PrivilegedPort.swift
//  MacPortsKit
//

import Foundation

/// Runs `port` actions with administrator rights.
protocol PrivilegedPortRunner {
	
	/// Runs the actions in order and returns one result per action. Stops at the first action that cannot be run at all. Must not be called on the main thread.
	func run(_ actions: [PortAction], cancellation: PortCancellation?, onOutput: ((String) -> Void)?) -> [CommandRunner.Result]
	
}

extension PrivilegedPortRunner {
	
	func run(_ actions: [PortAction]) -> [CommandRunner.Result] {
		run(actions, cancellation: nil, onOutput: nil)
	}
	
}

/// Asks for the administrator password with the standard macOS dialog. All actions of one call share a single prompt.
struct PromptingPortRunner: PrivilegedPortRunner {
	
	static let exitMarker = "@@PORT-EXIT:"
	
	/// The password prompt runs everything in one `osascript` call, so output can only be delivered at the end.
	///
	/// The root shell cannot be signalled from here, so stopping works through a flag file that the script watches. Only its existence is looked at.
	func run(_ actions: [PortAction], cancellation: PortCancellation?, onOutput: ((String) -> Void)?) -> [CommandRunner.Result] {
		let commands = Self.commands(for: actions)
		guard commands.count == actions.count, !commands.isEmpty else {
			return [CommandRunner.Result(status: -1, output: "Invalid port action.")]
		}
		
		let flag = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("macportsui-stop-\(cancellation?.token ?? UUID().uuidString)")
		cancellation?.setHandler { FileManager.default.createFile(atPath: flag.path, contents: nil) }
		defer {
			cancellation?.setHandler(nil)
			try? FileManager.default.removeItem(at: flag)
		}
		
		let combined = CommandRunner.runAsAdministrator("/bin/sh", ["-c", Self.script(for: commands, stopFlag: flag.path)])
		if Self.promptWasCancelled(combined) {
			let results = commands.map { _ in CommandRunner.Result(status: Failures.promptCancelledStatus, output: Failures.promptCancelledMessage) }
			onOutput?(Failures.promptCancelledMessage + "\n")
			return results
		}
		let results = Self.splitResults(combined.output, expected: commands.count, fallbackStatus: combined.status)
		results.forEach { onOutput?($0.output + "\n") }
		return results
	}
	
	/// The command for each valid action, with the same clean environment the helper uses.
	static func commands(for actions: [PortAction]) -> [[String]] {
		let environment = RootEnvironment.variables.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
		return actions.compactMap { action in
			action.arguments.map { ["/usr/bin/env", "-i"] + environment + [MacPortsPackageChecker.portPath] + $0 }
		}
	}
	
	/// One shell script for all the commands, so there is one password prompt. Each step reports its exit status on its own marker line.
	///
	/// While a command runs, the script watches for the stop flag. When it appears, the command and everything it started are interrupted, then killed if they are still there ten seconds later, and the remaining commands are skipped.
	static func script(for commands: [[String]], stopFlag: String) -> String {
		let steps = commands.map { command in
			"run_step \(command.map(CommandRunner.shellQuote).joined(separator: " ")); echo \"\(exitMarker)$?\""
		}
		return ([
			// The script runs as root, so it takes neither its search path nor its folder from the user.
			"export PATH=/usr/bin:/bin:/usr/sbin:/sbin",
			"cd /",
			"stop=\(CommandRunner.shellQuote(stopFlag))",
			// Job control gives each command its own process group, and leaves it able to receive an interrupt.
			"set -m",
			// Silences the shell's own job notices. The commands send their errors to standard output.
			"exec 2>/dev/null",
			"tree() { echo $1; local child; for child in $(/usr/bin/pgrep -P $1); do tree $child; done; }",
			"alive() { local p; for p in \"$@\"; do case $(/bin/ps -o stat= -p $p) in ''|Z*) ;; *) return 0;; esac; done; return 1; }",
			"stop_tree() { local all=$(tree $1); kill -INT -- -$1 $all 2>/dev/null; local n=0; while [ $n -lt 10 ] && alive $all; do sleep 1; n=$((n+1)); done; kill -KILL -- -$1 $all 2>/dev/null; }",
			"run_step() { if [ -e \"$stop\" ]; then echo 'Stopped before it ran.'; return 130; fi; \"$@\" 2>&1 & local pid=$!; while alive $pid; do if [ -e \"$stop\" ]; then stop_tree $pid; break; fi; sleep 1; done; wait $pid 2>/dev/null; }"
		] + steps).joined(separator: "\n")
	}
	
	/// Whether `osascript` failed because the user dismissed the password dialog, so nothing ran.
	static func promptWasCancelled(_ result: CommandRunner.Result) -> Bool {
		result.status != 0 && !result.output.contains(exitMarker) && result.output.contains("User canceled") && result.output.contains("(-128)")
	}
	
	/// Splits the combined output of a batch into one result per step.
	static func splitResults(_ output: String, expected: Int, fallbackStatus: Int32) -> [CommandRunner.Result] {
		var results = [CommandRunner.Result]()
		var current = [Substring]()
		for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
			if let range = line.range(of: exitMarker) {
				let before = line[..<range.lowerBound]
				if !before.isEmpty { current.append(before) }
				let status = Int32(line[range.upperBound...].trimmingCharacters(in: .whitespaces)) ?? -1
				results.append(CommandRunner.Result(status: status, output: current.joined(separator: "\n")))
				current = []
			} else {
				current.append(line)
			}
		}
		// A cancelled prompt or a crash leaves steps without a marker.
		while results.count < expected {
			results.append(CommandRunner.Result(status: results.isEmpty ? fallbackStatus : -1, output: results.isEmpty ? output : "Not run."))
		}
		return results
	}
	
}

/// Chooses how privileged `port` actions are run.
enum PortPrivileges {
	
	/// The runner to use right now.
	static var runner: PrivilegedPortRunner {
		if PrivilegedHelper.isOptedIn, PrivilegedHelper.status == .enabled {
			return HelperPortRunner()
		}
		return PromptingPortRunner()
	}
	
}
