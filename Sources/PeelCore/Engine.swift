import Foundation

public struct PeelError: LocalizedError, Equatable {
    public let message: String
    public var errorDescription: String? { message }
    public init(_ message: String) { self.message = message }

    public var needsPassword: Bool {
        let text = message.lowercased()
        return text.hasPrefix("error: ") &&
            (text.contains("password") || text.contains("encrypted archive"))
    }
}

public struct Format: Equatable {
    public let name: String
    public let suffixes: [String]
    public let canCreate: Bool
    public var ext: String { suffixes[0] }
    public var supportsPassword: Bool { name == "7z" || name == "zip" }
    public var supportsSplit: Bool {
        ["7z", "zip", "gzip", "bzip2", "xz", "zstd", "lz4", "brotli", "lzip", "lrzip"].contains(name)
    }

    public static func parse(_ listing: String) throws -> [Format] {
        var creating = false
        var formats = [Format]()
        for line in listing.components(separatedBy: .newlines) {
            if line == "Create:" { creating = true; continue }
            if line == "Extract-only:" { creating = false; continue }
            let fields = line.components(separatedBy: "\t")
            guard fields.count == 2 else { continue }
            let name = fields[0].trimmingCharacters(in: .whitespaces)
            let ext = fields[1].components(separatedBy: ", ").filter { !$0.isEmpty }
            if !name.isEmpty && !ext.isEmpty {
                formats.append(Format(name: name, suffixes: ext, canCreate: creating))
            }
        }
        guard formats.contains(where: { $0.name == "7z" && $0.canCreate }) else {
            throw PeelError("Couldn’t read the format list from peel.")
        }
        return formats
    }
}

public enum DropAction: String, CaseIterable {
    case automatic = "Automatic", ask = "Ask", compress = "Compress", extract = "Extract"
}

public struct Engine {
    public let binary: URL
    public init(binary: URL) { self.binary = binary }

    // Call from a worker. The CLI is the sole authority on tool selection and archive contents.
    func run(_ args: [String]) throws -> String {
        let task = Process()
        task.executableURL = binary
        task.arguments = args
        task.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        task.standardOutput = out
        task.standardError = err
        try task.run()
        // Drain both pipes concurrently, even for a long diagnostic.
        let errors = DispatchQueue.global(qos: .utility).asyncResult {
            err.fileHandleForReading.readDataToEndOfFile()
        }
        let output = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        task.waitUntilExit()
        let diagnostic = String(decoding: errors(), as: UTF8.self)
        guard task.terminationReason == .exit, task.terminationStatus == 0 else {
            let message = (diagnostic.isEmpty ? output : diagnostic).trimmingCharacters(in: .newlines)
            throw PeelError(message.isEmpty ? "peel exited with status \(task.terminationStatus)." : message)
        }
        return output
    }

    public func formats() throws -> [Format] { try Format.parse(run(["formats"])) }

    public func isArchive(_ url: URL) throws -> Bool {
        let info = try run(["i", url.path])
        if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true { return false }
        guard let line = info.components(separatedBy: .newlines).last(where: { $0.hasPrefix("Format:") }) else {
            throw PeelError("Missing Format: line in peel info.")
        }
        let name = line.dropFirst(7).trimmingCharacters(in: .whitespaces)
        // Only x recognizes the documented first 7z volume. Always pass it intact.
        return (!name.isEmpty && name != "unknown") || url.lastPathComponent.lowercased().hasSuffix(".7z.001")
    }

    func perform(_ arguments: [String], expecting url: URL) throws {
        let raw = try run(arguments).trimmingCharacters(in: .newlines)
        let markers = ["✓ ", "✓ extracted to "]
        guard markers.contains(where: { raw == $0 + url.path || raw.hasSuffix("\n" + $0 + url.path) }) else {
            throw PeelError("peel didn’t confirm the requested output at \(url.path).")
        }
    }
}

private extension DispatchQueue {
    func asyncResult(_ work: @escaping () -> Data) -> () -> Data {
        let ready = DispatchSemaphore(value: 0)
        let result = NSMutableData()
        async {
            result.setData(work())
            ready.signal()
        }
        return { ready.wait(); return result as Data }
    }
}
