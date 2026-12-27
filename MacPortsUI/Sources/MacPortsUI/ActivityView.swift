import SwiftUI
import MacPortsKit

struct ActivityView: View {
	
	@ObservedObject var activity: ActivityModel
	@ObservedObject var hidden: HiddenFormulae
	
	var body: some View {
		Group {
			if activity.jobs.isEmpty {
				ContentUnavailableMessage(title: "Nothing queued", detail: "Installs, upgrades and removals you start show up here with their logs.", symbol: "list.bullet.rectangle")
			} else {
				HSplitView {
					List(activity.jobs.reversed(), selection: $activity.selectedJobID) { job in
						ActivityRow(job: job)
					}
					.frame(minWidth: 260, idealWidth: 300, maxWidth: 380)
					
					if let job = activity.jobs.first(where: { $0.id == activity.selectedJobID }) {
						ActivityDetail(job: job, activity: activity, hidden: hidden).frame(minWidth: 320).id(job.id)
					} else {
						ContentUnavailableMessage(title: "Select an item", detail: nil, symbol: "text.alignleft")
					}
				}
			}
		}
		.toolbar {
			ToolbarItem {
				Button { activity.clearFinished() } label: { Label("Clear Finished", systemImage: "trash") }
					.help("Remove finished items from the list")
					.disabled(!activity.jobs.contains { !$0.status.isActive })
			}
		}
		.onAppear { activity.markFailuresSeen() }
	}
	
}

struct ActivityRow: View {
	
	@ObservedObject var job: ActivityJob
	
	var body: some View {
		HStack(spacing: 8) {
			StatusIcon(status: job.status)
			VStack(alignment: .leading, spacing: 2) {
				Text(job.title).lineLimit(2)
				Text(subtitle).font(.caption).foregroundStyle(.secondary)
			}
		}
		.padding(.vertical, 2)
		.tag(job.id)
	}
	
	private var subtitle: String {
		switch job.status {
		case .queued: return "Waiting"
		case .note: return when(job.createdAt)
		case .running: return job.isStopping ? "Stopping…" : "Running"
		case .interrupted: return "Interrupted · \(when(job.startedAt ?? job.createdAt))"
		case .cancelled:
			let neverRan = job.startedAt == nil || job.summary == Failures.promptCancelledMessage
			return "\(neverRan ? "Cancelled" : "Stopped") · \(when(job.finishedAt ?? job.createdAt))"
		case .succeeded, .partial, .failed:
			let outcome = job.status == .failed ? "Failed" : job.status == .partial ? "Partly done" : "Done"
			return "\(outcome) \(when(job.finishedAt ?? job.createdAt)) · \(durationText(job.duration))"
		}
	}
	
}

/// The time for today's items, with the date for older ones.
private func when(_ date: Date) -> String {
	date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
}

struct StatusIcon: View {
	
	let status: ActivityJob.Status
	
	var body: some View {
		Group {
			switch status {
			case .queued: Image(systemName: "clock").foregroundStyle(.secondary)
			case .running: ProgressView().controlSize(.small)
			case .succeeded: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
			case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
			case .cancelled: Image(systemName: "minus.circle").foregroundStyle(.secondary)
			case .partial: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
			case .interrupted: Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
			case .note: Image(systemName: "note.text").foregroundStyle(.secondary)
			}
		}
		.frame(width: 18)
	}
	
}

struct ActivityDetail: View {
	
	@ObservedObject var job: ActivityJob
	let activity: ActivityModel
	@ObservedObject var hidden: HiddenFormulae
	@State private var confirmingStop = false
	
	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(spacing: 8) {
				StatusIcon(status: job.status)
				Text(job.title).font(.headline)
				Spacer()
				if job.status == .queued {
					Button("Cancel") { activity.cancel(job) }
				}
				if job.status == .running {
					Button(job.isStopping ? "Stopping…" : "Stop…") { confirmingStop = true }
						.disabled(job.isStopping)
				}
			}
			if job.isStopping {
				Text("Stopping. This can take a few seconds. If a password dialog is still open, close it.").font(.caption).foregroundStyle(.secondary)
			}
			if job.status == .interrupted {
				Text("The app quit while this was running, so how it ended isn't known. Check the Installed and Outdated screens.").font(.caption).foregroundStyle(.secondary)
			}
			if job.status == .queued {
				Text("Waiting for the items before it. MacPorts runs one change at a time.").font(.caption).foregroundStyle(.secondary)
			}
			if let summary = job.summary {
				SummaryBox(text: summary, isFailure: job.status == .failed, isSuccess: job.status == .succeeded)
			}
			if !job.failedFormulae.isEmpty { hideRow }
			ScrollViewReader { proxy in
				ScrollView {
					VStack(alignment: .leading, spacing: 0) {
						Text(job.log.isEmpty ? " " : job.log)
							.font(.system(.caption, design: .monospaced))
							.textSelection(.enabled)
							.frame(maxWidth: .infinity, alignment: .leading)
						Color.clear.frame(height: 1).id("end")
					}
				}
				.onChange(of: job.log) { _ in proxy.scrollTo("end") }
			}
			.padding(8)
			.background(.quaternary.opacity(0.4))
			.clipShape(RoundedRectangle(cornerRadius: 6))
		}
		.padding()
		.confirmationDialog("Stop this job?", isPresented: $confirmingStop) {
			Button("Stop", role: .destructive) { activity.cancel(job) }
			Button("Keep Running", role: .cancel) {}
		} message: {
			Text("Stopping during a download or build is harmless. Stopping while files are being installed or removed can leave a port half done; running the action again usually fixes it.")
		}
	}
	
	/// Offers to stop proposing the formulae that failed, or to take that back.
	@ViewBuilder private var hideRow: some View {
		let names = job.failedFormulae.map(\.formula)
		let offered = job.failedFormulae.filter { !hidden.contains($0.formula) }
		HStack(spacing: 8) {
			if offered.isEmpty {
				Label("Hidden from Migrate", systemImage: "eye.slash").foregroundStyle(.secondary)
				Button("Undo") { hidden.unhide(names) }
			} else {
				Button("Hide \(offered.count == 1 ? offered[0].formula : "\(offered.count) Failed Formulae") from Migrate") { hidden.hide(offered) }
					.help("Stop offering \(Failures.list(offered.map(\.formula))) for migration. You can unhide them on the Migrate screen.")
			}
			Spacer()
		}
		.font(.callout)
	}
	
}

/// The outcome in a few lines, above the full log.
struct SummaryBox: View {
	
	let text: String
	let isFailure: Bool
	var isSuccess = false
	
	var body: some View {
		ScrollView {
			Text(text)
				.font(.callout)
				.textSelection(.enabled)
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(8)
		}
		// As tall as the text needs, up to a limit, so it never pushes the log away.
		.frame(height: min(150, CGFloat(estimatedLines) * 17 + 18))
		.background((isFailure ? Color.red : isSuccess ? Color.green : Color.orange).opacity(0.12))
		.clipShape(RoundedRectangle(cornerRadius: 6))
	}
	
	private var estimatedLines: Int {
		text.split(separator: "\n").reduce(0) { $0 + 1 + $1.count / 60 }
	}
	
}

func durationText(_ interval: TimeInterval?) -> String {
	guard let interval else { return "" }
	let seconds = Int(interval.rounded())
	return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
}
