//
//  Homebrew.swift
//  MacPortsKit
//
//  Moving Homebrew formulae over to MacPorts ports.
//

import Foundation

/// Decides whether Homebrew has a prebuilt bottle for a given machine.
enum HomebrewBottles {
	
	private static let releaseNames: [(major: Int, name: String)] = [
		(27, "golden_gate"), (26, "tahoe"), (15, "sequoia"), (14, "sonoma"), (13, "ventura"), (12, "monterey"), (11, "big_sur")
	]
	
	/// The bottle tags usable on the given system, newest first. Homebrew falls back to bottles built for older macOS releases.
	static func usableTags(arm64: Bool, macOSMajor: Int) -> [String] {
		let prefix = arm64 ? "arm64_" : ""
		return releaseNames.filter { $0.major <= macOSMajor }.map { prefix + $0.name } + ["all"]
	}
	
	static func hasBottle(files: Set<String>, arm64: Bool, macOSMajor: Int) -> Bool {
		!files.isDisjoint(with: usableTags(arm64: arm64, macOSMajor: macOSMajor))
	}
	
}

/// The MacPorts port that could replace a Homebrew formula.
public struct MacPortsAlternative: Hashable, Sendable {
	public let name: String
	public let version: String
	
	/// Whether an archive for this Mac exists. Otherwise switching compiles the port.
	public let isPrebuilt: Bool
	
	public init(name: String, version: String, isPrebuilt: Bool = true) {
		self.name = name
		self.version = version
		self.isPrebuilt = isPrebuilt
	}
}

/// An outdated Homebrew formula.
public struct HomebrewFormula: Identifiable, Hashable, Sendable {
	public var id: String { name }
	public let name: String
	public let installedVersion: String
	public let availableVersion: String
	
	/// Whether Homebrew can upgrade it without compiling.
	public let hasBottle: Bool
	
	/// Why Homebrew would have to compile it, if it would.
	public let reason: String?
	
	/// The MacPorts equivalent, if one exists.
	public let alternative: MacPortsAlternative?
	
	public init(name: String, installedVersion: String, availableVersion: String, hasBottle: Bool, reason: String?, alternative: MacPortsAlternative?) {
		self.name = name
		self.installedVersion = installedVersion
		self.availableVersion = availableVersion
		self.hasBottle = hasBottle
		self.reason = reason
		self.alternative = alternative
	}
	
	/// How the MacPorts version relates to the one installed from Homebrew.
	public var alternativeRelation: PackageVersions.Relation? {
		alternative.map { PackageVersions.relation(of: $0.version, to: installedVersion) }
	}
}

/// What a switch would do, for the user to review before anything changes.
public struct SwitchPreview: Sendable {
	
	public struct Entry: Identifiable, Hashable, Sendable {
		public var id: String { formula }
		public let formula: String
		public let port: String
		public let portVersion: String?
		
		/// The version installed from Homebrew, known only for the packages the user selected.
		public let installedVersion: String?
		
		/// Whether the MacPorts version is older than the Homebrew one.
		public let isOlder: Bool
		
		/// Whether it is only included because it depends on something the user selected.
		public let isPulledIn: Bool
		
		/// A warning when the port goes by another name than the formula, so is worth a second look.
		public var substitutionNote: String? {
			guard MacPortsParser.isSubstitute(port, forHomebrewFormula: formula) else { return nil }
			switch formula {
			case "ffmpeg-full": return "different name, and may support fewer formats"
			case "gcc": return "older major version, and its commands are named like gcc-mp-15"
			default: return "different name in MacPorts"
			}
		}
	}
	
	public struct Blocked: Identifiable, Hashable, Sendable {
		public var id: String { package }
		public let package: String
		public let reason: String
		
		/// The formula responsible, which may be this one. `nil` when no single formula is.
		public var blocker: String? = nil
		
		/// What is wrong with the blocker.
		public var problem: String? = nil
	}
	
	/// Selected formulae that stay in Homebrew for the same reason.
	public struct Cause: Identifiable, Hashable, Sendable {
		public var id: String { title }
		public let title: String
		public let packages: [Blocked]
	}
	
	/// The formulae staying in Homebrew, grouped by what holds them back, the biggest group first.
	public var causes: [Cause] {
		Dictionary(grouping: blocked) { item in
			item.blocker.flatMap { blocker in item.problem.map { "\(blocker) \($0)" } } ?? "\(item.package): \(item.reason)"
		}
		.map { Cause(title: $0.key, packages: $0.value.sorted { $0.package < $1.package }) }
		.sorted { ($1.packages.count, $0.title) < ($0.packages.count, $1.title) }
	}
	
	/// How many of the selected formulae would move, not counting those pulled in with them.
	public var movingSelectedCount: Int { groups.joined().filter { !$0.isPulledIn }.count }
	
	/// How many more would move because they depend on a selected one.
	public var pulledInCount: Int { formulaCount - movingSelectedCount }
	
	public var selectedCount: Int { movingSelectedCount + blocked.count }
	
	/// One line saying how much of the selection can move.
	public var totals: String {
		var text = "\(selectedCount) selected: \(movingSelectedCount) can move"
		if pulledInCount > 0 { text += " (with \(pulledInCount) more that depend on them)" }
		return text + ", \(blocked.count) stay\(blocked.count == 1 ? "s" : "") in Homebrew."
	}
	
	/// Groups of formulae that move together, in the order Homebrew can uninstall them: dependents first.
	public let groups: [[Entry]]
	public let blocked: [Blocked]
	
	/// Ports whose local index version no longer matches the prebuilt archive. The index is refreshed first.
	public let outdatedIndex: [String]
	
	let planGroups: [PackageSwitch.Group]
	
	/// Formulae held back because others need them to build.
	public internal(set) var buildBlockers: [BuildBlocker] = []
	
	/// Whether those others were asked to move as well.
	public internal(set) var includesBuildDependents = false
	
	/// For each port that cannot be installed from archives alone, what would be compiled: the port itself, dependencies, or both.
	public internal(set) var compiles: [String: [String]] = [:]
	
	/// Everything known to need compiling.
	public var wouldCompile: [String] { Set(compiles.values.joined()).sorted() }
	
	/// The number of groups that can move without compiling anything.
	public var prebuiltGroupCount: Int {
		groups.filter { group in group.allSatisfy { compiles[$0.port] == nil } }.count
	}
	
	public var formulaCount: Int { groups.reduce(0) { $0 + $1.count } }
	public var canSwitch: Bool { !groups.isEmpty }
	
	/// Every port that would be installed.
	var ports: [String] { Array(Set(planGroups.flatMap { $0.ports.values })).sorted() }
	
}

struct HomebrewProblem: LocalizedError {
	let message: String
	var errorDescription: String? { message }
}

public enum HomebrewClient {
	
	private static let environment = ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ENV_HINTS": "1"]
	
	/// Without this, Homebrew silently removes other "unneeded" formulae too, which would remove things the user did not choose.
	static let uninstallEnvironment = environment.merging(["HOMEBREW_NO_AUTOREMOVE": "1", "HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK": ""]) { $1 }
	
	static var brewPath: String? {
		["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
	}
	
	public static var isInstalled: Bool { brewPath != nil }
	
	
	// MARK: - Outdated formulae
	
	/// Lists outdated formulae, whether Homebrew could upgrade each without compiling, and the MacPorts equivalent of each.
	public static func fetchOutdated() async -> [HomebrewFormula] {
		await Task.detached(priority: .userInitiated) { fetchOutdatedBlocking() }.value
	}
	
	static func fetchOutdatedBlocking(arm64: Bool = SystemInfo.isARM, macOSMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) -> [HomebrewFormula] {
		guard let brew = brewPath else { return [] }
		
		let outdated = CommandRunner.run(brew, ["outdated", "--formula", "--json=v2"], environment: environment)
		guard let root = json(outdated.output)?["formulae"] as? [[String: Any]], !root.isEmpty else { return [] }
		
		let names = root.compactMap { $0["name"] as? String }
		let info = CommandRunner.run(brew, ["info", "--formula", "--json=v2"] + names, environment: environment)
		var details = [String: [String: Any]]()
		for entry in (json(info.output)?["formulae"] as? [[String: Any]]) ?? [] {
			if let name = entry["name"] as? String { details[name] = entry }
		}
		
		func hasBottle(_ name: String) -> Bool {
			let stable = (details[name]?["bottle"] as? [String: Any])?["stable"] as? [String: Any]
			let files = Set((stable?["files"] as? [String: Any])?.keys.map { $0 } ?? [])
			return HomebrewBottles.hasBottle(files: files, arm64: arm64, macOSMajor: macOSMajor)
		}
		
		// Equivalents are looked up over the network, so do them side by side.
		let lock = NSLock()
		var alternatives = [String: MacPortsAlternative]()
		DispatchQueue.concurrentPerform(iterations: names.count) { index in
			guard let found = MacPortsPackageChecker.alternative(forHomebrewFormula: names[index]) else { return }
			lock.lock(); alternatives[names[index]] = found; lock.unlock()
		}
		
		let outdatedNames = Set(names)
		return root.compactMap { entry in
			guard let name = entry["name"] as? String else { return nil }
			let installed = (entry["installed_versions"] as? [String])?.last ?? "?"
			let available = entry["current_version"] as? String ?? "?"
			
			var reason: String?
			if !hasBottle(name) {
				reason = "No prebuilt bottle for this Mac"
			} else if let dependencies = details[name]?["dependencies"] as? [String],
					  let blocker = dependencies.first(where: { outdatedNames.contains($0) && !hasBottle($0) }) {
				reason = "Needs \(blocker), which has no prebuilt bottle"
			}
			return HomebrewFormula(name: name, installedVersion: installed, availableVersion: available, hasBottle: reason == nil, reason: reason, alternative: alternatives[name])
		}.sorted { $0.name < $1.name }
	}
	
	
	// MARK: - Reverse dependencies
	
	/// For each installed formula, the installed formulae that depend on it at runtime. One call instead of a slow `brew uses` per formula.
	static func reverseDependencies() -> [String: [String]] {
		guard let brew = brewPath else { return [:] }
		return reverseDependencies(fromInfoJSON: CommandRunner.run(brew, ["info", "--json=v2", "--installed", "--formula"], environment: environment).output)
	}
	
	static func reverseDependencies(fromInfoJSON output: String) -> [String: [String]] {
		guard let formulae = json(output)?["formulae"] as? [[String: Any]] else { return [:] }
		var reverse = [String: [String]]()
		for formula in formulae {
			guard let name = formula["name"] as? String,
				  let installed = (formula["installed"] as? [[String: Any]])?.last,
				  let dependencies = installed["runtime_dependencies"] as? [[String: Any]] else { continue }
			for dependency in dependencies.compactMap({ $0["full_name"] as? String }) {
				reverse[dependency, default: []].append(name)
			}
		}
		return reverse
	}
	
	static func json(_ output: String) -> [String: Any]? {
		// Skip any warnings printed before the JSON document.
		guard let start = output.firstIndex(of: "{"), let data = String(output[start...]).data(using: .utf8) else { return nil }
		return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
	}
	
	
	// MARK: - Removing
	
	static func installedVersions(formula name: String) throws -> [String] {
		guard let brew = brewPath else { throw HomebrewProblem(message: "Homebrew is not installed.") }
		let result = CommandRunner.run(brew, ["list", "--formula", "--versions", name], environment: environment)
		return try parseVersions(of: name, result: result)
	}
	
	/// Reads `brew list --versions <name>`, which prints nothing and fails when the formula is not installed.
	static func parseVersions(of name: String, result: CommandRunner.Result) throws -> [String] {
		if let line = result.output.split(separator: "\n").first(where: { $0.hasPrefix(name + " ") }) {
			return line.split(separator: " ").dropFirst().map(String.init)
		}
		let said = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
		if result.status != 0 && !said.isEmpty && !said.contains("No such keg") { throw HomebrewProblem(message: String(said.suffix(200))) }
		return []
	}
	
	/// Uninstalls a formula. Homebrew itself refuses if other formulae still depend on it, and this never passes `--force` or `--ignore-dependencies`.
	static func uninstall(formula name: String) -> CommandRunner.Result {
		guard let brew = brewPath else { return .init(status: -1, output: "Homebrew is not installed.") }
		return CommandRunner.run(brew, ["uninstall", "--formula", name], environment: uninstallEnvironment)
	}
	
	
	// MARK: - Switching
	
	/// The newest installed version of a formula.
	static func installedVersion(of name: String) -> String? {
		(try? installedVersions(formula: name))?.max { $0.compare($1, options: .numeric) == .orderedAscending }
	}
	
	/// Works out what switching the given formulae would do, without changing anything.
	public static func previewSwitch(of selected: [HomebrewFormula], includeBuildDependents: Bool = false, hidden: Set<String> = []) async -> SwitchPreview {
		await Task.detached(priority: .userInitiated) { previewSwitchBlocking(of: selected, includeBuildDependents: includeBuildDependents, hidden: hidden) }.value
	}
	
	/// Asks Homebrew whether it would refuse to remove these formulae together. Nothing is removed.
	static func refusal(removing formulae: [String]) -> BrewRefusal? {
		guard let brew = brewPath, !formulae.isEmpty else { return nil }
		return BrewRefusal.parse(CommandRunner.run(brew, ["uninstall", "--dry-run", "--formula"] + formulae, environment: uninstallEnvironment).output)
	}
	
	static func previewSwitchBlocking(of selected: [HomebrewFormula], includeBuildDependents: Bool = false, hidden: Set<String> = []) -> SwitchPreview {
		let candidates = selected.filter { $0.alternative != nil }
		let reverse = reverseDependencies()
		
		var known = [String: MacPortsAlternative?]()
		for formula in candidates { known[formula.name] = .some(formula.alternative) }
		
		// Look up the equivalents of everything that would move, in parallel. Chains that are too large are blocked anyway, so they are skipped.
		let wanted = candidates.reduce(into: Set<String>()) { result, formula in
			let chain = PackageSwitch.closure(of: formula.name, reverseDependencies: reverse)
			if chain.count <= PackageSwitch.maximumGroupSize { result.formUnion(chain) }
		}.subtracting(known.keys).sorted()
		let lock = NSLock()
		var found = [String: MacPortsAlternative?]()
		DispatchQueue.concurrentPerform(iterations: wanted.count) { index in
			let alternative = MacPortsPackageChecker.alternative(forHomebrewFormula: wanted[index])
			lock.lock(); found[wanted[index]] = .some(alternative); lock.unlock()
		}
		known.merge(found) { first, _ in first }
		
		let updates = candidates.map {
			PackageUpdate(manager: .homebrew, name: $0.name, installedVersion: $0.installedVersion, availableVersion: $0.availableVersion, state: .wouldCompile(reason: $0.reason ?? ""))
		}
		let resolution = PackageSwitch.resolve(selected: updates, reverseDependencies: reverse, includeBuildDependents: includeBuildDependents, hidden: hidden, alternative: { formula in
			// Formulae pulled in for building have not been looked up yet.
			if known[formula] == nil { known[formula] = .some(MacPortsPackageChecker.alternative(forHomebrewFormula: formula)) }
			return known[formula]??.name
		}, refusals: { refusal(removing: $0) })
		let plan = resolution.plan
		
		// Prebuilt archives are published for the newest port versions. A stale local index asks for versions that no longer exist.
		let planned = Set(plan.groups.flatMap { $0.ports.values })
		var archiveVersions = [String: String]()
		for alternative in known.values.compactMap({ $0 }) where planned.contains(alternative.name) && alternative.isPrebuilt { archiveVersions[alternative.name] = alternative.version }
		let outdatedIndex = MacPortsPackageChecker.portsWithOutdatedIndex(archiveVersions)
		
		let installedVersions = Dictionary(uniqueKeysWithValues: selected.map { ($0.name, $0.installedVersion) })
		let groups = plan.groups.map { group in
			group.formulae.map { formula -> SwitchPreview.Entry in
				let version = known[formula]??.version
				let installed = installedVersions[formula]
				let older = version.flatMap { v in installed.map { PackageVersions.relation(of: v, to: $0) == .older } } ?? false
				return SwitchPreview.Entry(formula: formula, port: group.ports[formula] ?? "?", portVersion: version.map(PackageVersions.base),
										   installedVersion: installed.map(PackageVersions.base), isOlder: older, isPulledIn: group.pulledIn.contains(formula))
			}
		}
		var preview = SwitchPreview(groups: groups, blocked: plan.blocked.map { .init(package: $0.package, reason: $0.reason, blocker: $0.blocker, problem: $0.problem) }, outdatedIndex: outdatedIndex, planGroups: plan.groups)
		preview.buildBlockers = resolution.blockers
		preview.includesBuildDependents = includeBuildDependents
		
		// A prebuilt port can still depend on one that has no archive.
		let mustBuild = Set(known.values.compactMap { $0 }.filter { !$0.isPrebuilt }.map(\.name))
		let cache = ArchiveCache()
		let ports = preview.ports
		var compiles = [String: [String]]()
		DispatchQueue.concurrentPerform(iterations: ports.count) { index in
			let port = ports[index]
			let missing = MacPortsPackageChecker.dependencies(of: port, cache: cache).missing
			let names = compileList(port: port, portIsPrebuilt: !mustBuild.contains(port), dependencies: missing)
			guard !names.isEmpty else { return }
			lock.lock(); compiles[port] = names; lock.unlock()
		}
		preview.compiles = compiles
		return preview
	}
	
	/// What installing a port would compile. Dependencies that could not be checked are not counted.
	static func compileList(port: String, portIsPrebuilt: Bool, dependencies: [PlannedDependency]) -> [String] {
		(portIsPrebuilt ? [] : [port]) + dependencies.filter { $0.isPrebuilt == false }.map(\.name)
	}
	
	/// Switches the previewed formulae to MacPorts.
	///
	/// Every port is installed first, from prebuilt archives only unless `buildFromSource` allows compiling. A group of Homebrew formulae is uninstalled only after all of its ports are confirmed installed, dependents first. A failed install or removal does not stop the others. The returned status is 0 only if every group was fully switched.
	public static func executeSwitch(_ preview: SwitchPreview, buildFromSource: Bool = false, cancellation: PortCancellation? = nil, onOutput: (@Sendable (String) -> Void)? = nil) async -> ActionResult {
		await Task.detached { executeSwitchBlocking(preview, buildFromSource: buildFromSource, cancellation: cancellation, onOutput: onOutput) }.value
	}
	
	static func executeSwitchBlocking(_ preview: SwitchPreview, buildFromSource: Bool = false, cancellation: PortCancellation? = nil, backend: SwitchBackend = LiveSwitchBackend(), onOutput: (@Sendable (String) -> Void)?) -> ActionResult {
		let log = LogBuffer(forward: onOutput)
		if let problem = backend.unavailableReason { return ActionResult(status: -1, output: problem) }
		
		let ports = preview.ports
		let causes = preview.causes
		if !causes.isEmpty {
			log.add("\(preview.totals)\nNot part of this switch:\n" + causes.map { "• \($0.title): \($0.packages.map(\.package).joined(separator: ", "))" }.joined(separator: "\n") + "\n\n")
		}
		log.add("Installing \(ports.count) MacPorts port(s)\(buildFromSource ? ", compiling where there is no archive" : " from prebuilt archives")…\n")
		
		// Refreshing a stale index and installing share one administrator prompt. Installs are split into chunks to keep each command short.
		var actions = [PortAction]()
		if !preview.outdatedIndex.isEmpty { actions.append(.selfUpdate) }
		for chunk in ports.chunked(into: 100) { actions.append(.install(ports: chunk, variants: [], binaryOnly: !buildFromSource)) }
		let results = backend.runPortActions(actions, cancellation: cancellation, onOutput: { log.add($0) })
		if results.contains(where: { $0.status == Failures.promptCancelledStatus }) {
			log.add("\n\(Failures.promptCancelledMessage)\n")
			return ActionResult(status: Failures.promptCancelledStatus, output: log.text, summary: Failures.promptCancelledMessage)
		}
		var portOutput = results.map(\.output).joined(separator: "\n")
		let refreshFailed = actions.first == .selfUpdate && (results.first?.status ?? 0) != 0
		
		// `port install` gives up at the first port that fails, leaving the ones after it untried. Groups that are not at fault get their own attempt.
		if preview.planGroups.count > 1, results.contains(where: { $0.status != 0 }), cancellation?.isCancelled != true {
			let installed = backend.activePorts()
			let untried = preview.planGroups.compactMap { group -> [String]? in
				let missing = Set(group.ports.values).subtracting(installed).sorted()
				guard !missing.isEmpty, missing.allSatisfy({ Failures.reason(forPort: $0, in: portOutput) == nil }) else { return nil }
				return missing
			}
			if !untried.isEmpty {
				log.add("\nAn install failed. Trying the other \(untried.count) group(s) one at a time…\n")
				let retries = untried.flatMap { $0.chunked(into: 100) }.map { PortAction.install(ports: $0, variants: [], binaryOnly: !buildFromSource) }
				let retried = backend.runPortActions(retries, cancellation: cancellation, onOutput: { log.add($0) })
				portOutput += "\n" + retried.map(\.output).joined(separator: "\n")
			}
		}
		
		var moved = [String]()
		var kept = [(formula: String, reason: String)]()
		var failed = [HeldFormula]()
		
		func fail(_ formula: String, _ reason: String) {
			kept.append((formula, reason))
			failed.append(HeldFormula(formula: formula, reason: reason))
		}
		
		/// Why a port is missing after the install, as well as can be told.
		func installProblem(_ port: String) -> String {
			if let named = Failures.reason(forPort: port, in: portOutput) { return named }
			if !buildFromSource, let names = preview.compiles[port] { return "There is no prebuilt archive for \(Failures.list(names)), and compiling was not allowed. Use Switch and Compile." }
			if let first = Failures.errorLines(portOutput).first { return "The install stopped with: \(first)" }
			let status = results.first { $0.status != 0 }?.status
			return "MacPorts gave no error message\(status.map { " (exit \($0))" } ?? ""). See the log."
		}
		
		/// Adds an account of what moved and what stayed to the log, and returns the result.
		func finish(status: Int32, closing: String) -> ActionResult {
			var lines = [String]()
			if refreshFailed && status != 0 { lines.append("Refreshing the MacPorts index failed first, so some prebuilt archives may not have been found.") }
			if !moved.isEmpty { lines.append("Moved to MacPorts (\(moved.count)): \(moved.joined(separator: ", "))") }
			if !kept.isEmpty {
				lines.append("Still in Homebrew (\(kept.count)):")
				lines += kept.map { "• \($0.formula): \($0.reason)" }
			}
			let outcome = lines.joined(separator: "\n")
			log.add("\n\(closing)\n")
			if !outcome.isEmpty { log.add("\n\(outcome)\n") }
			// The full list is at the top of the log.
			if !causes.isEmpty {
				lines.append("Not attempted (\(preview.blocked.count)):")
				lines += causes.prefix(5).map { "• \($0.title)\($0.packages.count > 1 ? " (holds back \($0.packages.count))" : "")" }
				if causes.count > 5 { lines.append("… and \(causes.count - 5) more reasons, listed at the top of the log.") }
			}
			let summary = lines.joined(separator: "\n")
			return ActionResult(status: status, output: log.text, summary: summary.isEmpty ? closing : summary, isPartial: status != 0 && !moved.isEmpty, failedFormulae: failed)
		}
		
		/// Someone who stops a switch must be able to rely on Homebrew being left alone.
		func stopped() -> ActionResult? {
			guard cancellation?.isCancelled == true else { return nil }
			let seen = Set(moved + kept.map(\.formula))
			kept += preview.planGroups.flatMap(\.formulae).filter { !seen.contains($0) }.map { ($0, "not reached before you stopped") }
			return finish(status: 130, closing: "Stopped. Nothing more is removed from Homebrew.")
		}
		if let result = stopped() { return result }
		
		// One call tells which ports ended up installed. Nothing leaves Homebrew unless its whole group is there.
		let active = backend.activePorts()
		var completeGroups = 0
		for group in preview.planGroups {
			let missing = group.ports.values.filter { !active.contains($0) }.sorted()
			guard missing.isEmpty else {
				log.add("\nKept \(group.formulae.joined(separator: ", ")) in Homebrew: MacPorts did not install \(missing.joined(separator: ", ")).\n")
				for formula in group.formulae {
					let port = group.ports[formula] ?? formula
					if missing.contains(port) {
						fail(formula, "MacPorts did not install \(port). " + installProblem(port))
					} else {
						kept.append((formula, "moves together with \(Failures.list(missing)), which was not installed"))
					}
				}
				continue
			}
			// Homebrew refuses to remove anything an installed formula still needs, so one failure doesn't end the group. Build dependencies don't show in advance in which order the removals must go, so refused formulae are tried again after the others.
			var pending = group.formulae
			var refused = [String: BrewRefusal]()
			var broken = [(formula: String, reason: String)]()
			var removedSomething = true
			while removedSomething && !pending.isEmpty {
				removedSomething = false
				for formula in pending {
					if let result = stopped() { return result }
					
					func drop() { pending.removeAll { $0 == formula } }
					func giveUp(_ reason: String) {
						log.add("Could not remove \(formula): \(reason). Carrying on; its MacPorts copy stays installed.\n")
						broken.append((formula, reason))
						drop()
					}
					
					var versions: [String]
					do { versions = try backend.installedVersions(formula: formula) } catch {
						giveUp("Homebrew could not say whether it is installed. \(error.localizedDescription)")
						continue
					}
					guard !versions.isEmpty else {
						log.add("\(formula): already removed from Homebrew.\n")
						moved.append(formula)
						drop()
						removedSomething = true
						continue
					}
					log.add("\nRemoving \(formula) from Homebrew…\n")
					
					// With several versions installed, one `brew uninstall` removes only one of them.
					while !versions.isEmpty {
						let removal = backend.uninstall(formula: formula)
						guard removal.status == 0 else {
							if let refusal = BrewRefusal.parse(removal.output) {
								log.add("Homebrew won't remove \(formula) \(versions.joined(separator: ", ")) yet: \(refusal.reason). Carrying on.\n")
								refused[formula] = refusal
							} else {
								log.add(String(removal.output.suffix(600)) + "\n")
								giveUp(Failures.removalProblem(removal))
							}
							break
						}
						log.add(String(removal.output.suffix(600)) + "\n")
						removedSomething = true
						let left: [String]
						do { left = try backend.installedVersions(formula: formula) } catch {
							giveUp("a version was removed, but Homebrew could not say whether others remain. \(error.localizedDescription)")
							break
						}
						if left.isEmpty {
							moved.append(formula)
							refused[formula] = nil
							drop()
						} else if left.count >= versions.count {
							giveUp("Homebrew reported success, but version \(left.joined(separator: ", ")) is still installed")
							break
						} else {
							log.add("Homebrew still has \(formula) \(left.joined(separator: ", ")). Removing that too…\n")
						}
						versions = left
					}
				}
			}
			
			for item in broken { fail(item.formula, item.reason) }
			// A formula needed only by others that are staying is not itself the problem. If they all only need each other, none can be singled out.
			let staying = Set(pending + broken.map(\.formula))
			let atFault = pending.filter { formula in refused[formula]?.dependents.contains { !staying.contains($0) } ?? true }
			for formula in pending {
				let reason = refused[formula]?.reason ?? "Homebrew could not remove it"
				if atFault.contains(formula) || (atFault.isEmpty && broken.isEmpty) {
					fail(formula, reason)
				} else {
					kept.append((formula, "\(reason), which stays in Homebrew"))
				}
			}
			if pending.isEmpty && broken.isEmpty { completeGroups += 1 }
		}
		
		let done = completeGroups == preview.planGroups.count
		return finish(status: done ? 0 : 1, closing: done ? "Switched \(preview.formulaCount) package(s) to MacPorts." : "Some packages were not switched.")
	}
	
}

/// What a switch needs from the machine. Replaced in tests, so the removal logic can be checked without touching Homebrew or MacPorts.
protocol SwitchBackend {
	
	/// A message if the switch cannot run at all.
	var unavailableReason: String? { get }
	
	func runPortActions(_ actions: [PortAction], cancellation: PortCancellation?, onOutput: @escaping (String) -> Void) -> [CommandRunner.Result]
	func activePorts() -> Set<String>
	/// The versions Homebrew has installed, empty if none. Throws if Homebrew cannot tell.
	func installedVersions(formula: String) throws -> [String]
	func uninstall(formula: String) -> CommandRunner.Result
	
}

struct LiveSwitchBackend: SwitchBackend {
	
	var unavailableReason: String? {
		if !MacPortsPackageChecker.isInstalled { return "MacPorts is not installed." }
		if !HomebrewClient.isInstalled { return "Homebrew is not installed." }
		return nil
	}
	
	func runPortActions(_ actions: [PortAction], cancellation: PortCancellation?, onOutput: @escaping (String) -> Void) -> [CommandRunner.Result] {
		MacPortsPackageChecker.runBatch(actions, cancellation: cancellation, onOutput: onOutput)
	}
	
	func activePorts() -> Set<String> { MacPortsPackageChecker.activePorts() }
	func installedVersions(formula: String) throws -> [String] { try HomebrewClient.installedVersions(formula: formula) }
	func uninstall(formula: String) -> CommandRunner.Result { HomebrewClient.uninstall(formula: formula) }
	
}

/// Collects output from several threads while passing it on as it arrives.
final class LogBuffer: @unchecked Sendable {
	
	private let lock = NSLock()
	private var storage = ""
	private let forward: (@Sendable (String) -> Void)?
	
	init(forward: (@Sendable (String) -> Void)?) { self.forward = forward }
	
	func add(_ text: String) {
		lock.lock(); storage += text; lock.unlock()
		forward?(text)
	}
	
	var text: String { lock.lock(); defer { lock.unlock() }; return storage }
	
}

extension Array {
	
	/// Splits the array into consecutive pieces of at most `size` elements.
	func chunked(into size: Int) -> [[Element]] {
		guard size > 0 else { return [self] }
		return stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
	}
	
}

extension MacPortsPackageChecker {
	
	/// The MacPorts equivalent of a Homebrew formula: one with a prebuilt archive if there is one, otherwise one in the local index that would be compiled.
	static func alternative(forHomebrewFormula name: String) -> MacPortsAlternative? {
		if let found = equivalent(forHomebrewFormula: name) {
			return MacPortsAlternative(name: found.name, version: found.version)
		}
		guard isInstalled else { return nil }
		for candidate in candidates(forHomebrewFormula: name) {
			let info = MacPortsParser.parseInfo(CommandRunner.run(portPath, ["info", "--index", "--name", "--version", "--revision", candidate]).output)
			if info["name"]?.lowercased() == candidate.lowercased(), let version = info["version"] {
				return MacPortsAlternative(name: info["name"] ?? candidate, version: "\(version)_\(info["revision"] ?? "0")", isPrebuilt: false)
			}
		}
		return nil
	}
	
}
