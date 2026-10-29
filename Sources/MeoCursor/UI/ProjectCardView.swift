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

    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }
}
