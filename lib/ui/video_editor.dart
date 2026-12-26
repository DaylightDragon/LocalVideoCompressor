import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app_controller.dart';
import '../l10n.dart';
import '../models.dart';
import '../platform/android_native.dart';
import 'widgets.dart';

/// A frame shown while paused is considered in sync when it matches the
/// playhead this closely.
const double _pausedSyncThreshold = 0.06;

/// During streaming playback the audio clock is the source of truth and the
/// UI timeline is updated from the player's position events, so allow a
/// noticeably larger tolerance before showing the "syncing" state.
const double _playingSyncThreshold = 0.45;

const List<String> kCropAspectPresets = [
  'original',
  'free',
  '16:9',
  '9:16',
  '4:3',
  '1:1',
  '21:9',
];

String formatEditTime(double seconds) {
  final value = seconds.isFinite && seconds > 0 ? seconds : 0.0;
  final minutes = value ~/ 60;
  final secs = value - minutes * 60;
  final text = secs.toStringAsFixed(1).padLeft(4, '0');
  return '$minutes:$text';
}

String formatEditClock(double seconds) {
  final total = seconds.isFinite && seconds > 0 ? seconds.round() : 0;
  final minutes = total ~/ 60;
  final secs = total % 60;
  return '$minutes:${secs.toString().padLeft(2, '0')}';
}

double? cropAspectRatio(String aspect, int sourceWidth, int sourceHeight) {
  switch (aspect) {
    case 'original':
      return sourceWidth > 0 && sourceHeight > 0 ? sourceWidth / sourceHeight : 1;
    case '16:9':
      return 16 / 9;
    case '9:16':
      return 9 / 16;
    case '4:3':
      return 4 / 3;
    case '1:1':
      return 1;
    case '21:9':
      return 21 / 9;
    default:
      return null; // free
  }
}

/// Full-screen edit mode (inside the app window): trim timeline with
/// asynchronous frames, preview at the playhead, and crop rectangle.
class VideoEditor extends StatefulWidget {
  const VideoEditor({
    super.key,
    required this.controller,
    required this.path,
    required this.media,
    required this.onClose,
  });

  final AppController controller;
  final String path;
  final MediaInfo media;
  final VoidCallback onClose;

  @override
  State<VideoEditor> createState() => _VideoEditorState();
}

class _VideoEditorState extends State<VideoEditor> with WidgetsBindingObserver {
  late VideoEdit _edit;
  late final Player _player;
  late final VideoController _videoController;
  final List<StreamSubscription<dynamic>> _playerSubs = [];
  final FocusNode _editorFocus = FocusNode(debugLabel: 'video-editor');

  late double _volume;
  Timer? _volumeSaveTimer;
  int _lastWindowHiddenEpoch = 0;

  bool _playing = false;
  bool _playerPlaying = false;
  bool _buffering = false;
  bool _playbackStarting = false;
  bool _awaitingStartPosition = false;
  bool _startSeekIssued = false;
  bool _playIssued = false;
  bool _reachedEnd = false;
  bool _holdLastVideoFrame = false;
  bool _scrubResumePlayback = false;
  int _playbackAttempt = 0;
  bool _mediaOpened = false;
  Future<void>? _openFuture;
  double _playStartTarget = 0;
  double _playerPosition = 0;
  Timer? _startTimeout;
  double _playhead = 0;
  bool _abMode = false;
  int _sideTab = 0;
  String? _appliedPreviewTrackKey;
  String _mpvTrackIdsKey = '';
  double _previewAudioGainDb = 0;
  int? _previewAudioFocusIndex;
  final Map<int, double?> _audioPeakDb = {};
  final Set<int> _audioPeaksLoading = {};
  bool _audioPeaksStarted = false;

  Uint8List? _previewBytes;
  double _displayedFrameTime = -1;
  bool _previewLoading = false;
  bool _previewFailed = false;
  double? _pendingPreviewTime;
  int _previewRequestId = 0;

  Size _previewFrameSize = Size.zero;
  Rect _previewWorld = const Rect.fromLTRB(0, 0, 1, 1);
  Rect? _frozenPreviewWorld;

  /// Crop-preview viewport zoom (1.0 = whole frame fits) and the normalized
  /// frame point shown at the viewport center. Independent of the crop rect.
  double _cropViewZoom = 1.0;
  Offset _cropViewCenter = const Offset(0.5, 0.5);
  int? _panPointerId;
  Offset _lastPanPosition = Offset.zero;
  final Map<int, Offset> _previewPointers = {};
  double _previewPinchDistance = 0;
  Offset _previewPinchMidpoint = Offset.zero;

  final GlobalKey<TimelineEditorState> _timelineEditorKey = GlobalKey<TimelineEditorState>();
  final Set<int> _timelinePagePointers = {};

  VideoEdit? _cropDragStart;
  String _cropDragCorner = '';
  Offset _cropDragAccum = Offset.zero;
  bool _snapEnabled = true;
  double? _snapGuideX;
  double? _snapGuideY;

  double get _duration => widget.media.durationSeconds;

  /// Static preview frames are extracted up to the source width (capped at
  /// 1920) so zooming the crop viewport does not fall apart into blocks.
  int get _previewMaxWidth {
    final width = widget.media.width;
    if (width <= 0) return 1280;
    return math.min(1920, math.max(2, width));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _edit = widget.controller.editFor(widget.path) ?? VideoEdit.empty;
    final range = _edit.trimRange(_duration);
    _playhead = range.$1.clamp(0.0, _duration).toDouble();
    _volume = widget.controller.config.previewVolume.clamp(0.0, 1.0).toDouble();
    _lastWindowHiddenEpoch = widget.controller.windowHiddenEpoch;
    widget.controller.addListener(_onControllerChanged);
    _player = Player();
    unawaited(_applyPreviewVolume());
    final output = _playerOutputSize();
    _videoController = VideoController(
      _player,
      configuration: VideoControllerConfiguration(
        width: output.$1,
        height: output.$2,
      ),
    );
    _playerSubs.add(_player.stream.position.listen(_onPlayerPosition));
    _playerSubs.add(_player.stream.playing.listen(_onPlayerPlaying));
    _playerSubs.add(_player.stream.buffering.listen(_onPlayerBuffering));
    _playerSubs.add(_player.stream.completed.listen(_onPlayerCompleted));
    _playerSubs.add(_player.stream.error.listen(_onPlayerError));
    _playerSubs.add(_player.stream.tracks.listen(_onPlayerTracks));
    unawaited(_fetchPreview(_playhead));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _editorFocus.requestFocus();
    });
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final epoch = widget.controller.windowHiddenEpoch;
    if (epoch == _lastWindowHiddenEpoch) return;
    _lastWindowHiddenEpoch = epoch;
    if (_playing) {
      widget.controller.log.info('editor playback paused: window hidden to tray');
      _pausePlayback();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Desktop minimizing/unfocusing keeps playing; only hiding to the tray
    // pauses playback (via notifyWindowHidden/windowHiddenEpoch). On Android
    // the OS lifecycle still controls background audio.
    if (!Platform.isAndroid) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      if (_playing) {
        widget.controller.log.info('editor playback paused: app lifecycle $state');
        _pausePlayback();
      }
    }
  }

  Future<void> _applyPreviewVolume() async {
    final linear = math.pow(10.0, _previewAudioGainDb / 20.0).toDouble();
    final raw = _volume * 100.0 * linear;
    // mpv caps volume at 500%. With a strong gain the raw value saturates
    // instantly, making the master slider feel like only 0% works. Compress
    // only the part above 100% asymptotically toward 500% so the slider stays
    // smooth while quiet tracks still get a noticeable boost.
    double target;
    if (raw <= 100.0) {
      target = raw;
    } else {
      const knee = 400.0;
      target = 100.0 + knee * (1.0 - math.exp(-(raw - 100.0) / knee));
    }
    try {
      await _player.setVolume(target.clamp(0.0, 500.0).toDouble());
    } catch (error) {
      widget.controller.log.error('preview volume update failed', error);
    }
  }

  void _onVolumeChanged(double value) {
    final clamped = value.clamp(0.0, 1.0).toDouble();
    if ((clamped - _volume).abs() >= 0.00001) {
      setState(() {
        _volume = clamped;
      });
      unawaited(_applyPreviewVolume());
    }
    _volumeSaveTimer?.cancel();
    _volumeSaveTimer = Timer(const Duration(milliseconds: 350), _persistVolume);
  }

  void _onVolumeChangeEnd(double value) {
    final clamped = value.clamp(0.0, 1.0).toDouble();
    if ((clamped - _volume).abs() >= 0.00001) {
      setState(() {
        _volume = clamped;
      });
      unawaited(_applyPreviewVolume());
    }
    _persistVolume();
  }

  void _persistVolume() {
    _volumeSaveTimer?.cancel();
    _volumeSaveTimer = null;
    unawaited(widget.controller.setPreviewVolume(_volume));
  }

  (int, int) _playerOutputSize() {
    var w = widget.media.width > 0 ? widget.media.width : 1280;
    var h = widget.media.height > 0 ? widget.media.height : 720;
    const maxWidth = 960;
    if (w > maxWidth) {
      h = (h * maxWidth / w).round();
      w = maxWidth;
    }
    if (w.isOdd) w -= 1;
    if (h.isOdd) h -= 1;
    return (math.max(2, w), math.max(2, h));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onControllerChanged);
    _volumeSaveTimer?.cancel();
    _volumeSaveTimer = null;
    if ((widget.controller.config.previewVolume - _volume).abs() > 0.0005) {
      unawaited(widget.controller.setPreviewVolume(_volume));
    }
    _editorFocus.dispose();
    _startTimeout?.cancel();
    _stopAndroidFramePreview();
    for (final sub in _playerSubs) {
      unawaited(sub.cancel());
    }
    unawaited(_player.dispose());
    super.dispose();
  }

  /// Frame extraction near the very end of the file can return nothing, so
  /// ask for the last decodable moment instead.
  double _frameTime(double time) => time.clamp(0.0, math.max(0.0, _duration - 0.04)).toDouble();

  bool get _pausedFrameSynced =>
      _previewFailed ||
      (_previewBytes != null &&
          !_previewLoading &&
          _pendingPreviewTime == null &&
          (_displayedFrameTime - _playhead).abs() < _pausedSyncThreshold);

  bool get _playingSynced =>
      _playing &&
      _playerPlaying &&
      !_buffering &&
      !_playbackStarting &&
      (_playerPosition - _playhead).abs() <= _playingSyncThreshold;

  bool get _previewSynced =>
      _reachedEnd || (_playing ? _playingSynced : _pausedFrameSynced);

  /// Keep showing the last live (mpv) frame after a pause until the static
  /// preview frame at the paused playhead has been decoded and painted.
  /// While (re)starting playback, keep showing the static preview: mpv still
  /// holds the frame from the previous position until the start seek lands.
  /// Android emulators cannot render media_kit's GPU video surface
  /// (EGL_BAD_ATTRIBUTE); there the live preview uses periodically refreshed
  /// FFmpeg frames while mpv still plays audio and drives the timeline.
  bool get _liveVideoSupported => !(Platform.isAndroid && AndroidNative.isEmulator);

  bool get _showVideoLayer =>
      _liveVideoSupported && ((_playing && !_playbackStarting) || _holdLastVideoFrame);

  Timer? _androidFrameTimer;
  bool _androidFrameRequestBusy = false;

  void _startAndroidFramePreview() {
    if (_liveVideoSupported) return;
    _androidFrameTimer?.cancel();
    _androidFrameTimer = Timer.periodic(const Duration(milliseconds: 180), (_) {
      if (!mounted || !_playing || _androidFrameRequestBusy) return;
      final target = _frameTime(_playhead);
      if (_previewBytes != null && (_displayedFrameTime - target).abs() < 0.04) return;
      _androidFrameRequestBusy = true;
      widget.controller
          .frameAt(
            widget.path,
            target,
            maxWidth: math.min(_previewMaxWidth, 720),
            priority: true,
          )
          .then((bytes) {
        _androidFrameRequestBusy = false;
        if (!mounted || bytes == null || !_playing) return;
        setState(() {
          _previewBytes = bytes;
          _displayedFrameTime = target;
        });
      });
    });
  }

  void _stopAndroidFramePreview() {
    _androidFrameTimer?.cancel();
    _androidFrameTimer = null;
    _androidFrameRequestBusy = false;
  }

  String get _syncOverlayText {
    if (!_playing) return S.editSyncingFrame;
    if (_playbackStarting || !_playerPlaying) return S.editPlaybackLoading;
    if (_buffering) return S.editPlaybackBuffering;
    return S.editSyncingPlayback;
  }

  String get _syncTooltip {
    if (_previewFailed && !_playing) return S.editFrameUnavailable;
    if (_previewSynced) {
      if (_reachedEnd) return S.editPlaybackEnded;
      return _playing ? S.editPlaybackSynced : S.editFrameSynced;
    }
    return _syncOverlayText;
  }

  Future<void> _fetchPreview(double time) async {
    _previewLoading = true;
    _previewFailed = false;
    _pendingPreviewTime = null;
    final requestId = ++_previewRequestId;
    final bytes = await widget.controller.frameAt(
      widget.path,
      time,
      maxWidth: _previewMaxWidth,
      priority: true,
    );
    if (!mounted || requestId != _previewRequestId) return;
    if (bytes != null) {
      // Decode before publishing: Image.memory with gaplessPlayback keeps
      // showing the previous bitmap until the new bytes finish decoding, so
      // releasing the live video layer in the same frame would flash the old
      // static frame (the last one from before playback).
      try {
        await precacheImage(MemoryImage(bytes), context).timeout(
          const Duration(seconds: 2),
        );
      } catch (_) {}
      if (!mounted || requestId != _previewRequestId) return;
      _previewBytes = bytes;
      _displayedFrameTime = time;
      _previewFailed = false;
    } else {
      // Don't leave "Syncing frame…" up forever when FFmpeg cannot decode
      // this timestamp/codec; show the last frame (if any) with an error badge.
      _previewFailed = true;
    }
    final pending = _pendingPreviewTime;
    if (pending != null && (pending - _displayedFrameTime).abs() > 0.015) {
      _pendingPreviewTime = null;
      setState(() {});
      unawaited(_fetchPreview(pending));
    } else {
      _pendingPreviewTime = null;
      _previewLoading = false;
      setState(() {});
      if (_holdLastVideoFrame && (_displayedFrameTime - _playhead).abs() < _pausedSyncThreshold) {
        // Paint the new static frame underneath the live layer for one frame,
        // then hide the live layer once the decoded image is on screen.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || requestId != _previewRequestId) return;
          if (_holdLastVideoFrame &&
              (_displayedFrameTime - _playhead).abs() < _pausedSyncThreshold) {
            widget.controller.log.info(
              'editor hold released at ${_displayedFrameTime.toStringAsFixed(3)}s '
              '(playhead ${_playhead.toStringAsFixed(3)}s)',
            );
            setState(() {
              _holdLastVideoFrame = false;
            });
          }
        });
      }
    }
  }

  void _queuePreview(double time) {
    final target = _frameTime(time);
    if (_previewLoading) {
      _pendingPreviewTime = target;
      return;
    }
    if (_previewBytes != null && (_displayedFrameTime - target).abs() < 0.03) {
      _holdLastVideoFrame = false;
      return;
    }
    _previewLoading = true;
    unawaited(_fetchPreview(target));
  }

  // ---- Streaming playback (libmpv via media_kit: audio + hardware decode) --

  Future<void> _ensureMediaOpened() async {
    if (_mediaOpened) return;
    _openFuture ??= () async {
      StreamSubscription<Duration>? durationSub;
      final loaded = Completer<void>();
      void onDuration(Duration value) {
        if (value > Duration.zero && !loaded.isCompleted) loaded.complete();
      }

      try {
        durationSub = _player.stream.duration.listen(onDuration);
        await _player.open(Media(Uri.file(widget.path).toString()), play: false);
        onDuration(_player.state.duration);
        // player.open() only queues loadlist/playlist-pos in mpv; wait until
        // the file is actually loaded (duration known) so the first seek is
        // not dropped while mpv is still opening the media.
        await loaded.future.timeout(
          const Duration(seconds: 5),
          onTimeout: () {
            widget.controller.log.info('editor media load wait timed out');
          },
        );
        _mediaOpened = true;
        unawaited(_applyPreviewAudio());
      } finally {
        await durationSub?.cancel();
        _openFuture = null;
      }
    }();
    await _openFuture;
  }

  void _cancelStartTimeout() {
    _startTimeout?.cancel();
    _startTimeout = null;
  }

  Future<void> _startPlayback() async {
    if (_duration <= 0.1) return;
    final range = _edit.trimRange(_duration);
    var startAt = _playhead >= _duration - 0.05 ? 0.0 : _playhead;
    if (_abMode && (startAt < range.$1 - 0.02 || startAt >= range.$2 - 0.03)) {
      startAt = range.$1;
    }
    _cancelStartTimeout();
    final attempt = ++_playbackAttempt;
    _scrubResumePlayback = false;
    setState(() {
      _playing = true;
      _playerPlaying = false;
      _buffering = false;
      _playbackStarting = true;
      _awaitingStartPosition = true;
      _startSeekIssued = false;
      _playIssued = false;
      _playStartTarget = startAt;
      _playhead = startAt;
      _holdLastVideoFrame = false;
      _reachedEnd = false;
      // Keep any in-flight static preview alive: it is what the preview pane
      // shows while the start seek is landing (the live mpv texture still
      // contains the frame from the previous position until then).
    });
    try {
      await _ensureMediaOpened();
      if (!mounted || !_playing || attempt != _playbackAttempt) return;
      // Re-apply the chosen (usually quiet) volume before playback starts so
      // a new file can never blip at the player's default 100%.
      await _applyPreviewVolume();
      if (!mounted || !_playing || attempt != _playbackAttempt) return;
      _startSeekIssued = true;
      await _player.seek(Duration(microseconds: (startAt * 1e6).round()));
      if (!mounted || !_playing || attempt != _playbackAttempt) return;
      _startTimeout = Timer(const Duration(seconds: 3), () {
        _startTimeout = null;
        if (!mounted || !_playing || !_playbackStarting || attempt != _playbackAttempt) return;
        setState(() {
          _playbackStarting = false;
          _awaitingStartPosition = false;
        });
        if ((_playerPosition - _playStartTarget).abs() > _playingSyncThreshold) {
          widget.controller.log.info(
            'editor playback start timeout: player at ${_playerPosition.toStringAsFixed(2)}s, '
            're-seeking to ${_playStartTarget.toStringAsFixed(2)}s',
          );
          unawaited(_player.seek(Duration(microseconds: (_playStartTarget * 1e6).round())));
        }
      });
      await _player.play();
      if (!mounted || !_playing || attempt != _playbackAttempt) return;
      _playIssued = true;
    } catch (error) {
      if (!mounted || attempt != _playbackAttempt) return;
      widget.controller.log.error('playback start failed', error);
      _cancelStartTimeout();
      if (_playing) {
        setState(() {
          _playing = false;
          _playerPlaying = false;
          _buffering = false;
          _playbackStarting = false;
          _awaitingStartPosition = false;
          _startSeekIssued = false;
          _playIssued = false;
        });
        _queuePreview(_playhead);
      }
    }
  }

  void _pausePlayback() {
    if (!_playing) return;
    _cancelStartTimeout();
    _stopAndroidFramePreview();
    _playbackAttempt++;
    _scrubResumePlayback = false;
    final hadLiveFrame = _liveVideoSupported && !_playbackStarting;
    widget.controller.log.info(
      'editor pause: playerPlaying=$_playerPlaying playbackStarting=$_playbackStarting '
      'previewLoading=$_previewLoading displayed=${_displayedFrameTime.toStringAsFixed(3)} '
      'playhead=${_playhead.toStringAsFixed(3)} playerPos=${_playerPosition.toStringAsFixed(3)}',
    );
    // Unconditional pause also covers a play() request that is still in
    // flight (e.g. playback started and the window was hidden immediately).
    unawaited(_player.pause());
    setState(() {
      _playing = false;
      _playerPlaying = false;
      _buffering = false;
      _playbackStarting = false;
      _awaitingStartPosition = false;
      _startSeekIssued = false;
      _playIssued = false;
      _reachedEnd = false;
      _holdLastVideoFrame = hadLiveFrame;
    });
    _queuePreview(_playhead);
  }

  void _togglePlayback() {
    if (_playing) {
      _pausePlayback();
    } else {
      unawaited(_startPlayback());
    }
  }

  void _finishPlayback({double? stopAt}) {
    if (!mounted) return;
    _cancelStartTimeout();
    _stopAndroidFramePreview();
    _playbackAttempt++;
    _scrubResumePlayback = false;
    final endTime = (stopAt ?? _duration).clamp(0.0, _duration).toDouble();
    final atFileEnd = endTime >= _duration - 0.02;
    double? lastFrameTime;
    if (!atFileEnd) {
      lastFrameTime = math.max(0.0, endTime - math.min(_frameDuration * 0.5, 0.04));
      unawaited(() async {
        try {
          await _player.pause();
          if (!mounted) return;
          await _player.seek(
            Duration(microseconds: (lastFrameTime! * 1e6).round()),
          );
        } catch (_) {}
      }());
    } else {
      // Reach the end: do not request a static preview at the exact end (some
      // files have no extractable frame there, which left the preview stuck on
      // "Syncing frame…"). Just freeze the last live frame until the user seeks
      // or starts playback again.
      unawaited(_player.pause());
    }
    _previewRequestId++;
    _previewLoading = false;
    _pendingPreviewTime = null;
    setState(() {
      _playing = false;
      _playerPlaying = false;
      _buffering = false;
      _playbackStarting = false;
      _awaitingStartPosition = false;
      _startSeekIssued = false;
      _playIssued = false;
      _holdLastVideoFrame = _liveVideoSupported;
      _reachedEnd = true;
      _playhead = endTime;
    });
    if (!atFileEnd && lastFrameTime != null) {
      // Decode the exact last frame of the segment (also covers platforms
      // without the live video layer, like the Android emulator).
      unawaited(_fetchPreview(_frameTime(lastFrameTime)));
    }
  }

  void _onPlayerPosition(Duration position) {
    if (!mounted) return;
    final seconds = position.inMicroseconds / 1e6;
    _playerPosition = seconds;
    if (!_playing) return;
    if (_awaitingStartPosition) {
      // Ignore every position event emitted before we issued the start seek
      // or before play() completed: seeking while paused updates time-pos
      // while the mpv texture still contains the frame from the previous
      // position, so accepting that event would reveal the stale frame.
      if (!_startSeekIssued || !_playIssued) return;
      final target = _playStartTarget;
      // A stale zero emitted by open()/stop() must not sync a moved playhead.
      final nearTarget = (seconds - target).abs() <= 0.75 && !(seconds <= 0.001 && target > 0.25);
      // Some backends emit an initial 0 from open() before the seek lands.
      final advancedFromZero = target > 0.75 && seconds > target + 0.05 && seconds < target + 3.0;
      if (!nearTarget && !advancedFromZero) return;
      _awaitingStartPosition = false;
      _cancelStartTimeout();
      setState(() {
        _playhead = seconds.clamp(0.0, _duration).toDouble();
      });
      // Keep the static preview on screen for a short grace period after
      // playback is actually running, so the live mpv layer cannot expose
      // the old texture before the first frame at the new position is drawn.
      _startTimeout = Timer(const Duration(milliseconds: 120), () {
        _startTimeout = null;
        if (!mounted || !_playing || !_playbackStarting) return;
        setState(() {
          _playbackStarting = false;
        });
      });
      return;
    }
    if (_abMode) {
      final range = _edit.trimRange(_duration);
      if (seconds >= range.$2 - 0.03) {
        _finishPlayback(stopAt: range.$2);
        return;
      }
    }
    if (seconds >= _duration - 0.03) {
      _finishPlayback();
      return;
    }
    if ((seconds - _playhead).abs() >= 0.008) {
      setState(() {
        _playhead = seconds.clamp(0.0, _duration).toDouble();
      });
    }
  }

  void _onPlayerPlaying(bool value) {
    if (!mounted) return;
    if (value && !_playing) {
      // A late play() acknowledgement after pause/hide: never let audio keep
      // running when the editor is logically stopped.
      unawaited(_player.pause());
    }
    if (_playerPlaying == value) return;
    widget.controller.log.info('editor player playing: $value (ui playing=$_playing)');
    setState(() {
      _playerPlaying = value;
    });
    if (value && _playing) _startAndroidFramePreview();
  }

  void _onPlayerBuffering(bool value) {
    if (!mounted || _buffering == value) return;
    setState(() {
      _buffering = value;
    });
  }

  void _onPlayerCompleted(bool value) {
    if (!value || !_playing) return;
    if (_abMode) {
      final range = _edit.trimRange(_duration);
      _finishPlayback(stopAt: range.$2);
    } else {
      _finishPlayback();
    }
  }

  void _onPlayerError(String message) {
    widget.controller.log.error('playback error: $message');
  }

  void _setPlayhead(double value) {
    final clamped = value.clamp(0.0, _duration).toDouble();
    if (_playing) {
      // Scrubbing on the timeline takes over the playhead, so leave live
      // playback first; _onPlayheadScrubEnd resumes if it was playing.
      _cancelStartTimeout();
      _playbackAttempt++;
      unawaited(_player.pause());
    }
    setState(() {
      _playing = false;
      _playerPlaying = false;
      _buffering = false;
      _playbackStarting = false;
      _awaitingStartPosition = false;
      _startSeekIssued = false;
      _playIssued = false;
      _reachedEnd = false;
      _holdLastVideoFrame = false;
      _playhead = clamped;
    });
    _queuePreview(clamped);
  }

  void _onPlayheadScrubStart() {
    _scrubResumePlayback = _playing;
  }

  void _onPlayheadScrubEnd() {
    final resume = _scrubResumePlayback;
    _scrubResumePlayback = false;
    if (resume && mounted && !_playing) {
      unawaited(_startPlayback());
    }
  }

  void _jumpPlaybackTo(double value) {
    final target = value.clamp(0.0, _duration).toDouble();
    if (!_playing) {
      _setPlayhead(target);
      return;
    }
    _cancelStartTimeout();
    final attempt = ++_playbackAttempt;
    setState(() {
      _playhead = target;
      _playerPosition = target;
      _reachedEnd = false;
      _awaitingStartPosition = true;
      _startSeekIssued = false;
      _playIssued = false;
      _playStartTarget = target;
    });
    unawaited(() async {
      try {
        await _ensureMediaOpened();
        if (!mounted || !_playing || attempt != _playbackAttempt) return;
        final wasPlaying = _player.state.playing;
        await _player.seek(Duration(microseconds: (target * 1e6).round()));
        if (!mounted || !_playing || attempt != _playbackAttempt) return;
        _startSeekIssued = true;
        _startTimeout = Timer(const Duration(seconds: 3), () {
          _startTimeout = null;
          if (!mounted || !_playing || !_awaitingStartPosition || attempt != _playbackAttempt) {
            return;
          }
          setState(() {
            _awaitingStartPosition = false;
          });
          if ((_playerPosition - target).abs() > _playingSyncThreshold) {
            unawaited(_player.seek(Duration(microseconds: (target * 1e6).round())));
          }
        });
        if (wasPlaying) {
          _playIssued = true;
          unawaited(_player.play());
        } else {
          await _player.play();
          if (!mounted || !_playing || attempt != _playbackAttempt) return;
          _playIssued = true;
        }
      } catch (error) {
        if (!mounted || attempt != _playbackAttempt) return;
        widget.controller.log.error('playback jump failed', error);
      }
    }());
  }

  void _goToSegmentStart() {
    final range = _edit.trimRange(_duration);
    _jumpPlaybackTo(range.$1);
  }

  void _goToSegmentEnd() {
    final range = _edit.trimRange(_duration);
    _jumpPlaybackTo(range.$2);
  }

  void _toggleAbMode() {
    setState(() {
      _abMode = !_abMode;
    });
    widget.controller.log.info('editor A-B mode: ${_abMode ? 'on' : 'off'}');
  }

  double get _frameDuration {
    final fps = widget.media.fps;
    if (fps.isFinite && fps > 0.1 && fps <= 1000) return 1.0 / fps;
    return 1.0 / 25.0;
  }

  /// Steps to the previous/next source frame (snapped to the frame grid).
  void _stepFrame(int direction) {
    if (_duration <= 0.1) return;
    final frame = _frameDuration;
    final maxFrame = math.max(0, (_duration / frame).floor());
    final current = (_playhead / frame).round().clamp(0, maxFrame).toInt();
    final next = (current + direction).clamp(0, maxFrame).toInt();
    _setPlayhead(math.min(_duration, next * frame));
  }

  void _close() {
    _cancelStartTimeout();
    _playbackAttempt++;
    _scrubResumePlayback = false;
    unawaited(_player.pause());
    widget.onClose();
  }

  void _applyEdit(VideoEdit next) {
    final audioChanged = !identical(_edit.audioTracks, next.audioTracks);
    setState(() {
      _edit = next;
    });
    widget.controller.setEdit(widget.path, next);
    if (audioChanged) unawaited(_applyPreviewAudio());
  }

  void _setTrimRange(double start, double end) {
    final dur = _duration;
    if (dur <= 0.1) return;
    var s = start.clamp(0.0, math.max(0.0, dur - 0.05)).toDouble();
    var e = end.clamp(s + 0.05, dur).toDouble();
    if (e - s < 0.05) e = math.min(dur, s + 0.05);
    final startValue = s <= 0.0005 ? 0.0 : s;
    final endValue = e >= dur - 0.0005 ? null : e;
    _applyEdit(_edit.copyWith(trimStart: startValue, trimEnd: endValue));
  }

  VideoEdit _editWithTrimRange(double start, double end) {
    final dur = _duration;
    if (dur <= 0.1) return _edit;
    var s = start.clamp(0.0, math.max(0.0, dur - 0.05)).toDouble();
    var e = end.clamp(s + 0.05, dur).toDouble();
    if (e - s < 0.05) e = math.min(dur, s + 0.05);
    return _edit.copyWith(
      trimStart: s <= 0.0005 ? 0.0 : s,
      trimEnd: e >= dur - 0.0005 ? null : e,
    );
  }

  void _setStartHere() {
    final range = _edit.trimRange(_duration);
    final start = _playhead.clamp(0.0, math.max(0.0, range.$2 - 0.05)).toDouble();
    _applyEdit(_editWithTrimRange(start, range.$2));
  }

  void _setEndHere() {
    final range = _edit.trimRange(_duration);
    final end = _playhead.clamp(math.min(_duration, range.$1 + 0.05), _duration).toDouble();
    _applyEdit(_editWithTrimRange(range.$1, end));
  }

  Rect _previewWorldFor(VideoEdit edit) {
    if (!edit.extendCanvas) return const Rect.fromLTRB(0, 0, 1, 1);
    var l = math.min(0.0, edit.cropLeft);
    var t = math.min(0.0, edit.cropTop);
    var r = math.max(1.0, edit.cropRight);
    var b = math.max(1.0, edit.cropBottom);
    final padX = math.max(0.05, (r - l) * 0.06);
    final padY = math.max(0.05, (b - t) * 0.06);
    l -= padX;
    r += padX;
    t -= padY;
    b += padY;
    return Rect.fromLTRB(l, t, r, b);
  }

  VideoEdit _clampInsideSource(VideoEdit edit) {
    if (!edit.extendCanvas) return edit;
    if (edit.cropAspect == 'original') {
      return edit.copyWith(
        extendCanvas: false,
        cropLeft: 0,
        cropTop: 0,
        cropRight: 1,
        cropBottom: 1,
      );
    }
    if (edit.cropAspect == 'free') {
      final w = (edit.cropRight - edit.cropLeft).clamp(0.02, 1.0).toDouble();
      final h = (edit.cropBottom - edit.cropTop).clamp(0.02, 1.0).toDouble();
      final l = edit.cropLeft.clamp(0.0, 1.0 - w).toDouble();
      final t = edit.cropTop.clamp(0.0, 1.0 - h).toDouble();
      return edit.copyWith(
        extendCanvas: false,
        cropLeft: l,
        cropTop: t,
        cropRight: l + w,
        cropBottom: t + h,
      );
    }
    return _coverCanvas(edit.copyWith(extendCanvas: false));
  }

  VideoEdit _containCanvas(VideoEdit edit) {
    final ratio = cropAspectRatio(edit.cropAspect, widget.media.width, widget.media.height) ??
        ((edit.cropRight - edit.cropLeft) * widget.media.width) /
            ((edit.cropBottom - edit.cropTop) * widget.media.height);
    final frameRatio = widget.media.width / widget.media.height;
    double w;
    double h;
    if (ratio < frameRatio) {
      w = 1;
      h = frameRatio / ratio;
    } else {
      h = 1;
      w = ratio / frameRatio;
    }
    final maxSpan = 1.0 + 2 * kMaxCanvasExtension;
    if (w > maxSpan || h > maxSpan) {
      final k = math.min(maxSpan / w, maxSpan / h);
      w *= k;
      h *= k;
    }
    final l = (1 - w) / 2;
    final t = (1 - h) / 2;
    return edit.copyWith(cropLeft: l, cropTop: t, cropRight: l + w, cropBottom: t + h);
  }

  VideoEdit _coverCanvas(VideoEdit edit) {
    if (edit.cropAspect == 'original') {
      return edit.copyWith(cropLeft: 0, cropTop: 0, cropRight: 1, cropBottom: 1);
    }
    final ratio = cropAspectRatio(edit.cropAspect, widget.media.width, widget.media.height);
    if (ratio == null) {
      final w = (edit.cropRight - edit.cropLeft).clamp(0.02, 1.0).toDouble();
      final h = (edit.cropBottom - edit.cropTop).clamp(0.02, 1.0).toDouble();
      final l = edit.cropLeft.clamp(0.0, 1.0 - w).toDouble();
      final t = edit.cropTop.clamp(0.0, 1.0 - h).toDouble();
      return edit.copyWith(cropLeft: l, cropTop: t, cropRight: l + w, cropBottom: t + h);
    }
    final frameRatio = widget.media.width / widget.media.height;
    double w;
    double h;
    if (ratio > frameRatio) {
      w = 1;
      h = frameRatio / ratio;
    } else {
      h = 1;
      w = ratio / frameRatio;
    }
    final l = (1 - w) / 2;
    final t = (1 - h) / 2;
    return edit.copyWith(cropLeft: l, cropTop: t, cropRight: l + w, cropBottom: t + h);
  }

  void _setCropAspect(String aspect) {
    if (aspect == 'original') {
      _applyEdit(_edit.copyWith(
        cropLeft: 0,
        cropTop: 0,
        cropRight: 1,
        cropBottom: 1,
        cropAspect: aspect,
      ));
      return;
    }
    final ratio = cropAspectRatio(aspect, widget.media.width, widget.media.height);
    if (ratio == null) {
      _applyEdit(_edit.copyWith(cropAspect: 'free'));
      return;
    }
    final next = _edit.copyWith(cropAspect: aspect);
    _applyEdit(_edit.extendCanvas ? _containCanvas(next) : _coverCanvas(next));
  }

  void _setCanvasExtend(bool enabled) {
    if (enabled == _edit.extendCanvas) return;
    if (!enabled) {
      _applyEdit(_clampInsideSource(_edit));
      return;
    }
    var next = _edit.copyWith(extendCanvas: true);
    if (next.cropAspect != 'free') next = _containCanvas(next);
    _applyEdit(next);
  }

  void _fitCanvasContain() {
    _applyEdit(_containCanvas(_edit.copyWith(extendCanvas: true)));
  }

  void _fitCanvasCover() {
    _applyEdit(_coverCanvas(_edit));
  }

  (double, double) _containDimsForRatio(double ratio) {
    final frameRatio = widget.media.width / widget.media.height;
    double w;
    double h;
    if (ratio < frameRatio) {
      w = 1;
      h = frameRatio / ratio;
    } else {
      h = 1;
      w = ratio / frameRatio;
    }
    return (w, h);
  }

  double _canvasVideoScale() {
    final w = _edit.cropRight - _edit.cropLeft;
    final h = _edit.cropBottom - _edit.cropTop;
    if (w <= 0.0001 || h <= 0.0001) return 1;
    final ratio = (w * widget.media.width) / (h * widget.media.height);
    final dims = _containDimsForRatio(ratio);
    return (dims.$2 / h).clamp(0.35, 3.5).toDouble();
  }

  void _setCanvasVideoScale(double scale) {
    final w = _edit.cropRight - _edit.cropLeft;
    final h = _edit.cropBottom - _edit.cropTop;
    if (w <= 0.0001 || h <= 0.0001) return;
    final ratio = (w * widget.media.width) / (h * widget.media.height);
    final dims = _containDimsForRatio(ratio);
    var newW = dims.$1 / scale;
    var newH = dims.$2 / scale;
    final maxSpan = 1.0 + 2 * kMaxCanvasExtension;
    if (newW > maxSpan || newH > maxSpan) {
      final k = math.min(maxSpan / newW, maxSpan / newH);
      newW *= k;
      newH *= k;
    }
    final ax = (1 - w).abs() > 0.001
        ? (_edit.cropLeft / (1 - w)).clamp(0.0, 1.0).toDouble()
        : 0.5;
    final ay = (1 - h).abs() > 0.001
        ? (_edit.cropTop / (1 - h)).clamp(0.0, 1.0).toDouble()
        : 0.5;
    final minEdge = -kMaxCanvasExtension;
    final maxEdge = 1.0 + kMaxCanvasExtension;
    var l = (ax * (1 - newW)).clamp(minEdge, maxEdge - newW).toDouble();
    var t = (ay * (1 - newH)).clamp(minEdge, maxEdge - newH).toDouble();
    if (l + newW < 0.02) l = 0.02 - newW;
    if (l > 0.98) l = 0.98;
    if (t + newH < 0.02) t = 0.02 - newH;
    if (t > 0.98) t = 0.98;
    _applyEdit(_edit.copyWith(
      cropLeft: l,
      cropTop: t,
      cropRight: l + newW,
      cropBottom: t + newH,
    ));
  }

  void _setSnapEnabled(bool enabled) {
    if (_snapEnabled == enabled) return;
    setState(() {
      _snapEnabled = enabled;
      _snapGuideX = null;
      _snapGuideY = null;
    });
  }

  void _clearSnapGuides() {
    if (_snapGuideX == null && _snapGuideY == null) return;
    if (!mounted) {
      _snapGuideX = null;
      _snapGuideY = null;
      return;
    }
    setState(() {
      _snapGuideX = null;
      _snapGuideY = null;
    });
  }

  double? _nearestGuide(double value, double tolerance) {
    double? best;
    var bestDist = tolerance;
    for (final g in const [0.0, 0.5, 1.0]) {
      final dist = (value - g).abs();
      if (dist <= bestDist) {
        bestDist = dist;
        best = g;
      }
    }
    return best;
  }

  (double, double?)? _snapMoveAxis(double start, double size, double tolerance) {
    double? bestDelta;
    double? bestGuide;
    var bestAbs = tolerance;
    for (final pos in [start, start + size / 2, start + size]) {
      for (final g in const [0.0, 0.5, 1.0]) {
        final delta = g - pos;
        final abs = delta.abs();
        if (abs <= bestAbs) {
          bestAbs = abs;
          bestDelta = delta;
          bestGuide = g;
        }
      }
    }
    if (bestDelta == null) return null;
    return (start + bestDelta, bestGuide);
  }

  void _setCanvasAnchor(double ax, double ay) {
    final w = _edit.cropRight - _edit.cropLeft;
    final h = _edit.cropBottom - _edit.cropTop;
    final l = ax * (1 - w);
    final t = ay * (1 - h);
    _applyEdit(_edit.copyWith(cropLeft: l, cropTop: t, cropRight: l + w, cropBottom: t + h));
  }

  void _resetCrop() {
    _applyEdit(_edit.copyWith(
      cropLeft: 0,
      cropTop: 0,
      cropRight: 1,
      cropBottom: 1,
      cropAspect: 'original',
      extendCanvas: false,
      fillType: CanvasFillType.solid,
      fillColor: 0xFF12151D,
      fillColor2: 0xFF2A3346,
      gradientDirection: 0,
      blurSigma: 32,
      darken: 0.35,
      saturation: 1.0,
    ));
  }

  void _resetFileEdit() {
    widget.controller.resetEditFor(widget.path);
    setState(() {
      _edit = VideoEdit.empty;
      _previewAudioFocusIndex = null;
    });
    unawaited(_applyPreviewAudio());
  }

  void _resetAllEdits() {
    widget.controller.resetAllEdits();
    setState(() {
      _edit = VideoEdit.empty;
      _previewAudioFocusIndex = null;
    });
    unawaited(_applyPreviewAudio());
  }

  // ---- Audio tracks -------------------------------------------------------

  void _toggleAudioMute(int audioIndex) {
    _previewAudioFocusIndex = audioIndex;
    final current = _edit.audioTrackState(audioIndex);
    _applyEdit(_edit.withAudioTrack(current.copyWith(muted: !current.muted)));
  }

  void _toggleAudioSolo(int audioIndex) {
    _previewAudioFocusIndex = audioIndex;
    final current = _edit.audioTrackState(audioIndex);
    final enabling = !current.solo;
    var next = _edit;
    for (final track in _edit.audioTracks) {
      if (track.solo) next = next.withAudioTrack(track.copyWith(solo: false));
    }
    if (enabling) {
      next = next.withAudioTrack(current.copyWith(solo: true, muted: false));
    } else {
      next = next.withAudioTrack(current.copyWith(solo: false));
    }
    _applyEdit(next);
  }

  void _setAudioGain(int audioIndex, double gainDb) {
    _previewAudioFocusIndex = audioIndex;
    final current = _edit.audioTrackState(audioIndex);
    final clamped = gainDb.clamp(kMinAudioGainDb, kMaxAudioGainDb).toDouble();
    if ((current.gainDb - clamped).abs() < 0.0005) return;
    _applyEdit(_edit.withAudioTrack(current.copyWith(gainDb: clamped)));
  }

  void _resetAudioTracks() {
    _previewAudioFocusIndex = null;
    if (!_edit.hasAudioEdit) return;
    _applyEdit(_edit.copyWith(audioTracks: const []));
  }

  void _selectSideTab(int tab) {
    if (_sideTab == tab) return;
    setState(() {
      _sideTab = tab;
    });
    if (tab == 1) unawaited(_loadAudioPeaks());
  }

  Future<void> _loadAudioPeaks() async {
    if (_audioPeaksStarted) return;
    _audioPeaksStarted = true;
    for (final track in widget.media.allAudioTracks) {
      if (!mounted) return;
      setState(() {
        _audioPeaksLoading.add(track.audioIndex);
      });
      final peak =
          await widget.controller.audioPeakDb(widget.path, track.audioIndex);
      if (!mounted) return;
      setState(() {
        _audioPeaksLoading.remove(track.audioIndex);
        _audioPeakDb[track.audioIndex] = peak;
      });
    }
  }

  void _onPlayerTracks(Tracks tracks) {
    // mpv's track list starts with pseudo-tracks (auto/no) and then fills in
    // the real streams. Only re-apply when the real track set actually changed.
    final realIds = tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .map((t) => t.id)
        .join(',');
    if (realIds == _mpvTrackIdsKey) return;
    _mpvTrackIdsKey = realIds;
    // open()/reload may reset mpv's aid/af properties, so re-apply them.
    _appliedPreviewTrackKey = null;
    unawaited(_applyPreviewAudio());
  }

  /// Best-effort preview sync: mpv plays one audio track at a time, so it
  /// auditions the focused audible track (or the first audible/soloed one) and
  /// scales playback volume by its gain. The exported file mixes all audible
  /// tracks. Without audio edits mpv keeps its automatic track selection,
  /// preserving the original preview behavior.
  Future<void> _applyPreviewAudio() async {
    if (!mounted) return;
    final infoTracks = widget.media.allAudioTracks;
    final audible = <AudioTrackInfo>[];
    for (final track in infoTracks) {
      if (_edit.isAudioTrackAudible(track.audioIndex)) audible.add(track);
    }
    if (!_edit.hasAudioEdit) {
      if (_appliedPreviewTrackKey != null &&
          _appliedPreviewTrackKey != 'auto') {
        try {
          await _player.setAudioTrack(AudioTrack.auto());
        } catch (error) {
          widget.controller.log.error('preview audio track selection failed', error);
        }
      }
      _appliedPreviewTrackKey = 'auto';
      _previewAudioGainDb = 0;
      await _applyPreviewVolume();
      return;
    }

    AudioTrackInfo? selected;
    if (_previewAudioFocusIndex != null) {
      for (final track in audible) {
        if (track.audioIndex == _previewAudioFocusIndex) {
          selected = track;
          break;
        }
      }
    }
    if (selected == null && audible.isNotEmpty) selected = audible.first;

    if (selected == null) {
      if (_appliedPreviewTrackKey != 'none') {
        _appliedPreviewTrackKey = 'none';
        try {
          await _player.setAudioTrack(AudioTrack.no());
        } catch (error) {
          widget.controller.log.error('preview audio track selection failed', error);
        }
      }
      _previewAudioGainDb = 0;
      await _applyPreviewVolume();
      return;
    }

    final audioIndex = selected.audioIndex;
    final realTracks = _player.state.tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    if (audioIndex >= 0 && audioIndex < realTracks.length) {
      final target = realTracks[audioIndex];
      final trackKey = 'track:${target.id}';
      if (trackKey != _appliedPreviewTrackKey) {
        _appliedPreviewTrackKey = trackKey;
        try {
          await _player.setAudioTrack(target);
        } catch (error) {
          widget.controller.log.error('preview audio track selection failed', error);
        }
      }
    }
    _previewAudioGainDb = _edit
        .audioTrackState(audioIndex)
        .gainDb
        .clamp(kMinAudioGainDb, kMaxAudioGainDb)
        .toDouble();
    await _applyPreviewVolume();
  }

  // ---- Crop dragging ------------------------------------------------------

  void _startCropMove() {
    if (_previewPointers.length > 1) return;
    _snapGuideX = null;
    _snapGuideY = null;
    _cropDragStart = _edit;
    _cropDragCorner = 'move';
    _cropDragAccum = Offset.zero;
    _frozenPreviewWorld = _previewWorld;
  }

  void _startCropResize(String corner) {
    if (_previewPointers.length > 1) return;
    _snapGuideX = null;
    _snapGuideY = null;
    _cropDragStart = _edit;
    _cropDragCorner = corner;
    _cropDragAccum = Offset.zero;
    _frozenPreviewWorld = _previewWorld;
  }

  void _endCropDrag() {
    _cropDragStart = null;
    _cropDragCorner = '';
    _cropDragAccum = Offset.zero;
    _frozenPreviewWorld = null;
    _clearSnapGuides();
  }

  Offset _clampViewCenter(Offset center, double zoom) {
    if (zoom <= 1.0001) return const Offset(0.5, 0.5);
    final half = 0.5 / zoom;
    return Offset(
      center.dx.clamp(half, 1.0 - half).toDouble(),
      center.dy.clamp(half, 1.0 - half).toDouble(),
    );
  }

  /// Zooms the crop-preview viewport around [viewPoint] (frame-local pixels)
  /// so the frame point under the cursor stays under the cursor.
  void _zoomCropViewAt(Offset viewPoint, double factor) {
    if (_previewFrameSize.isEmpty || !factor.isFinite || factor <= 0) return;
    final fw = _previewFrameSize.width;
    final fh = _previewFrameSize.height;
    final oldZoom = _cropViewZoom;
    final newZoom = (oldZoom * factor).clamp(0.5, 8.0).toDouble();
    if ((newZoom - oldZoom).abs() < 0.0001) return;
    final vx = viewPoint.dx.clamp(0.0, fw).toDouble();
    final vy = viewPoint.dy.clamp(0.0, fh).toDouble();
    final fx = (vx - fw / 2) / (oldZoom * fw) + _cropViewCenter.dx;
    final fy = (vy - fh / 2) / (oldZoom * fh) + _cropViewCenter.dy;
    final cx = fx - (vx - fw / 2) / (newZoom * fw);
    final cy = fy - (vy - fh / 2) / (newZoom * fh);
    setState(() {
      _cropViewZoom = newZoom;
      _cropViewCenter = newZoom <= 1.0001
          ? const Offset(0.5, 0.5)
          : _clampViewCenter(Offset(cx, cy), newZoom);
    });
  }

  void _zoomCropViewBy(double factor) {
    if (_previewFrameSize.isEmpty) return;
    _zoomCropViewAt(
      Offset(_previewFrameSize.width / 2, _previewFrameSize.height / 2),
      factor,
    );
  }

  void _panCropView(Offset delta) {
    if (_cropViewZoom <= 1.0001 || _previewFrameSize.isEmpty) return;
    final fw = _previewFrameSize.width;
    final fh = _previewFrameSize.height;
    final center = Offset(
      _cropViewCenter.dx - delta.dx / (_cropViewZoom * fw),
      _cropViewCenter.dy - delta.dy / (_cropViewZoom * fh),
    );
    setState(() {
      _cropViewCenter = _clampViewCenter(center, _cropViewZoom);
    });
  }

  void _resetCropView() {
    if ((_cropViewZoom - 1.0).abs() < 0.0001 &&
        _cropViewCenter == const Offset(0.5, 0.5)) {
      return;
    }
    setState(() {
      _cropViewZoom = 1.0;
      _cropViewCenter = const Offset(0.5, 0.5);
    });
  }

  void _onPreviewPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      final delta = event.scrollDelta;
      if (delta.dy.abs() < 0.01 || delta.dx.abs() > delta.dy.abs()) return;
      final factor = math.pow(1.0017, -delta.dy).clamp(0.5, 2.0).toDouble();
      _zoomCropViewAt(event.localPosition, factor);
    } else if (event is PointerScaleEvent) {
      _zoomCropViewAt(event.localPosition, event.scale.clamp(0.7, 1.4).toDouble());
    }
  }

  void _beginPreviewPinch() {
    if (_previewPointers.length < 2) return;
    final points = _previewPointers.values.take(2).toList();
    _previewPinchDistance = (points[1] - points[0]).distance;
    _previewPinchMidpoint = (points[0] + points[1]) / 2;
    _panPointerId = null;
  }

  void _onPreviewPointerDown(PointerDownEvent event) {
    _previewPointers[event.pointer] = event.localPosition;
    if ((event.buttons & (kMiddleMouseButton | kSecondaryMouseButton)) != 0) {
      _panPointerId = event.pointer;
      _lastPanPosition = event.position;
    }
    if (_previewPointers.length == 2) {
      // Second finger: switch from crop/pan drag to pinch zoom + pan.
      _endCropDrag();
      _beginPreviewPinch();
    }
  }

  void _onPreviewPointerMove(PointerMoveEvent event) {
    if (_previewPointers.containsKey(event.pointer)) {
      _previewPointers[event.pointer] = event.localPosition;
    }
    if (_previewPointers.length >= 2) {
      final points = _previewPointers.values.take(2).toList();
      final distance = (points[1] - points[0]).distance;
      final midpoint = (points[0] + points[1]) / 2;
      if (_previewPinchDistance > 1.0 && distance > 1.0) {
        final factor = (distance / _previewPinchDistance).clamp(0.7, 1.4).toDouble();
        final panDelta = midpoint - _previewPinchMidpoint;
        if ((factor - 1.0).abs() > 0.001) {
          _zoomCropViewAt(midpoint, factor);
        }
        if (_cropViewZoom > 1.0001 && panDelta != Offset.zero) {
          _panCropView(panDelta);
        }
      }
      _previewPinchDistance = distance;
      _previewPinchMidpoint = midpoint;
      return;
    }
    if (_panPointerId != event.pointer) return;
    final delta = event.position - _lastPanPosition;
    _lastPanPosition = event.position;
    _panCropView(delta);
  }

  void _onPreviewPointerEnd(PointerEvent event) {
    _previewPointers.remove(event.pointer);
    if (_panPointerId == event.pointer) _panPointerId = null;
    if (_previewPointers.length < 2) {
      _previewPinchDistance = 0;
      _previewPinchMidpoint = Offset.zero;
    }
    if (_previewPointers.isEmpty) _endCropDrag();
  }

  void _updateCropDrag(Offset delta) {
    if (_previewPointers.length > 1) return;
    final start = _cropDragStart;
    if (start == null || _previewFrameSize.isEmpty) return;
    _cropDragAccum += delta;
    final scale = _cropViewZoom;
    final dx = _cropDragAccum.dx / (_previewFrameSize.width * scale) * _previewWorld.width;
    final dy = _cropDragAccum.dy / (_previewFrameSize.height * scale) * _previewWorld.height;
    final tolX =
        (8.0 / (_previewFrameSize.width * scale) * _previewWorld.width).clamp(0.005, 0.08).toDouble();
    final tolY =
        (8.0 / (_previewFrameSize.height * scale) * _previewWorld.height).clamp(0.005, 0.08).toDouble();
    final extend = start.extendCanvas;
    final minEdge = extend ? -kMaxCanvasExtension : 0.0;
    final maxEdge = extend ? 1.0 + kMaxCanvasExtension : 1.0;
    double? guideX;
    double? guideY;
    if (_cropDragCorner == 'move') {
      final w = start.cropRight - start.cropLeft;
      final h = start.cropBottom - start.cropTop;
      var l = (start.cropLeft + dx).clamp(minEdge, maxEdge - w).toDouble();
      var t = (start.cropTop + dy).clamp(minEdge, maxEdge - h).toDouble();
      if (extend) {
        if (l + w < 0.02) l = 0.02 - w;
        if (l > 0.98) l = 0.98;
        if (t + h < 0.02) t = 0.02 - h;
        if (t > 0.98) t = 0.98;
      }
      if (_snapEnabled) {
        final sx = _snapMoveAxis(l, w, tolX);
        if (sx != null) {
          final snapped = sx.$1.clamp(minEdge, maxEdge - w).toDouble();
          if ((snapped - sx.$1).abs() < 0.0001) {
            l = snapped;
            guideX = sx.$2;
          }
        }
        final sy = _snapMoveAxis(t, h, tolY);
        if (sy != null) {
          final snapped = sy.$1.clamp(minEdge, maxEdge - h).toDouble();
          if ((snapped - sy.$1).abs() < 0.0001) {
            t = snapped;
            guideY = sy.$2;
          }
        }
      }
      _snapGuideX = guideX;
      _snapGuideY = guideY;
      _applyEdit(start.copyWith(
        cropLeft: l,
        cropTop: t,
        cropRight: l + w,
        cropBottom: t + h,
      ));
      return;
    }
    final handle = _cropDragCorner;
    final minW = math.max(
      0.04,
      24 / (_previewFrameSize.width * _cropViewZoom) * _previewWorld.width,
    );
    final minH = math.max(
      0.04,
      24 / (_previewFrameSize.height * _cropViewZoom) * _previewWorld.height,
    );
    final ratio = cropAspectRatio(start.cropAspect, widget.media.width, widget.media.height);
    final isEdge = handle == 'left' || handle == 'right' || handle == 'top' || handle == 'bottom';
    final isLeft = handle == 'tl' || handle == 'bl' || handle == 'left';
    final isTop = handle == 'tl' || handle == 'tr' || handle == 'top';
    double l = start.cropLeft;
    double t = start.cropTop;
    double r = start.cropRight;
    double b = start.cropBottom;
    if (ratio == null) {
      if (isEdge) {
        switch (handle) {
          case 'left':
            l = (l + dx).clamp(minEdge, r - minW).toDouble();
            if (_snapEnabled) {
              final g = _nearestGuide(l, tolX);
              if (g != null && g >= minEdge && r - g >= minW) {
                l = g;
                guideX = g;
              }
            }
          case 'right':
            r = (r + dx).clamp(l + minW, maxEdge).toDouble();
            if (_snapEnabled) {
              final g = _nearestGuide(r, tolX);
              if (g != null && g <= maxEdge && g - l >= minW) {
                r = g;
                guideX = g;
              }
            }
          case 'top':
            t = (t + dy).clamp(minEdge, b - minH).toDouble();
            if (_snapEnabled) {
              final g = _nearestGuide(t, tolY);
              if (g != null && g >= minEdge && b - g >= minH) {
                t = g;
                guideY = g;
              }
            }
          case 'bottom':
            b = (b + dy).clamp(t + minH, maxEdge).toDouble();
            if (_snapEnabled) {
              final g = _nearestGuide(b, tolY);
              if (g != null && g <= maxEdge && g - t >= minH) {
                b = g;
                guideY = g;
              }
            }
        }
        _snapGuideX = guideX;
        _snapGuideY = guideY;
        _applyEdit(start.copyWith(cropLeft: l, cropTop: t, cropRight: r, cropBottom: b));
        return;
      }
      if (isLeft) {
        l = (l + dx).clamp(minEdge, r - minW).toDouble();
        if (_snapEnabled) {
          final g = _nearestGuide(l, tolX);
          if (g != null && g >= minEdge && r - g >= minW) {
            l = g;
            guideX = g;
          }
        }
      } else {
        r = (r + dx).clamp(l + minW, maxEdge).toDouble();
        if (_snapEnabled) {
          final g = _nearestGuide(r, tolX);
          if (g != null && g <= maxEdge && g - l >= minW) {
            r = g;
            guideX = g;
          }
        }
      }
      if (isTop) {
        t = (t + dy).clamp(minEdge, b - minH).toDouble();
        if (_snapEnabled) {
          final g = _nearestGuide(t, tolY);
          if (g != null && g >= minEdge && b - g >= minH) {
            t = g;
            guideY = g;
          }
        }
      } else {
        b = (b + dy).clamp(t + minH, maxEdge).toDouble();
        if (_snapEnabled) {
          final g = _nearestGuide(b, tolY);
          if (g != null && g <= maxEdge && g - t >= minH) {
            b = g;
            guideY = g;
          }
        }
      }
    } else {
      final k = ratio * (widget.media.height / widget.media.width);
      final minWByRatio = math.max(minW, k * minH);
      final minHeight = minWByRatio / k;
      if (isEdge) {
        // Locked aspect: the dragged edge moves and its opposite edge stays
        // anchored; the two adjacent sides scale together around the crop's
        // center along the other axis.
        if (handle == 'top' || handle == 'bottom') {
          final cx = (l + r) / 2;
          final maxWByBounds = 2 * math.min(cx - minEdge, maxEdge - cx);
          final maxH = math.min(handle == 'top' ? b - minEdge : maxEdge - t, maxWByBounds / k);
          final desiredH = handle == 'top' ? b - (t + dy) : (b + dy) - t;
          final h = desiredH.clamp(minHeight, math.max(minHeight, maxH)).toDouble();
          final w = k * h;
          l = (cx - w / 2).clamp(minEdge, maxEdge - w).toDouble();
          r = l + w;
          if (handle == 'top') {
            t = b - h;
          } else {
            b = t + h;
          }
          if (_snapEnabled) {
            final edge = handle == 'top' ? t : b;
            final g = _nearestGuide(edge, tolY);
            if (g != null) {
              final newH = handle == 'top' ? b - g : g - t;
              if (newH >= minHeight - 1e-6) {
                final newW = k * newH;
                final centerX = (l + r) / 2;
                final newL = (centerX - newW / 2).clamp(minEdge, maxEdge - newW).toDouble();
                if ((newL - (centerX - newW / 2)).abs() < 0.001) {
                  l = newL;
                  r = newL + newW;
                  if (handle == 'top') {
                    t = b - newH;
                  } else {
                    b = t + newH;
                  }
                  guideY = g;
                }
              }
            }
          }
        } else {
          final cy = (t + b) / 2;
          final maxHByBounds = 2 * math.min(cy - minEdge, maxEdge - cy);
          final maxW = math.min(handle == 'left' ? r - minEdge : maxEdge - l, k * maxHByBounds);
          final desiredW = handle == 'left' ? r - (l + dx) : (r + dx) - l;
          final w = desiredW.clamp(minWByRatio, math.max(minWByRatio, maxW)).toDouble();
          final h = w / k;
          t = (cy - h / 2).clamp(minEdge, maxEdge - h).toDouble();
          b = t + h;
          if (handle == 'left') {
            l = r - w;
          } else {
            r = l + w;
          }
          if (_snapEnabled) {
            final edge = handle == 'left' ? l : r;
            final g = _nearestGuide(edge, tolX);
            if (g != null) {
              final newW = handle == 'left' ? r - g : g - l;
              if (newW >= minWByRatio - 1e-6) {
                final newH = newW / k;
                final centerY = (t + b) / 2;
                final newT = (centerY - newH / 2).clamp(minEdge, maxEdge - newH).toDouble();
                if ((newT - (centerY - newH / 2)).abs() < 0.001) {
                  t = newT;
                  b = newT + newH;
                  if (handle == 'left') {
                    l = r - newW;
                  } else {
                    r = l + newW;
                  }
                  guideX = g;
                }
              }
            }
          }
        }
        _snapGuideX = guideX;
        _snapGuideY = guideY;
        _applyEdit(start.copyWith(cropLeft: l, cropTop: t, cropRight: r, cropBottom: b));
        return;
      }
      final ax = isLeft ? r : l;
      final ay = isTop ? b : t;
      final desiredW = isLeft ? r - (start.cropLeft + dx) : (start.cropRight + dx) - l;
      final desiredH = isTop ? b - (start.cropTop + dy) : (start.cropBottom + dy) - t;
      var w = math.max(desiredW, desiredH * k);
      final maxWByX = isLeft ? ax - minEdge : maxEdge - ax;
      final maxHByY = isTop ? ay - minEdge : maxEdge - ay;
      final maxW = math.min(maxWByX, maxHByY * k);
      w = w.clamp(minWByRatio, math.max(minWByRatio, maxW)).toDouble();
      final h = w / k;
      l = isLeft ? ax - w : ax;
      r = isLeft ? ax : ax + w;
      t = isTop ? ay - h : ay;
      b = isTop ? ay : ay + h;
      if (_snapEnabled) {
        final xEdge = isLeft ? l : r;
        final yEdge = isTop ? t : b;
        final gx = _nearestGuide(xEdge, tolX);
        final gy = _nearestGuide(yEdge, tolY);
        final dxDist = gx == null ? double.infinity : (gx - xEdge).abs();
        final dyDist = gy == null ? double.infinity : (gy - yEdge).abs();
        if (gx != null && dxDist <= dyDist) {
          final newW = isLeft ? r - gx : gx - l;
          if (newW >= minWByRatio - 1e-6) {
            final newH = newW / k;
            final newL = isLeft ? ax - newW : ax;
            final newR = isLeft ? ax : ax + newW;
            final newT = isTop ? ay - newH : ay;
            final newB = isTop ? ay : ay + newH;
            if (newL >= minEdge - 1e-6 &&
                newR <= maxEdge + 1e-6 &&
                newT >= minEdge - 1e-6 &&
                newB <= maxEdge + 1e-6) {
              l = newL;
              r = newR;
              t = newT;
              b = newB;
              guideX = gx;
            }
          }
        } else if (gy != null) {
          final newH = isTop ? b - gy : gy - t;
          if (newH >= minHeight - 1e-6) {
            final newW = k * newH;
            final newL = isLeft ? ax - newW : ax;
            final newR = isLeft ? ax : ax + newW;
            final newT = isTop ? ay - newH : ay;
            final newB = isTop ? ay : ay + newH;
            if (newL >= minEdge - 1e-6 &&
                newR <= maxEdge + 1e-6 &&
                newT >= minEdge - 1e-6 &&
                newB <= maxEdge + 1e-6) {
              l = newL;
              r = newR;
              t = newT;
              b = newB;
              guideY = gy;
            }
          }
        }
      }
    }
    _snapGuideX = guideX;
    _snapGuideY = guideY;
    _applyEdit(start.copyWith(cropLeft: l, cropTop: t, cropRight: r, cropBottom: b));
  }

  // ---- Build --------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final media = widget.media;
    final mobile = Platform.isAndroid;
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.space, includeRepeats: false): _togglePlayback,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _stepFrame(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _stepFrame(1),
        const SingleActivator(LogicalKeyboardKey.comma): () => _stepFrame(-1),
        const SingleActivator(LogicalKeyboardKey.period): () => _stepFrame(1),
      },
      child: Focus(
        focusNode: _editorFocus,
        child: Padding(
          padding: mobile
              ? const EdgeInsets.fromLTRB(10, 8, 10, 8)
              : const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: mobile
              ? _buildMobileLayoutWithTimelinePinch(media)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildTopBar(),
                    const SizedBox(height: 10),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: _buildPreviewPane()),
                          const SizedBox(width: 12),
                          SizedBox(width: 292, child: _buildSidePanel()),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 188,
                      child: TimelineEditor(
                        controller: widget.controller,
                        path: widget.path,
                        media: media,
                        playhead: _playhead,
                        trimStart: _edit.trimRange(_duration).$1,
                        trimEnd: _edit.trimRange(_duration).$2,
                        playing: _playing,
                        volume: _volume,
                        onPlayhead: _setPlayhead,
                        onPlayheadStart: _onPlayheadScrubStart,
                        onPlayheadEnd: _onPlayheadScrubEnd,
                        onTrimChanged: _setTrimRange,
                        onTogglePlay: _togglePlayback,
                        onSetStartHere: _setStartHere,
                        onSetEndHere: _setEndHere,
                        onStepBackward: () => _stepFrame(-1),
                        onStepForward: () => _stepFrame(1),
                        onGoSegmentStart: _goToSegmentStart,
                        onGoSegmentEnd: _goToSegmentEnd,
                        abMode: _abMode,
                        onToggleAbMode: _toggleAbMode,
                        onVolumeChanged: _onVolumeChanged,
                        onVolumeChangeEnd: _onVolumeChangeEnd,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  /// Captures pointers that start near (or continue a pinch from) the timeline
  /// even when the second finger lands outside the timeline card. This keeps
  /// two-finger zoom usable on phones where the card is only ~200dp tall.
  Widget _buildMobileLayoutWithTimelinePinch(MediaInfo media) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onMobileTimelinePointerDown,
      onPointerMove: _onMobileTimelinePointerMove,
      onPointerUp: _onMobileTimelinePointerEnd,
      onPointerCancel: _onMobileTimelinePointerEnd,
      child: _buildMobileLayout(media),
    );
  }

  Offset? _timelineLocalPoint(Offset globalPosition) {
    final box = _timelineEditorKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.globalToLocal(globalPosition);
  }

  bool _nearTimelineZone(Offset globalPosition) {
    final box = _timelineEditorKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    return globalPosition.dx >= rect.left - 20 &&
        globalPosition.dx <= rect.right + 20 &&
        globalPosition.dy >= rect.top - 8 &&
        globalPosition.dy <= rect.bottom + 72;
  }

  void _onMobileTimelinePointerDown(PointerDownEvent event) {
    final state = _timelineEditorKey.currentState;
    if (state == null) return;
    // The timeline's own Listener runs before this ancestor for pointers that
    // land on the card, so ignore those to avoid double-handling.
    if (state._timelinePointers.containsKey(event.pointer)) return;
    if (_timelinePagePointers.isEmpty &&
        state._timelinePointers.isEmpty &&
        !_nearTimelineZone(event.position)) {
      return;
    }
    final local = _timelineLocalPoint(event.position);
    if (local == null) return;
    _timelinePagePointers.add(event.pointer);
    state._registerTimelinePointerDown(event.pointer, local);
  }

  void _onMobileTimelinePointerMove(PointerMoveEvent event) {
    if (!_timelinePagePointers.contains(event.pointer)) return;
    final local = _timelineLocalPoint(event.position);
    if (local == null) return;
    _timelineEditorKey.currentState?._registerTimelinePointerMove(event.pointer, local);
  }

  void _onMobileTimelinePointerEnd(PointerEvent event) {
    if (!_timelinePagePointers.remove(event.pointer)) return;
    _timelineEditorKey.currentState?._registerTimelinePointerEnd(event.pointer);
  }

  Widget _buildMobileLayout(MediaInfo media) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final aspect = media.width > 0 && media.height > 0 ? media.width / media.height : 16 / 9;
        final maxPreviewH = math.min(constraints.maxHeight * 0.42, 320.0);
        var previewH = constraints.maxWidth / aspect;
        if (previewH > maxPreviewH) previewH = maxPreviewH;
        previewH = previewH.clamp(150.0, 340.0).toDouble();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildTopBar(mobile: true),
            const SizedBox(height: 8),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(height: previewH, child: _buildPreviewPane()),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 196,
                      child: TimelineEditor(
                        key: _timelineEditorKey,
                        controller: widget.controller,
                        path: widget.path,
                        media: media,
                        playhead: _playhead,
                        trimStart: _edit.trimRange(_duration).$1,
                        trimEnd: _edit.trimRange(_duration).$2,
                        playing: _playing,
                        volume: _volume,
                        onPlayhead: _setPlayhead,
                        onPlayheadStart: _onPlayheadScrubStart,
                        onPlayheadEnd: _onPlayheadScrubEnd,
                        onTrimChanged: _setTrimRange,
                        onTogglePlay: _togglePlayback,
                        onSetStartHere: _setStartHere,
                        onSetEndHere: _setEndHere,
                        onStepBackward: () => _stepFrame(-1),
                        onStepForward: () => _stepFrame(1),
                        onGoSegmentStart: _goToSegmentStart,
                        onGoSegmentEnd: _goToSegmentEnd,
                        abMode: _abMode,
                        onToggleAbMode: _toggleAbMode,
                        onVolumeChanged: _onVolumeChanged,
                        onVolumeChangeEnd: _onVolumeChangeEnd,
                      ),
                    ),
                    const SizedBox(height: 8),
                    _buildSidePanel(scrollable: false),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTopBar({bool mobile = false}) {
    final modified = !_edit.isDefault;
    if (mobile) {
      return Row(
        children: [
          SecondaryButton(
            label: S.editBackToCompress,
            icon: Icons.arrow_back_rounded,
            height: 36,
            fontSize: 12.6,
            horizontalPadding: 10,
            onPressed: _close,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        S.editModeTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: ClipColors.text,
                          height: 1.1,
                        ),
                      ),
                    ),
                    if (modified) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: ClipColors.accentSoft,
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(color: ClipColors.accentBorder),
                        ),
                        child: Text(
                          S.editButtonModified,
                          style: const TextStyle(
                            fontSize: 9.6,
                            fontWeight: FontWeight.w700,
                            color: ClipColors.accentDark,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  widget.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.6,
                    color: ClipColors.muted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          IconAction(
            icon: Icons.restart_alt_rounded,
            tooltip: S.editResetFile,
            size: 34,
            iconSize: 18,
            onPressed: _edit.isDefault ? null : _resetFileEdit,
          ),
          if (widget.controller.editCount > 0)
            IconAction(
              icon: Icons.delete_sweep_outlined,
              tooltip: S.editResetAllCount(widget.controller.editCount),
              size: 34,
              iconSize: 18,
              onPressed: _resetAllEdits,
            ),
        ],
      );
    }
    return Row(
      children: [
        SecondaryButton(
          label: S.editBackToCompress,
          icon: Icons.arrow_back_rounded,
          height: 34,
          fontSize: 12.2,
          horizontalPadding: 11,
          onPressed: _close,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      S.editModeTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: ClipColors.text, height: 1.1),
                    ),
                  ),
                  if (modified) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: ClipColors.accentSoft,
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(color: ClipColors.accentBorder),
                      ),
                      child: Text(
                        S.editButtonModified,
                        style: const TextStyle(fontSize: 9.6, fontWeight: FontWeight.w700, color: ClipColors.accentDark),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                widget.path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.2, color: ClipColors.muted, fontWeight: FontWeight.w500),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        SecondaryButton(
          label: S.editResetFile,
          icon: Icons.restart_alt_rounded,
          height: 30,
          fontSize: 11.2,
          iconSize: 14,
          horizontalPadding: 8,
          onPressed: _edit.isDefault ? null : _resetFileEdit,
        ),
        const SizedBox(width: 6),
        SecondaryButton(
          label: S.editResetAllCount(widget.controller.editCount),
          icon: Icons.delete_sweep_outlined,
          height: 30,
          fontSize: 11.2,
          iconSize: 14,
          horizontalPadding: 8,
          onPressed: widget.controller.editCount == 0 ? null : _resetAllEdits,
        ),
      ],
    );
  }

  Widget _buildPreviewPane() {
    final media = widget.media;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0F131B),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xFF242C3C)),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availW = math.max(40.0, constraints.maxWidth - 24);
          final availH = math.max(40.0, constraints.maxHeight - 24);
          final world = _frozenPreviewWorld ?? _previewWorldFor(_edit);
          _previewWorld = world;
          final worldW = math.max(0.01, world.width);
          final worldH = math.max(0.01, world.height);
          final worldPixelW = worldW * media.width;
          final worldPixelH = worldH * media.height;
          final fitScale = math.min(availW / worldPixelW, availH / worldPixelH);
          final fw = math.max(1.0, worldPixelW * fitScale);
          final fh = math.max(1.0, worldPixelH * fitScale);
          _previewFrameSize = Size(fw, fh);
          final left = (constraints.maxWidth - fw) / 2;
          final top = (constraints.maxHeight - fh) / 2;
          final zoom = _cropViewZoom;
          final center = _cropViewCenter;
          double mapX(double u) => ((u - world.left) / worldW - center.dx) * zoom * fw + fw / 2;
          double mapY(double v) => ((v - world.top) / worldH - center.dy) * zoom * fh + fh / 2;
          final sourceLeft = mapX(0);
          final sourceTop = mapY(0);
          final sourceWidth = mapX(1) - sourceLeft;
          final sourceHeight = mapY(1) - sourceTop;
          final cropRect = Rect.fromLTRB(
            mapX(_edit.cropLeft),
            mapY(_edit.cropTop),
            mapX(_edit.cropRight),
            mapY(_edit.cropBottom),
          );
          final showCanvasFill = _edit.extendCanvas && cropRect.width > 0.5 && cropRect.height > 0.5;
          final canvasBackground = showCanvasFill ? _buildCanvasBackgroundPreview(cropRect) : null;
          final guideXPreview = _snapGuideX == null ? null : mapX(_snapGuideX!);
          final guideYPreview = _snapGuideY == null ? null : mapY(_snapGuideY!);
          final handles = <Widget>[];
          final touch = Platform.isAndroid;
          void addHandle(String corner, Offset point, MouseCursor cursor) {
            // Touch phones need a forgiving invisible hit target; the visible
            // square stays compact and centered inside it. Keep the handle
            // mounted at the preview edge while the pointer travels outside so
            // the active drag is never aborted.
            final hit = touch ? 44.0 : 28.0;
            final visual = touch ? 18.0 : 12.0;
            final cx = point.dx.clamp(hit / 2, math.max(hit / 2, fw - hit / 2)).toDouble();
            final cy = point.dy.clamp(hit / 2, math.max(hit / 2, fh - hit / 2)).toDouble();
            handles.add(Positioned(
              key: ValueKey('crop-handle-$corner'),
              left: (cx - hit / 2).clamp(0.0, math.max(0.0, fw - hit)).toDouble(),
              top: (cy - hit / 2).clamp(0.0, math.max(0.0, fh - hit)).toDouble(),
              width: hit,
              height: hit,
              child: MouseRegion(
                cursor: cursor,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => _startCropResize(corner),
                  onPanUpdate: (details) => _updateCropDrag(details.delta),
                  onPanEnd: (_) => _endCropDrag(),
                  onPanCancel: _endCropDrag,
                  child: Center(
                    child: IgnorePointer(
                      child: Container(
                        width: visual,
                        height: visual,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(touch ? 3 : 2),
                          border: Border.all(color: ClipColors.accent, width: touch ? 2.2 : 1.6),
                          boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 4)],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ));
          }
          void addEdgeHandle(String edge, MouseCursor cursor) {
            final thickness = touch ? 28.0 : 10.0;
            final clearance = touch ? 28.0 : 9.0;
            final horizontalEdge = edge == 'top' || edge == 'bottom';
            final rawLength = horizontalEdge
                ? cropRect.width - clearance * 2
                : cropRect.height - clearance * 2;
            final length = math.max(12.0, rawLength);
            final edgeWidth = horizontalEdge
                ? math.min(length, math.max(thickness, fw))
                : thickness;
            final edgeHeight = horizontalEdge
                ? thickness
                : math.min(length, math.max(thickness, fh));
            final edgeX = horizontalEdge
                ? cropRect.left + cropRect.width / 2
                : (edge == 'left' ? cropRect.left : cropRect.right);
            final edgeY = horizontalEdge
                ? (edge == 'top' ? cropRect.top : cropRect.bottom)
                : cropRect.top + cropRect.height / 2;
            final left = (edgeX - edgeWidth / 2)
                .clamp(0.0, math.max(0.0, fw - edgeWidth))
                .toDouble();
            final top = (edgeY - edgeHeight / 2)
                .clamp(0.0, math.max(0.0, fh - edgeHeight))
                .toDouble();
            final gripThickness = touch ? 6.0 : 4.0;
            final gripLength = touch ? 42.0 : 28.0;
            final gripWidth = horizontalEdge ? math.min(gripLength, edgeWidth) : gripThickness;
            final gripHeight = horizontalEdge ? gripThickness : math.min(gripLength, edgeHeight);
            handles.add(Positioned(
              key: ValueKey('crop-edge-$edge'),
              left: left,
              top: top,
              width: edgeWidth,
              height: edgeHeight,
              child: MouseRegion(
                cursor: cursor,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => _startCropResize(edge),
                  onPanUpdate: (details) => _updateCropDrag(details.delta),
                  onPanEnd: (_) => _endCropDrag(),
                  onPanCancel: _endCropDrag,
                  child: Center(
                    child: IgnorePointer(
                      child: Container(
                        width: gripWidth,
                        height: gripHeight,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(color: ClipColors.accent, width: 1.2),
                          boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 4)],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ));
          }
          addEdgeHandle('top', SystemMouseCursors.resizeUpDown);
          addEdgeHandle('bottom', SystemMouseCursors.resizeUpDown);
          addEdgeHandle('left', SystemMouseCursors.resizeLeftRight);
          addEdgeHandle('right', SystemMouseCursors.resizeLeftRight);
          addHandle('tl', cropRect.topLeft, SystemMouseCursors.resizeUpLeft);
          addHandle('tr', cropRect.topRight, SystemMouseCursors.resizeUpRight);
          addHandle('bl', cropRect.bottomLeft, SystemMouseCursors.resizeDownLeft);
          addHandle('br', cropRect.bottomRight, SystemMouseCursors.resizeDownRight);

          return Stack(
            children: [
              Positioned(
                left: left,
                top: top,
                width: fw,
                height: fh,
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerSignal: _onPreviewPointerSignal,
                  onPointerDown: _onPreviewPointerDown,
                  onPointerMove: _onPreviewPointerMove,
                  onPointerUp: _onPreviewPointerEnd,
                  onPointerCancel: _onPreviewPointerEnd,
                  child: Stack(
                    clipBehavior: Clip.hardEdge,
                    fit: StackFit.expand,
                    children: [
                      const ColoredBox(color: Color(0xFF161B26)),
                      if (canvasBackground != null)
                        Positioned.fromRect(
                          rect: cropRect,
                          child: IgnorePointer(
                            child: ClipRect(child: canvasBackground),
                          ),
                        ),
                      Positioned(
                        left: sourceLeft,
                        top: sourceTop,
                        width: sourceWidth,
                        height: sourceHeight,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (_previewBytes != null)
                              Image.memory(
                                _previewBytes!,
                                fit: BoxFit.fill,
                                gaplessPlayback: true,
                                filterQuality: FilterQuality.medium,
                              ),
                            IgnorePointer(
                              child: Opacity(
                                opacity: _showVideoLayer ? 1 : 0,
                                child: Video(
                                  controller: _videoController,
                                  controls: NoVideoControls,
                                  fit: BoxFit.fill,
                                  fill: const Color(0xFF161B26),
                                  aspectRatio: media.width / media.height,
                                  filterQuality: FilterQuality.medium,
                                  wakelock: false,
                                  pauseUponEnteringBackgroundMode: false,
                                  resumeUponEnteringForegroundMode: false,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (zoom > 1.0001)
                        Positioned.fill(
                          child: MouseRegion(
                            cursor: SystemMouseCursors.grab,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onPanUpdate: (details) {
                                if (_previewPointers.length <= 1) {
                                  _panCropView(details.delta);
                                }
                              },
                            ),
                          ),
                        ),
                      CustomPaint(
                        painter: _CropOverlayPainter(
                          cropRect: cropRect,
                          guideX: guideXPreview,
                          guideY: guideYPreview,
                        ),
                      ),
                      Positioned.fromRect(
                        rect: cropRect,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.move,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onPanStart: (_) => _startCropMove(),
                            onPanUpdate: (details) => _updateCropDrag(details.delta),
                            onPanEnd: (_) => _endCropDrag(),
                            onPanCancel: _endCropDrag,
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                      ...handles,
                      if ((zoom - 1.0).abs() > 0.0001)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: IgnorePointer(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xB30B0F16),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Text(
                                '${(zoom * 100).round()}%',
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (!_previewSynced)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: ColoredBox(
                              color: _playing
                                  ? Colors.black.withValues(alpha: 0.22)
                                  : Colors.black.withValues(alpha: _previewBytes == null ? 0.45 : 0.38),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      _syncOverlayText,
                                      style: const TextStyle(fontSize: 11.5, color: Colors.white, fontWeight: FontWeight.w600),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Tooltip(
                          message: _syncTooltip,
                          waitDuration: const Duration(milliseconds: 400),
                          child: Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              color: const Color(0xB30B0F16),
                              borderRadius: BorderRadius.circular(3),
                              border: Border.all(
                                color: _previewSynced && !_previewFailed
                                    ? const Color(0xFF62D19A).withValues(alpha: 0.7)
                                    : const Color(0xFFFFB74D).withValues(alpha: 0.7),
                              ),
                            ),
                            alignment: Alignment.center,
                            child: _previewFailed && !_playing
                                ? const Icon(Icons.error_outline_rounded, size: 15, color: Color(0xFFFFB74D))
                                : _previewSynced
                                    ? const Icon(Icons.check_rounded, size: 15, color: Color(0xFF62D19A))
                                    : const SizedBox(
                                        width: 12,
                                        height: 12,
                                        child: CircularProgressIndicator(strokeWidth: 1.8, color: Color(0xFFFFB74D)),
                                      ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _applySaturationPreview(Widget child, double saturation) {
    final s = saturation.clamp(0.0, 2.0).toDouble();
    if ((s - 1.0).abs() < 0.001) return child;
    return ColorFiltered(
      colorFilter: ColorFilter.matrix([
        0.213 + 0.787 * s, 0.715 - 0.715 * s, 0.072 - 0.072 * s, 0, 0,
        0.213 - 0.213 * s, 0.715 + 0.285 * s, 0.072 - 0.072 * s, 0, 0,
        0.213 - 0.213 * s, 0.715 - 0.715 * s, 0.072 + 0.928 * s, 0, 0,
        0, 0, 0, 1, 0,
      ]),
      child: child,
    );
  }

  Widget _buildCanvasBackgroundPreview(Rect canvasRect) {
    final first = Color(_edit.fillColor);
    final second = Color(_edit.fillColor2);
    switch (_edit.fillType) {
      case CanvasFillType.solid:
        return ColoredBox(color: first);
      case CanvasFillType.gradient:
        final Alignment begin;
        final Alignment end;
        switch (_edit.gradientDirection) {
          case 1:
            begin = Alignment.centerLeft;
            end = Alignment.centerRight;
          case 2:
            begin = Alignment.topLeft;
            end = Alignment.bottomRight;
          default:
            begin = Alignment.topCenter;
            end = Alignment.bottomCenter;
        }
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: begin,
              end: end,
              colors: [first, second],
            ),
          ),
        );
      case CanvasFillType.blur:
      case CanvasFillType.ambient:
        final Widget source;
        if (_showVideoLayer) {
          source = Video(
            controller: _videoController,
            controls: NoVideoControls,
            fit: BoxFit.cover,
            fill: first,
            aspectRatio: widget.media.width / widget.media.height,
            filterQuality: FilterQuality.low,
            wakelock: false,
            pauseUponEnteringBackgroundMode: false,
            resumeUponEnteringForegroundMode: false,
            subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
          );
        } else if (_previewBytes != null) {
          source = Image.memory(
            _previewBytes!,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.low,
          );
        } else {
          return ColoredBox(color: first);
        }
        final sigma = _edit.fillType == CanvasFillType.ambient
            ? math.max(24.0, canvasRect.height * 0.12).clamp(24.0, 90.0).toDouble()
            : (_edit.blurSigma * canvasRect.height / 1080.0).clamp(1.5, 80.0).toDouble();
        final zoom = _edit.fillType == CanvasFillType.blur
            ? _edit.backgroundZoom.clamp(1.0, 3.0).toDouble()
            : 1.15;
        Widget content = Transform.scale(
          scale: zoom,
          child: source,
        );
        content = ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
          child: content,
        );
        content = _applySaturationPreview(content, _edit.saturation);
        if (_edit.darken > 0.001) {
          content = Stack(
            fit: StackFit.expand,
            children: [
              content,
              ColoredBox(color: Colors.black.withValues(alpha: _edit.darken.clamp(0.0, 1.0))),
            ],
          );
        }
        return ClipRect(child: content);
    }
  }

  String _anchorTooltip(double ax, double ay) {
    final parts = <String>[];
    if (ay == 0) parts.add(S.editAnchorTop);
    if (ay == 1) parts.add(S.editAnchorBottom);
    if (ax == 0) parts.add(S.editAnchorLeft);
    if (ax == 1) parts.add(S.editAnchorRight);
    if (parts.isEmpty) return S.editAnchorCenter;
    return parts.join(' · ');
  }

  Widget _buildAnchorGrid(double currentX, double currentY) {
    const xs = [0.0, 0.5, 1.0];
    const ys = [0.0, 0.5, 1.0];
    const icons = <List<IconData>>[
      [Icons.north_west_rounded, Icons.north_rounded, Icons.north_east_rounded],
      [Icons.west_rounded, Icons.radio_button_unchecked, Icons.east_rounded],
      [Icons.south_west_rounded, Icons.south_rounded, Icons.south_east_rounded],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var row = 0; row < 3; row++)
          Padding(
            padding: EdgeInsets.only(bottom: row == 2 ? 0 : 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var col = 0; col < 3; col++)
                  Padding(
                    padding: EdgeInsets.only(right: col == 2 ? 0 : 4),
                    child: _CanvasAnchorButton(
                      icon: icons[row][col],
                      tooltip: _anchorTooltip(xs[col], ys[row]),
                      selected: (currentX - xs[col]).abs() < 0.25 &&
                          (currentY - ys[row]).abs() < 0.25,
                      onTap: () => _setCanvasAnchor(xs[col], ys[row]),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  List<Widget> _buildFillParams(CanvasFillType type) {
    const labelStyle = TextStyle(
      fontSize: 9.4,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.6,
      color: ClipColors.muted,
    );
    final edit = _edit;
    Widget colorPicker(int value, ValueChanged<int> onChanged) {
      return _FillColorPicker(value: value, onChanged: onChanged);
    }

    switch (type) {
      case CanvasFillType.solid:
        return [
          colorPicker(edit.fillColor, (c) => _applyEdit(_edit.copyWith(fillColor: c))),
        ];
      case CanvasFillType.gradient:
        return [
          Text(S.editCanvasFillColor1, style: labelStyle),
          const SizedBox(height: 4),
          colorPicker(edit.fillColor, (c) => _applyEdit(_edit.copyWith(fillColor: c))),
          const SizedBox(height: 7),
          Text(S.editCanvasFillColor2, style: labelStyle),
          const SizedBox(height: 4),
          colorPicker(edit.fillColor2, (c) => _applyEdit(_edit.copyWith(fillColor2: c))),
          const SizedBox(height: 7),
          Text(S.editCanvasGradientDirection, style: labelStyle),
          const SizedBox(height: 4),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              _AspectChip(
                label: S.editCanvasGradientVertical,
                selected: edit.gradientDirection == 0,
                onTap: () => _applyEdit(_edit.copyWith(gradientDirection: 0)),
              ),
              _AspectChip(
                label: S.editCanvasGradientHorizontal,
                selected: edit.gradientDirection == 1,
                onTap: () => _applyEdit(_edit.copyWith(gradientDirection: 1)),
              ),
              _AspectChip(
                label: S.editCanvasGradientDiagonal,
                selected: edit.gradientDirection == 2,
                onTap: () => _applyEdit(_edit.copyWith(gradientDirection: 2)),
              ),
            ],
          ),
        ];
      case CanvasFillType.blur:
        return [
          _ParamSlider(
            label: S.editCanvasBlurStrength,
            valueText: '${edit.blurSigma.round()}',
            value: edit.blurSigma,
            min: 5,
            max: 80,
            onChanged: (v) => _applyEdit(_edit.copyWith(blurSigma: v)),
          ),
          _ParamSlider(
            label: S.editCanvasBackgroundZoom,
            valueText: '${(edit.backgroundZoom * 100).round()}%',
            value: edit.backgroundZoom,
            min: 1.0,
            max: 3.0,
            onChanged: (v) => _applyEdit(_edit.copyWith(backgroundZoom: v)),
          ),
          _ParamSlider(
            label: S.editCanvasDarken,
            valueText: '${(edit.darken * 100).round()}%',
            value: edit.darken,
            min: 0,
            max: 0.8,
            onChanged: (v) => _applyEdit(_edit.copyWith(darken: v)),
          ),
          _ParamSlider(
            label: S.editCanvasSaturation,
            valueText: '${(edit.saturation * 100).round()}%',
            value: edit.saturation,
            min: 0.3,
            max: 1.8,
            onChanged: (v) => _applyEdit(_edit.copyWith(saturation: v)),
          ),
        ];
      case CanvasFillType.ambient:
        return [
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              S.editCanvasAmbientHint,
              style: const TextStyle(
                fontSize: 9.8,
                fontWeight: FontWeight.w500,
                color: ClipColors.muted,
                height: 1.25,
              ),
            ),
          ),
          _ParamSlider(
            label: S.editCanvasDarken,
            valueText: '${(edit.darken * 100).round()}%',
            value: edit.darken,
            min: 0,
            max: 0.8,
            onChanged: (v) => _applyEdit(_edit.copyWith(darken: v)),
          ),
          _ParamSlider(
            label: S.editCanvasSaturation,
            valueText: '${(edit.saturation * 100).round()}%',
            value: edit.saturation,
            min: 0.3,
            max: 1.8,
            onChanged: (v) => _applyEdit(_edit.copyWith(saturation: v)),
          ),
        ];
    }
  }

  Widget _buildCanvasControls() {
    const sectionLabelStyle = TextStyle(
      fontSize: 9.4,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.7,
      color: ClipColors.muted,
    );
    final edit = _edit;
    final w = edit.cropRight - edit.cropLeft;
    final h = edit.cropBottom - edit.cropTop;
    final ax = (1 - w).abs() > 0.001 ? (edit.cropLeft / (1 - w)).clamp(0.0, 1.0).toDouble() : 0.5;
    final ay = (1 - h).abs() > 0.001 ? (edit.cropTop / (1 - h)).clamp(0.0, 1.0).toDouble() : 0.5;
    final videoScale = _canvasVideoScale();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(8, 5, 4, 5),
          decoration: BoxDecoration(
            color: edit.extendCanvas ? ClipColors.accentSoft : ClipColors.field,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: edit.extendCanvas ? ClipColors.accentBorder : ClipColors.divider,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      S.editCanvasToggle,
                      style: TextStyle(
                        fontSize: 11.2,
                        fontWeight: FontWeight.w700,
                        color: edit.extendCanvas ? ClipColors.accentDark : ClipColors.text,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      S.editCanvasToggleHint,
                      style: const TextStyle(
                        fontSize: 9.6,
                        fontWeight: FontWeight.w500,
                        color: ClipColors.muted,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
              Transform.scale(
                scale: 0.78,
                child: SwitchTheme(
                  data: SwitchThemeData(
                    thumbColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected) ? ClipColors.accent : null,
                    ),
                    trackColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? ClipColors.accent.withValues(alpha: 0.35)
                          : null,
                    ),
                  ),
                  child: Switch(
                    value: edit.extendCanvas,
                    onChanged: _setCanvasExtend,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (edit.extendCanvas) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              SecondaryButton(
                label: S.editCanvasFitVideo,
                icon: Icons.fit_screen_rounded,
                height: 28,
                fontSize: 10.4,
                iconSize: 13,
                horizontalPadding: 7,
                radius: 4,
                onPressed: _fitCanvasContain,
              ),
              SecondaryButton(
                label: S.editCanvasFillFrame,
                icon: Icons.crop_square_rounded,
                height: 28,
                fontSize: 10.4,
                iconSize: 13,
                horizontalPadding: 7,
                radius: 4,
                onPressed: _fitCanvasCover,
              ),
            ],
          ),
          const SizedBox(height: 5),
          _ParamSlider(
            label: S.editCanvasVideoScale,
            valueText: '${(videoScale * 100).round()}%',
            value: videoScale,
            min: 0.35,
            max: 3.5,
            onChanged: _setCanvasVideoScale,
          ),
          const SizedBox(height: 4),
          Text(S.editCanvasPositionLabel, style: sectionLabelStyle),
          const SizedBox(height: 5),
          _buildAnchorGrid(ax, ay),
          const SizedBox(height: 9),
          Text(S.editCanvasFillLabel, style: sectionLabelStyle),
          const SizedBox(height: 5),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              _AspectChip(
                label: S.editCanvasFillSolid,
                selected: edit.fillType == CanvasFillType.solid,
                onTap: () => _applyEdit(_edit.copyWith(fillType: CanvasFillType.solid)),
              ),
              _AspectChip(
                label: S.editCanvasFillGradient,
                selected: edit.fillType == CanvasFillType.gradient,
                onTap: () => _applyEdit(_edit.copyWith(fillType: CanvasFillType.gradient)),
              ),
              _AspectChip(
                label: S.editCanvasFillBlur,
                selected: edit.fillType == CanvasFillType.blur,
                onTap: () => _applyEdit(_edit.copyWith(fillType: CanvasFillType.blur)),
              ),
              _AspectChip(
                label: S.editCanvasFillAmbient,
                selected: edit.fillType == CanvasFillType.ambient,
                onTap: () => _applyEdit(_edit.copyWith(fillType: CanvasFillType.ambient)),
              ),
            ],
          ),
          const SizedBox(height: 7),
          ..._buildFillParams(edit.fillType),
        ],
      ],
    );
  }

  Widget _buildFrameTabContent() {
    final media = widget.media;
    final crop = _edit.cropPixels(media.width, media.height);
    final cropSummary = _edit.hasCrop
        ? '${media.width}×${media.height} → ${crop.width}×${crop.height}'
        : '${media.width}×${media.height}';
    final range = _edit.trimRange(_duration);
    final segmentSummary =
        '${formatEditTime(range.$1)} – ${formatEditTime(range.$2)} (${formatEditTime(range.$2 - range.$1)})';
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
            Text(
              S.editCropTitle,
              style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800, color: ClipColors.text, height: 1.1),
            ),
            const SizedBox(height: 10),
            Text(
              S.editAspectLabel,
              style: const TextStyle(fontSize: 9.4, fontWeight: FontWeight.w700, letterSpacing: 0.7, color: ClipColors.muted),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                for (final aspect in kCropAspectPresets)
                  _AspectChip(
                    label: aspect == 'original'
                        ? S.editAspectOriginal
                        : aspect == 'free'
                            ? S.editAspectFree
                            : aspect,
                    selected: _edit.cropAspect == aspect,
                    onTap: () => _setCropAspect(aspect),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            _buildCanvasControls(),
            const SizedBox(height: 10),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                SecondaryButton(
                  label: S.editCropReset,
                  icon: Icons.crop_free_rounded,
                  height: 30,
                  fontSize: 11.4,
                  iconSize: 14,
                  horizontalPadding: 9,
                  onPressed: _edit.hasCrop || _edit.cropAspect != 'original' || _edit.extendCanvas
                      ? _resetCrop
                      : null,
                ),
                SecondaryButton(
                  label: S.editSnapToggle,
                  icon: Icons.grid_goldenratio_rounded,
                  tooltip: S.editSnapToggleTooltip,
                  height: 30,
                  fontSize: 11.4,
                  iconSize: 14,
                  horizontalPadding: 9,
                  foreground: _snapEnabled ? ClipColors.accentDark : null,
                  background: _snapEnabled ? ClipColors.accentSoft : null,
                  borderColor: _snapEnabled ? ClipColors.accentBorder : null,
                  onPressed: () => _setSnapEnabled(!_snapEnabled),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${S.editCropZoomLabel}: ${(_cropViewZoom * 100).round()}%',
                    style: const TextStyle(fontSize: 11.0, color: ClipColors.textSecondary, fontWeight: FontWeight.w600),
                  ),
                ),
                IconAction(
                  icon: Icons.zoom_out_rounded,
                  tooltip: S.editViewZoomOut,
                  size: 26,
                  iconSize: 15,
                  onPressed: () => _zoomCropViewBy(1 / 1.25),
                ),
                IconAction(
                  icon: Icons.zoom_in_rounded,
                  tooltip: S.editViewZoomIn,
                  size: 26,
                  iconSize: 15,
                  onPressed: () => _zoomCropViewBy(1.25),
                ),
                const SizedBox(width: 3),
                SecondaryButton(
                  label: S.editCropZoomReset,
                  icon: Icons.zoom_out_map_rounded,
                  height: 26,
                  fontSize: 10.4,
                  iconSize: 13,
                  horizontalPadding: 7,
                  onPressed: ((_cropViewZoom - 1.0).abs() > 0.0001 ||
                          _cropViewCenter != const Offset(0.5, 0.5))
                      ? _resetCropView
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              Platform.isAndroid ? S.editCropHintMobile : S.editCropHint,
              style: const TextStyle(fontSize: 10.8, color: ClipColors.muted, height: 1.32, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 10),
            const Divider(height: 1, color: ClipColors.divider),
            const SizedBox(height: 9),
            Text(
              S.editCropSummary(cropSummary),
              style: const TextStyle(fontSize: 11.4, color: ClipColors.textSecondary, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              S.editSegmentSummary(segmentSummary),
              style: const TextStyle(fontSize: 11.4, color: ClipColors.textSecondary, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              Platform.isAndroid ? S.editTimelineHintMobile : S.editTimelineHint,
              style: const TextStyle(fontSize: 10.4, color: ClipColors.muted, height: 1.3, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 10),
            const Divider(height: 1, color: ClipColors.divider),
            const SizedBox(height: 9),
            Text(
              S.editEditsSessionHint,
              style: const TextStyle(fontSize: 10.8, color: ClipColors.muted, height: 1.32, fontWeight: FontWeight.w500),
            ),
      ],
    );
    return content;
  }

  Widget _buildSidePanel({bool scrollable = true}) {
    final body = _sideTab == 0
        ? _buildFrameTabContent()
        : _buildAudioTabContent();
    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.hasBoundedHeight;
        return Container(
          decoration: cardDecoration(radius: 4, elevated: true),
          clipBehavior: Clip.antiAlias,
          child: Row(
            crossAxisAlignment:
                bounded ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
                  child: scrollable
                      ? SingleChildScrollView(
                          // Reserve a gutter so the overlay scrollbar never
                          // covers track buttons, fields or hint text.
                          padding: const EdgeInsets.only(right: 14, bottom: 4),
                          child: body,
                        )
                      : body,
                ),
              ),
              Container(
                width: 32,
                decoration: const BoxDecoration(
                  color: Color(0xFFF5F7FA),
                  border: Border(left: BorderSide(color: ClipColors.divider)),
                ),
                padding: const EdgeInsets.fromLTRB(3, 8, 3, 8),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SideTabButton(
                        icon: Icons.crop_rounded,
                        tooltip: S.editTabFrameTooltip,
                        selected: _sideTab == 0,
                        onTap: () => _selectSideTab(0),
                      ),
                      const SizedBox(height: 4),
                      _SideTabButton(
                        icon: Icons.graphic_eq_rounded,
                        tooltip: S.editTabAudioTooltip,
                        selected: _sideTab == 1,
                        showDot: _edit.hasAudioEdit,
                        onTap: () => _selectSideTab(1),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAudioTabContent() {
    const titleStyle = TextStyle(
      fontSize: 12.8,
      fontWeight: FontWeight.w800,
      color: ClipColors.text,
      height: 1.1,
    );
    const hintStyle = TextStyle(
      fontSize: 10.2,
      fontWeight: FontWeight.w500,
      color: ClipColors.muted,
      height: 1.3,
    );
    final tracks = widget.media.allAudioTracks;
    if (tracks.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            S.editAudioTitle,
            style: titleStyle,
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: ClipColors.field,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: ClipColors.divider),
            ),
            child: Text(
              S.editAudioNoTracks,
              style: const TextStyle(
                fontSize: 11.2,
                color: ClipColors.textSecondary,
                height: 1.3,
              ),
            ),
          ),
        ],
      );
    }
    var audibleCount = 0;
    for (final track in tracks) {
      if (_edit.isAudioTrackAudible(track.audioIndex)) audibleCount++;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                S.editAudioTitle,
                style: titleStyle,
              ),
            ),
            if (_edit.hasAudioEdit)
              IconAction(
                icon: Icons.restart_alt_rounded,
                tooltip: S.editAudioReset,
                size: 28,
                iconSize: 16,
                onPressed: _resetAudioTracks,
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          S.editAudioMixSummary(audibleCount, tracks.length),
          style: const TextStyle(
            fontSize: 10.6,
            fontWeight: FontWeight.w700,
            color: ClipColors.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        for (final track in tracks)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _buildAudioTrackCard(track),
          ),
        const SizedBox(height: 2),
        Text(S.editAudioHint, style: hintStyle),
        if (tracks.length > 1) ...[
          const SizedBox(height: 6),
          Text(S.editAudioDefaultHint, style: hintStyle),
        ],
        const SizedBox(height: 6),
        Text(S.editAudioPreviewHint, style: hintStyle),
      ],
    );
  }

  Widget _buildAudioTrackCard(AudioTrackInfo track) {
    final state = _edit.audioTrackState(track.audioIndex);
    final audible = _edit.isAudioTrackAudible(track.audioIndex);
    final meta = <String>[
      if (track.codec.trim().isNotEmpty) track.codec.trim().toUpperCase(),
      if (track.channels > 0) '${track.channels} ch',
      if (track.sampleRate > 0)
        '${(track.sampleRate / 1000).toStringAsFixed(track.sampleRate % 1000 == 0 ? 0 : 1)} kHz',
      if (track.bitrateKbps > 0) '${track.bitrateKbps} kbps',
      if (track.displayLabel.isNotEmpty) track.displayLabel,
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      decoration: BoxDecoration(
        color: state.solo ? ClipColors.accentSoft : Colors.white,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: state.solo ? ClipColors.accentBorder : ClipColors.divider,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: audible
                        ? const Color(0xFF22A06B)
                        : const Color(0xFFB8C0CC),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      S.editAudioTrackTitle(track.audioIndex + 1),
                      style: TextStyle(
                        fontSize: 11.4,
                        fontWeight: FontWeight.w800,
                        color: audible ? ClipColors.text : ClipColors.muted,
                        height: 1.15,
                      ),
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        meta,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 9.4,
                          fontWeight: FontWeight.w500,
                          color: ClipColors.muted,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              _MsToggleButton(
                label: 'M',
                active: state.muted,
                tooltip: state.muted ? S.editAudioMuteOff : S.editAudioMuteOn,
                activeBackground: const Color(0xFFFFE8E8),
                activeForeground: const Color(0xFFB42318),
                activeBorder: const Color(0xFFF1A7A7),
                onTap: () => _toggleAudioMute(track.audioIndex),
              ),
              const SizedBox(width: 4),
              _MsToggleButton(
                label: 'S',
                active: state.solo,
                tooltip: state.solo ? S.editAudioSoloOff : S.editAudioSoloOn,
                onTap: () => _toggleAudioSolo(track.audioIndex),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                S.editAudioGain,
                style: const TextStyle(
                  fontSize: 9.6,
                  fontWeight: FontWeight.w700,
                  color: ClipColors.muted,
                ),
              ),
              const Spacer(),
              _AudioGainField(
                value: state.gainDb,
                onChanged: (v) => _setAudioGain(track.audioIndex, v),
              ),
            ],
          ),
          SizedBox(
            height: 26,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.5,
                activeTrackColor: ClipColors.accent,
                inactiveTrackColor: ClipColors.border,
                thumbColor: ClipColors.accent,
                overlayColor: ClipColors.accent.withValues(alpha: 0.12),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 9),
                trackShape: const RectangularSliderTrackShape(),
              ),
              child: Slider(
                value: state.gainDb
                    .clamp(kMinAudioGainDb, kMaxAudioGainDb)
                    .toDouble(),
                min: kMinAudioGainDb,
                max: kMaxAudioGainDb,
                divisions: 240,
                onChanged: (v) => _setAudioGain(track.audioIndex, v),
              ),
            ),
          ),
          const SizedBox(height: 2),
          _AudioPeakMeter(
            loading: _audioPeaksLoading.contains(track.audioIndex),
            sourcePeakDb: _audioPeakDb[track.audioIndex],
            gainDb: state.gainDb,
          ),
        ],
      ),
    );
  }
}

class _SideTabButton extends StatelessWidget {
  const _SideTabButton({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
    this.showDot = false,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Material(
        color: selected ? ClipColors.accentSoft : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(3),
          side: BorderSide(
            color: selected ? ClipColors.accentBorder : Colors.transparent,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 26,
            height: 28,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected ? ClipColors.accentDark : ClipColors.muted,
                ),
                if (showDot)
                  Positioned(
                    right: 3,
                    top: 3,
                    child: Container(
                      width: 5,
                      height: 5,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: ClipColors.accent,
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

class _MsToggleButton extends StatelessWidget {
  const _MsToggleButton({
    required this.label,
    required this.active,
    required this.tooltip,
    required this.onTap,
    this.activeBackground = ClipColors.accentSoft,
    this.activeForeground = ClipColors.accentDark,
    this.activeBorder = ClipColors.accentBorder,
  });

  final String label;
  final bool active;
  final String tooltip;
  final VoidCallback onTap;
  final Color activeBackground;
  final Color activeForeground;
  final Color activeBorder;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Material(
        color: active ? activeBackground : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(3),
          side: BorderSide(color: active ? activeBorder : ClipColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: const Color(0xFFF3F5F8),
          child: SizedBox(
            width: 25,
            height: 24,
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 10.6,
                  fontWeight: FontWeight.w800,
                  color: active ? activeForeground : ClipColors.textSecondary,
                  height: 1,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AudioGainField extends StatefulWidget {
  const _AudioGainField({required this.value, required this.onChanged});

  final double value;
  final ValueChanged<double> onChanged;

  @override
  State<_AudioGainField> createState() => _AudioGainFieldState();
}

class _AudioGainFieldState extends State<_AudioGainField> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  static String _format(double value) {
    if (value.abs() < 0.05) return '0';
    final rounded = value.roundToDouble();
    final text = (rounded - value).abs() < 0.05
        ? rounded.round().toString()
        : value.toStringAsFixed(1);
    return value > 0 ? '+$text' : text;
  }

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _format(widget.value));
    _focusNode = FocusNode()..addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant _AudioGainField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focusNode.hasFocus &&
        (oldWidget.value - widget.value).abs() > 0.0005) {
      _controller.text = _format(widget.value);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_focusNode.hasFocus) _commit();
  }

  void _commit() {
    final raw = _controller.text
        .trim()
        .replaceAll(',', '.')
        .replaceAll('+', '');
    final parsed = double.tryParse(raw);
    if (parsed == null || parsed.isNaN || parsed.isInfinite) {
      _controller.text = _format(widget.value);
      return;
    }
    final clamped = parsed.clamp(kMinAudioGainDb, kMaxAudioGainDb).toDouble();
    _controller.text = _format(clamped);
    if ((clamped - widget.value).abs() >= 0.05) {
      widget.onChanged(clamped);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: S.editAudioGain,
      waitDuration: const Duration(milliseconds: 400),
      child: SizedBox(
        width: 64,
        height: 28,
        child: TextField(
          controller: _controller,
          focusNode: _focusNode,
          textAlign: TextAlign.right,
          keyboardType: const TextInputType.numberWithOptions(
            signed: true,
            decimal: true,
          ),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9+\-.,]')),
          ],
          style: const TextStyle(
            fontSize: 11.0,
            fontWeight: FontWeight.w700,
            color: ClipColors.text,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
            suffixText: 'dB',
            suffixStyle: const TextStyle(
              fontSize: 9.4,
              fontWeight: FontWeight.w600,
              color: ClipColors.muted,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(3),
              borderSide: const BorderSide(color: ClipColors.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(3),
              borderSide: const BorderSide(color: ClipColors.accent),
            ),
          ),
          onSubmitted: (_) {
            _commit();
            _focusNode.unfocus();
          },
        ),
      ),
    );
  }
}

class _AudioPeakMeter extends StatelessWidget {
  const _AudioPeakMeter({
    required this.loading,
    required this.sourcePeakDb,
    required this.gainDb,
  });

  final bool loading;
  final double? sourcePeakDb;
  final double gainDb;

  static String _dbText(double db, {bool forceSign = false}) {
    final sign = forceSign && db > 0.05 ? '+' : '';
    final abs = db.abs();
    final text = abs >= 100 ? db.toStringAsFixed(0) : db.toStringAsFixed(1);
    return '$sign$text dB';
  }

  @override
  Widget build(BuildContext context) {
    final source = sourcePeakDb;
    final output = source == null ? null : source + gainDb;
    final clipping = output != null && output > 0.0;
    final norm = output == null
        ? 0.0
        : ((output + 60.0) / 66.0).clamp(0.0, 1.0).toDouble();
    final String valueText;
    if (loading) {
      valueText = S.editAudioPeakAnalyzing;
    } else if (output == null) {
      valueText = '—';
    } else {
      valueText =
          '${_dbText(output)}${clipping ? ' · ${S.editAudioPeakClipping}' : ''}';
    }
    final tooltip = source == null || output == null
        ? S.editAudioPeak
        : S.editAudioPeakTooltip(
            _dbText(source),
            _dbText(gainDb, forceSign: true),
            _dbText(output),
          );
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 450),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                S.editAudioPeak,
                style: const TextStyle(
                  fontSize: 9.4,
                  fontWeight: FontWeight.w700,
                  color: ClipColors.muted,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  valueText,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9.4,
                    fontWeight: FontWeight.w700,
                    color: clipping
                        ? const Color(0xFFB42318)
                        : ClipColors.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Container(
            height: 10,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: ClipColors.divider),
            ),
            clipBehavior: Clip.antiAlias,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                return Stack(
                  children: [
                    Positioned.fill(
                      child: Opacity(
                        opacity: output == null ? 0.3 : 1.0,
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Color(0xFF2FB170),
                                Color(0xFFF0B429),
                                Color(0xFFE5484D),
                              ],
                              stops: [0.0, 0.72, 0.9],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (output != null && norm < 1.0)
                      Positioned(
                        left: w * norm,
                        right: 0,
                        top: 0,
                        bottom: 0,
                        child: const ColoredBox(color: Color(0xE8F7F9FC)),
                      ),
                    if (output != null)
                      Positioned(
                        left: (w * norm - 1).clamp(0.0, math.max(0.0, w - 2)),
                        top: 0,
                        bottom: 0,
                        width: 2,
                        child: const ColoredBox(color: Color(0xFF1C2430)),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _AspectChip extends StatelessWidget {
  const _AspectChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? ClipColors.accentSoft : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(3),
        side: BorderSide(color: selected ? ClipColors.accentBorder : ClipColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: selected ? ClipColors.accentSoft : const Color(0xFFF3F5F8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.0,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? ClipColors.accentDark : ClipColors.textSecondary,
              height: 1.1,
            ),
          ),
        ),
      ),
    );
  }
}

class _CanvasAnchorButton extends StatelessWidget {
  const _CanvasAnchorButton({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Material(
        color: selected ? ClipColors.accent : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(3),
          side: BorderSide(color: selected ? ClipColors.accent : ClipColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 27,
            height: 24,
            child: Icon(
              icon,
              size: 14,
              color: selected ? Colors.white : ClipColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _ParamSlider extends StatelessWidget {
  const _ParamSlider({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 10.2,
                    fontWeight: FontWeight.w600,
                    color: ClipColors.textSecondary,
                  ),
                ),
              ),
              Text(
                valueText,
                style: const TextStyle(
                  fontSize: 10.2,
                  fontWeight: FontWeight.w700,
                  color: ClipColors.text,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          SizedBox(
            height: 26,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.5,
                activeTrackColor: ClipColors.accent,
                inactiveTrackColor: ClipColors.border,
                thumbColor: ClipColors.accent,
                overlayColor: ClipColors.accent.withValues(alpha: 0.12),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 9),
                trackShape: const RectangularSliderTrackShape(),
              ),
              child: Slider(
                value: value.clamp(min, max).toDouble(),
                min: min,
                max: max,
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FillColorPicker extends StatefulWidget {
  const _FillColorPicker({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<_FillColorPicker> createState() => _FillColorPickerState();
}

class _FillColorPickerState extends State<_FillColorPicker> {
  static const List<int> _palette = [
    0xFF12151D,
    0xFF000000,
    0xFFFFFFFF,
    0xFF334155,
    0xFF1D4ED8,
    0xFF0F766E,
    0xFF7C3AED,
    0xFFB91C1C,
  ];

  late final TextEditingController _hexController;

  @override
  void initState() {
    super.initState();
    _hexController = TextEditingController(text: _toHex(widget.value));
  }

  @override
  void didUpdateWidget(covariant _FillColorPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && _parseHex(_hexController.text) != widget.value) {
      _hexController.text = _toHex(widget.value);
    }
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  static String _toHex(int argb) =>
      '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  static int? _parseHex(String text) {
    var s = text.trim();
    if (s.startsWith('#')) s = s.substring(1);
    if (s.length == 3) {
      s = s.split('').map((c) => '$c$c').join();
    }
    if (s.length != 6) return null;
    final value = int.tryParse(s, radix: 16);
    if (value == null) return null;
    return 0xFF000000 | value;
  }

  @override
  Widget build(BuildContext context) {
    final selectedRgb = widget.value & 0xFFFFFF;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final color in _palette)
              Tooltip(
                message: _toHex(color),
                waitDuration: const Duration(milliseconds: 400),
                child: Material(
                  color: Color(color),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(3),
                    side: BorderSide(
                      color: (color & 0xFFFFFF) == selectedRgb
                          ? ClipColors.accent
                          : ClipColors.border,
                      width: (color & 0xFFFFFF) == selectedRgb ? 2 : 1,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => widget.onChanged(color),
                    child: const SizedBox(width: 21, height: 21),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 5),
        Row(
          children: [
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: Color(widget.value),
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: ClipColors.border),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: SizedBox(
                height: 28,
                child: TextField(
                  controller: _hexController,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: ClipColors.text,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '#RRGGBB',
                    hintStyle: const TextStyle(fontSize: 10.5, color: ClipColors.muted),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(3),
                      borderSide: const BorderSide(color: ClipColors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(3),
                      borderSide: const BorderSide(color: ClipColors.accent, width: 1.4),
                    ),
                  ),
                  onChanged: (text) {
                    final parsed = _parseHex(text);
                    if (parsed != null) widget.onChanged(parsed);
                  },
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _CropOverlayPainter extends CustomPainter {
  const _CropOverlayPainter({
    required this.cropRect,
    this.guideX,
    this.guideY,
  });

  final Rect cropRect;
  final double? guideX;
  final double? guideY;

  @override
  void paint(Canvas canvas, Size size) {
    final viewport = Offset.zero & size;
    canvas.save();
    canvas.clipRect(viewport);
    final visibleCrop = cropRect.intersect(viewport);
    final outside = visibleCrop.width <= 0 || visibleCrop.height <= 0
        ? (Path()..addRect(viewport))
        : Path.combine(PathOperation.difference, Path()..addRect(viewport), Path()..addRect(visibleCrop));
    canvas.drawPath(outside, Paint()..color = const Color(0x99000000));
    final border = Paint()
      ..color = Colors.white.withValues(alpha: 0.92)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawRect(cropRect, border);
    final grid = Paint()
      ..color = Colors.white.withValues(alpha: 0.32)
      ..strokeWidth = 0.7;
    for (var i = 1; i <= 2; i++) {
      final x = cropRect.left + cropRect.width * i / 3;
      final y = cropRect.top + cropRect.height * i / 3;
      canvas.drawLine(Offset(x, cropRect.top), Offset(x, cropRect.bottom), grid);
      canvas.drawLine(Offset(cropRect.left, y), Offset(cropRect.right, y), grid);
    }
    final guide = Paint()
      ..color = const Color(0xFF39C5FF)
      ..strokeWidth = 1.2;
    if (guideX != null) {
      canvas.drawLine(Offset(guideX!, 0), Offset(guideX!, size.height), guide);
    }
    if (guideY != null) {
      canvas.drawLine(Offset(0, guideY!), Offset(size.width, guideY!), guide);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) =>
      oldDelegate.cropRect != cropRect ||
      oldDelegate.guideX != guideX ||
      oldDelegate.guideY != guideY;
}

/// Zoomable/pannable trim timeline with asynchronous thumbnails, selection
/// handles and an independent playhead (click/drag on the ruler).
class TimelineEditor extends StatefulWidget {
  const TimelineEditor({
    super.key,
    required this.controller,
    required this.path,
    required this.media,
    required this.playhead,
    required this.trimStart,
    required this.trimEnd,
    required this.playing,
    required this.volume,
    required this.onPlayhead,
    required this.onPlayheadStart,
    required this.onPlayheadEnd,
    required this.onTrimChanged,
    required this.onTogglePlay,
    required this.onSetStartHere,
    required this.onSetEndHere,
    required this.onStepBackward,
    required this.onStepForward,
    required this.onGoSegmentStart,
    required this.onGoSegmentEnd,
    this.abMode = false,
    this.onToggleAbMode,
    required this.onVolumeChanged,
    required this.onVolumeChangeEnd,
  });

  final AppController controller;
  final String path;
  final MediaInfo media;
  final double playhead;
  final double trimStart;
  final double trimEnd;
  final bool playing;
  final double volume;
  final ValueChanged<double> onPlayhead;
  final VoidCallback onPlayheadStart;
  final VoidCallback onPlayheadEnd;
  final void Function(double start, double end) onTrimChanged;
  final VoidCallback onTogglePlay;
  final VoidCallback onSetStartHere;
  final VoidCallback onSetEndHere;
  final VoidCallback onStepBackward;
  final VoidCallback onStepForward;
  final VoidCallback onGoSegmentStart;
  final VoidCallback onGoSegmentEnd;
  final bool abMode;
  final VoidCallback? onToggleAbMode;
  final ValueChanged<double> onVolumeChanged;
  final ValueChanged<double> onVolumeChangeEnd;

  @override
  State<TimelineEditor> createState() => TimelineEditorState();
}

class TimelineEditorState extends State<TimelineEditor> {
  double _viewportWidth = 0;
  double _pps = 0;
  double _scrollOffset = 0;
  bool _fitMode = true;

  double _dragTrimStart = 0;
  double _dragTrimEnd = 0;
  double _dragValue = 0;
  bool _draggingStart = false;
  bool _draggingEnd = false;

  int? _scrollbarPointer;
  double _scrollbarLastX = 0;
  int? _rulerPointer;
  bool _panningTimeline = false;
  final Map<int, Offset> _timelinePointers = {};
  double _timelinePinchDistance = 0;
  Offset _timelinePinchMidpoint = Offset.zero;

  double get _duration => math.max(0.1, widget.media.durationSeconds);
  double get _minPps => _viewportWidth / _duration;
  double get _maxPps => math.max(_minPps, 1000.0);

  double _maxScrollFor(double pps, [double? viewport]) {
    final vw = viewport ?? _viewportWidth;
    if (vw <= 0) return 0;
    final content = math.max(vw, _duration * pps);
    return math.max(0.0, content - vw);
  }

  /// Current timeline scale (pixels per second); exposed for widget tests.
  double get debugPps => _pps;

  /// Current horizontal scroll offset; exposed for widget tests.
  double get debugScrollOffset => _scrollOffset;

  double get _maxScrollOffset => _maxScrollFor(_pps);

  double _playheadScreenX(double playhead) => playhead * _pps - _scrollOffset;

  void _applyZoom(double nextPps) {
    if (_viewportWidth <= 0 || _pps <= 0) return;
    final playX = _playheadScreenX(widget.playhead);
    final focalX = (playX >= 0 && playX <= _viewportWidth) ? playX : _viewportWidth / 2;
    _zoomAt(focalX, nextPps / _pps);
  }

  /// Zooms atomically: pps, scroll offset and every position derived from them
  /// are committed in one setState, so the ruler, thumbnails, playhead and
  /// trim boundaries never disagree for a frame. When the mouse is near the
  /// playhead, the playhead is the anchor (magnetic), which makes deep zooming
  /// around it predictable instead of magnifying a small cursor offset.
  void _zoomAt(double focalX, double factor, {bool magnet = true}) {
    if (_viewportWidth <= 0 || _pps <= 0 || !factor.isFinite || factor <= 0) return;
    final oldPps = _pps;
    final newPps = (oldPps * factor).clamp(_minPps, _maxPps).toDouble();
    if ((newPps - oldPps).abs() < 0.0001) return;
    final x = focalX.clamp(0.0, _viewportWidth).toDouble();
    final playhead = widget.playhead.clamp(0.0, _duration).toDouble();
    final playX = playhead * oldPps - _scrollOffset;
    double anchorX;
    double anchorTime;
    const playheadMagnetPx = 72.0;
    if (magnet && playX >= -1 && playX <= _viewportWidth + 1 && (x - playX).abs() <= playheadMagnetPx) {
      anchorX = playX.clamp(0.0, _viewportWidth).toDouble();
      anchorTime = playhead;
    } else {
      anchorX = x;
      anchorTime = ((_scrollOffset + x) / oldPps).clamp(0.0, _duration).toDouble();
    }
    final maxOffset = _maxScrollFor(newPps);
    final newOffset = (anchorTime * newPps - anchorX).clamp(0.0, maxOffset).toDouble();
    setState(() {
      _pps = newPps;
      _scrollOffset = newOffset;
      _fitMode = (newPps - _minPps).abs() < 0.01;
    });
  }

  void _panByPixels(double delta) {
    final max = _maxScrollOffset;
    if (max <= 0.5 || delta == 0) return;
    final next = (_scrollOffset + delta).clamp(0.0, max).toDouble();
    if ((next - _scrollOffset).abs() < 0.01) return;
    setState(() {
      _scrollOffset = next;
    });
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      final delta = event.scrollDelta;
      // Shift+wheel, horizontal wheel and trackpad horizontal scroll pan.
      if (HardwareKeyboard.instance.isShiftPressed || delta.dx.abs() > delta.dy.abs()) {
        if (delta.dx.abs() >= 0.01) {
          _panByPixels(delta.dx);
        } else if (delta.dy.abs() >= 0.01) {
          _panByPixels(delta.dy);
        }
        return;
      }
      if (delta.dy.abs() < 0.01) return;
      final factor = math.pow(1.0022, -delta.dy).clamp(0.5, 2.0).toDouble();
      _zoomAt(event.localPosition.dx, factor);
    } else if (event is PointerScaleEvent) {
      _zoomAt(event.localPosition.dx, event.scale.clamp(0.7, 1.4).toDouble());
    }
  }

  void _beginTimelinePinch() {
    if (_timelinePointers.length < 2) return;
    final points = _timelinePointers.values.take(2).toList();
    _timelinePinchDistance = (points[1] - points[0]).distance;
    _timelinePinchMidpoint = (points[0] + points[1]) / 2;
  }

  void _onTimelinePointerDown(PointerDownEvent event) {
    _registerTimelinePointerDown(event.pointer, event.localPosition);
  }

  void _registerTimelinePointerDown(int pointer, Offset localPosition) {
    _timelinePointers[pointer] = localPosition;
    if (_timelinePointers.length == 2) {
      // Two fingers: cancel any in-flight single-finger scrub/trim/scrollbar/
      // pan drag and switch to pinch zoom + horizontal pan.
      if (_rulerPointer != null) {
        _rulerPointer = null;
        widget.onPlayheadEnd();
      }
      _scrollbarPointer = null;
      _draggingStart = false;
      _draggingEnd = false;
      _panningTimeline = false;
      _beginTimelinePinch();
    }
  }

  void _onTimelinePointerMove(PointerMoveEvent event) {
    _registerTimelinePointerMove(event.pointer, event.localPosition);
  }

  void _registerTimelinePointerMove(int pointer, Offset localPosition) {
    if (_timelinePointers.containsKey(pointer)) {
      _timelinePointers[pointer] = localPosition;
    }
    if (_timelinePointers.length >= 2) {
      final points = _timelinePointers.values.take(2).toList();
      final distance = (points[1] - points[0]).distance;
      final midpoint = (points[0] + points[1]) / 2;
      if (_timelinePinchDistance > 1.0 && distance > 1.0) {
        final factor = (distance / _timelinePinchDistance).clamp(0.7, 1.4).toDouble();
        final panDx = midpoint.dx - _timelinePinchMidpoint.dx;
        if ((factor - 1.0).abs() > 0.001) {
          _zoomAt(midpoint.dx, factor, magnet: false);
        }
        if (panDx.abs() > 0.01) {
          _panByPixels(-panDx);
        }
      }
      _timelinePinchDistance = distance;
      _timelinePinchMidpoint = midpoint;
    }
  }

  void _onTimelinePointerEnd(PointerEvent event) {
    _registerTimelinePointerEnd(event.pointer);
  }

  void _registerTimelinePointerEnd(int pointer) {
    _timelinePointers.remove(pointer);
    if (_timelinePointers.length < 2) {
      _timelinePinchDistance = 0;
      _timelinePinchMidpoint = Offset.zero;
    }
  }

  void _fitToWidth() {
    if (_viewportWidth <= 0) return;
    setState(() {
      _pps = _minPps;
      _scrollOffset = 0;
      _fitMode = true;
    });
  }

  double _niceStep(double targetPx) {
    const steps = [0.05, 0.1, 0.2, 0.25, 0.5, 1.0, 2.0, 5.0, 10.0, 15.0, 30.0, 60.0, 120.0, 300.0, 600.0, 1200.0];
    for (final step in steps) {
      if (step * _pps >= targetPx) return step;
    }
    return steps.last;
  }

  /// Thumbnail grid is a nested power-of-two sequence anchored at 0 s.
  /// Coarser levels reuse every even tile of finer levels, and stable
  /// time-based keys keep the already-loaded thumbnails alive while zooming.
  double _thumbnailStep() {
    var step = 0.05;
    final limit = math.max(0.05, _duration);
    while (step * _pps < 70.0 && step * 2 <= limit * 1.001) {
      step *= 2;
    }
    return step;
  }

  double _roundTime(double value) => (value * 1000).round() / 1000.0;

  void _scrollbarJumpTo(double x) {
    final vw = _viewportWidth;
    final max = _maxScrollOffset;
    if (vw <= 0 || max <= 0.5) return;
    final contentWidth = math.max(vw, _duration * _pps);
    final thumb = _scrollbarThumbWidth(vw, contentWidth);
    final travel = math.max(1.0, vw - thumb);
    final fraction = ((x - thumb / 2) / travel).clamp(0.0, 1.0).toDouble();
    final next = fraction * max;
    if ((next - _scrollOffset).abs() < 0.01) return;
    setState(() {
      _scrollOffset = next;
    });
  }

  void _scrollbarDragBy(double dx) {
    final vw = _viewportWidth;
    final max = _maxScrollOffset;
    if (vw <= 0 || max <= 0.5 || dx == 0) return;
    final contentWidth = math.max(vw, _duration * _pps);
    final thumb = _scrollbarThumbWidth(vw, contentWidth);
    final travel = math.max(1.0, vw - thumb);
    final next = (_scrollOffset + dx * max / travel).clamp(0.0, max).toDouble();
    if ((next - _scrollOffset).abs() < 0.01) return;
    setState(() {
      _scrollOffset = next;
    });
  }

  void _onScrollbarPointerDown(PointerDownEvent event) {
    if (_timelinePointers.isNotEmpty) return;
    final vw = _viewportWidth;
    final max = _maxScrollOffset;
    if (vw <= 0 || max <= 0.5) return;
    final x = event.localPosition.dx;
    final contentWidth = math.max(vw, _duration * _pps);
    final thumb = _scrollbarThumbWidth(vw, contentWidth);
    final left = _scrollbarThumbLeft(vw, contentWidth, _scrollOffset);
    if (x < left || x > left + thumb) {
      _scrollbarJumpTo(x);
    }
    _scrollbarPointer = event.pointer;
    _scrollbarLastX = x;
  }

  void _onScrollbarPointerMove(PointerMoveEvent event) {
    if (_timelinePointers.length > 1) return;
    if (_scrollbarPointer != event.pointer) return;
    final dx = event.localPosition.dx - _scrollbarLastX;
    _scrollbarLastX = event.localPosition.dx;
    _scrollbarDragBy(dx);
  }

  void _onScrollbarPointerEnd(PointerEvent event) {
    if (_scrollbarPointer == event.pointer) _scrollbarPointer = null;
  }

  Widget _buildMobileTimelineControls(BuildContext context, double playhead) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            _RoundIconButton(
              icon: widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              tooltip: widget.playing ? S.editPause : S.editPlay,
              onTap: widget.onTogglePlay,
            ),
            const SizedBox(width: 4),
            IconAction(
              icon: Icons.chevron_left_rounded,
              tooltip: S.editPrevFrame,
              size: 30,
              iconSize: 22,
              onPressed: widget.onStepBackward,
            ),
            IconAction(
              icon: Icons.chevron_right_rounded,
              tooltip: S.editNextFrame,
              size: 30,
              iconSize: 22,
              onPressed: widget.onStepForward,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                '${formatEditTime(playhead)} / ${formatEditTime(_duration)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.4,
                  fontWeight: FontWeight.w700,
                  color: ClipColors.text,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            IconAction(
              icon: Icons.skip_previous_rounded,
              tooltip: S.editGoSegmentStart,
              size: 30,
              iconSize: 18,
              onPressed: widget.onGoSegmentStart,
            ),
            IconAction(
              icon: Icons.skip_next_rounded,
              tooltip: S.editGoSegmentEnd,
              size: 30,
              iconSize: 18,
              onPressed: widget.onGoSegmentEnd,
            ),
            IconAction(
              icon: Icons.zoom_out_rounded,
              tooltip: S.editZoomOut,
              size: 30,
              iconSize: 18,
              onPressed: () => _applyZoom(_pps / 1.5),
            ),
            IconAction(
              icon: Icons.zoom_in_rounded,
              tooltip: S.editZoomIn,
              size: 30,
              iconSize: 18,
              onPressed: () => _applyZoom(_pps * 1.5),
            ),
            IconAction(
              icon: Icons.fit_screen_rounded,
              tooltip: S.editZoomFit,
              size: 30,
              iconSize: 18,
              onPressed: _fitToWidth,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: SecondaryButton(
                label: S.editSegmentStart,
                icon: Icons.first_page_rounded,
                height: 32,
                fontSize: 11.4,
                iconSize: 14,
                horizontalPadding: 6,
                onPressed: widget.onSetStartHere,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: SecondaryButton(
                label: S.editSegmentEnd,
                icon: Icons.last_page_rounded,
                height: 32,
                fontSize: 11.4,
                iconSize: 14,
                horizontalPadding: 6,
                onPressed: widget.onSetEndHere,
              ),
            ),
            const SizedBox(width: 6),
            SecondaryButton(
              label: S.editAbMode,
              icon: Icons.repeat_rounded,
              height: 32,
              fontSize: 11.4,
              iconSize: 14,
              horizontalPadding: 8,
              tooltip: S.editAbModeTooltip,
              background: widget.abMode ? ClipColors.accentSoft : null,
              foreground: widget.abMode ? ClipColors.accentDark : null,
              borderColor: widget.abMode ? ClipColors.accentBorder : null,
              onPressed: widget.onToggleAbMode,
            ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 24,
          child: Row(
            children: [
              Icon(
                widget.volume <= 0.0001
                    ? Icons.volume_off_rounded
                    : (widget.volume < 0.5 ? Icons.volume_down_rounded : Icons.volume_up_rounded),
                size: 17,
                color: ClipColors.muted,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: ExcludeFocus(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      activeTrackColor: ClipColors.accent,
                      inactiveTrackColor: ClipColors.border,
                      thumbColor: ClipColors.accent,
                      overlayColor: ClipColors.accent.withValues(alpha: 0.14),
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                      trackShape: const RectangularSliderTrackShape(),
                    ),
                    child: Slider(
                      value: widget.volume.clamp(0.0, 1.0).toDouble(),
                      min: 0,
                      max: 1,
                      divisions: 100,
                      onChanged: widget.onVolumeChanged,
                      onChangeEnd: widget.onVolumeChangeEnd,
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 36,
                child: Text(
                  '${(widget.volume.clamp(0.0, 1.0) * 100).round()}%',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 11.0,
                    fontWeight: FontWeight.w700,
                    color: ClipColors.textSecondary,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final trimStart = widget.trimStart.clamp(0.0, _duration).toDouble();
    final trimEnd = widget.trimEnd.clamp(trimStart, _duration).toDouble();
    final playhead = widget.playhead.clamp(0.0, _duration).toDouble();
    // Track pointers over the whole card, not just the thin thumbnail strip:
    // two-finger pinch gestures usually spread beyond the track itself.
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _onTimelinePointerDown,
      onPointerMove: _onTimelinePointerMove,
      onPointerUp: _onTimelinePointerEnd,
      onPointerCancel: _onTimelinePointerEnd,
      child: Container(
        decoration: cardDecoration(radius: 4, elevated: true),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        child: Column(
          children: [
            if (Platform.isAndroid)
              _buildMobileTimelineControls(context, playhead)
            else
              Row(
              children: [
                _RoundIconButton(
                  icon: widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  tooltip: widget.playing ? S.editPause : S.editPlay,
                  onTap: widget.onTogglePlay,
                ),
                const SizedBox(width: 8),
                Text(
                  '${formatEditTime(playhead)} / ${formatEditTime(_duration)}',
                  style: const TextStyle(
                    fontSize: 11.8,
                    fontWeight: FontWeight.w700,
                    color: ClipColors.text,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 6),
                IconAction(
                  icon: Icons.skip_previous_rounded,
                  tooltip: S.editGoSegmentStart,
                  size: 28,
                  iconSize: 17,
                  onPressed: widget.onGoSegmentStart,
                ),
                IconAction(
                  icon: Icons.skip_next_rounded,
                  tooltip: S.editGoSegmentEnd,
                  size: 28,
                  iconSize: 17,
                  onPressed: widget.onGoSegmentEnd,
                ),
                const SizedBox(width: 8),
                SecondaryButton(
                  label: S.editSegmentStart,
                  icon: Icons.first_page_rounded,
                  height: 28,
                  fontSize: 11.2,
                  iconSize: 14,
                  horizontalPadding: 8,
                  onPressed: widget.onSetStartHere,
                ),
                const SizedBox(width: 5),
                SecondaryButton(
                  label: S.editSegmentEnd,
                  icon: Icons.last_page_rounded,
                  height: 28,
                  fontSize: 11.2,
                  iconSize: 14,
                  horizontalPadding: 8,
                  onPressed: widget.onSetEndHere,
                ),
                const SizedBox(width: 5),
                SecondaryButton(
                  label: S.editAbMode,
                  icon: Icons.repeat_rounded,
                  height: 28,
                  fontSize: 11.2,
                  iconSize: 14,
                  horizontalPadding: 8,
                  tooltip: S.editAbModeTooltip,
                  background: widget.abMode ? ClipColors.accentSoft : null,
                  foreground: widget.abMode ? ClipColors.accentDark : null,
                  borderColor: widget.abMode ? ClipColors.accentBorder : null,
                  onPressed: widget.onToggleAbMode,
                ),
                const Spacer(),
                Tooltip(
                  message: S.editVolumeTooltip,
                  waitDuration: const Duration(milliseconds: 400),
                  child: Icon(
                    widget.volume <= 0.0001
                        ? Icons.volume_off_rounded
                        : (widget.volume < 0.5 ? Icons.volume_down_rounded : Icons.volume_up_rounded),
                    size: 17,
                    color: ClipColors.muted,
                  ),
                ),
                const SizedBox(width: 2),
                ExcludeFocus(
                  child: SizedBox(
                    width: 92,
                    height: 28,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        activeTrackColor: ClipColors.accent,
                        inactiveTrackColor: ClipColors.border,
                        thumbColor: ClipColors.accent,
                        overlayColor: ClipColors.accent.withValues(alpha: 0.14),
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                        overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                        trackShape: const RectangularSliderTrackShape(),
                      ),
                      child: Slider(
                        value: widget.volume.clamp(0.0, 1.0).toDouble(),
                        min: 0,
                        max: 1,
                        divisions: 100,
                        onChanged: widget.onVolumeChanged,
                        onChangeEnd: widget.onVolumeChangeEnd,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                SizedBox(
                  width: 36,
                  child: Text(
                    '${(widget.volume.clamp(0.0, 1.0) * 100).round()}%',
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 11.0,
                      fontWeight: FontWeight.w700,
                      color: ClipColors.textSecondary,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                IconAction(
                  icon: Icons.zoom_out_rounded,
                  tooltip: S.editZoomOut,
                  size: 28,
                  iconSize: 17,
                  onPressed: () => _applyZoom(_pps / 1.5),
                ),
                IconAction(
                  icon: Icons.zoom_in_rounded,
                  tooltip: S.editZoomIn,
                  size: 28,
                  iconSize: 17,
                  onPressed: () => _applyZoom(_pps * 1.5),
                ),
                const SizedBox(width: 4),
                SecondaryButton(
                  label: S.editZoomFit,
                  icon: Icons.fit_screen_rounded,
                  height: 28,
                  fontSize: 11.0,
                  iconSize: 14,
                  horizontalPadding: 8,
                  onPressed: _fitToWidth,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final vw = math.max(80.0, constraints.maxWidth);
                  if (_viewportWidth != vw) {
                    final refit = _fitMode || _viewportWidth <= 0;
                    _viewportWidth = vw;
                    if (refit) {
                      _pps = _minPps;
                    } else {
                      _pps = _pps.clamp(_minPps, _maxPps).toDouble();
                    }
                    if (_pps <= 0) _pps = _minPps;
                  }
                  final height = math.max(60.0, constraints.maxHeight);
                  final contentWidth = math.max(vw, _duration * _pps);
                  final contentHeight = height;
                  final maxScroll = math.max(0.0, contentWidth - vw);
                  const rulerHeight = 26.0;
                  const thumbTop = 34.0;
                  final thumbHeight = math.max(36.0, contentHeight - thumbTop - 10);
                  final startX = trimStart * _pps;
                  final endX = trimEnd * _pps;
                  final playX = playhead * _pps;
                  // While playing a zoomed-in timeline, keep the playhead
                  // around 28% from the left directly in this build so it
                  // moves with the same frame as the ruler and thumbnails.
                  if (widget.playing && !_draggingStart && !_draggingEnd && !_fitMode && maxScroll > 0.5) {
                    _scrollOffset = (playX - vw * 0.28).clamp(0.0, maxScroll).toDouble();
                  }
                  _scrollOffset = _scrollOffset.clamp(0.0, maxScroll).toDouble();
                  final rulerStep = _niceStep(70.0);
                  final rulerStart = math.max(0.0, _scrollOffset / _pps - rulerStep);
                  final rulerEnd = math.min(_duration, (_scrollOffset + vw) / _pps + rulerStep);
                  const handleWidth = 10.0;
                  // Touch phones need a wider invisible hit strip around each
                  // trim handle; the visible bar stays compact.
                  final touch = Platform.isAndroid;
                  final visualWidth = touch ? 14.0 : handleWidth;
                  final hitPadding = touch ? 16.0 : 5.0;
                  final startVisualLeft = (startX - visualWidth / 2)
                      .clamp(0.0, math.max(0.0, contentWidth - visualWidth))
                      .toDouble();
                  final endVisualLeft = (endX - visualWidth / 2)
                      .clamp(0.0, math.max(0.0, contentWidth - visualWidth))
                      .toDouble();
                  final tileStep = _thumbnailStep();
                  final tileWidth = math.max(4.0, tileStep * _pps);
                  final tileCount = math.max(1, (_duration / tileStep).ceil());
                  final visibleStart = math.max(0, (_scrollOffset / tileWidth).floor() - 1);
                  final visibleEnd =
                      math.min(tileCount, ((_scrollOffset + vw) / tileWidth).ceil() + 1);
                  final thumbnails = <Widget>[];
                  for (var i = visibleStart; i < visibleEnd; i++) {
                    final rawTime = i * tileStep;
                    if (rawTime > _duration + 0.0005) break;
                    final time = _roundTime(math.min(rawTime, _duration));
                    thumbnails.add(Positioned(
                      left: i * tileWidth,
                      top: thumbTop,
                      width: tileWidth,
                      height: thumbHeight,
                      child: _TimelineThumb(
                        key: ValueKey('${widget.path}|${time.toStringAsFixed(3)}'),
                        controller: widget.controller,
                        path: widget.path,
                        time: time,
                        width: tileWidth,
                        height: thumbHeight,
                      ),
                    ));
                  }
                  return Listener(
                    key: const ValueKey('timeline-track'),
                    behavior: HitTestBehavior.opaque,
                    onPointerSignal: _onPointerSignal,
                    child: ClipRect(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Positioned(
                            left: -_scrollOffset,
                            top: 0,
                            width: contentWidth,
                            height: contentHeight,
                            child: Stack(
                              clipBehavior: Clip.hardEdge,
                              children: [
                            const Positioned.fill(child: ColoredBox(color: Color(0xFFF3F5F8))),
                            Positioned(
                              left: 0,
                              top: 0,
                              width: contentWidth,
                              height: rulerHeight,
                              child: CustomPaint(
                                painter: _RulerPainter(
                                  duration: _duration,
                                  pps: _pps,
                                  step: rulerStep,
                                  startTime: rulerStart,
                                  endTime: rulerEnd,
                                ),
                              ),
                            ),
                            Positioned(
                              left: 0,
                              top: 0,
                              width: contentWidth,
                              height: rulerHeight,
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: Listener(
                                  behavior: HitTestBehavior.opaque,
                                  onPointerDown: (event) {
                                    if ((event.buttons & kPrimaryButton) == 0) return;
                                    if (_timelinePointers.isNotEmpty) return;
                                    if (_rulerPointer != null) return;
                                    _rulerPointer = event.pointer;
                                    widget.onPlayheadStart();
                                    widget.onPlayhead(
                                      (event.localPosition.dx / _pps).clamp(0.0, _duration).toDouble(),
                                    );
                                  },
                                  onPointerMove: (event) {
                                    if (_timelinePointers.length > 1) return;
                                    if (_rulerPointer != event.pointer) return;
                                    widget.onPlayhead(
                                      (event.localPosition.dx / _pps).clamp(0.0, _duration).toDouble(),
                                    );
                                  },
                                  onPointerUp: (event) {
                                    if (_rulerPointer != event.pointer) return;
                                    _rulerPointer = null;
                                    widget.onPlayheadEnd();
                                  },
                                  onPointerCancel: (event) {
                                    if (_rulerPointer != event.pointer) return;
                                    _rulerPointer = null;
                                    widget.onPlayheadEnd();
                                  },
                                  child: const SizedBox.expand(),
                                ),
                              ),
                            ),
                            ...thumbnails,
                            // One-finger horizontal drag on the track body pans
                            // a zoomed timeline. It sits below the trim handles
                            // and the ruler in hit-test order, so grabbing a
                            // boundary or the ruler keeps its existing gesture.
                            Positioned(
                              key: const ValueKey('timeline-pan-layer'),
                              left: 0,
                              top: rulerHeight,
                              width: contentWidth,
                              height: math.max(0.0, contentHeight - rulerHeight),
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onHorizontalDragStart: (_) {
                                  if (_timelinePointers.length > 1) return;
                                  _panningTimeline = _maxScrollOffset > 0.5;
                                },
                                onHorizontalDragUpdate: (details) {
                                  if (_timelinePointers.length > 1) {
                                    _panningTimeline = false;
                                    return;
                                  }
                                  if (!_panningTimeline) return;
                                  _panByPixels(-details.delta.dx);
                                },
                                onHorizontalDragEnd: (_) => _panningTimeline = false,
                                onHorizontalDragCancel: () => _panningTimeline = false,
                                child: const SizedBox.expand(),
                              ),
                            ),
                            // Dim parts outside the export segment. Always keep
                            // these children in the tree (width 0 when inactive)
                            // so the handles below keep their element identity
                            // while a drag changes startX/endX.
                            Positioned(
                              key: const ValueKey('timeline-dim-start'),
                              left: 0,
                              top: thumbTop,
                              width: math.max(0.0, startX),
                              height: thumbHeight,
                              child: const IgnorePointer(child: ColoredBox(color: Color(0x8C0F1420))),
                            ),
                            Positioned(
                              key: const ValueKey('timeline-dim-end'),
                              left: endX,
                              top: thumbTop,
                              width: math.max(0.0, contentWidth - endX),
                              height: thumbHeight,
                              child: const IgnorePointer(child: ColoredBox(color: Color(0x8C0F1420))),
                            ),
                            // Selection frame.
                            Positioned(
                              key: const ValueKey('timeline-selection'),
                              left: startX,
                              top: thumbTop - 2,
                              width: math.max(1.0, endX - startX),
                              height: thumbHeight + 4,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    border: Border.all(color: ClipColors.accent, width: 1.6),
                                    color: ClipColors.accent.withValues(alpha: 0.06),
                                  ),
                                ),
                              ),
                            ),
                            // Selection handles.
                            _buildTrimHandle(
                              handleKey: const ValueKey('timeline-trim-start'),
                              left: startVisualLeft,
                              top: thumbTop - 3,
                              height: thumbHeight + 6,
                              width: visualWidth,
                              contentWidth: contentWidth,
                              hitPadding: hitPadding,
                              onStart: () {
                                if (_timelinePointers.length > 1) return;
                                _draggingStart = true;
                                _draggingEnd = false;
                                _dragTrimStart = trimStart;
                                _dragTrimEnd = trimEnd;
                                _dragValue = trimStart;
                              },
                              onUpdate: (delta) {
                                if (_timelinePointers.length > 1) return;
                                if (!_draggingStart) return;
                                _dragValue = (_dragValue + delta / _pps).clamp(0.0, math.max(0.0, _dragTrimEnd - 0.05)).toDouble();
                                widget.onTrimChanged(_dragValue, _dragTrimEnd);
                              },
                              onEnd: () {
                                _draggingStart = false;
                              },
                            ),
                            _buildTrimHandle(
                              handleKey: const ValueKey('timeline-trim-end'),
                              left: endVisualLeft,
                              top: thumbTop - 3,
                              height: thumbHeight + 6,
                              width: visualWidth,
                              contentWidth: contentWidth,
                              hitPadding: hitPadding,
                              onStart: () {
                                if (_timelinePointers.length > 1) return;
                                _draggingEnd = true;
                                _draggingStart = false;
                                _dragTrimStart = trimStart;
                                _dragTrimEnd = trimEnd;
                                _dragValue = trimEnd;
                              },
                              onUpdate: (delta) {
                                if (_timelinePointers.length > 1) return;
                                if (!_draggingEnd) return;
                                _dragValue = (_dragValue + delta / _pps).clamp(math.min(_duration, _dragTrimStart + 0.05), _duration).toDouble();
                                widget.onTrimChanged(_dragTrimStart, _dragValue);
                              },
                              onEnd: () {
                                _draggingEnd = false;
                              },
                            ),
                            // Playhead line + knob.
                            Positioned(
                              key: const ValueKey('timeline-playhead-line'),
                              left: playX - 1,
                              top: 0,
                              width: 2,
                              height: contentHeight,
                              child: const IgnorePointer(child: ColoredBox(color: Color(0xFFE5484D))),
                            ),
                            Positioned(
                              key: const ValueKey('timeline-playhead-knob'),
                              left: (playX - 8).clamp(0.0, math.max(0.0, contentWidth - 16)).toDouble(),
                              top: 0,
                              child: const IgnorePointer(
                                child: Icon(Icons.arrow_drop_down_rounded, size: 16, color: Color(0xFFE5484D)),
                              ),
                            ),
                              ],
                            ),
                          ),
                          if (maxScroll > 0.5)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height: 10,
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: Listener(
                                  behavior: HitTestBehavior.opaque,
                                  onPointerDown: _onScrollbarPointerDown,
                                  onPointerMove: _onScrollbarPointerMove,
                                  onPointerUp: _onScrollbarPointerEnd,
                                  onPointerCancel: _onScrollbarPointerEnd,
                                  child: CustomPaint(
                                    painter: _TimelineScrollbarPainter(
                                      viewportWidth: vw,
                                      contentWidth: contentWidth,
                                      scrollOffset: _scrollOffset,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTrimHandle({
    required Key handleKey,
    required double left,
    required double top,
    required double height,
    required double width,
    required double contentWidth,
    required double hitPadding,
    required VoidCallback onStart,
    required ValueChanged<double> onUpdate,
    required VoidCallback onEnd,
  }) {
    final hitWidth = width + hitPadding * 2;
    final hitLeft = (left - hitPadding)
        .clamp(0.0, math.max(0.0, contentWidth - hitWidth))
        .toDouble();
    final visualLeft = left - hitLeft;
    return Positioned(
      key: handleKey,
      left: hitLeft,
      top: top,
      width: hitWidth,
      height: height,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeLeftRight,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: (_) => onStart(),
          onHorizontalDragUpdate: (details) => onUpdate(details.delta.dx),
          onHorizontalDragEnd: (_) => onEnd(),
          onHorizontalDragCancel: onEnd,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: visualLeft,
                top: 0,
                bottom: 0,
                width: width,
                child: Container(
                  decoration: BoxDecoration(
                    color: ClipColors.accent,
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.75), width: 1),
                  ),
                  alignment: Alignment.center,
                  child: Container(
                    width: 2,
                    height: math.min(26.0, height * 0.45),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(1),
                    ),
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

class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 450),
      child: Material(
        color: ClipColors.accent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: Colors.white.withValues(alpha: 0.12),
          child: SizedBox(
            width: 30,
            height: 28,
            child: Icon(icon, size: 19, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

double _scrollbarThumbWidth(double viewportWidth, double contentWidth) {
  if (contentWidth <= viewportWidth + 0.5) return viewportWidth;
  final raw = viewportWidth * viewportWidth / contentWidth;
  return raw.clamp(28.0, viewportWidth).toDouble();
}

double _scrollbarThumbLeft(double viewportWidth, double contentWidth, double scrollOffset) {
  final max = math.max(0.0, contentWidth - viewportWidth);
  if (max <= 0.5) return 0;
  final thumb = _scrollbarThumbWidth(viewportWidth, contentWidth);
  final travel = math.max(1.0, viewportWidth - thumb);
  return (scrollOffset / max).clamp(0.0, 1.0).toDouble() * travel;
}

class _TimelineScrollbarPainter extends CustomPainter {
  const _TimelineScrollbarPainter({
    required this.viewportWidth,
    required this.contentWidth,
    required this.scrollOffset,
  });

  final double viewportWidth;
  final double contentWidth;
  final double scrollOffset;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final thumbWidth = _scrollbarThumbWidth(w, contentWidth);
    final left = _scrollbarThumbLeft(w, contentWidth, scrollOffset);
    final trackRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, size.height - 5, w, 4),
      const Radius.circular(2),
    );
    canvas.drawRRect(trackRect, Paint()..color = const Color(0x1F0F1420));
    final thumbRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, size.height - 6, thumbWidth, 5),
      const Radius.circular(2.5),
    );
    canvas.drawRRect(thumbRect, Paint()..color = const Color(0xFF9AA7B8));
  }

  @override
  bool shouldRepaint(covariant _TimelineScrollbarPainter oldDelegate) =>
      oldDelegate.viewportWidth != viewportWidth ||
      oldDelegate.contentWidth != contentWidth ||
      oldDelegate.scrollOffset != scrollOffset;
}

class _RulerPainter extends CustomPainter {
  const _RulerPainter({
    required this.duration,
    required this.pps,
    required this.step,
    required this.startTime,
    required this.endTime,
  });

  final double duration;
  final double pps;
  final double step;
  final double startTime;
  final double endTime;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFAFBFC));
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      Paint()
        ..color = ClipColors.border
        ..strokeWidth = 1,
    );
    final tickPaint = Paint()
      ..color = const Color(0xFF9AA4B5)
      ..strokeWidth = 1;
    final labelStyle = const TextStyle(fontSize: 9.2, color: ClipColors.muted, fontWeight: FontWeight.w600);
    final first = (startTime / step).floor();
    final last = (endTime / step).ceil();
    final guard = math.min(last, first + 2000);
    for (var i = first; i <= guard; i++) {
      final t = i * step;
      if (t < -0.0001 || t > duration + 0.0001) continue;
      final x = t * pps;
      canvas.drawLine(Offset(x, size.height - 8), Offset(x, size.height), tickPaint);
      final label = step < 1.0 ? formatEditTime(t) : formatEditClock(t);
      final tp = TextPainter(
        text: TextSpan(text: label, style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + 3, 5));
    }
  }

  @override
  bool shouldRepaint(covariant _RulerPainter oldDelegate) =>
      oldDelegate.duration != duration ||
      oldDelegate.pps != pps ||
      oldDelegate.step != step ||
      oldDelegate.startTime != startTime ||
      oldDelegate.endTime != endTime;
}

class _TimelineThumb extends StatefulWidget {
  const _TimelineThumb({
    super.key,
    required this.controller,
    required this.path,
    required this.time,
    required this.width,
    required this.height,
  });

  final AppController controller;
  final String path;
  final double time;
  final double width;
  final double height;

  @override
  State<_TimelineThumb> createState() => _TimelineThumbState();
}

class _TimelineThumbState extends State<_TimelineThumb> {
  Uint8List? _bytes;
  Uint8List? _fallback;
  Timer? _loadTimer;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _bytes = widget.controller.peekFrame(widget.path, widget.time, maxWidth: 192);
    if (_bytes == null) {
      _fallback = widget.controller.peekNearestFrame(widget.path, widget.time, maxWidth: 192);
    }
    _scheduleLoad();
  }

  @override
  void didUpdateWidget(covariant _TimelineThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path || (oldWidget.time - widget.time).abs() > 0.0005) {
      _bytes = widget.controller.peekFrame(widget.path, widget.time, maxWidth: 192);
      _fallback = _bytes == null
          ? widget.controller.peekNearestFrame(widget.path, widget.time, maxWidth: 192)
          : null;
      _scheduleLoad();
    }
  }

  void _scheduleLoad() {
    _loadTimer?.cancel();
    _requestId++;
    if (_bytes != null) return;
    final requestId = _requestId;
    // Debounce so a rapid wheel-zoom or pan does not queue FFmpeg work for
    // tile times that are only on screen for a frame; tiles that already have
    // a cached frame (the coarser grid subset) stay visible immediately.
    _loadTimer = Timer(const Duration(milliseconds: 80), () {
      _loadTimer = null;
      if (!mounted || requestId != _requestId) return;
      unawaited(_load(requestId));
    });
  }

  Future<void> _load(int requestId) async {
    final bytes = await widget.controller.frameAt(
      widget.path,
      widget.time,
      maxWidth: 192,
      priority: false,
    );
    if (!mounted || requestId != _requestId) return;
    if (bytes != null) {
      setState(() {
        _bytes = bytes;
      });
    }
  }

  @override
  void dispose() {
    _loadTimer?.cancel();
    _requestId++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes ?? _fallback;
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Color(0xFF1B2230),
        border: Border(right: BorderSide(color: Color(0x33000000))),
      ),
      child: bytes != null
          ? Image.memory(
              bytes,
              width: widget.width,
              height: widget.height,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
            )
          : const Center(
              child: Icon(Icons.movie_outlined, size: 16, color: Color(0xFF3C485C)),
            ),
    );
  }
}
