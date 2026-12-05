import Foundation

/// L'API parle en UTC (ISO 8601) ; l'interface affiche toujours l'heure de Bruxelles.
let BRUSSELS = TimeZone(identifier: "Europe/Brussels")!

private let isoFrac: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()

private let isoPlain: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
}()

private let hhmm: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = BRUSSELS
    f.dateFormat = "HH:mm"
    return f
}()

private let ddmm: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = BRUSSELS
    f.dateFormat = "dd.MM"
    return f
}()

func parseDate(_ iso: String?) -> Date? {
    guard let iso, !iso.isEmpty else { return nil }
    return isoPlain.date(from: iso) ?? isoFrac.date(from: iso)
}

func isoString(_ d: Date) -> String { isoPlain.string(from: d) }

/// « 14:05 », heure de Bruxelles.
func formatTime(_ iso: String?) -> String {
    guard let d = parseDate(iso) else { return "—" }
    return hhmm.string(from: d)
}

func formatTime(_ d: Date) -> String { hhmm.string(from: d) }

/// « 05.12 », jour à Bruxelles
func formatDay(_ iso: String?) -> String {
    guard let d = parseDate(iso) else { return "" }
    return ddmm.string(from: d)
}

/// Minutes restantes avant l'instant, arrondies vers le bas, jamais négatives (comme le site).
func minutesUntil(_ iso: String?, now: Date = Date()) -> Int {
    guard let d = parseDate(iso) else { return 0 }
    return max(0, Int(floor(d.timeIntervalSince(now) / 60)))
}

/// Écart en minutes entre deux heures (b − a)
func minutesBetween(_ a: String?, _ b: String?) -> Int {
    guard let x = parseDate(a), let y = parseDate(b) else { return 0 }
    return Int((y.timeIntervalSince(x) / 60).rounded())
}

func formatDuration(_ min: Int) -> String {
    let h = min / 60, m = min % 60
    return h > 0 ? "\(h) h \(String(format: "%02d", m))" : "\(m) min"
}
