//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: VoiceCommandController.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Hands-free voice recognition controller for Cook Mode flashcard navigation.
//
// 2. ARCHITECTURAL ROLE:
//    Listens for voice commands like 'Next', 'Back', 'Repeat', and 'Timer' using SFSpeechRecognizer and hardware noise cancellation.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "VoiceCommandController enables hands-free cooking for messy hands. It configures AVAudioEngine with voiceChat hardware echo cancellation and listens for navigation keywords using SFSpeechRecognizer to advance cooking steps."
//
// ==============================================================================
//

//
//  VoiceCommandController.swift
//  CraveCircle (AICookBook)
//
//  Hands-free flashcard navigation by VOICE. Listens on-device (SFSpeechRecognizer +
//  AVAudioEngine) with hardware acoustic noise cancellation and "Hey Siri"-style
//  keyword activation ("Hey Crave"). Once activated, stays active until the user
//  leaves the screen or toggles off.
//

import Foundation
import Speech
import AVFoundation
import QuartzCore

@Observable
final class VoiceCommandController: NSObject {
    enum Command { case next, previous, startTimer, stopTimer }

    private(set) var isListening = false
    private(set) var available = true
    private(set) var permissionDenied = false
    private(set) var wakeActive = true
    private(set) var lastHeard = ""

    /// Fired on the main thread when a command word is heard.
    @ObservationIgnored var onCommand: ((Command) -> Void)?

    // Lazy: `@State` evaluates this class's initializer every time the owning view struct is
    // rebuilt, so the recognizer/engine are only created when a cook session actually starts.
    @ObservationIgnored private lazy var recognizer: SFSpeechRecognizer? = {
        SFSpeechRecognizer(locale: Locale(identifier: "en-US")) ?? SFSpeechRecognizer()
    }()

    @ObservationIgnored private lazy var audioEngine = AVAudioEngine()
    @ObservationIgnored private var _request: SFSpeechAudioBufferRecognitionRequest?
    /// The mic tap runs on the audio thread while the request is swapped on `audioQueue`.
    @ObservationIgnored private let requestLock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest? {
        get { requestLock.lock(); defer { requestLock.unlock() }; return _request }
        set { requestLock.lock(); _request = newValue; requestLock.unlock() }
    }
    @ObservationIgnored private var observersInstalled = false
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    /// All audio-session + engine + recognition setup runs here, OFF the main thread — those are
    /// synchronous XPC calls that can block the UI for hundreds of ms (watchdog hang).
    private let audioQueue = DispatchQueue(label: "com.cravecircle.voice.audio", qos: .userInitiated)

    @ObservationIgnored private var lastFireTime: CFTimeInterval = 0
    /// Segments before this index already produced a command. Segments after it are re-checked on
    /// every partial result, because recognition rewrites words as it goes ("for" -> "forward").
    @ObservationIgnored private var lastProcessedSegments = 0
    private let cooldown: CFTimeInterval = 0.6

    /// While true, mic audio is NOT fed to the recognizer — set this during text-to-speech so the
    /// spoken step can't echo back or self-trigger "next". Toggled by SpeechReader's start/finish.
    @ObservationIgnored private var suppressed = false
    func suppress(_ on: Bool) {
        guard suppressed != on else { return }
        suppressed = on
        audioQueue.async { [weak self] in
            guard let self else { return }
            if on {
                // Kill the recognition task so it can't time out from audio starvation during TTS.
                self.task?.cancel(); self.task = nil
                self.request?.endAudio(); self.request = nil
            } else {
                // TTS finished — spin a fresh recognition session. The engine tap is still running.
                self.lastFireTime = CACurrentMediaTime()   // cooldown so a tail word can't fire late
                if self.isListening { self.startRecognition() }
            }
        }
    }

    // Words that trigger navigation (+ common mis-hears, since on-device recognition of a single
    // short word is imperfect).
    private let nextWords: Set<String> = [
        "next", "forward", "forwards", "front", "skip", "continue", "advance",
        "nex", "neck", "necks", "nest", "nixed", "forwarded"
    ]
    private let backWords: Set<String> = [
        "back", "backward", "backwards", "previous", "prev", "last", "reverse", "return", "repeat",
        "beck", "pack", "bag", "black", "backwood"
    ]
    // "start" on a clock card, plus "start timer" / "start clock".
    private let timerWords: Set<String> = [
        "start", "starts", "timer", "clock", "timers", "timmer"
    ]
    // "stop" pauses the running timer. Matched exactly: one edit away is "step", "shop", "atop".
    private let stopWords: Set<String> = ["stop", "stops", "stopped"]

    // MARK: Lifecycle

    func start() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let status = SFSpeechRecognizer.authorizationStatus()
            print("[VoiceCommand] Speech authorizationStatus: \(status.rawValue)")
            switch status {
            case .notDetermined:
                SFSpeechRecognizer.requestAuthorization { auth in
                    DispatchQueue.main.async {
                        print("[VoiceCommand] requestAuthorization result: \(auth.rawValue)")
                        if auth == .authorized {
                            self.checkMicAndBegin()
                        } else {
                            self.permissionDenied = true
                            self.available = false
                        }
                    }
                }
            case .authorized:
                self.checkMicAndBegin()
            case .denied, .restricted:
                self.permissionDenied = true
                self.available = false
            @unknown default:
                self.available = false
            }
        }
    }

    private func checkMicAndBegin() {
        let perm = AVAudioApplication.shared.recordPermission
        print("[VoiceCommand] Mic recordPermission: \(perm.rawValue)")
        switch perm {
        case .undetermined:
            AVAudioApplication.requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async {
                    print("[VoiceCommand] Mic requestRecordPermission granted: \(granted)")
                    if granted {
                        self?.beginSession()
                    } else {
                        self?.permissionDenied = true
                        self?.available = false
                    }
                }
            }
        case .granted:
            beginSession()
        case .denied:
            publish {
                self.permissionDenied = true
                self.available = false
            }
        @unknown default:
            publish { self.available = false }
        }
    }

    func stop() {
        isListening = false
        lastHeard = ""
        audioQueue.async { [weak self] in
            self?.teardownAudio()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: Session Setup with Noise Cancellation

    /// Calls, Siri, alarms and headphones stop or change the audio input. Without this the mic
    /// went silent until the cook left and reopened cook mode.
    private func installAudioObservers() {
        guard !observersInstalled else { return }
        observersInstalled = true
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] note in
            guard let self,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            self.resumeAfterAudioChange()
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.resumeAfterAudioChange()
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self, self.isListening else { return }
            self.audioQueue.async { self.teardownAudio() }
            DispatchQueue.main.async { self.beginSession() }
        }
    }

    /// Restart the engine (the input format may have changed) and a fresh recognition request.
    private func resumeAfterAudioChange() {
        audioQueue.async { [weak self] in
            guard let self, self.isListening else { return }
            try? AVAudioSession.sharedInstance().setActive(true, options: .notifyOthersOnDeactivation)
            if !self.audioEngine.isRunning { guard self.startEngine() else { return } }
            if !self.suppressed { self.startRecognition() }
        }
    }

    private func beginSession() {
        installAudioObservers()
        guard let recognizer, recognizer.isAvailable else {
            publish {
                self.available = false
                self.lastHeard = "Speech unavailable"
            }
            return
        }
        // setCategory/setActive + audioEngine.start are blocking XPC calls — run them OFF-MAIN so the
        // UI never freezes (fixes the ~659ms watchdog hang). Observed state is written back on main.
        audioQueue.async { [weak self] in
            guard let self else { return }
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playAndRecord, mode: .default,
                                        options: [.duckOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            } catch {
                self.publish { self.available = false; self.lastHeard = "Audio error" }
                return
            }
            #if compiler(>=6.4)   // Xcode 27+ only: the iOS 26 SDK marks activate/deactivate(options:) unavailable, so Xcode 26 must not see them.
            if #available(iOS 27, *) {
                session.activate(options: []) { [weak self] ok, _ in
                    guard let self, ok else {
                        self?.publish { self?.available = false; self?.lastHeard = "Audio error" }
                        return
                    }
                    self.audioQueue.async {
                        guard self.startEngine() else { return }
                        self.startRecognition()
                    }
                }
                return
            }
            #endif
            do { try session.setActive(true, options: .notifyOthersOnDeactivation) } catch {
                self.publish { self.available = false; self.lastHeard = "Audio error" }
                return
            }
            guard self.startEngine() else { return }
            self.startRecognition()
        }
    }

    /// Start the mic engine ONCE and keep it running for the whole session. The tap feeds whatever
    /// request is current, so we can swap recognition sessions (after a command, or when one
    /// finalizes) WITHOUT stopping the engine. Stopping+restarting the engine on every command was
    /// what made the mic go dead after the first "next".
    @discardableResult
    private func startEngine() -> Bool {
        let node = audioEngine.inputNode
        node.removeTap(onBus: 0)
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            publish { self.available = false; self.lastHeard = "Invalid audio format" }
            return false
        }
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self, !self.suppressed else { return }   // don't feed TTS audio to the recognizer
            self.request?.append(buffer)
        }
        audioEngine.prepare()
        do { try audioEngine.start() }
        catch {
            publish { self.available = false; self.lastHeard = "Engine start error" }
            return false
        }
        print("[VoiceCommand] Engine started, listening for 'next' / 'back'...")
        return true
    }

    /// (Re)start ONLY the speech request+task; the audio engine keeps running underneath.
    private func startRecognition() {
        guard let recognizer, recognizer.isAvailable else { publish { self.available = false }; return }
        task?.cancel(); task = nil
        request?.endAudio(); request = nil

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        // Use the system's best recognition (server when available) for the tiny command words — it's
        // far more reliable than forcing on-device, which was often producing no partials on device.
        // (Only "next"/"back" audio; the recipe IMPORT transcription stays on-device.)
        req.requiresOnDeviceRecognition = false
        req.taskHint = .search
        req.contextualStrings = ["next", "forward", "back", "backward", "previous", "front",
                                 "next step", "go back", "start", "start timer", "start the timer",
                                 "start clock", "timer", "clock", "stop", "stop timer", "stop the timer"]
        request = req
        lastProcessedSegments = 0            // fresh transcription → scan from the start
        publish { self.isListening = true }

        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self else { return }
            if let result {
                // Surface the live transcript so the user can SEE it's hearing them.
                let text = result.bestTranscription.formattedString
                self.publish { if !self.suppressed { self.lastHeard = text } }
                self.handle(result.bestTranscription)
                if result.isFinal { self.restart() }
            }
            if error != nil { self.restart() }
        }
    }

    private func restart() {
        guard isListening, !suppressed else { return }
        // Engine stays up — just spin a fresh recognition request (off-main) after a tiny debounce.
        audioQueue.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, self.isListening, !self.suppressed else { return }
            self.startRecognition()
        }
    }

    private func teardownAudio() {
        audioEngine.inputNode.removeTap(onBus: 0)
        if audioEngine.isRunning { audioEngine.stop() }
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        lastProcessedSegments = 0
    }

    // MARK: Keyword & Command Matching

    /// Spot a command in the NEW segments of the live transcription, inside ONE continuous recognition
    /// task. We don't recreate the task per command — on-device recognition chokes when you cancel +
    /// restart it rapidly (that's what made it die after the first "next"). Instead we remember how
    /// many segments we've already scanned and only look at the new ones, so each spoken word fires at
    /// most once. The task is recreated only when it naturally finalizes (see `restart`).
    private func handle(_ transcription: SFTranscription) {
        guard !suppressed else { return }
        let segments = transcription.segments
        guard segments.count > lastProcessedSegments else { return }
        // Inside the cooldown, look at nothing and mark nothing: the next partial checks again.
        guard CACurrentMediaTime() - lastFireTime >= cooldown else { return }

        for i in lastProcessedSegments..<segments.count {
            let word = segments[i].substring.lowercased()
                .trimmingCharacters(in: .punctuationCharacters)
            guard !word.isEmpty else { continue }
            #if DEBUG
            print("[VoiceCommand] heard '\(word)' at \(i)")
            #endif

            if isCommand(word, in: nextWords) {
                lastProcessedSegments = i + 1
                fireCommand(.next)
                return
            } else if isCommand(word, in: backWords) {
                lastProcessedSegments = i + 1
                fireCommand(.previous)
                return
            } else if stopWords.contains(word) {
                // Checked before the timer words so "stop timer" stops instead of starting.
                lastProcessedSegments = i + 1
                fireCommand(.stopTimer)
                return
            } else if isCommand(word, in: timerWords) {
                lastProcessedSegments = i + 1
                fireCommand(.startTimer)
                return
            }
        }
        // No command yet: leave these segments unmarked so a rewrite of the same word is seen.
    }

    /// Exact match, or within one edit (for words ≥4 chars) to tolerate a single mis-hear.
    private func isCommand(_ word: String, in set: Set<String>) -> Bool {
        if set.contains(word) { return true }
        guard word.count >= 4 else { return false }
        return set.contains { $0.count >= 4 && RecipeSearch.levenshtein(word, $0) <= 1 }
    }

    private func fireCommand(_ cmd: Command) {
        lastFireTime = CACurrentMediaTime()
        publish {
            switch cmd {
            case .next:       self.lastHeard = "Next"
            case .previous:   self.lastHeard = "Back"
            case .startTimer: self.lastHeard = "Timer"
            case .stopTimer:  self.lastHeard = "Stop"
            }
            Haptics.tap()
            self.onCommand?(cmd)
        }
        // Keep the mascot floating and listening throughout the cook session!
        // Just clear the confirmation status after 1.8s so it says "Say Next or Back" again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self, self.wakeActive else { return }
            self.publish {
                if ["Next", "Back", "Timer", "Stop"].contains(self.lastHeard) {
                    self.lastHeard = ""
                }
            }
        }
    }

    private func publish(_ block: @escaping () -> Void) {
        DispatchQueue.main.async(execute: block)
    }
}
