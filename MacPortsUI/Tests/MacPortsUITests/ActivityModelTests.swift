import XCTest
import MacPortsKit
@testable import MacPortsUI

/// Records what the fake commands did, so the tests can check order and overlap.
private actor Recorder {
	var started = [String]()
	var running = 0
	var maxRunning = 0
	
	func begin(_ name: String) {
		started.append(name)
		running += 1
		maxRunning = max(maxRunning, running)
	}
	
	func end() { running -= 1 }
}

@MainActor
final class ActivityModelTests: XCTestCase {
	
	/// Waits until the queue has nothing active.
	private func drain(_ activity: ActivityModel, timeout: TimeInterval = 5) async {
		let deadline = Date().addingTimeInterval(timeout)
		while activity.activeCount > 0, Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
	}
	
	private func command(_ name: String, _ recorder: Recorder, status: Int32 = 0, output: String = "") -> ActivityJob.Command {
		return { _, onOutput in
			await recorder.begin(name)
			onOutput("working on \(name)\n")
			try? await Task.sleep(nanoseconds: 40_000_000)
			await recorder.end()
			return ActionResult(status: status, output: output.isEmpty ? "working on \(name)" : output)
		}
	}
	
	func testRunsJobsOneAtATimeInOrder() async {
		let activity = ActivityModel()
		let recorder = Recorder()
		for name in ["a", "b", "c"] {
			activity.enqueue(title: name, keys: [name], success: "ok", command: command(name, recorder))
		}
		await drain(activity)
		let started = await recorder.started
		let maxRunning = await recorder.maxRunning
		XCTAssertEqual(started, ["a", "b", "c"])
		XCTAssertEqual(maxRunning, 1, "MacPorts holds a lock, so jobs must never overlap")
		XCTAssertTrue(activity.jobs.allSatisfy { $0.status == .succeeded })
		XCTAssertEqual(activity.jobs.first?.log, "working on a")
	}
	
	func testRefusesTheSameKeyWhileItIsPending() async {
		let activity = ActivityModel()
		let recorder = Recorder()
		XCTAssertNotNil(activity.enqueue(title: "install wget", keys: ["wget"], success: "ok", command: command("wget", recorder)))
		XCTAssertTrue(activity.isPending("wget"))
		XCTAssertNil(activity.enqueue(title: "uninstall wget", keys: ["wget"], success: "ok", command: command("again", recorder)))
		await drain(activity)
		XCTAssertFalse(activity.isPending("wget"))
		XCTAssertNotNil(activity.enqueue(title: "uninstall wget", keys: ["wget"], success: "ok", command: command("wget2", recorder)), "Allowed again once the first is done")
		await drain(activity)
		let started = await recorder.started
		XCTAssertEqual(started, ["wget", "wget2"])
	}
	
	func testCancellingAQueuedJobMeansItNeverRuns() async {
		let activity = ActivityModel()
		let recorder = Recorder()
		activity.enqueue(title: "first", keys: ["a"], success: "ok", command: command("a", recorder))
		let second = activity.enqueue(title: "second", keys: ["b"], success: "ok", command: command("b", recorder))!
		try? await Task.sleep(nanoseconds: 10_000_000)
		activity.cancel(second)
		XCTAssertEqual(second.status, .cancelled)
		await drain(activity)
		let started = await recorder.started
		XCTAssertEqual(started, ["a"])
		XCTAssertFalse(activity.isPending("b"))
	}
	
	func testFailuresAreCountedUntilSeen() async {
		let activity = ActivityModel()
		let recorder = Recorder()
		activity.enqueue(title: "bad", keys: ["x"], success: "ok", command: command("x", recorder, status: 1, output: "Error: nope"))
		await drain(activity)
		XCTAssertEqual(activity.jobs.first?.status, .failed)
		XCTAssertEqual(activity.jobs.first?.log, "Error: nope")
		XCTAssertEqual(activity.unseenFailures, 1)
		activity.markFailuresSeen()
		XCTAssertEqual(activity.unseenFailures, 0)
	}
	
	func testRunsTheFinishHandlerAfterEachJobAndClearKeepsActiveJobs() async {
		let activity = ActivityModel()
		let recorder = Recorder()
		var finished = [String]()
		activity.enqueue(title: "one", keys: ["one"], success: "ok", onFinish: { finished.append("one") }, command: command("one", recorder))
		await drain(activity)
		activity.enqueue(title: "two", keys: ["two"], success: "ok", onFinish: { finished.append("two") }, command: command("two", recorder))
		activity.clearFinished()
		XCTAssertEqual(activity.jobs.map(\.title), ["two"], "Finished jobs go, the active one stays")
		await drain(activity)
		XCTAssertEqual(finished, ["one", "two"])
	}
	
	func testEmptyOutputFallsBackToTheSuccessMessage() async {
		let activity = ActivityModel()
		activity.enqueue(title: "quiet", keys: ["q"], success: "All done.") { _, _ in ActionResult(status: 0, output: "") }
		await drain(activity)
		XCTAssertEqual(activity.jobs.first?.log, "All done.")
	}
	
	/// A command that runs until it is told to stop.
	private let untilStopped: ActivityJob.Command = { cancellation, onOutput in
		onOutput("compiling\n")
		while !cancellation.isCancelled { try? await Task.sleep(nanoseconds: 5_000_000) }
		return ActionResult(status: 130, output: "compiling")
	}
	
	func testStoppingARunningJobMarksItStoppedAndTheQueueCarriesOn() async {
		let activity = ActivityModel()
		let recorder = Recorder()
		let long = activity.enqueue(title: "long", keys: ["long"], success: "ok", command: untilStopped)!
		activity.enqueue(title: "next", keys: ["next"], success: "ok", command: command("next", recorder))
		try? await Task.sleep(nanoseconds: 30_000_000)
		XCTAssertEqual(long.status, .running)
		activity.cancel(long)
		XCTAssertTrue(long.isStopping)
		await drain(activity)
		XCTAssertEqual(long.status, .cancelled)
		XCTAssertTrue(long.log.hasSuffix("Stopped at your request."))
		XCTAssertEqual(activity.unseenFailures, 0, "Stopping is not a failure")
		let started = await recorder.started
		XCTAssertEqual(started, ["next"])
	}
	
	private func temporaryHistory() -> ActivityHistory {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
		return ActivityHistory(url: folder.appendingPathComponent("activity.json"))
	}
	
	func testHistorySurvivesARelaunch() async {
		let history = temporaryHistory()
		let first = ActivityModel(history: history)
		first.enqueue(title: "install wget", keys: ["wget"], success: "ok", command: command("wget", Recorder(), output: "installed"))
		await drain(first)
		let second = ActivityModel(history: history)
		XCTAssertEqual(second.jobs.map(\.title), ["install wget"])
		XCTAssertEqual(second.jobs.first?.status, .succeeded)
		XCTAssertEqual(second.jobs.first?.log, "installed")
		XCTAssertFalse(second.isPending("wget"))
		second.clearFinished()
		XCTAssertTrue(ActivityModel(history: history).jobs.isEmpty)
	}
	
	func testJobsCutOffByAQuitAreNotRunAgain() async {
		let history = temporaryHistory()
		let first = ActivityModel(history: history)
		let running = first.enqueue(title: "running", keys: ["a"], success: "ok", command: untilStopped)!
		first.enqueue(title: "waiting", keys: ["b"], success: "ok", command: untilStopped)
		try? await Task.sleep(nanoseconds: 30_000_000)
		let relaunched = ActivityModel(history: history)
		XCTAssertEqual(relaunched.jobs.map(\.status), [.interrupted, .cancelled])
		XCTAssertEqual(relaunched.activeCount, 0)
		first.cancel(first.jobs[1])
		first.cancel(running)
		await drain(first)
	}
	
	func testHistoryKeepsTheNewestRecordsAndTheEndOfLongLogs() {
		let history = temporaryHistory()
		let records = (0..<120).map {
			ActivityHistory.Record(id: UUID(), title: "\($0)", keys: [], status: "succeeded", log: String(repeating: "x", count: $0 == 119 ? 150_000 : 1) + "END", createdAt: Date())
		}
		history.save(records)
		let loaded = history.load()
		XCTAssertEqual(loaded.count, ActivityHistory.maximumRecords)
		XCTAssertEqual(loaded.first?.title, "20")
		XCTAssertLessThan(loaded.last!.log.count, ActivityHistory.maximumLogLength + 10)
		XCTAssertTrue(loaded.last!.log.hasSuffix("END"))
	}
	
	func testPartialSuccessAndItsSummaryAreKept() async {
		let history = temporaryHistory()
		let activity = ActivityModel(history: history)
		activity.enqueue(title: "switch", keys: ["s"], success: "ok") { _, _ in
			ActionResult(status: 1, output: "log", summary: "Moved to MacPorts (1): a", isPartial: true)
		}
		await drain(activity)
		XCTAssertEqual(activity.jobs.first?.status, .partial)
		XCTAssertEqual(activity.unseenFailures, 1)
		let relaunched = ActivityModel(history: history)
		XCTAssertEqual(relaunched.jobs.first?.status, .partial)
		XCTAssertEqual(relaunched.jobs.first?.summary, "Moved to MacPorts (1): a")
	}
	
	func testAFailureIsSummarizedFromItsErrorLines() async {
		let activity = ActivityModel()
		activity.enqueue(title: "bad", keys: ["b"], success: "ok", command: command("b", Recorder(), status: 1, output: "--->  Building b\nError: Failed to build b\nError: See the log."))
		await drain(activity)
		XCTAssertEqual(activity.jobs.first?.summary, "Error: Failed to build b")
	}
	
	func testADismissedPasswordPromptIsNotAFailure() async {
		let activity = ActivityModel()
		activity.enqueue(title: "no", keys: ["n"], success: "ok", command: command("n", Recorder(), status: Failures.promptCancelledStatus, output: Failures.promptCancelledMessage))
		await drain(activity)
		XCTAssertEqual(activity.jobs.first?.status, .cancelled)
		XCTAssertEqual(activity.jobs.first?.summary, Failures.promptCancelledMessage)
		XCTAssertEqual(activity.unseenFailures, 0)
	}
	
	func testHistoryFromBeforeSummariesStillLoads() throws {
		let history = temporaryHistory()
		try FileManager.default.createDirectory(at: history.url.deletingLastPathComponent(), withIntermediateDirectories: true)
		let old = #"[{"id":"8B1F3C0E-0000-4000-8000-000000000001","title":"old","keys":[],"status":"succeeded","log":"x","createdAt":1000}]"#
		try Data(old.utf8).write(to: history.url)
		XCTAssertEqual(history.load().map(\.title), ["old"])
	}
	
}
