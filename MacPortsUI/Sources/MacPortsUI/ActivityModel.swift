import Foundation
import Combine
import MacPortsKit

/// One privileged command in the queue, with its own log.
@MainActor
final class ActivityJob: ObservableObject, Identifiable {
	
	enum Status: String {
		case queued, running, succeeded, failed, cancelled
		
		/// Some of it worked.
		case partial
		
		/// The app quit while the command was running, so how it ended is not known.
		case interrupted
		
		/// Something the user changed in the app. No command ran.
		case note
		
		var isActive: Bool { self == .queued || self == .running }
	}
	
	let id: UUID
	let title: String
	
	/// What the job touches: port names, or `@selfupdate` and similar for global actions. Used to stop the same thing being queued twice.
	let keys: Set<String>
	let createdAt: Date
	
	/// Whether the user asked to stop the running command and it has not finished yet.
	@Published fileprivate(set) var isStopping = false
	
	fileprivate let cancellation = PortCancellation()
	
	@Published fileprivate(set) var status = Status.queued
	@Published fileprivate(set) var log = ""
	
	/// What went wrong, or what did and did not happen, in a few lines.
	@Published fileprivate(set) var summary: String?
	
	/// Formulae a switch could not move, which can be hidden from later ones.
	@Published fileprivate(set) var failedFormulae = [HeldFormula]()
	@Published fileprivate(set) var startedAt: Date?
	@Published fileprivate(set) var finishedAt: Date?
	
	fileprivate let success: String
	fileprivate let command: Command?
	fileprivate let onFinish: (() async -> Void)?
	
	typealias Command = (PortCancellation, @escaping @Sendable (String) -> Void) async -> ActionResult
	
	fileprivate init(title: String, keys: Set<String>, success: String, command: Command?, onFinish: (() async -> Void)?) {
		self.id = UUID()
		self.createdAt = Date()
		self.title = title
		self.keys = keys
		self.success = success
		self.command = command
		self.onFinish = onFinish
	}
	
	/// A job from an earlier launch. It has nothing left to run.
	fileprivate init(record: ActivityHistory.Record) {
		id = record.id
		createdAt = record.createdAt
		title = record.title
		keys = Set(record.keys)
		success = ""
		command = nil
		onFinish = nil
		log = record.log
		summary = record.summary
		failedFormulae = record.failedFormulae ?? []
		startedAt = record.startedAt
		finishedAt = record.finishedAt
		switch Status(rawValue: record.status) ?? .interrupted {
		case .queued: status = .cancelled
		case .running: status = .interrupted
		case let saved: status = saved
		}
	}
	
	fileprivate var record: ActivityHistory.Record {
		ActivityHistory.Record(id: id, title: title, keys: keys.sorted(), status: status.rawValue, log: log, summary: summary, failedFormulae: failedFormulae, createdAt: createdAt, startedAt: startedAt, finishedAt: finishedAt)
	}
	
	var duration: TimeInterval? {
		guard let startedAt else { return nil }
		return (finishedAt ?? Date()).timeIntervalSince(startedAt)
	}
	
}

/// A first-in, first-out queue of privileged `port` commands. MacPorts holds a lock while it works, so jobs run one at a time.
@MainActor
final class ActivityModel: ObservableObject {
	
	/// Oldest first.
	@Published private(set) var jobs = [ActivityJob]()
	@Published var selectedJobID: ActivityJob.ID?
	@Published private(set) var unseenFailures = 0
	
	/// The title of the job that was queued last, shown briefly as a notice.
	@Published private(set) var notice: String?
	
	private var isProcessing = false
	private var noticeTask: Task<Void, Never>?
	private var jobObservers = [AnyCancellable]()
	private let history: ActivityHistory?
	
	/// - Parameter history: Where the list is kept between launches. Without it, nothing is saved.
	init(history: ActivityHistory? = nil) {
		self.history = history
		jobs = (history?.load() ?? []).map(ActivityJob.init(record:))
		jobs.forEach(observe)
		selectedJobID = jobs.last?.id
	}
	
	var activeCount: Int { jobs.filter { $0.status.isActive }.count }
	
	/// Whether something with this key is queued or running.
	func isPending(_ key: String) -> Bool {
		jobs.contains { $0.status.isActive && $0.keys.contains(key) }
	}
	
	/// Adds a command to the queue and starts it when the ones before it are done.
	///
	/// - Returns: The job, or `nil` if something touching the same keys is already queued or running.
	@discardableResult
	func enqueue(title: String, keys: Set<String>, success: String, onFinish: (() async -> Void)? = nil,
				 command: @escaping ActivityJob.Command) -> ActivityJob? {
		guard !keys.contains(where: isPending) else { return nil }
		
		let job = ActivityJob(title: title, keys: keys, success: success, command: command, onFinish: onFinish)
		observe(job)
		jobs.append(job)
		save()
		selectedJobID = job.id
		showNotice("Queued: \(title)")
		processQueue()
		return job
	}
	
	/// Adds an entry for something that was done in the app itself. It leaves the selection alone, so it can be recorded from a job's own page.
	func record(title: String, details: String) {
		let entry = ActivityJob(title: title, keys: [], success: "", command: nil, onFinish: nil)
		entry.status = .note
		entry.log = details
		entry.finishedAt = entry.createdAt
		observe(entry)
		jobs.append(entry)
		if selectedJobID == nil { selectedJobID = entry.id }
		save()
	}
	
	/// Cancels a job that has not started, or asks a running one to stop.
	func cancel(_ job: ActivityJob) {
		switch job.status {
		case .queued:
			job.status = .cancelled
			job.finishedAt = Date()
			save()
		case .running where !job.isStopping:
			job.isStopping = true
			job.cancellation.cancel()
		default:
			break
		}
	}
	
	func clearFinished() {
		let finished = Set(jobs.filter { !$0.status.isActive }.map(\.id))
		jobs.removeAll { finished.contains($0.id) }
		if let selectedJobID, finished.contains(selectedJobID) { self.selectedJobID = jobs.last?.id }
		unseenFailures = 0
		save()
	}
	
	func markFailuresSeen() { unseenFailures = 0 }
	
	
	private func observe(_ job: ActivityJob) {
		// Rows watch the jobs, and so do the lists that count them.
		jobObservers.append(job.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() })
	}
	
	private func save() {
		history?.save(jobs.map(\.record))
	}
	
	
	// MARK: - Running
	
	private func processQueue() {
		guard !isProcessing else { return }
		isProcessing = true
		Task {
			while let job = jobs.first(where: { $0.status == .queued }) {
				await run(job)
			}
			isProcessing = false
		}
	}
	
	private func run(_ job: ActivityJob) async {
		guard let command = job.command else { return }
		job.status = .running
		job.startedAt = Date()
		save()
		
		let result = await command(job.cancellation) { [weak job] text in
			Task { @MainActor in job?.log.append(text) }
		}
		
		// The reply carries the complete output, which settles any streamed text still on its way.
		let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
		let streamed = job.log.trimmingCharacters(in: .whitespacesAndNewlines)
		let wasStopped = job.isStopping && !result.succeeded
		// A stopped command may report less than was already shown.
		if !output.isEmpty && !(wasStopped && streamed.count > output.count) {
			job.log = output
		} else if streamed.isEmpty {
			job.log = result.succeeded ? job.success : "The command failed (exit \(result.status))."
		} else {
			job.log = streamed
		}
		
		if wasStopped { job.log += "\n\nStopped at your request." }
		job.finishedAt = Date()
		job.isStopping = false
		job.failedFormulae = result.failedFormulae
		let promptCancelled = result.status == Failures.promptCancelledStatus
		if result.succeeded {
			job.status = .succeeded
			// A switch that worked can still have left part of the selection behind.
			job.summary = result.summary
		} else {
			job.status = wasStopped || promptCancelled ? .cancelled : result.isPartial ? .partial : .failed
			job.summary = result.summary ?? (promptCancelled ? Failures.promptCancelledMessage : Failures.summary(of: job.log))
			if job.summary == nil && !wasStopped { job.summary = "It failed with exit status \(result.status) and no error message. The output below is all there is." }
		}
		if job.status == .failed || job.status == .partial { unseenFailures += 1 }
		save()
		await job.onFinish?()
	}
	
	private func showNotice(_ text: String) {
		notice = text
		noticeTask?.cancel()
		noticeTask = Task {
			try? await Task.sleep(nanoseconds: 4_000_000_000)
			guard !Task.isCancelled else { return }
			notice = nil
		}
	}
	
	func dismissNotice() { notice = nil }
	
}
