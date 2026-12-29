import CoreGraphics
import FocusLensKit
import Foundation

/// Turns raw values into the text shown in the panel.
enum Format {
    /// "1/25", "1/8000", "2", "1.3" — the unit ("s") is added by the caller.
    static func shutter(_ seconds: Double) -> String {
        guard seconds > 0 else { return "—" }
        if seconds >= 0.4 {
            let rounded = (seconds * 10).rounded() / 10
            return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
        }
        return "1/\(Int((1 / seconds).rounded()))"
    }

    static func shutterWithUnit(_ seconds: Double) -> String { shutter(seconds) + " s" }

    /// "f/5", "f/2.8", "f/1.78"
    static func aperture(_ f: Double) -> String { "f/" + trimmed(f, decimals: 2) }

    static func focal(_ mm: Double) -> String { trimmed(mm, decimals: mm < 10 ? 1 : 0) }

    static func trimmed(_ value: Double, decimals: Int) -> String {
        var s = String(format: "%.\(decimals)f", value)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s
    }

    static func bias(_ ev: Double) -> String {
        if abs(ev) < 0.005 { return "±0 EV" }
        return String(format: "%+.1f EV", ev)
    }

    static func bytes(_ count: Int64) -> String {
        let mb = Double(count) / 1_000_000
        if mb >= 1000 { return String(format: "%.2f GB", mb / 1000) }
        if mb >= 1 { return String(format: "%.1f MB", mb) }
        return String(format: "%.0f KB", Double(count) / 1000)
    }

    static func percent(_ fraction: Double) -> String {
        let p = fraction * 100
        if p == 0 { return "0%" }
        if p < 0.01 { return "<0.01%" }
        if p < 1 { return String(format: "%.2f%%", p) }
        return String(format: "%.1f%%", p)
    }

    /// "2026-12-22 22:43:56"
    static func dateTime(_ c: DateComponents) -> String {
        String(format: "%04d-%02d-%02d %02d:%02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    static func date(_ c: DateComponents) -> String {
        String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func time(_ c: DateComponents) -> String {
        String(format: "%02d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    /// "UTC−08:00"
    static func utcOffset(_ seconds: Int) -> String {
        let sign = seconds < 0 ? "−" : "+"
        let a = abs(seconds)
        return String(format: "UTC%@%02d:%02d", sign, a / 3600, (a % 3600) / 60)
    }

    static func weekday(_ capture: CaptureTime, locale: Locale) -> String? {
        guard let date = capture.localAsDate else { return nil }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "EEEE"
        return f.string(from: date)
    }

    static func coordinate(_ gps: GPSInfo) -> String {
        String(format: "%.4f°%@, %.4f°%@", abs(gps.latitude), gps.latitude >= 0 ? "N" : "S",
               abs(gps.longitude), gps.longitude >= 0 ? "E" : "W")
    }

    /// Names where a normalised point sits in the frame, e.g. "bottom left".
    static func position(_ point: CGPoint, language: AppLanguage) -> String {
        let h: L? = point.x < 0.38 ? .posLeft : (point.x > 0.62 ? .posRight : nil)
        let v: L? = point.y < 0.38 ? .posTop : (point.y > 0.62 ? .posBottom : nil)
        let chinese = language.resolved == .chinese
        switch (h, v) {
        case (nil, nil): return language.text(.posCenter)
        case (let h?, nil): return language.text(h)
        case (nil, let v?): return language.text(v)
        case (let h?, let v?):
            return chinese ? language.text(h) + language.text(v) : language.text(v) + " " + language.text(h)
        }
    }
}
