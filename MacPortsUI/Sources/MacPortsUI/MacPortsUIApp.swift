import SwiftUI
import MacPortsKit

@main
struct MacPortsUIApp: App {
	/// One queue for the whole app: closing or opening windows must not lose it, and only one thing may write the history.
	@StateObject private var activity: ActivityModel
	
	@StateObject private var hidden: HiddenFormulae
	
	init() {
		PortsClient.removeUnsupportedHelper()
		let activity = ActivityModel(history: .standard)
		_activity = StateObject(wrappedValue: activity)
		_hidden = StateObject(wrappedValue: HiddenFormulae(defaults: .standard, activity: activity))
	}
	
	var body: some Scene {
		WindowGroup("MacPorts UI") {
			RootView(activity: activity, hidden: hidden)
				.frame(minWidth: 900, minHeight: 480)
		}
		.defaultSize(width: 1100, height: 700)
	}
}
