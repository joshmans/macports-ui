import SwiftUI
import MacPortsKit

struct RootView: View {
	
	enum Section: String, CaseIterable, Identifiable {
		case outdated = "Outdated"
		case installed = "Installed"
		case browse = "Browse"
		case migrate = "Migrate"
		case activity = "Activity"
		var id: String { rawValue }
		var symbol: String {
			switch self {
			case .outdated: return "arrow.down.circle"
			case .installed: return "shippingbox"
			case .browse: return "magnifyingglass"
			case .migrate: return "arrow.left.arrow.right"
			case .activity: return "list.bullet.rectangle"
			}
		}
	}
	
	@ObservedObject private var activity: ActivityModel
	private let hidden: HiddenFormulae
	@StateObject private var outdated: OutdatedModel
	@StateObject private var installed: InstalledModel
	@StateObject private var browse: BrowseModel
	@StateObject private var migrate: MigrateModel
	@State private var section: Section? = .outdated
	@State private var showingHelper = false
	@State private var helperProblem: HelperProblem?
	
	init(activity: ActivityModel, hidden: HiddenFormulae) {
		self.activity = activity
		self.hidden = hidden
		_outdated = StateObject(wrappedValue: OutdatedModel(activity: activity))
		_installed = StateObject(wrappedValue: InstalledModel(activity: activity))
		_browse = StateObject(wrappedValue: BrowseModel(activity: activity))
		_migrate = StateObject(wrappedValue: MigrateModel(activity: activity, hidden: hidden))
	}
	
	var body: some View {
		NavigationSplitView {
			List(Section.allCases, selection: $section) { section in
				row(for: section)
			}
			.navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 220)
		} detail: {
			VStack(spacing: 0) {
				if let helperProblem {
					HelperBanner(problem: helperProblem, isBusy: activity.activeCount > 0, recheck: checkHelper)
				}
				// The models live here, so switching sections keeps each screen's data.
				switch section ?? .outdated {
				case .outdated: OutdatedView(model: outdated)
				case .installed: InstalledView(model: installed)
				case .browse: BrowseView(model: browse)
				case .migrate: MigrateView(model: migrate)
				case .activity: ActivityView(activity: activity, hidden: hidden)
				}
			}
		}
		.task { await checkHelper() }
		// Approval happens in System Settings, and jobs can reveal a helper that stopped answering.
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await checkHelper() } }
		.onChange(of: activity.activeCount) { _ in Task { await checkHelper() } }
		.overlay(alignment: .bottom) { notice }
		.toolbar {
			ToolbarItem(placement: .primaryAction) {
				Button { showingHelper = true } label: { Label("Helper", systemImage: "gearshape") }
					.help("Privileged helper: change ports without a password prompt")
			}
		}
		.onChange(of: section) { newValue in
			// Installing or uninstalling elsewhere changes what is installed.
			if newValue == .installed, installed.ports != nil { Task { await installed.refresh() } }
		}
		.sheet(isPresented: $showingHelper, onDismiss: { Task { await checkHelper() } }) {
			VStack(spacing: 0) {
				HelperSettingsView()
				HStack { Spacer(); Button("Done") { showingHelper = false }.keyboardShortcut(.defaultAction) }.padding([.horizontal, .bottom])
			}
		}
	}
	
	private func checkHelper() async {
		helperProblem = await PortsClient.helperProblem()
	}
	
	/// One view whatever the badge shows, so the row stays the same selectable row while jobs come and go.
	private func row(for section: Section) -> some View {
		Label(section.rawValue, systemImage: section.symbol)
			.badge(section == .activity ? activityBadge : nil)
			.tag(section)
	}
	
	/// The number of unfinished jobs, or a warning about a failure that has not been looked at.
	private var activityBadge: Text? {
		if activity.activeCount > 0 { return Text("\(activity.activeCount)") }
		return activity.unseenFailures > 0 ? Text("!") : nil
	}
	
	/// A short message when something was queued, with a way to see it.
	@ViewBuilder private var notice: some View {
		if let text = activity.notice, section != .activity {
			HStack(spacing: 10) {
				Image(systemName: "list.bullet.rectangle")
				Text(text).lineLimit(1)
				Button("Show") { section = .activity; activity.dismissNotice() }.buttonStyle(.link)
			}
			.padding(.horizontal, 14).padding(.vertical, 9)
			.background(.regularMaterial, in: Capsule())
			.shadow(radius: 4, y: 1)
			.padding(.bottom, 16)
			.transition(.move(edge: .bottom).combined(with: .opacity))
		}
	}
	
}
