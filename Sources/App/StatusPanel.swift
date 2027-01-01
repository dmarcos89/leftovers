import Combine
import SwiftUI

/// The menu bar item and its window.
///
/// SwiftUI's `MenuBarExtra` opens when the mouse button is released and prepares its window on the click.
/// This one opens on press and only has to show a window that was drawn in advance.
@MainActor
final class StatusPanel: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 340, height: 350)
    private static let cornerRadius: CGFloat = 12

    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel: KeyPanel
    private var monitors: [Any] = []
    private var subscriptions = Set<AnyCancellable>()
    private(set) var isOpen = false

    init(model: AppModel) {
        self.model = model
        panel = KeyPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        setUpPanel()
        setUpItem()
        model.hideForPicker = { [weak self] in self?.panel.orderOut(nil) }
        model.showAfterPicker = { [weak self] in self?.reopen() }
    }

    // MARK: Opening and closing

    func toggle() { isOpen ? close() : open() }

    func open() {
        guard !isOpen, place() else { return }
        isOpen = true
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)
        item.button?.highlight(true)
        model.refreshSpace()
    }

    /// Opens instantly, closes with a short fade, like the system's own menus.
    func close() {
        guard isOpen, !model.isPicking else { return }
        isOpen = false
        item.button?.highlight(false)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                // It may have been opened again during the fade.
                guard !self.isOpen else { return }
                self.panel.orderOut(nil)
                self.model.windowClosed()
            }
        })
    }

    private func reopen() {
        guard place() else { return }
        panel.makeKeyAndOrderFront(nil)
        item.button?.highlight(true)
    }

    /// Centres the window under the icon and keeps it on the same screen.
    private func place() -> Bool {
        guard let button = item.button, let window = button.window, let screen = window.screen ?? NSScreen.main else { return false }
        let icon = window.convertToScreen(button.convert(button.bounds, to: nil))
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 0)
        let x = min(max(icon.midX - Self.size.width / 2, area.minX), area.maxX - Self.size.width)
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: icon.minY - Self.size.height - 5))
        return true
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    // MARK: Setup

    private func setUpPanel() {
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.title = "Leftovers"
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }

        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: Self.size))
        glass.material = .popover
        glass.state = .active
        glass.maskImage = Self.roundedMask(radius: Self.cornerRadius)
        let content = NSHostingView(rootView: RootView(model: model))
        content.sizingOptions = [] // The window never changes size, so SwiftUI doesn't have to measure it.
        content.frame = glass.bounds
        content.autoresizingMask = [.width, .height]
        glass.addSubview(content)
        panel.contentView = glass

        // Draw everything once, invisibly, so the first click is as quick as the rest.
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        DispatchQueue.main.async { [self] in
            if !isOpen { panel.orderOut(nil) }
            panel.ignoresMouseEvents = false
        }
    }

    private func setUpItem() {
        guard let button = item.button else { return }
        button.imagePosition = .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        button.setAccessibilityLabel("Leftovers")
        // Used by VoiceOver and keyboard navigation. Mouse clicks are caught earlier, on press.
        button.target = self
        button.action = #selector(pressed)

        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let m = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            guard let self, let window = self.item.button?.window, event.window === window,
                  !event.modifierFlags.contains(.command) else { return event } // Command-drag moves the icon.
            self.toggle()
            return nil
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { monitors.append(m) }

        model.$free.combineLatest(model.$result)
            .map { free, result in
                let ghosts = result.of(.ghost).filter(\.canClean).reduce(0) { $0 + $1.size }
                return Label(text: formatWholeGB(free), alert: ghosts >= Limits.ghostAlert)
            }
            .removeDuplicates()
            .sink { [weak self] in self?.show($0) }
            .store(in: &subscriptions)
    }

    private struct Label: Equatable { var text: String; var alert: Bool }

    private func show(_ label: Label) {
        let image = NSImage(systemSymbolName: label.alert ? "exclamationmark.triangle.fill" : "internaldrive",
                            accessibilityDescription: label.alert ? "A ghost file is taking up space" : nil)
        image?.isTemplate = true
        item.button?.image = image
        item.button?.title = " " + label.text
    }

    @objc private func pressed() { toggle() }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// Takes keyboard input without bringing the whole app to the front.
final class KeyPanel: NSPanel {
    var onCancel: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel() }
}
