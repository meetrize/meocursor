import AppKit
import QuartzCore

/// Project activity marker: spinner when busy; triangle when alert; static colored dot otherwise.
final class BusyStatusView: NSView {
    private let dotLayer = CALayer()
    private let spinLayer = CALayer()
    private let alertLayer = CALayer()
    private var mode: Mode = .dot

    private enum Mode {
        case spinner
        case alert
        case dot
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        dotLayer.cornerRadius = 4
        dotLayer.backgroundColor = Theme.idle.cgColor
        layer?.addSublayer(dotLayer)

        spinLayer.contentsGravity = .resizeAspect
        spinLayer.isHidden = true
        layer?.addSublayer(spinLayer)

        alertLayer.contentsGravity = .resizeAspect
        alertLayer.isHidden = true
        layer?.addSublayer(alertLayer)
        refreshSymbolImages()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 12, height: 12) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshSymbolImages()
    }

    override func layout() {
        super.layout()
        let side = min(bounds.width, bounds.height)
        let dotSide = min(9, side)
        dotLayer.frame = CGRect(
            x: (bounds.width - dotSide) * 0.5,
            y: (bounds.height - dotSide) * 0.5,
            width: dotSide,
            height: dotSide
        )
        dotLayer.cornerRadius = dotSide * 0.5

        let markSide = min(bounds.width, bounds.height)
        for layer in [spinLayer, alertLayer] {
            layer.bounds = CGRect(x: 0, y: 0, width: markSide, height: markSide)
            layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        }
    }

    /// Idle / stale → colored static dot; busy → spinning wait; alert → warning mark.
    func apply(activity: ProjectActivity) {
        switch activity {
        case .busy:
            showSpinner()
        case .alert:
            showAlertMark()
        case .stale, .idle:
            showDot(color: Theme.activityColor(activity))
        }
    }

    /// Compatibility with previous `PulseDotView` / feed call sites.
    func setActive(_ on: Bool, color: NSColor) {
        if on {
            showSpinner()
        } else {
            showDot(color: color)
        }
    }

    private func showSpinner() {
        mode = .spinner
        dotLayer.isHidden = true
        alertLayer.isHidden = true
        spinLayer.isHidden = false
        toolTip = "忙碌"
        refreshSymbolImages()
        startSpin()
        needsLayout = true
    }

    private func showAlertMark() {
        mode = .alert
        stopSpin()
        spinLayer.isHidden = true
        dotLayer.isHidden = true
        alertLayer.isHidden = false
        toolTip = "异常"
        refreshSymbolImages()
        needsLayout = true
    }

    private func showDot(color: NSColor) {
        mode = .dot
        stopSpin()
        spinLayer.isHidden = true
        alertLayer.isHidden = true
        dotLayer.isHidden = false
        dotLayer.backgroundColor = color.cgColor
        dotLayer.opacity = 1
        toolTip = nil
    }

    private func refreshSymbolImages() {
        spinLayer.contents = rasterSymbol(
            name: "arrow.triangle.2.circlepath",
            color: Theme.busy,
            accessibility: "忙碌"
        )
        alertLayer.contents = rasterSymbol(
            name: "exclamationmark.triangle.fill",
            color: Theme.alert,
            accessibility: "异常"
        )
    }

    private func rasterSymbol(name: String, color: NSColor, accessibility: String) -> CGImage? {
        let size = NSSize(width: 14, height: 14)
        let image: NSImage?
        if #available(macOS 11.0, *) {
            let base = NSImage(systemSymbolName: name, accessibilityDescription: accessibility)
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
            image = base?.withSymbolConfiguration(config)
        } else {
            image = nil
        }
        guard let image else { return nil }
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let rep else { return nil }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    private func startSpin() {
        guard spinLayer.animation(forKey: "spin") == nil else { return }
        let anim = CABasicAnimation(keyPath: "transform.rotation.z")
        anim.fromValue = 0
        anim.toValue = -CGFloat.pi * 2
        anim.duration = 0.85
        anim.repeatCount = .infinity
        anim.isRemovedOnCompletion = false
        anim.timingFunction = CAMediaTimingFunction(name: .linear)
        spinLayer.add(anim, forKey: "spin")
    }

    private func stopSpin() {
        spinLayer.removeAnimation(forKey: "spin")
        spinLayer.transform = CATransform3DIdentity
    }
}
