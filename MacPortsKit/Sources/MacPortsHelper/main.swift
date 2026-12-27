//
//  main.swift
//  MacPortsHelper
//
//  A privileged helper that runs a small allow-list of MacPorts commands for MacPorts UI.
//  It runs as root under launchd, accepts connections only from the app signed by the same team and run by an administrator,
//  and re-validates every request, so it can never be used to run anything but those commands.
//

import Foundation
import PortHelperShared

private let portPath = "/opt/local/bin/port"

final class HelperService: NSObject, NSXPCListenerDelegate, PortHelperProtocol {
	
	/// MacPorts holds a lock while it works, so requests run one at a time.
	private let queue = DispatchQueue(label: "com.otstechs.macportsui.helper.port")
	
	private let jobs = JobRegistry()
	
	// MARK: - Listener
	
	func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
		// Only administrators: the helper stands in for typing an administrator password.
		guard UserAccounts.isAdministrator(connection.effectiveUserIdentifier) else { return false }
		// And only through the app, signed by the same team as this helper.
		guard let requirement = HelperConstants.requirement(identifier: HelperConstants.appIdentifier, teamIdentifier: CodeSigning.ownTeamIdentifier, minimumBuild: HelperConstants.minimumAppBuild) else { return false }
		connection.setCodeSigningRequirement(requirement)
		connection.exportedInterface = makePortHelperInterface()
		connection.exportedObject = self
		connection.resume()
		return true
	}
	
	// MARK: - Protocol
	
	func protocolVersion(reply: @escaping (String) -> Void) {
		reply(HelperConstants.protocolVersion)
	}
	
	func stop(token: String) {
		guard let pid = jobs.stop(token) else { return }
		DispatchQueue.global().async { ProcessTree.stop(pid) }
	}
	
	func runPort(arguments: [String], token: String, receiver: PortOutputReceiver, reply: @escaping (Int32, String) -> Void) {
		guard PortAction(arguments: arguments) != nil else {
			reply(-1, "Rejected: not an allowed port action.")
			return
		}
		
		queue.async { [jobs] in
			guard !jobs.isStopped(token) else {
				reply(130, "Stopped before it ran.")
				return
			}
			guard FileManager.default.isExecutableFile(atPath: portPath) else {
				reply(-1, "MacPorts was not found at \(portPath).")
				return
			}
			
			let process = Process()
			process.executableURL = URL(fileURLWithPath: portPath)
			process.arguments = arguments
			process.environment = ["PATH": "/opt/local/bin:/opt/local/sbin:/usr/bin:/bin:/usr/sbin:/sbin", "HOME": "/var/root", "LANG": "en_US.UTF-8"]
			process.currentDirectoryURL = URL(fileURLWithPath: "/")
			
			let pipe = Pipe()
			process.standardOutput = pipe
			process.standardError = pipe
			
			do {
				try process.run()
			} catch {
				reply(-1, error.localizedDescription)
				return
			}
			
			// Send output to the app as it arrives and keep the complete text for the reply.
			let collector = PipeCollector(pipe) { receiver.receive(output: String(decoding: $0, as: UTF8.self)) }
			// A request to stop may have arrived while the process was starting.
			if jobs.started(token, pid: process.processIdentifier) {
				DispatchQueue.global().async { ProcessTree.stop(process.processIdentifier) }
			}
			process.waitUntilExit()
			jobs.finished()
			// The wait is limited, so a stray process that still holds the pipe cannot block later requests.
			let output = String(decoding: collector.finish(timeout: 15), as: UTF8.self)
			let status = process.terminationStatus
			reply(jobs.isStopped(token) && status != 0 ? 130 : status, output)
		}
	}
	
}

/// Which command is running, and which jobs have been told to stop.
final class JobRegistry: @unchecked Sendable {
	
	private let lock = NSLock()
	private var running: (token: String, pid: pid_t)?
	private var stopped = Set<String>()
	
	func isStopped(_ token: String) -> Bool {
		lock.lock(); defer { lock.unlock() }
		return stopped.contains(token)
	}
	
	/// Records a started process. Returns whether it should be stopped straight away.
	func started(_ token: String, pid: pid_t) -> Bool {
		lock.lock(); defer { lock.unlock() }
		running = (token, pid)
		return stopped.contains(token)
	}
	
	func finished() {
		lock.lock(); defer { lock.unlock() }
		running = nil
	}
	
	/// Marks the job as stopped. Returns the process to stop, if one is running for it.
	func stop(_ token: String) -> pid_t? {
		lock.lock(); defer { lock.unlock() }
		stopped.insert(token)
		return running?.token == token ? running?.pid : nil
	}
	
}

let service = HelperService()
let listener = NSXPCListener(machServiceName: HelperConstants.machServiceName)
listener.delegate = service
listener.resume()
RunLoop.main.run()
