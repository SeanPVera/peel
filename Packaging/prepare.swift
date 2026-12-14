import AppKit


// Derive Launch Services coverage from the exact binary going into the bundle.
let contents = URL(fileURLWithPath: CommandLine.arguments[1])
let work = URL(fileURLWithPath: CommandLine.arguments[2])
let registry = try String(contentsOf: work.appendingPathComponent("formats.txt"), encoding: .utf8)
var info = try PropertyListSerialization.propertyList(
    from: Data(contentsOf: URL(fileURLWithPath: "Packaging/Info.plist")),
    format: nil) as! [String: Any]
// A build machine (particularly CI) may not have a running Launch Services database.
// Include the standard identifiers as well as imports for the full CLI suffix lists.
let standard: [String: [String]] = [
    "7z": ["org.7-zip.7-zip-archive"], "zip": ["public.zip-archive", "com.pkware.zip-archive"],
    "tar": ["public.tar-archive", "org.gnu.gnu-tar-archive"], "gzip": ["org.gnu.gnu-zip-archive"],
    "tar.gz": ["org.gnu.gnu-zip-tar-archive"], "bzip2": ["public.bzip2-archive"],
    "tar.bz2": ["public.tar-bzip2-archive"], "xz": ["org.tukaani.xz-archive"],
    "tar.xz": ["org.tukaani.tar-xz-archive"], "cpio": ["public.cpio-archive", "com.apple.bom-compressed-cpio"],
    "pax": ["public.cpio-archive"], "dmg": ["com.apple.disk-image-udif"],
    "iso": ["public.iso-image"], "rar": ["com.rarlab.rar-archive"],
    "xar": ["com.apple.xar-archive", "com.apple.installer-package-archive"],
    "xip": ["com.apple.xip-archive"], "exe": ["com.microsoft.windows-executable"],
    "cab": ["com.microsoft.cab"], "jar": ["com.sun.java-archive", "com.sun.web-application-archive"]
]
var documents = [[String: Any]](), imports = [[String: Any]]()
for line in registry.components(separatedBy: .newlines) + ["volume\t001"] {
    let parts = line.components(separatedBy: "\t")
    guard parts.count == 2 else { continue }
    let name = parts[0].trimmingCharacters(in: .whitespaces)
    let extensions = parts[1].components(separatedBy: ", ")
    let identifier = "com.seanpvera.peel.archive." + name
    let title = name.uppercased() + " archive"
    imports.append([
        "UTTypeIdentifier": identifier, "UTTypeDescription": title,
        "UTTypeConformsTo": ["public.archive", "public.data"],
        "UTTypeTagSpecification": ["public.filename-extension": extensions]
    ])
    documents.append([
        "CFBundleTypeName": title, "CFBundleTypeRole": "Viewer", "LSHandlerRank": "Alternate",
        "CFBundleTypeExtensions": extensions,
        "LSItemContentTypes": (standard[name] ?? []) + [identifier]
    ])
}
// Accept ordinary files and folders on the Dock without competing for default ownership.
documents.append([
    "CFBundleTypeName": "Items for compression", "CFBundleTypeRole": "Viewer",
    "LSHandlerRank": "None", "LSItemContentTypes": ["public.item", "public.folder", "public.data"],
    "CFBundleTypeExtensions": ["*", "fold"]
])
info["CFBundleDocumentTypes"] = documents
info["UTImportedTypeDeclarations"] = imports
info["CFBundleIconFile"] = "Peel.icns"
try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    .write(to: contents.appendingPathComponent("Info.plist"))

// A citrus zipper drawn at each icon size. No image assets or external dependencies.
func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func icon(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(pixels) / 1024)
    transform.concat()
    func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
    }
    let tile = rounded(92, 92, 840, 840, 192)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.19)
    shadow.shadowBlurRadius = CGFloat(pixels) * 0.036
    shadow.shadowOffset = CGSize(width: 0, height: -CGFloat(pixels) * 0.02)
    shadow.set()
    color(0xfff4dc).setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0xffe6c1), ending: color(0xfffcf3))!.draw(in: tile, angle: 90)
    let fruit = rounded(194, 184, 636, 566, 248)
    NSGradient(starting: color(0xec4c13), ending: color(0xffb11d))!.draw(in: fruit, angle: 78)
    let leaf = NSBezierPath()
    leaf.move(to: CGPoint(x: 528, y: 758))
    leaf.curve(to: CGPoint(x: 733, y: 863), controlPoint1: CGPoint(x: 542, y: 852), controlPoint2: CGPoint(x: 619, y: 890))
    leaf.curve(to: CGPoint(x: 528, y: 758), controlPoint1: CGPoint(x: 703, y: 776), controlPoint2: CGPoint(x: 639, y: 721))
    color(0x26734e).setFill()
    leaf.fill()
    color(0xfff7e2).setFill()
    for i in 0..<6 {
        rounded(i % 2 == 0 ? 441 : 491, 182 + CGFloat(i) * 51, 92, 42, 10).fill()
    }
    let slider = rounded(409, 466, 206, 161, 60)
    color(0x783314).setFill()
    slider.fill()
    let pull = rounded(443, 524, 138, 225, 55)
    pull.append(rounded(480, 603, 64, 105, 23))
    pull.windingRule = .evenOdd
    color(0xfffae9).setFill()
    pull.fill()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

// PNG-backed ICNS entries for standard and Retina displays.
func chunk(_ tag: String, _ body: Data) -> Data {
    let size = UInt32(body.count + 8).bigEndian
    return Data(tag.utf8) + withUnsafeBytes(of: size) { Data($0) } + body
}
let entries = [("icp4", 16), ("icp5", 32), ("ic07", 128), ("ic08", 256), ("ic09", 512),
               ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512), ("ic10", 1024)]
let payload = entries.reduce(into: Data()) { $0 += chunk($1.0, icon($1.1)) }
try chunk("icns", payload).write(to: contents.appendingPathComponent("Resources/Peel.icns"))
