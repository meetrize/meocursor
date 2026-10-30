import AppKit
import CoreText

/// Registers bundled OFL fonts (DSEG) for process-local use.
enum FontRegistration {
    private static var didRegister = false

    static func registerBundledFonts() {
        guard !didRegister else { return }
        didRegister = true
        let fromFonts = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
        let fromRoot = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        // xcodegen may flatten Resources/Fonts/*.ttf into Contents/Resources/.
        let urls = !fromFonts.isEmpty ? fromFonts : fromRoot
        guard !urls.isEmpty else {
            NSLog("[MeoCursor] no bundled ttf fonts found")
            return
        }
        for url in urls {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                let msg = error?.takeRetainedValue().localizedDescription ?? "unknown"
                NSLog("[MeoCursor] font register failed %@: %@", url.lastPathComponent, msg)
            } else {
                NSLog("[MeoCursor] registered font %@", url.lastPathComponent)
            }
        }
    }
}
