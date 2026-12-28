import Foundation

/// The public web pages, in the language the app shows. They live on the
/// `gh-pages` branch of this repository.
enum AppLinks {
    static var privacy: URL { page("privacy.html") }
    static var howItWorks: URL { page("how-it-works.html") }
    /// Help, and how to write to us.
    static var support: URL { page("index.html") }

    private static func page(_ name: String) -> URL {
        let site = URL(string: "https://bohanren2004.github.io/stress-monitor-public/")!
        let isChinese = L10n.locale.language.languageCode?.identifier == "zh"
        return (isChinese ? site.appending(path: "zh") : site).appending(path: name)
    }
}
