import SwiftUI
import MacPortsKit

/// Homebrew formulae the user no longer wants offered for migration, with why.
@MainActor
final class HiddenFormulae: ObservableObject {
	
	static let defaultsKey = "HiddenMigrationFormulae"
	
	/// Formula name to the reason it was hidden.
	@Published private(set) var reasons: [String: String]
	
	private let defaults: UserDefaults?
	
	private let activity: ActivityModel?
	
	/// - Parameters:
	///   - defaults: Where the list is kept. Without it, nothing is saved.
	///   - activity: Where hiding and unhiding are recorded.
	init(defaults: UserDefaults? = nil, activity: ActivityModel? = nil) {
		self.defaults = defaults
		self.activity = activity
		reasons = defaults?.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
	}
	
	var names: Set<String> { Set(reasons.keys) }
	
	func contains(_ formula: String) -> Bool { reasons[formula] != nil }
	
	func hide(_ formulae: [HeldFormula]) {
		let added = formulae.filter { !contains($0.formula) }
		guard !added.isEmpty else { return }
		for item in added { reasons[item.formula] = item.reason }
		save()
		record("Hid", "from Migrate", added, "Not offered for migration until unhidden on the Migrate screen.")
	}
	
	func unhide(_ formulae: [String]) {
		let removed = formulae.sorted().compactMap { name in reasons[name].map { HeldFormula(formula: name, reason: $0) } }
		guard !removed.isEmpty else { return }
		for item in removed { reasons[item.formula] = nil }
		save()
		record("Unhid", "in Migrate", removed, "Offered for migration again. Each had been hidden for the reason shown.")
	}
	
	private func record(_ verb: String, _ place: String, _ formulae: [HeldFormula], _ explanation: String) {
		let subject = formulae.count == 1 ? formulae[0].formula : "\(formulae.count) formulae"
		let list = formulae.map { "\($0.formula): \($0.reason)" }.joined(separator: "\n")
		activity?.record(title: "\(verb) \(subject) \(place)", details: "\(explanation)\n\n\(list)")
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
