import AppKit

/// Portal window that keeps a true toolbar-strip minimum width.
///
/// AppKit otherwise enlarges the dragged frame to satisfy Auto Layout intrinsic
/// widths (footer copy, header stacks, etc). `constrainFrameRect` clamps that
/// inflation so the user can shrink down to `minSize` (≈ traffic-lights strip).
///
/// When `toolbarHeightLock` is set (toolbar display mode), height is forced to
/// that value so the HUD cannot be vertically resized.
final class PortalWindow: NSWindow {
    /// When non-nil, constrain frame height to this content+chrome total.
    var toolbarHeightLock: CGFloat?

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        var rect = super.constrainFrameRect(frameRect, to: screen)

        if let lock = toolbarHeightLock, lock > 0 {
            // Keep top edge stable when locking height.
            let targetH = lock
            if abs(rect.height - targetH) > 0.5 {
                rect.origin.y = rect.maxY - targetH
                rect.size.height = targetH
            }
        }

        let minW = max(minSize.width, toolbarHeightLock != nil ? ToolbarModeView.minWidth : 52)
        let minH = max(minSize.height, toolbarHeightLock ?? 120)

        // If AppKit widened/tallened past what the user asked for (typical AL
        // content-min inflation), prefer the user's size down to our minSize.
        if frameRect.width + 0.5 < rect.width {
            let targetW = max(frameRect.width, minW)
            if abs(frameRect.maxX - rect.maxX) < abs(frameRect.minX - rect.minX) {
                // Dragging left edge — keep right edge fixed.
                rect.origin.x = rect.maxX - targetW
            }
            rect.size.width = targetW
        }
        if toolbarHeightLock == nil, frameRect.height + 0.5 < rect.height {
            let targetH = max(frameRect.height, minH)
            if abs(frameRect.maxY - rect.maxY) < abs(frameRect.minY - rect.minY) {
                rect.origin.y = rect.maxY - targetH
            }
            rect.size.height = targetH
        }

        // Absolute floor.
        if rect.width < minW {
            rect.origin.x = rect.maxX - minW
            rect.size.width = minW
        }
        if rect.height < minH {
            rect.origin.y = rect.maxY - minH
            rect.size.height = minH
        }
        return rect
    }
}
