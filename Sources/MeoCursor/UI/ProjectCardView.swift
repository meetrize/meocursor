import Foundation

enum RelativeTime {
    static func format(_ date: Date, now: Date = Date()) -> String {
        let s = now.timeIntervalSince(date)
        if s < 1 { return "刚刚" }
        if s < 60 { return String(format: "%.0f 秒前", s) }
        if s < 3600 { return String(format: "%.0f 分钟前", s / 60) }
        if s < 86_400 { return String(format: "%.0f 小时前", s / 3600) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f.string(from: date)
    }

    /// Compact age for dense UI, e.g. `1s` / `2m` / `3h` / `4d` / `2y`.
    static func compactAge(_ date: Date, now: Date = Date()) -> String {
        let s = max(0, Int(now.timeIntervalSince(date)))
        if s < 60 { return "\(s)s" }
        let m = s / 60
        if m < 60 { return "\(m)m" }
        let h = m / 60
        if h < 24 { return "\(h)h" }
        let d = h / 24
        if d < 365 { return "\(d)d" }
        return "\(d / 365)y"
    }

    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }
}
