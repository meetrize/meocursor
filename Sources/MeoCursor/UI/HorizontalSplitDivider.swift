import AppKit

/// Horizontal drag handle between stacked panels; draws a 1pt hairline and shows ↕ cursor.
final class HorizontalSplitDivider: NSView {
    var onDrag: ((CGFloat) -> Void)?
    var onDragEnded: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeUpDown)
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.divider.setFill()
        let line = NSRect(x: 8, y: bounds.midY - 0.5, width: max(0, bounds.width - 16), height: 1)
        line.fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else {
            emitDrag(event)
            return
        }
        window.disableCursorRects()
        NSCursor.resizeUpDown.set()
        emitDrag(event)

        var tracking = true
        while tracking {
            guard let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else {
                break
            }
            switch next.type {
            case .leftMouseDragged:
                emitDrag(next)
            case .leftMouseUp:
                emitDrag(next)
                onDragEnded?()
                tracking = false
            default:
                break
            }
        }
        window.enableCursorRects()
        window.invalidateCursorRects(for: self)
    }

    private func emitDrag(_ event: NSEvent) {
        guard let parent = superview else { return }
        let point = parent.convert(event.locationInWindow, from: nil)
        onDrag?(point.y)
    }
}
