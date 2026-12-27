//
//  PipeCollector.swift
//  MacPortsKit
//
//  Collecting a command's output. Used by the privileged helper.
//

import Foundation

/// Reads a pipe as data arrives and keeps all of it, without waiting for ever for the pipe to close.
public final class PipeCollector: @unchecked Sendable {
	
	private let handle: FileHandle
	private let lock = NSLock()
	private let ended = DispatchSemaphore(value: 0)
	private var collected = Data()
	private var isFinished = false
	
	/// - Parameter onData: Called with each piece as it arrives.
	public init(_ pipe: Pipe, onData: @escaping (Data) -> Void) {
		handle = pipe.fileHandleForReading
		handle.readabilityHandler = { [self] handle in
			let data = handle.availableData
			if data.isEmpty {
				handle.readabilityHandler = nil
				ended.signal()
			} else if append(data) {
				onData(data)
			}
		}
	}
	
	/// Waits for the end of the output, but no longer than the timeout: a process left behind by the command can hold the pipe open. Data arriving afterwards is dropped.
	///
	/// Call once, after the command has exited.
	public func finish(timeout: TimeInterval) -> Data {
		_ = ended.wait(timeout: .now() + timeout)
		handle.readabilityHandler = nil
		lock.lock(); defer { lock.unlock() }
		isFinished = true
		return collected
	}
	
	private func append(_ data: Data) -> Bool {
		lock.lock(); defer { lock.unlock() }
		guard !isFinished else { return false }
		collected.append(data)
		return true
	}
	
}
