import XCTest
import MacPortsKit
@testable import MacPortsUI

@MainActor
final class MigrateModelTests: XCTestCase {
	
	private func formula(_ name: String, port: String?) -> HomebrewFormula {
		HomebrewFormula(name: name, installedVersion: "1.0", availableVersion: "1.1", hasBottle: false, reason: "No bottle",
						alternative: port.map { MacPortsAlternative(name: $0, version: "1.0_0") })
	}
	
	private func makeModel() -> MigrateModel {
		let model = MigrateModel(activity: ActivityModel())
		model.apply(formulae: [formula("wget", port: "wget"), formula("dotnet", port: nil), formula("aom", port: "aom")])
		return model
	}
	
	func testOnlyFormulaeWithAnEquivalentAreShownByDefault() {
		let model = makeModel()
		XCTAssertEqual(model.visible.map(\.name), ["wget", "aom"])
		model.onlySwitchable = false
		XCTAssertEqual(model.visible.map(\.name), ["wget", "dotnet", "aom"])
		XCTAssertEqual(model.switchableCount, 2)
	}
	
	func testOnlySwitchableSelectionsCanBeSwitched() {
		let model = makeModel()
		model.selection = ["wget", "dotnet"]
		XCTAssertEqual(model.selectedSwitchable.map(\.name), ["wget"], "A formula without a MacPorts equivalent is never switched")
	}
	
	func testSelectionDropsFormulaeThatAreGoneAfterARefresh() {
		let model = makeModel()
		model.selection = ["wget", "aom"]
		model.apply(formulae: [formula("aom", port: "aom")])
		XCTAssertEqual(model.selection, ["aom"])
	}
	
	func testFormulaeAlreadyBeingSwitchedAreNotOfferedAgain() {
		let activity = ActivityModel()
		let model = MigrateModel(activity: activity)
		model.apply(formulae: [formula("wget", port: "wget")])
		model.selection = ["wget"]
		activity.enqueue(title: "busy", keys: ["wget"], success: "ok") { _, _ in
			try? await Task.sleep(nanoseconds: 200_000_000)
			return ActionResult(status: 0, output: "")
		}
		XCTAssertTrue(model.selectedSwitchable.isEmpty)
	}
	
	func testReviewIsDiscardedWhenCancelled() {
		let model = makeModel()
		model.selection = ["wget"]
		model.sheet = .working
		model.cancelSwitch()
		XCTAssertNil(model.sheet)
	}
	
	func testHiddenFormulaeAreNeitherShownNorSwitched() {
		let model = makeModel()
		model.selection = ["wget", "aom"]
		model.hidden.hide([HeldFormula(formula: "wget", reason: "needed to build x")])
		XCTAssertEqual(model.visible.map(\.name), ["aom"])
		XCTAssertEqual(model.selection, ["aom"])
		XCTAssertEqual(model.selectedSwitchable.map(\.name), ["aom"])
		XCTAssertEqual(model.switchableCount, 1)
		XCTAssertEqual(model.hiddenCount, 1)
		model.onlySwitchable = false
		XCTAssertEqual(model.visible.map(\.name), ["dotnet", "aom"])
		model.hidden.unhide(["wget"])
		XCTAssertEqual(model.visible.map(\.name), ["wget", "dotnet", "aom"])
	}
	
	func testHidingAndUnhidingAreRecordedInActivity() {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
		defer { try? FileManager.default.removeItem(at: url) }
		let activity = ActivityModel(history: ActivityHistory(url: url))
		let hidden = HiddenFormulae(activity: activity)
		let guile = HeldFormula(formula: "guile", reason: "it failed to compile")
		
		hidden.hide([guile, HeldFormula(formula: "cmocka", reason: "needed to build samba")])
		hidden.hide([guile])
		hidden.unhide(["guile", "never-hidden"])
		hidden.unhide(["guile"])
		
		XCTAssertEqual(activity.jobs.map(\.title), ["Hid 2 formulae from Migrate", "Unhid guile in Migrate"], "doing nothing is not recorded")
		XCTAssertTrue(activity.jobs[0].log.contains("guile: it failed to compile"))
		XCTAssertTrue(activity.jobs[0].log.contains("cmocka: needed to build samba"))
		XCTAssertEqual(activity.activeCount, 0)
		XCTAssertEqual(activity.unseenFailures, 0)
		XCTAssertEqual(activity.selectedJobID, activity.jobs[0].id, "the selection stays where it was")
		XCTAssertEqual(ActivityModel(history: ActivityHistory(url: url)).jobs.map(\.status), [.note, .note])
	}
	
	func testHiddenFormulaeAreRemembered() {
		let suite = "macportsui-test-\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suite)!
		defer { defaults.removePersistentDomain(forName: suite) }
		HiddenFormulae(defaults: defaults).hide([HeldFormula(formula: "cmocka", reason: "needed to build samba")])
		let reloaded = HiddenFormulae(defaults: defaults)
		XCTAssertEqual(reloaded.reasons, ["cmocka": "needed to build samba"])
		reloaded.unhide(["cmocka"])
		XCTAssertTrue(HiddenFormulae(defaults: defaults).reasons.isEmpty)
	}
	
}
