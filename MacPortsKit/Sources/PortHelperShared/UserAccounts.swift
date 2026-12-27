//
//  UserAccounts.swift
//  MacPortsKit
//
//  Shared by the app and the privileged helper.
//

import Darwin

public enum UserAccounts {
	
	private static let administratorGroup: gid_t = 80
	
	/// Whether the user is root or a member of the `admin` group, directly or through another group. Anything that cannot be looked up counts as no.
	public static func isAdministrator(_ user: uid_t) -> Bool {
		if user == 0 { return true }
		guard let account = getpwuid(user) else { return false }
		var groups = [Int32](repeating: 0, count: 1024)
		var count = Int32(groups.count)
		guard getgrouplist(account.pointee.pw_name, Int32(bitPattern: account.pointee.pw_gid), &groups, &count) != -1 else { return false }
		return groups.prefix(Int(count)).contains(Int32(administratorGroup))
	}
	
}
