//
//  BuildDependents.swift
//  MacPortsKit
//
//  Homebrew can refuse to remove a formula because another one needs it to build. Its runtime dependency data does not show that, so it is asked in advance with a dry run, which removes nothing.
//

import Foundation

/// A formula that stays in Homebrew because others need it to build.
public struct BuildBlocker: Identifiable, Hashable, Sendable {
	public var id: String { formula }
	public let formula: String
	public let dependents: [String]
}

extension PackageSwitch {
	
	struct Resolution {
		var plan: Plan
		var reverseDependencies: [String: [String]]
		var blockers: [BuildBlocker]
	}
	
	/// Plans a switch so that Homebrew will agree to every removal.
	///
	/// - Parameters:
	///   - includeBuildDependents: Whether formulae outside the plan that need one in it for building are moved too. Otherwise the one they need stays.
	///   - refusals: Asks Homebrew, without removing anything, whether it would refuse to remove these formulae together. Called from several threads.
	static func resolve(selected: [PackageUpdate], reverseDependencies: [String: [String]], includeBuildDependents: Bool, hidden: Set<String> = [], alternative: (String) -> String?, refusals: @escaping ([String]) -> BrewRefusal?) -> Resolution {
		var edges = reverseDependencies
		var obstacles = [String: [String]]()
		var plan = Plan()
		
		// Moving more formulae can reveal more of these, so repeat until nothing changes.
		for _ in 0..<8 {
			plan = Self.plan(selected: selected, reverseDependencies: edges, obstacle: { name in
				if hidden.contains(name) { return "hidden from migration" }
				return obstacles[name].map { "needed to build \(Failures.list($0))" }
			}, alternative: alternative)
			let planned = Set(plan.groups.flatMap(\.formulae))
			
			// Each group is checked on its own, which also finds formulae needed by another group, and so the order they must go in.
			let groups = plan.groups.map(\.formulae)
			let lock = NSLock()
			var found = [(formula: String, needing: [String])]()
			DispatchQueue.concurrentPerform(iterations: groups.count) { index in
				guard let refusal = refusals(groups[index].sorted()) else { return }
				let members = Set(groups[index])
				let refused = refusal.formulae.filter(members.contains)
				for formula in refused {
					// With several refused at once, ask about each to learn who needs which.
					let own = refused.count == 1 ? refusal : refusals(closure(of: formula, reverseDependencies: edges).sorted())
					guard let own else { continue }
					let chain = closure(of: formula, reverseDependencies: edges)
					let needing = own.dependents.filter { !chain.contains($0) }
					guard !needing.isEmpty else { continue }
					lock.lock(); found.append((formula, needing)); lock.unlock()
				}
			}
			
			var changed = false
			for item in found.sorted(by: { $0.formula < $1.formula }) {
				let outside = item.needing.filter { !planned.contains($0) }
				if includeBuildDependents || outside.isEmpty {
					edges[item.formula, default: []] += item.needing
					changed = true
				} else if obstacles[item.formula] == nil {
					obstacles[item.formula] = outside.sorted()
					changed = true
				}
			}
			if !changed { break }
		}
		
		let blockers = obstacles.map { BuildBlocker(formula: $0.key, dependents: $0.value) }.sorted { $0.formula < $1.formula }
		return Resolution(plan: plan, reverseDependencies: edges, blockers: blockers)
	}
	
}
