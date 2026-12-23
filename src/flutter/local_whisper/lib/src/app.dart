// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'history_store.dart';
import 'model_store.dart';
import 'models.dart';
import 'native_speech_service.dart';
import 'remote_engine.dart';
import 'setup_service.dart';
import 'text_polisher.dart';

part 'app_onboarding.dart';
part 'app_pages.dart';
part 'app_remote.dart';

const _qaSeedEnabled = bool.fromEnvironment('LOCAL_WHISPER_QA_SEED');

bool get _androidQaRuntimeEnabled =>
    !kReleaseMode && Platform.isAndroid && _qaSeedEnabled;

String get _deviceLabel {
  if (Platform.isAndroid) return 'phone';
  // The app also runs on iPad, where "this iPhone" would be wrong. A
  // shortest side of 600 points or more is a tablet.
  final view = WidgetsBinding.instance.platformDispatcher.implicitView;
  if (view != null &&
      (view.physicalSize / view.devicePixelRatio).shortestSide >= 600) {
    return 'iPad';
  }
  return 'iPhone';
}

ModelPlatform get _currentPlatform =>
    Platform.isAndroid ? ModelPlatform.android : ModelPlatform.ios;

int _currentIosMajor() {
  if (!Platform.isIOS) return 99;
  final match = RegExp(
    r'(?:Version |OS )(\d+)',
  ).firstMatch(Platform.operatingSystemVersion);
  return int.tryParse(match?.group(1) ?? '') ?? 16;
}

/// Applies a change against whatever the current settings are, rather than
/// a snapshot captured when the callback was built, so two controls changed
/// in quick succession each apply their own change.
typedef AppSettingsMutator =
    Future<void> Function(AppSettings Function(AppSettings current) mutate);

/// Serializes async operations so overlapping calls apply in order.
class _AsyncQueue {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }
}

bool _canRecordWithModelOnCurrentPlatform(LocalModel model, int iosMajor) {
  if (model.kind != ModelKind.transcription) return false;
  if (model.state != ModelInstallState.installed) return false;
  if (!model.platforms.contains(_currentPlatform)) return false;
  if (!Platform.isAndroid && !model.supportsIosMajor(iosMajor)) return false;
  return switch (model.runtime) {
    ModelRuntime.whisperKit ||
    ModelRuntime.sherpaOnnx => model.localPath?.isNotEmpty ?? false,
    ModelRuntime.appleSpeech || ModelRuntime.remote => true,
    ModelRuntime.bundled => false,
  };
}

class AppPalette {
  static const background = Color(0xFF091013);
  static const nav = Color(0xFF10181E);
  static const surface = Color(0xFF121821);
  static const surfaceRaised = Color(0xFF17202A);
  static const accent = Color(0xFF75E3BE);
  static const accentSoft = Color(0xFF9DEBD2);
  static const sky = Color(0xFF8DDCFF);
  static const textSoft = Color(0xFFC8D0DA);
  static const warning = Color(0xFFFFC857);
  static const danger = Color(0xFFFF6B6B);
}

class LocalWhisperApp extends StatelessWidget {
  const LocalWhisperApp({
    super.key,
    this.initialModels,
    this.initialModes,
    this.storageDirectory,
  });

  final List<LocalModel>? initialModels;
  final List<DictationMode>? initialModes;

  /// Replaces the app's private storage folder; used by tests.
  final Directory? storageDirectory;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Local Whisper',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      home: AppController(
        initialModels: initialModels,
        initialModes: initialModes,
        storageDirectory: storageDirectory,
      ),
    );
  }
}

class AppController extends StatefulWidget {
  const AppController({
    super.key,
    this.initialModels,
    this.initialModes,
    this.storageDirectory,
  });

  final List<LocalModel>? initialModels;
  final List<DictationMode>? initialModes;
  final Directory? storageDirectory;

  @override
  State<AppController> createState() => _AppControllerState();
}

/// The recording that is being transcribed, kept until the text is saved.
class _PendingRecording {
  const _PendingRecording({
    required this.audio,
    required this.model,
    required this.language,
  });

  final RecordedAudio audio;
  final LocalModel model;
  final TranscriptionLanguage language;
}

class _AppControllerState extends State<AppController>
    with WidgetsBindingObserver {
  final _speech = NativeSpeechService();
  final _setup = NativeSetupService();
  late final HistoryStore _historyStore = HistoryStore(
    directory: widget.storageDirectory,
    excludeFromBackup: _setup.excludeFromBackup,
  );
  late final ModelStore _modelStore = ModelStore(
    _historyStore,
    modelDirectory: widget.storageDirectory == null
        ? null
        : Directory('${widget.storageDirectory!.path}/models'),
    freeBytes: _setup.freeDiskBytes,
    excludeFromBackup: _setup.excludeFromBackup,
  );
  late final RemoteKeyStore _remoteKeys = RemoteKeyStore(_setup);
  late final RemoteEngine _remote = RemoteEngine(_remoteKeys);
  final _settingsQueue = _AsyncQueue();
  final _polisher = TextPolisher();
  final _searchController = TextEditingController();

  AppSettings _settings = const AppSettings();
  List<TranscriptEntry> _history = [];
  List<DictationMode> _modes = DictationMode.defaults;
  List<LocalModel> _storedModels = ModelStore.catalog;
  List<LocalModel> _models = ModelStore.catalog;
  NativeAppleSpeechModelStatus? _appleStatus;
  DictationMode _selectedMode = DictationMode.defaults.first;
  RecorderPhase _phase = RecorderPhase.idle;
  NativeSpeechStatus _nativeStatus = const NativeSpeechStatus.unknown();
  NativeSpeechResult? _lastResult;
  KeyboardSetupStatus _keyboardStatus = const KeyboardSetupStatus.unknown();
  String? _error;
  double _level = 0;
  int _tabIndex = 0;
  bool _bootstrapped = false;
  String? _bootstrapError;
  bool _showOnboarding = false;
  int _modelStorageBytes = 0;
  final Map<String, ModelDownloadCancelToken> _downloadCancelTokens = {};
  final Map<String, ValueNotifier<DownloadProgress?>> _downloadProgress = {};
  final Map<String, String> _modelErrors = {};
  final Set<String> _preparingModels = {};
  final Map<String, String> _prepareErrors = {};
  _PendingRecording? _pending;
  String? _recordingModelId;
  int _transcriptionRun = 0;
  Timer? _maxDurationTimer;
  Timer? _recordingTicker;
  StreamSubscription<double>? _levelSubscription;
  StreamSubscription<String>? _interruptionSubscription;
  DateTime? _recordingStartedAt;
  Duration _recordingElapsed = Duration.zero;

  bool get _isBusy =>
      _phase == RecorderPhase.checking ||
      _phase == RecorderPhase.recording ||
      _phase == RecorderPhase.processing;

  LocalModel get _selectedModel => _models.firstWhere(
    (model) => model.id == _settings.selectedModelId,
    orElse: () => _models.firstWhere(
      (model) => model.kind == ModelKind.transcription,
      orElse: () => ModelStore.catalog.first,
    ),
  );

  TranscriptionLanguage get _language =>
      TranscriptionLanguage.byId(_settings.localeId);

  RemoteEndpoint? get _remoteEndpoint =>
      tryResolveEndpoint(_settings.remoteAddress).$1;

  bool get _remoteConfigured =>
      _remoteEndpoint != null && _settings.remoteModel.trim().isNotEmpty;

  List<TranscriptEntry> get _filteredHistory {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return _history;
    return _history
        .where(
          (entry) =>
              entry.rawText.toLowerCase().contains(query) ||
              entry.finalText.toLowerCase().contains(query) ||
              entry.modeName.toLowerCase().contains(query),
        )
        .toList(growable: false);
  }

  bool _canRecordWithModel(LocalModel model) =>
      _canRecordWithModelOnCurrentPlatform(model, _currentIosMajor());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _levelSubscription = _speech.levelStream.listen((level) {
      if (mounted && _phase == RecorderPhase.recording) {
        setState(() => _level = level);
      }
    }, onError: (Object _) {});
    _interruptionSubscription = _speech.interruptions.listen((message) {
      if (_phase == RecorderPhase.recording) {
        _stopRecording(interruption: message);
      }
    });
    _bootstrap();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _maxDurationTimer?.cancel();
    _recordingTicker?.cancel();
    _levelSubscription?.cancel();
    _interruptionSubscription?.cancel();
    _searchController.dispose();
    for (final token in _downloadCancelTokens.values) {
      token.cancel();
    }
    for (final notifier in _downloadProgress.values) {
      notifier.dispose();
    }
    _speech.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // `inactive` also fires for Control Center and call banners while the
    // app is still on screen; only `paused` and `detached` mean it left.
    // Leaving stops the recording and transcribes what was captured
    // instead of throwing it away.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (_phase == RecorderPhase.recording) {
        _stopRecording(
          interruption:
              'Recording stopped when Local Whisper left the screen. The text so far is ready.',
        );
      }
    }
    // Microphone access and the keyboard are turned on in system Settings,
    // outside the app; coming back shows their current state.
    if (state == AppLifecycleState.resumed && _bootstrapped) {
      unawaited(_refreshSystemStatus());
    }
  }

  Future<void> _refreshSystemStatus() async {
    NativeSpeechStatus? status;
    try {
      status = await _speech.status(locale: _settings.localeId);
    } catch (_) {}
    final keyboardStatus = await _refreshKeyboardStatus();
    if (!mounted) return;
    setState(() {
      if (status != null) _nativeStatus = status;
      _keyboardStatus = keyboardStatus;
    });
  }

  Future<void> _bootstrap() async {
    if (mounted && _bootstrapError != null) {
      setState(() => _bootstrapError = null);
    }
    try {
      if (!kReleaseMode &&
          (_qaSeedEnabled ||
              Platform.environment['LOCAL_WHISPER_QA_SEED'] == '1')) {
        await _seedInteractionData();
      }
      final modelsFuture = widget.initialModels == null
          ? _modelStore.loadModels()
          : Future<List<LocalModel>>.value(widget.initialModels);
      final modesFuture = widget.initialModes == null
          ? _historyStore.loadModes()
          : Future<List<DictationMode>>.value(widget.initialModes);
      final (settings, history, modes, models) = await (
        _historyStore.loadSettings(),
        _historyStore.loadHistory(),
        modesFuture,
        modelsFuture,
      ).wait;
      NativeAppleSpeechModelStatus? appleStatus;
      if (Platform.isIOS) {
        appleStatus = await _loadAppleStatus(settings.localeId);
      }
      final stored = _androidQaRuntimeEnabled
          ? _seedAndroidQaModel(models)
          : models;
      final normalizedSettings = _normalizeSettingsForCurrentPlatform(
        settings,
        stored,
      );
      final onboardingComplete = await _historyStore.loadOnboardingComplete();
      NativeSpeechStatus nativeStatus;
      try {
        nativeStatus = await _speech.status(locale: settings.localeId);
      } catch (error) {
        nativeStatus = NativeSpeechStatus(
          permissionsGranted: false,
          onDeviceAvailable: false,
          recognitionAvailable: false,
          localeId: settings.localeId,
          message: _friendlyError(error),
        );
      }
      final keyboardStatus = await _refreshKeyboardStatus();
      var storageBytes = 0;
      if (widget.initialModels == null) {
        try {
          storageBytes = await _modelStore.storageBytes();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _settings = normalizedSettings;
        _history = history;
        _modes = modes.isEmpty ? DictationMode.defaults : modes;
        _appleStatus = appleStatus;
        _storedModels = stored;
        _models = _composeModels(stored);
        _modelStorageBytes = storageBytes;
        _selectedMode = _modes.firstWhere(
          (mode) => mode.id == normalizedSettings.selectedModeId,
          orElse: () => _modes.first,
        );
        _nativeStatus = nativeStatus;
        _keyboardStatus = keyboardStatus;
        _bootstrapped = true;
        _showOnboarding = !onboardingComplete;
      });
      await _syncKeyboardSettings(normalizedSettings);
      unawaited(_prepareModel(_selectedModel, atLaunch: true));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _bootstrapError = _friendlyError(
          error is ParallelWaitError ? _firstParallelError(error) : error,
        );
      });
    }
  }

  Object _firstParallelError(ParallelWaitError error) {
    return const LocalWhisperException(
      'Local Whisper could not read its saved settings, history or model list.',
    );
  }

  Future<NativeAppleSpeechModelStatus> _loadAppleStatus(String localeId) async {
    if (localeId == TranscriptionLanguage.autoId) {
      return NativeAppleSpeechModelStatus(
        availability: 'supported',
        installed: false,
        localeId: localeId,
        message: 'Apple speech recognition needs a chosen language.',
      );
    }
    try {
      return await _speech.appleSpeechModelStatus(locale: localeId);
    } catch (_) {
      return NativeAppleSpeechModelStatus(
        availability: 'unavailable',
        installed: false,
        localeId: localeId,
        message:
            'Apple speech recognition is not available on this $_deviceLabel.',
      );
    }
  }

  /// One place that turns stored pack state into what the screens show, so
  /// every refresh keeps the platform filter, the Apple speech status and
  /// the remote server state.
  List<LocalModel> _composeModels(List<LocalModel> stored) {
    final apple = _appleStatus;
    return stored
        .where((model) => model.platforms.contains(_currentPlatform))
        .map((model) {
          switch (model.runtime) {
            case ModelRuntime.appleSpeech:
              if (apple == null) return model;
              return model.copyWith(
                state: apple.installed
                    ? ModelInstallState.installed
                    : apple.available
                    ? ModelInstallState.notInstalled
                    : ModelInstallState.unavailable,
                progress: apple.installed ? 1 : 0,
                // The system's own reason says what is missing (device,
                // language or iOS version) instead of a generic note.
                installNote: apple.available ? null : apple.message,
              );
            case ModelRuntime.remote:
              return model.copyWith(
                state: _remoteConfigured
                    ? ModelInstallState.installed
                    : ModelInstallState.notInstalled,
              );
            default:
              return model;
          }
        })
        .toList(growable: false);
  }

  void _recompose() {
    if (!mounted) return;
    setState(() => _models = _composeModels(_storedModels));
  }

  Future<void> _refreshModels() async {
    if (widget.initialModels != null && widget.storageDirectory == null) {
      _recompose();
      return;
    }
    try {
      final stored = await _modelStore.loadModels();
      final bytes = await _modelStore.storageBytes();
      if (!mounted) return;
      setState(() {
        _storedModels = _androidQaRuntimeEnabled
            ? _seedAndroidQaModel(stored)
            : stored;
        _models = _composeModels(_storedModels);
        _modelStorageBytes = bytes;
      });
    } catch (_) {
      _recompose();
    }
  }

  AppSettings _normalizeSettingsForCurrentPlatform(
    AppSettings settings,
    List<LocalModel> models,
  ) {
    final usable = models.where(
      (model) =>
          model.kind == ModelKind.transcription &&
          model.platforms.contains(_currentPlatform),
    );
    if (usable.any((model) => model.id == settings.selectedModelId)) {
      return settings;
    }
    final fallback = usable.firstWhere(
      (model) => model.state == ModelInstallState.installed,
      orElse: () => usable.first,
    );
    final normalized = settings.copyWith(selectedModelId: fallback.id);
    unawaited(_historyStore.saveSettings(normalized).catchError((_) {}));
    return normalized;
  }

  List<LocalModel> _seedAndroidQaModel(List<LocalModel> models) {
    return models
        .map((model) {
          if (model.id != 'parakeet_tdt_v3_sherpa') return model;
          return model.copyWith(
            state: ModelInstallState.installed,
            localPath: '/android_asset/local_whisper_qa_model',
            installedBytes: 1024,
            installedFiles: 1,
            progress: 1,
          );
        })
        .toList(growable: false);
  }

  Future<void> _seedInteractionData() async {
    await _historyStore.saveHistory([
      TranscriptEntry.create(
        rawText: 'um local whisper comma test retry period',
        finalText: 'Local whisper, test retry.',
        modeName: 'Clean Dictation',
        localeId: 'en-US',
        duration: 2.4,
      ),
    ]);
    await _historyStore.saveModes([
      ...DictationMode.defaults,
      const DictationMode(
        id: 'qa-custom',
        name: 'QA Custom',
        instruction: 'Format this as a QA test note.',
      ),
    ]);
  }

  String? _languageWarning(LocalModel model) {
    if (model.kind != ModelKind.transcription) return null;
    final language = _language;
    if (model.runtime == ModelRuntime.appleSpeech) {
      if (language.isAuto) {
        return 'Apple SpeechTranscriber needs a chosen language. Pick one in Settings.';
      }
      final apple = _appleStatus;
      if (apple != null && !apple.available) return apple.message;
      return null;
    }
    if (model.supportsLanguage(language) != false) return null;
    final alternative = _models
        .where(
          (candidate) =>
              candidate.id != model.id &&
              candidate.kind == ModelKind.transcription &&
              candidate.runtime != ModelRuntime.remote &&
              candidate.supportsLanguage(language) == true,
        )
        .map((candidate) => candidate.name)
        .firstOrNull;
    final next = alternative == null
        ? 'Choose another language in Settings.'
        : 'Use $alternative or choose another language.';
    return '${model.name} does not support ${language.label}. $next';
  }

  String _destinationLabel(LocalModel model) {
    if (model.runtime != ModelRuntime.remote) {
      return 'Audio stays on this $_deviceLabel.';
    }
    final endpoint = _remoteEndpoint;
    if (endpoint == null) return 'Set up the remote server first.';
    return switch (endpoint.location) {
      RemoteLocation.thisDevice =>
        'Audio goes to the server at ${endpoint.host} on this $_deviceLabel.',
      RemoteLocation.localNetwork =>
        'Audio is sent to ${endpoint.host} on your local network.',
      RemoteLocation.internet =>
        'Audio is sent to ${endpoint.host} over the internet.',
    };
  }

  Future<bool> _confirmRemoteUse(RemoteEndpoint endpoint) async {
    if (endpoint.location != RemoteLocation.internet) return true;
    if (_settings.remoteConfirmedAccounts.contains(endpoint.account)) {
      return true;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Send audio to ${endpoint.host}?'),
        content: Text(
          'Your recordings will be uploaded to ${endpoint.host} and transcribed there. That service\'s privacy terms apply to the audio. The text is saved on this $_deviceLabel. You can switch back to an on-device model at any time in Models.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Send audio'),
          ),
        ],
      ),
    );
    if (confirmed != true) return false;
    await _saveSettings(
      (current) => current.copyWith(
        remoteConfirmedAccounts: {
          ...current.remoteConfirmedAccounts,
          endpoint.account,
        }.toList(),
      ),
    );
    return true;
  }

  Future<void> _startRecording() async {
    if (_isBusy) return;
    final selectedModel = _selectedModel;
    if (selectedModel.runtime == ModelRuntime.remote) {
      final endpoint = _remoteEndpoint;
      if (endpoint == null || !_remoteConfigured) {
        _openRemoteSettings();
        return;
      }
      if (!await _confirmRemoteUse(endpoint)) return;
      if (!mounted || _isBusy) return;
    }
    _discardPendingAudio();
    setState(() {
      _phase = RecorderPhase.checking;
      _error = null;
      _lastResult = null;
      _level = 0;
      _recordingElapsed = Duration.zero;
    });

    try {
      if (selectedModel.kind != ModelKind.transcription) {
        throw const LocalWhisperException(
          'Choose a transcription model before recording.',
        );
      }
      if (!_canRecordWithModel(selectedModel)) {
        throw LocalWhisperException(
          selectedModel.runtime == ModelRuntime.remote
              ? 'Set up the remote server in Settings before recording.'
              : 'Download ${selectedModel.name} in Models before recording.',
        );
      }
      if (selectedModel.runtime == ModelRuntime.appleSpeech &&
          _language.isAuto) {
        throw const LocalWhisperException(
          'Apple SpeechTranscriber needs a chosen language. Pick one in Settings.',
        );
      }
      var status = await _speech.status(locale: _settings.localeId);
      if (!mounted) return;
      setState(() => _nativeStatus = status);
      if (!status.permissionsGranted) {
        final granted = await _speech.requestPermissions();
        if (!granted) {
          throw const LocalWhisperException(
            'Local Whisper needs the microphone. Allow it in Settings, then try again.',
          );
        }
        status = await _speech.status(locale: _settings.localeId);
        if (!mounted) return;
        setState(() => _nativeStatus = status);
      }

      await _speech.start(
        locale: _settings.localeId,
        model: selectedModel.id,
        modelPath: selectedModel.localPath,
      );
      _maxDurationTimer?.cancel();
      _maxDurationTimer = Timer(
        Duration(seconds: _settings.maxRecordingSeconds),
        () => _stopRecording(autoStopped: true),
      );
      if (!mounted) return;
      setState(() {
        _phase = RecorderPhase.recording;
        _recordingModelId = selectedModel.id;
        _recordingStartedAt = DateTime.now();
        _recordingElapsed = Duration.zero;
      });
      _startRecordingTicker();
    } on Object catch (error) {
      _showError(_friendlyError(error));
    }
  }

  void _startRecordingTicker() {
    _recordingTicker?.cancel();
    _recordingTicker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      final startedAt = _recordingStartedAt;
      if (!mounted || startedAt == null || _phase != RecorderPhase.recording) {
        return;
      }
      setState(() => _recordingElapsed = DateTime.now().difference(startedAt));
    });
  }

  Future<void> _stopRecording({
    bool autoStopped = false,
    String? interruption,
  }) async {
    if (_phase != RecorderPhase.recording) return;
    _maxDurationTimer?.cancel();
    _recordingTicker?.cancel();
    final model = _models.firstWhere(
      (item) => item.id == _recordingModelId,
      orElse: () => _selectedModel,
    );
    final language = _language;
    setState(() {
      _phase = RecorderPhase.processing;
      _level = 0;
    });

    RecordedAudio audio;
    try {
      audio = await _speech.stop(locale: _settings.localeId);
    } on Object catch (error) {
      _showError(_friendlyError(error));
      return;
    }
    if (!mounted) return;
    if (audio.duration < _settings.minRecordingSeconds) {
      unawaited(_deleteFile(audio.path));
      _showError(
        'Recording was too short. Speak for at least ${_settings.minRecordingSeconds.toStringAsFixed(1)} seconds.',
      );
      return;
    }
    _pending = _PendingRecording(
      audio: audio,
      model: model,
      language: language,
    );
    await _transcribePending(
      notice: autoStopped
          ? 'Max duration reached. The text is ready.'
          : interruption,
      switchToRecordTab: !autoStopped && interruption == null,
    );
  }

  Future<void> _transcribePending({
    String? notice,
    bool switchToRecordTab = false,
  }) async {
    final pending = _pending;
    if (pending == null) return;
    final run = ++_transcriptionRun;
    setState(() {
      _phase = RecorderPhase.processing;
      _error = null;
    });
    final isRemote = pending.model.runtime == ModelRuntime.remote;
    final background = isRemote
        ? await _setup.beginBackgroundWork('Sending the recording')
        : null;
    // Android keeps the app alive in the background until the text is saved.
    final transcriptionWork = await _setup.beginTranscriptionWork();
    try {
      NativeSpeechResult result;
      if (isRemote) {
        final (text, endpoint) = await _remote.transcribe(
          audioPath: pending.audio.path,
          address: _settings.remoteAddress,
          model: _settings.remoteModel,
          languageCode: pending.language.code,
        );
        result = NativeSpeechResult(
          transcript: text,
          rawTranscript: text,
          duration: pending.audio.duration,
          localeId: pending.language.id,
          onDevice: endpoint.location == RemoteLocation.thisDevice,
          engine: 'Remote server',
          modelId: _settings.remoteModel.trim(),
          host: endpoint.host,
        );
      } else {
        result = await _speech.transcribeLocal(
          audio: pending.audio,
          model: pending.model,
          language: pending.language,
        );
        // The model loaded and ran, so a launch preload is safe again.
        unawaited(_historyStore.savePendingPreload(null).catchError((_) {}));
        if (_prepareErrors.containsKey(pending.model.id) && mounted) {
          setState(() => _prepareErrors.remove(pending.model.id));
        }
      }
      if (!mounted || run != _transcriptionRun) return;

      final raw = result.transcript.trim();
      if (raw.isEmpty) {
        throw const LocalWhisperException('No speech was detected.');
      }
      final polished = _polisher.polish(
        raw,
        mode: _selectedMode,
        removeFillers: _settings.removeFillers,
        smartPunctuation: _settings.smartPunctuation,
      );
      final entry = TranscriptEntry.create(
        rawText: raw,
        finalText: polished,
        modeName: _selectedMode.name,
        localeId: result.localeId.isEmpty
            ? pending.language.id
            : result.localeId,
        duration: pending.audio.duration,
        engine: result.engine ?? pending.model.name,
        host: isRemote ? result.host : null,
        onDevice: !isRemote,
      );
      final history = [
        entry,
        ..._history,
      ].take(HistoryStore.maxEntries).toList(growable: false);
      await _historyStore.saveHistory(history);
      unawaited(_setup.setLatestTranscript(polished));
      // The transcript is already saved; a failed copy must not turn it
      // into a failed transcription that Try again would save twice.
      var copyFailed = false;
      if (_settings.autoCopy) {
        try {
          await _setup.copyText(polished);
        } catch (_) {
          copyFailed = true;
        }
      }
      unawaited(_deleteFile(pending.audio.path));
      if (!mounted || run != _transcriptionRun) return;
      setState(() {
        _pending = null;
        _phase = RecorderPhase.result;
        _history = history;
        _lastResult = result.copyWith(transcript: polished, rawTranscript: raw);
        // A stop from the Record button happens on the Record tab. An
        // automatic stop can land after the person moved to another tab;
        // the notice below tells them the text is ready.
        if (switchToRecordTab) _tabIndex = 0;
      });
      if (notice != null) {
        _toast(notice);
      } else if (copyFailed) {
        _toast('The text is saved but was not copied. Tap Copy to try again.');
      }
    } on Object catch (error) {
      if (!mounted || run != _transcriptionRun) return;
      final canceled =
          error is TranscriptionCanceled ||
          error is RemoteTranscriptionCanceled;
      // The error panel adds the Try again and Delete actions while the
      // recording is still kept.
      _showError(canceled ? 'Transcription canceled.' : _friendlyError(error));
    } finally {
      await _setup.endBackgroundWork(background);
      await _setup.endTranscriptionWork(transcriptionWork);
    }
  }

  void _cancelProcessing() {
    if (_phase != RecorderPhase.processing || _pending == null) return;
    final pending = _pending!;
    _transcriptionRun += 1;
    if (pending.model.runtime == ModelRuntime.remote) {
      _remote.cancel();
    } else {
      unawaited(_speech.cancelTranscription());
    }
    _showError('Transcription canceled.');
  }

  void _retryPending() {
    if (_pending == null || _isBusy) return;
    unawaited(_transcribePending(switchToRecordTab: true));
  }

  void _discardPendingAudio({bool updateUi = false}) {
    final pending = _pending;
    _pending = null;
    if (pending != null) unawaited(_deleteFile(pending.audio.path));
    if (updateUi && mounted) {
      setState(() {
        _phase = RecorderPhase.idle;
        _error = null;
      });
    }
  }

  Future<void> _deleteFile(String path) async {
    if (path.isEmpty) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<void> _cancelRecording({String? message}) async {
    _maxDurationTimer?.cancel();
    _recordingTicker?.cancel();
    try {
      await _speech.cancel();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _phase = RecorderPhase.idle;
      _level = 0;
      _recordingStartedAt = null;
      _recordingElapsed = Duration.zero;
    });
    if (message != null) _toast(message);
  }

  Future<void> _retryPolish(TranscriptEntry entry) async {
    // Use the mode the entry was recorded with. Entries store the mode's
    // name, so match on that and fall back to the current mode.
    final entryMode = _modes.firstWhere(
      (mode) => mode.name == entry.modeName,
      orElse: () => _selectedMode,
    );
    final polished = _polisher.polish(
      entry.rawText,
      mode: entryMode,
      removeFillers: _settings.removeFillers,
      smartPunctuation: _settings.smartPunctuation,
    );
    try {
      await _setup.copyText(polished);
    } catch (error) {
      _toast('Not copied: ${_friendlyError(error)}');
      return;
    }
    _toast('Re-polished and copied');
  }

  Future<void> _copyText(String text) async {
    try {
      await _setup.copyText(text);
    } catch (error) {
      _toast('Not copied: ${_friendlyError(error)}');
      return;
    }
    _toast('Copied');
  }

  Future<void> _exportHistory() async {
    if (_history.isEmpty) return;
    try {
      await _setup.copyText(HistoryStore.exportMarkdown(_history));
    } catch (error) {
      _toast(
        'History could not be exported: ${_friendlyError(error)} '
        'Delete long entries you no longer need, then try again.',
      );
      return;
    }
    _toast('History exported to clipboard');
  }

  Future<void> _confirmAndClearHistory() async {
    if (_history.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear history?'),
        content: Text(
          'Remove all transcripts from this $_deviceLabel. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          _ConfirmButton(
            label: 'Clear',
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _historyStore.clearHistory();
    } catch (error) {
      _toast('History could not be cleared: ${_friendlyError(error)}');
      return;
    }
    unawaited(_setup.setLatestTranscript(''));
    if (!mounted) return;
    setState(() => _history = const []);
    _toast('History cleared');
  }

  Future<void> _confirmAndDeleteHistoryEntry(TranscriptEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete transcript?'),
        content: Text(
          'Remove the ${entry.modeName} transcript from this $_deviceLabel.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          _ConfirmButton(
            label: 'Delete',
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _historyStore.deleteHistoryEntry(entry.id);
    } catch (error) {
      _toast('The transcript could not be deleted: ${_friendlyError(error)}');
      return;
    }
    if (!mounted) return;
    final wasLatest = _history.isNotEmpty && _history.first.id == entry.id;
    setState(() {
      _history = _history
          .where((candidate) => candidate.id != entry.id)
          .toList(growable: false);
    });
    if (wasLatest) {
      unawaited(
        _setup.setLatestTranscript(
          _history.isEmpty ? '' : _history.first.finalText,
        ),
      );
    }
    _toast('Transcript deleted');
  }

  Future<void> _saveSettings(AppSettings Function(AppSettings current) mutate) {
    // The read-mutate-persist sequence runs as one queued unit, so two
    // quick changes (or a slider firing many times per drag) each build on
    // the latest settings instead of overwriting each other.
    return _settingsQueue.run(() async {
      final previous = _settings;
      final settings = mutate(previous);
      if (mounted) {
        setState(() {
          _settings = settings;
          _models = _composeModels(_storedModels);
          _selectedMode = _modes.firstWhere(
            (mode) => mode.id == settings.selectedModeId,
            orElse: () => _modes.first,
          );
        });
      }
      try {
        await _historyStore.saveSettings(settings);
      } catch (error) {
        _toast('Settings could not be saved: ${_friendlyError(error)}');
      }
      await _syncKeyboardSettings(settings);
      if (settings.localeId != previous.localeId) {
        try {
          final status = await _speech.status(locale: settings.localeId);
          if (mounted) setState(() => _nativeStatus = status);
        } catch (_) {}
        if (Platform.isIOS) {
          final apple = await _loadAppleStatus(settings.localeId);
          if (mounted) {
            setState(() {
              _appleStatus = apple;
              _models = _composeModels(_storedModels);
            });
          }
        }
      }
      if (settings.selectedModelId != previous.selectedModelId) {
        unawaited(_prepareModel(_selectedModel));
      }
    });
  }

  Future<void> _syncKeyboardSettings(AppSettings settings) async {
    if (!Platform.isAndroid) return;
    try {
      await _setup.syncKeyboardSettings(
        haptics: settings.keyboardHaptics,
        quickInsert: settings.keyboardQuickInsert,
      );
    } catch (_) {
      // The keyboard keeps its defaults if the settings bridge fails.
    }
  }

  Future<void> _completeOnboarding() async {
    try {
      await _historyStore.saveOnboardingComplete(true);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _showOnboarding = false);
  }

  Future<void> _replayOnboarding() async {
    // Onboarding replaces the whole screen and has no Stop control, so a
    // running recording is stopped and transcribed first.
    if (_phase == RecorderPhase.recording) {
      await _stopRecording(
        interruption:
            'Recording stopped to run setup again. The text is ready.',
      );
    }
    final keyboardStatus = await _refreshKeyboardStatus();
    if (!mounted) return;
    setState(() {
      _keyboardStatus = keyboardStatus;
      _showOnboarding = true;
    });
  }

  Future<KeyboardSetupStatus> _refreshKeyboardStatus() async {
    try {
      return await _setup.keyboardStatus();
    } catch (_) {
      return const KeyboardSetupStatus.unknown();
    }
  }

  Future<void> _checkKeyboardStatus() async {
    final status = await _refreshKeyboardStatus();
    if (!mounted) return;
    setState(() => _keyboardStatus = status);
  }

  Future<void> _markKeyboardSeenFromPractice() async {
    try {
      await _setup.markKeyboardSeen();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _keyboardStatus = const KeyboardSetupStatus.verified());
  }

  Future<void> _openKeyboardSettings() async {
    try {
      final opened = await _setup.openKeyboardSettings();
      if (!opened) {
        _toast('Open Settings, then add Local Whisper Keyboard.');
      }
    } on Object catch (error) {
      _toast(_friendlyError(error));
    }
    await _checkKeyboardStatus();
  }

  Future<void> _openAppSettings() async {
    try {
      final opened = await _setup.openAppSettings();
      if (!opened) {
        _toast('Open system Settings for Local Whisper.');
      }
    } on Object catch (error) {
      _toast(_friendlyError(error));
    }
  }

  Future<void> _refreshStatus() async {
    try {
      final status = await _speech.status(locale: _settings.localeId);
      if (mounted) setState(() => _nativeStatus = status);
    } catch (error) {
      _toast(_friendlyError(error));
    }
  }

  Future<void> _requestMicrophoneFromOnboarding() async {
    try {
      final granted = await _speech.requestPermissions();
      final status = await _speech.status(locale: _settings.localeId);
      if (!mounted) return;
      setState(() => _nativeStatus = status);
      _toast(
        granted
            ? 'Microphone ready'
            : 'Microphone access was not allowed. Tap Open Settings to allow it.',
      );
    } on Object catch (error) {
      _toast(_friendlyError(error));
    }
  }

  Future<void> _saveModes(List<DictationMode> modes) async {
    try {
      await _historyStore.saveModes(modes);
    } catch (error) {
      _toast('Modes could not be saved: ${_friendlyError(error)}');
      return;
    }
    if (!mounted) return;
    // Re-resolve the selected mode from the new list so an edit to the
    // selected mode takes effect right away.
    final stillExists = modes.any((mode) => mode.id == _selectedMode.id);
    setState(() {
      _modes = modes;
      _selectedMode = stillExists
          ? modes.firstWhere((mode) => mode.id == _selectedMode.id)
          : modes.first;
    });
    if (!stillExists) {
      await _saveSettings(
        (current) => current.copyWith(selectedModeId: modes.first.id),
      );
    }
  }

  Future<bool> _confirmDownload(LocalModel model) async {
    final remaining = math.max(0, model.downloadBytes - model.partialBytes);
    if (remaining < 200 * 1000 * 1000) return true;
    final path = await _modelStore.modelDirectoryPath().catchError((_) => '');
    final free = path.isEmpty ? null : await _setup.freeDiskBytes(path);
    final network = await _setup.networkStatus();
    if (!mounted) return false;
    if (free != null && free < remaining + 64 * 1000 * 1000) {
      setState(() {
        _modelErrors[model.id] =
            'Not enough free space. ${model.name} needs ${formatBytes(remaining)} and only ${formatBytes(free)} is free. Free up space, then try again.';
      });
      return false;
    }
    final resuming = model.partialBytes > 0;
    final lines = <String>[
      resuming
          ? '${formatBytes(remaining)} left to download (${formatBytes(model.downloadBytes)} in total).'
          : 'This downloads ${formatBytes(model.downloadBytes)}.',
      if (free != null) '${formatBytes(free)} is free on this $_deviceLabel.',
      if (!network.connected) 'You are offline right now.',
      if (network.metered)
        'You are on mobile data. This can use ${formatBytes(remaining)} of your data plan.',
      if (network.constrained) 'Low Data Mode is on.',
    ];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          resuming ? 'Resume ${model.name}?' : 'Download ${model.name}?',
        ),
        content: Text(lines.join('\n\n')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(network.metered ? 'Use mobile data' : 'Download'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _downloadModel(LocalModel model) async {
    if (model.runtime == ModelRuntime.remote) {
      _openRemoteSettings();
      return;
    }
    if (!model.canDownload ||
        !model.supportsIosMajor(_currentIosMajor()) ||
        _downloadCancelTokens.containsKey(model.id)) {
      return;
    }
    if (model.runtime == ModelRuntime.appleSpeech) {
      await _installAppleSpeech(model);
      return;
    }
    if (!await _confirmDownload(model)) return;
    if (!mounted || _downloadCancelTokens.containsKey(model.id)) return;
    final cancelToken = ModelDownloadCancelToken();
    final progress = ValueNotifier<DownloadProgress?>(null);
    setState(() {
      _downloadCancelTokens[model.id] = cancelToken;
      _downloadProgress[model.id] = progress;
      _modelErrors.remove(model.id);
    });
    final background = await _setup.beginBackgroundWork('Model download');
    var stopped = false;
    try {
      await _modelStore.downloadModel(
        model,
        cancelToken: cancelToken,
        onProgress: (value) => progress.value = value,
      );
    } on ModelDownloadCanceledException {
      stopped = true;
    } on ModelDownloadException catch (error) {
      if (mounted) setState(() => _modelErrors[model.id] = error.message);
    } on Object catch (error) {
      if (mounted) {
        setState(
          () => _modelErrors[model.id] =
              'The download stopped: ${_friendlyError(error)}',
        );
      }
    } finally {
      await _setup.endBackgroundWork(background);
      if (mounted) {
        setState(() {
          _downloadCancelTokens.remove(model.id);
          _downloadProgress.remove(model.id);
        });
      }
      progress.dispose();
    }
    await _refreshModels();
    if (!mounted) return;
    final installed = _models.firstWhere(
      (item) => item.id == model.id,
      orElse: () => model,
    );
    if (installed.state == ModelInstallState.installed) {
      _toast('${model.name} is installed');
      // Switch only when the current choice cannot record, so a second
      // download never silently replaces the person's choice.
      // Preloading happens for the selected model only; loading another
      // pack would push the selected one out of memory.
      if (!_canRecordWithModel(_selectedModel)) {
        await _saveSettings(
          (current) => current.copyWith(selectedModelId: model.id),
        );
      }
    } else if (stopped) {
      _toast('Download stopped. The part already downloaded is kept.');
    }
  }

  Future<void> _installAppleSpeech(LocalModel model) async {
    setState(() {
      _downloadCancelTokens[model.id] = ModelDownloadCancelToken();
      _modelErrors.remove(model.id);
    });
    try {
      final status = await _speech.installAppleSpeechModel(
        locale: _settings.localeId,
      );
      if (!status.installed) throw LocalWhisperException(status.message);
      if (!mounted) return;
      setState(() {
        _appleStatus = status;
        _models = _composeModels(_storedModels);
      });
      _toast('${model.name} is installed');
      if (!_canRecordWithModel(_selectedModel)) {
        await _saveSettings(
          (current) => current.copyWith(selectedModelId: model.id),
        );
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _modelErrors[model.id] = _friendlyError(error));
      }
    } finally {
      if (mounted) setState(() => _downloadCancelTokens.remove(model.id));
    }
  }

  void _cancelModelDownload(LocalModel model) {
    _downloadCancelTokens[model.id]?.cancel();
  }

  Future<void> _discardPartialDownload(LocalModel model) async {
    try {
      await _modelStore.discardPartialDownload(model);
    } catch (error) {
      _toast(_friendlyError(error));
    }
    if (mounted) setState(() => _modelErrors.remove(model.id));
    await _refreshModels();
  }

  Future<void> _prepareModel(LocalModel model, {bool atLaunch = false}) async {
    if (!_canRecordWithModel(model)) return;
    final needsPreparation =
        (Platform.isAndroid && model.runtime == ModelRuntime.sherpaOnnx) ||
        (Platform.isIOS && model.runtime == ModelRuntime.whisperKit);
    if (!needsPreparation || _preparingModels.contains(model.id)) return;
    if (atLaunch &&
        await _historyStore.loadPendingPreload().catchError((_) => null) ==
            model.id) {
      // Loading this pack ended the app last time; do not repeat that on
      // every launch.
      if (mounted) {
        setState(
          () => _prepareErrors[model.id] =
              'Loading it closed the app last time. If recording fails, remove ${model.name} in Models and download it again.',
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _preparingModels.add(model.id);
      _prepareErrors.remove(model.id);
    });
    await _historyStore.savePendingPreload(model.id).catchError((_) {});
    try {
      await _speech.prepareModel(model);
      await _historyStore.savePendingPreload(null).catchError((_) {});
    } on Object catch (error) {
      await _historyStore.savePendingPreload(null).catchError((_) {});
      if (mounted) {
        setState(() => _prepareErrors[model.id] = _friendlyError(error));
      }
    } finally {
      if (mounted) setState(() => _preparingModels.remove(model.id));
    }
  }

  Future<void> _removeModel(LocalModel model) async {
    final busyWithModel =
        _isBusy &&
        (_recordingModelId == model.id || _pending?.model.id == model.id);
    if (busyWithModel) {
      _toast('${model.name} is in use. Wait until the recording is done.');
      return;
    }
    if (_preparingModels.contains(model.id)) {
      _toast('${model.name} is still loading. Try again in a moment.');
      return;
    }
    final isApple = model.runtime == ModelRuntime.appleSpeech;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${model.name}?'),
        content: Text(
          isApple
              ? 'Local Whisper stops using this language model. iOS may keep it for other apps.'
              : 'This deletes ${formatBytes(model.installedBytes)} from this $_deviceLabel. You can download it again later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          _ConfirmButton(
            label: 'Remove',
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _modelErrors.remove(model.id));
    try {
      if (isApple) {
        final status = await _speech.releaseAppleSpeechModel(
          locale: _settings.localeId,
        );
        if (!mounted) return;
        setState(() {
          _appleStatus = status;
          _models = _composeModels(_storedModels);
        });
      } else {
        await _speech.releaseModel(model);
        await _modelStore.removeModel(model);
        await _historyStore.savePendingPreload(null).catchError((_) {});
        _prepareErrors.remove(model.id);
        await _refreshModels();
      }
    } on Object catch (error) {
      if (mounted) {
        setState(
          () => _modelErrors[model.id] =
              '${model.name} could not be removed: ${_friendlyError(error)}',
        );
      }
      return;
    }
    if (!mounted) return;
    await _reassignSelectionAwayFrom(model.id);
    _toast('${model.name} removed');
  }

  /// If the removed model was selected, picks one that can record now.
  Future<void> _reassignSelectionAwayFrom(String modelId) async {
    if (_settings.selectedModelId != modelId) return;
    // Never fall back to the remote server: audio leaves the device only
    // when the person picks it.
    final fallback = _models.firstWhere(
      (item) =>
          item.id != modelId &&
          item.runtime != ModelRuntime.remote &&
          _canRecordWithModel(item),
      orElse: () => _models.firstWhere(
        (item) =>
            item.kind == ModelKind.transcription &&
            item.runtime != ModelRuntime.remote,
        orElse: () => _models.first,
      ),
    );
    await _saveSettings(
      (current) => current.copyWith(selectedModelId: fallback.id),
    );
  }

  void _selectModel(LocalModel model) {
    if (model.runtime == ModelRuntime.remote && !_remoteConfigured) {
      _openRemoteSettings();
      return;
    }
    unawaited(
      _saveSettings((current) => current.copyWith(selectedModelId: model.id)),
    );
  }

  void _openRemoteSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => RemoteServerPage(
          initialSettings: _settings,
          keys: _remoteKeys,
          engine: _remote,
          onChanged: _saveSettings,
          onUse: () => _saveSettings(
            (current) =>
                current.copyWith(selectedModelId: ModelStore.remoteModelId),
          ),
        ),
      ),
    );
  }

  void _showError(String message) {
    if (!mounted) return;
    _recordingTicker?.cancel();
    setState(() {
      _phase = RecorderPhase.error;
      _error = message;
      _level = 0;
      _recordingStartedAt = null;
      _recordingElapsed = Duration.zero;
    });
  }

  String _friendlyError(Object error) {
    if (error is LocalWhisperException) return error.message;
    if (error is ModelDownloadException) return error.message;
    if (error is RemoteTranscriptionException) return error.message;
    if (error is RemoteConfigException) return error.message;
    if (error is MissingPluginException) {
      return 'This feature is not available on this device.';
    }
    if (error is PlatformException) {
      return error.message ?? error.code;
    }
    if (error is FileSystemException) {
      return error.osError?.errorCode == 28
          ? 'This $_deviceLabel is out of storage space.'
          : 'A file could not be read or saved.';
    }
    return error.toString();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_bootstrapError != null) {
      return _LaunchError(message: _bootstrapError!, onRetry: _bootstrap);
    }
    if (!_bootstrapped) {
      return const _LaunchHold();
    }
    final selectedModel = _selectedModel;
    if (_showOnboarding) {
      return OnboardingFlow(
        settings: _settings,
        status: _nativeStatus,
        keyboardStatus: _keyboardStatus,
        models: _models,
        selectedModel: selectedModel,
        downloadingModelIds: _downloadCancelTokens.keys.toSet(),
        downloadProgress: _downloadProgress,
        modelErrors: _modelErrors,
        destinationLabel: _destinationLabel(selectedModel),
        onOpenKeyboardSettings: _openKeyboardSettings,
        onRefreshKeyboardStatus: _checkKeyboardStatus,
        onRequestMicrophone: _requestMicrophoneFromOnboarding,
        onOpenAppSettings: _openAppSettings,
        onDownloadModel: _downloadModel,
        onSelectModel: _selectModel,
        onCancelDownload: _cancelModelDownload,
        onDiscardPartial: _discardPartialDownload,
        onKeyboardPracticeVerified: _markKeyboardSeenFromPractice,
        onFinish: _completeOnboarding,
      );
    }
    final pages = [
      RecordPage(
        phase: _phase,
        level: _level,
        elapsed: _recordingElapsed,
        recordReady: _canRecordWithModel(selectedModel),
        result: _lastResult,
        error: _error,
        status: _nativeStatus,
        selectedMode: _selectedMode,
        selectedModel: selectedModel,
        languagePhrase: _language.sentencePhrase,
        destinationLabel: _destinationLabel(selectedModel),
        audioLeavesDevice:
            selectedModel.runtime == ModelRuntime.remote &&
            (_remoteEndpoint?.isOffDevice ?? true),
        remoteHost: selectedModel.runtime == ModelRuntime.remote
            ? _remoteEndpoint?.host
            : null,
        languageWarning: _languageWarning(selectedModel),
        preparing: _preparingModels.contains(selectedModel.id),
        prepareError: _prepareErrors[selectedModel.id],
        hasPendingAudio: _pending != null,
        onStart: _startRecording,
        onOpenModels: selectedModel.runtime == ModelRuntime.remote
            ? _openRemoteSettings
            : () => setState(() => _tabIndex = 3),
        onStop: () => _stopRecording(),
        onCancel: () => _cancelRecording(),
        onCancelProcessing: _cancelProcessing,
        onRetry: _retryPending,
        onDiscard: () => _discardPendingAudio(updateUi: true),
        onCopy: _copyText,
      ),
      HistoryPage(
        searchController: _searchController,
        entries: _filteredHistory,
        allEntries: _history,
        onChangedSearch: () => setState(() {}),
        onCopy: _copyText,
        onRetry: _retryPolish,
        onExport: _exportHistory,
        onClearAll: _confirmAndClearHistory,
        onDelete: _confirmAndDeleteHistoryEntry,
      ),
      ModesPage(
        modes: _modes,
        selectedMode: _selectedMode,
        onSelect: (mode) => _saveSettings(
          (current) => current.copyWith(selectedModeId: mode.id),
        ),
        onSaveModes: _saveModes,
      ),
      ModelsPage(
        models: _models,
        downloadingModelIds: _downloadCancelTokens.keys.toSet(),
        downloadProgress: _downloadProgress,
        modelErrors: _modelErrors,
        preparingModelIds: _preparingModels,
        selectedModelId: _settings.selectedModelId,
        storageBytes: _modelStorageBytes,
        remoteSummary: _remoteSummary(),
        onDownload: _downloadModel,
        onCancelDownload: _cancelModelDownload,
        onDiscardPartial: _discardPartialDownload,
        onRemove: _removeModel,
        onSelect: _selectModel,
        onOpenRemote: _openRemoteSettings,
      ),
      SettingsPage(
        settings: _settings,
        status: _nativeStatus,
        keyboardStatus: _keyboardStatus,
        languageWarning: _languageWarning(selectedModel),
        remoteSummary: _remoteSummary(),
        onChanged: _saveSettings,
        onRefreshStatus: _refreshStatus,
        onRunSetup: _replayOnboarding,
        onOpenRemote: _openRemoteSettings,
      ),
    ];

    // Without a route to pop, Android's own Back handling closes the app,
    // which ends the Flutter engine and loses a recording that is being
    // stopped and transcribed. Keeping Back in Flutter lets the Android
    // activity send the app to the background instead.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && Platform.isAndroid) SystemNavigator.pop();
      },
      child: Scaffold(
        body: SafeArea(
          child: IndexedStack(index: _tabIndex, children: pages),
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tabIndex,
          onDestinationSelected: (index) => setState(() => _tabIndex = index),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.mic_rounded),
              label: 'Record',
            ),
            NavigationDestination(
              icon: Icon(Icons.history_rounded),
              label: 'History',
            ),
            NavigationDestination(
              icon: Icon(Icons.auto_awesome_rounded),
              label: 'Modes',
            ),
            NavigationDestination(
              icon: Icon(Icons.memory_rounded),
              label: 'Models',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune_rounded),
              label: 'Settings',
            ),
          ],
        ),
      ),
    );
  }

  String _remoteSummary() {
    final endpoint = _remoteEndpoint;
    if (endpoint == null) return 'Not set up';
    final model = _settings.remoteModel.trim();
    final where = remoteLocationLabel(endpoint.location).toLowerCase();
    return model.isEmpty
        ? '${endpoint.host} ($where). Add a model name.'
        : '${endpoint.host} ($where), model $model';
  }
}
