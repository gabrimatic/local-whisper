// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'history_store.dart';
import 'models.dart';

enum DownloadStatus { preparing, downloading, waitingToRetry, verifying }

class DownloadProgress {
  const DownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
    required this.filesDone,
    required this.filesTotal,
    this.status = DownloadStatus.downloading,
    this.retryInSeconds,
  });

  final int receivedBytes;
  final int totalBytes;
  final int filesDone;
  final int filesTotal;
  final DownloadStatus status;
  final int? retryInSeconds;

  double? get fraction =>
      totalBytes <= 0 ? null : (receivedBytes / totalBytes).clamp(0.0, 1.0);
}

/// A download that stopped for a reason the person can act on. The staging
/// folder is kept, so [resumable] downloads continue where they stopped.
class ModelDownloadException implements Exception {
  const ModelDownloadException(this.message, {this.resumable = true});

  final String message;
  final bool resumable;

  @override
  String toString() => message;
}

class ModelStore {
  ModelStore(
    this._historyStore, {
    Directory? modelDirectory,
    Uri? huggingFaceBaseUri,
    int maxDownloadAttempts = 8,
    Duration downloadRetryDelay = const Duration(seconds: 2),
    Duration connectTimeout = const Duration(seconds: 20),
    Duration stallTimeout = const Duration(seconds: 45),
    Future<int?> Function(String path)? freeBytes,
    Future<void> Function(String path)? excludeFromBackup,
  }) : _modelDirectoryOverride = modelDirectory,
       _huggingFaceBaseUri =
           huggingFaceBaseUri ?? Uri.parse('https://huggingface.co'),
       _maxDownloadAttempts = maxDownloadAttempts < 1 ? 1 : maxDownloadAttempts,
       _downloadRetryDelay = downloadRetryDelay,
       _connectTimeout = connectTimeout,
       _stallTimeout = stallTimeout,
       _freeBytes = freeBytes,
       _excludeFromBackup = excludeFromBackup;

  final HistoryStore _historyStore;
  final Directory? _modelDirectoryOverride;
  final Uri _huggingFaceBaseUri;
  final int _maxDownloadAttempts;
  final Duration _downloadRetryDelay;
  final Duration _connectTimeout;
  final Duration _stallTimeout;
  final Future<int?> Function(String path)? _freeBytes;
  final Future<void> Function(String path)? _excludeFromBackup;
  final Set<String> _activeDownloads = {};
  final Map<String, int> _reservedBytes = {};
  Directory? _resolvedDirectory;
  bool _didSweep = false;

  static const _manifestName = 'local-whisper-model.json';
  static const _partsFolder = '.parts';
  static const _stagingStateName = '.local-whisper-download.json';

  /// Left in the staging folder by a pack that failed its check after it
  /// was installed, so the card asks for a repair instead of a resume. A
  /// resumed download prunes it with other unknown files.
  static const _repairMarkerName = '.local-whisper-repair';
  static const _maxRetryWait = Duration(seconds: 60);
  static const _freeSpaceReserve = 64 * 1024 * 1024;
  static const _maxHashFailures = 2;

  static const _european = {'en', 'de', 'fr', 'es'};
  static const _appLanguages = {'en', 'de', 'fa', 'fr', 'es'};

  static const catalog = [
    LocalModel(
      id: 'whisperkit_large_v3_turbo',
      name: 'WhisperKit Large v3 Turbo',
      kind: ModelKind.transcription,
      description:
          'Whisper large-v3 turbo running privately on this iPhone. Works offline in about 100 languages.',
      sizeLabel: '629 MB',
      state: ModelInstallState.notInstalled,
      runtime: ModelRuntime.whisperKit,
      minimumIosMajor: 16,
      platforms: {ModelPlatform.ios},
      sources: [
        ModelSource(
          repoId: 'argmaxinc/whisperkit-coreml',
          revision: '0f63a7800b00dd0226abd051b906c246e1907482',
          folder: 'openai_whisper-large-v3-v20240930_626MB',
        ),
        // The Core ML pack does not include the tokenizer. Shipping it in
        // the pack keeps the first transcription from going online.
        ModelSource(
          repoId: 'openai/whisper-large-v3',
          revision: '06f233fe06e710322aca913c1bc4249a0d71fce1',
          files: ['tokenizer.json', 'tokenizer_config.json'],
          destination: 'tokenizer',
        ),
      ],
      requiredFiles: [
        'MelSpectrogram.mlmodelc/coremldata.bin',
        'AudioEncoder.mlmodelc/coremldata.bin',
        'TextDecoder.mlmodelc/coremldata.bin',
        'tokenizer/tokenizer.json',
      ],
      downloadBytes: 629481698,
      languageCodes: _appLanguages,
      installNote: 'Recommended for iPhone.',
    ),
    LocalModel(
      id: 'apple_speech',
      name: 'Apple SpeechTranscriber',
      kind: ModelKind.transcription,
      description:
          'Apple\'s on-device speech model. iOS downloads and updates it for the chosen language.',
      sizeLabel: 'Managed by iOS',
      state: ModelInstallState.notInstalled,
      runtime: ModelRuntime.appleSpeech,
      minimumIosMajor: 26,
      platforms: {ModelPlatform.ios},
      supportsAutoLanguage: false,
      installNote:
          'Availability depends on the device and the chosen language.',
    ),
    LocalModel(
      id: 'parakeet_tdt_v3_sherpa',
      name: 'Parakeet-TDT 0.6B',
      kind: ModelKind.transcription,
      description:
          'Fast private transcription on this phone for English, German, French, Spanish and 21 more European languages. New downloads get the Ultra edition.',
      sizeLabel: '671 MB',
      state: ModelInstallState.notInstalled,
      runtime: ModelRuntime.sherpaOnnx,
      minimumIosMajor: 14,
      platforms: {ModelPlatform.android},
      sources: [
        ModelSource(
          repoId: 'csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-ultra-int8',
          revision: '402e1190ce85b9793118ee223db21fb0d12f52db',
          files: [
            'encoder.int8.onnx',
            'decoder.int8.onnx',
            'joiner.int8.onnx',
            'tokens.txt',
          ],
        ),
      ],
      requiredFiles: [
        'encoder.int8.onnx',
        'decoder.int8.onnx',
        'joiner.int8.onnx',
        'tokens.txt',
      ],
      downloadBytes: 670576835,
      languageCodes: _european,
      installNote: 'Recommended for Android.',
    ),
    LocalModel(
      id: 'qwen3_asr_sherpa',
      name: 'Qwen3-ASR 0.6B',
      kind: ModelKind.transcription,
      description:
          'Private transcription on this phone in 30 languages, including Persian, Arabic, Chinese and Japanese.',
      sizeLabel: '987 MB',
      state: ModelInstallState.notInstalled,
      runtime: ModelRuntime.sherpaOnnx,
      minimumIosMajor: 14,
      platforms: {ModelPlatform.android},
      sources: [
        ModelSource(
          repoId: 'csukuangfj2/sherpa-onnx-qwen3-asr-0.6B-int8-2026-03-25',
          revision: '68818b2313fe77bd06f6a7c5068ff3ef59d02b8a',
          files: [
            'conv_frontend.onnx',
            'encoder.int8.onnx',
            'decoder.int8.onnx',
            'tokenizer/merges.txt',
            'tokenizer/vocab.json',
            'tokenizer/tokenizer_config.json',
          ],
        ),
      ],
      requiredFiles: [
        'conv_frontend.onnx',
        'encoder.int8.onnx',
        'decoder.int8.onnx',
        'tokenizer/merges.txt',
        'tokenizer/vocab.json',
        'tokenizer/tokenizer_config.json',
      ],
      downloadBytes: 987015347,
      languageCodes: _appLanguages,
      installNote: 'Use this for Persian and other non-European languages.',
    ),
    LocalModel(
      id: remoteModelId,
      name: 'Remote server',
      kind: ModelKind.transcription,
      description:
          'Sends each recording to a speech-to-text server you choose and saves the text on this phone.',
      sizeLabel: 'No download',
      state: ModelInstallState.notInstalled,
      runtime: ModelRuntime.remote,
      minimumIosMajor: 0,
    ),
    LocalModel(
      id: 'local_cleanup',
      name: 'Local Cleanup Engine',
      kind: ModelKind.cleanup,
      description:
          'Bundled rule-based post-processing. This is not a separate AI model.',
      sizeLabel: 'Bundled',
      state: ModelInstallState.bundled,
      runtime: ModelRuntime.bundled,
      minimumIosMajor: 0,
    ),
  ];

  static const remoteModelId = 'remote_server';

  bool isDownloading(String id) => _activeDownloads.contains(id);

  /// Folder the packs live in, for the storage note in the Models tab.
  Future<String> modelDirectoryPath() async => (await _modelDirectory()).path;

  Future<int> storageBytes() async {
    final root = await _modelDirectory();
    return _directoryBytes(root.path);
  }

  Future<List<LocalModel>> loadModels() async {
    final saved = await _historyStore.loadModelState();
    final root = await _modelDirectory();
    await _sweepUnknownOnce(root);
    final models = <LocalModel>[];
    var changed = false;
    for (final catalogModel in catalog) {
      if (catalogModel.sources.isEmpty) {
        models.add(catalogModel);
        continue;
      }
      final savedModel = saved[catalogModel.id];
      LocalModel? installed;
      final savedPath = savedModel?.localPath;
      if (savedModel?.state == ModelInstallState.installed &&
          savedPath != null &&
          savedPath.isNotEmpty &&
          await _isInstalledModelValid(catalogModel, savedPath)) {
        installed = catalogModel.copyWith(
          state: ModelInstallState.installed,
          localPath: savedPath,
          installedBytes: savedModel!.installedBytes,
          installedFiles: savedModel.installedFiles,
          progress: 1,
        );
      } else {
        installed = await _discoverInstalledModel(catalogModel, root);
        if (installed != null ||
            savedModel?.state == ModelInstallState.installed) {
          changed = true;
        }
      }
      if (installed != null) {
        models.add(installed);
        continue;
      }
      await _demoteBrokenInstall(catalogModel, root);
      final partial = await _stagingBytes(catalogModel, root);
      final needsRepair =
          partial > 0 &&
          await File(
            '${root.path}/${catalogModel.id}.download/$_repairMarkerName',
          ).exists();
      models.add(
        catalogModel.copyWith(
          state: ModelInstallState.notInstalled,
          localPath: '',
          installedBytes: 0,
          installedFiles: 0,
          progress: 0,
          partialBytes: partial,
          needsRepair: needsRepair,
        ),
      );
    }
    if (changed) {
      await _historyStore.saveModelState(models);
    }
    return models;
  }

  Future<List<LocalModel>> removeModel(LocalModel model) async {
    final root = await _modelDirectory();
    for (final path in {
      if (model.localPath != null && model.localPath!.isNotEmpty)
        model.localPath!,
      '${root.path}/${model.id}',
    }) {
      final type = await FileSystemEntity.type(path);
      if (type == FileSystemEntityType.directory) {
        await Directory(path).delete(recursive: true);
      } else if (type == FileSystemEntityType.file) {
        await File(path).delete();
      }
    }
    final catalogModel = catalog.firstWhere((item) => item.id == model.id);
    await _historyStore.updateModelState(
      catalogModel.copyWith(
        state: ModelInstallState.notInstalled,
        localPath: '',
        installedBytes: 0,
        installedFiles: 0,
        progress: 0,
      ),
    );
    return loadModels();
  }

  /// Deletes an unfinished download the person no longer wants.
  Future<void> discardPartialDownload(LocalModel model) async {
    if (_activeDownloads.contains(model.id)) return;
    final staging = Directory(
      '${(await _modelDirectory()).path}/${model.id}.download',
    );
    if (await staging.exists()) await staging.delete(recursive: true);
  }

  Future<List<LocalModel>> downloadModel(
    LocalModel model, {
    required void Function(DownloadProgress progress) onProgress,
    required ModelDownloadCancelToken cancelToken,
  }) async {
    cancelToken.throwIfCanceled();
    final catalogModel = catalog.firstWhere(
      (item) => item.id == model.id,
      orElse: () => model,
    );
    if (catalogModel.sources.isEmpty) return loadModels();
    if (!_activeDownloads.add(catalogModel.id)) {
      throw const ModelDownloadException(
        'This pack is already downloading.',
        resumable: false,
      );
    }
    final reporter = _ProgressReporter(onProgress);
    final client = HttpClient()
      ..connectionTimeout = _connectTimeout
      ..idleTimeout = const Duration(seconds: 15)
      ..userAgent = 'local-whisper'
      ..autoUncompress = false;
    cancelToken.onCancel(() => client.close(force: true));
    try {
      return await _downloadPack(
        catalogModel,
        client: client,
        cancelToken: cancelToken,
        reporter: reporter,
      );
    } finally {
      _activeDownloads.remove(catalogModel.id);
      _reservedBytes.remove(catalogModel.id);
      reporter.close();
      client.close(force: true);
    }
  }

  Future<List<LocalModel>> _downloadPack(
    LocalModel model, {
    required HttpClient client,
    required ModelDownloadCancelToken cancelToken,
    required _ProgressReporter reporter,
  }) async {
    final root = await _modelDirectory();
    final target = Directory('${root.path}/${model.id}');
    final staging = Directory('${target.path}.download');
    await staging.create(recursive: true);
    reporter.update(
      const DownloadProgress(
        receivedBytes: 0,
        totalBytes: 0,
        filesDone: 0,
        filesTotal: 0,
        status: DownloadStatus.preparing,
      ),
      force: true,
    );

    final files = <_PackFile>[];
    for (final source in model.sources) {
      files.addAll(
        await _withRetries(
          () => _fetchSourceFiles(client, source, cancelToken),
          cancelToken: cancelToken,
          reporter: reporter,
        ),
      );
    }
    if (files.isEmpty) {
      throw const ModelDownloadException(
        'The model server listed no files for this pack. Try again later.',
        resumable: false,
      );
    }
    final total = files.fold<int>(0, (sum, file) => sum + file.size);
    final sourcesKey = model.sources.map((source) => source.key).join('|');
    final state = await _StagingState.load(staging, sourcesKey);
    await _pruneStaging(staging, files);

    var completeBytes = 0;
    var completeFiles = 0;
    final pending = <_PackFile>[];
    for (final file in files) {
      final destination = File('${staging.path}/${file.path}');
      if (await destination.exists() &&
          await destination.length() == file.size &&
          state.verified[file.path] == file.hash) {
        completeBytes += file.size;
        completeFiles += 1;
      } else {
        pending.add(file);
      }
    }

    var partBytes = 0;
    for (final file in pending) {
      final destination = File('${staging.path}/${file.path}');
      final part = _partFile(staging, file);
      if (await destination.exists()) {
        partBytes += await destination.length();
      } else if (await part.exists()) {
        partBytes += await part.length();
      }
    }
    final needed = math.max(0, total - completeBytes - partBytes);
    _reservedBytes[model.id] = needed;
    final free = await _freeBytes?.call(root.path);
    if (free != null) {
      final otherReservations = _reservedBytes.entries
          .where((entry) => entry.key != model.id)
          .fold<int>(0, (sum, entry) => sum + entry.value);
      final available = free - otherReservations;
      if (available < needed + _freeSpaceReserve) {
        throw ModelDownloadException(
          'Not enough free space. ${model.name} needs ${formatBytes(needed + _freeSpaceReserve)} more and only ${formatBytes(math.max(0, available))} is free. Free up space, then tap Download again.',
        );
      }
    }

    var progressBase = completeBytes;
    var filesDone = completeFiles;
    void report(int currentFileBytes, {DownloadStatus? status, int? retryIn}) {
      reporter.update(
        DownloadProgress(
          receivedBytes: progressBase + currentFileBytes,
          totalBytes: total,
          filesDone: filesDone,
          filesTotal: files.length,
          status: status ?? DownloadStatus.downloading,
          retryInSeconds: retryIn,
        ),
        force: status != null,
      );
    }

    report(0, status: DownloadStatus.downloading);
    for (final file in pending) {
      cancelToken.throwIfCanceled();
      await _downloadPackFile(
        client: client,
        file: file,
        staging: staging,
        state: state,
        cancelToken: cancelToken,
        reporter: reporter,
        report: report,
      );
      progressBase += file.size;
      filesDone += 1;
      report(0);
    }

    final manifest = File('${staging.path}/$_manifestName');
    await manifest.writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'id': model.id,
        'name': model.name,
        'repoId': model.repoId,
        'revision': model.revision,
        'snapshotPath': model.snapshotPath,
        'runtime': model.runtime.name,
        'sources': [
          for (final source in model.sources)
            {
              'repoId': source.repoId,
              'revision': source.revision,
              'folder': source.folder,
              'destination': source.destination,
            },
        ],
        'files': [
          for (final file in files)
            {
              'repoId': file.repoId,
              'sourcePath': file.sourcePath,
              'path': file.path,
              'size': file.size,
              file.isLfs ? 'sha256' : 'gitOid': file.hash,
            },
        ],
      }),
      flush: true,
    );
    cancelToken.throwIfCanceled();
    await state.delete();
    final parts = Directory('${staging.path}/$_partsFolder');
    if (await parts.exists()) await parts.delete(recursive: true);
    if (await target.exists()) {
      await target.delete(recursive: true);
    }
    // After this rename the pack is complete, so a late cancel is ignored.
    await staging.rename(target.path);

    final installed = model.copyWith(
      state: ModelInstallState.installed,
      localPath: target.path,
      installedBytes: total,
      installedFiles: files.length,
      progress: 1,
      partialBytes: 0,
    );
    await _historyStore.updateModelState(installed);
    return loadModels();
  }

  Future<void> _downloadPackFile({
    required HttpClient client,
    required _PackFile file,
    required Directory staging,
    required _StagingState state,
    required ModelDownloadCancelToken cancelToken,
    required _ProgressReporter reporter,
    required void Function(int bytes, {DownloadStatus? status, int? retryIn})
    report,
  }) async {
    final destination = File('${staging.path}/${file.path}');
    final part = _partFile(staging, file);
    await destination.parent.create(recursive: true);
    await part.parent.create(recursive: true);

    // A finished file from an older run whose hash was never recorded.
    if (await destination.exists()) {
      if (await destination.length() == file.size) {
        report(file.size, status: DownloadStatus.verifying);
        if (await _hashFile(destination.path, file) == file.hash) {
          state.verified[file.path] = file.hash;
          await state.save();
          return;
        }
      }
      await destination.delete();
    }

    var attempts = 0;
    var hashFailures = 0;
    while (true) {
      cancelToken.throwIfCanceled();
      final before = await _length(part);
      try {
        await _fetchIntoPart(
          client: client,
          file: file,
          part: part,
          state: state,
          cancelToken: cancelToken,
          onBytes: (bytes) => report(bytes),
        );
        report(file.size, status: DownloadStatus.verifying);
        final hash = await _hashFile(part.path, file);
        cancelToken.throwIfCanceled();
        if (hash != file.hash) {
          await _deleteIfExists(part);
          state.etags.remove(file.path);
          hashFailures += 1;
          if (hashFailures >= _maxHashFailures) {
            throw const ModelDownloadException(
              'A downloaded file was damaged twice in a row. Try again on a different network.',
            );
          }
          throw const _RetryableDownloadError('damaged file');
        }
        await part.rename(destination.path);
        state.verified[file.path] = file.hash;
        state.etags.remove(file.path);
        await state.save();
        return;
      } on ModelDownloadCanceledException {
        rethrow;
      } on ModelDownloadException {
        rethrow;
      } catch (error) {
        if (cancelToken.isCanceled) {
          throw const ModelDownloadCanceledException();
        }
        final retryable = _isRetryable(error);
        if (!retryable) throw _friendlyDownloadError(error);
        final progressed = await _length(part) > before;
        attempts = progressed ? 1 : attempts + 1;
        if (attempts >= _maxDownloadAttempts) {
          throw _friendlyDownloadError(error);
        }
        final wait = _retryDelay(error, attempts);
        final partBytes = await _length(part);
        await _waitToRetry(
          wait,
          cancelToken,
          (seconds) => report(
            partBytes,
            status: DownloadStatus.waitingToRetry,
            retryIn: seconds,
          ),
        );
        report(await _length(part), status: DownloadStatus.downloading);
      }
    }
  }

  Future<void> _fetchIntoPart({
    required HttpClient client,
    required _PackFile file,
    required File part,
    required _StagingState state,
    required ModelDownloadCancelToken cancelToken,
    required void Function(int bytes) onBytes,
  }) async {
    var offset = await _length(part);
    if (offset > file.size) {
      await _deleteIfExists(part);
      offset = 0;
    }
    if (offset == file.size && file.size > 0) return;

    final storedEtag = state.etags[file.path];
    final headers = <String, String>{
      if (offset > 0) HttpHeaders.rangeHeader: 'bytes=$offset-',
      if (offset > 0 && storedEtag != null) 'If-Range': storedEtag,
    };
    final response = await _send(
      client,
      _huggingFaceUri(
        '/${file.repoId}/resolve/${file.revision}/${file.sourcePath}',
      ),
      headers,
    );
    cancelToken.throwIfCanceled();
    final status = response.statusCode;
    final etag = response.headers.value(HttpHeaders.etagHeader);
    var append = false;
    if (status == HttpStatus.partialContent) {
      final range = response.headers.value(HttpHeaders.contentRangeHeader);
      final match = RegExp(r'bytes (\d+)-\d+/(\d+|\*)').firstMatch(range ?? '');
      final start = int.tryParse(match?.group(1) ?? '');
      final length = int.tryParse(match?.group(2) ?? '');
      final etagChanged =
          storedEtag != null && etag != null && etag != storedEtag;
      if (start != offset ||
          (length != null && length != file.size) ||
          etagChanged) {
        // The server is not continuing the same file, so the saved part
        // cannot be trusted.
        await _drain(response);
        await _deleteIfExists(part);
        state.etags.remove(file.path);
        throw const _RetryableDownloadError('range mismatch');
      }
      append = true;
    } else if (status == HttpStatus.requestedRangeNotSatisfiable) {
      await _drain(response);
      await _deleteIfExists(part);
      throw const _RetryableDownloadError('range not satisfiable');
    } else if (status >= 200 && status < 300) {
      offset = 0;
    } else {
      await _drain(response);
      if (_isRetryableStatus(status)) {
        throw _RetryableDownloadError(
          'HTTP $status',
          retryAfter: _retryAfter(response),
          statusCode: status,
        );
      }
      throw _HttpDownloadError(status);
    }
    if (etag != null) {
      state.etags[file.path] = etag;
      await state.save();
    }

    final sink = part.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );
    // A write that fails between flushes (a full disk) ends the sink through
    // done, and a later flush() then never completes; waiting on both turns
    // that failure into an error instead of a download stuck forever.
    final writeDone = sink.done..ignore();
    var received = offset;
    var sinceFlush = 0;
    Object? writeError;
    try {
      await for (final chunk in response.timeout(_stallTimeout)) {
        cancelToken.throwIfCanceled();
        sink.add(chunk);
        received += chunk.length;
        sinceFlush += chunk.length;
        // Flushing surfaces a full disk now instead of after the whole
        // file has streamed into a sink that silently drops it.
        if (sinceFlush >= 4 * 1024 * 1024) {
          sinceFlush = 0;
          await Future.any([sink.flush(), writeDone]);
        }
        onBytes(received);
      }
    } catch (error) {
      writeError = error;
    }
    try {
      await sink.close();
    } catch (error) {
      writeError ??= error;
    }
    if (writeError != null) throw writeError;
    if (received != file.size) {
      throw _RetryableDownloadError(
        'short body: $received of ${file.size} bytes',
      );
    }
  }

  /// Follows redirects by hand so the Range header travels with every hop
  /// and a redirect can never downgrade to plain http.
  Future<HttpClientResponse> _send(
    HttpClient client,
    Uri uri,
    Map<String, String> headers,
  ) async {
    var current = uri;
    for (var hop = 0; hop < 6; hop += 1) {
      final request = await client
          .getUrl(current)
          .timeout(_connectTimeout + const Duration(seconds: 5));
      request.followRedirects = false;
      // Compressed bodies would break byte offsets for resumed files.
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(_stallTimeout);
      if (!response.isRedirect) return response;
      final location = response.headers.value(HttpHeaders.locationHeader);
      await _drain(response);
      if (location == null || location.isEmpty) {
        throw const _RetryableDownloadError('redirect without location');
      }
      final next = current.resolve(location);
      if (next.scheme != 'https' && next.scheme != _huggingFaceBaseUri.scheme) {
        throw const _HttpDownloadError(HttpStatus.forbidden);
      }
      current = next;
    }
    throw const _RetryableDownloadError('too many redirects');
  }

  Future<List<_PackFile>> _fetchSourceFiles(
    HttpClient client,
    ModelSource source,
    ModelDownloadCancelToken cancelToken,
  ) async {
    final folder = source.folder;
    final treePath = folder == null || folder.isEmpty
        ? '/api/models/${source.repoId}/tree/${source.revision}'
        : '/api/models/${source.repoId}/tree/${source.revision}/$folder';
    Uri? next = _huggingFaceUri(treePath, {'recursive': 'true'});
    final entries = <Map<String, Object?>>[];
    var pages = 0;
    while (next != null && pages < 50) {
      pages += 1;
      cancelToken.throwIfCanceled();
      final response = await _send(client, next, const {});
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await _drain(response);
        if (_isRetryableStatus(response.statusCode)) {
          throw _RetryableDownloadError(
            'HTTP ${response.statusCode}',
            retryAfter: _retryAfter(response),
            statusCode: response.statusCode,
          );
        }
        throw _HttpDownloadError(response.statusCode);
      }
      final link = response.headers.value('link');
      final body = await utf8.decoder
          .bind(response)
          .join()
          .timeout(_stallTimeout);
      final decoded = jsonDecode(body);
      if (decoded is! List) {
        throw const _RetryableDownloadError('invalid file list');
      }
      entries.addAll(decoded.whereType<Map<String, Object?>>());
      next = _nextPage(link);
    }

    final prefix = folder == null || folder.isEmpty ? '' : '$folder/';
    final byRelative = <String, _PackFile>{};
    for (final item in entries) {
      if (item['type'] != 'file') continue;
      final fullPath = item['path'] as String? ?? '';
      if (fullPath.isEmpty || !fullPath.startsWith(prefix)) continue;
      final relative = fullPath.substring(prefix.length);
      if (!_isSafeRelativePath(relative)) continue;
      if (source.files != null && !source.files!.contains(relative)) continue;
      final lfs = item['lfs'];
      final lfsHash = lfs is Map ? lfs['oid'] as String? : null;
      final gitHash = item['oid'] as String?;
      final hash = lfsHash ?? gitHash;
      if (hash == null ||
          !RegExp(r'^[0-9a-f]{40,64}$').hasMatch(hash.toLowerCase())) {
        throw ModelDownloadException(
          'The model server did not list a checksum for $relative, so it cannot be checked. Try again later.',
          resumable: false,
        );
      }
      final destination = source.destination.isEmpty
          ? relative
          : '${source.destination}/$relative';
      byRelative[relative] = _PackFile(
        repoId: source.repoId,
        revision: source.revision,
        sourcePath: fullPath,
        path: _safeRelativePath(destination),
        size: (item['size'] as num?)?.toInt() ?? 0,
        hash: hash.toLowerCase(),
        isLfs: lfsHash != null,
      );
    }
    final wanted = source.files;
    if (wanted != null) {
      final missing = wanted.where((file) => !byRelative.containsKey(file));
      if (missing.isNotEmpty) {
        throw ModelDownloadException(
          'The model server is missing ${missing.first}. Try again later or update the app.',
          resumable: false,
        );
      }
    }
    return byRelative.values.toList(growable: false);
  }

  Uri? _nextPage(String? link) {
    if (link == null) return null;
    final match = RegExp(r'<([^>]+)>;\s*rel="next"').firstMatch(link);
    if (match == null) return null;
    return _huggingFaceBaseUri.resolve(match.group(1)!);
  }

  Future<T> _withRetries<T>(
    Future<T> Function() operation, {
    required ModelDownloadCancelToken cancelToken,
    required _ProgressReporter reporter,
  }) async {
    var attempt = 0;
    while (true) {
      cancelToken.throwIfCanceled();
      try {
        return await operation();
      } on ModelDownloadCanceledException {
        rethrow;
      } on ModelDownloadException {
        rethrow;
      } catch (error) {
        if (cancelToken.isCanceled) {
          throw const ModelDownloadCanceledException();
        }
        if (!_isRetryable(error)) throw _friendlyDownloadError(error);
        attempt += 1;
        if (attempt >= _maxDownloadAttempts) {
          throw _friendlyDownloadError(error);
        }
        final wait = _retryDelay(error, attempt);
        await _waitToRetry(
          wait,
          cancelToken,
          (seconds) => reporter.update(
            DownloadProgress(
              receivedBytes: 0,
              totalBytes: 0,
              filesDone: 0,
              filesTotal: 0,
              status: DownloadStatus.waitingToRetry,
              retryInSeconds: seconds,
            ),
            force: true,
          ),
        );
      }
    }
  }

  /// Waits before a retry and reports the seconds left once a second, so
  /// "Trying again in N s" counts down instead of standing still.
  Future<void> _waitToRetry(
    Duration wait,
    ModelDownloadCancelToken cancelToken,
    void Function(int seconds) show,
  ) async {
    var left = wait;
    while (left > Duration.zero) {
      show((left.inMilliseconds / 1000).ceil());
      final step = left < const Duration(seconds: 1)
          ? left
          : const Duration(seconds: 1);
      await cancelToken.wait(step);
      left -= step;
    }
  }

  Duration _retryDelay(Object error, int attempt) {
    if (error is _RetryableDownloadError && error.retryAfter != null) {
      final after = error.retryAfter!;
      return after > _maxRetryWait ? _maxRetryWait : after;
    }
    final scaled = _downloadRetryDelay * math.pow(2, attempt - 1).toInt();
    return scaled > _maxRetryWait ? _maxRetryWait : scaled;
  }

  Duration? _retryAfter(HttpClientResponse response) {
    final raw = response.headers.value('retry-after')?.trim();
    if (raw == null || raw.isEmpty) return null;
    final seconds = int.tryParse(raw);
    if (seconds != null) return Duration(seconds: math.max(0, seconds));
    try {
      final date = HttpDate.parse(raw);
      final wait = date.difference(DateTime.now());
      return wait.isNegative ? Duration.zero : wait;
    } catch (_) {
      return null;
    }
  }

  bool _isRetryable(Object error) {
    if (error is _RetryableDownloadError) return true;
    if (error is _HttpDownloadError) return false;
    if (error is FileSystemException) return false;
    return error is SocketException ||
        error is HttpException ||
        error is HandshakeException ||
        error is TlsException ||
        error is TimeoutException;
  }

  static bool _isRetryableStatus(int statusCode) {
    return statusCode == HttpStatus.requestTimeout ||
        statusCode == 425 ||
        statusCode == HttpStatus.tooManyRequests ||
        statusCode >= 500;
  }

  ModelDownloadException _friendlyDownloadError(Object error) {
    if (error is ModelDownloadException) return error;
    if (error is FileSystemException) {
      final code = error.osError?.errorCode;
      if (code == 28) {
        return const ModelDownloadException(
          'This phone ran out of space during the download. Free up space, then tap Download again to continue.',
        );
      }
      return const ModelDownloadException(
        'The model file could not be saved on this phone. Free up space, then tap Download again.',
      );
    }
    if (error is _HttpDownloadError) {
      return ModelDownloadException(
        'The model server refused the download (HTTP ${error.statusCode}). Try again later or update the app.',
        resumable: error.statusCode != HttpStatus.notFound,
      );
    }
    if (error is _RetryableDownloadError) {
      final status = error.statusCode;
      if (status == HttpStatus.tooManyRequests) {
        return const ModelDownloadException(
          'The model server is busy. Wait a few minutes, then tap Download again to continue.',
        );
      }
      if (status != null) {
        return ModelDownloadException(
          'The model server had a problem (HTTP $status). Tap Download again to continue.',
        );
      }
      return const ModelDownloadException(
        'The download kept failing. Check the connection, then tap Download again to continue.',
      );
    }
    if (error is HandshakeException || error is TlsException) {
      return const ModelDownloadException(
        'A secure connection to the model server could not be made. Check the network, then tap Download again.',
      );
    }
    if (error is TimeoutException) {
      return const ModelDownloadException(
        'The download stalled. Check the connection, then tap Download again to continue.',
      );
    }
    if (error is SocketException &&
        error.message.toLowerCase().contains('host lookup')) {
      return const ModelDownloadException(
        'No internet connection. Connect, then tap Download again to continue.',
      );
    }
    return const ModelDownloadException(
      'The connection dropped. Tap Download again to continue where it stopped.',
    );
  }

  Uri _huggingFaceUri(String path, [Map<String, String>? queryParameters]) {
    final basePath = _huggingFaceBaseUri.path;
    final normalizedBase = basePath == '/' || basePath.isEmpty
        ? ''
        : basePath.replaceFirst(RegExp(r'/+$'), '');
    final normalizedPath = path.replaceFirst(RegExp(r'^/+'), '');
    return _huggingFaceBaseUri.replace(
      path: '$normalizedBase/$normalizedPath',
      queryParameters: queryParameters,
    );
  }

  /// Drops files left over from an older pack layout so they never end up
  /// in the installed folder.
  Future<void> _pruneStaging(Directory staging, List<_PackFile> files) async {
    final keep = <String>{
      _stagingStateName,
      for (final file in files) ...[
        file.path,
        '$_partsFolder/${file.hash}.part',
      ],
    };
    await for (final entity in staging.list(recursive: true)) {
      if (entity is! File) continue;
      final relative = entity.path.substring(staging.path.length + 1);
      if (!keep.contains(relative)) {
        await _deleteIfExists(entity);
      }
    }
  }

  File _partFile(Directory staging, _PackFile file) =>
      File('${staging.path}/$_partsFolder/${file.hash}.part');

  /// Never write outside the pack folder, whatever path the server lists.
  static bool _isSafeRelativePath(String path) {
    if (path.isEmpty || path.startsWith('/') || path.contains('\\')) {
      return false;
    }
    return !path.split('/').any((part) => part == '..' || part == '.');
  }

  String _safeRelativePath(String path) {
    final parts = path
        .split('/')
        .where((part) => part.isNotEmpty && part != '.' && part != '..')
        .toList(growable: false);
    if (parts.isEmpty) {
      throw ModelDownloadException(
        'The model server listed an invalid file path: "$path".',
        resumable: false,
      );
    }
    return parts.join('/');
  }

  Future<bool> _isInstalledModelValid(LocalModel model, String path) async {
    if (path.isEmpty) return false;
    if (await FileSystemEntity.type(path) != FileSystemEntityType.directory) {
      return false;
    }
    final manifest = File('$path/$_manifestName');
    if (!await manifest.exists()) return false;
    try {
      final decoded =
          jsonDecode(await manifest.readAsString()) as Map<String, Object?>;
      if (decoded['id'] != model.id) return false;
      final files = decoded['files'];
      if (files is! List || files.isEmpty) return false;
      final primaryRepo = model.repoId;
      final snapshot = model.snapshotPath;
      for (final item in files) {
        if (item is! Map) return false;
        final repo = item['repoId'] as String? ?? primaryRepo;
        if (snapshot != null && snapshot.isNotEmpty && repo == primaryRepo) {
          final sourcePath = item['sourcePath'] as String?;
          if (sourcePath == null || !sourcePath.startsWith('$snapshot/')) {
            return false;
          }
        }
        final relativePath = item['path'] as String?;
        final expectedSize = (item['size'] as num?)?.toInt() ?? 0;
        if (relativePath == null || relativePath.isEmpty) return false;
        final file = File('$path/${_safeRelativePath(relativePath)}');
        if (!await file.exists()) return false;
        if (expectedSize > 0 && await file.length() != expectedSize) {
          return false;
        }
      }
      for (final required in model.requiredFiles) {
        if (!await File('$path/$required').exists()) return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<LocalModel?> _discoverInstalledModel(
    LocalModel catalogModel,
    Directory modelRoot,
  ) async {
    final path = '${modelRoot.path}/${catalogModel.id}';
    if (!await _isInstalledModelValid(catalogModel, path)) return null;
    return catalogModel.copyWith(
      state: ModelInstallState.installed,
      localPath: path,
      progress: 1,
      installedBytes: await _directoryBytes(path),
      installedFiles: await _installedFileCount(path),
    );
  }

  /// An installed folder that no longer checks out (a file went missing, or
  /// the pack gained a file in an app update) becomes an unfinished
  /// download, so only the missing or changed files are fetched again.
  Future<void> _demoteBrokenInstall(LocalModel model, Directory root) async {
    if (_activeDownloads.contains(model.id)) return;
    final target = Directory('${root.path}/${model.id}');
    if (!await target.exists()) return;
    final staging = Directory('${target.path}.download');
    final manifest = File('${target.path}/$_manifestName');
    var sameModel = false;
    if (await manifest.exists()) {
      try {
        final decoded = jsonDecode(await manifest.readAsString());
        sameModel = decoded is Map && decoded['id'] == model.id;
      } catch (_) {}
    }
    try {
      if (sameModel && !await staging.exists()) {
        await manifest.delete();
        await target.rename(staging.path);
        await File('${staging.path}/$_repairMarkerName').writeAsString('');
      } else {
        await target.delete(recursive: true);
      }
    } catch (_) {
      // Leave it; the next load tries again.
    }
  }

  Future<int> _stagingBytes(LocalModel model, Directory root) async {
    final staging = Directory('${root.path}/${model.id}.download');
    if (!await staging.exists()) return 0;
    return _directoryBytes(staging.path);
  }

  Future<void> _sweepUnknownOnce(Directory root) async {
    if (_didSweep) return;
    _didSweep = true;
    final known = {for (final model in catalog) model.id};
    try {
      await for (final entity in root.list()) {
        final name = entity.path.split('/').last;
        final id = name.endsWith('.download')
            ? name.substring(0, name.length - '.download'.length)
            : name;
        if (known.contains(id) && entity is Directory) continue;
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<int> _directoryBytes(String path) async {
    final type = await FileSystemEntity.type(path);
    if (type == FileSystemEntityType.file) return File(path).length();
    if (type != FileSystemEntityType.directory) return 0;
    var total = 0;
    try {
      await for (final entity in Directory(path).list(recursive: true)) {
        if (entity is File) total += await entity.length();
      }
    } catch (_) {}
    return total;
  }

  Future<int> _installedFileCount(String path) async {
    var total = 0;
    await for (final entity in Directory(path).list(recursive: true)) {
      if (entity is File && !entity.path.endsWith('/$_manifestName')) {
        total += 1;
      }
    }
    return total;
  }

  Future<Directory> _modelDirectory() async {
    final cached = _resolvedDirectory;
    if (cached != null) return cached;
    final override = _modelDirectoryOverride;
    if (override != null) {
      if (!await override.exists()) await override.create(recursive: true);
      return _resolvedDirectory = override;
    }
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/models');
    // Packs used to live in Documents, which iOS copies into iCloud backups.
    try {
      final documents = await getApplicationDocumentsDirectory();
      final legacy = Directory('${documents.path}/models');
      if (await legacy.exists()) {
        if (!await dir.exists()) {
          await dir.parent.create(recursive: true);
          await legacy.rename(dir.path);
        } else {
          await for (final entity in legacy.list()) {
            final name = entity.path.split('/').last;
            final destination = '${dir.path}/$name';
            if (await FileSystemEntity.type(destination) ==
                FileSystemEntityType.notFound) {
              await entity.rename(destination);
            }
          }
          await legacy.delete(recursive: true);
        }
      }
    } catch (_) {
      // A failed move leaves the old folder; the packs show as missing and
      // can be downloaded again, which is safe.
    }
    if (!await dir.exists()) await dir.create(recursive: true);
    await _excludeFromBackup?.call(dir.path);
    return _resolvedDirectory = dir;
  }

  static Future<int> _length(File file) async {
    try {
      return await file.exists() ? await file.length() : 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  static Future<void> _drain(HttpClientResponse response) async {
    try {
      await response.drain<void>().timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  static Future<String> _hashFile(String path, _PackFile file) {
    final isLfs = file.isLfs;
    final size = file.size;
    return Isolate.run(() => _hashFileInIsolate(path, isLfs, size));
  }
}

Future<String> _hashFileInIsolate(
  String path,
  bool sha256Hash,
  int size,
) async {
  final output = _DigestSink();
  final input = (sha256Hash ? sha256 : sha1).startChunkedConversion(output);
  if (!sha256Hash) {
    // Git stores small files as blobs; their id is the SHA-1 of a header
    // plus the content.
    input.add(utf8.encode('blob $size\u0000'));
  }
  await for (final chunk in File(path).openRead()) {
    input.add(chunk);
  }
  input.close();
  return output.value.toString();
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

String formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var size = bytes.toDouble();
  var unit = 0;
  while (size >= 1000 && unit < units.length - 1) {
    size /= 1000;
    unit += 1;
  }
  final decimals = unit == 0 || size >= 10 ? 0 : 1;
  return '${size.toStringAsFixed(decimals)} ${units[unit]}';
}

class _PackFile {
  const _PackFile({
    required this.repoId,
    required this.revision,
    required this.sourcePath,
    required this.path,
    required this.size,
    required this.hash,
    required this.isLfs,
  });

  final String repoId;
  final String revision;
  final String sourcePath;
  final String path;
  final int size;
  final String hash;
  final bool isLfs;
}

/// What a staging folder already has: files whose hash was checked and the
/// ETag each partial file was started from.
class _StagingState {
  _StagingState(this._file, this.sourcesKey, this.verified, this.etags);

  final File _file;
  final String sourcesKey;
  final Map<String, String> verified;
  final Map<String, String> etags;

  static Future<_StagingState> load(
    Directory staging,
    String sourcesKey,
  ) async {
    final file = File('${staging.path}/${ModelStore._stagingStateName}');
    final verified = <String, String>{};
    final etags = <String, String>{};
    try {
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        // Hashes recorded for different sources are not trusted; the files
        // are checked again instead.
        if (decoded is Map && decoded['sourcesKey'] == sourcesKey) {
          final savedVerified = decoded['verified'];
          if (savedVerified is Map) {
            savedVerified.forEach((key, value) {
              if (key is String && value is String) verified[key] = value;
            });
          }
          final savedEtags = decoded['etags'];
          if (savedEtags is Map) {
            savedEtags.forEach((key, value) {
              if (key is String && value is String) etags[key] = value;
            });
          }
        }
      }
    } catch (_) {}
    return _StagingState(file, sourcesKey, verified, etags);
  }

  Future<void> save() async {
    await _file.writeAsString(
      jsonEncode({
        'sourcesKey': sourcesKey,
        'verified': verified,
        'etags': etags,
      }),
    );
  }

  Future<void> delete() async {
    try {
      if (await _file.exists()) await _file.delete();
    } catch (_) {}
  }
}

/// Limits progress updates to about four a second and never lets the
/// reported byte count go backwards, so the bar does not jump on a retry.
class _ProgressReporter {
  _ProgressReporter(this._onProgress);

  final void Function(DownloadProgress progress) _onProgress;
  final _clock = Stopwatch()..start();
  var _lastEmit = -1000;
  var _maxReceived = 0;
  var _closed = false;

  void update(DownloadProgress progress, {bool force = false}) {
    if (_closed) return;
    final now = _clock.elapsedMilliseconds;
    if (!force && now - _lastEmit < 250) return;
    _lastEmit = now;
    if (progress.totalBytes > 0) {
      _maxReceived = math.max(_maxReceived, progress.receivedBytes);
    }
    _onProgress(
      DownloadProgress(
        receivedBytes: progress.totalBytes > 0
            ? _maxReceived
            : progress.receivedBytes,
        totalBytes: progress.totalBytes,
        filesDone: progress.filesDone,
        filesTotal: progress.filesTotal,
        status: progress.status,
        retryInSeconds: progress.retryInSeconds,
      ),
    );
  }

  void close() => _closed = true;
}

class _RetryableDownloadError implements Exception {
  const _RetryableDownloadError(
    this.message, {
    this.retryAfter,
    this.statusCode,
  });

  final String message;
  final Duration? retryAfter;
  final int? statusCode;

  @override
  String toString() => message;
}

class _HttpDownloadError implements Exception {
  const _HttpDownloadError(this.statusCode);

  final int statusCode;

  @override
  String toString() => 'HTTP $statusCode';
}

class ModelDownloadCancelToken {
  bool _isCanceled = false;
  final List<void Function()> _callbacks = [];
  Completer<void>? _waiter;

  bool get isCanceled => _isCanceled;

  void cancel() {
    if (_isCanceled) return;
    _isCanceled = true;
    for (final callback in List<void Function()>.from(_callbacks)) {
      callback();
    }
    _callbacks.clear();
    final waiter = _waiter;
    if (waiter != null && !waiter.isCompleted) waiter.complete();
  }

  void onCancel(void Function() callback) {
    if (_isCanceled) {
      callback();
    } else {
      _callbacks.add(callback);
    }
  }

  /// Waits [duration] or until canceled, whichever comes first.
  Future<void> wait(Duration duration) async {
    if (duration <= Duration.zero) {
      throwIfCanceled();
      return;
    }
    final waiter = Completer<void>();
    _waiter = waiter;
    final timer = Timer(duration, () {
      if (!waiter.isCompleted) waiter.complete();
    });
    await waiter.future;
    timer.cancel();
    _waiter = null;
    throwIfCanceled();
  }

  void throwIfCanceled() {
    if (_isCanceled) throw const ModelDownloadCanceledException();
  }
}

class ModelDownloadCanceledException implements Exception {
  const ModelDownloadCanceledException();

  @override
  String toString() => 'Model download canceled.';
}
