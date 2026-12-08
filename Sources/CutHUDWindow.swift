import Cocoa

final class CutHUDWindow {
    private var panel: NSPanel?
    private var labelField: NSTextField?
    private var iconView: NSImageView?
    private var hideWorkItem: DispatchWorkItem?

    func show(message: String, symbolName: String) {
        DispatchQueue.main.async { [weak self] in
            self?.presentHUD(message: message, symbolName: symbolName)
        }
    }

    private func presentHUD(message: String, symbolName: String) {
        hideWorkItem?.cancel()

        let panel = ensurePanel()
        guard let labelField, let iconView else { return }

        if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            iconView.image = symbol.withSymbolConfiguration(config)
        }
        labelField.stringValue = message

        // Compute dynamic width clamped cleanly
        let textSize = labelField.sizeThatFits(NSSize(width: 340, height: 24))
        let totalWidth = min(max(textSize.width + 64, 150), 380)
        let totalHeight: CGFloat = 40

        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        if let screen {
            let visible = screen.visibleFrame
            let x = visible.midX - (totalWidth / 2)
            let y = visible.minY + 72
            panel.setFrame(NSRect(x: x, y: y, width: totalWidth, height: totalHeight), display: true)
        }

        if let effectView = panel.contentView as? NSVisualEffectView {
            effectView.frame = NSRect(x: 0, y: 0, width: totalWidth, height: totalHeight)
            iconView.frame = NSRect(x: 16, y: (totalHeight - 20) / 2, width: 20, height: 20)
            labelField.frame = NSRect(x: 42, y: (totalHeight - textSize.height) / 2, width: totalWidth - 56, height: textSize.height)
        }

        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1.0
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.fadeOut()
        }
        hideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15, execute: workItem)
    }

    private func fadeOut() {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak panel] in
            if let panel, panel.alphaValue == 0.0 {
                panel.orderOut(nil)
            }
        })
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }

        let initialFrame = NSRect(x: 0, y: 0, width: 200, height: 40)
        let newPanel = NSPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .statusBar
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = true
        newPanel.ignoresMouseEvents = true
        newPanel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let effect = NSVisualEffectView(frame: initialFrame)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 20
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        let iv = NSImageView(frame: NSRect(x: 16, y: 10, width: 20, height: 20))
        iv.contentTintColor = .labelColor

        let label = NSTextField(labelWithString: "")
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 1

        effect.addSubview(iv)
        effect.addSubview(label)
        newPanel.contentView = effect

        self.panel = newPanel
        self.iconView = iv
        self.labelField = label
        return newPanel
    }
}
