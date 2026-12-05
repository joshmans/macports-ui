import SwiftUI
import MacPortsKit

struct OutdatedView: View {
	
	@ObservedObject var model: OutdatedModel
	
	/// The ports waiting for the user to agree to compiling.
	@State private var awaitingConfirmation = [OutdatedPort]()
	@State private var confirmingSource = false
	
	var body: some View {
		VStack(spacing: 0) {
			if !model.portInstalled {
				ContentUnavailableMessage(title: "MacPorts is not installed", detail: "Expected at /opt/local/bin/port.", symbol: "shippingbox")
			} else {
				if model.report?.indexIsStale == true { staleBanner }
				content
				Divider()
				footer
			}
		}
		.toolbar { toolbar }
		.task { await model.refresh() }
		.confirmationDialog("Compile from source?", isPresented: $confirmingSource) {
			Button("Upgrade and Compile") { model.upgrade(awaitingConfirmation, buildFromSource: true) }
			Button("Cancel", role: .cancel) {}
		} message: {
			let names = awaitingConfirmation.filter { !$0.isPrebuilt }.map(\.name)
			Text("No prebuilt archive for \(names.prefix(6).joined(separator: ", "))\(names.count > 6 ? " and \(names.count - 6) more" : ""). Compiling can take hours and can't be stopped once started. Dependencies without archives are compiled too, and MacPorts runs the build scripts as administrator.")
		}
	}
	
	/// Upgrades straight away if everything is prebuilt, and asks first otherwise.
	private func requestUpgrade(_ list: [OutdatedPort]) {
		if list.allSatisfy(\.isPrebuilt) {
			model.upgrade(list)
		} else {
			awaitingConfirmation = list
			confirmingSource = true
		}
	}
	
	// MARK: Pieces
	
	@ViewBuilder private var content: some View {
		if model.report == nil {
			VStack(spacing: 12) {
				ProgressView()
				Text("Checking for updates and prebuilt archives…").foregroundStyle(.secondary)
			}.frame(maxWidth: .infinity, maxHeight: .infinity)
		} else if model.ports.isEmpty {
			ContentUnavailableMessage(title: "Everything is up to date", detail: nil, symbol: "checkmark.circle")
		} else {
			Table(model.ports, selection: $model.selection) {
				TableColumn("Port") { Text($0.name).fontWeight(.medium) }
				TableColumn("Installed") { Text($0.installedVersion).monospacedDigit() }
				TableColumn("Available") { port in
					HStack(spacing: 4) {
						Text(port.availableVersion).monospacedDigit()
						if port.relation == .same { Text("(revision)").foregroundStyle(.secondary) }
					}
				}
				TableColumn("Archive") { port in
					if model.activity.isPending(port.name) {
						Label("Queued", systemImage: "clock").foregroundStyle(.secondary)
					} else if port.isPrebuilt {
						Label("Prebuilt", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
					} else {
						Label("Would compile", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
							.help("No prebuilt archive for this Mac yet, so upgrading compiles it. If the port index is old, refresh it first.")
					}
				}
				.width(min: 120, ideal: 140)
			}
		}
	}
	
	private var staleBanner: some View {
		HStack {
			Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange)
			Text("The port index is more than two weeks old. Versions and archive availability may be wrong.")
			Spacer()
			Button("Refresh Index") { model.refreshIndex() }.disabled(model.isRefreshingIndex)
		}
		.padding(10)
		.background(.orange.opacity(0.12))
	}
	
	private var footer: some View {
		HStack {
			if model.isChecking {
				ProgressView().controlSize(.small); Text("Checking…")
			} else if let report = model.report {
				Text("\(report.ports.count) outdated · \(model.prebuiltCount) prebuilt")
				if let date = report.indexDate {
					Text("· index \(date.formatted(.relative(presentation: .named)))")
				}
			}
			Spacer()
			Button(model.selectedUpgradable.allSatisfy(\.isPrebuilt) ? "Upgrade Selected" : "Upgrade Selected…") { requestUpgrade(model.selectedUpgradable) }
				.disabled(model.selectedUpgradable.isEmpty)
			if model.upgradable.contains(where: { !$0.isPrebuilt }) {
				Button("Upgrade All…") { requestUpgrade(model.upgradable) }
					.help("Includes ports that have to be compiled")
			}
			Button("Upgrade All Prebuilt") { model.upgrade(model.upgradablePrebuilt) }
				.buttonStyle(.borderedProminent)
				.disabled(model.upgradablePrebuilt.isEmpty)
		}
		.foregroundStyle(.secondary)
		.padding(10)
	}
	
	@ToolbarContentBuilder private var toolbar: some ToolbarContent {
		ToolbarItem {
			Button { Task { await model.refresh() } } label: { Label("Check Again", systemImage: "arrow.clockwise") }
				.disabled(model.isChecking || !model.portInstalled)
		}
		ToolbarItem {
			Button { model.refreshIndex() } label: { Label("Refresh Index", systemImage: "arrow.triangle.2.circlepath") }
				.help("Run port selfupdate")
				.disabled(model.isChecking || !model.portInstalled)
		}
	}
	
}

struct ContentUnavailableMessage: View {
	let title: String
	let detail: String?
	let symbol: String
	
	var body: some View {
		VStack(spacing: 8) {
			Image(systemName: symbol).font(.system(size: 36)).foregroundStyle(.secondary)
			Text(title).font(.title3)
			if let detail { Text(detail).foregroundStyle(.secondary) }
		}.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}
