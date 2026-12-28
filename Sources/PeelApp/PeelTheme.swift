import AppKit
import SwiftUI

enum PeelTheme {
    static let paper = Color(nsColor: paperNS)
    static let paperRaised = Color(nsColor: paperRaisedNS)
    static let ink = Color(nsColor: inkNS)
    static let inkSecondary = Color(nsColor: inkSecondaryNS)
    static let rule = Color(nsColor: ruleNS)
    static let tape = Color(nsColor: tapeNS)
    static let tapeInk = Color(nsColor: tapeInkNS)
    static let done = Color(nsColor: doneNS)
    static let warning = Color(nsColor: warningNS)

    static let paperNS = dynamic(
        light: NSColor(calibratedRed: 0.953, green: 0.941, blue: 0.910, alpha: 1),
        dark: NSColor(calibratedRed: 0.165, green: 0.157, blue: 0.141, alpha: 1)
    )
    static let paperRaisedNS = dynamic(
        light: NSColor(calibratedRed: 0.976, green: 0.969, blue: 0.949, alpha: 1),
        dark: NSColor(calibratedRed: 0.208, green: 0.196, blue: 0.176, alpha: 1)
    )
    static let inkNS = dynamic(
        light: NSColor(calibratedRed: 0.165, green: 0.173, blue: 0.157, alpha: 1),
        dark: NSColor(calibratedRed: 0.945, green: 0.933, blue: 0.902, alpha: 1)
    )
    static let inkSecondaryNS = dynamic(
        light: NSColor(calibratedRed: 0.333, green: 0.318, blue: 0.282, alpha: 1),
        dark: NSColor(calibratedRed: 0.745, green: 0.722, blue: 0.667, alpha: 1)
    )
    static let ruleNS = dynamic(
        light: NSColor(calibratedRed: 0.165, green: 0.173, blue: 0.157, alpha: 0.16),
        dark: NSColor(calibratedRed: 0.945, green: 0.933, blue: 0.902, alpha: 0.18)
    )
    static let tapeNS = dynamic(
        light: NSColor(calibratedRed: 0.910, green: 0.690, blue: 0.220, alpha: 0.92),
        dark: NSColor(calibratedRed: 0.784, green: 0.573, blue: 0.145, alpha: 0.94)
    )
    static let tapeInkNS = dynamic(
        light: NSColor(calibratedRed: 0.227, green: 0.165, blue: 0.047, alpha: 1),
        dark: NSColor(calibratedRed: 0.165, green: 0.118, blue: 0.031, alpha: 1)
    )
    static let doneNS = dynamic(
        light: NSColor(calibratedRed: 0.216, green: 0.396, blue: 0.286, alpha: 1),
        dark: NSColor(calibratedRed: 0.545, green: 0.745, blue: 0.612, alpha: 1)
    )
    static let warningNS = dynamic(
        light: NSColor(calibratedRed: 0.620, green: 0.286, blue: 0.145, alpha: 1),
        dark: NSColor(calibratedRed: 0.910, green: 0.620, blue: 0.420, alpha: 1)
    )

    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }
}
