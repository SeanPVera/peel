import Foundation

public enum PeelCLIError: LocalizedError, Equatable {
    case binaryNotFound
    case passwordRequired(cliErrorLine: String)
    case commandFailed(cliErrorLine: String)

    public var cliMessage: String {
        switch self {
        case .binaryNotFound:
            return "Error: embedded peel binary not found in app bundle (Contents/Resources/peel)"
        case .passwordRequired(let line), .commandFailed(let line):
            return line
        }
    }

    public var errorDescription: String? {
        cliMessage
    }
}

public struct PeelProcessOutput: Sendable {
    public let status: Int32
    public let stdout: String
    public let stderr: String
}

public final class PeelRunner: @unchecked Sendable {
    public let binaryURL: URL

    public init(binaryURL: URL? = nil) throws {
        if let binaryURL {
            guard FileManager.default.isExecutableFile(atPath: binaryURL.path) else {
                throw PeelCLIError.binaryNotFound
            }
            self.binaryURL = binaryURL
        } else {
            self.binaryURL = try Self.resolveEmbeddedBinaryURL()
        }
    }

    public static func resolveEmbeddedBinaryURL(bundle: Bundle = .main) throws -> URL {
        var candidates: [URL] = []
        if let resURL = bundle.url(forResource: "peel", withExtension: nil) {
            candidates.append(resURL)
        }
        candidates.append(bundle.bundleURL.appendingPathComponent("Contents/Resources/peel"))
        if let execURL = bundle.executableURL {
            candidates.append(
                execURL
                    .deletingLastPathComponent()
                    .appendingPathComponent("../Resources/peel")
                    .standardizedFileURL
            )
        }

        for url in candidates where FileManager.default.isExecutableFile(atPath: url.path) {
            return url
        }
        throw PeelCLIError.binaryNotFound
    }

    public func runRaw(_ arguments: [String]) async throws -> PeelProcessOutput {
        let execURL = self.binaryURL
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = execURL
                proc.arguments = arguments
                proc.standardInput = FileHandle.nullDevice

                var env = ProcessInfo.processInfo.environment
                let existingPath = env["PATH"] ?? "/usr/bin:/bin"
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + existingPath
                proc.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                do {
                    try proc.run()
                } catch {
                    continuation.resume(
                        throwing: PeelCLIError.commandFailed(
                            cliErrorLine: "Error: \(error.localizedDescription)"
                        )
                    )
                    return
                }

                let group = DispatchGroup()
                var outData = Data()
                var errData = Data()

                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                group.wait()
                proc.waitUntilExit()

                let stdout = String(data: outData, encoding: .utf8) ?? ""
                let stderr = String(data: errData, encoding: .utf8) ?? ""
                continuation.resume(
                    returning: PeelProcessOutput(
                        status: proc.terminationStatus,
                        stdout: stdout,
                        stderr: stderr
                    )
                )
            }
        }
    }

    public func version() async throws -> String {
        let res = try await runRaw(["version"])
        guard res.status == 0 else {
            throw PeelCLIError.commandFailed(cliErrorLine: Self.extractErrorLine(from: res))
        }
        return res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func formats() async throws -> FormatCatalog {
        let res = try await runRaw(["formats"])
        guard res.status == 0 else {
            throw PeelCLIError.commandFailed(cliErrorLine: Self.extractErrorLine(from: res))
        }
        return FormatCatalog.parse(res.stdout)
    }

    /// Calls `peel i <path>` and reads the `Format:` line to decide archive vs ordinary item.
    public func inspect(_ fileURL: URL, catalog: FormatCatalog = .fallback) async throws -> PeelFileInspection {
        let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey])
        let isDir = values?.isDirectory ?? false

        let res = try await runRaw(["i", fileURL.path])
        guard res.status == 0 else {
            throw PeelCLIError.commandFailed(cliErrorLine: Self.extractErrorLine(from: res))
        }

        var rawFormat = "unknown"
        var engines: [String] = []

        for line in res.stdout.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Format:") {
                rawFormat = String(trimmed.dropFirst("Format:".count))
                    .trimmingCharacters(in: .whitespaces)
            } else if trimmed.hasPrefix("Engines:") {
                let rawEngines = String(trimmed.dropFirst("Engines:".count))
                engines = rawEngines
                    .components(separatedBy: "→")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
        }

        var detected: String? = (rawFormat == "unknown" || rawFormat.isEmpty) ? nil : rawFormat

        // Multi-volume sets (e.g. foo.7z.001): `peel x` strips `.\d{3}$` natively, whereas `peel i`
        // inspects the literal filename. Match the stripped base against `peel formats` extensions.
        if detected == nil && !isDir {
            let fileName = fileURL.lastPathComponent
            if fileName.range(of: #"\.\d{3}$"#, options: .regularExpression) != nil {
                let stripped = fileName.replacingOccurrences(
                    of: #"\.\d{3}$"#,
                    with: "",
                    options: .regularExpression
                )
                if let fmt = catalog.detectFormat(forFileName: stripped) {
                    detected = fmt.name
                    if engines.isEmpty {
                        engines = Self.defaultEngines(for: fmt.name)
                    }
                }
            }
        }

        return PeelFileInspection(
            url: fileURL,
            isDirectory: isDir,
            rawFormatLine: "Format: \(rawFormat)",
            detectedFormat: isDir ? nil : detected,
            engines: engines
        )
    }

    public func list(archive: URL) async throws -> [String] {
        let res = try await runRaw(["l", archive.path])
        guard res.status == 0 else {
            throw PeelCLIError.commandFailed(cliErrorLine: Self.extractErrorLine(from: res))
        }
        return res.stdout
            .components(separatedBy: .newlines)
            .filter { !$0.isEmpty }
    }

    public func compress(
        inputs: [URL],
        output: URL,
        format: String,
        password: String? = nil,
        split: String? = nil
    ) async throws -> URL {
        var args = ["c"] + inputs.map(\.path) + ["-o", output.path, "-f", format]
        if let password, !password.isEmpty {
            args += ["-p", password]
        }
        if let split, !split.isEmpty {
            args += ["-s", split]
        }

        let res = try await runRaw(args)
        guard res.status == 0 else {
            throw PeelCLIError.commandFailed(cliErrorLine: Self.extractErrorLine(from: res))
        }

        let reportedPath = Self.extractSuccessPath(from: res.stdout) ?? output.path
        return ArchiveNaming.resolveRevealURL(forReportedPath: reportedPath)
    }

    public func extract(
        archive: URL,
        outputDir: URL? = nil,
        password: String? = nil,
        inspection: PeelFileInspection? = nil
    ) async throws -> URL {
        let fm = FileManager.default
        let targetExistedBefore = outputDir.map { fm.fileExists(atPath: $0.path) } ?? true

        var args = ["x", archive.path]
        if let outputDir {
            args += ["-o", outputDir.path]
        }
        // When no password has been supplied yet, pass `-p ""` so underlying tools (unzip/7zz)
        // fail immediately on encrypted archives instead of opening `/dev/tty` to prompt.
        if let password {
            args += ["-p", password]
        } else {
            args += ["-p", ""]
        }

        let res = try await runRaw(args)
        if res.status == 0 {
            if let path = Self.extractSuccessPath(from: res.stdout) {
                return URL(fileURLWithPath: path)
            }
            if let outputDir {
                return outputDir
            }
            return archive.deletingLastPathComponent()
        }

        // Clean up empty directory if peel created it immediately before failing
        if let outputDir, !targetExistedBefore {
            if let items = try? fm.contentsOfDirectory(atPath: outputDir.path), items.isEmpty {
                try? fm.removeItem(at: outputDir)
            }
        }

        let errLine = Self.extractErrorLine(from: res)

        // Check if this initial unauthenticated attempt failed due to password protection
        if password == nil {
            if Self.looksLikePasswordFailure(
                stderrLine: errLine,
                archive: archive,
                inspection: inspection
            ) {
                throw PeelCLIError.passwordRequired(cliErrorLine: errLine)
            }
        }

        throw PeelCLIError.commandFailed(cliErrorLine: errLine)
    }

    // MARK: - Output & Error Parsing Helpers

    public static func extractSuccessPath(from stdout: String) -> String? {
        let lines = stdout
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let last = lines.last else { return nil }
        if last.hasPrefix("✓ extracted to ") {
            return String(last.dropFirst("✓ extracted to ".count))
        }
        if last.hasPrefix("✓ ") {
            return String(last.dropFirst("✓ ".count))
        }
        return nil
    }

    public static func extractErrorLine(from output: PeelProcessOutput) -> String {
        let errLines = output.stderr
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let explicit = errLines.first(where: { $0.hasPrefix("Error:") }) {
            return explicit
        }
        if let firstErr = errLines.first {
            return firstErr
        }

        let outLines = output.stdout
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let explicitOut = outLines.first(where: { $0.hasPrefix("Error:") }) {
            return explicitOut
        }
        return outLines.first ?? "Error: peel exited with status \(output.status)"
    }

    public static func looksLikePasswordFailure(
        stderrLine: String,
        archive: URL,
        inspection: PeelFileInspection?,
        isToolInstalled: (String) -> Bool = isSystemToolInstalled
    ) -> Bool {
        let lower = stderrLine.lowercased()
        if lower.contains("password") || lower.contains("encrypted") || lower.contains("wrong password") {
            return true
        }

        // In `peel.swift` v0.2.0, `extract()` catches `PeelError.toolFailed` across its extractor
        // loop and falls through to `PeelError.missingTool` ("required tool '...' not found — install it with: ...").
        // Gate this fallback on:
        //   1. the archive file existing on disk,
        //   2. stderr matching the swallowed `missingTool` pattern, and
        //   3. a password-capable extractor for this specific format actually being installed
        //      (e.g. `hdiutil` on `.dmg` or `unzip` on `.zipx` cannot decrypt those formats without `7zz`,
        //      and if `7zz` is genuinely missing we must surface the `missingTool` error directly).
        guard FileManager.default.fileExists(atPath: archive.path),
              stderrLine.contains("not found — install it with:") else {
            return false
        }

        let formatName = inspection?.detectedFormat
            ?? FormatCatalog.fallback.detectFormat(
                forFileName: archive.lastPathComponent.replacingOccurrences(
                    of: #"\.\d{3}$"#,
                    with: "",
                    options: .regularExpression
                )
            )?.name

        guard let formatName, PeelFormatInfo.encryptedExtractFormats.contains(formatName) else {
            return false
        }

        let requiredPasswordTools = passwordCapableEngines(for: formatName, reportedEngines: inspection?.engines)
        return requiredPasswordTools.contains(where: isToolInstalled)
    }

    /// Returns only the extractors that actually accept `-p` AND can handle encrypted archives of `formatName` in `peel.swift`.
    private static func passwordCapableEngines(for formatName: String, reportedEngines: [String]?) -> [String] {
        switch formatName {
        case "7z", "wim", "cab", "arj", "zpaq", "dmg", "zipx":
            // In `peel.swift`, `hdiutil` ignores `password` and Info-ZIP `unzip` doesn't support `zipx` methods;
            // encrypted extraction for these requires `7zz` or `7z`.
            return ["7zz", "7z"]
        case "rar":
            return ["unrar", "7zz", "7z"]
        case "zip":
            let base = (reportedEngines?.isEmpty == false) ? reportedEngines! : ["unzip", "7zz"]
            return base.filter { ["unzip", "7zz", "7z"].contains($0) }
        default:
            return []
        }
    }

    private static func defaultEngines(for formatName: String) -> [String] {
        switch formatName {
        case "7z", "wim", "cab", "arj", "zpaq": return ["7zz", "7z"]
        case "zip": return ["unzip", "7zz"]
        case "zipx": return ["7zz", "unzip"]
        case "rar": return ["unrar", "7zz"]
        case "dmg": return ["7zz", "hdiutil"]
        default: return ["7zz"]
        }
    }

    public static func isSystemToolInstalled(_ name: String) -> Bool {
        let fm = FileManager.default
        var searchDirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for entry in pathEnv.split(separator: ":").map(String.init) where !entry.isEmpty && !searchDirs.contains(entry) {
                searchDirs.append(entry)
            }
        }
        for dir in searchDirs {
            if fm.isExecutableFile(atPath: "\(dir)/\(name)") {
                return true
            }
        }
        return false
    }
}
