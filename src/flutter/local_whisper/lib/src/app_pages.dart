// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

part of 'app.dart';

class RecordPage extends StatelessWidget {
  const RecordPage({
    required this.phase,
    required this.level,
    required this.elapsed,
    required this.recordReady,
    required this.result,
    required this.error,
    required this.status,
    required this.selectedMode,
    required this.selectedModel,
    required this.languagePhrase,
    required this.destinationLabel,
    required this.audioLeavesDevice,
    required this.remoteHost,
    required this.languageWarning,
    required this.preparing,
    required this.prepareError,
    required this.hasPendingAudio,
    required this.onStart,
    required this.onOpenModels,
    required this.onStop,
    required this.onCancel,
    required this.onCancelProcessing,
    required this.onRetry,
    required this.onDiscard,
    required this.onCopy,
    super.key,
  });

  final RecorderPhase phase;
  final double level;
  final Duration elapsed;
  final bool recordReady;
  final NativeSpeechResult? result;
  final String? error;
  final NativeSpeechStatus status;
  final DictationMode selectedMode;
  final LocalModel selectedModel;
  final String languagePhrase;
  final String destinationLabel;
  final bool audioLeavesDevice;

  /// The server receiving recordings, while the remote server is selected.
  final String? remoteHost;
  final String? languageWarning;
  final bool preparing;
  final String? prepareError;
  final bool hasPendingAudio;
  final VoidCallback onStart;
  final VoidCallback onOpenModels;
  final VoidCallback onStop;
  final VoidCallback onCancel;
  final VoidCallback onCancelProcessing;
  final VoidCallback onRetry;
  final VoidCallback onDiscard;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recording = phase == RecorderPhase.recording;
    final processing = phase == RecorderPhase.processing;
    final modelBlocked = !recordReady && !recording && !processing;
    final remote = selectedModel.runtime == ModelRuntime.remote;
    final title = switch (phase) {
      RecorderPhase.recording => 'Listening',
      RecorderPhase.processing => 'Transcribing',
      RecorderPhase.result => 'Ready',
      RecorderPhase.error => 'Needs attention',
      RecorderPhase.checking => 'Checking microphone',
      RecorderPhase.idle => modelBlocked ? 'Model needed' : 'Local Whisper',
    };
    final engineLabel = remote && remoteHost != null
        ? 'Remote server at $remoteHost'
        : selectedModel.name;
    final subtitle = modelBlocked
        ? remote
              ? 'Set up the remote server before recording.'
              : 'Install ${selectedModel.name} before recording on this $_deviceLabel.'
        : '$engineLabel $languagePhrase using ${selectedMode.name}.';
    // At the largest text sizes the status sits under the title instead of
    // squeezing it into a narrow column.
    final largeText = _largeText(context);
    final statusPill = _StatusPill(
      status: status,
      recordReady: recordReady,
      preparing: preparing,
      remote: remote,
    );

    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (largeText) ...[
                  _PageTitle(title),
                  const SizedBox(height: 8),
                  Text(subtitle, style: theme.textTheme.bodyLarge),
                  const SizedBox(height: 10),
                  statusPill,
                ] else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _PageTitle(title),
                            const SizedBox(height: 8),
                            Text(subtitle, style: theme.textTheme.bodyLarge),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      statusPill,
                    ],
                  ),
                const SizedBox(height: 12),
                _DestinationLine(
                  label: destinationLabel,
                  leavesDevice: audioLeavesDevice,
                ),
                if (languageWarning != null) ...[
                  const SizedBox(height: 10),
                  _InlineNotice(text: languageWarning!),
                ],
                if (preparing) ...[
                  const SizedBox(height: 10),
                  _InlineNotice(
                    text:
                        'Preparing ${selectedModel.name}. You can start talking now; the text appears when it is ready.',
                  ),
                ] else if (prepareError != null) ...[
                  const SizedBox(height: 10),
                  _InlineNotice(
                    text:
                        '${selectedModel.name} could not be loaded ahead of time: $prepareError',
                  ),
                ],
                const SizedBox(height: 18),
                _RecorderSurface(
                  phase: phase,
                  level: level,
                  elapsed: elapsed,
                  recordReady: recordReady,
                  remote: remote,
                  selectedModelName: selectedModel.name,
                  onTap: recording
                      ? onStop
                      : processing
                      ? null
                      : recordReady
                      ? onStart
                      : onOpenModels,
                  onCancel: recording
                      ? onCancel
                      : processing && hasPendingAudio
                      ? onCancelProcessing
                      : null,
                ),
                const SizedBox(height: 18),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 240),
                  child: error != null && phase == RecorderPhase.error
                      ? _ErrorPanel(
                          key: const ValueKey('error'),
                          message: error!,
                          hasPendingAudio: hasPendingAudio,
                          onRetry: onRetry,
                          onDiscard: onDiscard,
                        )
                      : result != null
                      ? _ResultPanel(
                          key: const ValueKey('result'),
                          result: result!,
                          onCopy: onCopy,
                        )
                      : modelBlocked
                      ? _MessagePanel(
                          key: const ValueKey('model-needed'),
                          icon: remote
                              ? Icons.dns_rounded
                              : Icons.download_for_offline_rounded,
                          title: remote
                              ? 'Set up the server first'
                              : 'Install model first',
                          body: remote
                              ? 'Add the server address and model name, then come back to record.'
                              : 'Recording starts after a model pack is installed on this $_deviceLabel.',
                          color: AppPalette.warning,
                        )
                      : remote
                      ? _MessagePanel(
                          key: const ValueKey('remote-hint'),
                          icon: Icons.cloud_upload_rounded,
                          title: 'Sent to a server',
                          body: [
                            'Each recording is sent to ${remoteHost ?? 'the server'} to be turned into text.',
                            'The text is saved on this $_deviceLabel.',
                            if (audioLeavesDevice)
                              'Choose an on-device model in Models to keep recordings here.',
                          ].join(' '),
                          color: AppPalette.sky,
                        )
                      : _MessagePanel(
                          key: const ValueKey('hint'),
                          icon: Icons.lock_rounded,
                          title: 'Private by default',
                          body:
                              '$destinationLabel The selected model pack transcribes it here.',
                          color: AppPalette.accentSoft,
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DestinationLine extends StatelessWidget {
  const _DestinationLine({required this.label, required this.leavesDevice});

  final String label;
  final bool leavesDevice;

  @override
  Widget build(BuildContext context) {
    final color = leavesDevice ? AppPalette.sky : AppPalette.accentSoft;
    return Row(
      children: [
        Icon(
          leavesDevice ? Icons.cloud_upload_rounded : Icons.lock_rounded,
          size: 18,
          color: color,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

class _RecorderSurface extends StatelessWidget {
  const _RecorderSurface({
    required this.phase,
    required this.level,
    required this.elapsed,
    required this.recordReady,
    required this.remote,
    required this.selectedModelName,
    required this.onTap,
    this.onCancel,
  });

  final RecorderPhase phase;
  final double level;
  final Duration elapsed;
  final bool recordReady;
  final bool remote;
  final String selectedModelName;
  final VoidCallback? onTap;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final recording = phase == RecorderPhase.recording;
    final processing = phase == RecorderPhase.processing;
    final idle = phase == RecorderPhase.idle || phase == RecorderPhase.error;
    final blocked = !recordReady && !recording && !processing;
    final baseSize = recording ? 132.0 + (level.clamp(0, 1) * 28) : 146.0;
    final primaryLabel = recording
        ? 'Stop recording'
        : processing
        ? 'Processing'
        : blocked
        ? remote
              ? 'Set up server'
              : 'Install model'
        : 'Start talking';
    final helper = recording
        ? 'Recording ${_formatElapsed(elapsed)}'
        : processing
        ? remote
              ? 'Sending the recording and waiting for text'
              : 'Transcribing on this $_deviceLabel'
        : blocked
        ? remote
              ? 'Add the server details first. Then tap here and speak.'
              : 'Install $selectedModelName first. Then tap here and speak.'
        : 'Tap the microphone and speak naturally.';
    final actionColor = recording
        ? AppPalette.danger
        : blocked
        ? AppPalette.warning
        : idle
        ? AppPalette.accent
        : AppPalette.sky;
    final semanticLabel = recording
        ? 'Stop recording'
        : processing
        ? 'Processing recording'
        : blocked
        ? remote
              ? 'Open remote server settings'
              : 'Open model downloads'
        : 'Start recording';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(32),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppPalette.surfaceRaised,
            Color(0xFF25283A),
            Color(0xFF14332B),
          ],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: Text(
              recording
                  ? 'Speak now'
                  : processing
                  ? 'Working on it'
                  : blocked
                  ? 'One thing first'
                  : 'Ready when you are',
              key: ValueKey(phase),
              style: Theme.of(context).textTheme.headlineSmall,
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            helper,
            style: Theme.of(context).textTheme.bodyLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          // The outer node carries the tap action itself; excluding the
          // inner button's semantics without one left screen readers with
          // a button they could not press.
          Semantics(
            button: true,
            enabled: onTap != null,
            label: semanticLabel,
            onTap: onTap,
            excludeSemantics: true,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: baseSize,
              height: baseSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: actionColor.withValues(alpha: 0.35),
                    blurRadius: recording ? 48 : 28,
                    spreadRadius: recording ? 10 : 2,
                  ),
                ],
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (!recording && !processing)
                    _BreathingHalo(color: actionColor),
                  FilledButton(
                    onPressed: onTap,
                    style: FilledButton.styleFrom(shape: const CircleBorder()),
                    child: processing
                        ? const SizedBox.square(
                            dimension: 38,
                            child: CircularProgressIndicator(strokeWidth: 4),
                          )
                        : Icon(
                            recording
                                ? Icons.stop_rounded
                                : blocked
                                ? (remote
                                      ? Icons.dns_rounded
                                      : Icons.download_for_offline_rounded)
                                : Icons.mic_rounded,
                            size: 64,
                          ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            primaryLabel,
            style: Theme.of(context).textTheme.titleLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 14),
          _LevelMeter(level: recording ? level : 0, active: recording),
          if (onCancel != null) ...[
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: onCancel,
              icon: const Icon(Icons.close_rounded),
              label: Text(processing ? 'Stop transcribing' : 'Cancel'),
            ),
          ],
        ],
      ),
    );
  }

  static String _formatElapsed(Duration duration) {
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}

class _BreathingHalo extends StatefulWidget {
  const _BreathingHalo({required this.color});

  final Color color;

  @override
  State<_BreathingHalo> createState() => _BreathingHaloState();
}

class _BreathingHaloState extends State<_BreathingHalo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final value = Curves.easeInOut.transform(_controller.value);
        return Container(
          width: 108 + value * 18,
          height: 108 + value * 18,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: widget.color.withValues(alpha: 0.16 + value * 0.14),
              width: 2,
            ),
          ),
        );
      },
    );
  }
}

class _LevelMeter extends StatelessWidget {
  const _LevelMeter({required this.level, required this.active});

  final double level;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final normalized = level.clamp(0, 1);
    return ExcludeSemantics(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: List.generate(9, (index) {
          final threshold = (index + 1) / 9;
          final lit = active && normalized >= threshold * 0.72;
          final height = 8.0 + (index.isEven ? 10.0 : 18.0);
          return AnimatedContainer(
            duration: const Duration(milliseconds: 130),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: 8,
            height: lit ? height + normalized * 12 : 8,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(99),
              color: lit
                  ? AppPalette.accent
                  : Colors.white.withValues(alpha: active ? 0.18 : 0.1),
            ),
          );
        }),
      ),
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({
    required this.message,
    required this.hasPendingAudio,
    required this.onRetry,
    required this.onDiscard,
    super.key,
  });

  final String message;
  final bool hasPendingAudio;
  final VoidCallback onRetry;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.error_outline_rounded, color: AppPalette.danger),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Could not finish',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(message),
                    if (hasPendingAudio) ...[
                      const SizedBox(height: 6),
                      const Text(
                        'The recording is kept. Try again or delete it.',
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (hasPendingAudio) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: onDiscard,
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Delete recording'),
                ),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Try again'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ResultPanel extends StatelessWidget {
  const _ResultPanel({required this.result, required this.onCopy, super.key});

  final NativeSpeechResult result;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final host = result.host;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: AppPalette.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Text ready to copy',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Copy',
                onPressed: () => onCopy(result.transcript),
                icon: const Icon(Icons.copy_rounded),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: SelectableText(
              result.transcript,
              textDirection: _transcriptDirection(result.transcript),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Chip(label: Text('${result.duration.toStringAsFixed(1)}s')),
              Chip(
                label: Text(TranscriptionLanguage.displayName(result.localeId)),
              ),
              if (host != null) Chip(label: Text('Sent to $host')),
            ],
          ),
        ],
      ),
    );
  }
}

class _MessagePanel extends StatelessWidget {
  const _MessagePanel({
    required this.icon,
    required this.title,
    required this.body,
    required this.color,
    super.key,
  });

  final IconData icon;
  final String title;
  final String body;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return _Panel(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(body),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.status,
    required this.recordReady,
    required this.preparing,
    required this.remote,
  });

  final NativeSpeechStatus status;
  final bool recordReady;
  final bool preparing;
  final bool remote;

  @override
  Widget build(BuildContext context) {
    final micReady = status.permissionsGranted;
    final ready = micReady && recordReady && !preparing;
    final color = ready
        ? AppPalette.accent
        : recordReady
        ? AppPalette.sky
        : AppPalette.warning;
    final label = !recordReady
        ? (remote ? 'Server needed' : 'Model needed')
        : preparing
        ? 'Preparing'
        : micReady
        ? 'Ready'
        : 'Check mic';
    return Tooltip(
      message: recordReady
          ? status.message
          : remote
          ? 'Set up the remote server before recording.'
          : 'Install the selected model before recording.',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(99),
          color: color.withValues(alpha: 0.14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              ready
                  ? Icons.offline_bolt_rounded
                  : recordReady
                  ? Icons.mic_external_on_rounded
                  : Icons.download_for_offline_rounded,
              size: 18,
              color: color,
            ),
            const SizedBox(width: 6),
            Text(label),
          ],
        ),
      ),
    );
  }
}

class HistoryPage extends StatelessWidget {
  const HistoryPage({
    required this.searchController,
    required this.entries,
    required this.allEntries,
    required this.onChangedSearch,
    required this.onCopy,
    required this.onRetry,
    required this.onExport,
    required this.onClearAll,
    required this.onDelete,
    super.key,
  });

  final TextEditingController searchController;
  final List<TranscriptEntry> entries;
  final List<TranscriptEntry> allEntries;
  final VoidCallback onChangedSearch;
  final ValueChanged<String> onCopy;
  final ValueChanged<TranscriptEntry> onRetry;
  final VoidCallback onExport;
  final VoidCallback onClearAll;
  final ValueChanged<TranscriptEntry> onDelete;

  @override
  Widget build(BuildContext context) {
    final totalDuration = allEntries.fold<double>(
      0,
      (total, entry) => total + entry.duration,
    );

    return ListView(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        Row(
          children: [
            Expanded(child: const _PageTitle('History')),
            IconButton(
              tooltip: 'Export history',
              onPressed: allEntries.isEmpty ? null : onExport,
              icon: const Icon(Icons.ios_share_rounded),
            ),
            IconButton(
              tooltip: 'Clear history',
              onPressed: allEntries.isEmpty ? null : onClearAll,
              icon: const Icon(Icons.delete_sweep_rounded),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (allEntries.isNotEmpty) ...[
          _HistorySummary(
            entryCount: allEntries.length,
            totalDuration: totalDuration,
            entries: allEntries,
          ),
          const SizedBox(height: 14),
        ],
        TextField(
          controller: searchController,
          onChanged: (_) => onChangedSearch(),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search_rounded),
            hintText: 'Search transcripts, modes, or raw text',
          ),
        ),
        const SizedBox(height: 16),
        if (entries.isEmpty)
          _MessagePanel(
            icon: allEntries.isEmpty
                ? Icons.history_rounded
                : Icons.search_off_rounded,
            title: allEntries.isEmpty
                ? 'No recordings yet'
                : 'No matching recordings',
            body: allEntries.isEmpty
                ? 'Finished dictations appear here and stay on this $_deviceLabel. They are not included in backups.'
                : 'Try a different transcript, mode, or raw text search.',
            color: AppPalette.sky,
          )
        else
          for (final entry in entries) ...[
            _HistoryCard(
              entry: entry,
              onCopy: onCopy,
              onRetry: onRetry,
              onDelete: onDelete,
            ),
            const SizedBox(height: 12),
          ],
      ],
    );
  }
}

/// Month, day and time in the phone's current time zone and its 12 or
/// 24-hour setting.
String _historyDate(BuildContext context, DateTime createdAt) {
  final local = createdAt.toLocal();
  final localizations = MaterialLocalizations.of(context);
  final time = localizations.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '${localizations.formatShortMonthDay(local)}, $time';
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.entry,
    required this.onCopy,
    required this.onRetry,
    required this.onDelete,
  });

  final TranscriptEntry entry;
  final ValueChanged<String> onCopy;
  final ValueChanged<TranscriptEntry> onRetry;
  final ValueChanged<TranscriptEntry> onDelete;

  @override
  Widget build(BuildContext context) {
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The date moves under the mode name when both do not fit, so a
          // large text size never breaks the name mid-word.
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              runSpacing: 2,
              children: [
                Text(
                  entry.modeName,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(_historyDate(context, entry.createdAt)),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(
                entry.onDevice
                    ? Icons.lock_rounded
                    : Icons.cloud_upload_rounded,
                size: 14,
                color: AppPalette.textSoft,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  entry.sourceLabel,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: Text(
              entry.finalText,
              textDirection: _transcriptDirection(entry.finalText),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text('${entry.duration.toStringAsFixed(1)}s'),
              const Spacer(),
              IconButton(
                tooltip: 'Delete transcript',
                onPressed: () => onDelete(entry),
                icon: const Icon(Icons.delete_outline_rounded),
              ),
              IconButton(
                tooltip: 'Re-polish',
                onPressed: () => onRetry(entry),
                icon: const Icon(Icons.auto_fix_high_rounded),
              ),
              IconButton(
                tooltip: 'Copy',
                onPressed: () => onCopy(entry.finalText),
                icon: const Icon(Icons.copy_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HistorySummary extends StatelessWidget {
  const _HistorySummary({
    required this.entryCount,
    required this.totalDuration,
    required this.entries,
  });

  final int entryCount;
  final double totalDuration;
  final List<TranscriptEntry> entries;

  @override
  Widget build(BuildContext context) {
    final entryLabel = entryCount == 1 ? '1 entry' : '$entryCount entries';
    final metrics = [
      _SummaryMetric(
        icon: Icons.receipt_long_rounded,
        label: 'Saved',
        value: entryLabel,
      ),
      _SummaryMetric(
        icon: Icons.timer_rounded,
        label: 'Audio',
        value: _formatDurationSeconds(totalDuration.round()),
      ),
      _SummaryMetric(
        icon: Icons.sd_storage_rounded,
        label: 'History',
        value: _historySizeLabel(entries),
      ),
    ];
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SummaryMetrics(metrics),
          const SizedBox(height: 10),
          Text(
            'Keeps the latest ${HistoryStore.maxEntries} recordings. Older ones are removed automatically.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

// Encoding the whole history on every rebuild is wasteful, so the estimate is
// cached per list instance (lists are replaced, never mutated).
final _historySizeCache = Expando<String>();

String _historySizeLabel(List<TranscriptEntry> entries) {
  final cached = _historySizeCache[entries];
  if (cached != null) return cached;
  final bytes = entries.isEmpty
      ? 0
      : utf8
            .encode(jsonEncode(entries.map((entry) => entry.toJson()).toList()))
            .length;
  final label = bytes == 0 ? '0 B' : formatBytes(bytes);
  _historySizeCache[entries] = label;
  return label;
}

class ModesPage extends StatefulWidget {
  const ModesPage({
    required this.modes,
    required this.selectedMode,
    required this.onSelect,
    required this.onSaveModes,
    super.key,
  });

  final List<DictationMode> modes;
  final DictationMode selectedMode;
  final ValueChanged<DictationMode> onSelect;
  final ValueChanged<List<DictationMode>> onSaveModes;

  @override
  State<ModesPage> createState() => _ModesPageState();
}

class _ModesPageState extends State<ModesPage> {
  Future<void> _editMode([DictationMode? existing]) async {
    final result = await showModalBottomSheet<DictationMode>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _ModeEditorSheet(existing: existing),
    );
    if (result == null) return;
    final modes = [...widget.modes];
    final index = modes.indexWhere((mode) => mode.id == result.id);
    if (index == -1) {
      modes.add(result);
    } else {
      modes[index] = result;
    }
    widget.onSaveModes(modes);
  }

  Future<void> _confirmAndDeleteMode(DictationMode mode) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete mode?'),
        content: Text('Remove the "${mode.name}" custom mode.'),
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
    final modes = widget.modes
        .where((candidate) => candidate.id != mode.id)
        .toList(growable: false);
    widget.onSaveModes(modes.isEmpty ? DictationMode.defaults : modes);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        Row(
          children: [
            Expanded(child: const _PageTitle('Modes')),
            IconButton.filled(
              tooltip: 'Add mode',
              onPressed: () => _editMode(),
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _Panel(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.tune_rounded, color: AppPalette.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Modes are formatting presets applied on this $_deviceLabel after transcription. They do not download or switch models.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        for (final mode in widget.modes) ...[
          _Panel(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(mode.name),
              // A long instruction stays readable in full under Edit; the
              // list keeps each mode to a few lines so its buttons stay in
              // reach.
              subtitle: Text(
                mode.instruction,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!mode.builtIn) ...[
                    IconButton(
                      tooltip: 'Edit ${mode.name}',
                      onPressed: () => _editMode(mode),
                      icon: const Icon(Icons.edit_rounded),
                    ),
                    IconButton(
                      tooltip: 'Delete ${mode.name}',
                      onPressed: () => _confirmAndDeleteMode(mode),
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
                  ],
                  IconButton(
                    tooltip: mode.id == widget.selectedMode.id
                        ? '${mode.name} selected'
                        : 'Select ${mode.name}',
                    onPressed: () => widget.onSelect(mode),
                    icon: Icon(
                      mode.id == widget.selectedMode.id
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                    ),
                  ),
                ],
              ),
              onTap: () => widget.onSelect(mode),
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

/// The add/edit mode sheet. It owns its text fields, so they are released
/// only when the sheet leaves the tree, after its closing animation.
class _ModeEditorSheet extends StatefulWidget {
  const _ModeEditorSheet({this.existing});

  final DictationMode? existing;

  @override
  State<_ModeEditorSheet> createState() => _ModeEditorSheetState();
}

class _ModeEditorSheetState extends State<_ModeEditorSheet> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _instruction = TextEditingController(
    text: widget.existing?.instruction ?? '',
  );
  String? _nameError;
  String? _instructionError;

  @override
  void dispose() {
    _name.dispose();
    _instruction.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final instruction = _instruction.text.trim();
    if (name.isEmpty || instruction.isEmpty) {
      setState(() {
        _nameError = name.isEmpty ? 'Enter a name for this mode.' : null;
        _instructionError = instruction.isEmpty
            ? 'Describe how the text should be formatted.'
            : null;
      });
      return;
    }
    Navigator.pop(
      context,
      DictationMode(
        id:
            widget.existing?.id ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        name: name,
        instruction: instruction,
        builtIn: false,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.existing == null ? 'New mode' : 'Edit mode',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _name,
            decoration: InputDecoration(
              labelText: 'Name',
              errorText: _nameError,
            ),
            onChanged: (_) {
              if (_nameError != null) setState(() => _nameError = null);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _instruction,
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(
              labelText: 'Formatting instruction',
              helperText:
                  'Mention bullets, message, or prompt to pick a format.',
              errorText: _instructionError,
            ),
            onChanged: (_) {
              if (_instructionError != null) {
                setState(() => _instructionError = null);
              }
            },
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_rounded),
            label: const Text('Save'),
          ),
        ],
      ),
    );
  }
}

class ModelsPage extends StatelessWidget {
  const ModelsPage({
    required this.models,
    required this.downloadingModelIds,
    required this.downloadProgress,
    required this.modelErrors,
    required this.preparingModelIds,
    required this.selectedModelId,
    required this.storageBytes,
    required this.remoteSummary,
    required this.onDownload,
    required this.onCancelDownload,
    required this.onDiscardPartial,
    required this.onRemove,
    required this.onSelect,
    required this.onOpenRemote,
    super.key,
  });

  final List<LocalModel> models;
  final Set<String> downloadingModelIds;
  final Map<String, ValueNotifier<DownloadProgress?>> downloadProgress;
  final Map<String, String> modelErrors;
  final Set<String> preparingModelIds;
  final String selectedModelId;
  final int storageBytes;
  final String remoteSummary;
  final ValueChanged<LocalModel> onDownload;
  final ValueChanged<LocalModel> onCancelDownload;
  final ValueChanged<LocalModel> onDiscardPartial;
  final ValueChanged<LocalModel> onRemove;
  final ValueChanged<LocalModel> onSelect;
  final VoidCallback onOpenRemote;

  @override
  Widget build(BuildContext context) {
    final aiModels = models
        .where((model) => model.kind == ModelKind.transcription)
        .toList(growable: false);
    final bundled = models
        .where((model) => model.kind == ModelKind.cleanup)
        .toList(growable: false);
    final installedModels = models
        .where(
          (model) =>
              model.state == ModelInstallState.installed &&
              model.runtime != ModelRuntime.remote &&
              model.runtime != ModelRuntime.bundled,
        )
        .length;
    final iosMajor = _currentIosMajor();
    final recordReady = models.any(
      (model) =>
          model.id == selectedModelId &&
          _canRecordWithModelOnCurrentPlatform(model, iosMajor),
    );

    Widget card(LocalModel model) => _ModelCard(
      model: model,
      iosMajorVersion: iosMajor,
      isSelected: selectedModelId == model.id,
      isDownloading: downloadingModelIds.contains(model.id),
      isPreparing: preparingModelIds.contains(model.id),
      progress: downloadProgress[model.id],
      error: modelErrors[model.id],
      remoteSummary: remoteSummary,
      onDownload: onDownload,
      onCancelDownload: onCancelDownload,
      onDiscardPartial: onDiscardPartial,
      onRemove: onRemove,
      onSelect: onSelect,
      onOpenRemote: onOpenRemote,
    );

    return ListView(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        const _PageTitle('Models'),
        const SizedBox(height: 8),
        Text(
          'Choose how recordings are turned into text. Packs run on this $_deviceLabel; the remote server sends audio to a server you choose.',
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: 16),
        _ModelsSummary(
          installedModels: installedModels,
          storageBytes: storageBytes,
          recordReady: recordReady,
        ),
        const SizedBox(height: 10),
        _Panel(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.folder_rounded, color: AppPalette.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Packs are kept in this app\'s private storage on this $_deviceLabel and are not included in backups. Removing a pack frees its space.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text('Transcription', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        for (final model in aiModels) ...[
          card(model),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 8),
        Text('Bundled engines', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        for (final model in bundled) ...[
          card(model),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class _ModelsSummary extends StatelessWidget {
  const _ModelsSummary({
    required this.installedModels,
    required this.storageBytes,
    required this.recordReady,
  });

  final int installedModels;
  final int storageBytes;
  final bool recordReady;

  @override
  Widget build(BuildContext context) {
    return _Panel(
      child: _SummaryMetrics([
        _SummaryMetric(
          icon: Icons.inventory_2_rounded,
          label: 'Installed',
          value: '$installedModels',
        ),
        _SummaryMetric(
          icon: Icons.sd_storage_rounded,
          label: 'Storage',
          value: storageBytes == 0 ? '0 MB' : formatBytes(storageBytes),
        ),
        _SummaryMetric(
          icon: recordReady
              ? Icons.mic_external_on_rounded
              : Icons.download_for_offline_rounded,
          label: 'Recorder',
          value: recordReady ? 'Ready' : 'Needs a model',
        ),
      ]),
    );
  }
}

/// Summary figures side by side, or stacked at the largest text sizes so
/// each value keeps whole words.
class _SummaryMetrics extends StatelessWidget {
  const _SummaryMetrics(this.metrics);

  final List<_SummaryMetric> metrics;

  @override
  Widget build(BuildContext context) {
    if (_largeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (index, metric) in metrics.indexed) ...[
            if (index > 0) const SizedBox(height: 12),
            metric,
          ],
        ],
      );
    }
    return Row(
      children: [
        for (final (index, metric) in metrics.indexed) ...[
          if (index > 0) const SizedBox(width: 12),
          Expanded(child: metric),
        ],
      ],
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$label $value',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: AppPalette.accent, size: 20),
          const SizedBox(height: 8),
          Text(value, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 2),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _DownloadProgressView extends StatelessWidget {
  const _DownloadProgressView({required this.model, required this.progress});

  final LocalModel model;
  final ValueNotifier<DownloadProgress?> progress;

  @override
  Widget build(BuildContext context) {
    // Only this widget listens, so progress updates never rebuild the app.
    return ValueListenableBuilder<DownloadProgress?>(
      valueListenable: progress,
      builder: (context, value, _) {
        final text = _progressText(value);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinearProgressIndicator(
              value: value?.fraction,
              semanticsLabel: '${model.name} download progress',
            ),
            const SizedBox(height: 6),
            Text(text, style: Theme.of(context).textTheme.bodySmall),
          ],
        );
      },
    );
  }

  String _progressText(DownloadProgress? value) {
    if (value == null) return 'Starting the download';
    return switch (value.status) {
      DownloadStatus.preparing => 'Checking what to download',
      DownloadStatus.verifying =>
        'Checking downloaded files. ${formatBytes(value.receivedBytes)} of ${formatBytes(value.totalBytes)}',
      DownloadStatus.waitingToRetry =>
        'The connection dropped. Trying again in ${value.retryInSeconds ?? 0} s.',
      DownloadStatus.downloading =>
        value.totalBytes <= 0
            ? 'Downloading'
            : '${formatBytes(value.receivedBytes)} of ${formatBytes(value.totalBytes)}',
    };
  }
}

class _ModelCard extends StatelessWidget {
  const _ModelCard({
    required this.model,
    required this.iosMajorVersion,
    required this.isSelected,
    required this.isDownloading,
    required this.isPreparing,
    required this.progress,
    required this.error,
    required this.remoteSummary,
    required this.onDownload,
    required this.onCancelDownload,
    required this.onDiscardPartial,
    required this.onRemove,
    required this.onSelect,
    required this.onOpenRemote,
  });

  final LocalModel model;
  final int iosMajorVersion;
  final bool isSelected;
  final bool isDownloading;
  final bool isPreparing;
  final ValueNotifier<DownloadProgress?>? progress;
  final String? error;
  final String remoteSummary;
  final ValueChanged<LocalModel> onDownload;
  final ValueChanged<LocalModel> onCancelDownload;
  final ValueChanged<LocalModel> onDiscardPartial;
  final ValueChanged<LocalModel> onRemove;
  final ValueChanged<LocalModel> onSelect;
  final VoidCallback onOpenRemote;

  bool get _isRemote => model.runtime == ModelRuntime.remote;

  @override
  Widget build(BuildContext context) {
    final stateLabel = _isRemote
        ? (model.state == ModelInstallState.installed ? 'Set up' : 'Not set up')
        : switch (model.state) {
            ModelInstallState.bundled => 'Bundled',
            ModelInstallState.installed => 'Installed',
            ModelInstallState.notInstalled =>
              model.hasPartialDownload
                  ? (model.needsRepair ? 'Needs repair' : 'Paused')
                  : 'Not installed',
            ModelInstallState.unavailable => 'Unavailable',
          };
    final effectiveLabel = isDownloading
        ? 'Downloading'
        : isPreparing
        ? 'Preparing'
        : isSelected && model.state == ModelInstallState.installed
        ? 'Selected'
        : stateLabel;
    final canSelect =
        _canRecordWithModelOnCurrentPlatform(model, iosMajorVersion) &&
        !isDownloading;
    final unavailableReason =
        !Platform.isAndroid && !model.supportsIosMajor(iosMajorVersion)
        ? 'Requires iOS ${model.minimumIosMajor} or later.'
        : null;

    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(switch (model.runtime) {
                ModelRuntime.remote => Icons.cloud_upload_rounded,
                ModelRuntime.bundled => Icons.offline_bolt_rounded,
                _ => Icons.graphic_eq_rounded,
              }),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  model.name,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Chip(label: Text(effectiveLabel)),
            ],
          ),
          const SizedBox(height: 10),
          Text(model.description),
          if (_isRemote) ...[
            const SizedBox(height: 8),
            Text(remoteSummary, style: Theme.of(context).textTheme.bodySmall),
          ] else if (model.installNote.isNotEmpty &&
              unavailableReason == null) ...[
            const SizedBox(height: 8),
            Text(
              model.installNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (unavailableReason != null) ...[
            const SizedBox(height: 8),
            _InlineNotice(text: unavailableReason),
          ],
          if (model.hasPartialDownload && !isDownloading) ...[
            const SizedBox(height: 8),
            _InlineNotice(text: _partialDownloadNotice(model)),
          ],
          if (error != null && !isDownloading) ...[
            const SizedBox(height: 8),
            _InlineNotice(text: error!, danger: true),
          ],
          const SizedBox(height: 12),
          if (isDownloading && progress != null) ...[
            _DownloadProgressView(model: model, progress: progress!),
            const SizedBox(height: 10),
          ] else if (isDownloading) ...[
            LinearProgressIndicator(
              semanticsLabel: '${model.name} is being installed by iOS',
            ),
            const SizedBox(height: 10),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _MetaChip(text: model.sizeLabel),
              _MetaChip(text: _runtimeLabel(model.runtime)),
              if (!_isRemote && model.runtime != ModelRuntime.bundled)
                _MetaChip(
                  text: Platform.isAndroid
                      ? 'On this phone'
                      : 'iOS ${model.minimumIosMajor}+',
                ),
              if (model.installedFiles > 0)
                _MetaChip(text: '${model.installedFiles} files'),
              if (model.installedBytes > 0)
                _MetaChip(text: formatBytes(model.installedBytes)),
            ],
          ),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: _actions(canSelect),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _actions(bool canSelect) {
    if (isDownloading) {
      if (model.runtime == ModelRuntime.appleSpeech) {
        return const [Text('iOS is installing this language')];
      }
      return [
        _ActionButton(
          label: 'Stop downloading ${model.name}',
          text: 'Stop',
          icon: Icons.pause_rounded,
          outlined: true,
          onPressed: () => onCancelDownload(model),
        ),
      ];
    }

    if (_isRemote) {
      return [
        _ActionButton(
          label: 'Remote server settings',
          text: model.state == ModelInstallState.installed
              ? 'Server settings'
              : 'Set up',
          icon: Icons.dns_rounded,
          outlined: model.state == ModelInstallState.installed,
          onPressed: onOpenRemote,
        ),
        if (model.state == ModelInstallState.installed)
          _ActionButton(
            label: isSelected ? '${model.name} selected' : 'Use ${model.name}',
            text: isSelected ? 'Selected' : 'Use',
            icon: Icons.check_circle_rounded,
            onPressed: isSelected ? null : () => onSelect(model),
          ),
      ];
    }

    if (model.canDownload && model.supportsIosMajor(iosMajorVersion)) {
      final resume = model.hasPartialDownload;
      return [
        if (resume)
          _ActionButton(
            label: 'Delete the partial download of ${model.name}',
            text: 'Delete',
            icon: Icons.delete_outline_rounded,
            outlined: true,
            onPressed: () => onDiscardPartial(model),
          ),
        _ActionButton(
          label: resume ? 'Resume ${model.name}' : 'Download ${model.name}',
          text: resume ? 'Resume' : 'Download',
          icon: Icons.download_rounded,
          onPressed: () => onDownload(model),
        ),
      ];
    }

    final actions = <Widget>[];
    if (canSelect) {
      actions.add(
        _ActionButton(
          label: isSelected ? '${model.name} selected' : 'Use ${model.name}',
          text: isSelected ? 'Selected' : 'Use',
          icon: Icons.check_circle_rounded,
          onPressed: isSelected ? null : () => onSelect(model),
        ),
      );
    }
    if (model.canRemove) {
      actions.add(
        _ActionButton(
          label: 'Remove ${model.name}',
          text: 'Remove',
          icon: Icons.delete_outline_rounded,
          outlined: true,
          onPressed: () => onRemove(model),
        ),
      );
    }
    // Only the bundled engine is always there. A pack the system reports as
    // unavailable already says so in its status chip.
    if (actions.isEmpty && model.runtime == ModelRuntime.bundled) {
      actions.add(const Text('Always available'));
    }
    return actions;
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Chip(
      visualDensity: VisualDensity.compact,
      label: Text(text),
      side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      backgroundColor: Colors.white.withValues(alpha: 0.04),
    );
  }
}

/// A button whose spoken label names the model it acts on. The semantics
/// node carries the tap action itself so screen readers can press it.
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.text,
    required this.icon,
    required this.onPressed,
    this.outlined = false,
  });

  final String label;
  final String text;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final button = outlined
        ? OutlinedButton.icon(
            onPressed: onPressed,
            icon: Icon(icon),
            label: Text(text),
          )
        : FilledButton.icon(
            onPressed: onPressed,
            icon: Icon(icon),
            label: Text(text),
          );
    return Semantics(
      container: true,
      button: true,
      enabled: onPressed != null,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: Tooltip(message: label, excludeFromSemantics: true, child: button),
    );
  }
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({
    required this.settings,
    required this.status,
    required this.keyboardStatus,
    required this.languageWarning,
    required this.remoteSummary,
    required this.onChanged,
    required this.onRefreshStatus,
    required this.onRunSetup,
    required this.onOpenRemote,
    super.key,
  });

  final AppSettings settings;
  final NativeSpeechStatus status;
  final KeyboardSetupStatus keyboardStatus;
  final String? languageWarning;
  final String remoteSummary;
  final AppSettingsMutator onChanged;
  final VoidCallback onRefreshStatus;
  final VoidCallback onRunSetup;
  final VoidCallback onOpenRemote;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        Row(
          children: [
            Expanded(child: const _PageTitle('Settings')),
            IconButton(
              tooltip: 'Refresh status',
              onPressed: onRefreshStatus,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Setup guide',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                'Replay the first-run guide for model, microphone, and keyboard setup.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: onRunSetup,
                icon: const Icon(Icons.play_circle_rounded),
                label: const Text('Run setup again'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Privacy', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 10),
              _PresetSelector(settings: settings, onChanged: onChanged),
              const Divider(height: 28),
              _LanguageField(settings: settings, onChanged: onChanged),
              if (languageWarning != null) ...[
                const SizedBox(height: 10),
                _InlineNotice(text: languageWarning!),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Remote server',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                'Optional. Sends recordings to a speech-to-text server you choose instead of transcribing on this $_deviceLabel.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 8),
              Text(remoteSummary, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: onOpenRemote,
                icon: const Icon(Icons.dns_rounded),
                label: const Text('Remote server settings'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Output', style: Theme.of(context).textTheme.titleLarge),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.copy_rounded),
                title: const Text('Auto-copy result'),
                subtitle: Text(
                  Platform.isAndroid
                      ? 'Copy finished text after every recording. It is marked private so the clipboard preview hides it.'
                      : 'Copy finished text after every recording. The copy stays on this $_deviceLabel and is not shared with your other devices.',
                ),
                value: settings.autoCopy,
                onChanged: (value) =>
                    onChanged((current) => current.copyWith(autoCopy: value)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.auto_fix_high_rounded),
                title: const Text('Smart punctuation cleanup'),
                subtitle: const Text(
                  'Say comma, period, question mark or new line to insert them, and tidy spacing and capitals.',
                ),
                value: settings.smartPunctuation,
                onChanged: (value) => onChanged(
                  (current) => current.copyWith(smartPunctuation: value),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.cleaning_services_rounded),
                title: const Text('Remove filler words'),
                subtitle: const Text('Drop um, uh and similar sounds.'),
                value: settings.removeFillers,
                onChanged: (value) => onChanged(
                  (current) => current.copyWith(removeFillers: value),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Keyboard', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              _InlineNotice(
                text: keyboardStatus.message,
                positive: keyboardStatus.keyboardSeen,
              ),
              if (Platform.isAndroid) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.vibration_rounded),
                  title: const Text('Keyboard haptics'),
                  subtitle: const Text('Vibrate briefly on each key.'),
                  value: settings.keyboardHaptics,
                  onChanged: (value) => onChanged(
                    (current) => current.copyWith(keyboardHaptics: value),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.bolt_rounded),
                  title: const Text('Keyboard punctuation keys'),
                  subtitle: const Text('Show comma, period and other keys.'),
                  value: settings.keyboardQuickInsert,
                  onChanged: (value) => onChanged(
                    (current) => current.copyWith(keyboardQuickInsert: value),
                  ),
                ),
              ] else ...[
                const SizedBox(height: 10),
                Text(
                  'The $_deviceLabel keyboard works without Full Access, so it cannot read your transcripts or these settings. Copy text here and paste it.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        _Panel(
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            leading: const Icon(Icons.timer_rounded),
            title: Text(
              'Recording limits',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            subtitle: const Text('Reject very short clips and stop long ones.'),
            children: [
              const SizedBox(height: 8),
              _NumberSetting(
                label: 'Shortest recording',
                value: settings.minRecordingSeconds,
                min: AppSettings.minRecordingSecondsFloor,
                max: AppSettings.minRecordingSecondsCeil,
                divisions: 47,
                display: (value) => '${value.toStringAsFixed(1)} s',
                onChanged: (value) => onChanged(
                  (current) => current.copyWith(minRecordingSeconds: value),
                ),
              ),
              _NumberSetting(
                label: 'Stop automatically after',
                value: settings.maxRecordingSeconds.toDouble(),
                min: AppSettings.maxRecordingSecondsFloor.toDouble(),
                max: AppSettings.maxRecordingSecondsCeil.toDouble(),
                divisions: 119,
                display: (value) => _formatDurationSeconds(value.round()),
                onChanged: (value) => onChanged(
                  (current) =>
                      current.copyWith(maxRecordingSeconds: value.round()),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _MessagePanel(
          icon: status.permissionsGranted
              ? Icons.mic_rounded
              : Icons.warning_amber_rounded,
          title: status.permissionsGranted
              ? 'Microphone allowed'
              : 'Microphone not allowed',
          body: status.message,
          color: status.permissionsGranted
              ? AppPalette.accent
              : AppPalette.warning,
        ),
      ],
    );
  }
}

class _LanguageField extends StatelessWidget {
  const _LanguageField({required this.settings, required this.onChanged});

  final AppSettings settings;
  final AppSettingsMutator onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      // Rebuilt when the language changes elsewhere (the remote server page
      // edits the same setting).
      key: ValueKey(settings.localeId),
      initialValue: settings.localeId,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Transcription language'),
      items: [
        for (final language in TranscriptionLanguage.all)
          DropdownMenuItem(value: language.id, child: Text(language.label)),
      ],
      onChanged: (value) {
        if (value != null) {
          onChanged((current) => current.copyWith(localeId: value));
        }
      },
    );
  }
}

class _PresetSelector extends StatelessWidget {
  const _PresetSelector({required this.settings, required this.onChanged});

  final AppSettings settings;
  final AppSettingsMutator onChanged;

  @override
  Widget build(BuildContext context) {
    final manual = !settings.autoCopy && !settings.removeFillers;
    final balanced =
        settings.autoCopy &&
        settings.smartPunctuation &&
        settings.removeFillers;
    final active = manual
        ? 'Manual'
        : balanced
        ? 'Balanced'
        : 'Custom';

    return SegmentedButton<String>(
      segments: const [
        ButtonSegment(
          value: 'Balanced',
          icon: Icon(Icons.auto_awesome_rounded),
          label: _SegmentLabel('Auto'),
        ),
        ButtonSegment(
          value: 'Manual',
          icon: Icon(Icons.back_hand_rounded),
          label: _SegmentLabel('Manual'),
        ),
        // Shows when the switches below match neither preset; it cannot be
        // picked because it has no fixed values of its own.
        ButtonSegment(
          value: 'Custom',
          icon: Icon(Icons.tune_rounded),
          label: _SegmentLabel('Custom'),
          enabled: false,
        ),
      ],
      selected: {active},
      onSelectionChanged: (selection) {
        final value = selection.single;
        if (value == 'Balanced') {
          onChanged(
            (current) => current.copyWith(
              autoCopy: true,
              smartPunctuation: true,
              removeFillers: true,
            ),
          );
        } else if (value == 'Manual') {
          onChanged(
            (current) => current.copyWith(
              autoCopy: false,
              smartPunctuation: true,
              removeFillers: false,
            ),
          );
        }
      },
    );
  }
}

/// A segment label shrinks to fit its segment instead of breaking the word
/// across lines at large text sizes.
class _SegmentLabel extends StatelessWidget {
  const _SegmentLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(text, maxLines: 1, softWrap: false),
    );
  }
}

class _NumberSetting extends StatelessWidget {
  const _NumberSetting({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.display,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String Function(double value) display;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final shown = display(value);
    // Label and value sit above the slider so large text wraps instead of
    // squeezing the slider to nothing.
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(label)),
              const SizedBox(width: 8),
              Text(shown),
            ],
          ),
          Slider(
            min: min,
            max: max,
            divisions: divisions,
            value: value.clamp(min, max),
            label: shown,
            semanticFormatterCallback: display,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

String _formatDurationSeconds(int seconds) {
  if (seconds < 60) return '${seconds}s';
  final minutes = seconds ~/ 60;
  final remainder = seconds % 60;
  if (remainder == 0) return '${minutes}m';
  return '${minutes}m ${remainder}s';
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({
    required this.text,
    this.danger = false,
    this.positive = false,
  });

  final String text;
  final bool danger;

  /// A confirmation, such as a verified keyboard, rather than a warning.
  final bool positive;

  @override
  Widget build(BuildContext context) {
    final border = danger
        ? AppPalette.danger
        : positive
        ? AppPalette.accent
        : const Color(0xFFE0A445);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: danger
            ? const Color(0xFF2A1416)
            : positive
            ? AppPalette.accent.withValues(alpha: 0.08)
            : const Color(0xFF211A12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border.withValues(alpha: 0.35)),
      ),
      child: Text(text, style: Theme.of(context).textTheme.bodySmall),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppPalette.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: SizedBox(
        width: double.infinity,
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    );
  }
}

class AppTheme {
  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppPalette.accent,
      brightness: Brightness.dark,
      surface: AppPalette.background,
    );
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      scaffoldBackgroundColor: AppPalette.background,
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: AppPalette.nav,
        indicatorColor: Color(0xFF254237),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppPalette.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      textTheme: const TextTheme(
        displaySmall: TextStyle(fontSize: 34, fontWeight: FontWeight.w800),
        headlineMedium: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
        headlineSmall: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
        titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        bodyLarge: TextStyle(fontSize: 16, color: AppPalette.textSoft),
      ),
    );
  }
}

final _strongLetter = RegExp(r'\p{L}', unicode: true);

bool _isRightToLeftRune(int rune) =>
    (rune >= 0x0590 && rune <= 0x08FF) ||
    (rune >= 0xFB1D && rune <= 0xFDFF) ||
    (rune >= 0xFE70 && rune <= 0xFEFF) ||
    (rune >= 0x10800 && rune <= 0x10FFF) ||
    (rune >= 0x1E800 && rune <= 0x1EFFF);

/// A transcript in Persian, Arabic or Hebrew reads right to left inside the
/// left-to-right app. As with dir="auto" on the web, the first letter decides
/// the direction, so alignment and end punctuation follow the text.
TextDirection _transcriptDirection(String text) {
  for (final rune in text.runes) {
    if (_strongLetter.hasMatch(String.fromCharCode(rune))) {
      return _isRightToLeftRune(rune) ? TextDirection.rtl : TextDirection.ltr;
    }
  }
  return TextDirection.ltr;
}

/// Whether the person chose one of the larger accessibility text sizes, where
/// side-by-side layouts no longer leave room for whole words.
bool _largeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) > 16;

/// Page titles grow with Dynamic Type up to 1.5x, about where iOS stops
/// growing its own large titles, so a title word never breaks across lines
/// at the accessibility text sizes.
class _PageTitle extends StatelessWidget {
  const _PageTitle(this.text, {this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.5,
      child: Text(
        text,
        style: style ?? Theme.of(context).textTheme.displaySmall,
      ),
    );
  }
}

/// What a pack with files in its staging folder says on its card.
String _partialDownloadNotice(LocalModel model) => model.needsRepair
    ? 'A file of this pack failed its check, so it cannot be used. Tap Resume to repair it; only the files that failed are downloaded again.'
    : 'Download paused at ${formatBytes(model.partialBytes)} of ${formatBytes(model.downloadBytes)}. The part already downloaded is kept on this $_deviceLabel.';

/// The confirming button of a destructive dialog. It accepts taps only once
/// the dialog has fully appeared, so a quick double tap on the button that
/// opened the dialog cannot also confirm it.
class _ConfirmButton extends StatelessWidget {
  const _ConfirmButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null) {
      return FilledButton(onPressed: onPressed, child: Text(label));
    }
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) => FilledButton(
        onPressed: animation.status == AnimationStatus.completed
            ? onPressed
            : null,
        child: Text(label),
      ),
    );
  }
}
