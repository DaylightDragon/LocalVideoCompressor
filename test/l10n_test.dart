import 'dart:ui' show Locale;

import 'package:clip8/formatting.dart';
import 'package:clip8/l10n.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    S = AppStrings.ru;
  });

  test('system locale detection: Russian only for ru, English fallback otherwise', () {
    expect(resolveLanguageCode(const Locale('ru')), 'ru');
    expect(resolveLanguageCode(const Locale('ru', 'RU')), 'ru');
    expect(resolveLanguageCode(const Locale('RU')), 'ru');
    expect(resolveLanguageCode(const Locale('en')), 'en');
    expect(resolveLanguageCode(const Locale('en', 'US')), 'en');
    expect(resolveLanguageCode(const Locale('de', 'DE')), 'en');
    expect(resolveLanguageCode(const Locale('uk', 'UA')), 'en');
    expect(resolveLanguageCode(const Locale('zh', 'CN')), 'en');
    expect(resolveLanguageCode(const Locale('fr')), 'en');
    expect(AppStrings.forLanguageCode('ru').isRu, isTrue);
    expect(AppStrings.forLanguageCode('en').isRu, isFalse);
    expect(AppStrings.forLanguageCode('en').locale, const Locale('en'));
    expect(AppStrings.forLanguageCode('ru').locale, const Locale('ru'));
  });

  test('Russian strings and formatting stay as before', () {
    S = AppStrings.ru;
    expect(S.windowTitle, 'VideoCompressor — сжатие видео для Discord');
    expect(S.limitLabel, 'Лимит');
    expect(formatBytes(283200000), '283,2 МБ');
    expect(formatBytes(512000), '512 КБ');
    expect(formatTarget(8.5), '8,5');
    expect(formatTargetLabel(8), '8 МБ');
    expect(formatTargetLabel(8.5), '8,5 МБ');
    final now = DateTime(2026, 12, 19, 15, 0);
    expect(formatModified(DateTime(2026, 12, 19, 14, 2), now: now), 'сегодня, 14:02');
    expect(formatModified(DateTime(2026, 12, 18, 9, 5), now: now), 'вчера, 09:05');
    expect(formatModified(DateTime(2026, 12, 1, 9, 5), now: now), '01.12, 09:05');
    expect(formatModified(DateTime(2025, 12, 1, 9, 5), now: now), '01.12.2025, 09:05');
    expect(formatElapsedShort(const Duration(milliseconds: 450)), '450 мс');
    expect(formatElapsedShort(const Duration(milliseconds: 2500)), '2,5 с');
  });

  test('English strings, numbers and dates use English conventions', () {
    S = AppStrings.en;
    expect(S.windowTitle, 'VideoCompressor — video compression for Discord');
    expect(S.limitLabel, 'Limit');
    expect(S.ceilingLabel, 'Ceiling');
    expect(S.nextFile, 'Next file');
    expect(S.browserFavoritesEmpty, contains('No folders yet'));
    expect(S.browserFavoritesEmpty.contains('Папок'), isFalse);

    expect(formatBytes(283200000), '283.2 MB');
    expect(formatBytes(8000000), '8.0 MB');
    expect(formatBytes(512000), '512 KB');
    expect(formatBytes(900), '900 B');
    expect(formatMegabytes(19300000), '19.30 MB');
    expect(formatTarget(8), '8');
    expect(formatTarget(8.5), '8.5');
    expect(formatTargetLabel(8.5), '8.5 MB');
    expect(formatTargetLabel(12), '12 MB');
    expect(formatElapsedShort(const Duration(milliseconds: 450)), '450 ms');
    expect(formatElapsedShort(const Duration(milliseconds: 2500)), '2.5 s');
    expect(formatDuration(62), '1:02');
    expect(formatModified(DateTime(2026, 12, 19, 14, 2), now: DateTime(2026, 12, 19, 15, 0)),
        'today, 14:02');
    expect(formatModified(DateTime(2026, 12, 18, 9, 5), now: DateTime(2026, 12, 19, 15, 0)),
        'yesterday, 09:05');
    expect(formatModified(DateTime(2026, 12, 1, 9, 5), now: DateTime(2026, 12, 19, 15, 0)),
        'Dec 1, 09:05');
    expect(formatModified(DateTime(2025, 12, 1, 9, 5), now: DateTime(2026, 12, 19, 15, 0)),
        'Dec 1, 2025, 09:05');
  });

  test('browser counts use correct Russian and English plurals', () {
    S = AppStrings.ru;
    expect(S.browserDisksCount(1), '1 диск');
    expect(S.browserDisksCount(3), '3 диска');
    expect(S.browserDisksCount(5), '5 дисков');
    expect(S.browserDisksCount(11), '11 дисков');
    expect(S.browserDisksCount(21), '21 диск');
    expect(
      S.browserStatusBarText(videos: 191, other: 5, folders: 3, onlyVideos: false),
      '191 видео · 5 других файлов · 3 папки',
    );
    expect(
      S.browserStatusBarText(videos: 1, other: 2, folders: 1, onlyVideos: true),
      '1 видео · 2 других файла · 1 папка · показаны только папки и видео',
    );
    expect(
      S.browserStatusBarText(videos: 0, other: 11, folders: 22, onlyVideos: false),
      '0 видео · 11 других файлов · 22 папки',
    );

    S = AppStrings.en;
    expect(S.browserDisksCount(1), '1 disk');
    expect(S.browserDisksCount(3), '3 disks');
    expect(
      S.browserStatusBarText(videos: 1, other: 1, folders: 1, onlyVideos: false),
      '1 video · 1 other file · 1 folder',
    );
    expect(
      S.browserStatusBarText(videos: 5, other: 11, folders: 21, onlyVideos: true),
      '5 videos · 11 other files · 21 folders · showing folders and videos only',
    );
  });

  test('English UI strings do not leak Cyrillic', () {
    const en = AppStrings.en;
    final samples = <String>[
      en.windowTitle,
      en.trayTooltip('Alt + Numpad 7'),
      en.trayOpenApp,
      en.trayOpenLastFolder,
      en.trayOpenOutput,
      en.trayAutostart,
      en.trayExit,
      en.autostartEnableFailed,
      en.autostartDisableFailed,
      en.exitBusyTitle,
      en.exitBusyBody,
      en.stay,
      en.cancelAndExit,
      en.cancelled,
      en.configRootMustBeObject,
      en.configUnreadableWarning('config.json.broken-1'),
      en.hotkeyUnsupportedShort,
      en.hotkeyAssignFailed('Ctrl+X', 'Alt+Numpad7'),
      en.hotkeyNotRegistered('Alt+Numpad7'),
      en.hotkeyConfigNotRecognized('Alt+Numpad7'),
      en.settingsNotSaved('disk full'),
      en.fileDisappeared('a.mp4'),
      en.fileNoLongerExists('a.mp4'),
      en.clipboardWriteFailed,
      en.compressionCancelled,
      en.unexpectedError('boom'),
      en.ffmpegNotFound('ffmpeg'),
      en.ffprobeNotFound,
      en.ffprobeStartFailed('x'),
      en.ffprobeReadFailed(1, 'tail'),
      en.ffprobeInvalidResponse('x'),
      en.ffprobeEmptyResponse,
      en.noVideoStream,
      en.ffprobeNoResolution,
      en.durationUnknown,
      en.invalidSizeLimit(0),
      en.videoTooShort,
      en.videoTooLongForLimit('8 MB', '0:30', '0:45'),
      en.sourceFileNotFound('a.mp4'),
      en.sourceFileEmpty('a.mp4'),
      en.ffmpegNoOutput,
      en.couldNotFitLimit('8 MB', 3),
      en.compressionFailed('x'),
      en.ffmpegStartFailed('x'),
      en.ffmpegExitedWithError(1, 'tail'),
      en.folderNotSelected,
      en.folderNotFound('x'),
      en.folderReadFailed('x'),
      en.folderAccessDenied('x'),
      en.browserFavoritesHeading,
      en.browserPlacesHeading,
      en.browserDrivesHeading,
      en.browserVolumesHeading,
      en.browserFavoritesEmpty,
      en.browserAddFavoriteTooltip,
      en.browserRemoveFavoriteTooltip,
      en.browserAddFavoriteDialog,
      en.browserPlaceHome,
      en.browserPlaceVideos,
      en.browserPlaceOutput,
      en.browserBackTooltip,
      en.browserForwardTooltip,
      en.browserUpTooltip,
      en.browserRefreshTooltip,
      en.browserCopyPathTooltip,
      en.browserPathCopied,
      en.browserOpenInFileManagerTooltip,
      en.openFolderFailedPrefix,
      en.browserOpenInPlayerTooltip,
      en.openPlayerFailedPrefix,
      en.windowMinimize,
      en.windowMaximize,
      en.windowRestore,
      en.windowCloseToTray,
      en.audioLabel,
      en.audioAutoOption,
      en.audioSourceOption,
      en.audioTooltip,
      en.audioSourceBitrate(128),
      en.audioTooHighForLimit('128 kbps', '20 MB'),
      en.videoShareLabel(62),
      en.audioShareLabel(38),
      en.bitrateSplitTooltip('157 kbps', '96 kbps', 62, 38),
      en.audioBudgetWarning(38),
      en.audioCappedBySource(256, 128, 128),
      en.audioOptionAboveSource('256 kbps', 128),
      en.ffmpegMissingTitle,
      en.ffmpegMissingShort,
      en.ffmpegHowToButton,
      en.ffmpegRecheckButton,
      en.ffmpegStillMissing,
      en.ffmpegHelpTitle,
      en.ffmpegHelpIntro,
      en.ffmpegHelpStep1,
      en.ffmpegHelpStep2,
      en.ffmpegHelpStep3,
      en.ffmpegHelpConfigPath('C:/Users/Test/AppData/Roaming/VideoCompressor/config.json'),
      en.ffmpegErrorDetailLabel,
      en.ffmpegDownloadButton,
      en.ffmpegShowConfigButton,
      en.planFactSize,
      en.planFactDuration,
      en.planFactResolution,
      en.planFactVideo,
      en.planFactAudio,
      en.audioNoTrackFact,
      en.audioFactWithSource(48, 128),
      en.audioFactSameAsSource(128),
      en.editButton,
      en.editButtonModified,
      en.editButtonTooltip,
      en.editBackToCompress,
      en.editModeTitle,
      en.editResetFile,
      en.editResetAllCount(2),
      en.editResetAllButton,
      en.editEditsSessionHint,
      en.editCropTitle,
      en.editAspectLabel,
      en.editAspectOriginal,
      en.editAspectFree,
      en.editCropReset,
      en.editCropZoomLabel,
      en.editCropZoomReset,
      en.editCropHint,
      en.editCropSummary('1280×464 → 960×360'),
      en.editSegmentStart,
      en.editSegmentEnd,
      en.editGoSegmentStart,
      en.editGoSegmentEnd,
      en.editPlay,
      en.editPause,
      en.editPlayTooltip,
      en.editVolumeLabel,
      en.editVolumeTooltip,
      en.editPlaybackLoading,
      en.editPlaybackBuffering,
      en.editSyncingPlayback,
      en.editPlaybackSynced,
      en.editPlaybackEnded,
      en.mobilePickVideo,
      en.mobilePickAnother,
      en.mobileFilesTab,
      en.mobileYoutubeTab,
      en.mobileStorageTitle,
      en.mobileStorageBody,
      en.mobileStorageGrant,
      en.mobileStorageRequesting,
      en.mobileStorageSingleFileHint,
      en.mobileStorageDenied,
      en.mobilePickSingleFile,
      en.mobileSelectSourceHint,
      en.youtubeTabHintMobile,
      en.youtubeLibraryHintMobile,
      en.mobileAddFolder,
      en.mobileCameraFolder,
      en.mobileDownloadsFolder,
      en.audioSourceCompact,
      en.browserMobileStatus(2, 3),
      en.mobilePinFolderNoAccess,
      en.mobileIntroTitle,
      en.mobileIntroBody,
      en.mobileNoFile,
      en.mobileSourceTitle,
      en.mobileSettingsTitle,
      en.mobileShare,
      en.mobileSavePictures,
      en.mobileSavedPictures('Pictures/VideoCompressor'),
      en.shareFailedPrefix,
      en.mobileChooseFileFailed,
      en.mobileClipboardCopied,
      en.mobileClipboardFailed,
      en.mobileNoEdits,
      en.editZoomOut,
      en.editZoomIn,
      en.editZoomFit,
      en.editSyncingFrame,
      en.editFrameSynced,
      en.editSegmentSummary('0:00.0 – 0:10.0 (0:10.0)'),
      en.editDurationOfSource('0:10', '0:20'),
      en.editTimelineHint,
      en.browserComputer,
      en.browserDriveLabel('C'),
      en.browserRootLabel,
      en.browserVolumeLabel('/mnt/x'),
      en.browserReadingFolder,
      en.browserFolderUnavailable,
      en.browserOpenFolderFailedTitle,
      en.browserUpOneLevel,
      en.browserHomeButton,
      en.browserVideosFolderButton,
      en.browserRetry,
      en.browserNoVideosTitle,
      en.browserNoVideosMessage,
      en.browserShowAllFiles,
      en.browserDisksNotFoundTitle,
      en.browserFolderEmptyTitle,
      en.browserDisksUnavailable,
      en.browserFolderEmptyMessage(hasFavorites: true),
      en.browserColName,
      en.browserColSize,
      en.browserColModified,
      en.browserTagDrive,
      en.browserMetaDrive,
      en.browserMetaFolder,
      en.browserExternalFileTitle,
      en.browserGoToFolder,
      en.browserGoToFolderTooltip,
      en.browserClearSelectionTooltip,
      en.browserFilterVideos,
      en.browserFilterOnTooltip,
      en.browserFilterOffTooltip,
      en.browserViewList,
      en.browserViewGrid,
      en.browserModeHint(gridView: true),
      en.browserModeHint(gridView: false),
      en.videoTypeGroup,
      en.selectButton,
      en.fileDialogFailed('x'),
      en.pickOutputFolderDialog,
      en.pickFolderDialogFailed('x'),
      en.dropBusySnack,
      en.droppedSelected('a.mp4', fromCurrentFolder: true),
      en.droppedSelected('a.mp4', fromCurrentFolder: false),
      en.droppedSelectFailed('a.mp4'),
      en.dropUnsupported('a.txt'),
      en.dropUnrecognized,
      en.backToFileSelectionSemantics,
      en.hotkeyChipTooltipRegistered,
      en.hotkeyChipTooltipUnregistered,
      en.headerSubtitle,
      en.outputFolderTooltip('/out'),
      en.outputFolderLabel,
      en.fileButton,
      en.fileButtonTooltip,
      en.limitLabel,
      en.limitTooltip,
      en.customSizeOption,
      en.enterNumberError,
      en.rangeError,
      en.customSizeTitle,
      en.customSizeHelp,
      en.customSizeHint,
      en.ceilingLabel,
      en.ceilingTooltip,
      en.noVideoSelectedHint,
      en.fileStillWritingLine,
      en.readingFileDetails,
      en.detailsUnknown,
      en.noCompressionNeededSuffix,
      en.videoBitrate(1000),
      en.audioBitrate(96),
      en.kbpsUnit,
      en.pillWriting,
      en.pillWritingTooltip,
      en.pillUnavailable,
      en.pillLimitUnsuitable,
      en.pillCompressing,
      en.pillDone,
      en.pillAlreadyFits,
      en.pillChecking,
      en.pillReady,
      en.copyToDiscordLabel,
      en.compressToLabel('20 MB'),
      en.idleHintNoSelection,
      en.idleHintFits('20 MB'),
      en.idleHintCompress,
      en.saveToSubline('/out'),
      en.fileFallbackName,
      en.waitingStopping,
      en.waitingTitle,
      en.waitingDescription('a.mp4'),
      en.waitingFor('0:05'),
      en.waitingFileOpenForWrite,
      en.waitingNotChanging('2.0 s'),
      en.stoppingButton,
      en.cancelEscButton,
      en.passTitle(1),
      en.passTitle(2),
      en.etaEstimating,
      en.etaLeft('0:10'),
      en.speedUnknown,
      en.speedValue('1.5'),
      en.attemptOf(2, 3),
      en.elapsedTime('0:05'),
      en.stoppingFfmpegNote,
      en.resultFitsTitle,
      en.resultDoneTitle('19.3 MB', 35),
      en.resultFitsDetails('a_20mb.mp4', '7.8 MB', '20 MB'),
      en.resultAttemptsSuffix(2),
      en.resultCopyingClipboard,
      en.resultSavingFile,
      en.resultOpeningDiscord,
      en.resultDiscordOpenFailed,
      en.resultInClipboardWithError('err'),
      en.resultInClipboard,
      en.resultClipboardFailed(''),
      en.openingDiscordButton,
      en.copyingButton,
      en.copyAndOpenDiscord,
      en.copyFile,
      en.copyFileTooltip,
      en.resultSavedButton,
      en.resultSaveButton,
      en.resultSavingButton,
      en.resultSaveTooltip('C:\\outbox'),
      en.resultSaveFailed('error'),
      en.resultFileMissing,
      en.showInFolder,
      en.nextFile,
      en.nextFileTooltip,
      en.footerLeft,
      en.footerRight,
      en.dropOverlayBusyTitle,
      en.dropOverlayTitle,
      en.dropOverlayBusyBody,
      en.dropOverlayBody,
      en.hotkeyDialogUnsupportedKey,
      en.hotkeyDialogNeedModifier,
      en.hotkeyDialogUnsupportedCombo,
      en.hotkeyDialogTitle,
      en.hotkeyDialogDescription,
      en.hotkeyDialogNewComboLabel,
      en.hotkeyDialogPressCombo,
      en.hotkeyDialogExample,
      en.hotkeyDialogReset,
      en.unitGB,
      en.unitMB,
      en.unitKB,
      en.unitB,
      en.unitMs,
      en.unitSeconds,
      en.browserPlaceYouTube,
      en.youtubeTabTitle,
      en.youtubeTabHint,
      en.youtubeUrlHint,
      en.youtubeCheckButton,
      en.youtubePasteButton,
      en.youtubeRangeLabel,
      en.youtubeRangeStartHint,
      en.youtubeRangeEndHint,
      en.youtubeRangeHint,
      en.youtubeRangeInvalidTime,
      en.youtubeRangeEndBeforeStart,
      en.youtubeRangeOutOfBounds,
      en.youtubeLibraryRange('0:01–0:05'),
      en.youtubeClipboardEmpty,
      en.youtubeClipboardNotLink,
      en.youtubeRetry,
      en.youtubeErrorTitle,
      en.youtubeCookiesHint,
      en.youtubeMissingTitle,
      en.youtubeMissingBody('yt-dlp'),
      en.youtubeDownloadTool,
      en.youtubeRecheckTool,
      en.youtubeLoadingInfo,
      en.youtubeAttemptStatus(1, 4, 'default'),
      en.youtubeSourceTitle,
      en.youtubeQualityLabel,
      en.youtubeQualityFollowMain('720p'),
      en.youtubeQualityTooltip,
      en.youtubeAvailableFormats,
      en.youtubeAudioUpTo(131),
      en.youtubeAvailableFormatsEmpty,
      en.youtubePredictedTitle,
      en.youtubePredictionLine('1280×720', '0:10', '900 kbps', '128 kbps', '20 MB'),
      en.youtubePredictedFits,
      en.youtubePredictedUnavailable,
      en.youtubeDownloadButton,
      en.youtubeDownloadingTitle,
      en.youtubeMerging,
      en.youtubeDownloadStats('1 MB / 2 MB', '50%'),
      en.youtubeDownloadSpeedEta('1 MB/s', '0:05'),
      en.youtubeCancel,
      en.youtubeDownloadedReady,
      en.youtubeDownloadedSaved,
      en.youtubeUnknownAudioTrack,
      en.youtubeAudioTrackLabel,
      en.youtubeTabLink,
      en.youtubeTabLibraryCount(2),
      en.youtubeLibraryHint,
      en.youtubeLibraryEmpty,
      en.youtubeLibraryCompress,
      en.youtubeLibraryDelete,
      en.youtubeLibraryOpenFolder,
      en.youtubeUseDownloaded,
      en.youtubeOpenPageButton,
      en.youtubeInvalidLink,
      en.youtubeInvalidMetadata,
      en.youtubeNoVideoInfo,
      en.youtubeLiveUnsupported,
      en.youtubeRequestTimedOut,
      en.youtubeBadMetadata,
      en.youtubeUnknownError,
      en.youtubeFetchFailed('error'),
      en.youtubeDownloadCancelled,
      en.youtubeDownloadNoFile,
      en.youtubeDownloadFailed('error'),
      en.ytDlpNotFoundError,
      en.youtubeFfmpegRequired,
    ];
    final cyrillic = RegExp('[А-Яа-яЁё]');
    for (final value in samples) {
      expect(cyrillic.hasMatch(value), isFalse, reason: 'Cyrillic leaked into English string: $value');
    }
  });
}
