//
//  MacPortsKitTests.swift
//  MacPortsKitTests
//

import XCTest
@testable import MacPortsKit

final class MacPortsKitTests: XCTestCase {
	
	
	
	
	
	
	
	// MARK: MacPorts
	
	func testParsesOutdatedOutput() {
		let output = """
		Warning: port definitions are more than two weeks old, consider updating them by running 'port selfupdate'.
		The following installed ports are outdated:
		aom                            3.14.1_0 < 3.15.1_0
		cairo                          1.18.4_2+quartz+x11 < 1.18.6_0
		"""
		XCTAssertEqual(MacPortsParser.parseOutdated(output), [
			.init(name: "aom", installed: "3.14.1_0", available: "3.15.1_0"),
			.init(name: "cairo", installed: "1.18.4_2+quartz+x11", available: "1.18.6_0")
		])
		XCTAssertEqual(MacPortsParser.parseOutdated("No installed ports are outdated."), [])
	}
	
	func testReadsActiveVariants() {
		let output = """
		The following ports are currently installed:
		  cairo @1.18.3_0 
		  cairo @1.18.4_2+quartz+x11 (active)
		"""
		XCTAssertEqual(MacPortsParser.activeVariants(in: output, name: "cairo"), "+quartz+x11")
		XCTAssertEqual(MacPortsParser.activeVariants(in: "  aom @3.14.1_0 (active)", name: "aom"), "")
	}
	
	func testBuildsArchiveURL() {
		let url = MacPortsParser.archiveURL(name: "cairo", version: "1.18.6_0", variants: "+quartz+x11", darwin: 25, arch: "x86_64")
		XCTAssertEqual(url?.absoluteString, "https://packages.macports.org/cairo/cairo-1.18.6_0+quartz+x11.darwin_25.x86_64.tbz2")
	}
	
	func testRejectsUnsafePortNames() {
		XCTAssertTrue(MacPortsParser.isValidPortName("py313-tkinter"))
		XCTAssertTrue(MacPortsParser.isValidPortName("gtk3+x11"))
		XCTAssertFalse(MacPortsParser.isValidPortName("foo; rm -rf /"))
		XCTAssertFalse(MacPortsParser.isValidPortName("-N"))
		XCTAssertFalse(MacPortsParser.isValidPortName("a b"))
	}
	
	func testMapsHomebrewNamesToPortNames() {
		XCTAssertTrue(MacPortsParser.candidateNames(forHomebrewFormula: "python@3.13").contains("python313"))
		XCTAssertTrue(MacPortsParser.candidateNames(forHomebrewFormula: "gtk+3").contains("gtk3"))
		XCTAssertTrue(MacPortsParser.candidateNames(forHomebrewFormula: "qtbase").contains("qt6-qtbase"))
		XCTAssertTrue(MacPortsParser.candidateNames(forHomebrewFormula: "python-tk@3.12").contains("py312-tkinter"))
	}
	
	func testFindsNewestArchiveInListing() {
		let html = """
		<a href="rust-1.98.0_0.darwin_25.x86_64.tbz2">a</a>
		<a href="rust-1.99.0_0.darwin_25.x86_64.tbz2">b</a>
		<a href="rust-2.0.0_0.darwin_25.arm64.tbz2">c</a>
		<a href="rust-9.0.0_0.darwin_24.x86_64.tbz2">d</a>
		<a href="rust-1.99.0_0.darwin_25.x86_64.tbz2.sig">e</a>
		"""
		XCTAssertEqual(MacPortsParser.newestArchiveVersion(inListing: html, port: "rust", darwin: 25, arch: "x86_64"), "1.99.0_0")
		XCTAssertNil(MacPortsParser.newestArchiveVersion(inListing: html, port: "rust", darwin: 27, arch: "x86_64"))
	}
	
	func testNoarchArchivesCountAsPrebuilt() {
		let html = "<a href=\"yt-dlp-2026.08.19_0+ffmpeg+python314.darwin_any.noarch.tbz2\">a</a><a href=\"yt-dlp-2026.06.09_0+python314.darwin_any.noarch.tbz2\">b</a>"
		XCTAssertEqual(MacPortsParser.newestArchiveVersion(inListing: html, port: "yt-dlp", darwin: 25, arch: "x86_64"), "2026.08.19_0+ffmpeg+python314")
	}
	
	func testChecksBothArchitectureSpecificAndNoarchURLs() {
		let urls = MacPortsParser.archiveURLs(name: "pipx", version: "1.17.2_0", variants: "+python314", darwin: 25, arch: "x86_64").map(\.lastPathComponent)
		XCTAssertEqual(urls, ["pipx-1.17.2_0+python314.darwin_25.x86_64.tbz2", "pipx-1.17.2_0+python314.darwin_any.noarch.tbz2"])
	}
	
	func testDetectsStaleIndexAgainstArchives() {
		XCTAssertFalse(MacPortsParser.archiveMatchesIndex(archiveVersion: "2.9.7_0", indexVersion: "2.9.6", indexRevision: "0"))
		XCTAssertTrue(MacPortsParser.archiveMatchesIndex(archiveVersion: "2026.08.19_0+ffmpeg+python314", indexVersion: "2026.08.19", indexRevision: "0"))
		XCTAssertFalse(MacPortsParser.archiveMatchesIndex(archiveVersion: "1.2.10_0", indexVersion: "1.2.1", indexRevision: "0"), "A longer version must not match by prefix")
		XCTAssertFalse(MacPortsParser.archiveMatchesIndex(archiveVersion: "1.25.0_1+gnutls", indexVersion: "1.25.0", indexRevision: "0"))
	}
	
	
	func testShellQuoting() {
		XCTAssertEqual(CommandRunner.shellQuote("it's"), "'it'\\''s'")
	}
	
	// MARK: MacPorts browsing
	
	func testParsesSearchLines() {
		let output = "Warning: port definitions are more than two weeks old\nwget\t1.25.0\tnet www\tinternet file retriever\nwget2\t2.2.1\tnet www\tGNU Wget2\nNo match for xyz found"
		let results = MacPortsParser.parseSearch(output)
		XCTAssertEqual(results.map(\.name), ["wget", "wget2"])
		XCTAssertEqual(results.first?.categories, ["net", "www"])
		XCTAssertEqual(results.first?.summary, "internet file retriever")
	}
	
	func testParsesInstalledOutput() {
		let output = "The following ports are currently installed:\n  aom @3.14.1_0 (active)\n  cairo @1.18.3_0\n  cairo @1.18.4_2+quartz+x11 (active)"
		let parsed = MacPortsParser.parseInstalled(output)
		XCTAssertEqual(parsed.map(\.name), ["aom", "cairo", "cairo"])
		XCTAssertEqual(parsed.filter(\.isActive).map(\.version), ["3.14.1_0", "1.18.4_2+quartz+x11"])
	}
	
	func testParsesInfo() {
		let info = MacPortsParser.parseInfo("Warning: old\nfullname: wget @1.25.0\ncategory: net, www\ndescription: internet file retriever")
		XCTAssertEqual(info["fullname"], "wget @1.25.0")
		XCTAssertEqual(info["category"], "net, www")
	}
	
	func testValidatesVariantSelections() {
		XCTAssertTrue(MacPortsParser.isValidVariantSelection(""))
		XCTAssertTrue(MacPortsParser.isValidVariantSelection("+x11 -quartz"))
		XCTAssertFalse(MacPortsParser.isValidVariantSelection("+x11; reboot"))
		XCTAssertFalse(MacPortsParser.isValidVariantSelection("x11"))
	}
	
	// MARK: Switching
	
	private func brew(_ name: String, alternative: String?) -> PackageUpdate {
		PackageUpdate(manager: .homebrew, name: name, installedVersion: "1", availableVersion: "2", state: .wouldCompile(reason: "x"),
					  alternative: alternative.map { .init(manager: .macPorts, name: $0, version: "1") })
	}
	
	private let ports = ["aom": "aom", "ffmpeg": "ffmpeg", "deno": "deno", "yt-dlp": "yt-dlp", "gh": "gh", "imagemagick": "imagemagick"]
	
	func testSwitchPullsDependentsIntoTheGroupAndOrdersThemFirst() {
		let reverse = ["aom": ["ffmpeg"], "ffmpeg": ["imagemagick"]]
		let plan = PackageSwitch.plan(selected: [brew("aom", alternative: "aom")], reverseDependencies: reverse, alternative: { self.ports[$0] })
		XCTAssertEqual(plan.groups.count, 1)
		XCTAssertEqual(plan.groups.first?.formulae, ["imagemagick", "ffmpeg", "aom"])
		XCTAssertEqual(plan.groups.first?.pulledIn, ["ffmpeg", "imagemagick"])
		XCTAssertTrue(plan.blocked.isEmpty)
	}
	
	func testSwitchBlocksGroupWhenADependentHasNoEquivalent() {
		let plan = PackageSwitch.plan(selected: [brew("deno", alternative: "deno")], reverseDependencies: ["deno": ["yt-dlp"]], alternative: { $0 == "deno" ? "deno" : nil })
		XCTAssertTrue(plan.groups.isEmpty)
		XCTAssertEqual(plan.blocked.first?.package, "deno")
		XCTAssertTrue(plan.blocked.first?.reason.contains("yt-dlp") ?? false)
	}
	
	func testSwitchRefusesOversizedGroups() {
		let reverse = ["aom": (0..<30).map { "dep\($0)" }]
		let plan = PackageSwitch.plan(selected: [brew("aom", alternative: "aom")], reverseDependencies: reverse, alternative: { $0 }, maximumGroupSize: 25)
		XCTAssertTrue(plan.groups.isEmpty)
		XCTAssertTrue(plan.blocked.first?.reason.contains("limit") ?? false)
	}
	
	func testOverlappingSelectionsMergeIntoOneGroup() {
		let plan = PackageSwitch.plan(selected: [brew("a", alternative: "a"), brew("b", alternative: "b")], reverseDependencies: ["a": ["shared"], "b": ["shared"]], alternative: { $0 })
		XCTAssertEqual(plan.groups.count, 1)
		XCTAssertEqual(Set(plan.groups[0].formulae), ["a", "b", "shared"])
		XCTAssertEqual(plan.groups[0].formulae.first, "shared")
	}
	
	func testIndependentPackagesStaySeparateGroups() {
		let plan = PackageSwitch.plan(selected: [brew("gh", alternative: "gh"), brew("deno", alternative: "deno")], reverseDependencies: [:], alternative: { self.ports[$0] })
		XCTAssertEqual(plan.groups.count, 2)
	}
	
	func testRejectsUnsafePortNameFromAlternative() {
		let plan = PackageSwitch.plan(selected: [brew("evil", alternative: "x")], reverseDependencies: [:], alternative: { _ in "x; rm -rf /" })
		XCTAssertTrue(plan.groups.isEmpty)
		XCTAssertEqual(plan.blocked.count, 1)
	}
	
	// MARK: Privileged actions
	
	func testActionsProduceExactlyTheAllowedArguments() {
		XCTAssertEqual(PortAction.selfUpdate.arguments, ["-N", "selfupdate"])
		XCTAssertEqual(PortAction.install(ports: ["wget"], variants: ["+ssl"], binaryOnly: true).arguments, ["-N", "-p", "-b", "install", "wget", "+ssl"])
		XCTAssertEqual(PortAction.install(ports: ["a", "b"], variants: [], binaryOnly: false).arguments, ["-N", "-p", "install", "a", "b"])
		XCTAssertEqual(PortAction.upgrade(ports: ["a"], binaryOnly: true).arguments, ["-N", "-b", "upgrade", "a"])
		XCTAssertEqual(PortAction.upgrade(ports: ["a"], binaryOnly: false).arguments, ["-N", "upgrade", "a"])
		XCTAssertEqual(PortAction.uninstall(port: "a").arguments, ["-N", "uninstall", "a"])
	}
	
	func testActionsRoundTripThroughArguments() {
		let actions: [PortAction] = [.selfUpdate, .install(ports: ["wget"], variants: ["+ssl", "-x11"], binaryOnly: true), .install(ports: ["a", "b"], variants: [], binaryOnly: false), .upgrade(ports: ["a", "b"], binaryOnly: true), .upgrade(ports: ["a"], binaryOnly: false), .uninstall(port: "py313-tkinter")]
		for action in actions { XCTAssertEqual(PortAction(arguments: action.arguments!), action) }
	}
	
	func testRejectsEverythingOutsideTheAllowList() {
		let rejected: [[String]] = [
			[], ["selfupdate"], ["-N"], ["-N", "sync"], ["-N", "clean", "--all", "foo"], ["-N", "-b", "upgrade"],
			["-N", "upgrade"], ["-N", "upgrade", "outdated"], ["-N", "upgrade", "a", "+x11"], ["-N", "upgrade", "-f", "a"],
			["-N", "install", "foo"], ["-N", "-p", "-b", "install"], ["-N", "-p", "-b", "install", "foo; reboot"],
			["-N", "-p", "-b", "install", "-f", "foo"], ["-N", "uninstall", "a", "b"], ["-N", "uninstall", "--follow-dependents", "a"],
			["-N", "-p", "install", "file:///tmp/evil"], ["-N", "-p", "install", "../evil"], ["-N", "-p", "-b", "install", "a", "b", "+x11"],
			["-N", "-D", "/tmp", "selfupdate"], ["-v", "-N", "selfupdate"]
		]
		for arguments in rejected { XCTAssertNil(PortAction(arguments: arguments), "\(arguments) must be rejected") }
		XCTAssertNil(PortAction.install(ports: [], variants: [], binaryOnly: true).arguments)
		XCTAssertNil(PortAction.install(ports: Array(repeating: "a", count: 201), variants: [], binaryOnly: true).arguments)
	}
	
	func testRefusesPseudoPortNames() {
		for name in ["installed", "all", "inactive", "Outdated", "leaves"] {
			XCTAssertNil(PortAction.uninstall(port: name).arguments, "\(name) would act on many ports")
			if name != "inactive" { XCTAssertNil(PortAction(arguments: ["-N", "uninstall", name]), name) }
		}
		XCTAssertEqual(PortAction.uninstallInactive.arguments, ["-N", "uninstall", "inactive"])
		XCTAssertEqual(PortAction(arguments: ["-N", "uninstall", "inactive"]), .uninstallInactive)
	}
	
	func testGroupsInstalledPorts() {
		let all = MacPortsParser.parseInstalled("  aom @3.14.1_0\n  aom @3.15.1_0 (active)\n  glib2 @2.88.3_1+x11 (active)\n  bash @5.3.15_0")
		let ports = MacPortsParser.installedPorts(all: all, requested: ["glib2"], leaves: ["glib2", "bash"])
		XCTAssertEqual(ports.map(\.name), ["aom", "bash", "glib2"])
		XCTAssertEqual(ports[0].version, "3.15.1_0")
		XCTAssertEqual(ports[0].inactiveVersions, ["3.14.1_0"])
		XCTAssertEqual(ports[2].variants, "+x11")
		XCTAssertTrue(ports[2].isRequested)
		XCTAssertFalse(ports[1].isActive, "A port with no active version is flagged")
		XCTAssertTrue(ports[1].inactiveVersions.isEmpty)
	}
	
	func testParsesDependents() {
		XCTAssertEqual(MacPortsParser.parseDependents("shared-mime-info depends on bash\nWarning: old\ngit depends on bash"), ["shared-mime-info", "git"])
		XCTAssertEqual(MacPortsParser.parseDependents("Port bash has no dependents!"), [])
	}
	
	func testParsesVariants() {
		let output = """
		wget has the variants:
		[+]gnutls: SSL support via GnuTLS
		     * conflicts with ssl
		   metalink: Metalink support
		   ssl: SSL support via OpenSSL
		     * conflicts with gnutls
		   universal: Build for multiple architectures
		"""
		let variants = MacPortsParser.parseVariants(output)
		XCTAssertEqual(variants.map(\.name), ["gnutls", "metalink", "ssl", "universal"])
		XCTAssertEqual(variants.filter(\.isDefault).map(\.name), ["gnutls"])
		XCTAssertEqual(variants[0].conflicts, ["ssl"])
		XCTAssertEqual(variants[0].description, "SSL support via GnuTLS")
		XCTAssertTrue(MacPortsParser.parseVariants("Port nosuch not found").isEmpty)
	}
	
	func testSearchRanksNameMatchesFirst() {
		let ports = [
			CatalogPort(name: "gdown", version: "1", categories: ["net"], summary: "Downloader when Curl/Wget fails"),
			CatalogPort(name: "wget2", version: "1", categories: ["net"], summary: "successor"),
			CatalogPort(name: "libwget", version: "1", categories: ["devel"], summary: "library"),
			CatalogPort(name: "wget", version: "1", categories: ["net", "www"], summary: "retriever")
		]
		XCTAssertEqual(Catalog.search("wget", in: ports).map(\.name), ["wget", "wget2", "libwget", "gdown"])
		XCTAssertEqual(Catalog.search("WGET", in: ports, category: "devel").map(\.name), ["libwget"])
		XCTAssertEqual(Catalog.search("", in: ports, category: "www").map(\.name), ["wget"])
		XCTAssertEqual(Catalog.search("wget", in: ports, limit: 2).count, 2)
		XCTAssertEqual(Catalog.categories(in: ports).first?.name, "net")
	}
	
	private let wgetVariants = [
		PortVariant(name: "gnutls", description: "", isDefault: true, conflicts: ["ssl"]),
		PortVariant(name: "metalink", description: "", isDefault: false, conflicts: []),
		PortVariant(name: "ssl", description: "", isDefault: false, conflicts: ["gnutls"]),
		PortVariant(name: "universal", description: "", isDefault: false, conflicts: [])
	]
	
	func testVariantSelectionStartsAtDefaults() {
		let selection = VariantSelection(variants: wgetVariants)
		XCTAssertTrue(selection.isDefault)
		XCTAssertEqual(selection.arguments, [])
		XCTAssertEqual(selection.archiveSuffix, "+gnutls")
	}
	
	func testEnablingAVariantTurnsOffItsConflicts() {
		var selection = VariantSelection(variants: wgetVariants)
		selection.set("ssl", enabled: true)
		XCTAssertFalse(selection.isEnabled("gnutls"))
		XCTAssertEqual(selection.arguments, ["-gnutls", "+ssl"])
		XCTAssertEqual(selection.archiveSuffix, "+ssl")
		selection.set("metalink", enabled: true)
		XCTAssertEqual(selection.archiveSuffix, "+metalink+ssl", "Archive names list variants alphabetically")
		selection.set("gnutls", enabled: true)
		XCTAssertFalse(selection.isEnabled("ssl"), "Conflicts work in both directions")
	}
	
	func testVariantArgumentsAreAlwaysValidForTheHelper() {
		var selection = VariantSelection(variants: wgetVariants)
		selection.set("ssl", enabled: true)
		selection.set("universal", enabled: true)
		XCTAssertNotNil(PortAction.install(ports: ["wget"], variants: selection.arguments, binaryOnly: true).arguments)
		selection.set("nonexistent", enabled: true)
		XCTAssertFalse(selection.isEnabled("nonexistent"))
	}
	
	func testParsesDependencyTree() {
		let output = "The following ports are dependencies of wget @1.25.0_1:\n  gettext-runtime\n    libiconv\n  libidn2\n    libiconv\n  zlib"
		XCTAssertEqual(MacPortsParser.parseDependencyTree(output), ["gettext-runtime", "libiconv", "libidn2", "zlib"])
	}
	
	func testParsesDirectDependencies() {
		let output = "Full Name: wget @1.25.0_1+ssl\nExtract Dependencies: lzip\nBuild Dependencies:   gettext, perl5.34\nLibrary Dependencies: gettext-runtime, zlib, openssl3\nRuntime Dependencies: ca-certs\nTest Dependencies:    p5.34-io-socket-ssl"
		XCTAssertEqual(MacPortsParser.parseDirectDependencies(output), ["gettext-runtime", "zlib", "openssl3", "ca-certs"])
	}
	
	func testParsesInfoBlocks() {
		let blocks = MacPortsParser.parseInfoBlocks("name: a\nversion: 1\nrevision: 0\n--\nname: b\nversion: 2\nrevision: 1")
		XCTAssertEqual(blocks.map { $0["name"] }, ["a", "b"])
		XCTAssertEqual(blocks[1]["revision"], "1")
	}
	
	func testInstallPlanKnowsWhatWouldCompile() {
		let missing = [PlannedDependency(name: "a", version: "1_0", isPrebuilt: true), PlannedDependency(name: "b", version: "1_0", isPrebuilt: false)]
		let plan = InstallPlan(port: "x", prebuilt: .available(version: "1_0"), missingDependencies: missing, installedDependencies: 3)
		XCTAssertEqual(plan.wouldCompile, ["b"])
		XCTAssertFalse(plan.canInstallPrebuilt)
		let good = InstallPlan(port: "x", prebuilt: .available(version: "1_0"), missingDependencies: [missing[0]], installedDependencies: 3)
		XCTAssertTrue(good.canInstallPrebuilt)
		XCTAssertEqual(InstallPlan(port: "x", prebuilt: .unavailable, missingDependencies: [], installedDependencies: 0).wouldCompile, ["x"])
	}
	
	func testSplitsBatchedOutputIntoPerStepResults() {
		let output = "Selfupdate ok\n@@PORT-EXIT:0\nInstalling\nfailed\n@@PORT-EXIT:1\n"
		let results = PromptingPortRunner.splitResults(output, expected: 2, fallbackStatus: 0)
		XCTAssertEqual(results.map(\.status), [0, 1])
		XCTAssertEqual(results[1].output, "Installing\nfailed")
	}
	
	func testCancelledPromptMarksAllStepsAsNotRun() {
		let results = PromptingPortRunner.splitResults("execution error: User canceled. (-128)", expected: 2, fallbackStatus: 1)
		XCTAssertEqual(results.count, 2)
		XCTAssertTrue(results.allSatisfy { $0.status != 0 })
	}
	
	// MARK: Helper
	
	func testHelperRequirementNeedsATeamIdentifier() {
		XCTAssertNil(HelperConstants.requirement(identifier: "com.otstechs.macportsui", teamIdentifier: nil))
		XCTAssertNil(HelperConstants.requirement(identifier: "com.otstechs.macportsui", teamIdentifier: ""))
		XCTAssertNil(HelperConstants.requirement(identifier: "com.otstechs.macportsui", teamIdentifier: "abc\" or anchor apple"), "A team identifier must not be able to inject requirement syntax")
		let text = HelperConstants.requirement(identifier: "com.otstechs.macportsui", teamIdentifier: "ABCDE12345")
		XCTAssertEqual(text?.hasPrefix("anchor apple generic and identifier \"com.otstechs.macportsui\" and certificate leaf[subject.OU] = \"ABCDE12345\" and "), true)
	}
	
	func testHelperRequirementRefusesEntitlementsThatLetOtherCodeIn() throws {
		let text = try XCTUnwrap(HelperConstants.requirement(identifier: "com.otstechs.macportsui", teamIdentifier: "ABCDE12345", minimumBuild: "7"))
		for entitlement in ["com.apple.security.get-task-allow", "com.apple.security.cs.allow-dyld-environment-variables", "com.apple.security.cs.disable-library-validation"] {
			XCTAssertTrue(text.contains("!(entitlement[\"\(entitlement)\"] exists)"), entitlement)
		}
	}
	
	func testHelperIsOnlyOfferedWhereItsLaunchConstraintIsEnforced() {
		XCTAssertFalse(HelperConstants.isSupported(OperatingSystemVersion(majorVersion: 13, minorVersion: 7, patchVersion: 0)))
		XCTAssertTrue(HelperConstants.isSupported(OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)))
		XCTAssertTrue(HelperConstants.isSupported(OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)))
	}
	
	func testPortNamesCannotBeExpressionsOrEndInALineBreak() {
		for name in ["not", "and", "or", "NOT", "installed\n", "zlib\n", "zlib\r\n", "zlib\r", "zlib\u{2028}", "all\n"] {
			XCTAssertFalse(PortAction.isValidPortName(name), name.debugDescription)
			XCTAssertNil(PortAction(arguments: ["-N", "uninstall", name]), name.debugDescription)
		}
		for variant in ["+universal\n", "-x11\r\n", "+a\u{2028}"] {
			XCTAssertFalse(PortAction.isValidVariant(variant), variant.debugDescription)
		}
		XCTAssertFalse(MacPortsParser.isValidVariantSelection("+x11\n+universal"))
		XCTAssertTrue(PortAction.isValidPortName("nodejs22"))
		XCTAssertTrue(PortAction.isValidPortName("orc"))
	}
	
	func testHelperRequirementCanAskForAMinimumBuild() throws {
		let text = try XCTUnwrap(HelperConstants.requirement(identifier: "com.otstechs.macportsui", teamIdentifier: "ABCDE12345", minimumBuild: "7"))
		XCTAssertTrue(text.hasSuffix(" and info[CFBundleVersion] >= \"7\""))
		var requirement: SecRequirement?
		XCTAssertEqual(SecRequirementCreateWithString(text as CFString, [], &requirement), errSecSuccess)
	}
	
	func testTheAppBeingBuiltMeetsTheMinimumBuild() throws {
		let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardizedFileURL
		let script = try String(contentsOf: root.appendingPathComponent("scripts/make-app.sh"), encoding: .utf8)
		let line = try XCTUnwrap(script.split(separator: "\n").first { $0.hasPrefix("BUILD=") })
		let build = try XCTUnwrap(Int(line.split(separator: "\"")[1]))
		XCTAssertGreaterThanOrEqual(build, try XCTUnwrap(Int(HelperConstants.minimumAppBuild)))
	}
	
	func testOnlyAdministratorsCount() {
		XCTAssertTrue(UserAccounts.isAdministrator(0))
		XCTAssertFalse(UserAccounts.isAdministrator(uid_t(bitPattern: -2)), "nobody is not an administrator")
		XCTAssertFalse(UserAccounts.isAdministrator(987_654), "an account that does not exist")
	}
	
	func testOutputIsCollectedWhenTheCommandEnds() throws {
		let pipe = Pipe()
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/bin/echo")
		process.arguments = ["hello"]
		process.standardOutput = pipe
		try process.run()
		let collector = PipeCollector(pipe) { _ in }
		process.waitUntilExit()
		XCTAssertEqual(String(decoding: collector.finish(timeout: 10), as: UTF8.self), "hello\n")
	}
	
	func testAStrayProcessHoldingThePipeDoesNotBlock() throws {
		let pipe = Pipe()
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/bin/sh")
		process.arguments = ["-c", "echo hello; /bin/sleep 5 &"]
		process.standardOutput = pipe
		try process.run()
		let collector = PipeCollector(pipe) { _ in }
		process.waitUntilExit()
		let start = Date()
		XCTAssertEqual(String(decoding: collector.finish(timeout: 0.5), as: UTF8.self), "hello\n")
		XCTAssertLessThan(Date().timeIntervalSince(start), 3)
	}
	
	func testResponsesOverTheLimitAreDropped() throws {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.protocolClasses = [StubServer.self]
		let session = URLSession(configuration: configuration)
		let url = try XCTUnwrap(URL(string: "https://example.invalid/100"))
		XCTAssertEqual(Network.fetch(url, method: "GET", limit: 100, session: session)?.count, 100)
		XCTAssertNil(Network.fetch(url, method: "GET", limit: 99, session: session))
		XCTAssertNil(Network.fetch(try XCTUnwrap(URL(string: "https://example.invalid/missing")), method: "GET", session: session))
	}
	
	func testHelperIsUnavailableInUnsignedBuilds() {
		guard case .unavailable = PrivilegedHelper.status else { return XCTFail("The test host has no embedded helper") }
	}
	
	func testRunnerFallsBackToPromptWithoutHelper() {
		XCTAssertTrue(PortPrivileges.runner is PromptingPortRunner)
	}
	
	// MARK: Version relations
	
	func testComparesPackageVersions() {
		XCTAssertEqual(PackageVersions.relation(of: "3.31.12_0", to: "4.4.4"), .older)
		XCTAssertEqual(PackageVersions.relation(of: "6.2.4_0+openssl", to: "6.2.2"), .newer)
		XCTAssertEqual(PackageVersions.relation(of: "1.25.0_1+gnutls", to: "1.25.0_2"), .same)
		XCTAssertEqual(PackageVersions.relation(of: "1.10.0", to: "1.9.0"), .newer, "Numbers compare numerically")
		XCTAssertEqual(PackageVersions.relation(of: "2026.08.19_0+ffmpeg", to: "2026.8.19"), .same)
		XCTAssertEqual(PackageVersions.base("1.25.0_1+gnutls"), "1.25.0")
	}
	
	func testLargeChainsWithinTheLimitAreSwitched() {
		let reverse = ["xz": (0..<87).map { "dep\($0)" }]
		let plan = PackageSwitch.plan(selected: [brew("xz", alternative: "xz")], reverseDependencies: reverse, alternative: { $0 })
		XCTAssertEqual(plan.groups.first?.formulae.count, 88)
		XCTAssertEqual(plan.groups.first?.formulae.last, "xz", "The selected formula is removed last")
	}
	
	func testOneUnswitchablePackageDoesNotBlockTheOthers() {
		let reverse = ["bad": ["blocker"], "good": ["leaf"]]
		let plan = PackageSwitch.plan(selected: [brew("bad", alternative: "bad"), brew("good", alternative: "good")], reverseDependencies: reverse, alternative: { $0 == "blocker" ? nil : $0 })
		XCTAssertEqual(plan.groups.count, 1)
		XCTAssertEqual(Set(plan.groups[0].formulae), ["good", "leaf"])
		XCTAssertEqual(plan.blocked.map(\.package), ["bad"])
		XCTAssertTrue(plan.blocked[0].reason.contains("blocker"))
	}
	
	func testSharedDependentsOfSwitchablePackagesFormOneGroupEvenWhenAnotherPackageIsBlocked() {
		let reverse = ["a": ["shared"], "b": ["shared"], "c": ["nope"]]
		let plan = PackageSwitch.plan(selected: [brew("a", alternative: "a"), brew("b", alternative: "b"), brew("c", alternative: "c")], reverseDependencies: reverse, alternative: { $0 == "nope" ? nil : $0 })
		XCTAssertEqual(plan.groups.count, 1)
		XCTAssertEqual(Set(plan.groups[0].formulae), ["a", "b", "shared"])
		XCTAssertEqual(plan.blocked.map(\.package), ["c"])
	}
	
	func testMergedChainsOverTheLimitAreBlockedTogether() {
		let reverse = ["a": (0..<20).map { "x\($0)" }, "b": (10..<30).map { "x\($0)" }]
		let plan = PackageSwitch.plan(selected: [brew("a", alternative: "a"), brew("b", alternative: "b")], reverseDependencies: reverse, alternative: { $0 }, maximumGroupSize: 25)
		XCTAssertTrue(plan.groups.isEmpty)
		XCTAssertEqual(Set(plan.blocked.map(\.package)), ["a", "b"])
	}
	
	func testLooksUpEachEquivalentOnlyOnce() {
		var lookups = [String: Int]()
		let reverse = ["a": ["shared"], "b": ["shared"]]
		_ = PackageSwitch.plan(selected: [brew("a", alternative: "a"), brew("b", alternative: "b")], reverseDependencies: reverse, alternative: { lookups[$0, default: 0] += 1; return $0 })
		XCTAssertTrue(lookups.values.allSatisfy { $0 == 1 }, "\(lookups)")
	}
	
	// MARK: Homebrew
	
	func testIntelMacOS26IgnoresArmOnlyBottles() {
		let files: Set<String> = ["arm64_tahoe", "arm64_sequoia", "arm64_linux", "x86_64_linux"]
		XCTAssertFalse(HomebrewBottles.hasBottle(files: files, arm64: false, macOSMajor: 26))
	}
	
	func testIntelFallsBackToOlderMacOSBottle() {
		XCTAssertTrue(HomebrewBottles.hasBottle(files: ["sonoma"], arm64: false, macOSMajor: 26))
		XCTAssertFalse(HomebrewBottles.hasBottle(files: ["tahoe"], arm64: false, macOSMajor: 15), "A newer macOS bottle must not be used")
		XCTAssertTrue(HomebrewBottles.hasBottle(files: ["all"], arm64: false, macOSMajor: 26))
	}
	
	func testAppleSiliconUsesArmBottles() {
		XCTAssertTrue(HomebrewBottles.hasBottle(files: ["arm64_tahoe"], arm64: true, macOSMajor: 26))
		XCTAssertFalse(HomebrewBottles.hasBottle(files: ["tahoe"], arm64: true, macOSMajor: 26))
	}
	
	func testUninstallNeverAutoremovesOtherFormulae() {
		XCTAssertEqual(HomebrewClient.uninstallEnvironment["HOMEBREW_NO_AUTOREMOVE"], "1")
	}
	
	func testBuildsReverseDependenciesFromBrewJSON() {
		let json = """
		{"formulae":[
		 {"name":"aom","installed":[{"runtime_dependencies":[]}]},
		 {"name":"ffmpeg","installed":[{"runtime_dependencies":[{"full_name":"aom"},{"full_name":"x265"}]}]},
		 {"name":"yt-dlp","installed":[{"runtime_dependencies":[{"full_name":"deno"}]}]}
		]}
		"""
		let reverse = HomebrewClient.reverseDependencies(fromInfoJSON: json)
		XCTAssertEqual(reverse["aom"], ["ffmpeg"])
		XCTAssertEqual(reverse["deno"], ["yt-dlp"])
	}
	
	func testReadsBrewJSONAfterWarnings() {
		XCTAssertNotNil(HomebrewClient.json("Warning: something\n{\"formulae\": []}"))
		XCTAssertNil(HomebrewClient.json("no json here"))
	}
	
	func testChunksArrays() {
		XCTAssertEqual([1, 2, 3, 4, 5].chunked(into: 2), [[1, 2], [3, 4], [5]])
		XCTAssertEqual([Int]().chunked(into: 3), [])
	}
	
	func testLogBufferCollectsAndForwardsOutput() {
		let forwarded = ForwardedBox()
		let buffer = LogBuffer(forward: { forwarded.add($0) })
		buffer.add("a")
		buffer.add("b")
		XCTAssertEqual(buffer.text, "ab")
		XCTAssertEqual(forwarded.items, ["a", "b"])
	}
	
}

private final class ForwardedBox: @unchecked Sendable {
	private let lock = NSLock()
	private var storage = [String]()
	func add(_ text: String) { lock.lock(); storage.append(text); lock.unlock() }
	var items: [String] { lock.lock(); defer { lock.unlock() }; return storage }
}

// MARK: - Switch execution

/// A pretend machine: ports become active when installed, and formulae can be made to fail on removal.
private final class FakeBackend: SwitchBackend, @unchecked Sendable {
	var unavailableReason: String?
	var installable: Set<String>
	var failingRemovals = Set<String>()
	/// For a formula, those that need it. Like Homebrew, it is refused while any of them is installed.
	var neededBy = [String: [String]]()
	/// A port that makes `port install` give up, leaving the ports after it uninstalled.
	var brokenPort: String?
	private(set) var batches = [[PortAction]]()
	var alreadyGone = Set<String>()
	private(set) var actions = [PortAction]()
	private(set) var removed = [String]()
	private var active = Set<String>()
	
	init(installable: Set<String>) { self.installable = installable }
	
	var whileInstalling: (() -> Void)?
	
	var portResult = CommandRunner.Result(status: 0, output: "port output\n")
	
	func runPortActions(_ actions: [PortAction], cancellation: PortCancellation?, onOutput: @escaping (String) -> Void) -> [CommandRunner.Result] {
		self.actions = actions
		batches.append(actions)
		whileInstalling?()
		var result = portResult
		for case .install(let ports, _, _) in actions {
			for port in ports {
				if port == brokenPort {
					result = .init(status: 1, output: "Error: Failed to build \(port): command execution failed")
					break
				}
				if installable.contains(port) { active.insert(port) }
			}
		}
		onOutput(result.output)
		return [result]
	}
	
	func activePorts() -> Set<String> { active }
	/// Formulae with more than one version installed.
	var versions = [String: [String]]()
	var cannotList = Set<String>()
	var silentlyKeeps = Set<String>()
	
	func isInstalled(formula: String) -> Bool { !((try? installedVersions(formula: formula)) ?? ["?"]).isEmpty }
	
	func installedVersions(formula: String) throws -> [String] {
		if cannotList.contains(formula) { throw HomebrewProblem(message: "Error: brew is busy") }
		if alreadyGone.contains(formula) || removed.contains(formula) { return [] }
		return versions[formula] ?? ["1.0"]
	}
	
	func uninstall(formula: String) -> CommandRunner.Result {
		if failingRemovals.contains(formula) { return .init(status: 1, output: "Error: \(formula) is required by something") }
		let needing = (neededBy[formula] ?? []).filter(isInstalled(formula:))
		if !needing.isEmpty {
			return .init(status: 1, output: "Error: Refusing to uninstall /usr/local/Cellar/\(formula)/1.0\nbecause it is required to build \(Failures.list(needing)), which are currently installed.")
		}
		if silentlyKeeps.contains(formula) { return .init(status: 0, output: "") }
		if let installed = versions[formula], installed.count > 1 {
			versions[formula] = Array(installed.dropLast())
			return .init(status: 0, output: "Uninstalled one version of \(formula)")
		}
		removed.append(formula)
		return .init(status: 0, output: "Uninstalled \(formula)")
	}
}

final class SubstituteTests: XCTestCase {
	
	func testFormulaeWithOtherNamesInMacPorts() {
		XCTAssertEqual(MacPortsParser.candidateNames(forHomebrewFormula: "ffmpeg-full"), ["ffmpeg"])
		XCTAssertEqual(MacPortsParser.candidateNames(forHomebrewFormula: "gtk+"), ["gtk2"])
		XCTAssertEqual(MacPortsParser.candidateNames(forHomebrewFormula: "node", installedVersion: "26.8.2"), ["nodejs26"])
		XCTAssertEqual(MacPortsParser.candidateNames(forHomebrewFormula: "node@22"), ["nodejs22"])
		XCTAssertEqual(MacPortsParser.candidateNames(forHomebrewFormula: "dotnet", installedVersion: "10.0.400"), ["dotnet-sdk-10"])
		XCTAssertNil(MacPortsParser.substitute(forHomebrewFormula: "node"), "Without a version there is nothing to pick")
		XCTAssertEqual(MacPortsParser.candidateNames(forHomebrewFormula: "jpeg-xl"), ["libjxl"])
		XCTAssertEqual(MacPortsParser.candidateNames(forHomebrewFormula: "whisper.cpp"), ["whisper"])
		XCTAssertNil(MacPortsParser.substitute(forHomebrewFormula: "zstd"))
		XCTAssertTrue(MacPortsParser.isSubstitute("nodejs26", forHomebrewFormula: "node"))
		XCTAssertFalse(MacPortsParser.isSubstitute("zstd", forHomebrewFormula: "zstd"))
	}
	
	func testBlockedFormulaeAreGroupedByCauseAndRecorded() {
		let updates = ["a", "b", "c", "d"].map { PackageUpdate(manager: .homebrew, name: $0, installedVersion: "1", availableVersion: "2", state: .wouldCompile(reason: "")) }
		let plan = PackageSwitch.plan(selected: updates, reverseDependencies: ["a": ["x"], "b": ["x"]], alternative: { $0 == "x" || $0 == "c" ? nil : $0 })
		let blocked = plan.blocked.map { SwitchPreview.Blocked(package: $0.package, reason: $0.reason, blocker: $0.blocker, problem: $0.problem) }
		let preview = SwitchPreview(groups: [[.init(formula: "d", port: "d", portVersion: nil, installedVersion: nil, isOlder: false, isPulledIn: false)]],
									blocked: blocked, outdatedIndex: [], planGroups: plan.groups)
		XCTAssertEqual(preview.causes.map(\.title), ["x has no MacPorts equivalent", "c has no MacPorts equivalent"])
		XCTAssertEqual(preview.causes.first?.packages.map(\.package), ["a", "b"])
		XCTAssertEqual(preview.totals, "4 selected: 1 can move, 3 stay in Homebrew.")
		let result = HomebrewClient.executeSwitchBlocking(preview, backend: FakeBackend(installable: ["d"]), onOutput: nil)
		XCTAssertEqual(result.status, 0)
		XCTAssertTrue(result.output.contains("x has no MacPorts equivalent: a, b"))
		XCTAssertTrue(result.summary?.contains("Not attempted (3):") == true)
	}
	
}

final class SwitchExecutionTests: XCTestCase {
	
	private func preview(_ groups: [[String]], outdatedIndex: [String] = []) -> SwitchPreview {
		let planGroups = groups.map { PackageSwitch.Group(formulae: $0, ports: Dictionary(uniqueKeysWithValues: $0.map { ($0, $0) }), pulledIn: []) }
		return SwitchPreview(groups: groups.map { $0.map { .init(formula: $0, port: $0, portVersion: nil, installedVersion: nil, isOlder: false, isPulledIn: false) } },
							 blocked: [], outdatedIndex: outdatedIndex, planGroups: planGroups)
	}
	
	func testRemovesFormulaeDependentsFirstOnceEveryPortIsInstalled() {
		let backend = FakeBackend(installable: ["a", "b", "c"])
		let result = HomebrewClient.executeSwitchBlocking(preview([["c", "b", "a"]]), backend: backend, onOutput: nil)
		XCTAssertEqual(result.status, 0)
		XCTAssertEqual(backend.removed, ["c", "b", "a"])
		XCTAssertTrue(result.output.contains("Switched 3 package(s)"))
	}
	
	func testKeepsAWholeGroupInHomebrewWhenAnyPortIsMissing() {
		let backend = FakeBackend(installable: ["a", "b"])
		let result = HomebrewClient.executeSwitchBlocking(preview([["c", "b", "a"], ["x"]]), backend: backend, onOutput: nil)
		XCTAssertEqual(backend.removed, [], "Nothing is removed from a group that is not fully installed")
		XCTAssertEqual(result.status, 1)
		XCTAssertTrue(result.output.contains("MacPorts did not install c") && result.output.contains("MacPorts did not install x"))
	}
	
	func testAFailedRemovalDoesNotStopTheOthers() {
		let backend = FakeBackend(installable: ["a", "b", "c", "x"])
		backend.failingRemovals = ["b"]
		backend.neededBy = ["a": ["b"]]
		let result = HomebrewClient.executeSwitchBlocking(preview([["b", "a", "c"], ["x"]]), backend: backend, onOutput: nil)
		XCTAssertEqual(backend.removed, ["c", "x"], "a stays because b needs it; everything else moves")
		XCTAssertEqual(result.status, 1)
		XCTAssertTrue(result.isPartial)
		XCTAssertEqual(result.failedFormulae.map(\.formula), ["b"])
	}
	
	func testARefusedFormulaIsRetriedAfterTheOneThatNeedsIt() {
		let backend = FakeBackend(installable: ["a", "b", "c"])
		backend.neededBy = ["a": ["b"], "b": ["c"]]
		let result = HomebrewClient.executeSwitchBlocking(preview([["a", "b", "c"]]), backend: backend, onOutput: nil)
		XCTAssertEqual(backend.removed, ["c", "b", "a"])
		XCTAssertEqual(result.status, 0)
		XCTAssertEqual(result.failedFormulae, [])
	}
	
	func testOnlyTheFormulaNeededFromOutsideIsAtFault() {
		let backend = FakeBackend(installable: ["a", "b", "c"])
		backend.neededBy = ["a": ["b"], "b": ["outsider"]]
		let result = HomebrewClient.executeSwitchBlocking(preview([["a", "b", "c"]]), backend: backend, onOutput: nil)
		XCTAssertEqual(backend.removed, ["c"])
		XCTAssertEqual(result.failedFormulae.map(\.formula), ["b"])
		XCTAssertTrue(result.output.contains("a: needed to build b, which stays in Homebrew"))
	}
	
	func testABrokenInstallDoesNotBlockLaterGroups() {
		let backend = FakeBackend(installable: ["a", "x", "y"])
		backend.brokenPort = "m"
		let result = HomebrewClient.executeSwitchBlocking(preview([["a"], ["m"], ["x"], ["y"]]), backend: backend, onOutput: nil)
		XCTAssertEqual(backend.removed, ["a", "x", "y"])
		XCTAssertEqual(backend.batches.count, 2)
		XCTAssertEqual(backend.batches[1].count, 2, "Each remaining group is tried on its own; the broken one is not repeated")
		XCTAssertEqual(result.failedFormulae.map(\.formula), ["m"])
	}
	
	func testEveryInstalledVersionIsRemovedBeforeAFormulaCountsAsMoved() {
		let backend = FakeBackend(installable: ["node", "libuv"])
		backend.versions = ["node": ["26.7.0", "26.8.2"]]
		backend.neededBy = ["libuv": ["node"]]
		let result = HomebrewClient.executeSwitchBlocking(preview([["libuv", "node"]]), backend: backend, onOutput: nil)
		XCTAssertEqual(backend.removed, ["node", "libuv"])
		XCTAssertEqual(result.status, 0)
		XCTAssertTrue(result.output.contains("Homebrew still has node 26.7.0. Removing that too"))
	}
	
	func testAVersionThatWillNotGoIsExplained() {
		let backend = FakeBackend(installable: ["a", "b"])
		backend.silentlyKeeps = ["a"]
		backend.cannotList = ["b"]
		let result = HomebrewClient.executeSwitchBlocking(preview([["a", "b"]]), backend: backend, onOutput: nil)
		XCTAssertNotEqual(result.status, 0)
		XCTAssertEqual(backend.removed, [])
		XCTAssertTrue(result.summary?.contains("a: Homebrew reported success, but version 1.0 is still installed") == true)
		XCTAssertTrue(result.summary?.contains("b: Homebrew could not say whether it is installed. Error: brew is busy") == true)
	}
	
	func testEveryFailureHasAReason() throws {
		XCTAssertEqual(Failures.removalProblem(.init(status: 2, output: "")), "brew exited with status 2 and printed nothing")
		XCTAssertEqual(Failures.removalProblem(.init(status: 1, output: "x\nPermission denied\n")), "Homebrew said: Permission denied")
		XCTAssertEqual(try HomebrewClient.parseVersions(of: "node", result: .init(status: 0, output: "node 26.7.0 26.8.2\n")), ["26.7.0", "26.8.2"])
		XCTAssertEqual(try HomebrewClient.parseVersions(of: "node", result: .init(status: 1, output: "")), [])
		XCTAssertThrowsError(try HomebrewClient.parseVersions(of: "node", result: .init(status: 1, output: "Error: locked")))
		
		let result = HomebrewClient.executeSwitchBlocking(preview([["m"]]), backend: FakeBackend(installable: []), onOutput: nil)
		XCTAssertTrue(result.summary?.contains("MacPorts did not install m. MacPorts gave no error message") == true)
	}
	
	func testAFormulaAlreadyRemovedIsSkipped() {
		let backend = FakeBackend(installable: ["a", "b"])
		backend.alreadyGone = ["b"]
		let result = HomebrewClient.executeSwitchBlocking(preview([["b", "a"]]), backend: backend, onOutput: nil)
		XCTAssertEqual(backend.removed, ["a"])
		XCTAssertEqual(result.status, 0)
		XCTAssertTrue(result.output.contains("b: already removed"))
	}
	
	func testStaleIndexIsRefreshedFirstAndInstallsAreOnlyPrebuilt() {
		let names = (0..<250).map { "p\($0)" }
		let backend = FakeBackend(installable: Set(names))
		_ = HomebrewClient.executeSwitchBlocking(preview([names], outdatedIndex: ["p1"]), backend: backend, onOutput: nil)
		XCTAssertEqual(backend.actions.first, .selfUpdate)
		let installs = backend.actions.compactMap { action -> (ports: [String], binaryOnly: Bool)? in
			if case .install(let ports, _, let binaryOnly) = action { return (ports, binaryOnly) }
			return nil
		}
		XCTAssertEqual(installs.map(\.ports.count), [100, 100, 50])
		XCTAssertTrue(installs.allSatisfy(\.binaryOnly), "A switch never compiles")
		XCTAssertTrue(backend.actions.allSatisfy { $0.arguments != nil }, "Every action is one the helper accepts")
	}
	
	func testNothingHappensWhenAToolIsMissing() {
		let backend = FakeBackend(installable: ["a"])
		backend.unavailableReason = "Homebrew is not installed."
		let result = HomebrewClient.executeSwitchBlocking(preview([["a"]]), backend: backend, onOutput: nil)
		XCTAssertEqual(result.status, -1)
		XCTAssertTrue(backend.actions.isEmpty)
		XCTAssertTrue(backend.removed.isEmpty)
	}
	
	func testASwitchCompilesOnlyWhenAskedTo() {
		let backend = FakeBackend(installable: ["a"])
		_ = HomebrewClient.executeSwitchBlocking(preview([["a"]]), buildFromSource: true, backend: backend, onOutput: nil)
		XCTAssertEqual(backend.actions, [.install(ports: ["a"], variants: [], binaryOnly: false)])
		XCTAssertEqual(backend.removed, ["a"])
	}
	
	func testStoppingASwitchLeavesHomebrewAlone() {
		let backend = FakeBackend(installable: ["a", "b"])
		let cancellation = PortCancellation()
		backend.whileInstalling = { cancellation.cancel() }
		let result = HomebrewClient.executeSwitchBlocking(preview([["a"], ["b"]]), cancellation: cancellation, backend: backend, onOutput: nil)
		XCTAssertEqual(backend.removed, [], "Even ports that finished installing keep their formula")
		XCTAssertNotEqual(result.status, 0)
		XCTAssertTrue(result.output.contains("Stopped."))
	}
	
	func testCountsTheGroupsThatNeedNoCompiling() {
		var plan = preview([["a"], ["b"]])
		XCTAssertEqual(plan.prebuiltGroupCount, 2)
		plan.compiles = ["b": ["b", "lib"]]
		XCTAssertEqual(plan.prebuiltGroupCount, 1)
		XCTAssertEqual(plan.wouldCompile, ["b", "lib"])
	}
	
	func testCompileListHasThePortAndDependenciesWithoutArchives() {
		let dependencies = [PlannedDependency(name: "x", version: "1", isPrebuilt: false), PlannedDependency(name: "y", version: "1", isPrebuilt: true), PlannedDependency(name: "z", version: "1", isPrebuilt: nil)]
		XCTAssertEqual(HomebrewClient.compileList(port: "p", portIsPrebuilt: true, dependencies: dependencies), ["x"])
		XCTAssertEqual(HomebrewClient.compileList(port: "p", portIsPrebuilt: false, dependencies: []), ["p"])
	}
	
	func testStreamsOutputWhileRunning() {
		let backend = FakeBackend(installable: ["a"])
		let box = ForwardedBox()
		_ = HomebrewClient.executeSwitchBlocking(preview([["a"]]), backend: backend, onOutput: { box.add($0) })
		XCTAssertTrue(box.items.joined().contains("port output"))
		XCTAssertTrue(box.items.joined().contains("Removing a from Homebrew"))
	}
}

// MARK: - Disk usage and stopping

final class DiskUsageAndStoppingTests: XCTestCase {
	
	func testParsesSpaceOutput() {
		let output = """
		13011769.0 B aom @3.15.3_0
		Warning: Active version of autoconf-archive is not 2024.10.16_0 but 2026.11.11_1
		3365067.0 B autoconf-archive @2026.11.11_1
		4249854973.0 B total
		"""
		XCTAssertEqual(MacPortsParser.parseSpace(output), ["aom": 13_011_769, "autoconf-archive": 3_365_067])
	}
	
	func testCancellationCallsTheHandlerOnceEvenIfSetLate() {
		let early = PortCancellation()
		var calls = 0
		early.setHandler { calls += 1 }
		early.cancel()
		early.cancel()
		XCTAssertEqual(calls, 1)
		early.setHandler { calls += 10 }
		XCTAssertEqual(calls, 11, "A command that starts after the request is stopped at once")
	}
	
	func testStopsAProcessAndItsChildren() throws {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/bin/sh")
		process.arguments = ["-c", "/bin/sleep 60 & /bin/sh -c '/bin/sleep 60; true' & wait"]
		try process.run()
		Thread.sleep(forTimeInterval: 0.5)
		let children = ProcessTree.descendants(of: process.processIdentifier)
		XCTAssertEqual(children.count, 3)
		ProcessTree.stop(process.processIdentifier, grace: 3)
		process.waitUntilExit()
		Thread.sleep(forTimeInterval: 0.2)
		XCTAssertEqual(children.filter(ProcessTree.isRunning), [])
	}
	
	/// Runs the script used with the password prompt, without administrator rights and with harmless commands.
	private func runScript(_ commands: [[String]], stopAfter delay: TimeInterval?) -> (results: [CommandRunner.Result], seconds: TimeInterval) {
		let flag = NSTemporaryDirectory() + "macportsui-test-\(UUID().uuidString)"
		defer { try? FileManager.default.removeItem(atPath: flag) }
		let script = PromptingPortRunner.script(for: commands, stopFlag: flag)
		let done = expectation(description: "script")
		var output = CommandRunner.Result(status: -1, output: "")
		let started = Date()
		DispatchQueue.global().async {
			output = CommandRunner.run("/bin/sh", ["-c", script])
			done.fulfill()
		}
		if let delay {
			DispatchQueue.global().asyncAfter(deadline: .now() + delay) { FileManager.default.createFile(atPath: flag, contents: nil) }
		}
		wait(for: [done], timeout: 40)
		return (PromptingPortRunner.splitResults(output.output, expected: commands.count, fallbackStatus: output.status), Date().timeIntervalSince(started))
	}
	
	func testRootGetsNeitherTheUsersHomeNorTheirEnvironment() throws {
		XCTAssertEqual(RootEnvironment.variables["HOME"], "/var/root")
		let command = try XCTUnwrap(PromptingPortRunner.commands(for: [.selfUpdate]).first)
		XCTAssertEqual(Array(command.prefix(2)), ["/usr/bin/env", "-i"])
		XCTAssertTrue(command.contains("HOME=/var/root"))
		XCTAssertEqual(Array(command.suffix(3)), [MacPortsPackageChecker.portPath, "-N", "selfupdate"])
		
		// The same prefix in front of a harmless command, with a variable of the caller's that must not get through.
		setenv("MACPORTSUI_TEST_LEAK", "1", 1)
		defer { unsetenv("MACPORTSUI_TEST_LEAK") }
		let prefix = Array(command.dropLast(3))
		let seen = runScript([prefix + ["/usr/bin/env"]], stopAfter: nil).results[0].output.split(separator: "\n")
		XCTAssertEqual(Set(seen.map(String.init)), Set(RootEnvironment.variables.map { "\($0.key)=\($0.value)" }))
	}
	
	func testPromptScriptReportsEachStep() {
		let run = runScript([["/bin/echo", "it's one"], ["/bin/sh", "-c", "echo two; exit 3"]], stopAfter: nil)
		XCTAssertEqual(run.results.map(\.status), [0, 3])
		XCTAssertEqual(run.results.map(\.output), ["it's one", "two"])
	}
	
	func testPromptScriptStopsTheRunningCommandAndSkipsTheRest() {
		let marker = "macportsui-\(UUID().uuidString)"
		let run = runScript([["/bin/sh", "-c", "echo started; /bin/sh -c 'sleep 30; echo \(marker)'; echo finished"], ["/bin/echo", "never"]], stopAfter: 1.5)
		XCTAssertLessThan(run.seconds, 20)
		XCTAssertNotEqual(run.results[0].status, 0)
		XCTAssertFalse(run.results[0].output.contains("finished"))
		XCTAssertNotEqual(run.results[1].status, 0)
		XCTAssertTrue(run.results[1].output.contains("Stopped before it ran."))
		XCTAssertEqual(CommandRunnerProbe.processes(matching: marker), "")
	}
	
	func testPromptScriptKillsACommandThatIgnoresTheInterrupt() {
		let run = runScript([["/bin/sh", "-c", "trap '' INT; sleep 30"]], stopAfter: 1)
		XCTAssertLessThan(run.seconds, 25)
		XCTAssertNotEqual(run.results[0].status, 0)
	}
	
}

private enum CommandRunnerProbe {
	static func processes(matching text: String) -> String {
		var output = ""
		let done = DispatchSemaphore(value: 0)
		DispatchQueue.global().async {
			output = CommandRunner.run("/usr/bin/pgrep", ["-f", text]).output
			done.signal()
		}
		done.wait()
		return output
	}
}

// MARK: - Failures and build dependents

final class FailureTests: XCTestCase {
	
	private let refusalText = """
	Error: Refusing to uninstall /usr/local/Cellar/automake/1.19, /usr/local/Cellar/cmocka/2.0.2 and /usr/local/Cellar/qt@5/5.15.19
	because they are required to build gmp, samba and tevent, which are currently installed.
	You can override this and force removal with:
	  brew uninstall --ignore-dependencies automake cmocka qt@5
	"""
	
	func testParsesHomebrewRefusals() {
		let refusal = BrewRefusal.parse(refusalText)
		XCTAssertEqual(refusal, BrewRefusal(formulae: ["automake", "cmocka", "qt@5"], dependents: ["gmp", "samba", "tevent"], isForBuilding: true))
		let runtime = BrewRefusal.parse("Error: Refusing to uninstall /usr/local/Cellar/brotli/1.2.0\nbecause it is required by node, which is currently installed.")
		XCTAssertEqual(runtime?.dependents, ["node"])
		XCTAssertEqual(runtime?.reason, "needed by node")
		XCTAssertNil(BrewRefusal.parse("Would uninstall cmocka 2.0.2"))
		XCTAssertNil(BrewRefusal.parse("Error: invalid option: --dry-run"))
	}
	
	func testSummarizesErrorLinesWithoutTheBoilerplate() {
		let log = """
		--->  Building aom
		Error: Failed to build aom: command execution failed
		Error: See /opt/local/var/macports/logs/main.log for details.
		Error: Follow https://guide.macports.org/#project.tickets to report a bug.
		Error: Processing of port aom failed
		Error: Processing of port aom failed
		"""
		XCTAssertEqual(Failures.summary(of: log), "Error: Failed to build aom: command execution failed\nError: Processing of port aom failed")
		XCTAssertNil(Failures.summary(of: "--->  All fine"))
		XCTAssertEqual(Failures.reason(forPort: "aom", in: log), "Error: Failed to build aom: command execution failed")
		XCTAssertNil(Failures.reason(forPort: "ao", in: log))
	}
	
	func testRecognizesADismissedPasswordPrompt() {
		XCTAssertTrue(PromptingPortRunner.promptWasCancelled(.init(status: 1, output: "0:17: execution error: User canceled. (-128)\n")))
		XCTAssertFalse(PromptingPortRunner.promptWasCancelled(.init(status: 1, output: "Error: Failed to build x")))
		XCTAssertFalse(PromptingPortRunner.promptWasCancelled(.init(status: 0, output: "User canceled (-128)")))
	}
	
	func testKnowsAnOutdatedOrSilentHelper() {
		XCTAssertNil(HelperProblem.from(version: HelperConstants.protocolVersion))
		XCTAssertEqual(HelperProblem.from(version: "1"), .outdated)
		XCTAssertEqual(HelperProblem.from(version: nil), .notResponding)
	}
	
	/// Behaves like Homebrew: refuses a formula while something outside the list needs it to build.
	private func homebrew(_ needs: [String: [String]]) -> ([String]) -> BrewRefusal? {
		{ list in
			let refused = list.filter { !(needs[$0] ?? []).allSatisfy(list.contains) }
			guard !refused.isEmpty else { return nil }
			let dependents = Set(refused.flatMap { needs[$0] ?? [] }).subtracting(list).sorted()
			return BrewRefusal(formulae: refused, dependents: dependents, isForBuilding: true)
		}
	}
	
	private func resolve(_ selected: [String], needs: [String: [String]], include: Bool = false, without: Set<String> = []) -> PackageSwitch.Resolution {
		let updates = selected.map { PackageUpdate(manager: .homebrew, name: $0, installedVersion: "1", availableVersion: "2", state: .prebuilt) }
		return PackageSwitch.resolve(selected: updates, reverseDependencies: [:], includeBuildDependents: include,
									 alternative: { without.contains($0) ? nil : $0 }, refusals: homebrew(needs))
	}
	
	func testAFormulaOthersNeedForBuildingStaysByDefault() {
		let result = resolve(["cmocka", "git"], needs: ["cmocka": ["samba", "tevent"]])
		XCTAssertEqual(result.plan.groups.flatMap(\.formulae), ["git"], "Nothing is installed for a formula that could not be removed")
		XCTAssertEqual(result.blockers, [BuildBlocker(formula: "cmocka", dependents: ["samba", "tevent"])])
		XCTAssertEqual(result.plan.blocked.map(\.reason), ["Needed to build samba and tevent"])
	}
	
	func testItsBuildDependentsCanBeMovedWithItAndGoFirst() {
		let result = resolve(["cmocka"], needs: ["cmocka": ["samba"], "samba": ["extra"]], include: true)
		XCTAssertEqual(result.plan.groups.map(\.formulae), [["extra", "samba", "cmocka"]])
		XCTAssertEqual(result.plan.groups.first?.pulledIn, ["extra", "samba"])
		XCTAssertTrue(result.blockers.isEmpty)
	}
	
	func testSelectedBuildDependentsOnlyChangeTheOrder() {
		let result = resolve(["automake", "gmp"], needs: ["automake": ["gmp"]])
		XCTAssertEqual(result.plan.groups.map(\.formulae), [["gmp", "automake"]])
		XCTAssertTrue(result.blockers.isEmpty)
	}
	
	func testABuildDependentThatCannotMoveHoldsTheFormulaBack() {
		let result = resolve(["cmocka"], needs: ["cmocka": ["samba"]], include: true, without: ["samba"])
		XCTAssertTrue(result.plan.groups.isEmpty)
		XCTAssertEqual(result.plan.blocked.map(\.reason), ["samba depends on it and has no MacPorts equivalent"])
	}
	
	private func preview(_ groups: [[String]]) -> SwitchPreview {
		let planGroups = groups.map { PackageSwitch.Group(formulae: $0, ports: Dictionary(uniqueKeysWithValues: $0.map { ($0, $0) }), pulledIn: []) }
		return SwitchPreview(groups: groups.map { $0.map { .init(formula: $0, port: $0, portVersion: nil, installedVersion: nil, isOlder: false, isPulledIn: false) } },
							 blocked: [], outdatedIndex: [], planGroups: planGroups)
	}
	
	func testASwitchThatMovesSomeIsPartialAndSaysWhy() {
		let backend = FakeBackend(installable: ["a", "b"])
		backend.failingRemovals = ["b"]
		backend.portResult = .init(status: 1, output: "Error: Failed to build x: boom\n")
		let result = HomebrewClient.executeSwitchBlocking(preview([["a"], ["b"], ["x"]]), backend: backend, onOutput: nil)
		XCTAssertTrue(result.isPartial)
		let summary = result.summary ?? ""
		XCTAssertTrue(summary.contains("Moved to MacPorts (1): a"), summary)
		XCTAssertTrue(summary.contains("• b: Error: b is required by something"), summary)
		XCTAssertTrue(summary.contains("• x: MacPorts did not install x. Error: Failed to build x: boom"), summary)
		XCTAssertTrue(result.output.hasSuffix(summary + "\n"), "The log ends with the summary")
	}
	
	func testOnlyTheFormulaeAtFaultAreOfferedForHiding() {
		let backend = FakeBackend(installable: ["a", "b", "c"])
		backend.failingRemovals = ["b"]
		let install = HomebrewClient.executeSwitchBlocking(preview([["x", "y"]]), backend: FakeBackend(installable: ["y"]), onOutput: nil)
		XCTAssertEqual(install.failedFormulae.map(\.formula), ["x"], "y only waits for x")
		let removal = HomebrewClient.executeSwitchBlocking(preview([["c", "b", "a"]]), backend: backend, onOutput: nil)
		XCTAssertEqual(removal.failedFormulae, [HeldFormula(formula: "b", reason: "Error: b is required by something")], "a is only left because of b")
	}
	
	func testHiddenFormulaeAreNeverPulledIn() {
		let updates = ["aom", "git"].map { PackageUpdate(manager: .homebrew, name: $0, installedVersion: "1", availableVersion: "2", state: .prebuilt) }
		let result = PackageSwitch.resolve(selected: updates, reverseDependencies: ["aom": ["ffmpeg"]], includeBuildDependents: false, hidden: ["ffmpeg"],
										   alternative: { $0 }, refusals: { _ in nil })
		XCTAssertEqual(result.plan.groups.flatMap(\.formulae), ["git"])
		XCTAssertEqual(result.plan.blocked.map(\.reason), ["ffmpeg, which depends on it, is hidden from migration"])
	}
	
	func testASwitchThatMovesNothingIsNotPartial() {
		let result = HomebrewClient.executeSwitchBlocking(preview([["x"]]), backend: FakeBackend(installable: []), onOutput: nil)
		XCTAssertFalse(result.isPartial)
		XCTAssertNotEqual(result.status, 0)
	}
	
	func testADismissedPasswordPromptEndsTheSwitchWithoutBlamingPorts() {
		let backend = FakeBackend(installable: [])
		backend.portResult = .init(status: Failures.promptCancelledStatus, output: Failures.promptCancelledMessage)
		let result = HomebrewClient.executeSwitchBlocking(preview([["a"]]), backend: backend, onOutput: nil)
		XCTAssertEqual(result.status, Failures.promptCancelledStatus)
		XCTAssertEqual(result.summary, Failures.promptCancelledMessage)
		XCTAssertFalse(result.output.contains("did not install"))
		XCTAssertTrue(backend.removed.isEmpty)
	}
	
}

/// Answers with as many bytes as the last part of the address says, or "not found".
private final class StubServer: URLProtocol {
	
	override class func canInit(with request: URLRequest) -> Bool { true }
	override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
	override func stopLoading() {}
	
	override func startLoading() {
		let count = Int(request.url?.lastPathComponent ?? "")
		let response = HTTPURLResponse(url: request.url!, statusCode: count == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!
		client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
		client?.urlProtocol(self, didLoad: Data(count: count ?? 0))
		client?.urlProtocolDidFinishLoading(self)
	}
	
}
