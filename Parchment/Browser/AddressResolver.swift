import Foundation

/// Turns what was typed into the address bar into a page to load: an address if it looks like
/// one, otherwise a search.
enum AddressResolver {

    /// Schemes the browser loads itself. Anything else (obsidian:, mailto:, tel:) is handed to
    /// the app that owns it.
    static let webSchemes: Set<String> = ["http", "https", "about", "blob", "data", "file"]

    static func resolve(_ typed: String, engine: SearchEngine = .google, customTemplate: String = "") -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if let url = explicitURL(text) { return url }
        if looksLikeHost(text), let url = URL(string: encodingSpaces(defaultScheme(for: text) + text)) { return url }
        return searchURL(for: text, engine: engine, customTemplate: customTemplate)
    }

    /// The search page for some words.
    static func searchURL(for query: String, engine: SearchEngine = .google, customTemplate: String = "") -> URL? {
        var template = engine == .custom ? customTemplate.trimmingCharacters(in: .whitespaces) : engine.template
        // A custom engine that isn't a usable address falls back to Google.
        if !template.contains("{query}") || URL(string: template.replacingOccurrences(of: "{query}", with: "x")) == nil {
            template = SearchEngine.google.template
        }
        // Everything that means something inside a query string is escaped, "+" and "&" included.
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return URL(string: template.replacingOccurrences(of: "{query}", with: encoded))
    }

    /// An address for display: no scheme, no "www.", no trailing slash.
    static func displayText(for url: String) -> String {
        var text = url
        for prefix in ["https://", "http://"] where text.lowercased().hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        if text.lowercased().hasPrefix("www.") { text = String(text.dropFirst(4)) }
        if text.hasSuffix("/") && text.filter({ $0 == "/" }).count == 1 { text = String(text.dropLast()) }
        return text
    }

    /// The site a page belongs to ("example.com"), for tab labels and clipping.
    static func domain(of url: String) -> String {
        guard let host = URL(string: url)?.host?.lowercased() else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// True for addresses the browser should not load itself, such as obsidian://open?….
    static func isExternalScheme(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return !webSchemes.contains(scheme)
    }

    // MARK: - Reading what was typed

    /// Text that already names its scheme: "https://…", "obsidian://…", "about:blank".
    private static func explicitURL(_ text: String) -> URL? {
        guard !text.contains(" ") || text.lowercased().hasPrefix("http") else { return nil }
        guard let range = text.range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*:"#, options: .regularExpression) else { return nil }
        let scheme = text[range].dropLast().lowercased()
        let rest = text[range.upperBound...]
        // "localhost:3000" and "example.com:8080/x" are a host and a port, not a scheme.
        if !rest.hasPrefix("//") && rest.first?.isNumber == true && scheme != "about" { return nil }
        if ["http", "https", "file", "ftp"].contains(scheme) && !rest.hasPrefix("//") { return nil }
        return URL(string: encodingSpaces(text))
    }

    /// "example.com", "sub.example.co.uk/path", "localhost:3000", "192.168.1.20:8765".
    private static func looksLikeHost(_ text: String) -> Bool {
        guard !text.contains(" ") else { return false }
        let hostPart = text.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? text
        let host = hostPart.split(separator: ":").first.map(String.init) ?? hostPart
        if hostPart.contains(":"),
           hostPart.range(of: #":[0-9]{1,5}$"#, options: .regularExpression) == nil { return false }
        if host.lowercased() == "localhost" { return true }
        if host.range(of: #"^[0-9]{1,3}(\.[0-9]{1,3}){3}$"#, options: .regularExpression) != nil { return true }
        // Labels of letters, digits and hyphens, ending in a top-level domain of letters.
        return host.range(of: #"^([a-zA-Z0-9]([a-zA-Z0-9\-]*[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$"#, options: .regularExpression) != nil
    }

    /// Plain http for a machine on this network, https for everything else.
    private static func defaultScheme(for text: String) -> String {
        let host = (text.split(separator: "/").first.map(String.init) ?? text).split(separator: ":").first.map(String.init) ?? text
        let lower = host.lowercased()
        let isLocal = lower == "localhost" || lower.hasSuffix(".local")
            || lower.range(of: #"^(127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[01])\.)"#, options: .regularExpression) != nil
        return isLocal ? "http://" : "https://"
    }

    private static func encodingSpaces(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "%20")
    }
}
