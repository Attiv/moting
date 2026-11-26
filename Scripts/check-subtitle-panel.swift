// swiftc App/Moting/SubtitlePanel.swift Scripts/check-subtitle-panel.swift -o /tmp/moting-panel-check && /tmp/moting-panel-check
import AppKit

@MainActor
private final class CheckApplication: NSApplication {
    var quitRequests = 0
    override func terminate(_ sender: Any?) { quitRequests += 1 }
}

@main
private struct SubtitlePanelCheck {
    @MainActor
    static func main() {
        let app = CheckApplication.shared as! CheckApplication
        let panel = SubtitlePanel(contentRect: NSRect(x: 80, y: 80, width: 360, height: 300),
                                  styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable],
                                  backing: .buffered, defer: false)
        panel.becomesKeyOnlyIfNeeded = false
        panel.hidesOnDeactivate = false
        defer { panel.orderOut(nil) }

        func key(_ text: String = "q", modifiers: NSEvent.ModifierFlags = .command,
                 type: NSEvent.EventType = .keyDown) -> NSEvent {
            NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                            timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                            characters: text, charactersIgnoringModifiers: text,
                            isARepeat: false, keyCode: 12)!
        }

        let wasActive = app.isActive
        panel.orderFrontRegardless()
        assert(!panel.isKeyWindow, "Showing captions must not take keyboard focus")
        assert(app.isActive == wasActive, "Showing captions must not activate Moting")
        assert(!panel.performKeyEquivalent(with: key()), "An unfocused panel must not consume Cmd+Q")
        assert(app.quitRequests == 0)

        let click = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 20, y: 20),
                                      modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        panel.sendEvent(click)
        assert(panel.isKeyWindow, "Clicking captions must give the panel keyboard focus")
        assert(panel.styleMask.contains(.nonactivatingPanel))
        assert(panel.performKeyEquivalent(with: key()), "Focused captions must consume Cmd+Q")
        assert(app.quitRequests == 1, "Cmd+Q must use the normal application termination path")

        for event in [key(modifiers: []), key(modifiers: [.command, .option]),
                      key(modifiers: [.command, .shift]), key("r"), key(type: .keyUp)] {
            assert(!panel.performKeyEquivalent(with: event), "Unrelated keys must remain unhandled")
        }
        assert(app.quitRequests == 1)

        assert(panel.performKeyEquivalent(with: key("Q", modifiers: [.command, .capsLock])))
        assert(app.quitRequests == 2, "Caps Lock must not disable Cmd+Q")

        panel.resignKey()
        assert(!panel.performKeyEquivalent(with: key()), "Cmd+Q must stop being handled after focus leaves")
        assert(app.quitRequests == 2)
        print("Subtitle panel checks passed: no automatic focus, click to focus, scoped Cmd+Q.")
    }
}
