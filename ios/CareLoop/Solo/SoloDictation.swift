import AVFoundation
import Speech
import SwiftUI

/// This session never writes an audio file or starts a network-capable request.
@MainActor
final class SoloDictation: ObservableObject {
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    private var generation = UUID()
    private var engine: AVAudioEngine?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var activated = false
    private let unavailable = "On-device dictation is unavailable. Continue typing your recap."

    func start(language: String, append: @escaping (String) -> Void) {
        guard !busy else { return }
        guard let service = SFSpeechRecognizer(locale: Locale(identifier: language)),
              service.supportsOnDeviceRecognition else {
            message = unavailable
            return
        }
        busy = true
        message = "Waiting for permission…"
        let token = generation
        Task { [weak self] in
            let permission: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard self?.generation == token else { return }
            guard permission == .authorized else {
                self?.stop("Speech permission unavailable. Continue typing.")
                return
            }
            let allowed: Bool = await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
            }
            guard let self, self.generation == token else { return }
            guard allowed, service.supportsOnDeviceRecognition else {
                self.stop(self.unavailable)
                return
            }
            self.listen(service, token: token, append: append)
        }
    }

    private func listen(_ service: SFSpeechRecognizer, token: UUID, append: @escaping (String) -> Void) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            activated = true
            let recorder = AVAudioEngine()
            let input = recorder.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else {
                stop(unavailable)
                return
            }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            recognizer = service
            engine = recorder
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.append(buffer)
            }
            recorder.prepare()
            try recorder.start()
            message = "Listening on this iPhone…"
            task = service.recognitionTask(with: request) { [weak self] result, error in
                let transcript = result?.bestTranscription.formattedString
                let final = result?.isFinal == true
                let failed = error != nil
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    if let transcript, !transcript.isEmpty { append(transcript) }
                    if failed { self.stop(self.unavailable) }
                    else if final { self.stop() }
                }
            }
        } catch { stop(unavailable) }
    }

    func stop(_ status: String = "") {
        generation = UUID()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        task?.cancel()
        task = nil
        recognizer = nil
        if activated {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            activated = false
        }
        busy = false
        message = status
    }
}
