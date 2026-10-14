//
//  AccountCheck.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.10.26.
//

import Darwin
import Foundation
import OpenDirectory

/// Checks a password against a local account before the helper keeps it: right password, and an administrator
/// (only administrators can use `sudo`). Uses Open Directory, the same check the login window does.
enum AccountCheck {
    enum Failure: Error, Equatable {
        case unknownAccount
        case wrongPassword
        case notAnAdministrator

        var message: String {
            switch self {
            case .unknownAccount: "Couldn’t find your account on this Mac."
            case .wrongPassword: "That password isn’t correct. Try again."
            case .notAnAdministrator: "Couldn’t save the password because your account isn’t allowed to make changes to this Mac. Ask the person who manages it."
            }
        }
    }

    /// The short name of the account `uid`.
    static func userName(of uid: uid_t) -> String? {
        guard let entry = getpwuid(uid), let name = entry.pointee.pw_name else { return nil }
        return String(cString: name)
    }

    static func verify(user: String, password: String) throws(Failure) {
        let record: ODRecord
        let node: ODNode
        do {
            node = try ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication))
            record = try node.record(withRecordType: kODRecordTypeUsers, name: user, attributes: nil)
        } catch {
            throw .unknownAccount
        }
        do {
            try record.verifyPassword(password)
        } catch {
            throw .wrongPassword
        }
        do {
            let admins = try node.record(withRecordType: kODRecordTypeGroups, name: "admin", attributes: nil)
            try admins.isMemberRecord(record)
        } catch {
            throw .notAnAdministrator
        }
    }
}
