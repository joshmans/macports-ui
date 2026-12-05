import Foundation
import MacPortsKit

/// Saves the Activity list, with logs, so it is still there after a relaunch.
struct ActivityHistory {
	
	struct Record: Codable, Equatable {
		var id: UUID
		var title: String
		var keys: [String]
		var status: String
		var log: String
		var summary: String? = nil
		var failedFormulae: [HeldFormula]? = nil
		var createdAt: Date
		var startedAt: Date?
		var finishedAt: Date?
	}
	
	static let maximumRecords = 100
	static let maximumLogLength = 100_000
	
	let url: URL
	
	/// `~/Library/Application Support/MacPorts UI/activity.json`.
	static var standard: ActivityHistory {
		let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
		return ActivityHistory(url: support.appendingPathComponent("MacPorts UI/activity.json"))
	}
	
	/// The saved records, oldest first. A missing or unreadable file gives none.
	func load() -> [Record] {
		guard let data = try? Data(contentsOf: url) else { return [] }
		return (try? JSONDecoder().decode([Record].self, from: data)) ?? []
	}
	
	/// Keeps the newest records, and the end of long logs, which is where the errors are.
	func save(_ records: [Record]) {
		let trimmed = records.suffix(Self.maximumRecords).map { record -> Record in
			var record = record
			if record.log.count > Self.maximumLogLength {
				record.log = "…\n" + record.log.suffix(Self.maximumLogLength)
			}
			return record
		}
		do {
			try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
			try JSONEncoder().encode(trimmed).write(to: url, options: .atomic)
		} catch {
			NSLog("Could not save the activity history: %@", error.localizedDescription)
		}
	}
	
}
