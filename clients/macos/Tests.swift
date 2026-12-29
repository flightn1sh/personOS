import Foundation

@main
struct Tests {
    static func main() throws {
        let settings = Settings(PERSONOS_API_URL: URL(string: "https://example.org")!,
                                PERSONOS_TOKEN: "test", homeSSIDs: ["home"],
                                homeBSSIDs: ["AA:00:11:22:33:44"], tools: nil)
        let multi = Settings(PERSONOS_API_URL: settings.PERSONOS_API_URL,
                             PERSONOS_TOKEN: "test", homeSSIDs: ["home", "home 2"],
                             homeBSSIDs: [], tools: nil)
        assert(multi.home(wifi: true, ssid: "home", bssid: nil))
        assert(multi.home(wifi: true, ssid: "home 2", bssid: nil))
        assert(!multi.home(wifi: true, ssid: "guest", bssid: nil))
        assert(!multi.home(wifi: true, ssid: nil, bssid: nil))
        assert(!multi.home(wifi: false, ssid: "home", bssid: nil))
        let bssid = "aa:00:11:22:33:44"
        assert(settings.home(wifi: true, ssid: "home", bssid: bssid))
        assert(!settings.home(wifi: false, ssid: "home", bssid: bssid))
        assert(!settings.home(wifi: true, ssid: nil, bssid: bssid))
        assert(!settings.home(wifi: true, ssid: "home", bssid: nil))
        assert(!settings.home(wifi: true, ssid: "home", bssid: "aa:00:11:22:33:45"))
        assert(!settings.home(wifi: true, ssid: "away", bssid: bssid))
        assert(command("Hey personOS, next") == "next")
        assert(command("Hey personOS") == nil)
        assert(command("They said hey personOS, next") == nil)
        assert(command("Hey Atlas, next", wakePhrase: "Hey Atlas") == "next")
        assert(command("Hey personOS, next", wakePhrase: "Hey Atlas") == nil)
        assert(command("next", wakePhrase: " ") == nil)
        let tool = ToolLink(url: URL(string: "https://example.org/tasks")!, email: "UP@example.org")
        let tools = ["calendar": tool]
        let aliases = ["schedule": "calendar"]
        assert(requestedTool("open my calendar", tools: tools, aliases: aliases) == "calendar")
        assert(requestedTool("launch schedule", tools: tools, aliases: aliases) == "calendar")
        assert(requestedTool("open calendar example.org", tools: tools, aliases: aliases) == "")
        assert(requestedTool("next", tools: tools, aliases: aliases) == nil)
        let state = Data(#"{"profile":{"info_cache":{"Profile 4":{"user_name":"up@example.org"}}}}"#.utf8)
        let duplicate = Data(#"{"profile":{"info_cache":{"Profile 4":{"user_name":"up@example.org"},"Default":{"user_name":"up@example.org"}}}}"#.utf8)
        assert(tool.arguments(localState: state) == ["--profile-directory=Profile 4", "https://example.org/tasks"])
        assert(tool.arguments(localState: duplicate) == nil)
        assert(ToolLink(url: tool.url, email: "other@example.org").arguments(localState: state) == nil)
        assert(ToolLink(url: URL(string: "http://example.org")!, email: tool.email).arguments(localState: state) == nil)
        var links = Settings(PERSONOS_API_URL: settings.PERSONOS_API_URL, PERSONOS_TOKEN: "test",
                             homeSSIDs: ["home"], homeBSSIDs: [], tools: tools)
        links.chromeProfiles = ["work": "work@example.org"]
        let path = "https://example.org/items/1?q=two%20words#part"
        let deep = LinkRequest(url: path, profile: nil).resolve(links)
        assert(deep?.url.absoluteString == path && deep?.email == "up@example.org")
        assert(LinkRequest(url: path, profile: "unknown").resolve(links) == nil)
        assert(LinkRequest(url: "https://other.example.org/", profile: "work").resolve(links)?.email == "work@example.org")
        assert(LinkRequest(url: "https://example.org.fake.test/", profile: nil).resolve(links) == nil)
        for bad in ["file:///etc/hosts", "javascript:alert(1)", "--version", "https://user@example.org/",
                    "https://example.org/\\evil", "http://example.org/", "https://example.org/ a"] {
            assert(LinkRequest(url: bad, profile: "work").resolve(links) == nil)
        }
        let rule = IntervalRule(id: "filter", question: "Changed the filter?", phrases: ["changed filter"], initialDays: 20)
        assert(rule.matches("Changed filter."))
        assert(!rule.matches("I have not changed filter"))
        let formatter = dayFormatter()
        func check(_ dates: [String], _ now: String) -> String? {
            checkIn(rule, entries: dates.map { IntervalEntry(source: "interval", external_id: "filter/" + $0) },
                    now: formatter.date(from: now)!)?.0
        }
        assert(check([], "2026-04-01") == nil)
        assert(check(["2026-03-01"], "2026-03-20") == nil)
        assert(check(["2026-03-01"], "2026-03-21") == "asked.filter/2026-03-01")
        assert(check(["2026-03-01","2026-03-11","2026-03-11"], "2026-03-20") == nil)
        assert(check(["2026-03-01","2026-03-11"], "2026-03-21") == "asked.filter/2026-03-11")
        print("Mac policy tests passed")
    }
}
