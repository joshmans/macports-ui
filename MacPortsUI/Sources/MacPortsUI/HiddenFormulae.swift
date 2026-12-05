import SwiftUI
import MacPortsKit

/// Homebrew formulae the user no longer wants offered for migration, with why.
@MainActor
final class HiddenFormulae: ObservableObject {
	
	static let defaultsKey = "HiddenMigrationFormulae"
	
	/// Formula name to the reason it was hidden.
	@Published private(set) var reasons: [String: String]
	
	private let defaults: UserDefaults?
	
	/// - Parameter defaults: Where the list is kept. Without it, nothing is saved.
	init(defaults: UserDefaults? = nil) {
		self.defaults = defaults
		reasons = defaults?.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
	}
	
	var names: Set<String> { Set(reasons.keys) }
	
	func contains(_ formula: String) -> Bool { reasons[formula] != nil }
	
	func hide(_ formulae: [HeldFormula]) {
		for item in formulae { reasons[item.formula] = item.reason }
		save()
	}
	
	func unhide(_ formulae: [String]) {
		for name in formulae { reasons[name] = nil }
		save()
	}
	
	private func save() { defaults?.set(reasons, forKey: Self.defaultsKey) }
	
}

/// The list of hidden formulae, to bring any of them back.
struct HiddenFormulaeSheet: View {
	
	@ObservedObject var hidden: HiddenFormulae
	let done: () -> Void
	
	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			Text("Hidden from Migration").font(.title3.bold()).padding([.horizontal, .top], 20).padding(.bottom, 10)
			if hidden.reasons.isEmpty {
				ContentUnavailableMessage(title: "Nothing is hidden", detail: nil, symbol: "eye")
			} else {
				List(hidden.reasons.keys.sorted(), id: \.self) { name in
					HStack(alignment: .top) {
						VStack(alignment: .leading, spacing: 2) {
							Text(name).fontWeight(.medium)
							Text(hidden.reasons[name] ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(3).help(hidden.reasons[name] ?? "")
						}
						Spacer()
						Button("Unhide") { hidden.unhide([name]) }
					}
				}
			}
			Divider()
			HStack {
				Button("Unhide All") { hidden.unhide(Array(hidden.names)) }.disabled(hidden.reasons.isEmpty)
				Spacer()
				Button("Done", action: done).keyboardShortcut(.defaultAction)
			}
			.padding(14)
		}
		.frame(width: 520, height: 400)
	}
	
}
