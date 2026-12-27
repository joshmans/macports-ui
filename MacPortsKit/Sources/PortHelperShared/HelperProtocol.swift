//
//  HelperProtocol.swift
//  MacPortsKit
//
//  Shared by the app and the privileged helper.
//

import Foundation
import Security

public enum HelperConstants {
	
	/// The launchd label and Mach service name of the helper.
	public static let machServiceName = "com.otstechs.macportsui.helper"
	
	/// The launch daemon property list embedded in the app at `Contents/Library/LaunchDaemons`.
	public static let daemonPlistName = "com.otstechs.macportsui.helper.plist"
	
	/// The bundle identifier of the app that is allowed to talk to the helper.
	public static let appIdentifier = "com.otstechs.macportsui"
	
	/// The code signing identifier of the helper executable.
	public static let helperIdentifier = "com.otstechs.macportsui.helper"
	
	/// Bump when the protocol changes, so the app can tell an outdated helper from a current one.
	public static let protocolVersion = "6"
	
	/// The oldest app build (`CFBundleVersion`) the helper talks to. Raise it when an older build should no longer be trusted.
	public static let minimumAppBuild = "7"
	
	/// Whether the helper may be used on this version of macOS.
	///
	/// launchd enforces the `SpawnConstraint` that keeps anything else from being started as the helper from macOS 14 on.
	public static func isSupported(_ version: OperatingSystemVersion) -> Bool {
		version.majorVersion >= 14
	}
	
	/// Entitlements that let other code get into a signed process. No peer may carry one.
	static let forbiddenEntitlements = [
		"com.apple.security.get-task-allow",
		"com.apple.security.cs.allow-dyld-environment-variables",
		"com.apple.security.cs.disable-library-validation",
		"com.apple.security.cs.disable-executable-page-protection",
		"com.apple.security.cs.allow-unsigned-executable-memory"
	]
	
	/// The code signing requirement a peer must satisfy: signed by the given team with the given identifier.
	///
	/// Returns `nil` without a team identifier, which means ad-hoc signed builds never get privileged access.
	public static func requirement(identifier: String, teamIdentifier: String?, minimumBuild: String? = nil) -> String? {
		guard let team = teamIdentifier, team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil else { return nil }
		let clean = forbiddenEntitlements.map { " and !(entitlement[\"\($0)\"] exists)" }.joined()
		let signed = "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\"" + clean
		return minimumBuild.map { "\(signed) and info[CFBundleVersion] >= \"\($0)\"" } ?? signed
	}
	
}

/// Receives output while a port command is still running. Implemented by the app.
@objc public protocol PortOutputReceiver {
	
	func receive(output: String)
	
}

/// What the app can ask the helper to do.
@objc public protocol PortHelperProtocol {
	
	/// The protocol version the helper implements.
	func protocolVersion(reply: @escaping (String) -> Void)
	
	/// Runs `port` with the given arguments, if they are one of the allowed `PortAction` shapes. Output is sent to the receiver as it appears; the reply carries the exit status and the complete output. The token names the job, for `stop`.
	func runPort(arguments: [String], token: String, receiver: PortOutputReceiver, reply: @escaping (Int32, String) -> Void)
	
	/// Stops the command running for the token, and refuses to start any more for it. It can only ever affect commands the helper itself started.
	func stop(token: String)
	
}

/// The XPC interface, with the receiver passed as a remote object.
public func makePortHelperInterface() -> NSXPCInterface {
	let interface = NSXPCInterface(with: PortHelperProtocol.self)
	interface.setInterface(NSXPCInterface(with: PortOutputReceiver.self),
						   for: #selector(PortHelperProtocol.runPort(arguments:token:receiver:reply:)), argumentIndex: 2, ofReply: false)
	return interface
}

public enum CodeSigning {
	
	/// The team identifier the running executable was signed with, if any.
	public static var ownTeamIdentifier: String? {
		var code: SecCode?
		var staticCode: SecStaticCode?
		var information: CFDictionary?
		guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
			  SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
			  SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
			  let dictionary = information as? [String: Any] else { return nil }
		return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
	}
	
}