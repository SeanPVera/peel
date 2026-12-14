import Foundation
import Testing
@testable import PeelCore

private let zip = Format(name: "zip", suffixes: ["zip"], canCreate: true)
private let seven = Format(name: "7z", suffixes: ["7z"], canCreate: true)

@Test func registry() throws {
    let entries = try Format.parse("Create:\n  7z\t7z\n  gzip\tgz\n\nExtract-only:\n  rar\trar, rev\n")
    #expect(entries.filter(\.canCreate).map(\.ext) == ["7z", "gz"])
    #expect(entries.last?.suffixes == ["rar", "rev"])
    #expect(throws: PeelError.self) { try Format.parse("bad output") }
}

@Test func options() throws {
    let file = URL(fileURLWithPath: "/tmp/An item")
    let options = Options(format: seven, password: "s p a c e", split: "10")
    #expect(try options.arguments(for: [file]) == ["-f", "7z", "-p", "s p a c e", "-s", "10m"])
    #expect(try SplitUnit.gb.argument("1", for: seven) == "1g")
    #expect(try SplitUnit.kb.argument("100", for: zip) == "100k")
    #expect(try SplitUnit.mb.argument("", for: seven) == nil)
    for invalid in ["0", "-1", "1.5", "10m", "63", "64", "65", String(Int64.max)] {
        #expect(throws: PeelError.self) { try SplitUnit.kb.argument(invalid, for: zip) }
    }
    #expect(try SplitUnit.kb.argument("66", for: zip) == "66k")
    #expect(throws: PeelError.self) { try options.arguments(for: [file, URL(fileURLWithPath: "/etc/test")]) }
    #expect(throws: PeelError.self) { try options.arguments(for: [URL(fileURLWithPath: "/tmp/-r")]) }
}

@Test func passwordErrors() {
    #expect(PeelError("Error: wrong password").needsPassword)
    #expect(PeelError("Error: Encrypted archive").needsPassword)
    #expect(!PeelError("Error: required tool '7zz' not found — install it with: brew install 7zip").needsPassword)
    #expect(!PeelError("Error: corrupt file").needsPassword)
}

private struct Fixture {
    let engine: Engine
    let root: URL
    let folder: URL
    let data: Data
    init() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["PEEL_APP"] else {
            throw PeelError("Set PEEL_APP to the built app path for integration tests.")
        }
        engine = Engine(binary: URL(fileURLWithPath: path).appendingPathComponent("Contents/Resources/peel"))
        root = FileManager.default.temporaryDirectory.appendingPathComponent("peel-tests-\(UUID())")
        folder = root.appendingPathComponent("Peels 🍊", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        data = Data((0..<170000).map { _ in UInt8.random(in: .min ... .max) })
        try data.write(to: folder.appendingPathComponent("one file"))
    }

    func verify(_ destination: URL) throws {
        let items = try FileManager.default.contentsOfDirectory(atPath: destination.path)
        #expect(items == [folder.lastPathComponent])
        let file = destination.appendingPathComponent(folder.lastPathComponent).appendingPathComponent("one file")
        #expect(try Data(contentsOf: file) == data)
    }
}

private let bundled = ProcessInfo.processInfo.environment["PEEL_APP"] != nil

@Test(.enabled(if: bundled)) func folderAndCollisions() throws {
    let f = try Fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    #expect(try !f.engine.isArchive(f.folder))
    #expect(try !f.engine.isArchive(f.folder.appendingPathComponent("one file")))
    let archive = try f.engine.compress([f.folder], options: Options(format: seven))
    #expect(archive.lastPathComponent == "Peels 🍊.7z")
    #expect(try f.engine.isArchive(archive))
    let listing = try f.engine.run(["l", archive.path])
    #expect(listing.contains("Peels 🍊/one file") && !listing.contains(f.root.path))
    let out = try f.engine.extract(archive)
    #expect(out.lastPathComponent == "Peels 🍊 2")
    try f.verify(out)
    let second = try f.engine.compress([f.folder], options: Options(format: seven))
    #expect(second.lastPathComponent == "Peels 🍊 2.7z")
    let third = try f.engine.compress([f.folder], options: Options(format: seven))
    #expect(third.lastPathComponent == "Peels 🍊 3.7z")
    let multi = try f.engine.compress([archive, second], options: Options(format: zip))
    #expect(multi.lastPathComponent == "Archive.zip")
    #expect(try Data(contentsOf: f.folder.appendingPathComponent("one file")) == f.data)
}

@Test(.enabled(if: bundled)) func encryption() throws {
    let f = try Fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    let key = "test spaces $!"
    let archive = try f.engine.compress([f.folder], options: Options(format: seven, password: key))
    #expect(throws: PeelError.self) { try f.engine.extract(archive) }
    #expect(throws: PeelError.self) { try f.engine.extract(archive, password: "wrong") }
    try f.verify(f.engine.extract(archive, password: key))
}

@Test(.enabled(if: bundled), arguments: [seven, zip]) func splitVolumes(_ format: Format) throws {
    let f = try Fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    let firstPart = format.name == "zip" ? "z01" : "7z.001"
    let previous = f.root.appendingPathComponent("Peels 🍊.\(firstPart)")
    try Data([42]).write(to: previous)
    let archive = try f.engine.compress([f.folder], options: Options(format: format, split: "100", unit: .kb))
    #expect(archive.lastPathComponent == "Peels 🍊 2." + (format.name == "zip" ? "zip" : "7z.001"))
    #expect(try f.engine.isArchive(archive))
    #expect(try Data(contentsOf: previous) == Data([42]))
    try f.verify(f.engine.extract(archive))
}
