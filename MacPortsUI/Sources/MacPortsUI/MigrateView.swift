import SwiftUI
import MacPortsKit

struct MigrateView: View {
	
	@ObservedObject var model: MigrateModel
	
	var body: some View {
		VStack(spacing: 0) {
			if !model.brewInstalled {
				ContentUnavailableMessage(title: "Homebrew is not installed", detail: "There is nothing to move over.", symbol: "shippingbox")
			} else if !model.portInstalled {
				ContentUnavailableMessage(title: "MacPorts is not installed", detail: "Expected at /opt/local/bin/port.", symbol: "shippingbox")
			} else {
				header
				Divider()
				content
				Divider()
				footer
			}
		}
		.toolbar {
			ToolbarItem {
				Button { Task { await model.refresh() } } label: { Label("Check Again", systemImage: "arrow.clockwise") }
					.disabled(model.isLoading || !model.brewInstalled)
			}
		}
		.task { await model.loadIfNeeded() }
		.sheet(isPresented: $model.showingHidden) {
			HiddenFormulaeSheet(hidden: model.hidden) { model.showingHidden = false }
		}
		.sheet(item: $model.sheet) { sheet in
			SwitchSheet(sheet: sheet, hidden: model.hidden, cancel: { model.cancelSwitch() }, confirm: { model.confirmSwitch($0, buildFromSource: $1) }, includeBuildDependents: { model.includeBuildDependents() })
		}
	}
	
	// MARK: Pieces
	
	private var header: some View {
		HStack {
			Text("Move outdated formulae to MacPorts ports. Dependents move with them.")
				.font(.callout).foregroundStyle(.secondary)
			Spacer()
			Toggle("Only with an equivalent", isOn: $model.onlySwitchable).toggleStyle(.checkbox)
		}
		.padding(10)
	}
	
	@ViewBuilder private var content: some View {
		if model.formulae == nil {
			VStack(spacing: 12) {
				ProgressView()
				Text("Checking Homebrew and looking up MacPorts equivalents…").foregroundStyle(.secondary)
			}.frame(maxWidth: .infinity, maxHeight: .infinity)
		} else if model.visible.isEmpty {
			ContentUnavailableMessage(title: (model.formulae ?? []).isEmpty ? "Everything in Homebrew is up to date" : "Nothing to move over",
									  detail: (model.formulae ?? []).isEmpty ? nil : "None of the outdated formulae has a MacPorts equivalent.", symbol: "checkmark.circle")
		} else {
			Table(model.visible, selection: $model.selection) {
				TableColumn("Formula") { formula in
					Text(formula.name).fontWeight(.medium)
				}
				.width(min: 120, ideal: 170)
				TableColumn("Installed") { Text($0.installedVersion).monospacedDigit() }.width(min: 70, ideal: 100)
				TableColumn("Homebrew") { formula in
					if formula.hasBottle {
						Label("Bottle", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
					} else {
						Label("Would compile", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
							.help(formula.reason ?? "")
					}
				}
				.width(min: 110, ideal: 130)
				TableColumn("MacPorts") { formula in
					if model.isPending(formula) {
						Label("Queued", systemImage: "clock").foregroundStyle(.secondary)
					} else if let alternative = formula.alternative {
						HStack(spacing: 6) {
							Text(PackageVersions.base(alternative.version)).monospacedDigit()
							relationBadge(formula.alternativeRelation)
							if !alternative.isPrebuilt {
								Image(systemName: "hammer.fill").foregroundStyle(.orange)
							}
						}
						.help(alternative.isPrebuilt ? "Port \(alternative.name)" : "Port \(alternative.name) has no prebuilt archive, so switching compiles it")
					} else {
						Text("No equivalent").foregroundStyle(.secondary)
					}
				}
				.width(min: 175, ideal: 190)
			}
		}
	}
	
	@ViewBuilder private func relationBadge(_ relation: PackageVersions.Relation?) -> some View {
		switch relation {
		case .older?: Text("older").font(.caption2).fixedSize().padding(.horizontal, 5).background(.orange.opacity(0.25), in: Capsule()).help("Older than the version you have now")
		case .newer?: Text("newer").font(.caption2).fixedSize().padding(.horizontal, 5).background(.green.opacity(0.25), in: Capsule())
		case .same?: Text("same").font(.caption2).fixedSize().padding(.horizontal, 5).background(.quaternary, in: Capsule())
		case nil: EmptyView()
		}
	}
	
	private var footer: some View {
		HStack {
			if model.isLoading { ProgressView().controlSize(.small) }
			Text("\((model.formulae ?? []).count) outdated · \(model.switchableCount) with a MacPorts equivalent").foregroundStyle(.secondary)
			if !model.hidden.reasons.isEmpty {
				Button("\(model.hiddenCount) hidden…") { model.showingHidden = true }.buttonStyle(.link)
			}
			Spacer()
			Button("Switch to MacPorts…") { model.beginSwitch() }
				.buttonStyle(.borderedProminent)
				.disabled(model.selectedSwitchable.isEmpty)
		}
		.padding(10)
	}
	
}

struct SwitchSheet: View {
	
	let sheet: MigrateModel.Sheet
	@ObservedObject var hidden: HiddenFormulae
	let cancel: () -> Void
	let confirm: (_ preview: SwitchPreview, _ buildFromSource: Bool) -> Void
	let includeBuildDependents: () -> Void
	
	@State private var confirmingSource: SwitchPreview?
	
	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			switch sheet {
			case .working:
				VStack(spacing: 12) {
					ProgressView()
					Text("Working out what depends on your selection, looking up MacPorts equivalents and checking what Homebrew will let go of. This can take a few minutes for a large selection.").foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 30)
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				Divider()
				HStack { Spacer(); Button("Cancel", action: cancel).keyboardShortcut(.cancelAction) }.padding(14)
			case .review(let preview):
				review(preview)
			}
		}
		.frame(width: 580, height: 440)
		.confirmationDialog("Compile from source?", isPresented: Binding(get: { confirmingSource != nil }, set: { if !$0 { confirmingSource = nil } }), presenting: confirmingSource) { preview in
			Button("Switch and Compile") { confirm(preview, true) }
			Button("Cancel", role: .cancel) {}
		} message: { preview in
			Text("This compiles \(list(preview.wouldCompile)), and any build tools they need. It can take hours; you can stop it from Activity. MacPorts runs the build scripts as administrator.")
		}
	}
	
	private func list(_ names: [String]) -> String {
		names.prefix(6).joined(separator: ", ") + (names.count > 6 ? " and \(names.count - 6) more" : "")
	}
	
	private func blockedRow(_ item: SwitchPreview.Blocked) -> some View {
		HStack(alignment: .firstTextBaseline) {
			Text("• \(item.package): \(item.reason)").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
			Spacer()
			if hidden.contains(item.package) {
				Text("Hidden").font(.caption).foregroundStyle(.secondary)
				Button("Undo") { hidden.unhide([item.package]) }.buttonStyle(.link)
			} else {
				Button("Hide") { hidden.hide([HeldFormula(formula: item.package, reason: item.reason)]) }.buttonStyle(.link)
					.help("Stop offering \(item.package) for migration")
			}
		}
	}
	
	private func review(_ preview: SwitchPreview) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			ScrollView {
				VStack(alignment: .leading, spacing: 14) {
					Text(preview.canSwitch ? "Switch \(preview.formulaCount) package\(preview.formulaCount == 1 ? "" : "s") to MacPorts?" : "Nothing can be switched")
						.font(.title3.bold())
					if !preview.blocked.isEmpty {
						Text(preview.totals).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
					}
					if preview.canSwitch {
						Text("Every MacPorts port is installed first. A Homebrew formula is uninstalled only after all ports of its group are confirmed installed, dependents first. Homebrew never removes anything else, and nothing is forced.")
							.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
						Text("MacPorts versions can be older than Homebrew's, and /opt/local/bin should come before /usr/local/bin on your PATH.")
							.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
					}
					if !preview.wouldCompile.isEmpty {
						Label("No prebuilt archive for \(list(preview.wouldCompile)). \(preview.prebuiltGroupCount == 0 ? "Switching needs compiling." : "Prebuilt only moves \(preview.prebuiltGroupCount) of \(preview.groups.count) groups; the rest stay in Homebrew.")", systemImage: "hammer.fill")
							.foregroundStyle(.orange).font(.callout).fixedSize(horizontal: false, vertical: true)
					}
					if !preview.outdatedIndex.isEmpty {
						Label("Your MacPorts index is out of date for \(preview.outdatedIndex.count) port\(preview.outdatedIndex.count == 1 ? "" : "s"), so their archives would not be found. It is refreshed first.", systemImage: "clock.badge.exclamationmark")
							.foregroundStyle(.orange).font(.callout)
					}
					ForEach(Array(preview.groups.enumerated()), id: \.offset) { _, group in
						VStack(alignment: .leading, spacing: 3) {
							ForEach(group) { entry in
								HStack(spacing: 6) {
									Text("\(entry.formula) → port \(entry.port)").fontWeight(entry.isPulledIn ? .regular : .medium)
									if let version = entry.portVersion { Text(version).foregroundStyle(.secondary).monospacedDigit() }
									if entry.isOlder { Text("older than your \(entry.installedVersion ?? "")").font(.caption).foregroundStyle(.orange) }
									if entry.isPulledIn { Text("depends on your selection").font(.caption).foregroundStyle(.secondary) }
									if let note = entry.substitutionNote { Text(note).font(.caption).foregroundStyle(.orange) }
									if let names = preview.compiles[entry.port] {
										Image(systemName: "hammer.fill").foregroundStyle(.orange).help("Compiles \(names.joined(separator: ", "))")
									}
								}
								.font(.callout)
							}
						}
						.padding(8).frame(maxWidth: .infinity, alignment: .leading)
						.background(.quaternary.opacity(0.4)).clipShape(RoundedRectangle(cornerRadius: 6))
					}
					if !preview.blocked.isEmpty {
						HStack {
							Text("Staying in Homebrew").font(.headline)
							Spacer()
							let offered = preview.blocked.filter { !hidden.contains($0.package) }
							if offered.count > 1 {
								Button("Hide All \(offered.count)") { hidden.hide(offered.map { HeldFormula(formula: $0.package, reason: $0.reason) }) }
									.help("Stop offering these for migration")
							}
						}
						ForEach(preview.causes) { cause in
							if cause.packages.count == 1, let item = cause.packages.first {
								blockedRow(item)
							} else {
								DisclosureGroup {
									VStack(spacing: 6) { ForEach(cause.packages) { blockedRow($0) } }
										.padding(.leading, 6).padding(.top, 4)
								} label: {
									Text("\(cause.title) · holds back \(cause.packages.count)").font(.callout).fixedSize(horizontal: false, vertical: true)
								}
							}
						}
					}
					if !preview.buildBlockers.isEmpty && !preview.includesBuildDependents {
						VStack(alignment: .leading, spacing: 4) {
							Button("Also Move What Needs Them", action: includeBuildDependents)
							Text("Homebrew won't remove a formula that others need to build. This reviews the switch again with those others included.")
								.font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
						}
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(20)
			}
			Divider()
			HStack {
				Spacer()
				Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
				if preview.wouldCompile.isEmpty {
					Button("Switch") { confirm(preview, false) }
						.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
						.disabled(!preview.canSwitch)
				} else {
					Button("Switch and Compile…") { confirmingSource = preview }
					Button("Switch Prebuilt Only") { confirm(preview, false) }
						.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
						.disabled(preview.prebuiltGroupCount == 0)
				}
			}
			.padding(14)
		}
	}
	
}
