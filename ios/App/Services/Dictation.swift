import AVFoundation
import Foundation
import Observation
import Speech

/// Dictation with Apple's on-device speech recognition (works in airplane mode).
/// Speech-to-text is not generative inference; the alert itself is written by Firebase AI Logic.
@MainActor
@Observable
final class Dictation {
    private(set) var isListening = false
    private(set) var transcript = ""
    var error = ""

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    var supportsOnDevice: Bool { recognizer?.supportsOnDeviceRecognition ?? false }

    func start() async {
        error = ""
        guard await Self.authorize() else {
            error = "Dictation needs speech and microphone permission. Typing always works."
            return
        }
        guard let recognizer, recognizer.supportsOnDeviceRecognition else {
            error = "On-device dictation for English is not installed on this iPhone. Typing always works."
            return
        }
        do {
            try beginSession(recognizer)
        } catch {
            self.error = "Dictation could not start. Typing always works."
            stop()
        }
    }

    private func beginSession(_ recognizer: SFSpeechRecognizer) throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
        try audio.setActive(true, options: .notifyOthersOnDeactivation)

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        self.request = request
        transcript = ""

        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        try engine.start()
        isListening = true

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let finished = error != nil || (result?.isFinal ?? false)
            Task { @MainActor in
                if let text { self?.transcript = text }
                if finished { self?.stop() }
            }
        }
    }

    func stop() {
        guard isListening || task != nil else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        isListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static func authorize() async -> Bool {
        let speech = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }
}
