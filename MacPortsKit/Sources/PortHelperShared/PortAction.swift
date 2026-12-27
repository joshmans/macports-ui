//
//  PortAction.swift
//  MacPortsKit
//
//  Shared by the app and the privileged helper. It must only depend on Foundation.
//

import Foundation

/// The only things that may ever be run as root through the `port` command.
///
/// Both the prompting fallback and the privileged helper accept nothing but these shapes. The helper re-validates every request it receives with `init(arguments:)`, so a compromised or buggy client cannot make it run anything else.
public enum PortAction: Equatable {
	
	/// Refreshes the port index.
	case selfUpdate
	
	/// Installs ports. With `binaryOnly` (`-b`) it fails instead of compiling when no prebuilt archive exists.
	case install(ports: [String], variants: [String], binaryOnly: Bool)
	
	/// Upgrades ports. With `binaryOnly` (`-b`) it fails instead of compiling when no prebuilt archive exists.
	case upgrade(ports: [String], binaryOnly: Bool)
	
	/// Uninstalls one port.
	case uninstall(port: String)
	
	/// Uninstalls every inactive version of every port.
	case uninstallInactive
	
	
	// MARK: - Validation
	
	/// The largest number of ports in a single action.
	public static let maximumPorts = 200
	
	/// Names MacPorts treats as sets of ports (`port uninstall installed` removes everything). They are never a valid single port.
	static let reservedNames: Set<String> = [
		"all", "installed", "uninstalled", "active", "inactive", "actinact", "outdated", "obsolete",
		"requested", "unrequested", "leaves", "rleaves", "current",
		// Operators: `port` reads `not installed` as every port that is not installed.
		"not", "and", "or"
	]
	
	/// Whether a name is safe to pass to the `port` command.
	public static func isValidPortName(_ name: String) -> Bool {
		!reservedNames.contains(name.lowercased()) && name.count <= 100 && name.range(of: "\\A[A-Za-z0-9][A-Za-z0-9._+-]*\\z", options: .regularExpression) != nil
	}
	
	/// Whether a string is a single variant such as `+x11` or `-quartz`.
	public static func isValidVariant(_ variant: String) -> Bool {
		variant.count <= 60 && variant.range(of: "\\A[+-][A-Za-z0-9_]+\\z", options: .regularExpression) != nil
	}
	
	
	// MARK: - Arguments
	
	/// The arguments for the `port` command, or `nil` if the action is not valid.
	public var arguments: [String]? {
		switch self {
		case .selfUpdate:
			return ["-N", "selfupdate"]
			
		case .install(let ports, let variants, let binaryOnly):
			guard Self.areValid(ports: ports), variants.allSatisfy(Self.isValidVariant),
				  variants.isEmpty || ports.count == 1 else { return nil }
			// -p continues with the remaining ports if one fails.
			return ["-N", "-p"] + (binaryOnly ? ["-b"] : []) + ["install"] + ports + variants
			
		case .upgrade(let ports, let binaryOnly):
			guard Self.areValid(ports: ports) else { return nil }
			return ["-N"] + (binaryOnly ? ["-b"] : []) + ["upgrade"] + ports
			
		case .uninstall(let port):
			guard Self.isValidPortName(port) else { return nil }
			return ["-N", "uninstall", port]
			
		case .uninstallInactive:
			return ["-N", "uninstall", "inactive"]
		}
	}
	
	private static func areValid(ports: [String]) -> Bool {
		!ports.isEmpty && ports.count <= maximumPorts && ports.allSatisfy(isValidPortName)
	}
	
	/// Parses an argument vector back into an action. Returns `nil` for anything that is not exactly one of the allowed shapes.
	public init?(arguments: [String]) {
		var rest = arguments[...]
		guard rest.first == "-N" else { return nil }
		rest = rest.dropFirst()
		
		if rest == ["uninstall", "inactive"] {
			self = .uninstallInactive
			return
		}
		
		if rest == ["selfupdate"] {
			self = .selfUpdate
			return
		}
		
		if rest.first == "upgrade" || rest.starts(with: ["-b", "upgrade"]) {
			let binaryOnly = rest.first == "-b"
			let action = PortAction.upgrade(ports: Array(rest.dropFirst(binaryOnly ? 2 : 1)), binaryOnly: binaryOnly)
			guard action.arguments == arguments else { return nil }
			self = action
			return
		}
		
		if rest.first == "uninstall", rest.count == 2 {
			let action = PortAction.uninstall(port: rest[rest.startIndex + 1])
			guard action.arguments == arguments else { return nil }
			self = action
			return
		}
		
		if rest.first == "-p" {
			rest = rest.dropFirst()
			var binaryOnly = false
			if rest.first == "-b" { binaryOnly = true; rest = rest.dropFirst() }
			guard rest.first == "install" else { return nil }
			let tail = Array(rest.dropFirst())
			let ports = Array(tail.prefix { !$0.hasPrefix("+") && !$0.hasPrefix("-") })
			let variants = Array(tail.dropFirst(ports.count))
			let action = PortAction.install(ports: ports, variants: variants, binaryOnly: binaryOnly)
			guard action.arguments == arguments else { return nil }
			self = action
			return
		}
		
		return nil
	}
	
}
