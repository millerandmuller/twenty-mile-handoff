import AVFoundation
import Foundation
import HandoffCore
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
    private var heard = DictationText()

    var supportsOnDevice: Bool { recognizer?.supportsOnDeviceRecognition ?? false }

    /// `existing` is the note so far; dictated words are appended to it.
    func start(after existing: String) async {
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
            try beginSession(recognizer, after: existing)
        } catch {
            self.error = "Dictation could not start. Typing always works."
            stop()
        }
    }

    private func beginSession(_ recognizer: SFSpeechRecognizer, after existing: String) throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
        try audio.setActive(true, options: .notifyOthersOnDeactivation)

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        self.request = request
        heard = DictationText(after: existing)
        transcript = heard.text

        let input = engine.inputNode
        input.removeTap(onBus: 0)
        // The system calls these closures off the main actor. @Sendable stops them inheriting
        // this class's isolation, which traps at runtime in Swift 6 mode.
        // The request is not Sendable; the tap only appends audio buffers to it.
        nonisolated(unsafe) let sink = request
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { @Sendable buffer, _ in
            sink.append(buffer)
        }
        engine.prepare()
        try engine.start()
        isListening = true

        task = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            // Metadata arrives with the last transcript of an utterance.
            let utteranceEnded = result?.speechRecognitionMetadata != nil
            let finished = error != nil || isFinal
            Task { @MainActor in
                // Ignore late callbacks from a session that has been stopped.
                guard let self, self.request === sink else { return }
                if let text {
                    self.heard.update(text, utteranceEnded: utteranceEnded, isFinal: isFinal)
                    self.transcript = self.heard.text
                }
                if finished { self.stop() }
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
            SFSpeechRecognizer.requestAuthorization { @Sendable status in
                c.resume(returning: status == .authorized)
            }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }
}
