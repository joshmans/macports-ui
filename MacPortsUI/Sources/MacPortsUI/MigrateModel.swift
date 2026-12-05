import Foundation
import Combine
import MacPortsKit

@MainActor
final class MigrateModel: ObservableObject {
	
	enum Sheet: Identifiable {
		case working
		case review(SwitchPreview)
		
		var id: String {
			switch self {
			case .working: return "working"
			case .review: return "review"
			}
		}
	}
	
	@Published private(set) var formulae: [HomebrewFormula]?
	@Published private(set) var isLoading = false
	@Published var onlySwitchable = true
	@Published var selection = Set<String>()
	@Published var sheet: Sheet?
	
	let activity: ActivityModel
	let hidden: HiddenFormulae
	let brewInstalled = HomebrewClient.isInstalled
	let portInstalled = PortsClient.isInstalled
	private var observer: AnyCancellable?
	private var previewTask: Task<Void, Never>?
	private var previewed = [HomebrewFormula]()
	private var hiddenObserver: AnyCancellable?
	@Published var showingHidden = false
	
	init(activity: ActivityModel, hidden: HiddenFormulae? = nil) {
		self.activity = activity
		let hidden = hidden ?? HiddenFormulae()
		self.hidden = hidden
		observer = activity.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
		hiddenObserver = hidden.$reasons.sink { [weak self] reasons in
			guard let self else { return }
			self.objectWillChange.send()
			// A formula that is out of sight must not stay selected.
			self.selection.subtract(reasons.keys)
		}
	}
	
	var visible: [HomebrewFormula] {
		(formulae ?? []).filter { !hidden.contains($0.name) && (!onlySwitchable || $0.alternative != nil) }
	}
	
	var switchableCount: Int { (formulae ?? []).filter { $0.alternative != nil && !hidden.contains($0.name) }.count }
	
	/// How many outdated formulae are hidden.
	var hiddenCount: Int { (formulae ?? []).filter { hidden.contains($0.name) }.count }
	
	/// Selected formulae that have a MacPorts equivalent and are not already being switched.
	var selectedSwitchable: [HomebrewFormula] {
		(formulae ?? []).filter { selection.contains($0.id) && $0.alternative != nil && !activity.isPending($0.name) && !hidden.contains($0.name) }
	}
	
	func isPending(_ formula: HomebrewFormula) -> Bool { activity.isPending(formula.name) }
	
	func loadIfNeeded() async {
		guard formulae == nil else { return }
		await refresh()
	}
	
	func refresh() async {
		guard brewInstalled, !isLoading else { return }
		isLoading = true
		apply(formulae: await HomebrewClient.fetchOutdated())
		isLoading = false
	}
	
	func apply(formulae loaded: [HomebrewFormula]) {
		formulae = loaded
		selection.formIntersection(Set(loaded.map(\.id)))
	}
	
	/// Works out what switching the selection would do and shows it for review.
	func beginSwitch() {
		let selected = selectedSwitchable
		guard !selected.isEmpty else { return }
		previewed = selected
		preview(includeBuildDependents: false)
	}
	
	/// Reviews the same selection again, also moving the formulae that need parts of it to build.
	func includeBuildDependents() {
		guard !previewed.isEmpty else { return }
		preview(includeBuildDependents: true)
	}
	
	private func preview(includeBuildDependents: Bool) {
		let selected = previewed.filter { !hidden.contains($0.name) }
		let excluded = hidden.names
		sheet = .working
		previewTask?.cancel()
		previewTask = Task {
			let preview = await HomebrewClient.previewSwitch(of: selected, includeBuildDependents: includeBuildDependents, hidden: excluded)
			guard !Task.isCancelled, case .working? = sheet else { return }
			sheet = .review(preview)
		}
	}
	
	func cancelSwitch() {
		previewTask?.cancel()
		sheet = nil
	}
	
	/// Queues the switch. Compiling is only allowed when `buildFromSource` is set.
	func confirmSwitch(_ preview: SwitchPreview, buildFromSource: Bool = false) {
		sheet = nil
		let formulaNames = preview.groups.flatMap { $0.map(\.formula) }
		let ports = preview.groups.flatMap { $0.map(\.port) }
		activity.enqueue(title: "Switch \(preview.formulaCount) package\(preview.formulaCount == 1 ? "" : "s") to MacPorts\(buildFromSource ? ", compiling if needed" : "")",
						 keys: Set(formulaNames + ports + ["@migrate"]), success: "Switch finished.", onFinish: { [weak self] in await self?.refresh() }) {
			await HomebrewClient.executeSwitch(preview, buildFromSource: buildFromSource, cancellation: $0, onOutput: $1)
		}
	}
	
}
