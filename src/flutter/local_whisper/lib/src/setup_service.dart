// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import 'dart:io';

import 'package:flutter/services.dart';

const keyboardVerificationToken = '[[LOCAL_WHISPER_KEYBOARD_VERIFIED]]';

class KeyboardSetupStatus {
  const KeyboardSetupStatus({
    required this.keyboardSeen,
    required this.message,
  });

  const KeyboardSetupStatus.unknown()
    : keyboardSeen = false,
      message = _notVerifiedMessage;

  const KeyboardSetupStatus.verified()
    : keyboardSeen = true,
      message = 'Local Whisper Keyboard was opened and verified.';

  static const _notVerifiedMessage =
      'Keyboard has not been verified yet. Add it in Settings, switch to it in the practice field, then tap Verify on the keyboard.';

  final bool keyboardSeen;
  final String message;

  factory KeyboardSetupStatus.fromJson(Map<Object?, Object?> json) {
    return KeyboardSetupStatus(
      keyboardSeen: json['keyboardSeen'] == true,
      message: json['message'] as String? ?? _notVerifiedMessage,
    );
  }
}

class NetworkStatus {
  const NetworkStatus({
    required this.connected,
    required this.metered,
    required this.constrained,
  });

  const NetworkStatus.unknown()
    : connected = true,
      metered = false,
      constrained = false;

  final bool connected;

  /// Cellular data or a personal hotspot.
  final bool metered;

  /// The person turned on Low Data Mode or Data Saver.
  final bool constrained;
}

/// Thin wrapper over the app's own platform channel. Every helper that is
/// only a nicety (free space, backup flags, background time) fails quietly so
/// a missing platform feature never blocks dictation; the secret store does
/// not, because a key that silently failed to save would be worse.
class NativeSetupService {
  static const _method = MethodChannel('local_whisper/setup');

  Future<bool> openKeyboardSettings() async {
    return await _method.invokeMethod<bool>('openKeyboardSettings') ?? false;
  }

  Future<bool> openAppSettings() async {
    return await _method.invokeMethod<bool>('openAppSettings') ?? false;
  }

  Future<KeyboardSetupStatus> keyboardStatus() async {
    final value = await _method.invokeMapMethod<Object?, Object?>(
      'keyboardStatus',
    );
    return KeyboardSetupStatus.fromJson(value ?? const {});
  }

  Future<void> markKeyboardSeen() async {
    await _method.invokeMethod<void>('markKeyboardSeen');
  }

  Future<void> syncKeyboardSettings({
    required bool haptics,
    required bool quickInsert,
  }) async {
    await _method.invokeMethod<void>('syncKeyboardSettings', {
      'haptics': haptics,
      'quickInsert': quickInsert,
    });
  }

  /// The Android keyboard runs in this app and can insert the latest text.
  /// The iOS keyboard cannot read app data without Full Access, so nothing
  /// is shared there.
  Future<void> setLatestTranscript(String text) async {
    if (!Platform.isAndroid) return;
    try {
      await _method.invokeMethod<void>('setLatestTranscript', {'text': text});
    } catch (_) {}
  }

  Future<int?> freeDiskBytes(String path) async {
    try {
      final value = await _method.invokeMethod<num>('freeDiskBytes', {
        'path': path,
      });
      return value?.toInt();
    } catch (_) {
      return null;
    }
  }

  Future<NetworkStatus> networkStatus() async {
    try {
      final value = await _method.invokeMapMethod<Object?, Object?>(
        'networkStatus',
      );
      if (value == null) return const NetworkStatus.unknown();
      return NetworkStatus(
        connected: value['connected'] != false,
        metered: value['metered'] == true,
        constrained: value['constrained'] == true,
      );
    } catch (_) {
      return const NetworkStatus.unknown();
    }
  }

  Future<void> excludeFromBackup(String path) async {
    if (!Platform.isIOS) return;
    try {
      await _method.invokeMethod<void>('excludeFromBackup', {'path': path});
    } catch (_) {}
  }

  /// Copies text marked local-only (iOS) or sensitive (Android) so it does
  /// not sync to other devices or show in clipboard previews. Falls back to
  /// the plain clipboard where the platform call is unavailable. A copy the
  /// platform refused (too large for the clipboard) is reported, not retried
  /// on the plain clipboard, which would drop the sensitive marking.
  Future<void> copyText(String text) async {
    try {
      final copied = await _method.invokeMethod<bool>('copyText', {
        'text': text,
      });
      if (copied == true) return;
    } on MissingPluginException {
      // Fall through to the plain clipboard.
    }
    await Clipboard.setData(ClipboardData(text: text));
  }

  Future<int?> beginBackgroundWork(String name) async {
    if (!Platform.isIOS) return null;
    try {
      final value = await _method.invokeMethod<num>('beginBackgroundWork', {
        'name': name,
      });
      return value?.toInt();
    } catch (_) {
      return null;
    }
  }

  Future<void> endBackgroundWork(int? id) async {
    if (id == null) return;
    try {
      await _method.invokeMethod<void>('endBackgroundWork', {'id': id});
    } catch (_) {}
  }

  /// Android: starts a foreground service with a notification so a
  /// recording being transcribed survives the app going to the background.
  /// Returns a token for [endTranscriptionWork], or null where the service
  /// could not start; the work then runs without it.
  Future<int?> beginTranscriptionWork() async {
    if (!Platform.isAndroid) return null;
    try {
      final value = await _method.invokeMethod<num>('beginTranscriptionWork');
      return value?.toInt();
    } catch (_) {
      return null;
    }
  }

  Future<void> endTranscriptionWork(int? token) async {
    if (token == null) return;
    try {
      await _method.invokeMethod<void>('endTranscriptionWork', {
        'token': token,
      });
    } catch (_) {}
  }

  Future<String?> readSecret(String account) async {
    try {
      return await _method.invokeMethod<String>('secretGet', {
        'account': account,
      });
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> saveSecret(String account, String value) async {
    await _method.invokeMethod<void>('secretSet', {
      'account': account,
      'value': value,
    });
  }

  Future<bool> deleteSecret(String account) async {
    try {
      return await _method.invokeMethod<bool>('secretDelete', {
            'account': account,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }
}
