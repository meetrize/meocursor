import AppKit

/// Dedicated floating HUD panel for toolbar mode.
final class ToolbarPanel: NSPanel {
    let toolbarView: ToolbarModeView

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        let view = ToolbarModeView(frame: NSRect(origin: .zero, size: contentRect.size))
        self.toolbarView = view
        super.init(
            contentRect: contentRect,
            styleMask: style,
            backing: backingStoreType,
            defer: flag
        )
        commonSetup()
    }

    convenience init() {
        let height = ToolbarModeView.preferredHeight
        let rect = NSRect(x: 0, y: 0, width: 640, height: height)
        self.init(
            contentRect: rect,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
    }

    private func commonSetup() {
        let height = ToolbarModeView.preferredHeight
        // Clear window chrome so only ToolbarModeView's rounded layer is visible —
        // an opaque panel background draws a square frame outside the corner radius.
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        // canJoinAllSpaces + moveToActiveSpace is illegal and crashes.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        title = "MeoCursor Toolbar"
        level = .floating
        minSize = NSSize(width: ToolbarModeView.minWidth, height: height)
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: height)
        contentMinSize = minSize
        contentMaxSize = maxSize

        toolbarView.translatesAutoresizingMaskIntoConstraints = true
        toolbarView.autoresizingMask = [.width, .height]
        contentView = toolbarView
        // Opaque rounded content drives the window shadow silhouette.
        invalidateShadow()
    }

    func setToolbarFrame(_ frame: NSRect, display: Bool) {
        var rect = frame
        rect.size.height = ToolbarModeView.preferredHeight
        rect.size.width = max(rect.width, ToolbarModeView.minWidth)
        setFrame(rect, display: display)
        if let contentView {
            toolbarView.frame = contentView.bounds
        }
        invalidateShadow()
    }

    func present() {
        // Keep window chrome clear; opacity for "半透明" is applied by the controller on the panel.
        if alphaValue < 0.05 {
            alphaValue = 1.0
        }
        orderFrontRegardless()
        makeKeyAndOrderFront(nil)
        // Shadow silhouette follows the opaque rounded content view.
        invalidateShadow()
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        invalidateShadow()
    }

    /// Dismiss any attached sheet before hiding — ordering out a panel with an
    /// active sheet (e.g. Accessibility guide) aborts.
    func dismissAttachedSheetIfNeeded() {
        if let sheet = attachedSheet {
            endSheet(sheet)
        }
    }
}
