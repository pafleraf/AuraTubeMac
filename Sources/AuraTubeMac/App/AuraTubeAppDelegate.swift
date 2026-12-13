import AppKit
import Foundation

/// AppKit delegate ensuring AuraTube stays alive in the menu bar with uninterrupted audio
/// when the user closes the main window (⌘W or red close button), and reopens it cleanly from the Dock.
final class AuraTubeAppDelegate: NSObject, NSApplicationDelegate {
    var onReopenMainWindow: (() -> Void)?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            onReopenMainWindow?()
        }
        sender.activate(ignoringOtherApps: true)
        return true
    }
}
