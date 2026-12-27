import SwiftUI
import MacPortsKit

/// Says why the helper the user turned on is not being used, and offers the fix.
struct HelperBanner: View {
	
	let problem: HelperProblem
	
	/// Restarting the helper would cut off a running command.
	let isBusy: Bool
	
	/// Called after an attempt to fix the problem.
	let recheck: () async -> Void
	
	@State private var isRestarting = false
	@State private var error: String?
	
	var body: some View {
		HStack(spacing: 10) {
			Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.orange)
			VStack(alignment: .leading, spacing: 2) {
				// Not `fixedSize`: in a split view that measures the text at almost no width, and the banner pushes the window's content out of sight.
				Text(message).lineLimit(3)
				if let error { Text(error).font(.caption).foregroundStyle(.red) }
			}
			Spacer()
			if problem == .needsApproval {
				Button("Open Settings…") { PortsClient.openLoginItemsSettings() }
			} else {
				Button(isRestarting ? "Restarting…" : "Restart Helper") { restart() }
					.disabled(isBusy || isRestarting)
					.help(isBusy ? "Available when nothing is queued or running" : "macOS may ask you to approve it again")
			}
		}
		.padding(10)
		.background(.orange.opacity(0.12))
	}
	
	private var message: String {
		let consequence = "so you'll be asked for your password."
		switch problem {
		case .outdated: return "An older privileged helper is still running, \(consequence)"
		case .notResponding: return "The privileged helper isn't responding, \(consequence)"
		case .needsApproval: return "The privileged helper is waiting for your approval in Login Items, \(consequence)"
		case .notRegistered: return "The privileged helper is no longer registered, \(consequence)"
		}
	}
	
	private func restart() {
		isRestarting = true
		error = nil
		Task {
			do { try await PortsClient.restartHelper() } catch { self.error = "Could not restart it: \(error.localizedDescription)" }
			await recheck()
			isRestarting = false
		}
	}
	
}
