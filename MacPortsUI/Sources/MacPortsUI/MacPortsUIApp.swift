import SwiftUI

@main
struct MacPortsUIApp: App {
	/// One queue for the whole app: closing or opening windows must not lose it, and only one thing may write the history.
	@StateObject private var activity = ActivityModel(history: .standard)
	
	@StateObject private var hidden = HiddenFormulae(defaults: .standard)
	
	var body: some Scene {
		WindowGroup("MacPorts UI") {
			RootView(activity: activity, hidden: hidden)
				.frame(minWidth: 900, minHeight: 480)
		}
		.defaultSize(width: 1100, height: 700)
	}
}
