//
//  Failures.swift
//  MacPortsKit
//
//  Turning what `port` and `brew` print into something a person can act on.
//

import Foundation

/// Homebrew's refusal to remove formulae that others still need.
struct BrewRefusal: Equatable {
	
	/// The formulae it will not remove.
	var formulae: [String]
	
	/// The installed formulae that need them.
	var dependents: [String]
	
	/// Whether they are needed only for building.
	var isForBuilding: Bool
	
	/// Reads `brew uninstall` output. Returns `nil` if it is not a refusal.
	static func parse(_ output: String) -> BrewRefusal? {
		var formulae = [String]()
		var dependents = [String]()
		var forBuilding = true
		var refusing = false
		for line in output.split(separator: "\n").map(String.init) {
			if line.hasPrefix("Error: Refusing to uninstall ") {
				refusing = true
				for part in line.components(separatedBy: "/Cellar/").dropFirst() {
					if let name = part.split(separator: "/").first { formulae.append(String(name)) }
				}
			} else if refusing, line.hasPrefix("because "), let start = line.range(of: " required "), let end = line.range(of: ", which ", options: .backwards), start.upperBound <= end.lowerBound {
				var list = String(line[start.upperBound..<end.lowerBound])
				if list.hasPrefix("to build ") {
					list.removeFirst("to build ".count)
				} else {
					forBuilding = false
					if list.hasPrefix("by ") { list.removeFirst(3) }
				}
				dependents += list.replacingOccurrences(of: " and ", with: ", ").components(separatedBy: ", ").filter { !$0.isEmpty }
				refusing = false
			}
		}
		guard !formulae.isEmpty, !dependents.isEmpty else { return nil }
		return BrewRefusal(formulae: formulae, dependents: dependents, isForBuilding: forBuilding)
	}
	
	var reason: String { "\(isForBuilding ? "needed to build" : "needed by") \(Failures.list(dependents))" }
	
}

public enum Failures {
	
	/// The status of a command that never ran because the password prompt was dismissed.
	public static let promptCancelledStatus: Int32 = -128
	
	public static let promptCancelledMessage = "The password prompt was cancelled. Nothing was changed."
	
	/// `a, b and c`, shortened when long.
	public static func list(_ names: [String], limit: Int = 6) -> String {
		if names.count > limit { return names.prefix(limit).joined(separator: ", ") + " and \(names.count - limit) more" }
		guard names.count > 1 else { return names.first ?? "" }
		return names.dropLast().joined(separator: ", ") + " and " + names.last!
	}
	
	/// The lines of a log that say what went wrong, without the boilerplate. `nil` if there are none.
	public static func summary(of output: String, limit: Int = 6) -> String? {
		if output.contains(promptCancelledMessage) { return promptCancelledMessage }
		let lines = errorLines(output)
		guard !lines.isEmpty else { return nil }
		let shown = lines.prefix(limit).joined(separator: "\n")
		return lines.count > limit ? shown + "\n… and \(lines.count - limit) more errors in the log." : shown
	}
	
	/// What went wrong with a removal that Homebrew did not simply refuse. Never empty.
	static func removalProblem(_ result: CommandRunner.Result) -> String {
		if let error = errorLines(result.output).first { return error }
		if let last = result.output.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }).last(where: { !$0.isEmpty }) { return "Homebrew said: \(last)" }
		return "brew exited with status \(result.status) and printed nothing"
	}
	
	/// What `port` reported about one port, preferring a line that names it.
	static func reason(forPort name: String, in output: String) -> String? {
		let separators = CharacterSet(charactersIn: " :,'\"()")
		return errorLines(output).first { line in
			line.components(separatedBy: separators).contains { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) == name }
		}
	}
	
	/// Distinct `Error:` lines, in order, without the ones that only say where to look.
	static func errorLines(_ output: String) -> [String] {
		var seen = Set<String>()
		return output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { line in
			line.hasPrefix("Error: ") && !line.hasPrefix("Error: See ") && !line.hasPrefix("Error: Follow ") && seen.insert(line).inserted
		}
	}
	
}
