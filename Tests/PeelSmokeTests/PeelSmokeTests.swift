import Foundation
import Testing
import UniformTypeIdentifiers
import PeelAppBundle
import PeelKit

@Suite("Peel App & Embedded CLI Verification")
struct PeelSmokeTests {

    @Test("Embedded peel binary executes version and exits 0")
    func embeddedPeelVersion() async throws {
        let peelURL = BundledApp.embeddedPeelURL
        #expect(FileManager.default.isExecutableFile(atPath: peelURL.path))

        let runner = try PeelRunner(binaryURL: peelURL)
        let ver = try await runner.version()
        #expect(ver.hasPrefix("peel v"))
    }

    @Test("Assembled Peel.app bundle is under 5 MB and declares UTIs & document types")
    func bundleSizeAndInfoPlist() throws {
        let appURL = BundledApp.appURL
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: appURL.appendingPathComponent("Contents/MacOS/Peel").path))
        #expect(fm.fileExists(atPath: appURL.appendingPathComponent("Contents/Resources/peel").path))
        #expect(fm.fileExists(atPath: appURL.appendingPathComponent("Contents/Resources/AppIcon.icns").path))

        var totalBytes: Int64 = 0
        if let enumerator = fm.enumerator(at: appURL, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let fileURL as URL in enumerator {
                totalBytes += Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        #expect(totalBytes > 0)
        #expect(totalBytes < 5 * 1024 * 1024, "App bundle size (\(totalBytes) bytes) must be < 5 MB")

        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        let plistData = try Data(contentsOf: plistURL)
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
        )
        let docTypes = try #require(plist["CFBundleDocumentTypes"] as? [[String: Any]])
        let importedTypes = try #require(plist["UTImportedTypeDeclarations"] as? [[String: Any]])
        #expect(!docTypes.isEmpty)
        #expect(!importedTypes.isEmpty)
    }

    @Test("Peel formats catalog populates required creation formats")
    func formatsCatalog() async throws {
        let runner = try PeelRunner(binaryURL: BundledApp.embeddedPeelURL)
        let catalog = try await runner.formats()
        let names = Set(catalog.createFormats.map(\.name))

        let required: [String] = [
            "7z", "zip", "tar", "tar.gz", "tar.bz2", "tar.xz", "tar.zst",
            "gzip", "bzip2", "xz", "zstd", "brotli", "lz4", "dmg", "iso", "wim"
        ]
        for fmt in required {
            #expect(names.contains(fmt), "Missing creation format \(fmt)")
        }
        #expect(catalog.createFormats.first?.name == "7z")
    }

    @Test("Output naming & collision handling matches Finder/Keka convention")
    func archiveNamingAndCollisions() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("peel-naming-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let folder = tmp.appendingPathComponent("MyProject", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        // Single item -> <item name>.7z
        let first = ArchiveNaming.compressOutputURL(for: [folder], formatExtension: "7z")
        #expect(first.lastPathComponent == "MyProject.7z")

        // Create collision -> MyProject 2.7z -> MyProject 3.7z
        try Data().write(to: first)
        let second = ArchiveNaming.compressOutputURL(for: [folder], formatExtension: "7z")
        #expect(second.lastPathComponent == "MyProject 2.7z")
        try Data().write(to: second)
        let third = ArchiveNaming.compressOutputURL(for: [folder], formatExtension: "7z")
        #expect(third.lastPathComponent == "MyProject 3.7z")

        // Multiple items -> Archive.zip, Archive 2.zip
        let fileB = tmp.appendingPathComponent("Notes.txt")
        try Data("hi".utf8).write(to: fileB)
        let multi1 = ArchiveNaming.compressOutputURL(for: [folder, fileB], formatExtension: "zip")
        #expect(multi1.lastPathComponent == "Archive.zip")
        try Data().write(to: multi1)
        let multi2 = ArchiveNaming.compressOutputURL(for: [folder, fileB], formatExtension: "zip")
        #expect(multi2.lastPathComponent == "Archive 2.zip")
    }

    @Test("Split size validator catches Info-ZIP < 64 KB limit before invoking CLI")
    func splitValidation() throws {
        #expect(try SplitSizeValidator.validate(valueText: "", unit: .mb, formatName: "zip") == nil)
        #expect(try SplitSizeValidator.validate(valueText: "100", unit: .kb, formatName: "zip") == "100k")
        #expect(try SplitSizeValidator.validate(valueText: "10", unit: .mb, formatName: "7z") == "10m")
        #expect(try SplitSizeValidator.validate(valueText: "1", unit: .gb, formatName: "7z") == "1g")

        // 32 KB on zip must throw zipTooSmall
        #expect(throws: SplitValidationError.zipTooSmall) {
            _ = try SplitSizeValidator.validate(valueText: "32", unit: .kb, formatName: "zip")
        }
        // 32 KB on 7z is permitted
        #expect(try SplitSizeValidator.validate(valueText: "32", unit: .kb, formatName: "7z") == "32k")
    }

    @Test("Folder roundtrip: compress to .7z, relative folder entries, extract & clean diff")
    func folderRoundtrip7z() async throws {
        let runner = try PeelRunner(binaryURL: BundledApp.embeddedPeelURL)
        let catalog = try await runner.formats()

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("peel-rt-\(UUID().uuidString)", isDirectory: true)
        let srcFolder = tmp.appendingPathComponent("SampleFolder", isDirectory: true)
        let nested = srcFolder.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        try Data("alpha\n".utf8).write(to: srcFolder.appendingPathComponent("one.txt"))
        try Data("beta\n".utf8).write(to: nested.appendingPathComponent("two.txt"))

        // Inspect folder -> not an archive (compress)
        let folderInspection = try await runner.inspect(srcFolder, catalog: catalog)
        #expect(!folderInspection.isArchive)

        let outArchive = ArchiveNaming.compressOutputURL(for: [srcFolder], formatExtension: "7z")
        let createdURL = try await runner.compress(inputs: [srcFolder], output: outArchive, format: "7z")
        #expect(createdURL.path == outArchive.path)
        #expect(FileManager.default.fileExists(atPath: createdURL.path))

        // Verify archive contains relative `SampleFolder/...` entries and NO absolute paths
        let listing = try await runner.list(archive: createdURL)
        #expect(listing.contains { $0.contains("SampleFolder") })
        #expect(!listing.contains { $0.contains(tmp.path) })

        // Inspect created .7z -> recognized as archive (extract)
        let archiveInspection = try await runner.inspect(createdURL, catalog: catalog)
        #expect(archiveInspection.isArchive)
        #expect(archiveInspection.detectedFormat == "7z")

        // Extract beside existing SampleFolder -> collision-safe `SampleFolder 2`
        let extractDir = ArchiveNaming.extractOutputDirectoryURL(
            for: createdURL,
            knownExtensions: catalog.allExtensions
        )
        #expect(extractDir.lastPathComponent == "SampleFolder 2")
        let extractedRoot = try await runner.extract(
            archive: createdURL,
            outputDir: extractDir,
            password: nil,
            inspection: archiveInspection
        )

        // Run `diff -r` between original folder and extracted folder
        let diff = Process()
        diff.executableURL = URL(fileURLWithPath: "/usr/bin/diff")
        diff.arguments = ["-r", srcFolder.path, extractedRoot.appendingPathComponent("SampleFolder").path]
        try diff.run()
        diff.waitUntilExit()
        #expect(diff.terminationStatus == 0)
    }

    @Test("Encrypted roundtrip: unauthenticated attempt triggers password prompt, wrong password surfaces CLI error, right password succeeds")
    func encryptedRoundtrip() async throws {
        let runner = try PeelRunner(binaryURL: BundledApp.embeddedPeelURL)
        let catalog = try await runner.formats()

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("peel-enc-\(UUID().uuidString)", isDirectory: true)
        let srcFolder = tmp.appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: srcFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        try Data("top secret payload 12345".utf8).write(to: srcFolder.appendingPathComponent("secret.txt"))

        let encArchive = tmp.appendingPathComponent("Vault.7z")
        _ = try await runner.compress(
            inputs: [srcFolder],
            output: encArchive,
            format: "7z",
            password: "correct-horse-battery"
        )

        let inspection = try await runner.inspect(encArchive, catalog: catalog)
        let outDir = tmp.appendingPathComponent("ExtractedVault", isDirectory: true)

        // 1. No password -> throws passwordRequired so UI displays password prompt
        var triggeredPrompt = false
        do {
            _ = try await runner.extract(
                archive: encArchive,
                outputDir: outDir,
                password: nil,
                inspection: inspection
            )
        } catch PeelCLIError.passwordRequired {
            triggeredPrompt = true
        }
        #expect(triggeredPrompt)

        // 2. Wrong password -> throws commandFailed carrying verbatim `Error: ...` CLI stderr
        var wrongPasswordError: String?
        do {
            _ = try await runner.extract(
                archive: encArchive,
                outputDir: outDir,
                password: "wrong-password",
                inspection: inspection
            )
        } catch let err as PeelCLIError {
            wrongPasswordError = err.cliMessage
        }
        #expect(wrongPasswordError?.hasPrefix("Error: ") == true)

        // 3. Correct password -> succeeds and matches original
        let extracted = try await runner.extract(
            archive: encArchive,
            outputDir: outDir,
            password: "correct-horse-battery",
            inspection: inspection
        )
        let restoredText = try String(
            contentsOf: extracted.appendingPathComponent("Vault/secret.txt"),
            encoding: .utf8
        )
        #expect(restoredText == "top secret payload 12345")
    }

    @Test("Multi-volume split .7z.001 inspection and extraction roundtrip")
    func multiVolumeSplit7zRoundtrip() async throws {
        let runner = try PeelRunner(binaryURL: BundledApp.embeddedPeelURL)
        let catalog = try await runner.formats()

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("peel-split-\(UUID().uuidString)", isDirectory: true)
        let srcFolder = tmp.appendingPathComponent("ChunkedData", isDirectory: true)
        try FileManager.default.createDirectory(at: srcFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 220 KB deterministic pseudo-random data so `-s 100k` produces .001, .002, .003
        var bytes = [UInt8](repeating: 0, count: 220 * 1024)
        var state: UInt64 = 0xDEADBEEFCAFEBABE
        for i in bytes.indices {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            bytes[i] = UInt8(truncatingIfNeeded: state >> 33)
        }
        let payload = Data(bytes)
        try payload.write(to: srcFolder.appendingPathComponent("blob.bin"))

        let baseArchive = tmp.appendingPathComponent("ChunkedData.7z")
        let revealURL = try await runner.compress(
            inputs: [srcFolder],
            output: baseArchive,
            format: "7z",
            split: "100k"
        )

        let part001 = tmp.appendingPathComponent("ChunkedData.7z.001")
        let part002 = tmp.appendingPathComponent("ChunkedData.7z.002")
        #expect(FileManager.default.fileExists(atPath: part001.path))
        #expect(FileManager.default.fileExists(atPath: part002.path))
        #expect(revealURL.path == part001.path)

        // Dropping `foo.7z.001` must be identified as an archive and extract cleanly
        let partInspection = try await runner.inspect(part001, catalog: catalog)
        #expect(partInspection.isArchive)
        #expect(partInspection.detectedFormat == "7z")

        let extractDir = ArchiveNaming.extractOutputDirectoryURL(
            for: part001,
            knownExtensions: catalog.allExtensions
        )
        #expect(extractDir.lastPathComponent == "ChunkedData 2")

        let extracted = try await runner.extract(
            archive: part001,
            outputDir: extractDir,
            password: nil,
            inspection: partInspection
        )
        let restoredPayload = try Data(contentsOf: extracted.appendingPathComponent("ChunkedData/blob.bin"))
        #expect(restoredPayload == payload)
    }

    @Test("Default-app UTI allowlist includes archives and excludes disk images, installers, and executables")
    func defaultArchiveAllowlistExcludesSystemTypes() {
        let allowed = PeelPreferences.defaultArchiveContentTypes()
        let ids = Set(allowed.map(\.identifier))

        #expect(allowed.contains(.zip))
        #expect(allowed.contains(.gzip))
        #expect(allowed.contains(.bz2))

        let forbiddenIDs: [String] = [
            "com.apple.installer-package-archive",
            "com.apple.disk-image-udif",
            "public.iso-image",
            "public.disk-image",
            "com.apple.xip-archive",
            "com.microsoft.windows-executable",
            "com.microsoft.msi-installer",
            "com.sun.java-archive",
            "io.github.seanpvera.peel.package-archive",
            "io.github.seanpvera.peel.disk-container"
        ]
        for forbidden in forbiddenIDs {
            #expect(!ids.contains(forbidden), "Default handler allowlist must not include \(forbidden)")
        }

        for ut in allowed {
            #expect(!ut.conforms(to: .diskImage))
            #expect(!ut.conforms(to: .executable))
            #expect(!ut.conforms(to: .application))
        }
    }

    @Test("resolveCreatedArchiveURL rejects missing archive even when parent directory exists")
    func resolveCreatedArchiveURLSafety() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("peel-created-check-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let missingISO = tmp.appendingPathComponent("Disc.iso")
        // Parent directory exists, but Disc.iso does not -> must return nil so sources are never trashed
        #expect(ArchiveNaming.resolveCreatedArchiveURL(forReportedPath: missingISO.path) == nil)
        // Reveal fallback still returns parent folder for Finder display
        #expect(ArchiveNaming.resolveRevealURL(forReportedPath: missingISO.path).path == tmp.path)

        // hdiutil UDTO writes `Disc.iso.cdr` -> detected as real created archive
        let cdrURL = tmp.appendingPathComponent("Disc.iso.cdr")
        let startedAt = Date()
        try Data("iso".utf8).write(to: cdrURL)
        #expect(ArchiveNaming.resolveCreatedArchiveURL(forReportedPath: missingISO.path, notOlderThan: startedAt)?.path == cdrURL.path)

        // 0-byte empty/partial file must be rejected
        let empty7z = tmp.appendingPathComponent("Empty.7z")
        try Data().write(to: empty7z)
        #expect(ArchiveNaming.resolveCreatedArchiveURL(forReportedPath: empty7z.path) == nil)

        // Stale file older than `notOlderThan` must be rejected
        let stale7z = tmp.appendingPathComponent("Stale.7z")
        try Data("old".utf8).write(to: stale7z)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-120)],
            ofItemAtPath: stale7z.path
        )
        #expect(ArchiveNaming.resolveCreatedArchiveURL(forReportedPath: stale7z.path, notOlderThan: Date()) == nil)
    }

    @Test("Genuinely missing 7zz does not trigger false password prompt on .7z, .rar, .dmg, or .zipx")
    func missingExtractorDoesNotPromptForPassword() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("peel-missing-tool-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let missingStderr = "Error: required tool '7zz' not found — install it with: brew install 7zip"
        // Simulate a clean macOS machine without Homebrew 7zip/unrar (only system unzip & hdiutil present)
        let stockMacTools: (String) -> Bool = { tool in
            tool == "unzip" || tool == "hdiutil"
        }

        for (name, fmt, engines) in [
            ("a.7z", "7z", ["7zz", "7z"]),
            ("b.rar", "rar", ["unrar", "7zz"]),
            ("c.dmg", "dmg", ["7zz", "hdiutil"]),
            ("d.zipx", "zipx", ["7zz", "unzip"])
        ] {
            let fileURL = tmp.appendingPathComponent(name)
            try Data("dummy".utf8).write(to: fileURL)
            let insp = PeelFileInspection(
                url: fileURL,
                isDirectory: false,
                rawFormatLine: "Format: \(fmt)",
                detectedFormat: fmt,
                engines: engines
            )
            #expect(
                !PeelRunner.looksLikePasswordFailure(
                    stderrLine: missingStderr,
                    archive: fileURL,
                    inspection: insp,
                    isToolInstalled: stockMacTools
                ),
                "Missing 7zz must not prompt for password on \(fmt)"
            )
        }

        // Conversely, when 7zz IS installed, a failed unauthenticated .7z triggers the password prompt
        let sevenZipFile = tmp.appendingPathComponent("a.7z")
        let sevenZipInsp = PeelFileInspection(
            url: sevenZipFile,
            isDirectory: false,
            rawFormatLine: "Format: 7z",
            detectedFormat: "7z",
            engines: ["7zz", "7z"]
        )
        #expect(
            PeelRunner.looksLikePasswordFailure(
                stderrLine: missingStderr,
                archive: sevenZipFile,
                inspection: sevenZipInsp,
                isToolInstalled: { $0 == "7zz" }
            )
        )
    }

    @Test("Missing archive surfaces badUsage CLI error instead of prompting for password")
    func missingArchiveDoesNotPromptForPassword() async throws {
        let runner = try PeelRunner(binaryURL: BundledApp.embeddedPeelURL)
        let bogus = FileManager.default.temporaryDirectory
            .appendingPathComponent("nonexistent-\(UUID().uuidString).7z")
        let outDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nonexistent-out-\(UUID().uuidString)")

        var caughtError: PeelCLIError?
        do {
            _ = try await runner.extract(archive: bogus, outputDir: outDir, password: nil)
        } catch let err as PeelCLIError {
            caughtError = err
        }

        if case .commandFailed(let msg) = caughtError {
            #expect(msg.contains("archive not found"))
        } else {
            Issue.record("Expected .commandFailed for missing archive, got \(String(describing: caughtError))")
        }
    }
}
