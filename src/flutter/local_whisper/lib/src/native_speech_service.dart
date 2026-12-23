// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'models.dart';
import 'sherpa_speech_service.dart';

class TranscriptionCanceled implements Exception {
  const TranscriptionCanceled();

  @override
  String toString() => 'Transcription canceled.';
}

class NativeSpeechService {
  NativeSpeechService() {
    if (!_handlerInstalled) {
      _handlerInstalled = true;
      _method.setMethodCallHandler(_handleNativeCall);
    }
  }

  static const _method = MethodChannel('local_whisper/speech');
  static const _levels = EventChannel('local_whisper/levels');
  static var _handlerInstalled = false;
  static final _interruptions = StreamController<String>.broadcast();

  Stream<double>? _levelStream;
  final _sherpa = SherpaSpeechService();

  /// Messages from the recorder when the system took the microphone away
  /// (a call, Siri, a disconnected headset). The app stops and transcribes
  /// what was captured.
  Stream<String> get interruptions => _interruptions.stream;

  static Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method == 'recordingInterrupted') {
      final args = call.arguments;
      final message = args is Map ? args['message'] as String? : null;
      _interruptions.add(message ?? 'Recording stopped.');
    }
    return null;
  }

  Stream<double> get levelStream {
    return _levelStream ??= _levels.receiveBroadcastStream().map((event) {
      if (event is num) return event.toDouble().clamp(0, 1);
      return 0.0;
    });
  }

  Future<NativeSpeechStatus> status({required String locale}) async {
    final value = await _method.invokeMapMethod<Object?, Object?>('status', {
      'locale': locale,
    });
    return NativeSpeechStatus.fromJson(value ?? const {});
  }

  Future<bool> requestPermissions() async {
    return await _method.invokeMethod<bool>('requestPermissions') ?? false;
  }

  Future<NativeAppleSpeechModelStatus> appleSpeechModelStatus({
    required String locale,
  }) async {
    final value = await _method.invokeMapMethod<Object?, Object?>(
      'appleSpeechModelStatus',
      {'locale': locale},
    );
    return NativeAppleSpeechModelStatus.fromJson(value ?? const {});
  }

  Future<NativeAppleSpeechModelStatus> installAppleSpeechModel({
    required String locale,
  }) async {
    final value = await _method.invokeMapMethod<Object?, Object?>(
      'installAppleSpeechModel',
      {'locale': locale},
    );
    return NativeAppleSpeechModelStatus.fromJson(value ?? const {});
  }

  Future<NativeAppleSpeechModelStatus> releaseAppleSpeechModel({
    required String locale,
  }) async {
    final value = await _method.invokeMapMethod<Object?, Object?>(
      'releaseAppleSpeechModel',
      {'locale': locale},
    );
    return NativeAppleSpeechModelStatus.fromJson(value ?? const {});
  }

  Future<void> start({
    required String locale,
    required String model,
    String? modelPath,
  }) async {
    await _method.invokeMethod<void>('start', {
      'locale': locale,
      'model': model,
      if (modelPath != null && modelPath.isNotEmpty) 'modelPath': modelPath,
    });
  }

  /// Stops recording and returns the audio file. Nothing is transcribed
  /// here, so the file can be kept and retried if transcription fails.
  Future<RecordedAudio> stop({required String locale}) async {
    final value = await _method.invokeMapMethod<Object?, Object?>('stop');
    final audio = RecordedAudio.fromJson(
      value ?? const {},
      fallbackLocale: locale,
    );
    if (audio.path.isEmpty) {
      throw const LocalWhisperException(
        'The recording was not saved. Try again.',
      );
    }
    return audio;
  }

  Future<void> cancel() async {
    await _method.invokeMethod<void>('cancel');
  }

  /// Transcribes on this device with the selected pack.
  Future<NativeSpeechResult> transcribeLocal({
    required RecordedAudio audio,
    required LocalModel model,
    required TranscriptionLanguage language,
  }) async {
    if (Platform.isAndroid) {
      try {
        return await _sherpa.transcribeFile(
          audioPath: audio.path,
          model: model.id,
          modelPath: model.localPath ?? '',
          language: language,
          duration: audio.duration,
        );
      } on SherpaTranscriptionCanceled {
        throw const TranscriptionCanceled();
      }
    }
    try {
      final value = await _method
          .invokeMapMethod<Object?, Object?>('transcribeFile', {
            'audioPath': audio.path,
            'model': model.id,
            'modelPath': model.localPath ?? '',
            'language': language.code ?? 'auto',
            'locale': language.isAuto ? audio.localeId : language.id,
          });
      final result = NativeSpeechResult.fromJson(value ?? const {});
      return result.copyWith(
        duration: result.duration > 0 ? result.duration : audio.duration,
        localeId: result.localeId.isEmpty ? audio.localeId : result.localeId,
      );
    } on PlatformException catch (error) {
      if (error.code == 'canceled') throw const TranscriptionCanceled();
      rethrow;
    }
  }

  Future<void> cancelTranscription() async {
    if (Platform.isAndroid) {
      _sherpa.cancel();
      return;
    }
    try {
      await _method.invokeMethod<void>('cancelTranscription');
    } catch (_) {}
  }

  /// Loads the model ahead of the first recording so that one is not slow.
  Future<void> prepareModel(LocalModel model) async {
    final path = model.localPath ?? '';
    if (path.isEmpty) return;
    if (Platform.isAndroid) {
      if (model.runtime == ModelRuntime.sherpaOnnx) {
        await _sherpa.prepare(model: model.id, modelPath: path);
      }
      return;
    }
    if (model.runtime == ModelRuntime.whisperKit) {
      await _method.invokeMethod<void>('prepareModel', {
        'model': model.id,
        'modelPath': path,
      });
    }
  }

  /// Unloads the model and deletes any compiled copy made from it.
  Future<void> releaseModel(LocalModel model) async {
    if (Platform.isAndroid) {
      _sherpa.release(model.id);
      return;
    }
    try {
      await _method.invokeMethod<void>('releaseModel', {
        'model': model.id,
        'modelPath': model.localPath ?? '',
      });
    } catch (_) {}
  }

  Future<NativeSpeechResult> transcribeFileForTesting({
    required String audioPath,
    required String locale,
    required LocalModel model,
  }) async {
    var debugMode = false;
    assert(() {
      debugMode = true;
      return true;
    }());
    if (!debugMode) {
      throw UnsupportedError('Debug transcription is unavailable in release.');
    }
    return transcribeLocal(
      audio: RecordedAudio(path: audioPath, duration: 0, localeId: locale),
      model: model,
      language: TranscriptionLanguage.byId(locale),
    );
  }

  void dispose() {
    _sherpa.dispose();
  }
}
