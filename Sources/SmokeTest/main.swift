import Foundation

let app = URL(fileURLWithPath: builtAppPath)
let cli = app.appendingPathComponent("Contents/Resources/peel")
if CommandLine.arguments.dropFirst().first == "--path" {
    print(app.path)
} else {
    let process = Process()
    process.executableURL = cli
    process.arguments = ["version"]
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    let version = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationStatus == 0, version.hasPrefix("peel v") else {
        FileHandle.standardError.write(Data("Embedded peel version failed (status \(process.terminationStatus))\n".utf8))
        exit(1)
    }
    print("PASS  \(version.trimmingCharacters(in: .newlines))  \(cli.path)")
}
