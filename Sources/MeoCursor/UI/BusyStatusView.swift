import AppKit
import QuartzCore

/// Project activity marker: red spinning wait icon when busy; static colored dot otherwise.
final class BusyStatusView: NSView {
    private let dotLayer = CALayer()
    private let spinLayer = CALayer()
    private var isBusy = false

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
        refreshSpinnerImage()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 12, height: 12) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshSpinnerImage()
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

        let spinSide = min(bounds.width, bounds.height)
        spinLayer.bounds = CGRect(x: 0, y: 0, width: spinSide, height: spinSide)
        spinLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        spinLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    }

    /// Idle / stale → colored static dot; busy → red spinning wait icon.
    func apply(activity: ProjectActivity) {
        setActive(activity.isBusy, color: Theme.activityColor(activity))
    }

    /// Compatibility with previous `PulseDotView` call sites.
    func setActive(_ on: Bool, color: NSColor) {
        if on {
            showSpinner()
        } else {
            showDot(color: color)
        }
    }

    private func showSpinner() {
        isBusy = true
        dotLayer.isHidden = true
        spinLayer.isHidden = false
        toolTip = "忙碌"
        refreshSpinnerImage()
        startSpin()
        needsLayout = true
    }

    private func showDot(color: NSColor) {
        isBusy = false
        stopSpin()
        spinLayer.isHidden = true
        dotLayer.isHidden = false
        dotLayer.backgroundColor = color.cgColor
        dotLayer.opacity = 1
        toolTip = nil
    }

    private func refreshSpinnerImage() {
        let size = NSSize(width: 14, height: 14)
        let image: NSImage?
        if #available(macOS 11.0, *) {
            let base = NSImage(
                systemSymbolName: "arrow.triangle.2.circlepath",
                accessibilityDescription: "忙碌"
            )
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [Theme.busy]))
            image = base?.withSymbolConfiguration(config)
        } else {
            image = nil
        }
        guard let image else {
            spinLayer.contents = nil
            return
        }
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
        guard let rep else { return }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        spinLayer.contents = rep.cgImage
        spinLayer.contentsScale = 2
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
