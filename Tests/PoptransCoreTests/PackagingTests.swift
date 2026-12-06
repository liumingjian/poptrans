import Foundation
import Testing

@Suite("App Packaging & Local Code-Signing Guardrails", .serialized)
struct PackagingTests {
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // PoptransCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
    }

    // MARK: - Slice 1: Bundle Metadata (Resources/Info.plist)

    @Test("Resources/Info.plist defines LSUIElement menu-bar app metadata and Logo 2 icon")
    func infoPlistContainsRequiredBundleMetadata() throws {
        let plistURL = Self.repoRoot.appendingPathComponent("Resources/Info.plist")
        let data = try Data(contentsOf: plistURL)
        let raw = try PropertyListSerialization.propertyList(from: data, format: nil)
        let plist = try #require(raw as? [String: Any])

        #expect(plist["CFBundleIdentifier"] as? String == "com.liumingjian.poptrans")
        #expect(plist["CFBundleName"] as? String == "Poptrans")
        #expect(plist["CFBundleDisplayName"] as? String == "Poptrans")
        #expect(plist["CFBundleExecutable"] as? String == "Poptrans")
        #expect(plist["CFBundleIconFile"] as? String == "AppIcon")
        #expect(plist["CFBundlePackageType"] as? String == "APPL")
        #expect(plist["LSUIElement"] as? Bool == true)
        #expect(plist["LSMinimumSystemVersion"] as? String == "14.0")
        #expect(plist["NSHighResolutionCapable"] as? Bool == true)
        #expect((plist["CFBundleShortVersionString"] as? String)?.isEmpty == false)
        #expect((plist["CFBundleVersion"] as? String)?.isEmpty == false)
    }

    // MARK: - Slice 2: Logo 2 .icns Generation (scripts/generate-icon.swift)

    @Test("scripts/generate-icon.swift renders a valid multi-resolution Logo 2 AppIcon.icns")
    func generateIconProducesValidMultiResolutionIcns() throws {
        let tempDir = try makeTempDirectory(prefix: "poptrans-icon")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let icnsURL = tempDir.appendingPathComponent("AppIcon.icns")
        let scriptURL = Self.repoRoot.appendingPathComponent("scripts/generate-icon.swift")
        #expect(FileManager.default.fileExists(atPath: scriptURL.path))

        let generateResult = try runProcess(
            executable: "/usr/bin/swift",
            arguments: [scriptURL.path, icnsURL.path]
        )
        #expect(generateResult.exitCode == 0, "generate-icon.swift failed: \(generateResult.combinedOutput)")

        let icnsData = try Data(contentsOf: icnsURL)
        #expect(icnsData.count > 1024)
        #expect(String(data: icnsData.prefix(4), encoding: .ascii) == "icns")

        // Independently verify the generated .icns by unpacking it with Apple's iconutil
        let unpackedIconsetURL = tempDir.appendingPathComponent("Unpacked.iconset")
        let unpackResult = try runProcess(
            executable: "/usr/bin/iconutil",
            arguments: ["-c", "iconset", icnsURL.path, "-o", unpackedIconsetURL.path]
        )
        #expect(unpackResult.exitCode == 0, "iconutil unpack failed: \(unpackResult.combinedOutput)")

        let expectedPNGs = [
            "icon_16x16.png",
            "icon_16x16@2x.png",
            "icon_32x32.png",
            "icon_32x32@2x.png",
            "icon_128x128.png",
            "icon_128x128@2x.png",
            "icon_256x256.png",
            "icon_256x256@2x.png",
            "icon_512x512.png",
            "icon_512x512@2x.png",
        ]
        for filename in expectedPNGs {
            let pngURL = unpackedIconsetURL.appendingPathComponent(filename)
            let pngData = try Data(contentsOf: pngURL)
            #expect(pngData.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), "Invalid PNG header for \(filename)")
        }
    }

    // MARK: - Slice 3: Self-Contained .app Packaging (scripts/package-app.sh)

    @Test("scripts/package-app.sh assembles a clean, self-contained Poptrans.app bundle")
    func packageAppProducesMinimalSelfContainedBundle() throws {
        let tempDir = try makeTempDirectory(prefix: "poptrans-bundle")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Pass a standalone executable via --binary so we never nest `swift build` inside `swift test` (.build/.lock).
        let stubBinaryURL = tempDir.appendingPathComponent("PoptransStub")
        try "#!/bin/sh\nexit 0\n".write(to: stubBinaryURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stubBinaryURL.path)

        let appURL = tempDir.appendingPathComponent("Poptrans.app")
        let scriptURL = Self.repoRoot.appendingPathComponent("scripts/package-app.sh")
        #expect(FileManager.default.fileExists(atPath: scriptURL.path))

        let result = try runProcess(
            executable: "/usr/bin/env",
            arguments: ["bash", scriptURL.path, "--binary", stubBinaryURL.path, "--output", appURL.path]
        )
        #expect(result.exitCode == 0, "package-app.sh failed: \(result.combinedOutput)")

        let fm = FileManager.default
        let topLevelEntries = Set(try fm.contentsOfDirectory(atPath: appURL.path))
        #expect(topLevelEntries == ["Contents"])

        let contentsURL = appURL.appendingPathComponent("Contents")
        let contentsEntries = Set(try fm.contentsOfDirectory(atPath: contentsURL.path))
        #expect(contentsEntries == ["Info.plist", "MacOS", "PkgInfo", "Resources"])

        // Executable check
        let binaryURL = contentsURL.appendingPathComponent("MacOS/Poptrans")
        #expect(fm.isExecutableFile(atPath: binaryURL.path))

        // PkgInfo check
        let pkgInfo = try String(contentsOf: contentsURL.appendingPathComponent("PkgInfo"), encoding: .ascii)
        #expect(pkgInfo == "APPL????")

        // Bundled Info.plist check
        let bundledPlistData = try Data(contentsOf: contentsURL.appendingPathComponent("Info.plist"))
        let bundledPlist = try #require(
            try PropertyListSerialization.propertyList(from: bundledPlistData, format: nil) as? [String: Any]
        )
        #expect(bundledPlist["LSUIElement"] as? Bool == true)
        #expect(bundledPlist["CFBundleIdentifier"] as? String == "com.liumingjian.poptrans")
        #expect(bundledPlist["CFBundleIconFile"] as? String == "AppIcon")

        // Bundled AppIcon.icns check
        let bundledIcns = try Data(contentsOf: contentsURL.appendingPathComponent("Resources/AppIcon.icns"))
        #expect(String(data: bundledIcns.prefix(4), encoding: .ascii) == "icns")

        // No stray files in MacOS or Resources
        #expect(Set(try fm.contentsOfDirectory(atPath: contentsURL.appendingPathComponent("MacOS").path)) == ["Poptrans"])
        #expect(Set(try fm.contentsOfDirectory(atPath: contentsURL.appendingPathComponent("Resources").path)) == ["AppIcon.icns"])
    }

    // MARK: - Slice 4: Local Code-Signing & Install Guardrails (scripts/install.sh, ADR 0003)

    @Test("scripts/install.sh fails non-zero with Keychain creation guide when signing identity is missing (no ad-hoc fallback)")
    func installScriptFailsWithGuidanceWhenIdentityMissing() throws {
        let tempDir = try makeTempDirectory(prefix: "poptrans-install-missing")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let scriptURL = Self.repoRoot.appendingPathComponent("scripts/install.sh")
        #expect(FileManager.default.fileExists(atPath: scriptURL.path))

        let result = try runProcess(
            executable: "/usr/bin/env",
            arguments: ["bash", scriptURL.path, "--dest", tempDir.path, "--no-launch"],
            environment: ["POPTRANS_SIGN_IDENTITY": "Poptrans Nonexistent Identity 99999"]
        )

        #expect(result.exitCode != 0)
        #expect(result.combinedOutput.contains("Poptrans Local Code Sign"))
        #expect(result.combinedOutput.contains("Self-Signed Root"))
        #expect(result.combinedOutput.contains("Code Signing"))
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("Poptrans.app").path))
    }

    @Test("scripts/install.sh rejects explicit ad-hoc signing identity '-' per ADR 0003")
    func installScriptRejectsAdHocSigning() throws {
        let tempDir = try makeTempDirectory(prefix: "poptrans-install-adhoc")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let scriptURL = Self.repoRoot.appendingPathComponent("scripts/install.sh")
        let result = try runProcess(
            executable: "/usr/bin/env",
            arguments: ["bash", scriptURL.path, "--dest", tempDir.path, "--no-launch"],
            environment: ["POPTRANS_SIGN_IDENTITY": "-"]
        )

        #expect(result.exitCode != 0)
        #expect(result.combinedOutput.localizedCaseInsensitiveContains("ad-hoc"))
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("Poptrans.app").path))
    }

    @Test("scripts/install.sh --help documents destination override and signing identity configuration")
    func installScriptHelpDocumentsFlags() throws {
        let scriptURL = Self.repoRoot.appendingPathComponent("scripts/install.sh")
        let result = try runProcess(
            executable: "/usr/bin/env",
            arguments: ["bash", scriptURL.path, "--help"]
        )

        #expect(result.exitCode == 0)
        #expect(result.combinedOutput.contains("--dest"))
        #expect(result.combinedOutput.contains("--identity"))
        #expect(result.combinedOutput.contains("POPTRANS_SIGN_IDENTITY"))
        #expect(result.combinedOutput.contains("--no-launch"))
    }

    // MARK: - Slice 5: Distributable .dmg Packaging (scripts/package-dmg.sh)

    @Test("scripts/package-dmg.sh builds a signed Poptrans .dmg with Applications symlink and sha256")
    func packageDmgProducesMountableDiskImageWithChecksum() throws {
        let tempDir = try makeTempDirectory(prefix: "poptrans-dmg")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Assemble a minimal .app using a stub executable to avoid nesting swift build inside swift test.
        let stubBinaryURL = tempDir.appendingPathComponent("PoptransStub")
        try "#!/bin/sh\nexit 0\n".write(to: stubBinaryURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stubBinaryURL.path)

        let appURL = tempDir.appendingPathComponent("Poptrans.app")
        let packageAppScript = Self.repoRoot.appendingPathComponent("scripts/package-app.sh")
        let appResult = try runProcess(
            executable: "/usr/bin/env",
            arguments: ["bash", packageAppScript.path, "--binary", stubBinaryURL.path, "--output", appURL.path]
        )
        #expect(appResult.exitCode == 0, "package-app.sh failed: \(appResult.combinedOutput)")

        let dmgURL = tempDir.appendingPathComponent("Poptrans-1.0.0-arm64.dmg")
        let shaURL = tempDir.appendingPathComponent("Poptrans-1.0.0-arm64.dmg.sha256")
        let dmgScript = Self.repoRoot.appendingPathComponent("scripts/package-dmg.sh")
        #expect(FileManager.default.fileExists(atPath: dmgScript.path))

        let dmgResult = try runProcess(
            executable: "/usr/bin/env",
            arguments: [
                "bash", dmgScript.path,
                "--app", appURL.path,
                "--version", "1.0.0",
                "--output", dmgURL.path,
            ]
        )
        #expect(dmgResult.exitCode == 0, "package-dmg.sh failed: \(dmgResult.combinedOutput)")

        let fm = FileManager.default
        #expect(fm.fileExists(atPath: dmgURL.path))
        #expect(fm.fileExists(atPath: shaURL.path))

        // Verify SHA-256 checksum file validates against the DMG
        let shasumResult = try runProcess(
            executable: "/usr/bin/shasum",
            arguments: ["-a", "256", "-c", shaURL.path],
            workingDirectory: tempDir
        )
        #expect(shasumResult.exitCode == 0, "shasum verification failed: \(shasumResult.combinedOutput)")

        // Mount the DMG read-only and verify its contents and ad-hoc signature
        let mountPoint = tempDir.appendingPathComponent("mount", isDirectory: true)
        try fm.createDirectory(at: mountPoint, withIntermediateDirectories: true)

        let attachResult = try runProcess(
            executable: "/usr/bin/hdiutil",
            arguments: ["attach", dmgURL.path, "-nobrowse", "-readonly", "-mountpoint", mountPoint.path]
        )
        #expect(attachResult.exitCode == 0, "hdiutil attach failed: \(attachResult.combinedOutput)")
        defer {
            _ = try? runProcess(
                executable: "/usr/bin/hdiutil",
                arguments: ["detach", mountPoint.path, "-force"]
            )
        }

        let entries = Set(try fm.contentsOfDirectory(atPath: mountPoint.path).filter { !$0.hasPrefix(".") })
        #expect(entries == ["Poptrans.app", "Applications"])

        let appsLinkTarget = try fm.destinationOfSymbolicLink(
            atPath: mountPoint.appendingPathComponent("Applications").path
        )
        #expect(appsLinkTarget == "/Applications")

        let mountedAppURL = mountPoint.appendingPathComponent("Poptrans.app")
        let verifySign = try runProcess(
            executable: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", mountedAppURL.path]
        )
        #expect(verifySign.exitCode == 0, "mounted Poptrans.app failed codesign verify: \(verifySign.combinedOutput)")
    }

    @Test("scripts/package-dmg.sh --help documents output, version, app, and sign-identity flags")
    func packageDmgHelpDocumentsFlags() throws {
        let dmgScript = Self.repoRoot.appendingPathComponent("scripts/package-dmg.sh")
        let result = try runProcess(
            executable: "/usr/bin/env",
            arguments: ["bash", dmgScript.path, "--help"]
        )

        #expect(result.exitCode == 0)
        #expect(result.combinedOutput.contains("--output"))
        #expect(result.combinedOutput.contains("--version"))
        #expect(result.combinedOutput.contains("--app"))
        #expect(result.combinedOutput.contains("--sign-identity"))
    }

    // MARK: - Helpers

    private struct ProcessOutput {
        let exitCode: Int32
        let stdout: String
        let stderr: String

        var combinedOutput: String {
            [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    private func makeTempDirectory(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func runProcess(
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        workingDirectory: URL? = nil
    ) throws -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory ?? Self.repoRoot

        if let environment {
            var merged = ProcessInfo.processInfo.environment
            for (key, value) in environment {
                merged[key] = value
            }
            process.environment = merged
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return ProcessOutput(
            exitCode: process.terminationStatus,
            stdout: String(data: stdoutData, encoding: .utf8) ?? "",
            stderr: String(data: stderrData, encoding: .utf8) ?? ""
        )
    }
}
