import Foundation

/// Resolve the app-specific language once per launch. Command-line tools have no lproj bundle.
enum L10n {
    static let language: String = {
        let preferred = Bundle.preferredLocalizations(from: ["en", "ko"], forPreferences: Locale.preferredLanguages)
        return preferred.first == "ko" ? "ko" : "en"
    }()
    static let locale = Locale(identifier: language == "ko" ? "ko_KR" : "en_GB")
    private static let resources: Bundle = {
        let main = Bundle.main
        let source = main.bundleURL.pathExtension == "app" ? main :
            Bundle(url: main.executableURL?.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() ?? main.bundleURL) ?? main
        return source.url(forResource: language, withExtension: "lproj").flatMap(Bundle.init(url:)) ?? source
    }()
    private static let field = try! NSRegularExpression(pattern: #"\{([0-9]+)\}"#)

    /// Substitute in reverse order, once, so a user name such as "{1}" is never reinterpreted.
    static func text(_ key: String, _ arguments: Any...) -> String {
        let template = resources.localizedString(forKey: key, value: key, table: nil)
        guard !arguments.isEmpty else { return template }
        let result = NSMutableString(string: template)
        for m in field.matches(in: template, range: NSRange(location: 0, length: result.length)).reversed() {
            guard let index = Int((template as NSString).substring(with: m.range(at: 1))), arguments.indices.contains(index) else { continue }
            result.replaceCharacters(in: m.range, with: String(describing: arguments[index]))
        }
        return result as String
    }
}
