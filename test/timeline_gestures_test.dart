import 'dart:io';

import 'package:clip8/app_controller.dart';
import 'package:clip8/config_store.dart';
import 'package:clip8/logger.dart';
import 'package:clip8/models.dart';
import 'package:clip8/ui/video_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  testWidgets('timeline supports two-finger pinch zoom and touch trim handles', (tester) async {
    final temp = Directory.systemTemp.createTempSync('vc_timeline_gesture_');
    final paths = AppPaths.inDir(Directory(p.join(temp.path, 'cfg'))..createSync(recursive: true));
    final controller = AppController(
      paths: paths,
      log: Clip8Log(File(p.join(temp.path, 'log.txt'))),
    );
    controller.config = AppConfig(
      outputFolder: temp.path,
      ffmpegPath: 'missing-ffmpeg',
      ffprobePath: 'missing-ffprobe',
    );
    const media = MediaInfo(
      path: 'clip.mp4',
      fileSizeBytes: 2000000,
      durationSeconds: 6,
      width: 1280,
      height: 720,
      fps: 30,
      videoCodec: 'h264',
      hasAudio: true,
      audioChannels: 2,
      audioSampleRate: 48000,
    );
    var trimStart = 0.0;
    var trimEnd = 6.0;
    final playhead = 0.0;

    final view = tester.view;
    view.physicalSize = const Size(1400, 700);
    view.devicePixelRatio = 1;
    addTearDown(() {
      view.resetPhysicalSize();
      view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setHarnessState) {
                return SizedBox(
                  width: 1400,
                  height: 196,
                  child: TimelineEditor(
                    controller: controller,
                    path: 'clip.mp4',
                    media: media,
                    playhead: playhead,
                    trimStart: trimStart,
                    trimEnd: trimEnd,
                    playing: false,
                    volume: 0.5,
                    onPlayhead: (_) {},
                    onPlayheadStart: () {},
                    onPlayheadEnd: () {},
                    onTrimChanged: (start, end) {
                      // Rebuild like the real editor does after every trim
                      // update; this is what used to drop the active drag.
                      setHarnessState(() {
                        trimStart = start;
                        trimEnd = end;
                      });
                    },
                    onTogglePlay: () {},
                    onSetStartHere: () {},
                    onSetEndHere: () {},
                    onStepBackward: () {},
                    onStepForward: () {},
                    onGoSegmentStart: () {},
                    onGoSegmentEnd: () {},
                    onVolumeChanged: (_) {},
                    onVolumeChangeEnd: (_) {},
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 10));
    final state = tester.state<TimelineEditorState>(find.byType(TimelineEditor));
    final initialPps = state.debugPps;
    final track = tester.getRect(find.byKey(const ValueKey('timeline-track')));
    final card = tester.getRect(find.byType(TimelineEditor));

    // Dragging the start handle must keep moving after startX becomes > 0
    // (previously a conditional dim widget rebuilt the stack and killed the
    // active drag after the first update).
    final startHandle = find.byKey(const ValueKey('timeline-trim-start'));
    final startDrag = await tester.startGesture(tester.getCenter(startHandle), pointer: 13);
    await tester.pump(const Duration(milliseconds: 10));
    await startDrag.moveBy(const Offset(30, 0));
    await tester.pump(const Duration(milliseconds: 10));
    await startDrag.moveBy(const Offset(30, 0));
    await tester.pump(const Duration(milliseconds: 10));
    final trimAfterFirstMoves = trimStart;
    await startDrag.moveBy(const Offset(30, 0));
    await tester.pump(const Duration(milliseconds: 10));
    await startDrag.up();
    await tester.pump(const Duration(milliseconds: 10));
    expect(trimAfterFirstMoves, greaterThan(0.0));
    expect(trimStart, greaterThan(trimAfterFirstMoves));
    expect(trimStart, lessThan(trimEnd));

    // The end handle must also follow a horizontal drag.
    final endHandle = find.byKey(const ValueKey('timeline-trim-end'));
    final endDrag = await tester.startGesture(tester.getCenter(endHandle), pointer: 14);
    await tester.pump(const Duration(milliseconds: 10));
    await endDrag.moveBy(const Offset(-30, 0));
    await tester.pump(const Duration(milliseconds: 10));
    await endDrag.moveBy(const Offset(-30, 0));
    await tester.pump(const Duration(milliseconds: 10));
    await endDrag.up();
    await tester.pump(const Duration(milliseconds: 10));
    expect(trimEnd, lessThan(6.0));
    expect(trimEnd, greaterThan(trimStart));

    // Two-finger spread on the timeline track should zoom in.
    final y = track.center.dy;
    final first = await tester.startGesture(Offset(track.left + 100, y), pointer: 11);
    final second = await tester.startGesture(Offset(track.left + 200, y), pointer: 12);
    await tester.pump(const Duration(milliseconds: 10));
    await first.moveTo(Offset(track.left + 60, y));
    await second.moveTo(Offset(track.left + 240, y));
    await tester.pump(const Duration(milliseconds: 10));
    final zoomedPps = state.debugPps;
    expect(zoomedPps, greaterThan(initialPps));
    await first.up();
    await second.up();
    await tester.pump(const Duration(milliseconds: 10));

    // A one-finger horizontal drag on the body of a zoomed timeline pans it.
    final beforePan = state.debugScrollOffset;
    final pan = await tester.startGesture(Offset(track.center.dx, track.center.dy), pointer: 17);
    await tester.pump(const Duration(milliseconds: 10));
    await pan.moveBy(const Offset(-40, 0));
    await tester.pump(const Duration(milliseconds: 10));
    await pan.moveBy(const Offset(-40, 0));
    await tester.pump(const Duration(milliseconds: 10));
    await pan.up();
    await tester.pump(const Duration(milliseconds: 10));
    expect(state.debugScrollOffset, greaterThan(beforePan));

    // Pinching with one finger on the controls area (still inside the card)
    // and the other on the track must also zoom the timeline.
    final upperY = card.top + 20;
    final lowerY = track.center.dy;
    final mx = track.center.dx;
    final third = await tester.startGesture(Offset(mx - 40, upperY), pointer: 15);
    final fourth = await tester.startGesture(Offset(mx + 40, lowerY), pointer: 16);
    await tester.pump(const Duration(milliseconds: 10));
    await third.moveTo(Offset(mx - 100, upperY));
    await fourth.moveTo(Offset(mx + 100, lowerY));
    await tester.pump(const Duration(milliseconds: 10));
    expect(state.debugPps, greaterThan(zoomedPps));
    await third.up();
    await fourth.up();
    await tester.pump(const Duration(milliseconds: 10));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    controller.dispose();
    temp.deleteSync(recursive: true);
  });
}
