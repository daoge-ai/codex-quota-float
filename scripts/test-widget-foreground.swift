// Run against the installed app: swift scripts/test-widget-foreground.swift
import AppKit
import CoreGraphics
import Foundation
func activate(_ path: String) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-a", path]
    try p.run(); p.waitUntilExit()
    RunLoop.current.run(until: Date().addingTimeInterval(0.8))
}
func widgetVisible(requireFloating: Bool = false) -> Bool {
    guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.daoge-ai.codex-quota-float").first?.processIdentifier else { return false }
    return (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).contains {
        guard ($0[kCGWindowOwnerPID as String] as? Int32) == pid,
              let b = $0[kCGWindowBounds as String] as? [String: Double] else { return false }
        return (40...150).contains(b["Width"] ?? 0) && b["Width"] == b["Height"]
            && (!requireFloating || ($0[kCGWindowLayer as String] as? Int ?? 0) >= NSWindow.Level.floating.rawValue)
    }
}
let host = FileManager.default.fileExists(atPath: "/Applications/Codex.app") ? "/Applications/Codex.app" : "/Applications/ChatGPT.app"
try activate(host)
assert(NSWorkspace.shared.frontmostApplication?.bundleURL?.path == host, "Host must actually be foreground")
assert(widgetVisible(requireFloating: true), "Widget must float ABOVE Codex, not merely exist onscreen")
try activate("/System/Library/CoreServices/Finder.app")
assert(NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder", "Finder must actually be foreground")
assert(!widgetVisible(), "Widget must hide with another app foreground")
try activate(host)
assert(widgetVisible(requireFloating: true), "Widget must reappear ABOVE Codex when returning")
print("PASS: Codex visible → Finder hidden → Codex visible")
