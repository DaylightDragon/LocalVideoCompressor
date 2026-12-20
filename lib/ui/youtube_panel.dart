import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../app_controller.dart';
import '../formatting.dart';
import '../l10n.dart';
import '../models.dart';
import '../youtube.dart';
import 'widgets.dart';

/// Dedicated browser tab for YouTube / Shorts links:
/// - "Link": metadata from yt-dlp, source/audio track, compression forecast,
///   fixed download/action bar at the bottom;
/// - "Downloaded": videos persisted in the single downloads folder, reusable
///   for compression or deletion.
class YouTubePanel extends StatefulWidget {
  const YouTubePanel({super.key, required this.controller});

  final AppController controller;

  @override
  State<YouTubePanel> createState() => _YouTubePanelState();
}

class _YouTubePanelState extends State<YouTubePanel> {
  late final TextEditingController _urlController;
  late final TextEditingController _rangeStartController;
  late final TextEditingController _rangeEndController;
  final FocusNode _urlFocus = FocusNode(debugLabel: 'youtube-url');
  bool _libraryMode = false;
  late int _lastRangeResetToken;
  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: c.youtubeInput);
    _rangeStartController = TextEditingController(text: c.youtubeRangeStartText);
    _rangeEndController = TextEditingController(text: c.youtubeRangeEndText);
    _lastRangeResetToken = c.youtubeRangeResetToken;
    c.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    c.removeListener(_onControllerChanged);
    _urlController.dispose();
    _rangeStartController.dispose();
    _rangeEndController.dispose();
    _urlFocus.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final input = c.youtubeInput;
    if (input != _urlController.text && !_urlFocus.hasFocus) {
      _urlController.value = TextEditingValue(
        text: input,
        selection: TextSelection.collapsed(offset: input.length),
      );
    }
    if (c.youtubeRangeResetToken != _lastRangeResetToken) {
      _lastRangeResetToken = c.youtubeRangeResetToken;
      final start = c.youtubeRangeStartText;
      if (_rangeStartController.text != start) _rangeStartController.text = start;
      final end = c.youtubeRangeEndText;
      if (_rangeEndController.text != end) _rangeEndController.text = end;
    }
  }

  void _submit() {
    final text = _urlController.text.trim();
    _urlFocus.unfocus();
    unawaited(c.inspectYouTube(text));
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      _snack(S.youtubeClipboardEmpty);
      return;
    }
    if (!looksLikeYouTubeText(text) && extractYouTubeVideoId(text) == null) {
      _snack(S.youtubeClipboardNotLink);
      return;
    }
    final normalized = extractYouTubeUrl(text) ?? text;
    _urlController.value = TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(offset: normalized.length),
    );
    _urlFocus.unfocus();
    unawaited(c.inspectYouTube(normalized));
  }

  void _snack(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message, style: const TextStyle(fontWeight: FontWeight.w600)),
        behavior: SnackBarBehavior.floating,
        backgroundColor: ClipColors.ink,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  void _showLibrary() {
    c.refreshYouTubeLibrary();
    setState(() => _libraryMode = true);
  }

  void _showLink() {
    setState(() => _libraryMode = false);
  }

  @override
  Widget build(BuildContext context) {
    final info = c.youtubeInfo;
    return ColoredBox(
      color: const Color(0xFFF7F8FA),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(),
                const SizedBox(height: 10),
                _buildTabs(),
                if (!_libraryMode) ...[
                  const SizedBox(height: 10),
                  _buildInputRow(),
                  if (c.youtubeInfo != null) ...[
                    const SizedBox(height: 6),
                    _buildRangeRow(),
                  ],
                ],
              ],
            ),
          ),
          const Divider(height: 1, color: ClipColors.divider),
          Expanded(
            child: _libraryMode
                ? _buildLibrary()
                : SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
                    child: _buildBody(),
                  ),
          ),
          if (!_libraryMode && c.ytDlpAvailable && info != null) _buildActionFooter(info),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: ClipColors.border),
          ),
          alignment: Alignment.center,
          child: const Icon(Icons.smart_display_rounded, size: 17, color: Color(0xFFD32F2F)),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                S.youtubeTabTitle,
                style: const TextStyle(
                  fontSize: 13.8,
                  fontWeight: FontWeight.w800,
                  color: ClipColors.text,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                Platform.isAndroid ? S.youtubeTabHintMobile : S.youtubeTabHint,
                maxLines: Platform.isAndroid ? 3 : 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10.2,
                  fontWeight: FontWeight.w500,
                  color: ClipColors.muted,
                  height: 1.22,
                ),
              ),
            ],
          ),
        ),
        if (!_libraryMode && c.youtubeInfo != null) ...[
          const SizedBox(width: 8),
          IconAction(
            icon: Icons.open_in_new_rounded,
            tooltip: S.youtubeOpenPageButton,
            size: 28,
            iconSize: 16,
            onPressed: () => unawaited(c.openYouTubePage()),
          ),
        ],
      ],
    );
  }

  Widget _buildTabs() {
    return Row(
      children: [
        Expanded(
          child: _SubTabButton(
            label: S.youtubeTabLink,
            icon: Icons.link_rounded,
            active: !_libraryMode,
            onTap: _showLink,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _SubTabButton(
            label: S.youtubeTabLibraryCount(c.youtubeLibrary.length),
            icon: Icons.download_rounded,
            active: _libraryMode,
            onTap: _showLibrary,
          ),
        ),
      ],
    );
  }

  InputDecoration _fieldDecoration() {
    OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(3),
          borderSide: BorderSide(color: color, width: width),
        );
    return InputDecoration(
      isDense: true,
      hintText: S.youtubeUrlHint,
      hintStyle: const TextStyle(fontSize: 11.6, color: ClipColors.faint, fontWeight: FontWeight.w500),
      prefixIcon: const Icon(Icons.link_rounded, size: 18, color: ClipColors.muted),
      prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 32),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      filled: true,
      fillColor: Colors.white,
      enabledBorder: border(ClipColors.border, 1),
      focusedBorder: border(ClipColors.accent, 1.4),
      disabledBorder: border(ClipColors.divider, 1),
    );
  }

  Widget _buildInputRow() {
    final inputEnabled = c.ytDlpAvailable && !c.youtubeLoading && !c.youtubeDownloading;
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _urlController,
            focusNode: _urlFocus,
            enabled: inputEnabled,
            style: const TextStyle(fontSize: 12.4, fontWeight: FontWeight.w500, color: ClipColors.text),
            decoration: _fieldDecoration(),
            onSubmitted: (_) => _submit(),
          ),
        ),
        const SizedBox(width: 6),
        SecondaryButton(
          label: S.youtubePasteButton,
          icon: Icons.content_paste_rounded,
          height: 34,
          fontSize: 11.8,
          iconSize: 14,
          horizontalPadding: 9,
          onPressed: inputEnabled ? () => unawaited(_pasteFromClipboard()) : null,
        ),
        const SizedBox(width: 5),
        PrimaryButton(
          label: S.youtubeCheckButton,
          icon: Icons.search_rounded,
          height: 34,
          fontSize: 12.0,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          onPressed: inputEnabled ? _submit : null,
        ),
      ],
    );
  }

  Widget _buildRangeRow() {
    final enabled = c.ytDlpAvailable && !c.youtubeLoading && !c.youtubeDownloading;
    final error = c.youtubeRangeError;
    InputDecoration decoration(String hint) => InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: const TextStyle(fontSize: 11.2, color: ClipColors.faint, fontWeight: FontWeight.w500),
          contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
          filled: true,
          fillColor: Colors.white,
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(3),
            borderSide: const BorderSide(color: ClipColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(3),
            borderSide: const BorderSide(color: ClipColors.accent, width: 1.4),
          ),
          disabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(3),
            borderSide: const BorderSide(color: ClipColors.divider),
          ),
        );
    void onChanged(String _) {
      c.setYouTubeRangeInputs(_rangeStartController.text, _rangeEndController.text);
    }

    return Row(
      children: [
        const Icon(Icons.timer_outlined, size: 15, color: ClipColors.muted),
        const SizedBox(width: 6),
        Text(
          S.youtubeRangeLabel,
          style: const TextStyle(
            fontSize: 11.0,
            fontWeight: FontWeight.w700,
            color: ClipColors.textSecondary,
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 112,
          child: TextField(
            controller: _rangeStartController,
            enabled: enabled,
            style: const TextStyle(fontSize: 11.6, fontWeight: FontWeight.w600, color: ClipColors.text),
            decoration: decoration(S.youtubeRangeStartHint),
            onChanged: onChanged,
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 6),
          child: Text('–', style: TextStyle(fontSize: 12, color: ClipColors.muted, fontWeight: FontWeight.w600)),
        ),
        SizedBox(
          width: 112,
          child: TextField(
            controller: _rangeEndController,
            enabled: enabled,
            style: const TextStyle(fontSize: 11.6, fontWeight: FontWeight.w600, color: ClipColors.text),
            decoration: decoration(S.youtubeRangeEndHint),
            onChanged: onChanged,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            error ?? S.youtubeRangeHint,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.2,
              fontWeight: FontWeight.w500,
              color: error != null ? ClipColors.danger : ClipColors.muted,
              height: 1.25,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBody() {
    if (!c.ytDlpAvailable) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (c.youtubeLoading) ...[_buildLoading(), const SizedBox(height: 8)],
          if (c.youtubeError != null && !c.youtubeLoading) ...[
            _buildErrorCard(),
            const SizedBox(height: 8),
          ],
          _buildYtDlpMissing(),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (c.youtubeLoading) _buildLoading(),
        if (c.youtubeError != null && !c.youtubeLoading) ...[
          _buildErrorCard(),
          const SizedBox(height: 8),
        ],
        if (c.youtubeInfo != null) _buildInfo(c.youtubeInfo!),
      ],
    );
  }

  Widget _buildYtDlpMissing() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E7),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xFFE7C26C)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.extension_off_rounded, size: 17, color: Color(0xFF8A5A00)),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  S.youtubeMissingTitle,
                  style: const TextStyle(fontSize: 12.6, fontWeight: FontWeight.w800, color: Color(0xFF6B4600)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            S.youtubeMissingBody(c.config.ytDlpPath),
            style: const TextStyle(
              fontSize: 11.4,
              fontWeight: FontWeight.w500,
              color: Color(0xFF6B4600),
              height: 1.35,
            ),
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              SecondaryButton(
                label: S.youtubeDownloadTool,
                icon: Icons.download_rounded,
                height: 30,
                fontSize: 11.4,
                iconSize: 14,
                horizontalPadding: 9,
                onPressed: () => unawaited(c.openYtDlpDownload()),
              ),
              SecondaryButton(
                label: S.youtubeRecheckTool,
                icon: Icons.refresh_rounded,
                height: 30,
                fontSize: 11.4,
                iconSize: 14,
                horizontalPadding: 9,
                onPressed: () => unawaited(c.recheckYtDlp()),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLoading() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: ClipColors.border),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: ClipColors.accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              c.youtubeStatus ?? S.youtubeLoadingInfo,
              style: const TextStyle(fontSize: 12.0, fontWeight: FontWeight.w600, color: ClipColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorCard() {
    final canRetry = !c.youtubeLoading && extractYouTubeVideoId(c.youtubeInput) != null;
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xFFE7A5A5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.error_outline_rounded, size: 17, color: Color(0xFFB42318)),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  S.youtubeErrorTitle,
                  style: const TextStyle(fontSize: 12.4, fontWeight: FontWeight.w800, color: Color(0xFF7A1A12)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            c.youtubeError ?? '',
            style: const TextStyle(
              fontSize: 11.4,
              fontWeight: FontWeight.w500,
              color: Color(0xFF7A1A12),
              height: 1.35,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            S.youtubeCookiesHint,
            style: const TextStyle(
              fontSize: 10.6,
              fontWeight: FontWeight.w500,
              color: Color(0xFF8C4A43),
              height: 1.3,
            ),
          ),
          if (canRetry || !c.ytDlpAvailable) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (canRetry)
                  SecondaryButton(
                    label: S.youtubeRetry,
                    icon: Icons.refresh_rounded,
                    height: 28,
                    fontSize: 11.2,
                    iconSize: 14,
                    horizontalPadding: 8,
                    onPressed: () => unawaited(c.inspectYouTube(c.youtubeInput)),
                  ),
                if (!c.ytDlpAvailable)
                  SecondaryButton(
                    label: S.youtubeRecheckTool,
                    icon: Icons.refresh_rounded,
                    height: 28,
                    fontSize: 11.2,
                    iconSize: 14,
                    horizontalPadding: 8,
                    onPressed: () => unawaited(c.recheckYtDlp()),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _codecLabel(String raw) {
    final value = raw.trim().toLowerCase();
    if (value.isEmpty || value == 'none') return '—';
    if (value.startsWith('av01') || value.startsWith('av1')) return 'AV1';
    if (value.startsWith('vp09') || value.startsWith('vp9')) return 'VP9';
    if (value.startsWith('vp8')) return 'VP8';
    if (value.startsWith('avc1') || value.startsWith('h264')) return 'H.264';
    if (value.startsWith('hev1') || value.startsWith('hvc1') || value.startsWith('hevc')) return 'HEVC';
    if (value.startsWith('opus')) return 'Opus';
    if (value.startsWith('mp4a') || value.startsWith('aac')) return 'AAC';
    if (value.startsWith('mp3')) return 'MP3';
    return raw.trim();
  }

  Widget _badge(String text, {Color? color, Color? background}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
      decoration: BoxDecoration(
        color: background ?? ClipColors.field,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: ClipColors.divider),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.0,
          fontWeight: FontWeight.w700,
          color: color ?? ClipColors.textSecondary,
          height: 1.1,
        ),
      ),
    );
  }

  Widget _sectionLabel(String text, {Color? color}) => Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 8.9,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.7,
          color: color ?? ClipColors.muted,
        ),
      );

  Widget _buildInfo(YouTubeInfo info) {
    final codecs = [
      if (info.sourceVcodec.isNotEmpty) _codecLabel(info.sourceVcodec),
      if (info.hasAudio) _codecLabel(info.sourceAcodec),
    ].join(' + ');
    final sourceLine = [
      '${info.sourceWidth}×${info.sourceHeight} @ ${formatFps(info.sourceFps)} fps',
      if (codecs.isNotEmpty) codecs,
      if (info.effectiveEstimatedBytes != null) '≈ ${formatBytes(info.effectiveEstimatedBytes!)}',
    ].join(' · ');
    final qualityParts = <String>[
      ...info.availableVideoQualities,
      if (info.maxAudioKbps != null) S.youtubeAudioUpTo(info.maxAudioKbps!),
    ];
    final plan = c.youtubePredictedPlan;
    final audioLocked = c.youtubeLoading || c.youtubeDownloading;
    final sourceBox = Container(
      padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F8FA),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: ClipColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionLabel(S.youtubeSourceTitle),
          const SizedBox(height: 3),
          Text(
            sourceLine,
            style: const TextStyle(
              fontSize: 11.4,
              fontWeight: FontWeight.w700,
              color: ClipColors.textSecondary,
              height: 1.24,
            ),
          ),
          const SizedBox(height: 5),
          Tooltip(
            message: S.youtubeQualityTooltip,
            waitDuration: const Duration(milliseconds: 450),
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    '${S.youtubeQualityLabel}:',
                    style: const TextStyle(
                      fontSize: 10.0,
                      fontWeight: FontWeight.w600,
                      color: ClipColors.muted,
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                _QualityCeilingDropdown(
                  controller: c,
                  enabled: !audioLocked,
                  value: c.youtubeQualityOverride,
                ),
              ],
            ),
          ),
          if (info.audioTracks.isNotEmpty) ...[
            const SizedBox(height: 5),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${S.youtubeAudioTrackLabel}:',
                  style: const TextStyle(
                    fontSize: 10.0,
                    fontWeight: FontWeight.w600,
                    color: ClipColors.muted,
                  ),
                ),
                for (final track in info.audioTracks)
                  _AudioTrackChip(
                    label: track.label,
                    selected: track.id == info.sourceAudioFormatId ||
                        (info.sourceAudioFormatId.isEmpty &&
                            ((info.selectedAudioLabel.isNotEmpty &&
                                    track.label == info.selectedAudioLabel) ||
                                (info.selectedAudioLabel.isEmpty &&
                                    track.isDefault))),
                    onTap: audioLocked ? null : () => unawaited(c.selectYouTubeAudioTrack(track)),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 4),
          Text(
            '${S.youtubeAvailableFormats}: '
            '${qualityParts.isEmpty ? S.youtubeAvailableFormatsEmpty : qualityParts.join(' · ')}',
            style: const TextStyle(
              fontSize: 10.2,
              fontWeight: FontWeight.w500,
              color: ClipColors.muted,
              height: 1.24,
            ),
          ),
        ],
      ),
    );
    final predictionBox = Container(
      padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
      decoration: BoxDecoration(
        color: ClipColors.accentSoft,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: ClipColors.accentBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionLabel(S.youtubePredictedTitle, color: ClipColors.accentDark),
          const SizedBox(height: 3),
          if (plan != null) ...[
            Text(
              S.youtubePredictionLine(
                '${plan.outputWidth}×${plan.outputHeight} @ ${formatFps(plan.outputFps)} fps',
                formatDuration(plan.durationSeconds),
                '${plan.videoKbps} ${S.kbpsUnit}',
                '${plan.audioKbps} ${S.kbpsUnit}',
                formatBytes(plan.limitBytes),
              ),
              style: const TextStyle(
                fontSize: 11.2,
                fontWeight: FontWeight.w600,
                color: Color(0xFF1E3A8A),
                height: 1.27,
              ),
            ),
            if (info.effectiveEstimatedBytes != null && info.effectiveEstimatedBytes! <= c.limitBytes) ...[
              const SizedBox(height: 2),
              Text(
                S.youtubePredictedFits,
                style: const TextStyle(
                  fontSize: 10.4,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF1E3A8A),
                  height: 1.25,
                ),
              ),
            ],
          ] else
            Text(
              S.youtubePredictedUnavailable,
              style: const TextStyle(
                fontSize: 10.8,
                fontWeight: FontWeight.w500,
                color: Color(0xFF1E3A8A),
                height: 1.27,
              ),
            ),
        ],
      ),
    );

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: ClipColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: SizedBox(
                  width: 154,
                  height: 87,
                  child: info.thumbnailUrl.isNotEmpty
                      ? Image.network(
                          info.thumbnailUrl,
                          fit: BoxFit.cover,
                          headers: const {'User-Agent': 'Mozilla/5.0'},
                          errorBuilder: (_, __, ___) => const ColoredBox(
                            color: Color(0xFF1B2230),
                            child: Center(
                              child: Icon(Icons.movie_outlined, size: 26, color: Color(0xFF7F8DA8)),
                            ),
                          ),
                        )
                      : const ColoredBox(
                          color: Color(0xFF1B2230),
                          child: Center(
                            child: Icon(Icons.movie_outlined, size: 26, color: Color(0xFF7F8DA8)),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      info.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.0,
                        fontWeight: FontWeight.w800,
                        color: ClipColors.text,
                        height: 1.2,
                      ),
                    ),
                    if (info.uploader.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        info.uploader,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.8,
                          fontWeight: FontWeight.w500,
                          color: ClipColors.muted,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      children: [
                        _badge(formatDuration(info.effectiveDurationSeconds)),
                        if (info.hasRange)
                          _badge(
                            formatYouTubeRangeLabel(info.range!),
                            color: ClipColors.accentDark,
                            background: ClipColors.accentSoft,
                          ),
                        _badge('${info.sourceWidth}×${info.sourceHeight}'),
                        _badge('${formatFps(info.sourceFps)} fps'),
                        if (info.effectiveEstimatedBytes != null)
                          _badge(
                            '≈ ${formatBytes(info.effectiveEstimatedBytes!)}',
                            color: ClipColors.accentDark,
                            background: ClipColors.accentSoft,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 560) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [sourceBox, const SizedBox(height: 6), predictionBox],
                );
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: sourceBox),
                    const SizedBox(width: 7),
                    Expanded(child: predictionBox),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildActionFooter(YouTubeInfo info) {
    final downloadedPath = c.youtubeDownloadedPath;
    final downloadedSize = downloadedPath != null && File(downloadedPath).existsSync()
        ? File(downloadedPath).lengthSync()
        : null;
    final Widget content;
    if (downloadedPath != null && !c.youtubeDownloading) {
      final selected = c.youtubeDownloadedSelected;
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFE3F6EB),
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: const Color(0xFF62B888), width: 1.2),
            ),
            child: Row(
              children: [
                const Icon(Icons.check_circle_rounded, size: 20, color: Color(0xFF16864B)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${selected ? S.youtubeDownloadedReady : S.youtubeDownloadedSaved}'
                    '${downloadedSize != null ? ' · ${formatBytes(downloadedSize)}' : ''}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.2,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F5F36),
                      height: 1.2,
                    ),
                  ),
                ),
                if (!selected) ...[
                  const SizedBox(width: 8),
                  SecondaryButton(
                    label: S.youtubeUseDownloaded,
                    icon: Icons.download_done_rounded,
                    height: 30,
                    fontSize: 11.0,
                    iconSize: 14,
                    horizontalPadding: 8,
                    onPressed: () => unawaited(c.selectYouTubeDownload()),
                  ),
                ],
              ],
            ),
          ),
          if (c.youtubeDownloadError != null) ...[
            const SizedBox(height: 7),
            _downloadErrorBox(),
          ],
        ],
      );
    } else if (c.youtubeDownloading) {
      final fraction = (c.youtubeDownloadFraction ?? 0).clamp(0.0, 1.0).toDouble();
      final percent = '${(fraction * 100).round()}%';
      final percentText = c.youtubeDownloadEstimated ? '≈ $percent' : percent;
      final totalText = c.youtubeDownloadTotalBytes > 0
          ? '${c.youtubeDownloadEstimated ? '≈ ' : ''}${formatBytes(c.youtubeDownloadTotalBytes)}'
          : '';
      final doneText = totalText.isNotEmpty
          ? '${formatBytes(c.youtubeDownloadedBytes)} / $totalText'
          : formatBytes(c.youtubeDownloadedBytes);
      final speedParts = <String>[];
      if (c.youtubeDownloadSpeed.isNotEmpty) speedParts.add(c.youtubeDownloadSpeed);
      if (c.youtubeDownloadEta.isNotEmpty) speedParts.add('ETA ${c.youtubeDownloadEta}');
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  c.youtubeDownloadMerging ? S.youtubeMerging : S.youtubeDownloadingTitle,
                  style: const TextStyle(fontSize: 12.0, fontWeight: FontWeight.w800, color: ClipColors.text),
                ),
              ),
              Text(
                percentText,
                style: const TextStyle(
                  fontSize: 12.0,
                  fontWeight: FontWeight.w800,
                  color: ClipColors.accentDark,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ProgressBarFlat(value: fraction, height: 8),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      S.youtubeDownloadStats(doneText, percentText),
                      style: const TextStyle(
                        fontSize: 10.6,
                        fontWeight: FontWeight.w600,
                        color: ClipColors.textSecondary,
                      ),
                    ),
                    if (speedParts.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(
                          c.youtubeDownloadSpeed.isNotEmpty && c.youtubeDownloadEta.isNotEmpty
                              ? S.youtubeDownloadSpeedEta(c.youtubeDownloadSpeed, c.youtubeDownloadEta)
                              : speedParts.join(' · '),
                          style: const TextStyle(
                            fontSize: 10.2,
                            fontWeight: FontWeight.w500,
                            color: ClipColors.muted,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SecondaryButton(
                label: S.youtubeCancel,
                icon: Icons.close_rounded,
                height: 28,
                fontSize: 11.0,
                iconSize: 13,
                horizontalPadding: 8,
                onPressed: c.cancelYouTubeDownload,
              ),
            ],
          ),
        ],
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (c.youtubeDownloadError != null) ...[
            _downloadErrorBox(),
            const SizedBox(height: 7),
          ],
          Row(
            children: [
              PrimaryButton(
                label: S.youtubeDownloadButton,
                icon: Icons.download_rounded,
                height: 38,
                fontSize: 12.6,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                onPressed: c.ytDlpAvailable &&
                        c.ffmpegAvailable &&
                        !c.youtubeLoading &&
                        c.youtubeRangeError == null
                    ? () => unawaited(c.downloadYouTube())
                    : null,
              ),
              if (!c.ffmpegAvailable) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    S.youtubeFfmpegRequired,
                    style: const TextStyle(
                      fontSize: 10.6,
                      fontWeight: FontWeight.w500,
                      color: ClipColors.danger,
                      height: 1.25,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      );
    }
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: ClipColors.border)),
      ),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: content,
    );
  }

  Widget _downloadErrorBox() {
    return Container(
      padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F1),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: const Color(0xFFE7A5A5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            c.youtubeDownloadError ?? '',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11.0,
              fontWeight: FontWeight.w600,
              color: Color(0xFF7A1A12),
              height: 1.3,
            ),
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              SecondaryButton(
                label: S.youtubeRetry,
                icon: Icons.refresh_rounded,
                height: 27,
                fontSize: 10.8,
                iconSize: 13,
                horizontalPadding: 8,
                onPressed: c.youtubeRangeError == null
                    ? () => unawaited(c.downloadYouTube())
                    : null,
              ),
              SecondaryButton(
                label: S.youtubeCancel,
                icon: Icons.close_rounded,
                height: 27,
                fontSize: 10.8,
                iconSize: 13,
                horizontalPadding: 8,
                onPressed: c.clearYouTubeDownloadError,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLibrary() {
    final items = c.youtubeLibrary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  Platform.isAndroid ? S.youtubeLibraryHintMobile : S.youtubeLibraryHint,
                  style: const TextStyle(
                    fontSize: 11.4,
                    fontWeight: FontWeight.w500,
                    color: ClipColors.muted,
                    height: 1.25,
                  ),
                ),
              ),
              if (!Platform.isAndroid) ...[
                const SizedBox(width: 8),
                SecondaryButton(
                  label: S.youtubeLibraryOpenFolder,
                  icon: Icons.folder_open_rounded,
                  height: 28,
                  fontSize: 10.6,
                  iconSize: 13.5,
                  horizontalPadding: 8,
                  onPressed: () => unawaited(c.openYouTubeLibraryFolder()),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.video_library_outlined, size: 34, color: ClipColors.faint),
                        const SizedBox(height: 8),
                        Text(
                          S.youtubeLibraryEmpty,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 11.8,
                            fontWeight: FontWeight.w500,
                            color: ClipColors.muted,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (context, index) => _buildLibraryRow(items[index]),
                ),
        ),
      ],
    );
  }

  Widget _buildLibraryRow(YouTubeLibraryItem item) {
    final selected = c.youtubeDownloadedSelected &&
        c.youtubeDownloadedPath != null &&
        p.equals(p.normalize(c.youtubeDownloadedPath!), p.normalize(item.filePath));
    final metaParts = <String>[
      if (item.audioLabel.isNotEmpty) item.audioLabel,
      if (item.durationSeconds > 0) formatDuration(item.durationSeconds),
      if (item.hasRange) S.youtubeLibraryRange(formatYouTubeRangeLabel(item.range!)),
      formatBytes(item.sizeBytes),
      if (item.width > 0 && item.height > 0) '${item.width}×${item.height}',
      if (item.uploader.isNotEmpty) item.uploader,
    ];
    final enabled = c.canEdit && !c.youtubeDownloading;
    return Material(
      color: selected ? ClipColors.accentSoft.withValues(alpha: 0.55) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(3),
        side: BorderSide(
          color: selected ? ClipColors.accent : ClipColors.border,
          width: selected ? 1.3 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? () => unawaited(c.useYouTubeLibraryItem(item)) : null,
        onDoubleTap: enabled ? () => unawaited(c.compressYouTubeLibraryItem(item)) : null,
        hoverColor: const Color(0xFFF2F5FA),
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: SizedBox(
                  width: 110,
                  height: 62,
                  child: item.thumbnailUrl.isNotEmpty
                      ? Image.network(
                          item.thumbnailUrl,
                          fit: BoxFit.cover,
                          headers: const {'User-Agent': 'Mozilla/5.0'},
                          errorBuilder: (_, __, ___) => const ColoredBox(
                            color: Color(0xFF1B2230),
                            child: Center(
                              child: Icon(Icons.movie_outlined, size: 22, color: Color(0xFF7F8DA8)),
                            ),
                          ),
                        )
                      : const ColoredBox(
                          color: Color(0xFF1B2230),
                          child: Center(
                            child: Icon(Icons.movie_outlined, size: 22, color: Color(0xFF7F8DA8)),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.2,
                              fontWeight: FontWeight.w700,
                              color: ClipColors.text,
                              height: 1.2,
                            ),
                          ),
                        ),
                        if (selected) ...[
                          const SizedBox(width: 6),
                          const Icon(Icons.check_circle_rounded, size: 15, color: ClipColors.accent),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      metaParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.3,
                        fontWeight: FontWeight.w500,
                        color: ClipColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SecondaryButton(
                label: S.youtubeLibraryCompress,
                icon: Icons.bolt_rounded,
                height: 30,
                fontSize: 11.0,
                iconSize: 14,
                horizontalPadding: 8,
                onPressed: enabled ? () => unawaited(c.compressYouTubeLibraryItem(item)) : null,
              ),
              const SizedBox(width: 3),
              IconAction(
                icon: Icons.delete_outline_rounded,
                tooltip: S.youtubeLibraryDelete,
                size: 30,
                iconSize: 17,
                onPressed: enabled ? () => unawaited(c.deleteYouTubeLibraryItem(item)) : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubTabButton extends StatelessWidget {
  const _SubTabButton({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = active ? ClipColors.accentDark : ClipColors.textSecondary;
    return Material(
      color: active ? ClipColors.accentSoft : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: BorderSide(color: active ? ClipColors.accentBorder : ClipColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: active ? ClipColors.accentSoft : const Color(0xFFF3F5F8),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15.5, color: foreground),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.2,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    color: foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QualityCeilingDropdown extends StatelessWidget {
  const _QualityCeilingDropdown({
    required this.controller,
    required this.enabled,
    required this.value,
  });

  final AppController controller;
  final bool enabled;
  final int? value;

  @override
  Widget build(BuildContext context) {
    final followLabel = S.youtubeQualityFollowMain(
      formatResolutionCeiling(controller.config.maxHeight),
    );
    final options = <int>[
      0,
      ...kMaxHeightPresets,
      if (value != null && !kMaxHeightPresets.contains(value)) value!,
    ];
    final selected = value ?? 0;
    final currentLabel = selected == 0 ? followLabel : formatResolutionCeiling(selected);
    return PopupMenuButton<int>(
      tooltip: S.youtubeQualityTooltip,
      enabled: enabled,
      initialValue: selected,
      onSelected: (next) => unawaited(controller.setYouTubeQualityCeiling(next == 0 ? null : next)),
      itemBuilder: (context) => [
        for (final option in options)
          PopupMenuItem<int>(
            value: option,
            height: 32,
            child: Text(
              option == 0 ? followLabel : formatResolutionCeiling(option),
              style: TextStyle(
                fontSize: 11.0,
                fontWeight: option == selected ? FontWeight.w800 : FontWeight.w500,
                color: option == selected ? ClipColors.accentDark : ClipColors.textSecondary,
              ),
            ),
          ),
      ],
      child: Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: ClipColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              currentLabel,
              style: const TextStyle(
                fontSize: 10.2,
                fontWeight: FontWeight.w700,
                color: ClipColors.textSecondary,
                height: 1.1,
              ),
            ),
            const SizedBox(width: 2),
            const Icon(Icons.expand_more_rounded, size: 14, color: ClipColors.muted),
          ],
        ),
      ),
    );
  }
}

class _AudioTrackChip extends StatelessWidget {
  const _AudioTrackChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onTap == null && !selected ? 0.55 : 1,
      child: Material(
        color: selected ? ClipColors.accentSoft : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(3),
          side: BorderSide(color: selected ? ClipColors.accent : ClipColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: selected ? ClipColors.accentSoft : const Color(0xFFF1F4F8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 10.0,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? ClipColors.accentDark : ClipColors.textSecondary,
                height: 1.15,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
