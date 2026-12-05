//
//  PortCancellation.swift
//  MacPortsKit
//

import Foundation

/// A request to stop one job. Create one per job, pass it to the call that does the work, and call `cancel()` to stop it.
public final class PortCancellation: @unchecked Sendable {
	
	/// Identifies the job to the privileged helper.
	let token = UUID().uuidString
	
	private let lock = NSLock()
	private var cancelled = false
	private var handler: (() -> Void)?
	
	public init() {}
	
	public var isCancelled: Bool {
		lock.lock(); defer { lock.unlock() }
		return cancelled
	}
	
	public func cancel() {
		lock.lock()
		let action = cancelled ? nil : handler
		cancelled = true
		lock.unlock()
		action?()
	}
	
	/// Sets what stopping means for the command that is running now. It is called at once if the job was already cancelled.
	func setHandler(_ new: (() -> Void)?) {
		lock.lock()
		handler = new
		let runNow = cancelled ? new : nil
		lock.unlock()
		runNow?()
	}
	
}
