// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import AVFoundation
import CoreML
import Flutter
import UIKit
import WhisperKit

/// Writes microphone buffers from the audio thread. The lock keeps a write
/// from racing the close at stop, so the file is always finished cleanly.
private final class RecordingWriter: @unchecked Sendable {
  private let lock = NSLock()
  private var file: AVAudioFile?

  init(file: AVAudioFile) {
    self.file = file
  }

  func write(_ buffer: AVAudioPCMBuffer) {
    lock.lock()
    defer { lock.unlock() }
    try? file?.write(from: buffer)
  }

  func close() {
    lock.lock()
    let closing = file
    file = nil
    lock.unlock()
    if #available(iOS 18.0, *) {
      closing?.close()
    }
  }
}

private final class ConversionFlag: @unchecked Sendable {
  var value = false
}

/// Delivers a start's answer to Flutter exactly once, on the main thread:
/// either the start itself or its timeout, whichever comes first.
private final class StartReply: @unchecked Sendable {
  private let lock = NSLock()
  private var delivered = false
  private let result: FlutterResult

  init(result: @escaping FlutterResult) {
    self.result = result
  }

  var isDelivered: Bool {
    lock.lock()
    defer { lock.unlock() }
    return delivered
  }

  /// Returns false when an answer was already given.
  @discardableResult
  func deliver(_ value: Any?, onDelivered: (() -> Void)? = nil) -> Bool {
    lock.lock()
    let first = !delivered
    delivered = true
    lock.unlock()
    guard first else { return false }
    let result = self.result
    DispatchQueue.main.async {
      onDelivered?()
      result(value)
    }
    return true
  }
}

final class LocalSpeechBridge: NSObject, FlutterStreamHandler {
  static let shared = LocalSpeechBridge()

  private var eventSink: FlutterEventSink?
  private var methodChannel: FlutterMethodChannel?
  private var didRegister = false
  private var selectedLocale = "en-US"

  /// Audio session setup, the engine and the recording file live on this
  /// serial queue. Activating the session can block inside CoreAudio, so it
  /// never runs on the main thread, and start, stop, cancel and
  /// interruptions run in the order they arrive.
  private let audioQueue = DispatchQueue(label: "info.gabrimatic.localwhisper.audio", qos: .userInitiated)
  private let audioEngine = AVAudioEngine()
  private var writer: RecordingWriter?
  private var outputURL: URL?
  private var startDate: Date?
  private var isRecording = false
  private var captureStopped = false
  private var recordingLocale = "en-US"
  private var recordingObservers: [NSObjectProtocol] = []

  /// Main-thread view of whether a recording runs, for model unloading.
  private var recordingActive = false

  private var whisperKit: WhisperKit?
  private var loadedModelKey: String?
  private var loadTask: Task<WhisperKit, Error>?
  private var loadTaskKey: String?
  private var transcriptionTask: Task<String, Error>?
  private var transcriptionBackgroundTask: UIBackgroundTaskIdentifier = .invalid

  func register(with messenger: FlutterBinaryMessenger) {
    guard !didRegister else { return }
    didRegister = true
    let method = FlutterMethodChannel(name: "local_whisper/speech", binaryMessenger: messenger)
    methodChannel = method
    method.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        return result(FlutterError(code: "released", message: "Speech bridge released", details: nil))
      }
      Task { @MainActor in
        self.handle(call: call, result: result)
      }
    }

    let levels = FlutterEventChannel(name: "local_whisper/levels", binaryMessenger: messenger)
    levels.setStreamHandler(self)

    // Recordings left behind by a crash or a forced quit hold someone's
    // voice; nothing can resume them, so they are removed at launch.
    Self.removeLeftoverRecordings()
    NotificationCenter.default.addObserver(
      forName: UIApplication.didReceiveMemoryWarningNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        self?.releaseIdleModel()
      }
    }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  @MainActor
  private func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "status":
      result(statusPayload(locale: args?["locale"] as? String ?? selectedLocale))
    case "requestPermissions":
      requestPermissions(result: result)
    case "appleSpeechModelStatus":
      appleSpeechModelStatus(locale: args?["locale"] as? String ?? selectedLocale, result: result)
    case "installAppleSpeechModel":
      installAppleSpeechModel(locale: args?["locale"] as? String ?? selectedLocale, result: result)
    case "releaseAppleSpeechModel":
      releaseAppleSpeechModel(locale: args?["locale"] as? String ?? selectedLocale, result: result)
    case "start":
      start(locale: args?["locale"] as? String ?? selectedLocale, result: result)
    case "stop":
      stop(result: result)
    case "cancel":
      cancel()
      result(nil)
    case "transcribeFile":
      transcribeFile(
        audioPath: args?["audioPath"] as? String ?? "",
        model: args?["model"] as? String ?? "",
        modelPath: args?["modelPath"] as? String ?? "",
        language: args?["language"] as? String ?? "auto",
        locale: args?["locale"] as? String ?? selectedLocale,
        result: result
      )
    case "cancelTranscription":
      transcriptionTask?.cancel()
      result(nil)
    case "prepareModel":
      prepareModel(
        model: args?["model"] as? String ?? "",
        modelPath: args?["modelPath"] as? String ?? "",
        result: result
      )
    case "releaseModel":
      releaseModel(model: args?["model"] as? String ?? "", modelPath: args?["modelPath"] as? String ?? "")
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func statusPayload(locale: String) -> [String: Any] {
    let micGranted = microphoneGranted()
    return [
      "permissionsGranted": micGranted,
      "onDeviceAvailable": true,
      "recognitionAvailable": true,
      "localeId": locale,
      "message": micGranted
        ? "The microphone is allowed."
        : microphoneDenied()
        ? "Microphone access is turned off. Turn it on in \(settingsPath), then try again."
        : "Microphone access is not allowed yet. Local Whisper asks for it when you start recording.",
    ]
  }

  /// Where the app's own switches live in the Settings app.
  private var settingsPath: String {
    if #available(iOS 18.0, *) {
      return "Settings > Apps > Local Whisper"
    }
    return "Settings > Local Whisper"
  }

  private func microphoneGranted() -> Bool {
    if #available(iOS 17.0, *) {
      return AVAudioApplication.shared.recordPermission == .granted
    }
    return AVAudioSession.sharedInstance().recordPermission == .granted
  }

  /// Denied means iOS will not ask again; only the Settings app can change it.
  private func microphoneDenied() -> Bool {
    if #available(iOS 17.0, *) {
      return AVAudioApplication.shared.recordPermission == .denied
    }
    return AVAudioSession.sharedInstance().recordPermission == .denied
  }

  private func requestPermissions(result: @escaping FlutterResult) {
    let completion: (Bool) -> Void = { granted in
      DispatchQueue.main.async { result(granted) }
    }
    if #available(iOS 17.0, *) {
      AVAudioApplication.requestRecordPermission(completionHandler: completion)
    } else {
      AVAudioSession.sharedInstance().requestRecordPermission(completion)
    }
  }

  // MARK: Recording

  /// How long a start may take before the app is told it failed. Starting
  /// the audio session can block inside CoreAudio (for example while the
  /// system is busy with a call); the app stays usable and gets a message.
  private static let startTimeout: TimeInterval = 10

  /// Called on the main thread with the result of a start: nil when the
  /// recording runs, or the FlutterError to report.
  @MainActor
  private func start(locale: String, result: @escaping FlutterResult) {
    guard microphoneGranted() else {
      result(FlutterError(code: "permissionDenied", message: "Microphone access is not allowed. Turn it on in \(settingsPath).", details: nil))
      return
    }
    selectedLocale = locale
    let reply = StartReply(result: result)
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.startTimeout) {
      reply.deliver(FlutterError(
        code: "audioStartTimedOut",
        message: "The microphone did not start in time. Try again in a moment.",
        details: nil
      ))
    }
    audioQueue.async { [self] in
      // The app already heard about a timeout; nothing should start now.
      guard !reply.isDelivered else { return }
      guard !isRecording else {
        reply.deliver(FlutterError(code: "busy", message: "A recording is already running.", details: nil))
        return
      }
      cancelCapture()
      recordingLocale = locale
      startDate = Date()
      do {
        try startCapture()
      } catch {
        cancelCapture()
        reply.deliver(FlutterError(code: "audioStartFailed", message: error.localizedDescription, details: nil))
        return
      }
      // A start that finishes after the app was told it timed out must not
      // leave the microphone running with nobody to stop it.
      if !reply.deliver(nil, onDelivered: { [weak self] in self?.recordingActive = true }) {
        cancelCapture()
      }
    }
  }

  /// Runs on audioQueue.
  private func startCapture() throws {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
    try session.setActive(true, options: .notifyOthersOnDeactivation)

    let input = audioEngine.inputNode
    let format = input.outputFormat(forBus: 0)
    // With no usable input route the engine reports a 0 Hz format, and
    // installTap then raises an Objective-C exception that Swift cannot
    // catch. Fail with a message instead.
    guard format.sampleRate > 0, format.channelCount > 0 else {
      throw NSError(
        domain: "LocalWhisper",
        code: 6,
        userInfo: [NSLocalizedDescriptionKey: "The microphone is not available right now. Try again in a moment."]
      )
    }
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("local-whisper-\(UUID().uuidString).wav")
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let recordingWriter = RecordingWriter(file: file)

    input.removeTap(onBus: 0)
    input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
      recordingWriter.write(buffer)
      self?.emitLevel(buffer: buffer)
    }

    writer = recordingWriter
    outputURL = url
    audioEngine.prepare()
    try audioEngine.start()
    isRecording = true
    captureStopped = false
    observeInterruptions()
  }

  /// Runs on audioQueue. The handlers hop to audioQueue, so an interruption
  /// is handled in order with start, stop and cancel.
  private func observeInterruptions() {
    removeRecordingObservers()
    let center = NotificationCenter.default
    let session = AVAudioSession.sharedInstance()
    recordingObservers.append(center.addObserver(
      forName: AVAudioSession.interruptionNotification,
      object: session,
      queue: nil
    ) { [weak self] note in
      guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            AVAudioSession.InterruptionType(rawValue: raw) == .began
      else { return }
      self?.audioQueue.async {
        self?.captureLost(
          "Recording stopped because a call or another app took the microphone. The text so far is ready."
        )
      }
    })
    recordingObservers.append(center.addObserver(
      forName: AVAudioSession.routeChangeNotification,
      object: session,
      queue: nil
    ) { [weak self] note in
      guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
            AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable
      else { return }
      self?.audioQueue.async {
        self?.captureLost(
          "Recording stopped because the microphone was disconnected. The text so far is ready."
        )
      }
    })
    recordingObservers.append(center.addObserver(
      forName: .AVAudioEngineConfigurationChange,
      object: audioEngine,
      queue: nil
    ) { [weak self] _ in
      self?.audioQueue.async {
        self?.captureLost(
          "Recording stopped because the audio input changed. The text so far is ready."
        )
      }
    })
  }

  /// Runs on audioQueue.
  private func removeRecordingObservers() {
    for observer in recordingObservers {
      NotificationCenter.default.removeObserver(observer)
    }
    recordingObservers.removeAll()
  }

  /// The system took the input away. Capture stops here and the app is
  /// told, so it can finish the recording and transcribe what was heard.
  /// Runs on audioQueue.
  private func captureLost(_ message: String) {
    guard isRecording, !captureStopped else { return }
    captureStopped = true
    audioEngine.inputNode.removeTap(onBus: 0)
    if audioEngine.isRunning {
      audioEngine.stop()
    }
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(0.0)
      self?.methodChannel?.invokeMethod("recordingInterrupted", arguments: ["message": message])
    }
  }

  @MainActor
  private func stop(result: @escaping FlutterResult) {
    let background = UIApplication.shared.beginBackgroundTask(withName: "LocalWhisperFinishRecording")
    audioQueue.async { [self] in
      guard isRecording, let recordingWriter = writer, let sourceURL = outputURL else {
        DispatchQueue.main.async {
          result(FlutterError(code: "notRecording", message: "No recording is running.", details: nil))
          UIApplication.shared.endBackgroundTask(background)
        }
        return
      }

      audioEngine.inputNode.removeTap(onBus: 0)
      if audioEngine.isRunning {
        audioEngine.stop()
      }
      recordingWriter.close()
      writer = nil
      outputURL = nil
      isRecording = false
      captureStopped = false
      removeRecordingObservers()
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      let locale = recordingLocale
      let wallClock = Date().timeIntervalSince(startDate ?? Date())
      DispatchQueue.main.async { [weak self] in
        self?.recordingActive = false
        self?.eventSink?(0.0)
      }

      Task {
        let payload: [String: Any]
        do {
          let (converted, duration) = try await Task.detached(priority: .userInitiated) {
            try LocalSpeechBridge.convertToSpeechWav(source: sourceURL)
          }.value
          try? FileManager.default.removeItem(at: sourceURL)
          payload = [
            "audioPath": converted.path,
            "duration": duration,
            "localeId": locale,
            "sampleRate": 16000,
          ]
        } catch {
          // The original file still holds the audio; the local engines can
          // read it, so it is returned rather than lost.
          payload = [
            "audioPath": sourceURL.path,
            "duration": wallClock,
            "localeId": locale,
          ]
        }
        await MainActor.run {
          result(payload)
          UIApplication.shared.endBackgroundTask(background)
        }
      }
    }
  }

  /// Queued behind any start that is still running, so a cancel never
  /// overtakes it. The app does not wait for it.
  @MainActor
  private func cancel() {
    recordingActive = false
    audioQueue.async { [self] in
      cancelCapture()
    }
  }

  /// Runs on audioQueue.
  private func cancelCapture() {
    // removeTap is a no-op without a tap, and a failed start installs the
    // tap before the engine runs, so it is removed unconditionally.
    audioEngine.inputNode.removeTap(onBus: 0)
    if audioEngine.isRunning {
      audioEngine.stop()
    }
    writer?.close()
    writer = nil
    if let outputURL {
      try? FileManager.default.removeItem(at: outputURL)
    }
    outputURL = nil
    isRecording = false
    captureStopped = false
    startDate = nil
    removeRecordingObservers()
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(0.0)
    }
  }

  /// Converts the hardware-format recording to 16 kHz mono 16-bit PCM, the
  /// format every engine and server accepts, at a sixth of the size.
  private static func convertToSpeechWav(source: URL) throws -> (URL, Double) {
    let input = try AVAudioFile(forReading: source)
    let inputFormat = input.processingFormat
    guard let outputFormat = AVAudioFormat(
      commonFormat: .pcmFormatInt16,
      sampleRate: 16000,
      channels: 1,
      interleaved: true
    ),
      let converter = AVAudioConverter(from: inputFormat, to: outputFormat),
      let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: 8192)
    else {
      throw NSError(domain: "LocalWhisper", code: 7, userInfo: [NSLocalizedDescriptionKey: "Audio conversion is not available."])
    }
    let destination = source.deletingLastPathComponent()
      .appendingPathComponent("local-whisper-\(UUID().uuidString)-16k.wav")
    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: 16000,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsFloatKey: false,
      AVLinearPCMIsBigEndianKey: false,
    ]
    var framesWritten: AVAudioFramePosition = 0
    do {
      let output = try AVAudioFile(
        forWriting: destination,
        settings: settings,
        commonFormat: .pcmFormatInt16,
        interleaved: true
      )
      let outputCapacity = AVAudioFrameCount(8192.0 * 16000.0 / max(inputFormat.sampleRate, 1)) + 1024
      let inputFinished = ConversionFlag()
      while true {
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outputCapacity) else {
          break
        }
        var conversionError: NSError?
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, inputStatus in
          if inputFinished.value {
            inputStatus.pointee = .endOfStream
            return nil
          }
          do {
            try input.read(into: inputBuffer, frameCount: 8192)
          } catch {
            inputFinished.value = true
            inputStatus.pointee = .endOfStream
            return nil
          }
          if inputBuffer.frameLength == 0 {
            inputFinished.value = true
            inputStatus.pointee = .endOfStream
            return nil
          }
          inputStatus.pointee = .haveData
          return inputBuffer
        }
        if status == .error {
          throw conversionError ?? NSError(domain: "LocalWhisper", code: 8, userInfo: nil)
        }
        if outputBuffer.frameLength > 0 {
          try output.write(from: outputBuffer)
          framesWritten += AVAudioFramePosition(outputBuffer.frameLength)
        }
        if status == .endOfStream || (inputFinished.value && outputBuffer.frameLength == 0) {
          break
        }
      }
      if #available(iOS 18.0, *) {
        output.close()
      }
    }
    return (destination, Double(framesWritten) / 16000.0)
  }

  private static func removeLeftoverRecordings() {
    let directory = FileManager.default.temporaryDirectory
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
    for name in names where name.hasPrefix("local-whisper-") && name.hasSuffix(".wav") {
      try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }
  }

  // MARK: Transcription

  @MainActor
  private func transcribeFile(
    audioPath: String,
    model: String,
    modelPath: String,
    language: String,
    locale: String,
    result: @escaping FlutterResult
  ) {
    let audioURL = URL(fileURLWithPath: audioPath)
    guard FileManager.default.fileExists(atPath: audioPath) else {
      result(FlutterError(code: "audioMissing", message: "The recording file is missing. Record again.", details: nil))
      return
    }
    transcriptionTask?.cancel()
    beginTranscriptionBackgroundTask()
    let task = Task { @MainActor () -> String in
      try await self.transcribe(
        audioURL: audioURL,
        model: model,
        modelPath: modelPath,
        language: language,
        locale: locale
      )
    }
    transcriptionTask = task
    Task { @MainActor in
      do {
        let text = try await task.value
        if self.transcriptionTask == task { self.transcriptionTask = nil }
        self.endTranscriptionBackgroundTask()
        result([
          "transcript": text,
          "rawTranscript": text,
          "localeId": locale,
          "onDevice": true,
          "engine": model == "apple_speech" ? "Apple SpeechTranscriber" : "WhisperKit",
          "modelId": model,
        ])
      } catch {
        if self.transcriptionTask == task { self.transcriptionTask = nil }
        self.endTranscriptionBackgroundTask()
        if task.isCancelled || error is CancellationError {
          result(FlutterError(code: "canceled", message: "Transcription canceled.", details: nil))
        } else {
          result(FlutterError(code: "transcriptionFailed", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  @MainActor
  private func beginTranscriptionBackgroundTask() {
    endTranscriptionBackgroundTask()
    // Long recordings can outlast the few seconds iOS gives a backgrounded
    // app, so ask for more time while the text is produced.
    transcriptionBackgroundTask = UIApplication.shared.beginBackgroundTask(
      withName: "LocalWhisperTranscription"
    ) { [weak self] in
      Task { @MainActor in
        self?.endTranscriptionBackgroundTask()
      }
    }
  }

  @MainActor
  private func endTranscriptionBackgroundTask() {
    guard transcriptionBackgroundTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(transcriptionBackgroundTask)
    transcriptionBackgroundTask = .invalid
  }

  @MainActor
  private func transcribe(
    audioURL: URL,
    model: String,
    modelPath: String,
    language: String,
    locale: String
  ) async throws -> String {
    if model == "apple_speech" {
      guard #available(iOS 26.0, *) else {
        throw NSError(
          domain: "LocalWhisper",
          code: 26,
          userInfo: [NSLocalizedDescriptionKey: "Apple SpeechTranscriber needs iOS 26 or later."]
        )
      }
      return try await AppleSpeechService.transcribe(audioURL: audioURL, localeIdentifier: locale)
    }
    let kit = try await loadWhisperKit(model: model, modelPath: modelPath)
    try Task.checkCancellation()
    // The model defaults to English with language detection off, so the
    // chosen language is always passed, or detection is turned on.
    let code = language == "auto" || language.isEmpty ? nil : language
    let options = DecodingOptions(
      language: code,
      detectLanguage: code == nil,
      skipSpecialTokens: true
    )
    let results = try await kit.transcribe(audioPath: audioURL.path, decodeOptions: options)
    try Task.checkCancellation()
    return results
      .map { $0.text }
      .joined(separator: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  @MainActor
  private func prepareModel(model: String, modelPath: String, result: @escaping FlutterResult) {
    Task { @MainActor in
      do {
        _ = try await self.loadWhisperKit(model: model, modelPath: modelPath)
        result(nil)
      } catch {
        result(FlutterError(code: "prepareFailed", message: error.localizedDescription, details: nil))
      }
    }
  }

  /// Loads the model once and shares the load between a preload and a
  /// transcription that start close together.
  @MainActor
  private func loadWhisperKit(model: String, modelPath: String) async throws -> WhisperKit {
    let variant = try whisperKitModelName(for: model)
    guard !modelPath.isEmpty, FileManager.default.fileExists(atPath: modelPath) else {
      throw NSError(
        domain: "LocalWhisper",
        code: 5,
        userInfo: [NSLocalizedDescriptionKey: "The model pack is missing. Download it again in Models."]
      )
    }
    let key = "\(variant)|\(modelPath)"
    if let whisperKit, loadedModelKey == key {
      return whisperKit
    }
    if let loadTask, loadTaskKey == key {
      return try await loadTask.value
    }
    let task = Task<WhisperKit, Error> {
      // Compiling Core ML models can take seconds and must not block the UI.
      let prepared = try await Task.detached(priority: .userInitiated) {
        try LocalSpeechBridge.prepareCoreMLModelsIfNeeded(modelPath: modelPath, model: variant)
      }.value
      let tokenizerFolder = URL(fileURLWithPath: modelPath, isDirectory: true)
        .appendingPathComponent("tokenizer", isDirectory: true)
      let config = WhisperKitConfig(
        model: variant,
        modelFolder: prepared,
        tokenizerFolder: tokenizerFolder,
        verbose: false,
        download: false
      )
      return try await WhisperKit(config)
    }
    loadTask = task
    loadTaskKey = key
    do {
      let kit = try await task.value
      if loadTaskKey == key {
        whisperKit = kit
        loadedModelKey = key
        loadTask = nil
        loadTaskKey = nil
      }
      return kit
    } catch {
      if loadTaskKey == key {
        loadTask = nil
        loadTaskKey = nil
      }
      throw error
    }
  }

  @MainActor
  private func releaseModel(model: String, modelPath: String) {
    if let loadedModelKey, loadedModelKey.hasSuffix("|\(modelPath)") || modelPath.isEmpty {
      whisperKit = nil
      self.loadedModelKey = nil
    }
    loadTask?.cancel()
    loadTask = nil
    loadTaskKey = nil
    if let variant = try? whisperKitModelName(for: model),
       let target = try? Self.compiledModelFolder(model: variant) {
      try? FileManager.default.removeItem(at: target)
    }
  }

  @MainActor
  private func releaseIdleModel() {
    guard transcriptionTask == nil, loadTask == nil, !recordingActive else { return }
    whisperKit = nil
    loadedModelKey = nil
  }

  // MARK: Apple speech

  private func appleSpeechModelStatus(locale: String, result: @escaping FlutterResult) {
    guard #available(iOS 26.0, *) else {
      result(appleSpeechPayload(
        availability: "unavailable",
        installed: false,
        locale: locale,
        message: "Apple SpeechTranscriber needs iOS 26 or later."
      ))
      return
    }
    Task {
      let status = await AppleSpeechService.status(localeIdentifier: locale)
      await MainActor.run { result(appleSpeechPayload(status)) }
    }
  }

  private func installAppleSpeechModel(locale: String, result: @escaping FlutterResult) {
    guard #available(iOS 26.0, *) else {
      result(FlutterError(code: "iosVersionUnsupported", message: "Apple SpeechTranscriber needs iOS 26 or later.", details: nil))
      return
    }
    Task {
      do {
        let status = try await AppleSpeechService.install(localeIdentifier: locale)
        await MainActor.run { result(appleSpeechPayload(status)) }
      } catch {
        await MainActor.run {
          result(FlutterError(code: "appleSpeechInstallFailed", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func releaseAppleSpeechModel(locale: String, result: @escaping FlutterResult) {
    guard #available(iOS 26.0, *) else {
      result(FlutterError(code: "iosVersionUnsupported", message: "Apple SpeechTranscriber needs iOS 26 or later.", details: nil))
      return
    }
    Task {
      do {
        let status = try await AppleSpeechService.release(localeIdentifier: locale)
        await MainActor.run { result(appleSpeechPayload(status)) }
      } catch {
        await MainActor.run {
          result(FlutterError(code: "appleSpeechReleaseFailed", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  @available(iOS 26.0, *)
  private func appleSpeechPayload(_ status: AppleSpeechStatus) -> [String: Any] {
    appleSpeechPayload(
      availability: status.availability.rawValue,
      installed: status.installed,
      locale: status.localeIdentifier,
      message: status.message
    )
  }

  private func appleSpeechPayload(
    availability: String,
    installed: Bool,
    locale: String,
    message: String
  ) -> [String: Any] {
    [
      "availability": availability,
      "installed": installed,
      "locale": locale,
      "message": message,
    ]
  }

  // MARK: Core ML

  private static func compiledModelFolder(model: String) throws -> URL {
    let support = try FileManager.default.url(
      for: .applicationSupportDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true
    )
    return support
      .appendingPathComponent("LocalWhisperCompiled", isDirectory: true)
      .appendingPathComponent(model, isDirectory: true)
  }

  private static func prepareCoreMLModelsIfNeeded(modelPath: String, model: String) throws -> String {
    let fileManager = FileManager.default
    let source = URL(fileURLWithPath: modelPath, isDirectory: true)
    let target = try compiledModelFolder(model: model)

    let modelNames = ["MelSpectrogram", "AudioEncoder", "TextDecoder"]
    let needsPreparation = modelNames.contains { name in
      fileManager.fileExists(
        atPath: source
          .appendingPathComponent("\(name).mlmodelc", isDirectory: true)
          .appendingPathComponent("model.mlmodel")
          .path
      )
    }
    if !needsPreparation {
      return modelPath
    }
    if modelNames.allSatisfy({ name in
      fileManager.fileExists(
        atPath: target.appendingPathComponent("\(name).mlmodelc", isDirectory: true).path
      )
    }) {
      return target.path
    }

    if fileManager.fileExists(atPath: target.path) {
      try fileManager.removeItem(at: target)
    }
    try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
    // A compiled copy can be rebuilt from the pack, so it stays out of
    // backups like the pack itself.
    var folder = target.deletingLastPathComponent()
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)

    for fileName in ["config.json", "generation_config.json"] {
      let from = source.appendingPathComponent(fileName)
      if fileManager.fileExists(atPath: from.path) {
        try fileManager.copyItem(at: from, to: target.appendingPathComponent(fileName))
      }
    }

    for name in modelNames {
      let sourceModel = source.appendingPathComponent("\(name).mlmodelc", isDirectory: true)
      let modelDefinition = sourceModel.appendingPathComponent("model.mlmodel")
      let destination = target.appendingPathComponent("\(name).mlmodelc", isDirectory: true)

      if fileManager.fileExists(atPath: modelDefinition.path) {
        let compiled = try MLModel.compileModel(at: modelDefinition)
        try fileManager.copyItem(at: compiled, to: destination)
      } else if fileManager.fileExists(atPath: sourceModel.path) {
        try fileManager.copyItem(at: sourceModel, to: destination)
      }
    }

    return target.path
  }

  private func whisperKitModelName(for model: String) throws -> String {
    switch model {
    case "whisperkit_large_v3_turbo":
      return "large-v3-v20240930_626MB"
    default:
      throw NSError(
        domain: "LocalWhisper",
        code: 3,
        userInfo: [NSLocalizedDescriptionKey: "\(model) does not run on iPhone."]
      )
    }
  }

  private func emitLevel(buffer: AVAudioPCMBuffer) {
    guard let channel = buffer.floatChannelData?[0] else { return }
    let count = Int(buffer.frameLength)
    guard count > 0 else { return }
    var sum: Float = 0
    for index in 0..<count {
      let sample = channel[index]
      sum += sample * sample
    }
    let rms = sqrt(sum / Float(count))
    let normalized = min(max(Double(rms) * 8.0, 0.0), 1.0)
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(normalized)
    }
  }
}
