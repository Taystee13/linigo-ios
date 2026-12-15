import Foundation

let LANGUAGES = ["fr", "nl", "de", "en"]

/// Langue de l'appareil si elle fait partie des quatre langues de linigo, sinon le français.
func systemLanguage() -> String {
    for id in Locale.preferredLanguages {
        let code = String(id.prefix(2)).lowercased()
        if LANGUAGES.contains(code) { return code }
    }
    return "fr"
}

/// Textes de l'interface : traductions du site (messages/web) complétées par celles de l'app (messages/app),
/// les mêmes fichiers que l'app Android. Format ICU comme next-intl : {nom}, {n, plural, one {…} other {…}}.
final class Messages {
    let lang: String
    private let flat: [String: String]

    /// Langue choisie dans l'assistant (ou la langue de l'appareil) ; rechargée quand elle change
    static var shared = Messages.load(UserDefaults.standard.string(forKey: "lang") ?? systemLanguage())

    private init(lang: String, flat: [String: String]) {
        self.lang = lang
        self.flat = flat
    }

    static func load(_ lang: String) -> Messages {
        var flat: [String: String] = [:]
        for dir in ["web", "app"] {
            // Le français sert de base : une clé non traduite s'affiche en français plutôt qu'en code
            for l in (lang == "fr" ? ["fr"] : ["fr", lang]) {
                guard let url = Bundle.main.url(forResource: l, withExtension: "json", subdirectory: "messages/\(dir)"),
                      let data = try? Data(contentsOf: url),
                      let obj = try? JSONSerialization.jsonObject(with: data) else { continue }
                flatten("", obj, &flat)
            }
        }
        return Messages(lang: lang, flat: flat)
    }

    private static func flatten(_ prefix: String, _ o: Any, _ out: inout [String: String]) {
        if let d = o as? [String: Any] {
            for (k, v) in d { flatten(prefix.isEmpty ? k : "\(prefix).\(k)", v, &out) }
        } else if let s = o as? String {
            // Textes partagés avec Android : « réglages Android » devient « réglages iOS »
            out[prefix] = s.replacingOccurrences(of: "Android", with: "iOS")
        } else if let n = o as? NSNumber {
            out[prefix] = n.stringValue
        }
    }

    func has(_ key: String) -> Bool { flat[key] != nil }

    func t(_ key: String, _ args: [String: Any] = [:]) -> String {
        guard let raw = flat[key] else { return key }
        if args.isEmpty && !raw.contains("{") { return raw }
        return Icu.format(raw, args, lang)
    }
}

/// Texte traduit (langue de l'appareil)
func t(_ key: String, _ args: [String: Any] = [:]) -> String { Messages.shared.t(key, args) }

var appLang: String { Messages.shared.lang }

/// Sous-ensemble ICU MessageFormat utilisé par les traductions du site.
enum Icu {
    static func format(_ pattern: String, _ args: [String: Any], _ lang: String) -> String {
        let s = Array(pattern)
        var out = ""
        var i = 0
        while i < s.count {
            if s[i] == "{" {
                let end = matching(s, i)
                out += argument(String(s[(i + 1)..<max(i + 1, end)]), args, lang)
                i = end + 1
            } else {
                out.append(s[i])
                i += 1
            }
        }
        return out
    }

    private static func matching(_ s: [Character], _ open: Int) -> Int {
        var depth = 0
        var j = open
        while j < s.count {
            if s[j] == "{" { depth += 1 }
            if s[j] == "}" {
                depth -= 1
                if depth == 0 { return j }
            }
            j += 1
        }
        return s.count - 1
    }

    private static func argument(_ body: String, _ args: [String: Any], _ lang: String) -> String {
        let parts = body.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false).map { String($0) }
        let name = parts[0].trimmingCharacters(in: .whitespaces)
        let value = args[name]
        if parts.count < 3 {
            if let v = value { return "\(v)" }
            return "{\(name)}"
        }
        let type = parts[1].trimmingCharacters(in: .whitespaces)
        let opts = options(parts[2])
        switch type {
        case "plural":
            let n: Double
            if let i = value as? Int { n = Double(i) } else if let d = value as? Double { n = d } else { n = Double("\(value ?? 0)") ?? 0 }
            let chosen = opts["=\(Int(n))"] ?? opts[pluralCategory(n, lang)] ?? opts["other"] ?? ""
            let num = n.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(n)) : String(n)
            return format(chosen, args, lang).replacingOccurrences(of: "#", with: num)
        case "select":
            return format(opts["\(value ?? "")"] ?? opts["other"] ?? "", args, lang)
        default:
            if let v = value { return "\(v)" }
            return ""
        }
    }

    private static func options(_ str: String) -> [String: String] {
        let s = Array(str)
        var map: [String: String] = [:]
        var i = 0
        while i < s.count {
            while i < s.count && s[i].isWhitespace { i += 1 }
            let start = i
            while i < s.count && s[i] != "{" && !s[i].isWhitespace { i += 1 }
            let key = String(s[start..<i])
            while i < s.count && s[i] != "{" { i += 1 }
            if i >= s.count { break }
            let end = matching(s, i)
            map[key] = String(s[(i + 1)..<max(i + 1, end)])
            i = end + 1
        }
        return map
    }

    /// Règles CLDR simplifiées : en français 0 et 1 sont au singulier.
    private static func pluralCategory(_ n: Double, _ lang: String) -> String {
        if lang == "fr" { return n >= 0 && n < 2 ? "one" : "other" }
        return n == 1 ? "one" : "other"
    }
}
