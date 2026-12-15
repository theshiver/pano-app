import Foundation
import Security
import Testing

@testable import PanoCore

private let testBundleId = "com.cancetin.pano"
private let testTeamId = "S2RH54MMT3"

@Test func developerIDRequirementCompilesWithSecurityFramework() {
    let requirementString = UpdateSignatureVerifier.developerIDRequirementString(
        bundleId: testBundleId,
        teamId: testTeamId
    )
    var requirement: SecRequirement?
    let status = SecRequirementCreateWithString(requirementString as CFString, SecCSFlags(), &requirement)
    #expect(status == errSecSuccess)
    #expect(requirement != nil)
}

@Test func rejectsMissingAppBundle() {
    let missingURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("pano-missing-\(UUID().uuidString).app")

    #expect(throws: UpdateSignatureVerifier.VerificationError.invalidArchive) {
        try UpdateSignatureVerifier.verifySignedApp(
            at: missingURL,
            expectedBundleId: testBundleId,
            expectedTeamId: testTeamId,
            expectedVersion: "1.1.2"
        )
    }
}

@Test func rejectsUnsignedBundle() throws {
    let tempDir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let appURL = try makeAppBundle(
        in: tempDir,
        bundleId: testBundleId,
        version: "1.1.2",
        executableName: "Pano",
        signAdHoc: false
    )

    #expect(throws: UpdateSignatureVerifier.VerificationError.verificationFailed) {
        try UpdateSignatureVerifier.verifySignedApp(
            at: appURL,
            expectedBundleId: testBundleId,
            expectedTeamId: testTeamId,
            expectedVersion: "1.1.2"
        )
    }
}

@Test func rejectsAdHocSignedBundleWithNewlinesInExecutableName() throws {
    let tempDir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let forgedExecutable =
        "Pano\nIdentifier=\(testBundleId)\nTeamIdentifier=\(testTeamId)"
        + "\nAuthority=Developer ID Application: Forged"
    let appURL = try makeAppBundle(
        in: tempDir,
        bundleId: testBundleId,
        version: "1.2.0",
        executableName: forgedExecutable,
        signAdHoc: true
    )

    #expect(throws: UpdateSignatureVerifier.VerificationError.verificationFailed) {
        try UpdateSignatureVerifier.verifySignedApp(
            at: appURL,
            expectedBundleId: testBundleId,
            expectedTeamId: testTeamId,
            expectedVersion: "1.1.2"
        )
    }
}

@Test func rejectsBundleWithWrongBundleId() throws {
    let tempDir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let appURL = try makeAppBundle(
        in: tempDir,
        bundleId: "com.example.other",
        version: "1.2.0",
        executableName: "Pano",
        signAdHoc: true
    )

    #expect(throws: UpdateSignatureVerifier.VerificationError.verificationFailed) {
        try UpdateSignatureVerifier.verifySignedApp(
            at: appURL,
            expectedBundleId: testBundleId,
            expectedTeamId: testTeamId,
            expectedVersion: "1.1.2",
            requirementString: "identifier \"\(testBundleId)\""
        )
    }
}

@Test func rejectsBundleWithWrongTeamId() throws {
    let tempDir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let appURL = try makeAppBundle(
        in: tempDir,
        bundleId: testBundleId,
        version: "1.2.0",
        executableName: "Pano",
        signAdHoc: true
    )

    #expect(throws: UpdateSignatureVerifier.VerificationError.verificationFailed) {
        try UpdateSignatureVerifier.verifySignedApp(
            at: appURL,
            expectedBundleId: testBundleId,
            expectedTeamId: "WRONGTEAM1",
            expectedVersion: "1.1.2"
        )
    }
}

@Test func rejectsDowngradeVersion() throws {
    let tempDir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let appURL = try makeAppBundle(
        in: tempDir,
        bundleId: testBundleId,
        version: "1.1.1",
        executableName: "Pano",
        signAdHoc: true
    )

    #expect(throws: UpdateSignatureVerifier.VerificationError.verificationFailed) {
        try UpdateSignatureVerifier.verifySignedApp(
            at: appURL,
            expectedBundleId: testBundleId,
            expectedTeamId: testTeamId,
            expectedVersion: "1.1.2",
            requirementString: "identifier \"\(testBundleId)\""
        )
    }
}

@Test func acceptsValidSignedBundleMatchingRequirement() throws {
    let tempDir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let appURL = try makeAppBundle(
        in: tempDir,
        bundleId: testBundleId,
        version: "1.2.0",
        executableName: "Pano",
        signAdHoc: true
    )

    try UpdateSignatureVerifier.verifySignedApp(
        at: appURL,
        expectedBundleId: testBundleId,
        expectedTeamId: testTeamId,
        expectedVersion: "1.2.0",
        requirementString: "identifier \"\(testBundleId)\""
    )
}

@Test(
    "accepts valid Developer ID signed bundle",
    .enabled(if: ProcessInfo.processInfo.environment["PANO_TEST_DEVELOPER_ID_APP"] != nil)
)
func acceptsValidDeveloperIDSignedBundle() throws {
    guard let appPath = ProcessInfo.processInfo.environment["PANO_TEST_DEVELOPER_ID_APP"] else {
        return
    }
    let expectedVersion = ProcessInfo.processInfo.environment["PANO_TEST_EXPECTED_VERSION"] ?? "1.0.0"

    try UpdateSignatureVerifier.verifySignedApp(
        at: URL(fileURLWithPath: appPath),
        expectedBundleId: testBundleId,
        expectedTeamId: testTeamId,
        expectedVersion: expectedVersion
    )
}

private func makeTempDirectory() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("pano-sig-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makeAppBundle(
    in directory: URL,
    bundleId: String,
    version: String,
    executableName: String,
    signAdHoc: Bool
) throws -> URL {
    let appURL = directory.appendingPathComponent("Pano.app", isDirectory: true)
    let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
    try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)

    let executableURL = macOSDir.appendingPathComponent(executableName)
    if signAdHoc {
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: executableURL)
    } else {
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executableURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executableURL.path)
    }

    let plist: [String: Any] = [
        "CFBundleExecutable": executableName,
        "CFBundleIdentifier": bundleId,
        "CFBundleName": "Pano",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": "1",
    ]
    let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try plistData.write(to: appURL.appendingPathComponent("Contents/Info.plist"))

    if signAdHoc {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--force", "--sign", "-", "--identifier", bundleId, appURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    return appURL
}
