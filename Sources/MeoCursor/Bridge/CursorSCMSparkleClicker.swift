import AppKit
import CoreGraphics
import Foundation
import ImageIO

/// Locates Cursor's SCM「Generate Commit Message」sparkle icon by screenshot
/// template matching, then clicks it. Avoids deep Electron AX walks (which crash Cursor).
///
/// Requires **Screen Recording** permission to capture other apps' window pixels.
enum CursorSCMSparkleClicker {
    enum ClickError: LocalizedError {
        case noTemplate
        case noWindow
        case captureFailed
        case notFound
        case needsScreenRecording

        var errorDescription: String? {
            switch self {
            case .noTemplate: return "缺少星标模板图"
            case .noWindow: return "找不到 Cursor 窗口画面"
            case .captureFailed: return "截取 Cursor 窗口失败（请在系统设置中允许 MeoCursor「屏幕录制」）"
            case .notFound: return "未在 Git 面板中识别到生成消息星标"
            case .needsScreenRecording: return "需要「屏幕录制」权限才能视觉点击星标"
            }
        }
    }

    /// Focus-settled caller should already have raised the target Cursor window and opened SCM.
    static func clickSparkle(inAppPID pid: pid_t, titleHint: String?) -> Result<Void, ClickError> {
        guard let template = loadTemplate() else { return .failure(.noTemplate) }
        guard let (image, windowBounds) = captureCursorWindow(pid: pid, titleHint: titleHint) else {
            return .failure(.captureFailed)
        }

        // Prefer left SCM sidebar (skip bottom chrome). Full-window fallback for right layout.
        let left = CGRect(
            x: 0,
            y: 0,
            width: max(1, CGFloat(image.width) * 0.48),
            height: max(1, CGFloat(image.height) * 0.75)
        )
        if let match = bestMatch(template: template, in: image, searchRect: left) {
            return clickMatch(match, windowBounds: windowBounds, imageWidth: image.width, imageHeight: image.height)
        }
        let right = CGRect(
            x: CGFloat(image.width) * 0.45,
            y: 0,
            width: max(1, CGFloat(image.width) * 0.55),
            height: max(1, CGFloat(image.height) * 0.75)
        )
        guard let match = bestMatch(template: template, in: image, searchRect: right) else {
            return .failure(.notFound)
        }
        return clickMatch(match, windowBounds: windowBounds, imageWidth: image.width, imageHeight: image.height)
    }

    // MARK: - Capture

    private static func captureCursorWindow(pid: pid_t, titleHint: String?) -> (CGImage, CGRect)? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let infos = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        let hint = titleHint?.lowercased() ?? ""
        var best: (id: CGWindowID, bounds: CGRect, score: Int)?

        for info in infos {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid else { continue }
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let windowID = info[kCGWindowNumber as String] as? CGWindowID else { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width > 200, bounds.height > 200
            else { continue }

            let name = (info[kCGWindowName as String] as? String ?? "").lowercased()
            var score = Int(bounds.width * bounds.height / 1000)
            if !hint.isEmpty, name.contains(hint) { score += 50_000 }
            if name.contains("cursor") { score += 100 }

            if best == nil || score > best!.score {
                best = (windowID, bounds, score)
            }
        }

        guard let best else { return nil }

        // Capture the window bitmap (needs Screen Recording for other apps).
        let cgOptions: CGWindowImageOption = [.boundsIgnoreFraming, .bestResolution]
        guard let image = CGWindowListCreateImage(
            .null,
            .optionIncludingWindow,
            best.id,
            cgOptions
        ) else {
            return nil
        }
        // Empty / nearly empty often means Screen Recording denied.
        if image.width < 32 || image.height < 32 {
            return nil
        }
        return (image, best.bounds)
    }

    // MARK: - Template

    private static func loadTemplate() -> CGImage? {
        if let url = Bundle.main.url(forResource: "scm-generate-sparkle", withExtension: "png"),
           let img = loadCGImage(url)
        {
            return img
        }
        // Dev fallback when running from DerivedData without resource copy.
        let fallback = URL(fileURLWithPath: "/Volumes/SSD4T/pro/meocursor/Resources/scm-generate-sparkle.png")
        return loadCGImage(fallback)
    }

    private static func loadCGImage(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private struct Match {
        var x: Int
        var y: Int
        var width: Int
        var height: Int
        var score: Double
    }

    private static func bestMatch(
        template: CGImage,
        in haystack: CGImage,
        searchRect: CGRect?
    ) -> Match? {
        guard let needleGray = grayscaleAlpha(template),
              let hayGray = grayscaleAlpha(haystack)
        else { return nil }

        // Few scales + coarse stride; refine around the winner. Early-exit on strong hit.
        let scales: [CGFloat] = [0.85, 1.0, 1.2]
        var best: Match?
        let search = searchRect ?? CGRect(x: 0, y: 0, width: hayGray.width, height: hayGray.height)

        for scale in scales {
            let tw = max(8, Int(CGFloat(needleGray.width) * scale))
            let th = max(8, Int(CGFloat(needleGray.height) * scale))
            guard tw < hayGray.width, th < hayGray.height else { continue }
            guard let scaled = resizeGray(needleGray, width: tw, height: th) else { continue }

            let x0 = max(0, Int(search.minX))
            let y0 = max(0, Int(search.minY))
            let x1 = min(hayGray.width - tw, Int(search.maxX) - tw)
            let y1 = min(hayGray.height - th, Int(search.maxY) - th)
            guard x1 >= x0, y1 >= y0 else { continue }

            var localBest: Match?
            for y in stride(from: y0, through: y1, by: 4) {
                for x in stride(from: x0, through: x1, by: 4) {
                    let score = nccScore(hay: hayGray, needle: scaled, atX: x, atY: y)
                    if localBest == nil || score > localBest!.score {
                        localBest = Match(x: x, y: y, width: tw, height: th, score: score)
                    }
                }
            }
            if var localBest {
                // ±3px refine around coarse peak
                let rx0 = max(x0, localBest.x - 3)
                let ry0 = max(y0, localBest.y - 3)
                let rx1 = min(x1, localBest.x + 3)
                let ry1 = min(y1, localBest.y + 3)
                for y in ry0...ry1 {
                    for x in rx0...rx1 {
                        let score = nccScore(hay: hayGray, needle: scaled, atX: x, atY: y)
                        if score > localBest.score {
                            localBest = Match(x: x, y: y, width: tw, height: th, score: score)
                        }
                    }
                }
                if best == nil || localBest.score > best!.score {
                    best = localBest
                }
                if localBest.score >= 0.62 { break }
            }
        }

        guard let best, best.score >= 0.35 else { return nil }
        NSLog(
            "[MeoCursor] sparkle match score=%.3f at %d,%d size=%dx%d",
            best.score,
            best.x,
            best.y,
            best.width,
            best.height
        )
        return best
    }

    private struct GrayImage {
        var width: Int
        var height: Int
        /// Luminance 0...1, transparent pixels forced to NaN (ignored in NCC).
        var pixels: [Float]
        var alpha: [Float]
    }

    private static func grayscaleAlpha(_ image: CGImage) -> GrayImage? {
        let w = image.width
        let h = image.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        var pixels = [Float](repeating: 0, count: w * h)
        var alpha = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let o = i * 4
            let r = Float(rgba[o])
            let g = Float(rgba[o + 1])
            let b = Float(rgba[o + 2])
            let a = Float(rgba[o + 3]) / 255
            alpha[i] = a
            pixels[i] = (0.299 * r + 0.587 * g + 0.114 * b) / 255
        }
        return GrayImage(width: w, height: h, pixels: pixels, alpha: alpha)
    }

    private static func resizeGray(_ src: GrayImage, width: Int, height: Int) -> GrayImage? {
        guard width > 0, height > 0 else { return nil }
        var pixels = [Float](repeating: 0, count: width * height)
        var alpha = [Float](repeating: 0, count: width * height)
        let xRatio = Float(src.width) / Float(width)
        let yRatio = Float(src.height) / Float(height)
        for y in 0..<height {
            for x in 0..<width {
                let sx = min(src.width - 1, Int(Float(x) * xRatio))
                let sy = min(src.height - 1, Int(Float(y) * yRatio))
                let si = sy * src.width + sx
                let di = y * width + x
                pixels[di] = src.pixels[si]
                alpha[di] = src.alpha[si]
            }
        }
        return GrayImage(width: width, height: height, pixels: pixels, alpha: alpha)
    }

    /// Alpha-weighted normalized cross-correlation on luminance.
    private static func nccScore(hay: GrayImage, needle: GrayImage, atX: Int, atY: Int) -> Double {
        let tw = needle.width
        let th = needle.height
        var sumH = 0.0, sumN = 0.0, sumHH = 0.0, sumNN = 0.0, sumHN = 0.0, wsum = 0.0
        for y in 0..<th {
            for x in 0..<tw {
                let aw = Double(needle.alpha[y * tw + x])
                if aw < 0.15 { continue }
                let hv = Double(hay.pixels[(atY + y) * hay.width + (atX + x)])
                let nv = Double(needle.pixels[y * tw + x])
                wsum += aw
                sumH += aw * hv
                sumN += aw * nv
                sumHH += aw * hv * hv
                sumNN += aw * nv * nv
                sumHN += aw * hv * nv
            }
        }
        guard wsum > 8 else { return -1 }
        let meanH = sumH / wsum
        let meanN = sumN / wsum
        let cov = sumHN - wsum * meanH * meanN
        let varH = sumHH - wsum * meanH * meanH
        let varN = sumNN - wsum * meanN * meanN
        let denom = sqrt(max(varH, 0) * max(varN, 0))
        guard denom > 1e-6 else { return -1 }
        return cov / denom
    }

    // MARK: - Click

    private static func clickMatch(
        _ match: Match,
        windowBounds: CGRect,
        imageWidth: Int,
        imageHeight: Int
    ) -> Result<Void, ClickError> {
        // Map image pixels → global Quartz coords (origin top-left of main display).
        // CGWindowList bounds + CGEvent mouse positions share that space on macOS.
        let scaleX = windowBounds.width / CGFloat(imageWidth)
        let scaleY = windowBounds.height / CGFloat(imageHeight)
        let localX = (CGFloat(match.x) + CGFloat(match.width) / 2) * scaleX
        let localYFromTop = (CGFloat(match.y) + CGFloat(match.height) / 2) * scaleY
        let globalX = windowBounds.minX + localX
        let globalY = windowBounds.minY + localYFromTop

        let point = CGPoint(x: globalX, y: globalY)
        let src = CGEventSource(stateID: .hidSystemState)
        guard let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved,
                                 mouseCursorPosition: point, mouseButton: .left),
              let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown,
                                 mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp,
                               mouseCursorPosition: point, mouseButton: .left)
        else { return .failure(.notFound) }
        move.post(tap: .cghidEventTap)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        NSLog("[MeoCursor] sparkle clicked at (%.1f, %.1f)", point.x, point.y)
        return .success(())
    }
}
