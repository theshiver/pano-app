import Foundation
import Security

public enum UpdateSignatureVerifier {
    public enum VerificationError: Error, Equatable, Sendable {
        case invalidArchive
        case verificationFailed
    }

    public static func developerIDRequirementString(bundleId: String, teamId: String) -> String {
        "anchor apple generic"
            + " and identifier \"\(bundleId)\""
            + " and certificate 1[field.1.2.840.113635.100.6.2.6]"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13]"
            + " and certificate leaf[subject.OU] = \"\(teamId)\""
    }

    public static func verifySignedApp(
        at appURL: URL,
        expectedBundleId: String,
        expectedTeamId: String,
        expectedVersion: String,
        requirementString: String? = nil
    ) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: appURL.path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else {
            throw VerificationError.invalidArchive
        }

        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(appURL as CFURL, SecCSFlags(), &staticCode)
        guard createStatus == errSecSuccess, let staticCode else {
            throw VerificationError.verificationFailed
        }

        let requirementText =
            requirementString ?? developerIDRequirementString(bundleId: expectedBundleId, teamId: expectedTeamId)
        var requirement: SecRequirement?
        let requirementStatus = SecRequirementCreateWithString(
            requirementText as CFString,
            SecCSFlags(),
            &requirement
        )
        guard requirementStatus == errSecSuccess, let requirement else {
            throw VerificationError.verificationFailed
        }

        let flags = SecCSFlags(
            rawValue: UInt32(kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures)
        )
        let validityStatus = SecStaticCodeCheckValidityWithErrors(staticCode, flags, requirement, nil)
        guard validityStatus == errSecSuccess else {
            throw VerificationError.verificationFailed
        }

        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        let rawPlist: Any
        do {
            let plistData = try Data(contentsOf: plistURL)
            rawPlist = try PropertyListSerialization.propertyList(from: plistData, format: nil)
        } catch {
            throw VerificationError.verificationFailed
        }

        guard let plist = rawPlist as? [String: Any],
            let bundleId = plist["CFBundleIdentifier"] as? String,
            bundleId == expectedBundleId,
            let shortVersion = plist["CFBundleShortVersionString"] as? String,
            let mountedVersion = AppVersion(shortVersion),
            let targetVersion = AppVersion(expectedVersion),
            mountedVersion >= targetVersion
        else {
            throw VerificationError.verificationFailed
        }
    }
}
