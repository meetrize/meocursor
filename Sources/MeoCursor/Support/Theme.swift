import AppKit

/// Portal color tokens — default **light** theme.
enum Theme {
    static let background = NSColor(srgbRed: 0xF4 / 255, green: 0xF6 / 255, blue: 0xF8 / 255, alpha: 1)
    static let panel = NSColor(srgbRed: 0xFF / 255, green: 0xFF / 255, blue: 0xFF / 255, alpha: 1)
    static let divider = NSColor(srgbRed: 0xD8 / 255, green: 0xDE / 255, blue: 0xE6 / 255, alpha: 1)
    static let primaryText = NSColor(srgbRed: 0x1A / 255, green: 0x22 / 255, blue: 0x2E / 255, alpha: 1)
    static let secondaryText = NSColor(srgbRed: 0x5A / 255, green: 0x6A / 255, blue: 0x7E / 255, alpha: 1)
    static let busy = NSColor(srgbRed: 0xE2 / 255, green: 0x4B / 255, blue: 0x2E / 255, alpha: 1)
    static let idle = NSColor(srgbRed: 0x1A / 255, green: 0xA3 / 255, blue: 0x6A / 255, alpha: 1)
    static let stale = NSColor(srgbRed: 0xC4 / 255, green: 0x8A / 255, blue: 0x0A / 255, alpha: 1)
    /// Agent turn failed (Connection failed / deadline / auth…).
    static let alert = NSColor(srgbRed: 0xB4 / 255, green: 0x1C / 255, blue: 0x2B / 255, alpha: 1)
    static let liveGreen = NSColor(srgbRed: 0x1A / 255, green: 0xA3 / 255, blue: 0x6A / 255, alpha: 1)
    static let liveRed = NSColor(srgbRed: 0xD9 / 255, green: 0x3A / 255, blue: 0x3A / 255, alpha: 1)

    static func activityColor(_ activity: ProjectActivity) -> NSColor {
        switch activity {
        case .busy: return busy
        case .alert: return alert
        case .stale: return stale
        case .idle: return idle
        }
    }

    static func turnColor(_ status: TurnStatus) -> NSColor {
        switch status {
        case .streaming: return busy
        case .ended: return idle
        case .idleUnknown: return secondaryText
        }
    }

    /// 7-segment LCD digits ([DSEG](https://github.com/keshikan/DSEG), OFL-1.1).
    static func kpiFont(size: CGFloat) -> NSFont {
        FontRegistration.registerBundledFonts()
        if let dseg = NSFont(name: "DSEG7Classic-Bold", size: size) {
            return dseg
        }
        // Fallback if the bundle font failed to register.
        if let rounded = NSFont(name: "SFProRounded-Bold", size: size)
            ?? NSFont(name: ".AppleSystemUIFontRounded-Bold", size: size) {
            return rounded
        }
        return NSFont.systemFont(ofSize: size, weight: .bold)
    }

    static func titleFont(size: CGFloat) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: .semibold)
    }

    static func bodyFont(size: CGFloat) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: .regular)
    }

    static func monoFont(size: CGFloat) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }
}
