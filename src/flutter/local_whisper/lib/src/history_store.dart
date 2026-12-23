// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// Serializes async operations that read-modify-write the same underlying
/// storage so overlapping calls (e.g. two quick deletes, or a delete racing
/// a save) apply in order instead of one clobbering the other's result.
class _WriteQueue {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }
}

/// Decodes a JSON list, parsing each entry independently so one malformed
/// record doesn't discard every other valid record in the same list.
List<T> _decodeListLenient<T>(
  String raw,
  T Function(Map<String, Object?> json) fromJson,
) {
  final decoded = jsonDecode(raw) as List<dynamic>;
  final results = <T>[];
  for (final item in decoded) {
    if (item is! Map) continue;
    try {
      results.add(fromJson(Map<String, Object?>.from(item)));
    } catch (_) {
      // Skip only this malformed record; keep the rest of the list intact.
    }
  }
  return results;
}

/// Settings, modes and model state live in preferences. Transcripts live in
/// a file in the app's private support folder instead, because preferences
/// are included in iCloud and Google backups and transcripts must stay on
/// this device.
class HistoryStore {
  HistoryStore({
    Directory? directory,
    Future<void> Function(String path)? excludeFromBackup,
  }) : _directoryOverride = directory,
       _excludeFromBackup = excludeFromBackup;

  static const _legacyHistoryKey = 'history.v1';
  static const _settingsKey = 'settings.v1';
  static const _modesKey = 'modes.v1';
  static const _modelsKey = 'models.v1';
  static const _onboardingKey = 'onboarding.v1';
  static const _preloadKey = 'preload.inProgress.v1';
  static const _historyFileName = 'history.json';

  /// Oldest entries beyond this are dropped; the History tab says so.
  static const maxEntries = 500;

  final Directory? _directoryOverride;
  final Future<void> Function(String path)? _excludeFromBackup;
  final _queue = _WriteQueue();
  File? _historyFile;

  Future<File> _file() async {
    final cached = _historyFile;
    if (cached != null) return cached;
    final directory =
        _directoryOverride ?? await getApplicationSupportDirectory();
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    final file = File('${directory.path}/$_historyFileName');
    _historyFile = file;
    return file;
  }

  Future<List<TranscriptEntry>> _readHistoryFile() async {
    final file = await _file();
    if (await file.exists()) {
      final raw = await file.readAsString();
      if (raw.isEmpty) return const [];
      try {
        return _decodeListLenient(raw, TranscriptEntry.fromJson);
      } catch (_) {
        return const [];
      }
    }
    // One-time move out of preferences for installs from before the file.
    final prefs = await SharedPreferences.getInstance();
    final legacy = prefs.getString(_legacyHistoryKey);
    if (legacy == null || legacy.isEmpty) return const [];
    List<TranscriptEntry> entries;
    try {
      entries = _decodeListLenient(legacy, TranscriptEntry.fromJson);
    } catch (_) {
      entries = const [];
    }
    await _writeHistoryFile(entries);
    await prefs.remove(_legacyHistoryKey);
    return entries;
  }

  Future<void> _writeHistoryFile(List<TranscriptEntry> entries) async {
    final file = await _file();
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode(entries.map((entry) => entry.toJson()).toList()),
      flush: true,
    );
    await temp.rename(file.path);
    await _excludeFromBackup?.call(file.path);
  }

  /// The saved transcripts, newest first. A file written with more entries
  /// (an older version, or the move out of preferences) shows only the
  /// latest [maxEntries], as the History tab promises.
  Future<List<TranscriptEntry>> loadHistory() {
    return _queue.run(
      () async =>
          (await _readHistoryFile()).take(maxEntries).toList(growable: false),
    );
  }

  Future<void> saveHistory(List<TranscriptEntry> entries) {
    return _queue.run(
      () => _writeHistoryFile(entries.take(maxEntries).toList()),
    );
  }

  Future<void> deleteHistoryEntry(String id) {
    return _queue.run(() async {
      final entries = await _readHistoryFile();
      final filtered = entries
          .where((entry) => entry.id != id)
          .toList(growable: false);
      await _writeHistoryFile(filtered);
    });
  }

  Future<void> clearHistory() {
    return _queue.run(() async {
      final file = await _file();
      if (await file.exists()) await file.delete();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_legacyHistoryKey);
    });
  }

  static String exportMarkdown(List<TranscriptEntry> entries) {
    final buffer = StringBuffer()
      ..writeln('# Local Whisper History')
      ..writeln();
    if (entries.isEmpty) {
      buffer.writeln('No local transcriptions exported.');
      return buffer.toString().trimRight();
    }

    for (final entry in entries) {
      buffer
        ..writeln('## ${_exportDate(entry.createdAt)}')
        ..writeln()
        ..writeln('- Mode: ${entry.modeName}')
        ..writeln(
          '- Language: ${TranscriptionLanguage.displayName(entry.localeId)}',
        )
        ..writeln('- Duration: ${entry.duration.toStringAsFixed(1)}s')
        ..writeln('- Transcribed by: ${entry.sourceLabel}')
        ..writeln()
        ..writeln('### Final')
        ..writeln()
        ..writeln(entry.finalText.trim())
        ..writeln()
        ..writeln('### Raw')
        ..writeln()
        ..writeln(entry.rawText.trim())
        ..writeln();
    }
    return buffer.toString().trimRight();
  }

  static String _exportDate(DateTime value) {
    final utc = value.toUtc();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${utc.year}-${two(utc.month)}-${two(utc.day)} '
        '${two(utc.hour)}:${two(utc.minute)} UTC';
  }

  Future<AppSettings> loadSettings() {
    return _queue.run(() async {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_settingsKey);
      if (raw == null || raw.isEmpty) return const AppSettings();
      try {
        return AppSettings.fromJson(jsonDecode(raw) as Map<String, Object?>);
      } catch (_) {
        return const AppSettings();
      }
    });
  }

  Future<void> saveSettings(AppSettings settings) {
    return _queue.run(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_settingsKey, jsonEncode(settings.toJson()));
    });
  }

  /// The model being preloaded when the app last stopped. A native model
  /// that crashes while loading would otherwise crash every launch.
  Future<String?> loadPendingPreload() {
    return _queue.run(() async {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_preloadKey);
    });
  }

  Future<void> savePendingPreload(String? modelId) {
    return _queue.run(() async {
      final prefs = await SharedPreferences.getInstance();
      if (modelId == null) {
        await prefs.remove(_preloadKey);
      } else {
        await prefs.setString(_preloadKey, modelId);
      }
    });
  }

  Future<bool> loadOnboardingComplete() {
    return _queue.run(() async {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_onboardingKey) ?? false;
    });
  }

  Future<void> saveOnboardingComplete(bool complete) {
    return _queue.run(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_onboardingKey, complete);
    });
  }

  Future<List<DictationMode>> loadModes() {
    return _queue.run(() async {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_modesKey);
      if (raw == null || raw.isEmpty) return DictationMode.defaults;
      try {
        final custom = _decodeListLenient(raw, DictationMode.fromJson);
        return custom.isEmpty ? DictationMode.defaults : custom;
      } catch (_) {
        return DictationMode.defaults;
      }
    });
  }

  Future<void> saveModes(List<DictationMode> modes) {
    return _queue.run(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _modesKey,
        jsonEncode(modes.map((mode) => mode.toJson()).toList()),
      );
    });
  }

  Future<Map<String, LocalModel>> loadModelState() {
    return _queue.run(() async {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_modelsKey);
      if (raw == null || raw.isEmpty) return const {};
      try {
        final models = _decodeListLenient(raw, LocalModel.fromJson);
        return {for (final model in models) model.id: model};
      } catch (_) {
        return const {};
      }
    });
  }

  Future<void> saveModelState(List<LocalModel> models) {
    return _queue.run(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _modelsKey,
        jsonEncode(models.map((model) => model.toJson()).toList()),
      );
    });
  }

  /// Merges one model's state into whatever is currently persisted, instead
  /// of overwriting the whole blob from a snapshot that may have gone stale
  /// during a long download.
  Future<void> updateModelState(LocalModel model) {
    return _queue.run(() async {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_modelsKey);
      final current = <String, LocalModel>{};
      if (raw != null && raw.isNotEmpty) {
        try {
          for (final saved in _decodeListLenient(raw, LocalModel.fromJson)) {
            current[saved.id] = saved;
          }
        } catch (_) {
          // Corrupt blob: keep just this model's state.
        }
      }
      current[model.id] = model;
      await prefs.setString(
        _modelsKey,
        jsonEncode(current.values.map((m) => m.toJson()).toList()),
      );
    });
  }
}
