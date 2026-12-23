// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'audio_chunks.dart';
import 'models.dart';

class SherpaTranscriptionCanceled implements Exception {
  const SherpaTranscriptionCanceled();

  @override
  String toString() => 'Transcription canceled.';
}

/// Android transcription. The recognizer lives in one long-running worker
/// isolate so the 0.7 to 1 GB model is loaded once (and can be preloaded
/// after install) instead of on every recording, and the UI isolate never
/// blocks on inference.
class SherpaSpeechService {
  _SherpaWorker? _worker;

  Future<void> prepare({required String model, required String modelPath}) {
    return _ensureWorker(model, modelPath);
  }

  bool isReady(String model, String modelPath) {
    final worker = _worker;
    return worker != null &&
        worker.model == model &&
        worker.modelPath == modelPath &&
        worker.isLoaded;
  }

  Future<NativeSpeechResult> transcribeFile({
    required String audioPath,
    required String model,
    required String modelPath,
    required TranscriptionLanguage language,
    required double duration,
  }) async {
    if (!File(audioPath).existsSync()) {
      throw const LocalWhisperException(
        'The recording file is missing. Record again.',
      );
    }
    if (modelPath.isEmpty || !Directory(modelPath).existsSync()) {
      throw LocalWhisperException(
        'Download ${_displayModelName(model)} before recording.',
      );
    }
    await _ensureWorker(model, modelPath);
    final worker = _worker!;
    final startedAt = DateTime.now();
    final payload = await worker.transcribe(
      audioPath: audioPath,
      language: language.englishName ?? '',
    );
    final error = payload['error'] as String?;
    if (error != null && error.isNotEmpty) {
      throw LocalWhisperException(error);
    }
    final text = (payload['text'] as String? ?? '').trim();
    if (text.isEmpty) {
      throw const LocalWhisperException('No speech was detected.');
    }
    final elapsed = DateTime.now().difference(startedAt);
    final detected = payload['lang'] as String? ?? '';
    return NativeSpeechResult(
      transcript: text,
      rawTranscript: text,
      duration: duration,
      localeId: detected.isNotEmpty ? detected : language.id,
      onDevice: true,
      engine: _displayModelName(model),
      modelId: model,
      elapsedMs: elapsed.inMilliseconds,
      rtf: duration > 0 ? elapsed.inMilliseconds / 1000 / duration : null,
    );
  }

  /// Stops the request in flight after the part being decoded. The model
  /// stays loaded for the next recording.
  void cancel() => _worker?.cancelCurrent();

  /// Frees the model, for example when its pack is removed.
  void release(String model) {
    final worker = _worker;
    if (worker == null || worker.model != model) return;
    _worker = null;
    worker.dispose();
  }

  void dispose() {
    _worker?.dispose();
    _worker = null;
  }

  Future<void> _ensureWorker(String model, String modelPath) async {
    final existing = _worker;
    if (existing != null &&
        existing.model == model &&
        existing.modelPath == modelPath &&
        !existing.isDead) {
      return existing.ready;
    }
    existing?.dispose();
    final worker = _SherpaWorker(model, modelPath);
    _worker = worker;
    try {
      await worker.ready;
    } catch (_) {
      if (identical(_worker, worker)) _worker = null;
      worker.dispose();
      rethrow;
    }
  }
}

class _SherpaWorker {
  _SherpaWorker(this.model, this.modelPath) {
    // Load failures reach callers through [ready]; this keeps an early
    // dispose from reporting them a second time as unhandled.
    _loaded.future.ignore();
    ready = _start();
  }

  final String model;
  final String modelPath;
  late final Future<void> ready;
  final _receive = ReceivePort();
  final _pending = <int, Completer<Map<Object?, Object?>>>{};
  final _loaded = Completer<void>();
  Isolate? _isolate;
  SendPort? _send;
  var _nextId = 1;
  int? _currentId;
  var isDead = false;
  var isLoaded = false;

  Future<void> _start() async {
    final sendPort = Completer<SendPort>();
    _receive.listen((message) {
      if (message is SendPort) {
        if (!sendPort.isCompleted) sendPort.complete(message);
        return;
      }
      if (message is Map) {
        final id = message['id'];
        if (id == 0) {
          final error = message['error'] as String?;
          if (error != null) {
            if (!_loaded.isCompleted) {
              _loaded.completeError(LocalWhisperException(error));
            }
          } else {
            isLoaded = true;
            if (!_loaded.isCompleted) _loaded.complete();
          }
          return;
        }
        if (id is int) {
          _pending.remove(id)?.complete(message);
          if (_currentId == id) _currentId = null;
        }
        return;
      }
      // An uncaught error or exit inside the worker.
      _failAll(
        const LocalWhisperException(
          'The speech model stopped unexpectedly. Try again.',
        ),
      );
    });
    _isolate = await Isolate.spawn(
      _sherpaWorkerMain,
      <Object?>[_receive.sendPort, model, modelPath],
      onError: _receive.sendPort,
      onExit: _receive.sendPort,
      debugName: 'speech-model',
    );
    _send = await sendPort.future;
    await _loaded.future;
  }

  Future<Map<Object?, Object?>> transcribe({
    required String audioPath,
    required String language,
  }) async {
    await ready;
    if (isDead) throw const SherpaTranscriptionCanceled();
    final id = _nextId++;
    final completer = Completer<Map<Object?, Object?>>();
    _pending[id] = completer;
    _currentId = id;
    _send!.send({
      'type': 'transcribe',
      'id': id,
      'audioPath': audioPath,
      'language': language,
    });
    final result = await completer.future;
    if (result['canceled'] == true) throw const SherpaTranscriptionCanceled();
    return result;
  }

  void cancelCurrent() {
    final id = _currentId;
    if (id == null) return;
    _currentId = null;
    _send?.send({'type': 'cancel', 'id': id});
    _pending.remove(id)?.completeError(const SherpaTranscriptionCanceled());
  }

  void dispose() {
    if (isDead) return;
    isDead = true;
    final send = _send;
    if (send != null) {
      // The worker frees the native model before it exits.
      send.send({'type': 'dispose'});
    } else {
      _isolate?.kill(priority: Isolate.immediate);
    }
    _failAll(const SherpaTranscriptionCanceled());
    Future<void>.delayed(const Duration(seconds: 30), _receive.close);
  }

  void _failAll(Object error) {
    isDead = true;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _pending.clear();
    if (!_loaded.isCompleted) _loaded.completeError(error);
  }
}

@pragma('vm:entry-point')
Future<void> _sherpaWorkerMain(List<Object?> args) async {
  final reply = args[0] as SendPort;
  final model = args[1] as String;
  final modelPath = args[2] as String;
  final inbox = ReceivePort();
  reply.send(inbox.sendPort);

  sherpa.OfflineRecognizer recognizer;
  try {
    sherpa.initBindings();
    recognizer = sherpa.OfflineRecognizer(
      _recognizerConfig(model: model, modelPath: modelPath),
    );
  } catch (error) {
    reply.send({'id': 0, 'error': _describe(error)});
    inbox.close();
    return;
  }
  reply.send({'id': 0, 'loaded': true});

  final canceled = <int>{};
  var queue = Future<void>.value();
  inbox.listen((message) {
    if (message is! Map) return;
    switch (message['type']) {
      case 'cancel':
        canceled.add(message['id'] as int);
      case 'dispose':
        queue = queue.then((_) {
          recognizer.free();
          inbox.close();
          Isolate.exit();
        });
      case 'transcribe':
        final id = message['id'] as int;
        queue = queue.then((_) async {
          final result = await _transcribeInWorker(
            recognizer: recognizer,
            model: model,
            audioPath: message['audioPath'] as String,
            language: message['language'] as String? ?? '',
            isCanceled: () => canceled.contains(id),
          );
          canceled.remove(id);
          reply.send({'id': id, ...result});
        });
    }
  });
}

Future<Map<String, Object?>> _transcribeInWorker({
  required sherpa.OfflineRecognizer recognizer,
  required String model,
  required String audioPath,
  required String language,
  required bool Function() isCanceled,
}) async {
  try {
    final wave = sherpa.readWave(audioPath);
    if (wave.sampleRate <= 0 || wave.samples.isEmpty) {
      return {'error': 'The recording could not be read. Record again.'};
    }
    // Decoding a whole long recording at once runs out of memory (attention
    // grows with the square of the length) and Qwen3 caps the prompt plus
    // audio plus text at 512 tokens, so audio is decoded in short parts cut
    // at quiet moments.
    final maxSeconds = model == 'qwen3_asr_sherpa' ? 20.0 : 30.0;
    final chunks = splitPoints(
      wave.samples,
      wave.sampleRate,
      maxChunkSeconds: maxSeconds,
      minChunkSeconds: maxSeconds,
      searchSeconds: 6,
    );
    final texts = <String>[];
    var detected = '';
    for (final (start, end) in chunks) {
      // Yield so a cancel message can arrive between parts.
      await Future<void>.delayed(Duration.zero);
      if (isCanceled()) return {'canceled': true};
      if (end - start < wave.sampleRate ~/ 10) continue;
      // A part with no sound above the noise floor holds no speech. Qwen3
      // invents whole sentences for silence (a muted or blocked microphone
      // records near-zero samples), so such parts are not decoded.
      if (_peak(wave.samples, start, end) < _silencePeak) continue;
      final stream = recognizer.createStream();
      try {
        if (model == 'qwen3_asr_sherpa' && language.isNotEmpty) {
          stream.setOption(key: 'language', value: language);
        }
        stream.acceptWaveform(
          samples: Float32List.sublistView(wave.samples, start, end),
          sampleRate: wave.sampleRate,
        );
        recognizer.decode(stream);
        final result = recognizer.getResult(stream);
        final text = result.text.trim();
        if (text.isNotEmpty) texts.add(text);
        if (detected.isEmpty) detected = result.lang;
      } finally {
        stream.free();
      }
    }
    return {'text': texts.join(' '), 'lang': detected};
  } catch (error) {
    return {'error': _describe(error)};
  }
}

/// About -50 dBFS. Speech, even whispered close to the phone, peaks far
/// above this; a muted or blocked microphone stays below it.
const _silencePeak = 0.003;

double _peak(Float32List samples, int start, int end) {
  var peak = 0.0;
  for (var index = start; index < end; index += 1) {
    final value = samples[index].abs();
    if (value > peak) peak = value;
  }
  return peak;
}

String _describe(Object error) {
  if (error is LocalWhisperException) return error.message;
  return 'The speech model failed: $error';
}

sherpa.OfflineRecognizerConfig _recognizerConfig({
  required String model,
  required String modelPath,
}) {
  return switch (model) {
    'parakeet_tdt_v3_sherpa' => _parakeetConfig(modelPath),
    'qwen3_asr_sherpa' => _qwen3Config(modelPath),
    _ => throw LocalWhisperException(
      '${_displayModelName(model)} does not run on Android.',
    ),
  };
}

sherpa.OfflineRecognizerConfig _parakeetConfig(String modelPath) {
  _requireFiles(modelPath, const [
    'encoder.int8.onnx',
    'decoder.int8.onnx',
    'joiner.int8.onnx',
    'tokens.txt',
  ]);
  return sherpa.OfflineRecognizerConfig(
    model: sherpa.OfflineModelConfig(
      transducer: sherpa.OfflineTransducerModelConfig(
        encoder: '$modelPath/encoder.int8.onnx',
        decoder: '$modelPath/decoder.int8.onnx',
        joiner: '$modelPath/joiner.int8.onnx',
      ),
      tokens: '$modelPath/tokens.txt',
      modelType: 'nemo_transducer',
      numThreads: _threadCount(),
      debug: false,
      provider: 'cpu',
    ),
  );
}

sherpa.OfflineRecognizerConfig _qwen3Config(String modelPath) {
  _requireFiles(modelPath, const [
    'conv_frontend.onnx',
    'encoder.int8.onnx',
    'decoder.int8.onnx',
    'tokenizer/merges.txt',
    'tokenizer/vocab.json',
    'tokenizer/tokenizer_config.json',
  ]);
  return sherpa.OfflineRecognizerConfig(
    model: sherpa.OfflineModelConfig(
      qwen3Asr: sherpa.OfflineQwen3AsrModelConfig(
        convFrontend: '$modelPath/conv_frontend.onnx',
        encoder: '$modelPath/encoder.int8.onnx',
        decoder: '$modelPath/decoder.int8.onnx',
        tokenizer: '$modelPath/tokenizer',
        // A 20 second part is about 260 audio tokens; this leaves room for
        // the prompt and the text inside the 512-token window.
        maxNewTokens: 200,
      ),
      tokens: '',
      numThreads: _threadCount(),
      debug: false,
      provider: 'cpu',
    ),
  );
}

void _requireFiles(String modelPath, List<String> files) {
  for (final relative in files) {
    if (!File('$modelPath/$relative').existsSync()) {
      throw LocalWhisperException(
        'The installed model pack is missing $relative. Download it again in Models.',
      );
    }
  }
}

int _threadCount() {
  final processors = Platform.numberOfProcessors;
  return math.max(1, math.min(4, processors - 1));
}

String _displayModelName(String model) {
  return switch (model) {
    'parakeet_tdt_v3_sherpa' => 'Parakeet-TDT v3',
    'qwen3_asr_sherpa' => 'Qwen3-ASR 0.6B',
    _ => model,
  };
}
