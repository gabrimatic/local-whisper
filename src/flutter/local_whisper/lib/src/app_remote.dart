// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

part of 'app.dart';

class RemoteServerPage extends StatefulWidget {
  const RemoteServerPage({
    required this.initialSettings,
    required this.keys,
    required this.engine,
    required this.onChanged,
    required this.onUse,
    super.key,
  });

  final AppSettings initialSettings;
  final RemoteKeyStore keys;
  final RemoteEngine engine;
  final AppSettingsMutator onChanged;
  final Future<void> Function() onUse;

  @override
  State<RemoteServerPage> createState() => _RemoteServerPageState();
}

class _RemoteServerPageState extends State<RemoteServerPage> {
  late final TextEditingController _address = TextEditingController(
    text: widget.initialSettings.remoteAddress,
  );
  late final TextEditingController _model = TextEditingController(
    text: widget.initialSettings.remoteModel,
  );
  final _key = TextEditingController();
  late String _presetId = widget.initialSettings.remotePresetId;
  late String _languageId = widget.initialSettings.localeId;
  RemoteEndpoint? _endpoint;
  String? _addressError;
  bool? _keySaved;
  String? _keyMessage;
  bool _busy = false;
  RemoteProbeResult? _probe;
  Timer? _saveTimer;

  @override
  void initState() {
    super.initState();
    _resolve(notify: false);
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _persist();
    _address.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  void _resolve({bool notify = true}) {
    final text = _address.text.trim();
    final (endpoint, error) = text.isEmpty
        ? (null, null)
        : tryResolveEndpoint(text);
    final changedAccount = endpoint?.account != _endpoint?.account;
    void apply() {
      _endpoint = endpoint;
      _addressError = error;
      if (changedAccount) {
        _keySaved = null;
        _keyMessage = null;
        _probe = null;
      }
    }

    if (notify) {
      setState(apply);
    } else {
      apply();
    }
    if (changedAccount && endpoint != null) _loadKeyState(endpoint);
  }

  Future<void> _loadKeyState(RemoteEndpoint endpoint) async {
    bool saved;
    try {
      saved = await widget.keys.read(endpoint) != null;
    } catch (_) {
      saved = false;
    }
    if (!mounted || _endpoint?.account != endpoint.account) return;
    setState(() => _keySaved = saved);
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), _persist);
  }

  Future<void> _persist() {
    final address = _address.text.trim();
    final model = _model.text.trim();
    final preset = _presetId;
    return widget.onChanged(
      (current) => current.copyWith(
        remoteAddress: address,
        remoteModel: model,
        remotePresetId: preset,
      ),
    );
  }

  void _choosePreset(RemotePreset preset) {
    setState(() {
      _presetId = preset.id;
      if (preset.id != RemotePreset.custom.id) {
        _address.text = preset.address;
        _model.text = preset.model;
      }
    });
    _resolve();
    _scheduleSave();
  }

  Future<void> _saveKey() async {
    final endpoint = _endpoint;
    if (endpoint == null) {
      setState(() => _keyMessage = 'Enter a valid server address first.');
      return;
    }
    setState(() {
      _busy = true;
      _keyMessage = null;
    });
    try {
      await widget.keys.save(endpoint, _key.text);
      _key.clear();
      if (!mounted) return;
      setState(() {
        _keySaved = true;
        _keyMessage =
            'Key saved for ${endpoint.account}. It is only sent to this server.';
      });
    } on RemoteConfigException catch (error) {
      if (mounted) setState(() => _keyMessage = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeKey() async {
    final endpoint = _endpoint;
    if (endpoint == null) return;
    final removed = await widget.keys.delete(endpoint).catchError((_) => false);
    if (!mounted) return;
    setState(() {
      _keySaved = !removed && (_keySaved ?? false);
      _keyMessage = removed
          ? 'Key removed for ${endpoint.account}.'
          : 'The key could not be removed. Try again.';
    });
  }

  Future<void> _check() async {
    _saveTimer?.cancel();
    await _persist();
    setState(() {
      _busy = true;
      _probe = null;
    });
    final address = _address.text;
    final model = _model.text;
    final result = await widget.engine.probe(address, model);
    if (!mounted) return;
    // An answer for an address or model that was edited during the check
    // no longer describes what is on screen, so it is dropped.
    final current = _address.text == address && _model.text == model;
    setState(() {
      _busy = false;
      _probe = current ? result : null;
    });
  }

  Future<void> _use() async {
    _saveTimer?.cancel();
    await _persist();
    try {
      widget.engine.resolve(_address.text, _model.text);
    } on RemoteConfigException catch (error) {
      if (!mounted) return;
      setState(() => _probe = RemoteProbeResult(false, error.message));
      return;
    }
    await widget.onUse();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Recordings now go to ${_endpoint?.host ?? 'the server'}. Pick an on-device model in Models to stop.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final endpoint = _endpoint;
    final preset = RemotePreset.byId(_presetId);
    final suggestions = <String>{
      ...preset.models,
      ...?_probe?.models,
    }.toList(growable: false);
    final probe = _probe;
    return Scaffold(
      appBar: AppBar(title: const Text('Remote server')),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            20 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            _MessagePanel(
              icon: Icons.cloud_upload_rounded,
              title: 'Audio leaves this $_deviceLabel',
              body:
                  'With a remote server, each recording is uploaded to the server you enter here and transcribed there. The text is saved on this $_deviceLabel. Internet servers must use https.',
              color: AppPalette.sky,
            ),
            const SizedBox(height: 16),
            Text('Service', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in RemotePreset.all)
                  ChoiceChip(
                    label: Text(item.label),
                    selected: item.id == _presetId,
                    onSelected: (_) => _choosePreset(item),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _address,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Server address',
                hintText: 'https://api.example.com/v1',
                errorText: _addressError,
                errorMaxLines: 4,
                helperMaxLines: 3,
                helperText: endpoint == null
                    ? 'A base address like https://api.example.com/v1, or a private address like 192.168.1.20:8000.'
                    : '${remoteLocationLabel(endpoint.location)}: ${endpoint.transcriptionsUrl}',
              ),
              onChanged: (_) {
                _resolve();
                _scheduleSave();
              },
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _model,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Model name',
                hintText: 'whisper-large-v3-turbo',
              ),
              onChanged: (_) => _scheduleSave(),
            ),
            if (suggestions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final name in suggestions.take(12))
                    ActionChip(
                      label: Text(name),
                      onPressed: () {
                        setState(() => _model.text = name);
                        _scheduleSave();
                      },
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _languageId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Language',
                helperText:
                    'Shared with Settings. Detect automatically sends no language.',
                helperMaxLines: 2,
              ),
              items: [
                for (final language in TranscriptionLanguage.all)
                  DropdownMenuItem(
                    value: language.id,
                    child: Text(language.label),
                  ),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => _languageId = value);
                widget.onChanged(
                  (current) => current.copyWith(localeId: value),
                );
              },
            ),
            const SizedBox(height: 20),
            Text('API key', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (endpoint == null)
              const Text('Enter the server address to add a key for it.')
            else if (_keySaved == true) ...[
              Row(
                children: [
                  const Icon(Icons.key_rounded, color: AppPalette.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'A key is saved for ${endpoint.account}. It is kept in the ${Platform.isAndroid ? 'Android Keystore' : 'iOS Keychain'} and never shown again.',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _removeKey,
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Remove key'),
                ),
              ),
            ] else ...[
              TextField(
                controller: _key,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'API key for ${endpoint.account}',
                  helperText:
                      'Leave empty if the server does not need one. The key is only sent to this server.',
                  helperMaxLines: 2,
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _saveKey,
                  icon: const Icon(Icons.save_rounded),
                  label: const Text('Save key'),
                ),
              ),
            ],
            if (_keyMessage != null) ...[
              const SizedBox(height: 8),
              Text(_keyMessage!, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 20),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : _check,
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_tethering_rounded),
                  label: const Text('Check connection'),
                ),
                FilledButton.icon(
                  onPressed: _busy ? null : _use,
                  icon: const Icon(Icons.check_circle_rounded),
                  label: const Text('Use for transcription'),
                ),
              ],
            ),
            if (probe != null) ...[
              const SizedBox(height: 14),
              _MessagePanel(
                icon: probe.ok
                    ? Icons.check_circle_rounded
                    : Icons.error_outline_rounded,
                title: probe.ok ? 'Connection works' : 'Connection problem',
                body: probe.message,
                color: probe.ok ? AppPalette.accent : AppPalette.danger,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
