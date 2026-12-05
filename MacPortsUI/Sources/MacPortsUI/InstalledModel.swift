import Foundation
import Combine
import MacPortsKit

@MainActor
final class InstalledModel: ObservableObject {
	
	enum Filter: String, CaseIterable, Identifiable {
		case all = "All"
		case requested = "Requested"
		case dependencies = "Dependencies"
		case leaves = "Leaves"
		var id: String { rawValue }
	}
	
	/// What the user is about to confirm.
	enum Pending: Identifiable {
		case uninstall(InstalledPort)
		case blocked(InstalledPort, dependents: [String])
		case removeInactive
		
		var id: String {
			switch self {
			case .uninstall(let port): return "uninstall-\(port.name)"
			case .blocked(let port, _): return "blocked-\(port.name)"
			case .removeInactive: return "inactive"
			}
		}
	}
	
	@Published private(set) var ports: [InstalledPort]?
	@Published private(set) var isBusy = false
	@Published var filter = Filter.all
	@Published var search = ""
	@Published var selection: String?
	@Published var pending: Pending?
	@Published var sortOrder = [KeyPathComparator(\InstalledPort.name, comparator: .localizedStandard)]
	
	/// Bytes per active port. Measuring takes a while, so it arrives after the list.
	@Published private(set) var sizes: [String: Int64]?
	@Published private(set) var isMeasuring = false
	private var sizeRequest = 0
	
	let activity: ActivityModel
	let portInstalled = PortsClient.isInstalled
	private var observer: AnyCancellable?
	
	init(activity: ActivityModel) {
		self.activity = activity
		observer = activity.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
	}
	
	var visible: [InstalledPort] {
		(ports ?? []).map { port -> InstalledPort in
			var port = port
			port.size = sizes?[port.name]
			return port
		}.filter { port in
			switch filter {
			case .all: return true
			case .requested: return port.isRequested
			case .dependencies: return !port.isRequested
			case .leaves: return port.isLeaf
			}
		}.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
			.sorted(using: sortOrder)
	}
	
	var totalSize: Int64? { sizes.map { $0.values.reduce(0, +) } }
	
	var selectedPort: InstalledPort? { ports?.first { $0.id == selection } }
	
	/// Total number of inactive versions across all ports.
	var inactiveCount: Int { (ports ?? []).reduce(0) { $0 + $1.inactiveVersions.count } }
	
	func refresh() async {
		guard portInstalled, !isBusy else { return }
		isBusy = true
		ports = await PortsClient.fetchInstalled()
		if let selection, ports?.contains(where: { $0.id == selection }) != true { self.selection = nil }
		isBusy = false
		Task { await measure() }
	}
	
	/// Measures disk usage. Only the result of the latest request is kept.
	func measure() async {
		sizeRequest += 1
		let request = sizeRequest
		isMeasuring = true
		let measured = await PortsClient.diskUsage()
		guard request == sizeRequest else { return }
		sizes = measured
		isMeasuring = false
	}
	
	/// Asks MacPorts who depends on the port, then either blocks or asks for confirmation.
	func requestUninstall(_ port: InstalledPort) async {
		guard !isBusy else { return }
		isBusy = true
		let dependents = await PortsClient.dependents(of: port.name)
		isBusy = false
		pending = dependents.isEmpty ? .uninstall(port) : .blocked(port, dependents: dependents)
	}
	
	func uninstall(_ port: InstalledPort) {
		activity.enqueue(title: "Uninstall \(port.name)", keys: [port.name], success: "Uninstalled \(port.name).", onFinish: { [weak self] in await self?.refresh() }) {
			await PortsClient.uninstall(port.name, cancellation: $0, onOutput: $1)
		}
	}
	
	func removeInactive() {
		activity.enqueue(title: "Remove inactive versions", keys: ["@uninstall-inactive"], success: "Removed inactive versions.", onFinish: { [weak self] in await self?.refresh() }) {
			await PortsClient.uninstallInactive(cancellation: $0, onOutput: $1)
		}
	}
	
	/// Whether the port has a queued or running action.
	func isPending(_ port: InstalledPort) -> Bool { activity.isPending(port.name) }
	
	var isRemovingInactive: Bool { activity.isPending("@uninstall-inactive") }
	
}
