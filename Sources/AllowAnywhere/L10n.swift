import Foundation

enum AppLanguage {
    /// The UI follows the system's preferred language: Simplified Chinese for zh-*,
    /// English otherwise. Keeping it tiny avoids resource-bundle plumbing in a
    /// single-binary build.
    static var isChinese: Bool {
        let preferred = Locale.preferredLanguages.first ?? "zh-Hans"
        return preferred.lowercased().hasPrefix("zh")
    }
}

/// Inline bilingual string helper: `L("中文", "English")`.
func L(_ zh: String, _ en: String) -> String {
    AppLanguage.isChinese ? zh : en
}
