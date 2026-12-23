// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_whisper_flutter/src/app.dart';
import 'package:local_whisper_flutter/src/model_store.dart';
import 'package:local_whisper_flutter/src/models.dart';
import 'package:local_whisper_flutter/src/setup_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _speechChannel = MethodChannel('local_whisper/speech');
const _levelsChannel = EventChannel('local_whisper/levels');
const _setupChannel = MethodChannel('local_whisper/setup');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String installedModelPath;
  late Map<String, Object?>? startPayload;
  var permissionsGranted = true;
  var openedSettings = false;
  var keyboardSeen = false;
  var stopTranscript = 'um hello comma this is local whisper period';
  var stopDuration = 2.2;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('local-whisper-widget-');
    installedModelPath = await _createInstalledWhisperKitModel(tempDir);
    startPayload = null;
    permissionsGranted = true;
    openedSettings = false;
    keyboardSeen = false;
    stopTranscript = 'um hello comma this is local whisper period';
    stopDuration = 2.2;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_speechChannel, (call) async {
          switch (call.method) {
            case 'status':
              final args = Map<Object?, Object?>.from(
                call.arguments as Map<Object?, Object?>? ?? const {},
              );
              return {
                'permissionsGranted': permissionsGranted,
                'onDeviceAvailable': true,
                'recognitionAvailable': true,
                'localeId': args['locale'] ?? 'en-US',
                'message': permissionsGranted
                    ? 'Local Whisper is ready.'
                    : 'Microphone permission is not granted yet.',
              };
            case 'requestPermissions':
              return permissionsGranted;
            case 'start':
              startPayload = Map<String, Object?>.from(
                call.arguments as Map<Object?, Object?>,
              );
              return null;
            case 'stop':
              // Stopping only returns the audio file; text comes from a
              // separate transcription call so a failure can be retried.
              return {
                'audioPath': '${tempDir.path}/recording.wav',
                'duration': stopDuration,
                'localeId': startPayload?['locale'] ?? 'en-US',
              };
            case 'transcribeFile':
              return {
                'transcript': stopTranscript,
                'rawTranscript': stopTranscript,
                'localeId': startPayload?['locale'] ?? 'en-US',
                'onDevice': true,
                'engine': 'WhisperKit',
              };
            case 'cancel':
            case 'cancelTranscription':
            case 'prepareModel':
            case 'releaseModel':
              return null;
          }
          throw PlatformException(code: 'missing', message: call.method);
        });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_setupChannel, (call) async {
          switch (call.method) {
            case 'openKeyboardSettings':
              openedSettings = true;
              return true;
            case 'openAppSettings':
              openedSettings = true;
              return true;
            case 'keyboardStatus':
              return {
                'keyboardSeen': keyboardSeen,
                'message': keyboardSeen
                    ? 'Local Whisper Keyboard was opened and verified.'
                    : 'Keyboard has not been verified yet. Add it in Settings, switch to it in the practice field, then tap Verify on the keyboard.',
              };
            case 'markKeyboardSeen':
              keyboardSeen = true;
              return null;
            // Both native bridges report a finished copy with true; a
            // platform error is now shown instead of retried on the plain
            // clipboard.
            case 'copyText':
              return true;
          }
          throw PlatformException(code: 'missing', message: call.method);
        });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          _levelsChannel,
          MockStreamHandler.inline(
            onListen: (_, events) {
              events.success(0.32);
            },
          ),
        );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') return null;
          if (call.method == 'Clipboard.getData') return {'text': ''};
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_speechChannel, null)
      ..setMockMethodCallHandler(_setupChannel, null)
      ..setMockMethodCallHandler(SystemChannels.platform, null)
      ..setMockStreamHandler(_levelsChannel, null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('all primary tabs render and expose their core controls', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      storage: tempDir,
      installedModelPath: installedModelPath,
      onboardingComplete: true,
    );

    expect(find.text('Local Whisper'), findsOneWidget);
    expect(find.text('Start talking'), findsOneWidget);
    expect(find.text('Private by default'), findsOneWidget);

    await tester.tap(find.text('History'));
    await _settle(tester);
    expect(find.text('History'), findsWidgets);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('No recordings yet'), findsOneWidget);

    await tester.tap(find.text('Modes'));
    await _settle(tester);
    expect(find.byTooltip('Add mode'), findsOneWidget);
    expect(find.text('Clean Dictation'), findsOneWidget);
    expect(find.text('Message'), findsOneWidget);
    expect(find.text('Notes'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Prompt'), 160);
    expect(find.text('Prompt'), findsOneWidget);

    await tester.tap(find.text('Models'));
    await _settle(tester);
    expect(find.text('Installed'), findsOneWidget);
    expect(find.text('Storage'), findsOneWidget);
    expect(find.text('Recorder'), findsOneWidget);
    // Only packs that run on this platform are listed (the host test runs
    // the iPhone list).
    expect(find.text('Qwen3-ASR 0.6B'), findsNothing);
    expect(find.text('Kokoro-82M TTS'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('WhisperKit Large v3 Turbo'),
      240,
    );
    expect(find.text('WhisperKit Large v3 Turbo'), findsOneWidget);
    expect(
      find.bySemanticsLabel('WhisperKit Large v3 Turbo selected'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Remove WhisperKit Large v3 Turbo'),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(find.text('Apple SpeechTranscriber'), 240);
    expect(
      find.bySemanticsLabel('Download Apple SpeechTranscriber'),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(find.text('Remote server'), 240);
    expect(find.bySemanticsLabel('Remote server settings'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Local Cleanup Engine'), 240);
    expect(find.text('Local Cleanup Engine'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await _settle(tester);
    expect(find.text('Setup guide'), findsOneWidget);
    expect(find.text('Privacy'), findsOneWidget);
    expect(find.byTooltip('Refresh status'), findsOneWidget);
    expect(find.text('Transcription language'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Recording limits'), 160);
    expect(find.text('Recording limits'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Auto-copy result'), -160);
    expect(find.text('Auto-copy result'), findsOneWidget);
    expect(find.text('Smart punctuation cleanup'), findsOneWidget);
    expect(find.text('Remove filler words'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Keyboard'), 180);
    // The iPhone keyboard runs without Full Access and cannot read app
    // settings, so its toggles only appear on Android.
    expect(find.text('Keyboard haptics'), findsNothing);
    expect(find.textContaining('works without Full Access'), findsOneWidget);
  });

  testWidgets('first launch shows onboarding and persists completion', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      storage: tempDir,
      installedModelPath: installedModelPath,
    );

    expect(find.text('Set up Local Whisper'), findsOneWidget);
    expect(find.text('Private voice, ready everywhere.'), findsOneWidget);

    await tester.tap(find.text('Start setup'));
    await _settle(tester);
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    await tester.tap(find.text('Use without keyboard'));
    await _settle(tester);
    expect(find.text('Start talking'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpApp(
      tester,
      storage: tempDir,
      installedModelPath: installedModelPath,
      resetPreferences: false,
    );
    expect(find.text('Set up Local Whisper'), findsNothing);
    expect(find.text('Start talking'), findsOneWidget);
  });

  testWidgets('settings can replay setup and open keyboard settings', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      storage: tempDir,
      installedModelPath: installedModelPath,
      onboardingComplete: true,
    );

    await tester.tap(find.text('Settings'));
    await _settle(tester);
    await tester.tap(find.text('Run setup again'));
    await _settle(tester);

    expect(find.text('Set up Local Whisper'), findsOneWidget);
    await tester.tap(find.text('Start setup'));
    await _settle(tester);
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    expect(find.text('Enable Local Whisper Keyboard'), findsOneWidget);

    await tester.tap(find.text('Open Settings'));
    await _settle(tester);
    expect(openedSettings, isTrue);
    expect(
      find.textContaining('Keyboard has not been verified yet.'),
      findsAtLeastNWidgets(1),
    );
  });

  testWidgets('model choices open inline during setup', (tester) async {
    await _pumpApp(tester, storage: tempDir, installedModelPath: null);

    await tester.tap(find.text('Start setup'));
    await _settle(tester);
    expect(find.text('Install a model pack'), findsOneWidget);

    await tester.tap(find.text('More choices'));
    await _settle(tester);

    expect(find.text('Model packs'), findsOneWidget);
    expect(find.text('Apple SpeechTranscriber'), findsOneWidget);
    expect(find.text('Remote server'), findsOneWidget);
    expect(find.text('WhisperKit Large v3 Turbo'), findsWidgets);
    expect(find.text('Set up Local Whisper'), findsOneWidget);
  });

  testWidgets('keyboard verification updates onboarding state', (tester) async {
    await _pumpApp(
      tester,
      storage: tempDir,
      installedModelPath: installedModelPath,
    );

    await tester.tap(find.text('Start setup'));
    await _settle(tester);
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    expect(find.text('Waiting for keyboard'), findsOneWidget);

    await tester.enterText(find.byType(TextField), keyboardVerificationToken);
    await _settle(tester);

    expect(find.text('Keyboard verified'), findsOneWidget);
    expect(
      find.text('Local Whisper Keyboard was opened and verified.'),
      findsOneWidget,
    );
  });

  testWidgets('recording uses the installed model folder and saves history', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      storage: tempDir,
      installedModelPath: installedModelPath,
      onboardingComplete: true,
    );

    await tester.tap(find.widgetWithIcon(FilledButton, Icons.mic_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Listening'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(startPayload?['model'], 'whisperkit_large_v3_turbo');
    expect(startPayload?['modelPath'], installedModelPath);
    expect(startPayload?['locale'], 'en-US');

    await tester.tap(find.widgetWithIcon(FilledButton, Icons.stop_rounded));
    // History is written to a real file, so give real time for the write.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Ready'), findsWidgets);
    expect(find.text('Hello, this is local whisper.'), findsOneWidget);
    expect(find.byTooltip('Copy'), findsOneWidget);

    await tester.tap(find.text('History'));
    await _settle(tester);
    expect(find.text('Clean Dictation'), findsWidgets);
    expect(find.text('Hello, this is local whisper.'), findsOneWidget);
    expect(find.byTooltip('Re-polish'), findsOneWidget);
  });

  testWidgets('short and empty recordings show actionable errors', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      storage: tempDir,
      installedModelPath: installedModelPath,
      onboardingComplete: true,
    );

    stopDuration = 0.1;
    await tester.tap(find.widgetWithIcon(FilledButton, Icons.mic_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.widgetWithIcon(FilledButton, Icons.stop_rounded));
    await _settle(tester);
    expect(find.text('Needs attention'), findsOneWidget);
    expect(find.textContaining('Recording was too short'), findsOneWidget);

    stopDuration = 2;
    stopTranscript = '   ';
    await tester.tap(find.widgetWithIcon(FilledButton, Icons.mic_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.widgetWithIcon(FilledButton, Icons.stop_rounded));
    await _settle(tester);
    expect(find.text('No speech was detected.'), findsOneWidget);
  });

  testWidgets('custom modes can be selected and used', (tester) async {
    await _pumpApp(
      tester,
      storage: tempDir,
      installedModelPath: installedModelPath,
      onboardingComplete: true,
      modes: [
        ...DictationMode.defaults,
        const DictationMode(
          id: 'ship-note',
          name: 'Ship Note',
          instruction: 'Make it a crisp release note.',
        ),
      ],
    );

    await tester.tap(find.text('Modes'));
    await _settle(tester);
    await tester.scrollUntilVisible(find.text('Ship Note'), 200);
    await tester.drag(find.byType(ListView), const Offset(0, -160));
    await _settle(tester);
    expect(find.text('Ship Note'), findsOneWidget);

    await tester.tap(
      find.ancestor(
        of: find.text('Ship Note'),
        matching: find.byType(ListTile),
      ),
    );
    await _settle(tester);
    await tester.tap(find.text('Record'));
    await _settle(tester);
    expect(find.textContaining('using Ship Note'), findsOneWidget);
  });

  testWidgets('missing model turns the record action into install guidance', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      storage: tempDir,
      installedModelPath: null,
      onboardingComplete: true,
    );

    expect(find.text('Model needed'), findsWidgets);
    expect(find.text('Install model'), findsOneWidget);
    expect(find.text('Install model first'), findsOneWidget);

    await tester.tap(
      find.widgetWithIcon(FilledButton, Icons.download_for_offline_rounded),
    );
    await _settle(tester);
    expect(find.text('Models'), findsWidgets);
    await tester.scrollUntilVisible(
      find.text('WhisperKit Large v3 Turbo'),
      240,
    );
    expect(find.text('WhisperKit Large v3 Turbo'), findsWidgets);
    expect(startPayload, isNull);
  });

  testWidgets('history can be exported and cleared from the device', (
    tester,
  ) async {
    final entries = [
      TranscriptEntry(
        id: 'entry-one',
        createdAt: DateTime.utc(2026, 5, 12, 8, 30),
        rawText: 'first raw',
        finalText: 'First final.',
        modeName: 'Clean Dictation',
        localeId: 'en-US',
        duration: 1.4,
      ),
      TranscriptEntry(
        id: 'entry-two',
        createdAt: DateTime.utc(2026, 5, 12, 8, 35),
        rawText: 'second raw',
        finalText: 'Second final.',
        modeName: 'Notes',
        localeId: 'en-US',
        duration: 2.1,
      ),
    ];

    await _pumpApp(
      tester,
      storage: tempDir,
      installedModelPath: installedModelPath,
      onboardingComplete: true,
      history: entries,
    );

    await tester.tap(find.text('History'));
    await _settle(tester);

    expect(find.text('2 entries'), findsOneWidget);
    expect(find.text('First final.'), findsOneWidget);
    expect(find.text('Second final.'), findsOneWidget);

    await tester.tap(find.byTooltip('Export history'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('History exported to clipboard'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear history'));
    await _settle(tester);
    expect(find.text('Clear history?'), findsOneWidget);
    await tester.tap(find.text('Clear'));
    await _settle(tester);

    expect(find.text('No recordings yet'), findsOneWidget);
    expect(find.text('First final.'), findsNothing);
    expect(find.text('Second final.'), findsNothing);
  });

  testWidgets('single history entries can be deleted without clearing all', (
    tester,
  ) async {
    final entries = [
      TranscriptEntry(
        id: 'entry-one',
        createdAt: DateTime.utc(2026, 5, 12, 8, 30),
        rawText: 'first raw',
        finalText: 'First final.',
        modeName: 'Clean Dictation',
        localeId: 'en-US',
        duration: 1.4,
      ),
      TranscriptEntry(
        id: 'entry-two',
        createdAt: DateTime.utc(2026, 5, 12, 8, 35),
        rawText: 'second raw',
        finalText: 'Second final.',
        modeName: 'Notes',
        localeId: 'en-US',
        duration: 2.1,
      ),
    ];

    await _pumpApp(
      tester,
      storage: tempDir,
      installedModelPath: installedModelPath,
      onboardingComplete: true,
      history: entries,
    );

    await tester.tap(find.text('History'));
    await _settle(tester);
    await tester.tap(find.byTooltip('Delete transcript').first);
    await _settle(tester);
    expect(find.text('Delete transcript?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await _settle(tester);

    expect(find.text('First final.'), findsNothing);
    expect(find.text('Second final.'), findsOneWidget);
    expect(find.text('1 entry'), findsOneWidget);
  });

  testWidgets('history search distinguishes no matches from no recordings', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      storage: tempDir,
      installedModelPath: installedModelPath,
      onboardingComplete: true,
      history: [
        TranscriptEntry(
          id: 'entry-one',
          createdAt: DateTime.utc(2026, 5, 12, 8, 30),
          rawText: 'local raw',
          finalText: 'Local final.',
          modeName: 'Clean Dictation',
          localeId: 'en-US',
          duration: 1.4,
        ),
      ],
    );

    await tester.tap(find.text('History'));
    await _settle(tester);
    await tester.enterText(find.byType(TextField), 'absent');
    await _settle(tester);

    expect(find.text('No matching recordings'), findsOneWidget);
    expect(find.text('No recordings yet'), findsNothing);
  });
}

/// A bounded stand-in for `tester.pumpAndSettle()`. The Record tab's idle
/// mic button plays a looping breathing-halo animation and that tab stays
/// mounted via the app's IndexedStack, so an animation is always pending and
/// vanilla `pumpAndSettle()` never settles. History and model packs are real
/// files written with flush, so each frame also gives the real event loop
/// time to finish file reads and writes, enough for a slow CI disk.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pumpApp(
  WidgetTester tester, {
  required Directory storage,
  required String? installedModelPath,
  List<DictationMode>? modes,
  List<TranscriptEntry>? history,
  bool onboardingComplete = false,
  bool resetPreferences = true,
}) async {
  if (resetPreferences) {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({
      if (onboardingComplete) 'onboarding.v1': true,
      if (modes != null)
        'modes.v1': jsonEncode(modes.map((mode) => mode.toJson()).toList()),
      if (history != null)
        'history.v1': jsonEncode(
          history.map((entry) => entry.toJson()).toList(),
        ),
      if (installedModelPath != null)
        'models.v1': jsonEncode([
          for (final model in ModelStore.catalog)
            model.id == 'whisperkit_large_v3_turbo'
                ? model
                      .copyWith(
                        state: ModelInstallState.installed,
                        localPath: installedModelPath,
                        installedBytes: 11,
                        installedFiles: 1,
                        progress: 1,
                      )
                      .toJson()
                : model.toJson(),
        ]),
    });
  }
  await tester.pumpWidget(
    LocalWhisperApp(
      storageDirectory: storage,
      initialModes: modes,
      initialModels: [
        for (final model in ModelStore.catalog)
          model.id == 'whisperkit_large_v3_turbo' && installedModelPath != null
              ? model.copyWith(
                  state: ModelInstallState.installed,
                  localPath: installedModelPath,
                  installedBytes: 16,
                  installedFiles: 1,
                  progress: 1,
                )
              : model,
      ],
    ),
  );
  await _settle(tester);
}

Future<String> _createInstalledWhisperKitModel(Directory tempDir) async {
  // Packs live in the models folder of the app's storage directory.
  final modelDir = Directory(
    '${tempDir.path}/models/whisperkit_large_v3_turbo',
  );
  const snapshot = 'openai_whisper-large-v3-v20240930_626MB';
  final files = {
    'config.json': '{"model":"test"}',
    'MelSpectrogram.mlmodelc/coremldata.bin': 'mel',
    'AudioEncoder.mlmodelc/coremldata.bin': 'enc',
    'TextDecoder.mlmodelc/coremldata.bin': 'dec',
    'tokenizer/tokenizer.json': '{"model":{}}',
  };
  final entries = <Map<String, Object?>>[];
  for (final entry in files.entries) {
    final file = File('${modelDir.path}/${entry.key}');
    await file.parent.create(recursive: true);
    await file.writeAsString(entry.value);
    final tokenizer = entry.key.startsWith('tokenizer/');
    entries.add({
      'repoId': tokenizer
          ? 'openai/whisper-large-v3'
          : 'argmaxinc/whisperkit-coreml',
      'sourcePath': tokenizer ? entry.key : '$snapshot/${entry.key}',
      'path': entry.key,
      'size': await file.length(),
    });
  }
  await File('${modelDir.path}/local-whisper-model.json').writeAsString(
    jsonEncode({
      'id': 'whisperkit_large_v3_turbo',
      'repoId': 'argmaxinc/whisperkit-coreml',
      'files': entries,
    }),
  );
  return modelDir.path;
}
