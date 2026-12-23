// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

part of 'app.dart';

class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({
    required this.settings,
    required this.status,
    required this.keyboardStatus,
    required this.models,
    required this.selectedModel,
    required this.downloadingModelIds,
    required this.downloadProgress,
    required this.modelErrors,
    required this.destinationLabel,
    required this.onOpenKeyboardSettings,
    required this.onRefreshKeyboardStatus,
    required this.onRequestMicrophone,
    required this.onOpenAppSettings,
    required this.onDownloadModel,
    required this.onSelectModel,
    required this.onCancelDownload,
    required this.onDiscardPartial,
    required this.onKeyboardPracticeVerified,
    required this.onFinish,
    super.key,
  });

  final AppSettings settings;
  final NativeSpeechStatus status;
  final KeyboardSetupStatus keyboardStatus;
  final List<LocalModel> models;
  final LocalModel selectedModel;
  final Set<String> downloadingModelIds;
  final Map<String, ValueNotifier<DownloadProgress?>> downloadProgress;
  final Map<String, String> modelErrors;
  final String destinationLabel;
  final VoidCallback onOpenKeyboardSettings;
  final VoidCallback onRefreshKeyboardStatus;
  final VoidCallback onRequestMicrophone;
  final VoidCallback onOpenAppSettings;
  final ValueChanged<LocalModel> onDownloadModel;
  final ValueChanged<LocalModel> onSelectModel;
  final ValueChanged<LocalModel> onCancelDownload;
  final ValueChanged<LocalModel> onDiscardPartial;
  final VoidCallback onKeyboardPracticeVerified;
  final VoidCallback onFinish;

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow> {
  final _controller = PageController();
  final _practiceController = TextEditingController();
  bool _handlingPracticeVerification = false;
  int _index = 0;

  /// Bumped on every update from the app, so an open model sheet shows
  /// live install state instead of the state it was opened with.
  final _sheetRevision = ValueNotifier<int>(0);

  bool get _modelReady =>
      widget.selectedModel.state == ModelInstallState.installed ||
      widget.selectedModel.state == ModelInstallState.bundled;

  bool get _modelDownloading =>
      widget.downloadingModelIds.contains(widget.selectedModel.id);

  @override
  void initState() {
    super.initState();
    _practiceController.addListener(_handlePracticeTextChanged);
  }

  @override
  void didUpdateWidget(OnboardingFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The sheet is another route, so it is told after this frame rather
    // than marked dirty in the middle of this build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sheetRevision.value += 1;
    });
  }

  @override
  void dispose() {
    _sheetRevision.dispose();
    _practiceController.removeListener(_handlePracticeTextChanged);
    _practiceController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handlePracticeTextChanged() {
    if (_handlingPracticeVerification ||
        !_practiceController.text.contains(keyboardVerificationToken)) {
      return;
    }
    _handlingPracticeVerification = true;
    final cleaned = _practiceController.text
        .replaceAll(keyboardVerificationToken, '')
        .trimLeft();
    _practiceController.value = TextEditingValue(
      text: cleaned,
      selection: TextSelection.collapsed(offset: cleaned.length),
    );
    widget.onKeyboardPracticeVerified();
    _handlingPracticeVerification = false;
  }

  void _goTo(int index) {
    // The practice field lives on the last step; leaving it closes its
    // keyboard instead of covering the step the person moves to.
    FocusManager.instance.primaryFocus?.unfocus();
    _controller.animateToPage(
      index,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  void _showModelChoices() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: AppPalette.surface,
      builder: (context) => ValueListenableBuilder<int>(
        valueListenable: _sheetRevision,
        builder: (context, _, _) => _SetupModelChoicesSheet(
          models: widget.models,
          selectedModelId: widget.selectedModel.id,
          downloadingModelIds: widget.downloadingModelIds,
          onDownloadModel: widget.onDownloadModel,
          onSelectModel: widget.onSelectModel,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final remote = widget.selectedModel.runtime == ModelRuntime.remote;
    final steps = [
      _SetupPageData(
        label: 'Welcome',
        icon: Icons.graphic_eq_rounded,
        title: 'Private voice, ready everywhere.',
        body:
            'Local Whisper records on this $_deviceLabel, formats your words on the $_deviceLabel, and keeps finished text ready to paste.',
        action: _SetupActions(
          primaryLabel: 'Start setup',
          primaryIcon: Icons.arrow_forward_rounded,
          onPrimary: () => _goTo(1),
        ),
      ),
      _SetupPageData(
        label: remote ? 'Server' : 'Model',
        icon: _modelReady
            ? Icons.check_circle_rounded
            : _modelDownloading
            ? Icons.downloading_rounded
            : remote
            ? Icons.dns_rounded
            : Icons.download_for_offline_rounded,
        title: remote
            ? (_modelReady ? 'Server ready' : 'Set up the server')
            : (_modelReady ? 'Model pack ready' : 'Install a model pack'),
        body: remote
            ? (_modelReady
                  ? '${widget.destinationLabel} The text is saved on this $_deviceLabel.'
                  : 'Add the server address and model name so recordings can be transcribed there. You can switch to an on-device pack later in Models.')
            : (_modelReady
                  ? '${widget.selectedModel.name} is ready.'
                  : 'Install the recommended pack so recordings are transcribed on this $_deviceLabel. You can add others later in Models.'),
        action: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_modelReady) ...[
              _SetupModelChoice(
                model: widget.selectedModel,
                downloading: _modelDownloading,
                progress: widget.downloadProgress[widget.selectedModel.id],
                error: widget.modelErrors[widget.selectedModel.id],
                onDownload: () => widget.onDownloadModel(widget.selectedModel),
                onStop: () => widget.onCancelDownload(widget.selectedModel),
                onDiscard: () => widget.onDiscardPartial(widget.selectedModel),
                onOpenModels: _showModelChoices,
              ),
              const SizedBox(height: 16),
            ],
            _SetupActions(
              primaryLabel: 'Continue',
              primaryIcon: Icons.arrow_forward_rounded,
              onPrimary: () => _goTo(2),
              onBack: () => _goTo(0),
            ),
          ],
        ),
      ),
      _SetupPageData(
        label: 'Microphone',
        icon: widget.status.permissionsGranted
            ? Icons.mic_rounded
            : Icons.mic_off_rounded,
        title: widget.status.permissionsGranted
            ? 'Microphone ready'
            : 'Allow microphone access',
        body: widget.status.permissionsGranted
            ? widget.destinationLabel
            : remote
            ? 'Recording needs the microphone. ${widget.destinationLabel}'
            : 'Recording needs the microphone. ${widget.destinationLabel} It is not sent to cloud speech services.',
        action: _SetupActions(
          primaryLabel: widget.status.permissionsGranted ? 'Continue' : 'Allow',
          primaryIcon: widget.status.permissionsGranted
              ? Icons.arrow_forward_rounded
              : Icons.mic_rounded,
          onPrimary: widget.status.permissionsGranted
              ? () => _goTo(3)
              : widget.onRequestMicrophone,
          onBack: () => _goTo(1),
          secondaryLabel: widget.status.permissionsGranted
              ? null
              : 'Open Settings',
          secondaryIcon: Icons.settings_rounded,
          onSecondary: widget.status.permissionsGranted
              ? null
              : widget.onOpenAppSettings,
        ),
      ),
      _SetupPageData(
        label: 'Keyboard',
        icon: Icons.keyboard_rounded,
        title: 'Enable Local Whisper Keyboard',
        body:
            // The keyboard status shows in its own notice below the card.
            'Open Settings, add Local Whisper Keyboard, then return here. In the practice field, switch to Local Whisper Keyboard and tap Verify on the keyboard.',
        action: _SetupActions(
          primaryLabel: 'Open Settings',
          primaryIcon: Icons.settings_rounded,
          onPrimary: widget.onOpenKeyboardSettings,
          onBack: () => _goTo(2),
          secondaryLabel: 'Check',
          secondaryIcon: Icons.fact_check_rounded,
          onSecondary: widget.onRefreshKeyboardStatus,
          tertiaryLabel: 'Continue',
          tertiaryIcon: Icons.arrow_forward_rounded,
          onTertiary: () => _goTo(4),
        ),
      ),
      _SetupPageData(
        label: 'Practice',
        icon: Icons.edit_note_rounded,
        title: widget.keyboardStatus.keyboardSeen
            ? 'Keyboard verified'
            : 'Waiting for keyboard',
        body: widget.keyboardStatus.message,
        action: _SetupActions(
          primaryLabel: widget.keyboardStatus.keyboardSeen
              ? 'Finish setup'
              : 'Use without keyboard',
          primaryIcon: widget.keyboardStatus.keyboardSeen
              ? Icons.check_rounded
              : Icons.keyboard_hide_rounded,
          onPrimary: widget.onFinish,
          onBack: () => _goTo(3),
          secondaryLabel: 'Check',
          secondaryIcon: Icons.fact_check_rounded,
          onSecondary: widget.onRefreshKeyboardStatus,
        ),
      ),
    ];
    // With the keyboard up (practice field) on a short screen, the header
    // would leave no room for the page, so it steps aside.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

    // The system back gesture steps back through setup like the Back
    // button; only the first step lets it leave the app.
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _index > 0) _goTo(_index - 1);
      },
      child: Scaffold(
        backgroundColor: AppPalette.background,
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!keyboardOpen) ...[
                  _PageTitle(
                    'Set up Local Whisper',
                    style: theme.textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Step ${_index + 1} of ${steps.length}: ${steps[_index].label}',
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 12),
                ],
                LinearProgressIndicator(
                  value: (_index + 1) / steps.length,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(99),
                  semanticsLabel: 'Setup progress',
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: PageView.builder(
                    controller: _controller,
                    physics: const NeverScrollableScrollPhysics(),
                    onPageChanged: (value) => setState(() => _index = value),
                    itemCount: steps.length,
                    itemBuilder: (context, index) => _SetupPage(
                      data: steps[index],
                      keyboardStatus: widget.keyboardStatus,
                      practiceController: _practiceController,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SetupPageData {
  const _SetupPageData({
    required this.label,
    required this.icon,
    required this.title,
    required this.body,
    required this.action,
  });

  final String label;
  final IconData icon;
  final String title;
  final String body;
  final Widget action;
}

class _SetupActions extends StatelessWidget {
  const _SetupActions({
    required this.primaryLabel,
    required this.primaryIcon,
    required this.onPrimary,
    this.onBack,
    this.secondaryLabel,
    this.secondaryIcon,
    this.onSecondary,
    this.tertiaryLabel,
    this.tertiaryIcon,
    this.onTertiary,
  });

  final String primaryLabel;
  final IconData primaryIcon;
  final VoidCallback onPrimary;
  final VoidCallback? onBack;
  final String? secondaryLabel;
  final IconData? secondaryIcon;
  final VoidCallback? onSecondary;
  final String? tertiaryLabel;
  final IconData? tertiaryIcon;
  final VoidCallback? onTertiary;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (onBack != null)
          TextButton.icon(
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back_rounded),
            label: const Text('Back'),
          ),
        FilledButton.icon(
          onPressed: onPrimary,
          icon: Icon(primaryIcon),
          label: Text(primaryLabel),
        ),
        if (secondaryLabel != null &&
            secondaryIcon != null &&
            onSecondary != null)
          OutlinedButton.icon(
            onPressed: onSecondary,
            icon: Icon(secondaryIcon),
            label: Text(secondaryLabel!),
          ),
        if (tertiaryLabel != null && tertiaryIcon != null && onTertiary != null)
          TextButton.icon(
            onPressed: onTertiary,
            icon: Icon(tertiaryIcon),
            label: Text(tertiaryLabel!),
          ),
      ],
    );
  }
}

class _SetupModelChoice extends StatelessWidget {
  const _SetupModelChoice({
    required this.model,
    required this.downloading,
    required this.progress,
    required this.error,
    required this.onDownload,
    required this.onStop,
    required this.onDiscard,
    required this.onOpenModels,
  });

  final LocalModel model;
  final bool downloading;
  final ValueNotifier<DownloadProgress?>? progress;
  final String? error;
  final VoidCallback onDownload;
  final VoidCallback onStop;
  final VoidCallback onDiscard;
  final VoidCallback onOpenModels;

  @override
  Widget build(BuildContext context) {
    final remote = model.runtime == ModelRuntime.remote;
    final systemManaged = model.runtime == ModelRuntime.appleSpeech;
    final paused = model.hasPartialDownload && !downloading;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                remote
                    ? Icons.cloud_upload_rounded
                    : Icons.offline_bolt_rounded,
                color: AppPalette.accent,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  model.name,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _MetaChip(text: model.sizeLabel),
              if (model.installNote.startsWith('Recommended'))
                const _MetaChip(text: 'Recommended'),
              if (!remote) const _MetaChip(text: 'Offline'),
            ],
          ),
          const SizedBox(height: 10),
          Text(model.description),
          if (downloading && progress != null) ...[
            const SizedBox(height: 12),
            _DownloadProgressView(model: model, progress: progress!),
          ] else if (downloading && systemManaged) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              semanticsLabel: '${model.name} is being installed by iOS',
            ),
            const SizedBox(height: 6),
            Text(
              'iOS is installing this language. It cannot be stopped here.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (paused) ...[
            const SizedBox(height: 12),
            _InlineNotice(text: _partialDownloadNotice(model)),
          ],
          if (error != null && !downloading) ...[
            const SizedBox(height: 12),
            _InlineNotice(text: error!, danger: true),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (downloading && !systemManaged)
                _ActionButton(
                  label: 'Stop downloading ${model.name}',
                  text: 'Stop',
                  icon: Icons.pause_rounded,
                  outlined: true,
                  onPressed: onStop,
                )
              else if (downloading)
                const FilledButton(onPressed: null, child: Text('Installing'))
              else if (remote)
                _ActionButton(
                  label: 'Set up the remote server',
                  text: 'Set up server',
                  icon: Icons.dns_rounded,
                  onPressed: onDownload,
                )
              else if (paused) ...[
                _ActionButton(
                  label: 'Resume ${model.name}',
                  text: 'Resume install',
                  icon: Icons.download_rounded,
                  onPressed: onDownload,
                ),
                _ActionButton(
                  label: 'Delete the partial download of ${model.name}',
                  text: 'Delete download',
                  icon: Icons.delete_outline_rounded,
                  outlined: true,
                  onPressed: onDiscard,
                ),
              ] else
                _ActionButton(
                  label: 'Install ${model.name}',
                  text: 'Install',
                  icon: Icons.download_rounded,
                  onPressed: onDownload,
                ),
              TextButton.icon(
                onPressed: onOpenModels,
                icon: const Icon(Icons.tune_rounded),
                label: const Text('More choices'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SetupModelChoicesSheet extends StatelessWidget {
  const _SetupModelChoicesSheet({
    required this.models,
    required this.selectedModelId,
    required this.downloadingModelIds,
    required this.onDownloadModel,
    required this.onSelectModel,
  });

  final List<LocalModel> models;
  final String selectedModelId;
  final Set<String> downloadingModelIds;
  final ValueChanged<LocalModel> onDownloadModel;

  /// Picks a pack that is already ready, such as a remote server set up
  /// earlier, so setup continues with it.
  final ValueChanged<LocalModel> onSelectModel;

  @override
  Widget build(BuildContext context) {
    final modelPacks = models
        .where((model) => model.kind == ModelKind.transcription)
        .toList(growable: false);
    final sheetHeight = MediaQuery.sizeOf(context).height * 0.72;
    return SafeArea(
      child: SizedBox(
        height: sheetHeight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Model packs',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Every pack here runs on this $_deviceLabel, except the remote server, which sends audio to a server you choose.',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                itemCount: modelPacks.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  color: Colors.white.withValues(alpha: 0.08),
                ),
                itemBuilder: (context, index) {
                  final model = modelPacks[index];
                  final isSelected = model.id == selectedModelId;
                  final isReady =
                      model.state == ModelInstallState.installed ||
                      model.state == ModelInstallState.bundled;
                  final isDownloading = downloadingModelIds.contains(model.id);
                  final isRemote = model.runtime == ModelRuntime.remote;
                  final canInstall =
                      isRemote ||
                      (model.canDownload &&
                          model.supportsIosMajor(_currentIosMajor()));
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      isReady
                          ? Icons.check_circle_rounded
                          : isDownloading
                          ? Icons.downloading_rounded
                          : isRemote
                          ? Icons.cloud_upload_rounded
                          : Icons.download_for_offline_rounded,
                      color: isReady ? AppPalette.accent : AppPalette.sky,
                    ),
                    title: Text(model.name),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _MetaChip(text: model.sizeLabel),
                          _MetaChip(text: _runtimeLabel(model.runtime)),
                          if (isSelected) const _MetaChip(text: 'Selected'),
                        ],
                      ),
                    ),
                    trailing: canInstall && !isReady
                        ? TextButton(
                            onPressed: isDownloading
                                ? null
                                : () {
                                    Navigator.of(context).pop();
                                    onDownloadModel(model);
                                  },
                            child: Text(
                              isDownloading
                                  ? 'Installing'
                                  : isRemote
                                  ? 'Set up'
                                  : 'Install',
                            ),
                          )
                        : isReady && !isSelected
                        ? TextButton(
                            onPressed: () {
                              Navigator.of(context).pop();
                              onSelectModel(model);
                            },
                            child: const Text('Use'),
                          )
                        : null,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _runtimeLabel(ModelRuntime runtime) {
  return switch (runtime) {
    ModelRuntime.whisperKit => 'WhisperKit',
    ModelRuntime.appleSpeech => 'Apple Speech',
    ModelRuntime.sherpaOnnx => 'Sherpa ONNX',
    ModelRuntime.remote => 'Server',
    ModelRuntime.bundled => 'Bundled',
  };
}

class _SetupPage extends StatelessWidget {
  const _SetupPage({
    required this.data,
    required this.keyboardStatus,
    required this.practiceController,
  });

  final _SetupPageData data;
  final KeyboardSetupStatus keyboardStatus;
  final TextEditingController practiceController;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: ListView(
        padding: EdgeInsets.zero,
        key: ValueKey(data.label),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          _Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _PageTitle(data.title, style: theme.textTheme.headlineSmall),
                const SizedBox(height: 10),
                Text(data.body, style: theme.textTheme.bodyLarge),
                const SizedBox(height: 18),
                data.action,
                const SizedBox(height: 20),
                ExcludeSemantics(
                  child: _MiniPhoneFrame(
                    icon: data.icon,
                    title: data.label,
                    verified: keyboardStatus.keyboardSeen,
                  ),
                ),
              ],
            ),
          ),
          if (data.label == 'Keyboard') ...[
            const SizedBox(height: 14),
            _InlineNotice(
              text: keyboardStatus.message,
              positive: keyboardStatus.keyboardSeen,
            ),
            const SizedBox(height: 14),
            const _KeyboardHelpPanel(),
          ],
          if (data.label == 'Practice') ...[
            const SizedBox(height: 14),
            TextField(
              controller: practiceController,
              minLines: 3,
              maxLines: 5,
              scrollPadding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom + 180,
              ),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.keyboard_rounded),
                labelText: 'Practice field',
                hintText: 'Switch to Local Whisper Keyboard and tap Verify',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniPhoneFrame extends StatelessWidget {
  const _MiniPhoneFrame({
    required this.icon,
    required this.title,
    required this.verified,
  });

  final IconData icon;
  final String title;
  final bool verified;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 154,
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF172C35), Color(0xFF2A2540), Color(0xFF16372D)],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            left: 24,
            top: 26,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              width: verified ? 92 : 78,
              height: verified ? 92 : 78,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppPalette.accent.withValues(alpha: 0.14),
                boxShadow: [
                  BoxShadow(
                    color: AppPalette.accent.withValues(alpha: 0.28),
                    blurRadius: 38,
                    spreadRadius: 4,
                  ),
                ],
              ),
              child: Icon(icon, color: AppPalette.accent, size: 38),
            ),
          ),
          Positioned(right: 18, top: 20, child: _MetaChip(text: title)),
          Positioned(
            left: 22,
            right: 22,
            bottom: 22,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 160,
                  height: 12,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.84),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  width: 230,
                  height: 12,
                  decoration: BoxDecoration(
                    color: AppPalette.sky.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _KeyboardHelpPanel extends StatelessWidget {
  const _KeyboardHelpPanel();

  @override
  Widget build(BuildContext context) {
    return _MessagePanel(
      icon: Icons.route_rounded,
      title: 'Keyboard setup path',
      body: Platform.isAndroid
          ? 'Settings opens outside the app. Turn on Local Whisper Keyboard, return here, switch keyboards in the practice field, then tap Verify. The keyboard can insert your latest transcript into any app.'
          : 'Settings opens outside the app. Add Local Whisper Keyboard, return here, switch keyboards in the practice field, then tap Verify. The keyboard does not need Full Access. Some apps block third-party keyboards in secure fields.',
      color: AppPalette.sky,
    );
  }
}

class _LaunchHold extends StatelessWidget {
  const _LaunchHold();

  @override
  Widget build(BuildContext context) {
    return const Material(
      color: AppPalette.background,
      child: SafeArea(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.graphic_eq_rounded,
                color: AppPalette.accent,
                size: 54,
              ),
              SizedBox(height: 18),
              Text(
                'Local Whisper',
                style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
              ),
              SizedBox(height: 8),
              Text(
                'Preparing setup',
                style: TextStyle(color: AppPalette.textSoft, fontSize: 16),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LaunchError extends StatelessWidget {
  const _LaunchError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppPalette.background,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: AppPalette.danger,
                  size: 54,
                ),
                const SizedBox(height: 18),
                Text(
                  'Local Whisper could not start',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 10),
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 8),
                const Text(
                  'Your recordings and settings are not deleted. Try again. If it keeps failing, restart the phone.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
