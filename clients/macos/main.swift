import AppKit
import AVFoundation
import CoreLocation
import CoreWLAN
import Network
import ServiceManagement
import Speech

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

func loadSettings() -> Settings? {
    let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/personOS/mac.json")
    guard let info = try? FileManager.default.attributesOfItem(atPath: file.path),
          info[.type] as? FileAttributeType == .typeRegular,
          (info[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
          (info[.posixPermissions] as? NSNumber)?.intValue == 0o600,
          let data = try? Data(contentsOf: file),
          let settings = try? JSONDecoder().decode(Settings.self, from: data),
          settings.valid else { return nil }
    return settings
}

final class Companion: NSObject, NSApplicationDelegate {
    let voice = Voice()
    var dashboard: Dashboard?
    let location = CLLocationManager()
    let network = NWPathMonitor()
    let wireless = CWWiFiClient.shared()
    let server = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: .main)
    let settings = loadSettings()
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let toggle = NSMenuItem(title: "Enable voice at home", action: #selector(enable), keyEquivalent: "")
    let login = NSMenuItem(title: "Start at login", action: #selector(register), keyEquivalent: "")
    var reported: String?
    var nextReport = Date.distantPast
    var report: URLSessionDataTask?
    var openingUntil = Date.distantPast
    var wifi = false
    var awake = true
    var sessionID = UUID()
    var lastHome = false
    var healthyUntil = Date.distantPast
    var check: URLSessionDataTask?
    var nextCheck = Date.distantPast
    var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "voice") }
        set { UserDefaults.standard.set(newValue, forKey: "voice") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let show = NSMenuItem(title: "Open dashboard", action: #selector(openDashboard), keyEquivalent: "d")
        for item in [show, toggle, login] {
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(withTitle: "Quit personOS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        status.menu = menu
        openDashboard()
        if let phrase = settings?.wakePhrase { voice.wakePhrase = phrase }
        voice.allowed = { [weak self] in self?.allowed ?? false }
        voice.submit = { [weak self] text, done in self?.send(text, done) }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleepNow), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        network.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                self?.wifi = path.status == .satisfied && path.usesInterfaceType(.wifi)
                self?.reset()
            }
        }
        network.start(queue: DispatchQueue(label: "personOS.network"))
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        refresh()
    }

    @objc func openDashboard() {
        guard let settings else { return }
        if dashboard == nil { dashboard = Dashboard(settings) }
        dashboard?.show()
    }

    @objc func enable() {
        enabled.toggle()
        reset()
        guard enabled else { return }
        NSApp.activate(ignoringOtherApps: true)
        location.requestWhenInUseAuthorization()
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            if granted { SFSpeechRecognizer.requestAuthorization { _ in } }
        }
    }

    @objc func register() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            SMAppService.openSystemSettingsLoginItems()
        }
        if SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    @objc func sleepNow() { awake = false; reset() }
    @objc func wake() { awake = true; reset() }

    var home: Bool {
        guard enabled, awake, wifi, let interface = wireless.interface(), interface.powerOn() else { return false }
        return settings?.home(wifi: wifi, ssid: interface.ssid(), bssid: interface.bssid()) == true
    }

    var authorized: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized &&
            SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    var allowed: Bool { enabled && authorized && Date() < healthyUntil && home }

    func reset() {
        voice.stop()
        sessionID = UUID()
        report?.cancel()
        report = nil
        reported = nil
        check?.cancel()
        check = nil
        healthyUntil = .distantPast
        nextCheck = .distantPast
        lastHome = home
        refresh()
    }

    func refresh() {
        toggle.state = enabled ? .on : .off
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let atHome = home
        if atHome != lastHome {
            DispatchQueue.main.async { self.reset() }
            voice.stop()
            return
        }
        if allowed { voice.listen() } else if voice.state != "Muted" { voice.stop() }
        if allowed { publishState(); checkIntervals() }
        let label: String
        if settings == nil { label = "Check mac.json" }
        else if !enabled { label = "Muted" }
        else if !authorized { label = "Check permissions" }
        else if !atHome { label = "Away" }
        else if Date() >= healthyUntil { label = "Offline" }
        else if openingUntil > Date() {
            let dots = String(repeating: ".", count: Int(Date().timeIntervalSince1970 * 2) % 3 + 1)
            label = "Opening Chrome" + dots
        } else { label = voice.state }
        status.button?.title = "personOS · " + label
        guard let settings, enabled, authorized, atHome, check == nil, Date() >= nextCheck else { return }
        let id = sessionID
        nextCheck = Date().addingTimeInterval(4)
        var request = URLRequest(url: settings.PERSONOS_API_URL.appendingPathComponent("health"))
        request.timeoutInterval = 2
        request.cachePolicy = .reloadIgnoringLocalCacheData
        check = server.dataTask(with: request) { data, response, _ in
            guard self.sessionID == id else { return }
            self.check = nil
            if (response as? HTTPURLResponse)?.statusCode == 200, let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               json["status"] as? String == "ok" {
                self.healthyUntil = Date().addingTimeInterval(7)
            } else {
                self.healthyUntil = .distantPast
            }
            self.refresh()
        }
        check?.resume()
    }

    // An expired state on the server is idle. Send nothing after leaving home.
    func publishState() {
        guard report == nil, let settings else { return }
        let current: String
        switch voice.state {
        case "Listening": current = "listening"
        case "Waiting": current = "thinking"
        case "Speaking": current = "speaking"
        default: current = "idle"
        }
        guard current != reported || Date() >= nextReport else { return }
        let id = sessionID
        reported = current
        nextReport = Date().addingTimeInterval(15)
        var request = URLRequest(url: settings.PERSONOS_API_URL.appendingPathComponent("voice/state"))
        request.httpMethod = "POST"
        request.timeoutInterval = 3
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + settings.PERSONOS_TOKEN, forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONEncoder().encode(["state": current])
        report = server.dataTask(with: request) { _, _, _ in
            if self.sessionID == id { self.report = nil }
        }
        report?.resume()
    }

    var nextIntervalCheck = Date.distantPast
    func checkIntervals() {
        guard let settings, let rules = settings.intervals, !rules.isEmpty,
              voice.state == "Listening", Date() >= nextIntervalCheck else { return }
        let hour = Calendar.current.component(.hour, from: Date())
        guard hour >= 9 && hour < 21 else { return }
        nextIntervalCheck = Date().addingTimeInterval(300)
        let id = sessionID
        let endpoint = settings.PERSONOS_API_URL.appendingPathComponent("events")
        var request = URLRequest(url: endpoint.appending(queryItems: [
            URLQueryItem(name: "kind", value: "interval"),
            URLQueryItem(name: "limit", value: "1000")]))
        request.timeoutInterval = 8
        request.setValue("Bearer " + settings.PERSONOS_TOKEN, forHTTPHeaderField: "Authorization")
        server.dataTask(with: request) { data, response, _ in
            guard self.sessionID == id, self.allowed, let data,
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let entries = try? JSONDecoder().decode([IntervalEntry].self, from: data) else { return }
            for rule in rules {
                if let (key, question) = checkIn(rule, entries: entries, now: Date()),
                   !UserDefaults.standard.bool(forKey: key), self.voice.prompt(question) {
                    UserDefaults.standard.set(true, forKey: key)
                    break
                }
            }
        }.resume()
    }

    func send(_ text: String, _ done: @escaping (String?) -> Void) -> URLSessionDataTask? {
        guard allowed, let settings else { return nil }
        if let key = requestedTool(text, tools: settings.tools ?? [:], aliases: settings.aliases ?? [:]) {
            let reply = openChrome(settings.tools?[key])
            if reply.hasPrefix("Opening") { openingUntil = Date().addingTimeInterval(2) }
            DispatchQueue.main.async { done(reply) }
            return nil
        }
        if let rule = settings.intervals?.first(where: { $0.matches(text) }) {
            var log = URLRequest(url: settings.PERSONOS_API_URL.appendingPathComponent("events"))
            log.httpMethod = "POST"
            log.timeoutInterval = 8
            log.setValue("application/json", forHTTPHeaderField: "Content-Type")
            log.setValue("Bearer " + settings.PERSONOS_TOKEN, forHTTPHeaderField: "Authorization")
            log.httpBody = try? JSONEncoder().encode([
                "source": "interval", "kind": "interval", "title": rule.id,
                "external_id": rule.id + "/" + dayFormatter().string(from: Date())])
            let task = server.dataTask(with: log) { _, response, _ in
                done((response as? HTTPURLResponse)?.statusCode == 200 ? "Logged for today." : "I couldn't save that.")
            }
            task.resume()
            return task
        }
        var request = URLRequest(url: settings.PERSONOS_API_URL.appendingPathComponent("voice"))
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + settings.PERSONOS_TOKEN, forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "transcript": text, "external_id": UUID().uuidString,
            "context": ["channel": "macos", "session_id": sessionID.uuidString]
        ])
        let task = server.dataTask(with: request) { data, response, _ in
            guard (response as? HTTPURLResponse)?.statusCode == 200, let data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { done(nil); return }
            done(object["reply"] as? String)
        }
        task.resume()
        return task
    }

    func applicationWillTerminate(_ notification: Notification) {
        voice.stop()
        server.invalidateAndCancel()
    }
}

if CommandLine.arguments.dropFirst().first == "--open-link" {
    guard let settings = loadSettings(),
          let input = readLine(), input.utf8.count <= 32768,
          let request = try? JSONDecoder().decode(LinkRequest.self, from: Data(input.utf8)),
          let link = request.resolve(settings) else {
        print("Check settings, HTTPS link and profile selection.")
        exit(2)
    }
    let reply = openChrome(link)
    print(reply)
    exit(reply == "Opening it in Chrome." ? 0 : 1)
}

let app = NSApplication.shared
let companion = Companion()
app.delegate = companion
app.run()
