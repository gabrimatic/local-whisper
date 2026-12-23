// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'audio_chunks.dart';
import 'setup_service.dart';

/// The only path in the app that can send audio off the phone. Everything
/// that decides where audio goes and which key travels with it lives here,
/// and follows the same rules as the desktop app's remote engine.
enum RemoteLocation { thisDevice, localNetwork, internet }

String remoteLocationLabel(RemoteLocation location) => switch (location) {
  RemoteLocation.thisDevice => 'This phone',
  RemoteLocation.localNetwork => 'Local network',
  RemoteLocation.internet => 'Internet',
};

class RemoteConfigException implements Exception {
  const RemoteConfigException(this.message);
  final String message;

  @override
  String toString() => message;
}

class RemoteTranscriptionException implements Exception {
  const RemoteTranscriptionException(
    this.message, {
    this.retryable = false,
    this.retryAfter,
    this.rejected = false,
  });

  final String message;
  final bool retryable;
  final Duration? retryAfter;

  /// The server refused the request itself (400 or 422), which can mean it
  /// does not know one of the optional hint fields.
  final bool rejected;

  @override
  String toString() => message;
}

class RemoteTranscriptionCanceled implements Exception {
  const RemoteTranscriptionCanceled();

  @override
  String toString() => 'Transcription canceled.';
}

class RemoteEndpoint {
  const RemoteEndpoint({
    required this.transcriptionsUrl,
    required this.modelsUrl,
    required this.baseUrl,
    required this.host,
    required this.account,
    required this.location,
    required this.scheme,
  });

  final String transcriptionsUrl;
  final String? modelsUrl;
  final String baseUrl;

  /// Host name only, lowercased.
  final String host;

  /// host[:port]: the key saved for one server is never sent to another.
  final String account;
  final RemoteLocation location;
  final String scheme;

  bool get isOffDevice => location != RemoteLocation.thisDevice;
}

class RemotePreset {
  const RemotePreset({
    required this.id,
    required this.label,
    required this.address,
    required this.models,
  });

  final String id;
  final String label;
  final String address;

  /// Suggested model names, default first.
  final List<String> models;

  String get model => models.isEmpty ? '' : models.first;

  static const custom = RemotePreset(
    id: 'custom',
    label: 'My own server',
    address: '',
    models: [],
  );

  static const all = [
    RemotePreset(
      id: 'openai',
      label: 'OpenAI',
      address: 'https://api.openai.com/v1',
      models: ['gpt-transcribe'],
    ),
    RemotePreset(
      id: 'groq',
      label: 'Groq',
      address: 'https://api.groq.com/openai/v1',
      models: ['whisper-large-v3-turbo', 'whisper-large-v3'],
    ),
    RemotePreset(
      id: 'mistral',
      label: 'Mistral',
      address: 'https://api.mistral.ai/v1',
      models: ['voxtral-mini-transcribe-3', 'voxtral-small-transcribe-3'],
    ),
    custom,
  ];

  static RemotePreset byId(String id) =>
      all.firstWhere((preset) => preset.id == id, orElse: () => custom);
}

class RemoteProbeResult {
  const RemoteProbeResult(this.ok, this.message, [this.models = const []]);

  final bool ok;
  final String message;
  final List<String> models;
}

const _transcriptionsSuffix = '/audio/transcriptions';
const _keyUnreadable =
    'The saved API key could not be read. Remove it in Remote server settings and save it again.';
const _maxKeyLength = 4096;
final _keyPattern = RegExp(r'^[A-Za-z0-9._~+/=:@-]+$');
final _hostLabelPattern = RegExp(
  r'^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$',
);
final _accountPattern = RegExp(r'^[A-Za-z0-9.\-:\[\]%_]+$');

/// Numbers, 0x-hex numbers, or dots between them. The system resolver reads
/// such a name as an IPv4 address (inet_aton: one number, hex, octal, or
/// fewer than four groups), so "134744072" means 8.8.8.8.
final _numericHostPattern = RegExp(
  r'^(?:0[xX][0-9A-Fa-f]+|[0-9]+)(?:\.(?:0[xX][0-9A-Fa-f]+|[0-9]+))*$',
);

/// A numeric host that is not a plain dotted quad. Where it really points
/// is up to the resolver, so it is never trusted as local and is refused.
bool _isAmbiguousNumericHost(String name) =>
    _numericHostPattern.hasMatch(name) && _parseIpv4(name) == null;

/// Classifies a host name or IP literal by what the name itself proves. A
/// dotted DNS name counts as the internet even if it resolves to a private
/// address now, because that can change between the check and the request.
RemoteLocation classifyHost(String host) {
  var name = host.trim();
  if (name.startsWith('[') && name.endsWith(']')) {
    name = name.substring(1, name.length - 1);
  }
  while (name.endsWith('.')) {
    name = name.substring(0, name.length - 1);
  }
  name = name.toLowerCase();
  if (name.isEmpty) return RemoteLocation.internet;
  if (name == 'localhost' || name.endsWith('.localhost')) {
    return RemoteLocation.thisDevice;
  }
  if (_isAmbiguousNumericHost(name)) return RemoteLocation.internet;
  final address = _parseIp(name.split('%').first);
  if (address != null) {
    var bytes = address;
    if (bytes.length == 16 && _isIpv4Mapped(bytes)) {
      bytes = Uint8List.fromList(bytes.sublist(12));
    }
    if (_isLoopback(bytes) || _isUnspecified(bytes)) {
      return RemoteLocation.thisDevice;
    }
    if (_isPrivate(bytes) || _isLinkLocal(bytes)) {
      return RemoteLocation.localNetwork;
    }
    // Carrier-grade NAT space, used by Tailscale and similar overlays.
    if (bytes.length == 4 && _inNetwork(bytes, const [100, 64, 0, 0], 10)) {
      return RemoteLocation.localNetwork;
    }
    return RemoteLocation.internet;
  }
  if (name.endsWith('.local') ||
      name.endsWith('.lan') ||
      name.endsWith('.home.arpa')) {
    return RemoteLocation.localNetwork;
  }
  if (!name.contains('.')) return RemoteLocation.localNetwork;
  return RemoteLocation.internet;
}

/// Validates and normalizes whatever the person typed: a base URL, a full
/// .../audio/transcriptions URL, or a bare host.
RemoteEndpoint resolveEndpoint(String rawUrl) {
  var text = rawUrl.trim();
  if (text.isEmpty) {
    throw const RemoteConfigException('Enter the server address first.');
  }
  if (text.runes.any((rune) => rune < 33 || rune == 0x7f) ||
      RegExp(r'\s').hasMatch(text)) {
    throw const RemoteConfigException(
      'The server address cannot contain spaces.',
    );
  }
  if (!text.contains('://')) {
    // No scheme: a private address works as typed, while a public host
    // never silently falls back to cleartext.
    String probeHost = '';
    try {
      probeHost = Uri.parse('//$text').host;
    } catch (_) {}
    final scheme = classifyHost(probeHost) != RemoteLocation.internet
        ? 'http'
        : 'https';
    text = '$scheme://$text';
  }

  Uri parts;
  try {
    parts = Uri.parse(text);
  } on FormatException catch (error) {
    throw RemoteConfigException(
      'That server address is not valid (${error.message}).',
    );
  }
  final scheme = parts.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') {
    throw const RemoteConfigException(
      'The server address must start with https:// or http://.',
    );
  }
  final host = parts.host.toLowerCase();
  if (host.isEmpty) {
    throw const RemoteConfigException(
      'The server address is missing a host name.',
    );
  }
  var bareHost = host;
  while (bareHost.endsWith('.')) {
    bareHost = bareHost.substring(0, bareHost.length - 1);
  }
  if (_isAmbiguousNumericHost(bareHost)) {
    throw RemoteConfigException(
      "'$host' is not a plain IP address. Write it as four numbers, for example 192.168.1.5.",
    );
  }
  if (parts.userInfo.isNotEmpty) {
    throw const RemoteConfigException(
      'Do not put a user name or password in the address. Save the API key separately.',
    );
  }
  if (parts.hasFragment) {
    throw const RemoteConfigException(
      'The server address cannot contain a # fragment.',
    );
  }
  if (parts.hasPort && (parts.port < 0 || parts.port > 65535)) {
    throw const RemoteConfigException(
      'That server address is not valid (port out of range).',
    );
  }
  if (_parseIp(host.split('%').first) == null) {
    var name = host;
    while (name.endsWith('.')) {
      name = name.substring(0, name.length - 1);
    }
    if (!name.split('.').every(_hostLabelPattern.hasMatch)) {
      // Uri percent-encodes letters outside ASCII, so show the name as typed.
      String typed;
      try {
        typed = Uri.decodeComponent(host);
      } catch (_) {
        typed = host;
      }
      if (typed != host) {
        throw RemoteConfigException(
          "'$typed' has letters a server address cannot use here. Enter the server's xn-- address or its IP address.",
        );
      }
      throw RemoteConfigException("'$host' is not a valid host name.");
    }
  }

  final location = classifyHost(host);
  if (scheme == 'http' && location == RemoteLocation.internet) {
    throw const RemoteConfigException(
      'Use https:// for a server on the internet. Plain http:// would send your audio and API key unencrypted. http:// is only allowed for this phone and private network addresses.',
    );
  }

  var path = parts.path.replaceAll(RegExp(r'/{2,}'), '/');
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  final query = parts.query;
  String basePath;
  String transcriptionsPath;
  if (path.toLowerCase().endsWith(_transcriptionsSuffix)) {
    basePath = path.substring(0, path.length - _transcriptionsSuffix.length);
    transcriptionsPath = path;
  } else {
    if (query.isNotEmpty) {
      throw const RemoteConfigException(
        'An address with ?parameters must be the full …/audio/transcriptions URL.',
      );
    }
    basePath = path.isEmpty ? '/v1' : path;
    transcriptionsPath = basePath + _transcriptionsSuffix;
  }

  var netloc = host.contains(':') ? '[$host]' : host;
  final defaultPort = scheme == 'https' ? 443 : 80;
  if (parts.hasPort && parts.port != defaultPort) {
    netloc = '$netloc:${parts.port}';
  }
  final querySuffix = query.isEmpty ? '' : '?$query';
  final transcriptionsUrl = '$scheme://$netloc$transcriptionsPath$querySuffix';
  final baseUrl = '$scheme://$netloc$basePath';
  // Deployment-style URLs (Azure) have no sibling /models route.
  String? modelsUrl;
  if (query.isEmpty && !basePath.toLowerCase().contains('/deployments/')) {
    modelsUrl = '$scheme://$netloc$basePath/models';
  }
  return RemoteEndpoint(
    transcriptionsUrl: transcriptionsUrl,
    modelsUrl: modelsUrl,
    baseUrl: baseUrl,
    host: host,
    account: netloc,
    location: location,
    scheme: scheme,
  );
}

(RemoteEndpoint?, String?) tryResolveEndpoint(String rawUrl) {
  try {
    return (resolveEndpoint(rawUrl), null);
  } on RemoteConfigException catch (error) {
    return (null, error.message);
  }
}

String validateApiKey(String key) {
  var cleaned = key.trim();
  if (cleaned.toLowerCase().startsWith('bearer ')) {
    cleaned = cleaned.substring(7).trim();
  }
  if (cleaned.isEmpty) {
    throw const RemoteConfigException('The API key is empty.');
  }
  if (cleaned.length > _maxKeyLength) {
    throw const RemoteConfigException('That API key is too long to be valid.');
  }
  if (!_keyPattern.hasMatch(cleaned)) {
    throw const RemoteConfigException(
      'That API key contains characters keys do not use (spaces or quotes). Copy it again from your provider.',
    );
  }
  return cleaned;
}

bool isValidAccount(String account) =>
    account.isNotEmpty &&
    account.length <= 300 &&
    _accountPattern.hasMatch(account);

/// Strips secrets and bearer-looking tokens from text bound for the screen.
String redact(String text, [List<String?> secrets = const []]) {
  var out = text;
  for (final secret in secrets) {
    if (secret != null && secret.isNotEmpty) {
      out = out.replaceAll(secret, '[key]');
    }
  }
  out = out.replaceAllMapped(
    RegExp(r'(bearer\s+)[A-Za-z0-9._~+/=:@-]{8,}', caseSensitive: false),
    (match) => '${match.group(1)}[key]',
  );
  out = out.replaceAll(
    RegExp(r'\b(sk|gsk|pk|rk)[-_][A-Za-z0-9_-]{12,}'),
    '[key]',
  );
  return out;
}

/// Saves keys in the Keychain (iOS) or Keystore-backed storage (Android),
/// one per server.
class RemoteKeyStore {
  RemoteKeyStore(this._native);

  final NativeSetupService _native;

  Future<String?> read(RemoteEndpoint endpoint) async {
    if (!isValidAccount(endpoint.account)) return null;
    final value = await _native.readSecret(endpoint.account);
    return value == null || value.isEmpty ? null : value;
  }

  Future<void> save(RemoteEndpoint endpoint, String key) async {
    if (!isValidAccount(endpoint.account)) {
      throw const RemoteConfigException(
        'Set a valid server address before saving a key.',
      );
    }
    final cleaned = validateApiKey(key);
    try {
      await _native.saveSecret(endpoint.account, cleaned);
    } catch (_) {
      throw const RemoteConfigException(
        'The API key could not be saved on this phone. Unlock the phone and try again.',
      );
    }
    if (await read(endpoint) != cleaned) {
      throw const RemoteConfigException(
        'The API key could not be saved on this phone. Unlock the phone and try again.',
      );
    }
  }

  Future<bool> delete(RemoteEndpoint endpoint) async {
    if (!isValidAccount(endpoint.account)) return false;
    return _native.deleteSecret(endpoint.account);
  }
}

class RemoteEngine {
  RemoteEngine(
    this._keys, {
    this.connectTimeout = const Duration(seconds: 10),
    this.readTimeout = const Duration(seconds: 120),
    this.probeTimeout = const Duration(seconds: 8),
    this.maxUploadBytes = 24 * 1024 * 1024,
    this.maxChunkSeconds = 600,
  });

  final RemoteKeyStore _keys;
  final Duration connectTimeout;
  final Duration readTimeout;
  final Duration probeTimeout;
  final int maxUploadBytes;
  final double maxChunkSeconds;

  static const _maxAttempts = 3;
  static const _maxRetryWait = Duration(seconds: 20);
  static const _userAgent = 'local-whisper';

  HttpClient? _activeClient;
  bool _canceled = false;

  (RemoteEndpoint, String) resolve(String address, String model) {
    final endpoint = resolveEndpoint(address);
    final cleanModel = model.trim();
    if (cleanModel.isEmpty) {
      throw const RemoteConfigException(
        'Enter the model name the server should use.',
      );
    }
    if (cleanModel.runes.any((rune) => rune < 32) || cleanModel.length > 200) {
      throw const RemoteConfigException('That model name is not valid.');
    }
    return (endpoint, cleanModel);
  }

  /// Stops the request in flight. The caller keeps the recording.
  void cancel() {
    _canceled = true;
    _activeClient?.close(force: true);
  }

  HttpClient _newClient() {
    final client = HttpClient()
      ..connectionTimeout = connectTimeout
      ..userAgent = _userAgent;
    _activeClient = client;
    return client;
  }

  Map<String, String> _headers(String? key, RemoteEndpoint endpoint) {
    return {
      HttpHeaders.acceptHeader: 'application/json',
      if (key != null) HttpHeaders.authorizationHeader: 'Bearer $key',
      // Azure-hosted deployments authenticate with their own header.
      if (key != null &&
          (endpoint.host.endsWith('.azure.com') ||
              endpoint.host.endsWith('.azure-api.net')))
        'api-key': key,
    };
  }

  /// Checks the address, the key and, where the server lists them, the model.
  Future<RemoteProbeResult> probe(String address, String model) async {
    RemoteEndpoint endpoint;
    String cleanModel;
    try {
      (endpoint, cleanModel) = resolve(address, model);
    } on RemoteConfigException catch (error) {
      return RemoteProbeResult(false, error.message);
    }
    String? key;
    try {
      key = await _keys.read(endpoint);
    } catch (_) {
      return const RemoteProbeResult(false, _keyUnreadable);
    }
    final modelsUrl = endpoint.modelsUrl;
    if (modelsUrl == null) {
      return RemoteProbeResult(
        true,
        '${endpoint.host} is set up. It cannot be checked until the first recording.',
      );
    }
    final client = _newClient();
    try {
      final request = await client.getUrl(Uri.parse(modelsUrl));
      request.followRedirects = false;
      _headers(key, endpoint).forEach(request.headers.set);
      final response = await request.close().timeout(probeTimeout);
      final status = response.statusCode;
      final body = await _readBody(response, probeTimeout);
      if (status == 401 || status == 403 || response.isRedirect) {
        return RemoteProbeResult(
          false,
          redact(
            _httpError(status, body, endpoint, cleanModel, key != null).message,
            [key],
          ),
        );
      }
      if (status == 404 || status == 405 || status == 501) {
        return RemoteProbeResult(
          true,
          'Connected to ${endpoint.host}. This server does not list its models.',
        );
      }
      if (status >= 400) {
        return RemoteProbeResult(
          false,
          redact(
            _httpError(status, body, endpoint, cleanModel, key != null).message,
            [key],
          ),
        );
      }
      final models = _parseModelIds(body);
      if (models.isNotEmpty && !models.contains(cleanModel)) {
        return RemoteProbeResult(
          false,
          "Connected to ${endpoint.host}, but it has no model named '$cleanModel'.",
          models,
        );
      }
      return RemoteProbeResult(true, 'Connected to ${endpoint.host}.', models);
    } catch (error) {
      return RemoteProbeResult(
        false,
        redact(_connectionError(error, endpoint, probe: true).message, [key]),
      );
    } finally {
      client.close(force: true);
      if (identical(_activeClient, client)) _activeClient = null;
    }
  }

  /// Sends the recording and returns the joined text. Long audio is split at
  /// a quiet point so each part fits the server's upload and length limits.
  Future<(String, RemoteEndpoint)> transcribe({
    required String audioPath,
    required String address,
    required String model,
    String? languageCode,
  }) async {
    _canceled = false;
    final (endpoint, cleanModel) = resolve(address, model);
    String? key;
    try {
      key = await _keys.read(endpoint);
    } catch (_) {
      throw const RemoteTranscriptionException(_keyUnreadable);
    }
    List<(String, Uint8List)> uploads;
    try {
      uploads = await _prepareUploads(audioPath);
    } on AudioFormatException catch (error) {
      throw RemoteTranscriptionException(
        'Could not read the recording: ${error.message}',
      );
    }
    final (required, optional) = _formFields(
      endpoint,
      cleanModel,
      languageCode,
    );
    final texts = <String>[];
    try {
      for (final (filename, payload) in uploads) {
        if (_canceled) throw const RemoteTranscriptionCanceled();
        final text = await _postWithRetry(
          endpoint,
          cleanModel,
          key,
          filename,
          payload,
          required,
          optional,
        );
        if (text.trim().isNotEmpty) texts.add(text.trim());
      }
    } on RemoteTranscriptionCanceled {
      rethrow;
    } on RemoteTranscriptionException catch (error) {
      throw RemoteTranscriptionException(
        redact(error.message, [key]),
        retryable: error.retryable,
        rejected: error.rejected,
      );
    } catch (error) {
      if (_canceled) throw const RemoteTranscriptionCanceled();
      throw RemoteTranscriptionException(
        redact('Remote transcription failed: $error', [key]),
      );
    }
    final joined = texts.join(' ').trim();
    if (joined.isEmpty) {
      throw const RemoteTranscriptionException(
        'The server returned no text for this recording.',
      );
    }
    return (joined, endpoint);
  }

  /// The span from the first to the last sample above about -50 dB, with a
  /// quarter second kept on each side so no word is clipped.
  static (int, int) _soundBounds(PcmAudio audio) {
    const floor = 98;
    final samples = audio.samples;
    var first = 0;
    while (first < samples.length && samples[first].abs() < floor) {
      first += 1;
    }
    if (first == samples.length) return (0, 0);
    var last = samples.length - 1;
    while (last > first && samples[last].abs() < floor) {
      last -= 1;
    }
    final pad = audio.sampleRate ~/ 4;
    return (math.max(0, first - pad), math.min(samples.length, last + 1 + pad));
  }

  Future<List<(String, Uint8List)>> _prepareUploads(String path) async {
    var raw = await File(path).readAsBytes();
    var audio = parsePcmWav(raw);
    if (audio.sampleRate <= 0 || audio.samples.isEmpty) {
      throw const AudioFormatException('it is empty');
    }
    // Whisper-family servers invent text for silence, often in other
    // languages, so the quiet start and end of a recording are not sent and
    // a recording with no sound at all is not uploaded.
    final (start, end) = _soundBounds(audio);
    if (end <= start) {
      throw const RemoteTranscriptionException('No speech was detected.');
    }
    if (start > 0 || end < audio.samples.length) {
      audio = PcmAudio(
        Int16List.sublistView(audio.samples, start, end),
        audio.sampleRate,
      );
      raw = encodePcmWav(audio.samples, audio.sampleRate);
    }
    // 16-bit mono PCM: two bytes per sample, plus a header's worth of slack.
    final secondsBySize = (maxUploadBytes - 4096) / (audio.sampleRate * 2);
    final chunkSeconds = maxChunkSeconds > 0
        ? math.min(secondsBySize, maxChunkSeconds)
        : secondsBySize;
    final name = path.split('/').last;
    if (raw.length <= maxUploadBytes && audio.duration <= chunkSeconds) {
      return [(name, raw)];
    }
    final stem = name.endsWith('.wav')
        ? name.substring(0, name.length - 4)
        : name;
    final chunks = splitPoints(
      audio.samples,
      audio.sampleRate,
      maxChunkSeconds: chunkSeconds,
    );
    return [
      for (final (index, (start, end)) in chunks.indexed)
        if (end > start)
          (
            '${stem}_part${index + 1}.wav',
            encodePcmWav(
              Int16List.sublistView(audio.samples, start, end),
              audio.sampleRate,
            ),
          ),
    ];
  }

  /// Services agree on the request but not on the names of the optional
  /// hints, so those are kept apart: if a server rejects them the request is
  /// sent once more without them instead of failing the dictation.
  (List<(String, String)>, List<(String, String)>) _formFields(
    RemoteEndpoint endpoint,
    String model,
    String? languageCode,
  ) {
    final required = [('model', model), ('response_format', 'json')];
    final optional = <(String, String)>[];
    final language = (languageCode ?? '').trim().toLowerCase();
    if (language.isNotEmpty && language != 'auto') {
      if (model.toLowerCase().startsWith('gpt-transcribe')) {
        // This model family takes a language list.
        optional.add(('languages[]', language));
      } else {
        optional.add(('language', language));
      }
    }
    return (required, optional);
  }

  Future<String> _postWithRetry(
    RemoteEndpoint endpoint,
    String model,
    String? key,
    String filename,
    Uint8List payload,
    List<(String, String)> required,
    List<(String, String)> optional,
  ) async {
    var fields = [...required, ...optional];
    for (var attempt = 1; ; attempt += 1) {
      try {
        return await _postOnce(endpoint, model, key, filename, payload, fields);
      } on RemoteTranscriptionException catch (error) {
        if (_canceled) throw const RemoteTranscriptionCanceled();
        if (error.rejected && fields.length > required.length) {
          // The audio and model are still valid; try without the hints.
          fields = required;
          attempt -= 1;
          continue;
        }
        if (!error.retryable || attempt >= _maxAttempts) rethrow;
        final wait =
            error.retryAfter ??
            Duration(seconds: math.pow(2, attempt - 1).toInt());
        if (wait > _maxRetryWait) rethrow;
        await Future<void>.delayed(wait);
        if (_canceled) throw const RemoteTranscriptionCanceled();
      }
    }
  }

  Future<String> _postOnce(
    RemoteEndpoint endpoint,
    String model,
    String? key,
    String filename,
    Uint8List payload,
    List<(String, String)> fields,
  ) async {
    final client = _newClient();
    try {
      final boundary =
          'local-whisper-${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 32)}';
      final body = _multipart(boundary, fields, filename, payload);
      HttpClientRequest request;
      try {
        request = await client.postUrl(Uri.parse(endpoint.transcriptionsUrl));
      } catch (error) {
        throw _connectionError(error, endpoint);
      }
      // A redirect would replay the audio, and for same-host hops the key,
      // to wherever the server points.
      request.followRedirects = false;
      _headers(key, endpoint).forEach(request.headers.set);
      request.headers.contentType = ContentType(
        'multipart',
        'form-data',
        parameters: {'boundary': boundary},
      );
      request.contentLength = body.length;
      HttpClientResponse response;
      try {
        request.add(body);
        // Allow for slow mobile uploads (about 64 KB a second) before the
        // server's own processing time starts counting.
        await request.flush().timeout(
          Duration(seconds: 30 + body.length ~/ (64 * 1024)),
        );
        response = await request.close().timeout(readTimeout);
      } on TimeoutException {
        throw RemoteTranscriptionException(
          '${endpoint.host} took too long to transcribe. Try again.',
        );
      } catch (error) {
        throw _connectionError(error, endpoint);
      }
      String text;
      try {
        text = await _readBody(response, readTimeout);
      } on TimeoutException {
        throw RemoteTranscriptionException(
          '${endpoint.host} took too long to transcribe. Try again.',
        );
      }
      if (response.statusCode != 200) {
        throw _httpError(
          response.statusCode,
          text,
          endpoint,
          model,
          key != null,
          retryAfter: _retryAfter(response),
        );
      }
      return _parseTranscript(
        text,
        response.headers.contentType?.mimeType ?? '',
      );
    } finally {
      client.close(force: true);
      if (identical(_activeClient, client)) _activeClient = null;
    }
  }

  Uint8List _multipart(
    String boundary,
    List<(String, String)> fields,
    String filename,
    Uint8List payload,
  ) {
    final builder = BytesBuilder(copy: false);
    void line(String text) => builder.add(utf8.encode('$text\r\n'));
    for (final (name, value) in fields) {
      line('--$boundary');
      line('Content-Disposition: form-data; name="$name"');
      line('');
      line(value);
    }
    final safeName = filename.replaceAll(RegExp(r'["\r\n]'), '_');
    line('--$boundary');
    line('Content-Disposition: form-data; name="file"; filename="$safeName"');
    line('Content-Type: audio/wav');
    line('');
    builder.add(payload);
    builder.add(utf8.encode('\r\n'));
    line('--$boundary--');
    return builder.toBytes();
  }

  Future<String> _readBody(HttpClientResponse response, Duration timeout) {
    return utf8.decoder
        .bind(response)
        .join()
        .timeout(timeout)
        .catchError(
          (Object _) => '',
          test: (error) => error is FormatException,
        );
  }

  Duration? _retryAfter(HttpClientResponse response) {
    final raw = response.headers.value('retry-after')?.trim() ?? '';
    final seconds = double.tryParse(raw);
    if (seconds == null) return null;
    return Duration(milliseconds: (math.max(0, seconds) * 1000).round());
  }

  String _errorDetail(String body) {
    final trimmed = body.trim();
    Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      // An HTML error page is noise, not a reason.
      if (trimmed.startsWith('<')) return '';
      return _clip(trimmed);
    }
    if (decoded is Map) {
      final error = decoded['error'];
      if (error is Map) {
        for (final key in ['message', 'msg', 'detail', 'code']) {
          final value = error[key];
          if (value != null && '$value'.trim().isNotEmpty) {
            return _clip('$value');
          }
        }
      }
      if (error is String && error.trim().isNotEmpty) return _clip(error);
      for (final key in ['message', 'detail']) {
        final value = decoded[key];
        if (value is String && value.trim().isNotEmpty) return _clip(value);
      }
    }
    return '';
  }

  String _clip(String text) {
    final collapsed = text
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .join(' ');
    return collapsed.length > 200 ? collapsed.substring(0, 200) : collapsed;
  }

  RemoteTranscriptionException _httpError(
    int status,
    String body,
    RemoteEndpoint endpoint,
    String model,
    bool hasKey, {
    Duration? retryAfter,
  }) {
    final detail = _errorDetail(body);
    final suffix = detail.isEmpty ? '' : ' ($detail)';
    final host = endpoint.host;
    if (const {301, 302, 303, 307, 308}.contains(status)) {
      return RemoteTranscriptionException(
        "$host redirected the request. Enter the server's final address so audio is not sent to an unexpected host.",
      );
    }
    if (status == 400) {
      return RemoteTranscriptionException(
        '$host rejected the request${suffix.isEmpty ? '. Check the model name.' : suffix}',
        rejected: true,
      );
    }
    if (status == 401) {
      return RemoteTranscriptionException(
        hasKey
            ? '$host rejected the API key. Check or replace the key.'
            : '$host needs an API key. Add one in Remote server settings.',
      );
    }
    if (status == 403) {
      return RemoteTranscriptionException(
        '$host denied access${suffix.isEmpty ? '. The key may lack permission for this model.' : suffix}',
      );
    }
    if (status == 404) {
      return RemoteTranscriptionException(
        "$host has no transcription endpoint or no model named '$model'. Check the address and the model name.",
      );
    }
    if (status == 413) {
      return RemoteTranscriptionException(
        '$host says the recording is too large. Try a shorter recording.',
      );
    }
    if (status == 415) {
      return RemoteTranscriptionException(
        '$host does not accept this audio format$suffix.',
      );
    }
    if (status == 422) {
      return RemoteTranscriptionException(
        '$host could not read the request$suffix.',
        rejected: true,
      );
    }
    if (status == 429) {
      return RemoteTranscriptionException(
        '$host is rate limiting or the account is out of quota$suffix.',
        retryable: true,
        retryAfter: retryAfter,
      );
    }
    if (const {408, 409, 425}.contains(status) || status >= 500) {
      return RemoteTranscriptionException(
        '$host had a server error ($status)$suffix.',
        retryable: true,
        retryAfter: retryAfter,
      );
    }
    return RemoteTranscriptionException(
      '$host returned an unexpected response ($status)$suffix.',
    );
  }

  RemoteTranscriptionException _connectionError(
    Object error,
    RemoteEndpoint endpoint, {
    bool probe = false,
  }) {
    if (error is RemoteTranscriptionException) return error;
    if (_canceled) {
      return const RemoteTranscriptionException('Transcription canceled.');
    }
    final host = endpoint.host;
    final text = error.toString().toLowerCase();
    if (error is HandshakeException ||
        error is TlsException ||
        text.contains('certificate')) {
      return RemoteTranscriptionException(
        'The secure connection to $host failed (certificate problem). Nothing was sent.',
      );
    }
    if (error is TimeoutException) {
      return RemoteTranscriptionException(
        probe
            ? '$host did not answer in time. Check the address and your connection.'
            : '$host took too long to transcribe. Try again.',
        retryable: probe,
      );
    }
    if (error is SocketException) {
      if (text.contains('timed out')) {
        return RemoteTranscriptionException(
          '$host did not answer in time. Check the address and your connection.',
          retryable: true,
        );
      }
      if (text.contains('host lookup') || text.contains('nodename')) {
        return RemoteTranscriptionException(
          '$host could not be found. Check the address and your internet connection.',
          retryable: true,
        );
      }
      if (text.contains('connection refused')) {
        return RemoteTranscriptionException(
          'Nothing is listening at $host. Start the server or check the port.',
          retryable: true,
        );
      }
    }
    return RemoteTranscriptionException(
      'Could not reach $host. Check your connection.',
      retryable: true,
    );
  }

  String _parseTranscript(String body, String mimeType) {
    final trimmed = body.trimLeft();
    if (mimeType.contains('json') ||
        trimmed.startsWith('{') ||
        trimmed.startsWith('[')) {
      Object? decoded;
      try {
        decoded = jsonDecode(body);
      } catch (_) {
        decoded = null;
      }
      if (decoded is Map) {
        final text = decoded['text'];
        if (text is String) return text.trim();
        final segments = decoded['segments'];
        if (segments is List) {
          return segments
              .whereType<Map>()
              .map((segment) => '${segment['text'] ?? ''}'.trim())
              .join(' ')
              .trim();
        }
        if (decoded.containsKey('error')) {
          throw const RemoteTranscriptionException(
            'The server answered with an error instead of text.',
          );
        }
        return '';
      }
      if (decoded is String) return decoded.trim();
    }
    return body.trim();
  }

  List<String> _parseModelIds(String body) {
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return const [];
    }
    Object? items = decoded is Map ? decoded['data'] : decoded;
    if (decoded is Map && items is! List) items = decoded['models'];
    if (items is! List) return const [];
    final ids = <String>[];
    for (final item in items) {
      final value = item is Map
          ? (item['id'] ?? item['name'] ?? item['model'])
          : item;
      if (value is String && value.trim().isNotEmpty) {
        final id = value.trim();
        if (!ids.contains(id)) ids.add(id);
      }
    }
    return ids;
  }
}

Uint8List? _parseIp(String text) {
  final v4 = _parseIpv4(text);
  if (v4 != null) return v4;
  if (!text.contains(':')) return null;
  try {
    return Uint8List.fromList(Uri.parseIPv6Address(text));
  } on FormatException {
    return null;
  }
}

/// Strict dotted quad, like Python's ipaddress (no leading zeros).
Uint8List? _parseIpv4(String text) {
  final parts = text.split('.');
  if (parts.length != 4) return null;
  final bytes = Uint8List(4);
  for (var index = 0; index < 4; index += 1) {
    final part = parts[index];
    if (part.isEmpty || part.length > 3 || !RegExp(r'^\d+$').hasMatch(part)) {
      return null;
    }
    if (part.length > 1 && part.startsWith('0')) return null;
    final value = int.parse(part);
    if (value > 255) return null;
    bytes[index] = value;
  }
  return bytes;
}

bool _isIpv4Mapped(Uint8List bytes) {
  for (var index = 0; index < 10; index += 1) {
    if (bytes[index] != 0) return false;
  }
  return bytes[10] == 0xff && bytes[11] == 0xff;
}

bool _inNetwork(Uint8List address, List<int> network, int prefix) {
  if (address.length != network.length) return false;
  var bits = prefix;
  for (var index = 0; index < address.length && bits > 0; index += 1) {
    final take = bits >= 8 ? 8 : bits;
    final mask = (0xff << (8 - take)) & 0xff;
    if ((address[index] & mask) != (network[index] & mask)) return false;
    bits -= take;
  }
  return true;
}

List<int> _v6(String text) => Uri.parseIPv6Address(text);

bool _isLoopback(Uint8List bytes) {
  if (bytes.length == 4) return bytes[0] == 127;
  return _inNetwork(bytes, _v6('::1'), 128);
}

bool _isUnspecified(Uint8List bytes) => bytes.every((byte) => byte == 0);

bool _isLinkLocal(Uint8List bytes) {
  if (bytes.length == 4) return _inNetwork(bytes, const [169, 254, 0, 0], 16);
  return _inNetwork(bytes, _v6('fe80::'), 10);
}

bool _isPrivate(Uint8List bytes) {
  if (bytes.length == 4) {
    const networks = <(List<int>, int)>[
      ([0, 0, 0, 0], 8),
      ([10, 0, 0, 0], 8),
      ([127, 0, 0, 0], 8),
      ([169, 254, 0, 0], 16),
      ([172, 16, 0, 0], 12),
      ([192, 0, 0, 0], 24),
      ([192, 0, 0, 170], 31),
      ([192, 0, 2, 0], 24),
      ([192, 168, 0, 0], 16),
      ([198, 18, 0, 0], 15),
      ([198, 51, 100, 0], 24),
      ([203, 0, 113, 0], 24),
      ([240, 0, 0, 0], 4),
      ([255, 255, 255, 255], 32),
    ];
    const exceptions = <(List<int>, int)>[
      ([192, 0, 0, 9], 32),
      ([192, 0, 0, 10], 32),
    ];
    return networks.any((net) => _inNetwork(bytes, net.$1, net.$2)) &&
        !exceptions.any((net) => _inNetwork(bytes, net.$1, net.$2));
  }
  final networks = <(String, int)>[
    ('::1', 128),
    ('::', 128),
    ('::ffff:0:0', 96),
    ('64:ff9b:1::', 48),
    ('100::', 64),
    ('2001::', 23),
    ('2001:db8::', 32),
    ('2002::', 16),
    ('3fff::', 20),
    ('fc00::', 7),
    ('fe80::', 10),
  ];
  final exceptions = <(String, int)>[
    ('2001:1::1', 128),
    ('2001:1::2', 128),
    ('2001:3::', 32),
    ('2001:4:112::', 48),
    ('2001:20::', 28),
    ('2001:30::', 28),
  ];
  return networks.any((net) => _inNetwork(bytes, _v6(net.$1), net.$2)) &&
      !exceptions.any((net) => _inNetwork(bytes, _v6(net.$1), net.$2));
}
