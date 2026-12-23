// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import 'dart:convert';

enum RecorderPhase { idle, checking, recording, processing, result, error }

enum ModelKind { transcription, cleanup }

enum ModelRuntime { whisperKit, appleSpeech, sherpaOnnx, remote, bundled }

enum ModelPlatform { ios, android }

enum ModelInstallState { bundled, installed, notInstalled, unavailable }

class LocalWhisperException implements Exception {
  const LocalWhisperException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// One language choice in Settings. [code] is the ISO 639-1 code servers and
/// Whisper-family models expect; [englishName] is the form the Qwen3 prompt
/// uses. The automatic choice has neither.
class TranscriptionLanguage {
  const TranscriptionLanguage({
    required this.id,
    required this.label,
    this.code,
    this.englishName,
  });

  final String id;
  final String label;
  final String? code;
  final String? englishName;

  bool get isAuto => code == null;

  static const autoId = 'auto';

  static const all = [
    TranscriptionLanguage(id: autoId, label: 'Detect automatically'),
    TranscriptionLanguage(
      id: 'en-US',
      label: 'English (US)',
      code: 'en',
      englishName: 'English',
    ),
    TranscriptionLanguage(
      id: 'en-GB',
      label: 'English (UK)',
      code: 'en',
      englishName: 'English',
    ),
    TranscriptionLanguage(
      id: 'de-DE',
      label: 'German',
      code: 'de',
      englishName: 'German',
    ),
    TranscriptionLanguage(
      id: 'fa-IR',
      label: 'Persian',
      code: 'fa',
      englishName: 'Persian',
    ),
    TranscriptionLanguage(
      id: 'fr-FR',
      label: 'French',
      code: 'fr',
      englishName: 'French',
    ),
    TranscriptionLanguage(
      id: 'es-ES',
      label: 'Spanish',
      code: 'es',
      englishName: 'Spanish',
    ),
  ];

  static TranscriptionLanguage byId(String id) =>
      all.firstWhere((item) => item.id == id, orElse: () => all[1]);

  static bool isKnown(String id) => all.any((item) => item.id == id);

  /// The language as a sentence reads it: "in German", or a plain phrase
  /// for Detect automatically instead of "in Detect automatically".
  String get sentencePhrase =>
      isAuto ? 'with automatic language detection' : 'in $label';

  /// The language of a saved or detected locale the way a person reads it:
  /// its name ("German", or "English" for a bare "en" an engine reported),
  /// "Detected automatically" for the automatic choice, else the locale as is.
  static String displayName(String localeId) {
    if (localeId == autoId || localeId.isEmpty) return 'Detected automatically';
    for (final item in all) {
      if (item.id == localeId) return item.label;
    }
    final code = localeId.split(RegExp('[-_]')).first.toLowerCase();
    for (final item in all) {
      if (item.code == code) return item.englishName ?? item.label;
    }
    return localeId;
  }
}

class NativeSpeechStatus {
  const NativeSpeechStatus({
    required this.permissionsGranted,
    required this.onDeviceAvailable,
    required this.recognitionAvailable,
    required this.localeId,
    required this.message,
  });

  const NativeSpeechStatus.unknown()
    : permissionsGranted = false,
      onDeviceAvailable = false,
      recognitionAvailable = false,
      localeId = 'en-US',
      message = 'Checking the microphone.';

  final bool permissionsGranted;
  final bool onDeviceAvailable;
  final bool recognitionAvailable;
  final String localeId;
  final String message;

  factory NativeSpeechStatus.fromJson(Map<Object?, Object?> json) {
    return NativeSpeechStatus(
      permissionsGranted: json['permissionsGranted'] == true,
      onDeviceAvailable: json['onDeviceAvailable'] == true,
      recognitionAvailable: json['recognitionAvailable'] == true,
      localeId: json['localeId'] as String? ?? 'en-US',
      message: json['message'] as String? ?? 'Unknown status',
    );
  }
}

/// A finished recording on disk, kept until it has been transcribed so a
/// failed or canceled run can be retried without recording again.
class RecordedAudio {
  const RecordedAudio({
    required this.path,
    required this.duration,
    required this.localeId,
  });

  final String path;
  final double duration;
  final String localeId;

  factory RecordedAudio.fromJson(
    Map<Object?, Object?> json, {
    required String fallbackLocale,
  }) {
    return RecordedAudio(
      path: json['audioPath'] as String? ?? '',
      duration: (json['duration'] as num?)?.toDouble() ?? 0,
      localeId: json['localeId'] as String? ?? fallbackLocale,
    );
  }
}

class NativeSpeechResult {
  const NativeSpeechResult({
    required this.transcript,
    required this.rawTranscript,
    required this.duration,
    required this.localeId,
    required this.onDevice,
    this.engine,
    this.modelId,
    this.host,
    this.elapsedMs,
    this.rtf,
  });

  final String transcript;
  final String rawTranscript;
  final double duration;
  final String localeId;
  final bool onDevice;
  final String? engine;
  final String? modelId;
  final String? host;
  final int? elapsedMs;
  final double? rtf;

  factory NativeSpeechResult.fromJson(Map<Object?, Object?> json) {
    final transcript = json['transcript'] as String? ?? '';
    return NativeSpeechResult(
      transcript: transcript,
      rawTranscript: json['rawTranscript'] as String? ?? transcript,
      duration: (json['duration'] as num?)?.toDouble() ?? 0,
      localeId: json['localeId'] as String? ?? 'en-US',
      onDevice: json['onDevice'] != false,
      engine: json['engine'] as String?,
      modelId: json['modelId'] as String?,
      host: json['host'] as String?,
      elapsedMs: (json['elapsedMs'] as num?)?.toInt(),
      rtf: (json['rtf'] as num?)?.toDouble(),
    );
  }

  NativeSpeechResult copyWith({
    String? transcript,
    String? rawTranscript,
    double? duration,
    String? localeId,
    bool? onDevice,
    String? engine,
    String? modelId,
    String? host,
    int? elapsedMs,
    double? rtf,
  }) {
    return NativeSpeechResult(
      transcript: transcript ?? this.transcript,
      rawTranscript: rawTranscript ?? this.rawTranscript,
      duration: duration ?? this.duration,
      localeId: localeId ?? this.localeId,
      onDevice: onDevice ?? this.onDevice,
      engine: engine ?? this.engine,
      modelId: modelId ?? this.modelId,
      host: host ?? this.host,
      elapsedMs: elapsedMs ?? this.elapsedMs,
      rtf: rtf ?? this.rtf,
    );
  }
}

class NativeAppleSpeechModelStatus {
  const NativeAppleSpeechModelStatus({
    required this.availability,
    required this.installed,
    required this.localeId,
    required this.message,
  });

  final String availability;
  final bool installed;
  final String localeId;
  final String message;

  bool get available => availability != 'unavailable';

  factory NativeAppleSpeechModelStatus.fromJson(Map<Object?, Object?> json) {
    return NativeAppleSpeechModelStatus(
      availability: json['availability'] as String? ?? 'unavailable',
      installed: json['installed'] == true,
      localeId: json['locale'] as String? ?? 'en-US',
      message:
          json['message'] as String? ??
          'Apple speech recognition is not available.',
    );
  }
}

class DictationMode {
  const DictationMode({
    required this.id,
    required this.name,
    required this.instruction,
    this.builtIn = false,
  });

  final String id;
  final String name;
  final String instruction;
  final bool builtIn;

  static const defaults = [
    DictationMode(
      id: 'clean',
      name: 'Clean Dictation',
      instruction:
          'Clean punctuation, remove filler, preserve the speaker voice.',
      builtIn: true,
    ),
    DictationMode(
      id: 'message',
      name: 'Message',
      instruction:
          'Make it concise, warm, and ready to send as a chat message.',
      builtIn: true,
    ),
    DictationMode(
      id: 'notes',
      name: 'Notes',
      instruction: 'Turn it into compact notes with readable sentence breaks.',
      builtIn: true,
    ),
    DictationMode(
      id: 'prompt',
      name: 'Prompt',
      instruction: 'Keep intent precise and format it as an instruction.',
      builtIn: true,
    ),
  ];

  factory DictationMode.fromJson(Map<String, Object?> json) {
    return DictationMode(
      id: json['id'] as String,
      name: json['name'] as String,
      instruction: json['instruction'] as String,
      builtIn: json['builtIn'] == true,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'instruction': instruction,
    'builtIn': builtIn,
  };
}

class AppSettings {
  const AppSettings({
    this.localeId = 'en-US',
    this.selectedModeId = 'clean',
    this.selectedModelId = 'whisperkit_large_v3_turbo',
    this.autoCopy = false,
    this.smartPunctuation = true,
    this.removeFillers = true,
    this.minRecordingSeconds = 0.5,
    this.maxRecordingSeconds = 300,
    this.keyboardHaptics = true,
    this.keyboardQuickInsert = true,
    this.remotePresetId = 'custom',
    this.remoteAddress = '',
    this.remoteModel = '',
    this.remoteConfirmedAccounts = const [],
  });

  final String localeId;
  final String selectedModeId;
  final String selectedModelId;
  final bool autoCopy;
  final bool smartPunctuation;
  final bool removeFillers;
  final double minRecordingSeconds;
  final int maxRecordingSeconds;
  final bool keyboardHaptics;
  final bool keyboardQuickInsert;
  final String remotePresetId;
  final String remoteAddress;
  final String remoteModel;

  /// Server accounts (host[:port]) the person has agreed to send audio to.
  final List<String> remoteConfirmedAccounts;

  // Recording-limit bounds mirroring the Settings sliders. Persisted values
  // are clamped so a corrupted or hand-edited value can never break the
  // slider's min <= value <= max invariant or defeat the duration guards.
  static const double minRecordingSecondsFloor = 0.3;
  static const double minRecordingSecondsCeil = 5;
  static const int maxRecordingSecondsFloor = 10;
  static const int maxRecordingSecondsCeil = 1200;

  static String _strField(
    Map<String, Object?> json,
    String key,
    String fallback,
  ) {
    final value = json[key];
    return value is String ? value : fallback;
  }

  static bool _boolField(Map<String, Object?> json, String key, bool fallback) {
    final value = json[key];
    return value is bool ? value : fallback;
  }

  static double _doubleField(
    Map<String, Object?> json,
    String key,
    double fallback,
  ) {
    final value = json[key];
    return value is num ? value.toDouble() : fallback;
  }

  static int _intField(Map<String, Object?> json, String key, int fallback) {
    final value = json[key];
    return value is num ? value.toInt() : fallback;
  }

  factory AppSettings.fromJson(Map<String, Object?> json) {
    final minSeconds = _doubleField(
      json,
      'minRecordingSeconds',
      0.5,
    ).clamp(minRecordingSecondsFloor, minRecordingSecondsCeil);
    final maxSeconds = _intField(
      json,
      'maxRecordingSeconds',
      300,
    ).clamp(maxRecordingSecondsFloor, maxRecordingSecondsCeil);
    final locale = _strField(json, 'localeId', 'en-US');
    final confirmed = json['remoteConfirmedAccounts'];
    return AppSettings(
      // An unknown value would leave the language menu without a matching
      // item, which the dropdown cannot render.
      localeId: TranscriptionLanguage.isKnown(locale) ? locale : 'en-US',
      selectedModeId: _strField(json, 'selectedModeId', 'clean'),
      selectedModelId: _strField(
        json,
        'selectedModelId',
        'whisperkit_large_v3_turbo',
      ),
      autoCopy: _boolField(json, 'autoCopy', false),
      smartPunctuation: _boolField(json, 'smartPunctuation', true),
      removeFillers: _boolField(json, 'removeFillers', true),
      minRecordingSeconds: minSeconds,
      maxRecordingSeconds: maxSeconds,
      keyboardHaptics: _boolField(json, 'keyboardHaptics', true),
      keyboardQuickInsert: _boolField(json, 'keyboardQuickInsert', true),
      remotePresetId: _strField(json, 'remotePresetId', 'custom'),
      remoteAddress: _strField(json, 'remoteAddress', ''),
      remoteModel: _strField(json, 'remoteModel', ''),
      remoteConfirmedAccounts: confirmed is List
          ? confirmed.whereType<String>().toList(growable: false)
          : const [],
    );
  }

  AppSettings copyWith({
    String? localeId,
    String? selectedModeId,
    String? selectedModelId,
    bool? autoCopy,
    bool? smartPunctuation,
    bool? removeFillers,
    double? minRecordingSeconds,
    int? maxRecordingSeconds,
    bool? keyboardHaptics,
    bool? keyboardQuickInsert,
    String? remotePresetId,
    String? remoteAddress,
    String? remoteModel,
    List<String>? remoteConfirmedAccounts,
  }) {
    return AppSettings(
      localeId: localeId ?? this.localeId,
      selectedModeId: selectedModeId ?? this.selectedModeId,
      selectedModelId: selectedModelId ?? this.selectedModelId,
      autoCopy: autoCopy ?? this.autoCopy,
      smartPunctuation: smartPunctuation ?? this.smartPunctuation,
      removeFillers: removeFillers ?? this.removeFillers,
      minRecordingSeconds: minRecordingSeconds ?? this.minRecordingSeconds,
      maxRecordingSeconds: maxRecordingSeconds ?? this.maxRecordingSeconds,
      keyboardHaptics: keyboardHaptics ?? this.keyboardHaptics,
      keyboardQuickInsert: keyboardQuickInsert ?? this.keyboardQuickInsert,
      remotePresetId: remotePresetId ?? this.remotePresetId,
      remoteAddress: remoteAddress ?? this.remoteAddress,
      remoteModel: remoteModel ?? this.remoteModel,
      remoteConfirmedAccounts:
          remoteConfirmedAccounts ?? this.remoteConfirmedAccounts,
    );
  }

  Map<String, Object?> toJson() => {
    'localeId': localeId,
    'selectedModeId': selectedModeId,
    'selectedModelId': selectedModelId,
    'autoCopy': autoCopy,
    'smartPunctuation': smartPunctuation,
    'removeFillers': removeFillers,
    'minRecordingSeconds': minRecordingSeconds,
    'maxRecordingSeconds': maxRecordingSeconds,
    'keyboardHaptics': keyboardHaptics,
    'keyboardQuickInsert': keyboardQuickInsert,
    'remotePresetId': remotePresetId,
    'remoteAddress': remoteAddress,
    'remoteModel': remoteModel,
    'remoteConfirmedAccounts': remoteConfirmedAccounts,
  };
}

/// Where one part of a model pack comes from: a folder (or the root) of a
/// Hugging Face repository at a fixed commit, optionally limited to the
/// files the runtime actually loads.
class ModelSource {
  const ModelSource({
    required this.repoId,
    required this.revision,
    this.folder,
    this.files,
    this.destination = '',
  });

  final String repoId;

  /// A full commit SHA, so the files cannot change under the app.
  final String revision;

  /// Folder inside the repository; its prefix is dropped on disk.
  final String? folder;

  /// Paths relative to [folder] to download. Null means every file.
  final List<String>? files;

  /// Subfolder inside the installed pack.
  final String destination;

  String get key => '$repoId@$revision/${folder ?? ''}>$destination';
}

class LocalModel {
  const LocalModel({
    required this.id,
    required this.name,
    required this.kind,
    required this.description,
    required this.sizeLabel,
    required this.state,
    required this.runtime,
    required this.minimumIosMajor,
    this.platforms = const {ModelPlatform.ios, ModelPlatform.android},
    this.sources = const [],
    this.requiredFiles = const [],
    this.downloadBytes = 0,
    this.languageCodes,
    this.supportsAutoLanguage = true,
    this.installNote = '',
    this.localPath,
    this.installedBytes = 0,
    this.installedFiles = 0,
    this.progress = 0,
    this.partialBytes = 0,
    this.needsRepair = false,
  });

  final String id;
  final String name;
  final ModelKind kind;
  final String description;
  final String sizeLabel;
  final ModelInstallState state;
  final ModelRuntime runtime;
  final int minimumIosMajor;
  final Set<ModelPlatform> platforms;
  final List<ModelSource> sources;

  /// Files the runtime cannot start without, relative to the pack folder.
  final List<String> requiredFiles;

  /// Exact size of everything the pack downloads, for the confirmation.
  final int downloadBytes;

  /// ISO 639-1 codes the model transcribes. Null means it is not limited
  /// by this app (the server or the system decides).
  final Set<String>? languageCodes;
  final bool supportsAutoLanguage;
  final String installNote;
  final String? localPath;
  final int installedBytes;
  final int installedFiles;
  final double progress;

  /// Bytes already in the staging folder from an unfinished download.
  final int partialBytes;

  /// The installed pack failed its file check and was moved back to an
  /// unfinished download, so Resume repairs it. Found on load, not saved.
  final bool needsRepair;

  String? get repoId => sources.isEmpty ? null : sources.first.repoId;

  String get revision => sources.isEmpty ? '' : sources.first.revision;

  String? get snapshotPath => sources.isEmpty ? null : sources.first.folder;

  bool get canDownload =>
      (sources.isNotEmpty || runtime == ModelRuntime.appleSpeech) &&
      state == ModelInstallState.notInstalled;

  bool get canRemove =>
      state == ModelInstallState.installed &&
      runtime != ModelRuntime.remote &&
      runtime != ModelRuntime.bundled;

  bool get isRuntimeBundled => runtime == ModelRuntime.bundled;

  bool get hasPartialDownload =>
      partialBytes > 0 && state == ModelInstallState.notInstalled;

  bool supportsIosMajor(int major) => major >= minimumIosMajor;

  /// Whether this model can transcribe the chosen language. Null means the
  /// app cannot know (a remote server or a system-managed language).
  bool? supportsLanguage(TranscriptionLanguage language) {
    if (language.isAuto) return supportsAutoLanguage;
    final codes = languageCodes;
    if (codes == null) return null;
    return codes.contains(language.code);
  }

  LocalModel copyWith({
    ModelInstallState? state,
    String? localPath,
    int? installedBytes,
    int? installedFiles,
    double? progress,
    int? partialBytes,
    bool? needsRepair,
    String? installNote,
  }) {
    return LocalModel(
      id: id,
      name: name,
      kind: kind,
      description: description,
      sizeLabel: sizeLabel,
      state: state ?? this.state,
      runtime: runtime,
      minimumIosMajor: minimumIosMajor,
      platforms: platforms,
      sources: sources,
      requiredFiles: requiredFiles,
      downloadBytes: downloadBytes,
      languageCodes: languageCodes,
      supportsAutoLanguage: supportsAutoLanguage,
      installNote: installNote ?? this.installNote,
      localPath: localPath ?? this.localPath,
      installedBytes: installedBytes ?? this.installedBytes,
      installedFiles: installedFiles ?? this.installedFiles,
      progress: progress ?? this.progress,
      partialBytes: partialBytes ?? this.partialBytes,
      needsRepair: needsRepair ?? this.needsRepair,
    );
  }

  /// Saved state only. Everything else comes from the catalog, so an app
  /// update can change sources without old prefs overriding them.
  factory LocalModel.fromJson(Map<String, Object?> json) {
    return LocalModel(
      id: json['id'] as String,
      name: json['name'] as String? ?? '',
      kind: ModelKind.values.firstWhere(
        (kind) => kind.name == json['kind'],
        orElse: () => ModelKind.transcription,
      ),
      description: json['description'] as String? ?? '',
      sizeLabel: json['sizeLabel'] as String? ?? '',
      state: ModelInstallState.values.firstWhere(
        (state) => state.name == json['state'],
        orElse: () => ModelInstallState.notInstalled,
      ),
      runtime: ModelRuntime.values.firstWhere(
        (runtime) => runtime.name == json['runtime'],
        orElse: () => ModelRuntime.bundled,
      ),
      minimumIosMajor: (json['minimumIosMajor'] as num?)?.toInt() ?? 14,
      localPath: json['localPath'] as String?,
      installedBytes: (json['installedBytes'] as num?)?.toInt() ?? 0,
      installedFiles: (json['installedFiles'] as num?)?.toInt() ?? 0,
      progress: (json['progress'] as num?)?.toDouble() ?? 0,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'state': state.name,
    'runtime': runtime.name,
    'minimumIosMajor': minimumIosMajor,
    'localPath': localPath,
    'installedBytes': installedBytes,
    'installedFiles': installedFiles,
    'progress': progress,
  };
}

class TranscriptEntry {
  const TranscriptEntry({
    required this.id,
    required this.createdAt,
    required this.rawText,
    required this.finalText,
    required this.modeName,
    required this.localeId,
    required this.duration,
    this.engine,
    this.host,
    this.onDevice = true,
  });

  final String id;
  final DateTime createdAt;
  final String rawText;
  final String finalText;
  final String modeName;
  final String localeId;
  final double duration;

  /// Name of the engine that produced the text.
  final String? engine;

  /// Server host for remote transcriptions, null when it ran on the phone.
  final String? host;
  final bool onDevice;

  String get sourceLabel {
    final engineName = engine;
    if (!onDevice && host != null) {
      return engineName == null ? 'Sent to $host' : '$engineName at $host';
    }
    return engineName == null ? 'On this device' : '$engineName on this device';
  }

  static TranscriptEntry create({
    required String rawText,
    required String finalText,
    required String modeName,
    required String localeId,
    required double duration,
    String? engine,
    String? host,
    bool onDevice = true,
  }) {
    return TranscriptEntry(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      // Saved in UTC so the time still reads right after a time zone change.
      createdAt: DateTime.now().toUtc(),
      rawText: rawText,
      finalText: finalText,
      modeName: modeName,
      localeId: localeId,
      duration: duration,
      engine: engine,
      host: host,
      onDevice: onDevice,
    );
  }

  factory TranscriptEntry.fromJson(Map<String, Object?> json) {
    return TranscriptEntry(
      id: json['id'] as String,
      createdAt: DateTime.parse(json['createdAt'] as String),
      rawText: json['rawText'] as String,
      finalText: json['finalText'] as String,
      modeName: json['modeName'] as String,
      localeId: json['localeId'] as String,
      duration: (json['duration'] as num).toDouble(),
      engine: json['engine'] as String?,
      host: json['host'] as String?,
      onDevice: json['onDevice'] != false,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'createdAt': createdAt.toIso8601String(),
    'rawText': rawText,
    'finalText': finalText,
    'modeName': modeName,
    'localeId': localeId,
    'duration': duration,
    if (engine != null) 'engine': engine,
    if (host != null) 'host': host,
    'onDevice': onDevice,
  };
}

extension JsonListEncoding on List<Object?> {
  String encodeJson() => jsonEncode(this);
}
