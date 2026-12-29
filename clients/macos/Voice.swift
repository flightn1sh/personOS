import AVFoundation
import Speech

// All transitions run on the main queue. A detached callback from an old
// recognition request must never be able to submit or play a later response.
final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    let engine = AVAudioEngine()
    private let speaker = AVSpeechSynthesizer()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var recognition: SFSpeechRecognitionTask?
    private var turn = UUID()
    private var utterance: AVSpeechUtterance?
    private var silence: Timer?
    private var renewal: Timer?
    private var pending: URLSessionDataTask?
    func prompt(_ message: String) -> Bool {
        guard allowed(), state == "Listening", silence == nil, recognition != nil else { return false }
        stop()
        let speech = AVSpeechUtterance(string: message)
        utterance = speech
        state = "Speaking"
        speaker.speak(speech)
        return true
    }

    private var tapped = false
    private var retryAfter = Date.distantPast
    var wakePhrase = "Hey personOS"
    var allowed: () -> Bool = { false }
    var submit: ((String, @escaping (String?) -> Void) -> URLSessionDataTask?)?
    private(set) var state = "Muted"

    override init() {
        super.init()
        speaker.delegate = self
    }

    func stop() {
        turn = UUID()
        silence?.invalidate()
        silence = nil
        renewal?.invalidate()
        pending?.cancel()
        pending = nil
        utterance = nil
        speaker.stopSpeaking(at: .immediate)
        if tapped {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            tapped = false
        }
        recognition?.cancel()
        recognition = nil
        state = "Muted"
    }

    func listen() {
        guard allowed(), recognition == nil, pending == nil, utterance == nil,
              Date() >= retryAfter else { return }
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            state = "Offline recognition unavailable"
            return
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            state = "No microphone"
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        tapped = true
        do { try engine.start() } catch { failed(); return }
        state = "Listening"
        let id = turn
        renewal = Timer.scheduledTimer(withTimeInterval: 50, repeats: false) { [weak self] _ in
            guard let self, self.turn == id else { return }
            self.stop()
        }
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.turn == id else { return }
                guard self.allowed() else { self.stop(); return }
                if error != nil { self.failed(); return }
                guard let result else { return }
                let body = command(result.bestTranscription.formattedString, wakePhrase: self.wakePhrase)
                self.silence?.invalidate()
                self.silence = Timer.scheduledTimer(withTimeInterval: result.isFinal ? 0 : 1.3,
                                                     repeats: false) { [weak self] _ in
                    guard let self, self.turn == id else { return }
                    self.stop()
                    if let body, self.allowed() { self.send(body) }
                }
            }
        }
    }

    private func failed() {
        stop()
        retryAfter = Date().addingTimeInterval(5)
        state = "Voice unavailable, retrying"
    }

    private func send(_ text: String) {
        state = "Waiting"
        let id = turn
        pending = submit?(text) { [weak self] reply in
            guard let self, self.turn == id else { return }
            self.pending = nil
            guard self.allowed(), let reply, !reply.isEmpty else { self.failed(); return }
            let speech = AVSpeechUtterance(string: reply)
            self.utterance = speech
            self.state = "Speaking"
            self.speaker.speak(speech)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish speech: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.utterance === speech else { return }
            self.utterance = nil
            self.listen()
        }
    }
}
