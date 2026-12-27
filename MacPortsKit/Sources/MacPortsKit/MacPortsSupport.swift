//
//  MacPortsSupport.swift
//  MacPortsKit
//

import Foundation

/// Parsing and naming helpers for MacPorts. Pure functions, so they can be tested without MacPorts.
enum MacPortsParser {
	
	struct Outdated: Equatable {
		let name: String
		let installed: String
		let available: String
	}
	
	/// Parses `port outdated` output, lines look like `aom   3.14.1_0 < 3.15.1_0`.
	static func parseOutdated(_ output: String) -> [Outdated] {
		output.split(separator: "\n").compactMap { line in
			let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
			guard parts.count == 4, parts[2] == "<" else { return nil }
			return Outdated(name: String(parts[0]), installed: String(parts[1]), available: String(parts[3]))
		}
	}
	
	/// Returns the variants (e.g. `+quartz+x11`) of the active installation of a port from `port installed <name>` output.
	static func activeVariants(in installedOutput: String, name: String) -> String {
		for line in installedOutput.split(separator: "\n") {
			let trimmed = line.trimmingCharacters(in: .whitespaces)
			guard trimmed.hasPrefix(name + " @"), trimmed.hasSuffix("(active)") else { continue }
			let version = trimmed.dropFirst(name.count + 2).split(separator: " ").first ?? ""
			if let plus = version.firstIndex(of: "+") { return String(version[plus...]) }
			return ""
		}
		return ""
	}
	
	/// The URL of the prebuilt archive for a port version on the given system.
	static func archiveURL(name: String, version: String, variants: String, darwin: Int, arch: String) -> URL? {
		let file = "\(name)-\(version)\(variants).darwin_\(darwin).\(arch).tbz2"
		return URL(string: "https://packages.macports.org/\(name)/")?.appendingPathComponent(file)
	}
	
	/// Whether a name is safe to pass to the port command.
	static func isValidPortName(_ name: String) -> Bool {
		PortAction.isValidPortName(name)
	}
	
	/// Ports that replace a formula under a name that can't be derived from it.
	private static let renamed = [
		"aribb24": "libaribb24", "ffmpeg-full": "ffmpeg", "gnupg": "gnupg2", "gtk+": "gtk2",
		"guile": "guile-3.0", "midnight-commander": "mc", "samba": "samba4",
		"gcc": "gcc15", "gdk-pixbuf": "gdk-pixbuf2", "jpeg-xl": "libjxl", "krb5": "kerberos5",
		"sqlite": "sqlite3", "whisper.cpp": "whisper"
	]
	
	/// Formulae whose port name carries the major version, so the installed version is needed to pick it.
	private static let versionedPrefixes = ["node": "nodejs", "dotnet": "dotnet-sdk-"]
	
	static func needsInstalledVersion(_ formula: String) -> Bool { versionedPrefixes[formula] != nil }
	
	/// The MacPorts name for a formula that goes by a different one, if it is known.
	static func substitute(forHomebrewFormula name: String, installedVersion: String? = nil) -> String? {
		if let port = renamed[name] { return port }
		let parts = name.split(separator: "@", maxSplits: 1).map(String.init)
		guard let base = parts.first, let prefix = versionedPrefixes[base],
			  let major = (parts.count == 2 ? parts[1] : installedVersion)?.prefix(while: \.isNumber), !major.isEmpty else { return nil }
		return prefix + major
	}
	
	/// Whether a port was matched to a formula through the table of different names.
	static func isSubstitute(_ port: String, forHomebrewFormula name: String) -> Bool {
		if renamed[name] == port { return true }
		guard let prefix = versionedPrefixes[String(name.prefix { $0 != "@" })], port.hasPrefix(prefix) else { return false }
		return port.dropFirst(prefix.count).allSatisfy(\.isNumber)
	}
	
	/// Candidate MacPorts names for a Homebrew formula name.
	static func candidateNames(forHomebrewFormula name: String, installedVersion: String? = nil) -> [String] {
		if let port = substitute(forHomebrewFormula: name, installedVersion: installedVersion) { return [port] }
		var names = [name, name.replacingOccurrences(of: "@", with: "").replacingOccurrences(of: ".", with: ""), name.replacingOccurrences(of: "+", with: "")]
		names.append(name.replacingOccurrences(of: "@", with: "").replacingOccurrences(of: ".", with: "").replacingOccurrences(of: "+", with: ""))
		if name.hasPrefix("python-tk@") {
			names.append("py" + name.dropFirst("python-tk@".count).replacingOccurrences(of: ".", with: "") + "-tkinter")
		}
		if name == "qt" { names.append("qt6") }
		if name.hasPrefix("qt"), name != "qt" { names.append("qt6-" + name) }
		var seen = Set<String>()
		return names.filter { seen.insert($0).inserted }
	}
	
	/// Finds the newest archive for a port that works on the given system in a `packages.macports.org/<port>/` directory listing.
	///
	/// Architecture independent ports (pure Python or scripts) are published as `darwin_any.noarch` and work everywhere.
	static func newestArchiveVersion(inListing html: String, port: String, darwin: Int, arch: String) -> String? {
		let suffixes = [".darwin_\(darwin).\(arch).tbz2", ".darwin_any.noarch.tbz2"]
		let prefix = "\(port)-"
		var found = [String]()
		var rest = html[...]
		while let range = rest.range(of: "href=\"") {
			rest = rest[range.upperBound...]
			guard let end = rest.firstIndex(of: "\"") else { break }
			let file = String(rest[..<end])
			if file.hasPrefix(prefix), let suffix = suffixes.first(where: file.hasSuffix) {
				found.append(String(file.dropFirst(prefix.count).dropLast(suffix.count)))
			}
		}
		return found.sorted { $0.compare($1, options: .numeric) == .orderedAscending }.last
	}
	
	/// The URLs a prebuilt archive for a port version can have on the given system: architecture specific, or architecture independent.
	static func archiveURLs(name: String, version: String, variants: String, darwin: Int, arch: String) -> [URL] {
		let base = URL(string: "https://packages.macports.org/\(name)/")
		return ["darwin_\(darwin).\(arch)", "darwin_any.noarch"].compactMap {
			base?.appendingPathComponent("\(name)-\(version)\(variants).\($0).tbz2")
		}
	}
	
}

/// Finds outdated MacPorts ports and checks whether prebuilt archives exist for them.
enum MacPortsPackageChecker {
	
	static let portPath = "/opt/local/bin/port"
	
	static var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: portPath) }
	
	struct Report {
		var updates: [PackageUpdate]
		
		/// Whether the local port index is old, which means newer versions may be missing from the results.
		var indexIsStale: Bool
	}
	
	static func check() -> Report {
		guard isInstalled else { return Report(updates: [], indexIsStale: false) }
		
		let outdated = CommandRunner.run(portPath, ["outdated"])
		let stale = outdated.output.contains("more than two weeks old")
		let darwin = SystemInfo.darwinMajor
		let arch = SystemInfo.machine
		
		let updates = MacPortsParser.parseOutdated(outdated.output).map { entry -> PackageUpdate in
			let installed = CommandRunner.run(portPath, ["installed", entry.name]).output
			let variants = MacPortsParser.activeVariants(in: installed, name: entry.name)
			
			var state = PackageUpdate.State.wouldCompile(reason: "No prebuilt archive for this Mac yet")
			if MacPortsParser.archiveURLs(name: entry.name, version: entry.available, variants: variants, darwin: darwin, arch: arch).contains(where: Network.exists) {
				state = .prebuilt
			}
			return PackageUpdate(manager: .macPorts, name: entry.name, installedVersion: entry.installed, availableVersion: entry.available, state: state)
		}
		
		return Report(updates: updates, indexIsStale: stale)
	}
	
	/// Looks for a prebuilt MacPorts equivalent of a Homebrew formula.
	static func equivalent(forHomebrewFormula name: String) -> PackageUpdate.Alternative? {
		let darwin = SystemInfo.darwinMajor
		let arch = SystemInfo.machine
		
		for candidate in candidates(forHomebrewFormula: name) {
			guard let url = URL(string: "https://packages.macports.org/\(candidate)/"), let html = Network.get(url),
				  let version = MacPortsParser.newestArchiveVersion(inListing: html, port: candidate, darwin: darwin, arch: arch) else { continue }
			return PackageUpdate.Alternative(manager: .macPorts, name: candidate, version: version)
		}
		return nil
	}
	
	/// The names worth looking up for a formula.
	static func candidates(forHomebrewFormula name: String) -> [String] {
		let version = MacPortsParser.needsInstalledVersion(name) ? HomebrewClient.installedVersion(of: name) : nil
		return MacPortsParser.candidateNames(forHomebrewFormula: name, installedVersion: version).filter(MacPortsParser.isValidPortName)
	}
	
	/// Upgrades the given ports. By default only prebuilt archives are used (`-b`); `buildFromSource` allows compiling.
	static func upgrade(_ names: [String], buildFromSource: Bool = false, cancellation: PortCancellation? = nil, onOutput: ((String) -> Void)? = nil) -> CommandRunner.Result {
		run(.upgrade(ports: names, binaryOnly: !buildFromSource), cancellation: cancellation, onOutput: onOutput)
	}
	
	/// Installs ports. By default only prebuilt archives are used (`-b`); `buildFromSource` allows compiling.
	static func install(_ names: [String], variants: String = "", buildFromSource: Bool = false, cancellation: PortCancellation? = nil, onOutput: ((String) -> Void)? = nil) -> CommandRunner.Result {
		guard MacPortsParser.isValidVariantSelection(variants) else { return .init(status: -1, output: "Invalid variants.") }
		return run(.install(ports: names, variants: variants.split(separator: " ").map(String.init), binaryOnly: !buildFromSource), cancellation: cancellation, onOutput: onOutput)
	}
	
	static func uninstall(_ name: String) -> CommandRunner.Result {
		run(.uninstall(port: name))
	}
	
	/// Refreshes the port index.
	static func selfUpdate(cancellation: PortCancellation? = nil, onOutput: ((String) -> Void)? = nil) -> CommandRunner.Result {
		run(.selfUpdate, cancellation: cancellation, onOutput: onOutput)
	}
	
	/// Runs one privileged action.
	static func run(_ action: PortAction, cancellation: PortCancellation? = nil, onOutput: ((String) -> Void)? = nil) -> CommandRunner.Result {
		runBatch([action], cancellation: cancellation, onOutput: onOutput).first ?? .init(status: -1, output: "Nothing was run.")
	}
	
	/// Runs several privileged actions with a single administrator prompt.
	static func runBatch(_ actions: [PortAction], cancellation: PortCancellation? = nil, onOutput: ((String) -> Void)? = nil) -> [CommandRunner.Result] {
		PortPrivileges.runner.run(actions, cancellation: cancellation, onOutput: onOutput)
	}
	
	/// The ports whose local index version differs from the prebuilt archive on the server. Installing those with `-b` would fail until the index is refreshed.
	static func portsWithOutdatedIndex(_ archiveVersions: [String: String]) -> [String] {
		archiveVersions.compactMap { port, archive in
			let info = MacPortsParser.parseInfo(CommandRunner.run(portPath, ["info", "--index", "--version", "--revision", port]).output)
			guard let version = info["version"], let revision = info["revision"] else { return nil }
			return MacPortsParser.archiveMatchesIndex(archiveVersion: archive, indexVersion: version, indexRevision: revision) ? nil : port
		}.sorted()
	}
	
	/// The names of all ports that are installed and active, from a single `port installed` call.
	static func activePorts() -> Set<String> {
		Set(MacPortsParser.parseInstalled(CommandRunner.run(portPath, ["installed"]).output).filter(\.isActive).map(\.name))
	}
	
	/// Whether the port is currently installed and active.
	static func isActive(_ name: String) -> Bool {
		MacPortsParser.parseInstalled(CommandRunner.run(portPath, ["installed", name]).output).contains { $0.name == name && $0.isActive }
	}
	
	
}

/// Minimal synchronous HTTP helpers for background threads.
enum Network {
	
	/// Far more than any listing the app reads, and little enough to hold in memory.
	static let maximumBytes = 10_000_000
	
	/// The request timeout only limits silences, so this limits a response that trickles in.
	private static let session: URLSession = {
		let configuration = URLSessionConfiguration.default
		configuration.timeoutIntervalForResource = 60
		return URLSession(configuration: configuration)
	}()
	
	static func get(_ url: URL) -> String? {
		fetch(url, method: "GET").flatMap { String(data: $0, encoding: .utf8) }
	}
	
	static func exists(_ url: URL) -> Bool {
		fetch(url, method: "HEAD") != nil
	}
	
	/// The body of a successful response, or `nil` if there is none or it is over the limit.
	static func fetch(_ url: URL, method: String, limit: Int = maximumBytes, session: URLSession? = nil) -> Data? {
		var request = URLRequest(url: url, timeoutInterval: 20)
		request.httpMethod = method
		let response = BoundedResponse(limit: limit)
		let task = (session ?? self.session).dataTask(with: request)
		task.delegate = response
		task.resume()
		response.done.wait()
		return response.result
	}
	
}

/// Collects one response, and gives up on it once it grows past the limit.
private final class BoundedResponse: NSObject, URLSessionDataDelegate {
	
	let done = DispatchSemaphore(value: 0)
	private(set) var result: Data?
	private let limit: Int
	private var body = Data()
	private var isTooLarge = false
	
	init(limit: Int) { self.limit = limit }
	
	func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
		guard !isTooLarge else { return }
		if body.count + data.count > limit {
			isTooLarge = true
			body = Data()
			dataTask.cancel()
		} else {
			body.append(data)
		}
	}
	
	func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
		if error == nil, !isTooLarge, (task.response as? HTTPURLResponse)?.statusCode == 200 { result = body }
		done.signal()
	}
	
}
