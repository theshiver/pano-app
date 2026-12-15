import Foundation

enum PanoUIL10n {
    static func string(_ key: String) -> String {
        Bundle.module.localizedString(forKey: key, value: nil, table: nil)
    }

    static func string(_ key: String, language: String) -> String {
        guard let path = Bundle.module.path(forResource: language, ofType: "lproj"),
            let bundle = Bundle(path: path)
        else {
            return key
        }
        return bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), locale: Locale.current, arguments: arguments)
    }

    static func format(_ key: String, language: String, _ arguments: CVarArg...) -> String {
        String(format: string(key, language: language), locale: Locale(identifier: language), arguments: arguments)
    }
}
