//
//  RootEnvironment.swift
//  MacPortsKit
//
//  Shared by the app and the privileged helper.
//

import Foundation

/// The environment `port` gets when it runs as root.
///
/// MacPorts reads settings from `$HOME/.macports`, so root must never be given a user's home. Nothing else is inherited either.
public enum RootEnvironment {
	
	public static let variables = [
		"PATH": "/opt/local/bin:/opt/local/sbin:/usr/bin:/bin:/usr/sbin:/sbin",
		"HOME": "/var/root",
		"LANG": "en_US.UTF-8"
	]
	
}
