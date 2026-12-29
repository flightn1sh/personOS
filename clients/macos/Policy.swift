import Foundation

struct Settings: Decodable {
    let PERSONOS_API_URL: URL
    let PERSONOS_TOKEN: String
    let homeSSIDs: [String]
    let homeBSSIDs: [String]
    let tools: [String: ToolLink]?
    var wakePhrase: String? = nil
    var aliases: [String: String]? = nil
    var intervals: [IntervalRule]? = nil
    var valid: Bool {
        let url = PERSONOS_API_URL
        let loopback = ["localhost", "127.0.0.1"].contains(url.host ?? "")
        return url.host != nil && url.user == nil && url.password == nil &&
            url.query == nil && url.fragment == nil &&
            (url.scheme == "https" || (loopback && url.scheme == "http")) &&
            !PERSONOS_TOKEN.isEmpty && !homeSSIDs.isEmpty && homeSSIDs.allSatisfy { !$0.isEmpty }
    }

    func home(wifi: Bool, ssid: String?, bssid: String?) -> Bool {
        guard valid, wifi, let ssid, homeSSIDs.contains(ssid) else { return false }
        if homeBSSIDs.isEmpty { return true }
        guard let id = bssid?.lowercased(),
              id.range(of: #"^([a-f0-9]{2}:){5}[a-f0-9]{2}$"#, options: .regularExpression) != nil,
              !["00:00:00:00:00:00", "ff:ff:ff:ff:ff:ff", "02:00:00:00:00:00"].contains(id)
        else { return false }
        return homeBSSIDs.contains { $0.lowercased() == id }
    }
}

func command(_ text: String, wakePhrase: String = "Hey personOS") -> String? {
    let words = wakePhrase.split(whereSeparator: { $0.isWhitespace })
    guard !words.isEmpty else { return nil }
    let pattern = words.map { NSRegularExpression.escapedPattern(for: String($0)) }
        .joined(separator: #"[\s,]+"#)
    guard let prefix = text.range(of: "^" + pattern + #"(?=[\s,.:!?-]|$)[\s,.:!?-]*"#,
                                  options: [.regularExpression, .caseInsensitive]) else { return nil }
    let body = text[prefix.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    return body.isEmpty ? nil : body
}

struct ToolLink: Decodable {
    let url: URL
    let email: String

    func arguments(localState: Data) -> [String]? {
        guard url.scheme == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, !email.isEmpty,
              let state = try? JSONDecoder().decode(ChromeState.self, from: localState)
        else { return nil }
        let matches = state.profile.info_cache.filter {
            $0.value.user_name?.lowercased() == email.lowercased()
        }
        guard matches.count == 1, let directory = matches.first?.key,
              directory.range(of: #"^(Default|Profile [0-9]+)$"#, options: .regularExpression) != nil
        else { return nil }
        return ["--profile-directory=" + directory, url.absoluteString]
    }
}

private struct ChromeState: Decodable {
    struct Profile: Decodable {
        struct Entry: Decodable { let user_name: String? }
        let info_cache: [String: Entry]
    }
    let profile: Profile
}

func requestedTool(_ text: String, tools: [String: ToolLink], aliases: [String: String]) -> String? {
    func normalize(_ value: String) -> String {
        value.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }
    let normalized = normalize(text)
    for prefix in ["open", "launch", "showme", "pullup"] where normalized.hasPrefix(prefix) {
        let name = String(normalized.dropFirst(prefix.count))
        let names = name.hasPrefix("my") ? [name, String(name.dropFirst(2))] : [name]
        guard !name.isEmpty else { return "" }
        var matches = Set(tools.keys.filter { names.contains(normalize($0)) })
        for (alias, key) in aliases where names.contains(normalize(alias)) && tools[key] != nil {
            matches.insert(key)
        }
        return matches.count == 1 ? matches.first : ""
    }
    return nil
}
