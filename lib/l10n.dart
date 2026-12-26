import 'dart:ui' show Locale;

import 'version.dart';

/// Supported UI languages. Russian is chosen when the system UI language is
/// Russian; every other system language falls back to English.
const String kLanguageEnglish = 'en';
const String kLanguageRussian = 'ru';

/// Maps a system locale to one of the supported language codes.
String resolveLanguageCode(Locale locale) {
  return locale.languageCode.toLowerCase() == kLanguageRussian
      ? kLanguageRussian
      : kLanguageEnglish;
}

/// Global UI strings. [main] assigns this from the system locale before any
/// window, tray or controller text is built; the default is Russian so unit
/// tests and direct helpers have deterministic behaviour until then.
AppStrings S = AppStrings.ru;

class AppStrings {
  const AppStrings(this.languageCode);

  static const AppStrings ru = AppStrings(kLanguageRussian);
  static const AppStrings en = AppStrings(kLanguageEnglish);

  final String languageCode;

  bool get isRu => languageCode == kLanguageRussian;
  Locale get locale => Locale(languageCode);

  static AppStrings forLanguageCode(String code) =>
      code == kLanguageRussian ? ru : en;

  String _t(String ru, String en) => isRu ? ru : en;

  // ---- Shared / window / tray ---------------------------------------------

  String get windowTitle => _t(
        'VideoCompressor — сжатие видео для Discord',
        'VideoCompressor — video compression for Discord',
      );

  String trayTooltip(String hotkey) => _t(
        'VideoCompressor — сжатие видео для Discord ($hotkey)',
        'VideoCompressor — video compression for Discord ($hotkey)',
      );

  String get trayOpenApp => _t('Открыть VideoCompressor', 'Open VideoCompressor');
  String get trayOpenLastFolder => _t('Открыть последнюю папку', 'Open last folder');
  String get trayOpenOutput => _t('Открыть готовые файлы', 'Open output folder');
  String get trayAutostart =>
      _t('Запускать при входе в систему', 'Launch at system startup');
  String get trayExit => _t('Выход', 'Exit');

  String get autostartEnableFailed => _t(
        'Не удалось включить автозапуск. Проверьте права на папку автозагрузки.',
        'Could not enable launch at startup. Check permissions for the startup folder.',
      );
  String get autostartDisableFailed => _t(
        'Не удалось отключить автозапуск.',
        'Could not disable launch at startup.',
      );

  String get exitBusyTitle => _t('Идёт сжатие видео', 'Video compression in progress');
  String get exitBusyBody => _t(
        'Отменить сжатие и выйти из VideoCompressor? Незавершённый файл будет удалён, оригинал не пострадает.',
        'Cancel compression and quit VideoCompressor? The unfinished file will be deleted; the original will not be affected.',
      );
  String get stay => _t('Остаться', 'Stay');
  String get cancelAndExit => _t('Отменить и выйти', 'Cancel and exit');
  String get cancelled => _t('Отменено', 'Cancelled');

  String get ffmpegMissingTitle => _t('FFmpeg не найден', 'FFmpeg not found');
  String get ffmpegMissingShort =>
      _t('превью и сжатие недоступны', 'previews and compression are unavailable');
  String get ffmpegHowToButton => _t('Как настроить', 'How to set up');
  String get ffmpegRecheckButton => _t('Проверить снова', 'Check again');
  String get ffmpegStillMissing => _t(
        'FFmpeg всё ещё не найден — проверьте PATH или config.json.',
        'FFmpeg is still not found — check PATH or config.json.',
      );
  String get ffmpegHelpTitle => _t('Как подключить FFmpeg', 'How to connect FFmpeg');
  String get ffmpegHelpIntro => _t(
        'Без FFmpeg и ffprobe VideoCompressor не может читать видео, строить превью и сжимать.',
        'Without FFmpeg and ffprobe, VideoCompressor cannot read videos, build previews or compress.',
      );
  String get ffmpegHelpStep1 => _t(
        '1. Скачайте сборку FFmpeg — понадобятся два файла: ffmpeg и ffprobe (в Windows это ffmpeg.exe и ffprobe.exe).',
        '1. Download an FFmpeg build — you need two files: ffmpeg and ffprobe (ffmpeg.exe and ffprobe.exe on Windows).',
      );
  String get ffmpegHelpStep2 => _t(
        '2. Добавьте папку с этими файлами в PATH или пропишите полные пути в config.json → ffmpegPath и ffprobePath.',
        '2. Add the folder with these files to PATH, or set the full paths in config.json → ffmpegPath and ffprobePath.',
      );
  String get ffmpegHelpStep3 => _t(
        '3. Нажмите «Проверить снова» — если всё верно, видео и превью сразу заработают, перезапуск не нужен.',
        '3. Click "Check again" — if everything is correct, videos and previews start working right away, no restart needed.',
      );
  String ffmpegHelpConfigPath(String path) =>
      _t('Файл настроек: $path', 'Config file: $path');
  String get ffmpegErrorDetailLabel => _t('ЧТО НЕ НАЙДЕНО', 'WHAT IS MISSING');
  String get ffmpegDownloadButton => _t('Скачать FFmpeg', 'Download FFmpeg');
  String get ffmpegShowConfigButton => _t('Показать config.json', 'Show config.json');

  String get closeTooltip => _t('Закрыть', 'Close');
  String get cancel => _t('Отмена', 'Cancel');
  String get apply => _t('Применить', 'Apply');
  String get save => _t('Сохранить', 'Save');

  // ---- Config store --------------------------------------------------------

  String get configRootMustBeObject => _t(
        'Корень config.json должен быть объектом',
        'The root of config.json must be an object',
      );

  String configUnreadableWarning(String? backupName) {
    if (isRu) {
      return 'config.json не прочитан — использую настройки по умолчанию.'
          '${backupName != null ? ' Старый файл сохранён как $backupName.' : ''}';
    }
    return 'config.json could not be read — using default settings.'
        '${backupName != null ? ' The old file was saved as $backupName.' : ''}';
  }

  // ---- Controller / hotkeys ------------------------------------------------

  String get hotkeyUnsupportedShort =>
      _t('Такое сочетание не поддерживается.', 'This key combination is not supported.');

  String hotkeyAssignFailed(String normalized, String rollback) => _t(
        'Не удалось назначить $normalized: возможно, сочетание уже занято другой программой. '
            'Оставлено $rollback.',
        'Could not assign $normalized: another program may already be using it. '
            'Kept $rollback.',
      );

  String hotkeyNotRegistered(String spec) => _t(
        'Горячая клавиша $spec не занята (возможно, её использует другая программа). '
            'Открывайте VideoCompressor из системного трея.',
        'Hotkey $spec is not registered (another program may be using it). '
            'Open VideoCompressor from the system tray.',
      );

  String hotkeyConfigNotRecognized(String spec) => _t(
        'Горячая клавиша из config.json не распознана — использую $spec.',
        'Hotkey from config.json was not recognized — using $spec.',
      );

  String hotkeyWaylandUnavailable(String spec) => _t(
        'Глобальная горячая клавиша $spec недоступна в сеансе Wayland. '
            'Откройте VideoCompressor из трея или запустите приложение ещё раз; '
            'для клавиши можно назначить системный ярлык на запуск VideoCompressor.',
        'Global hotkey $spec is unavailable in a Wayland session. '
            'Open VideoCompressor from the tray or launch the app again; '
            'you can bind a system shortcut that launches VideoCompressor.',
      );

  String hotkeyPermissionDenied(String spec) => _t(
        'Разрешение на глобальную горячую клавишу $spec не выдано в системном диалоге. '
            'Нажмите на клавишу в заголовке окна, чтобы запросить его снова.',
        'Permission for the global hotkey $spec was not granted in the system dialog. '
            'Click the hotkey in the header to request it again.',
      );

  String hotkeyAssignCancelled(String normalized, String rollback) => _t(
        'Назначение $normalized отменено в системном диалоге. Оставлено $rollback.',
        'Assigning $normalized was cancelled in the system dialog. Kept $rollback.',
      );

  String settingsNotSaved(Object error) =>
      _t('Настройки не сохранены: $error', 'Settings were not saved: $error');

  String get openFileFailedPrefix => _t('Не удалось открыть файл', 'Could not open the file');
  String get readDetailsFailedPrefix =>
      _t('Не удалось прочитать параметры', 'Could not read file details');

  String fileDisappeared(String name) => _t(
        'Файл исчез или стал недоступен: $name',
        'The file disappeared or became unavailable: $name',
      );
  String fileNoLongerExists(String name) =>
      _t('Файл больше не существует: $name', 'The file no longer exists: $name');

  String get clipboardWriteFailed => _t(
        'не удалось записать файл в буфер обмена',
        'could not write the file to the clipboard',
      );
  String get compressionCancelled => _t(
        'Сжатие отменено. Оригинал не изменён.',
        'Compression cancelled. The original was not changed.',
      );
  String unexpectedError(Object error) =>
      _t('Непредвиденная ошибка: $error', 'Unexpected error: $error');
  String get revealFailedPrefix =>
      _t('Не удалось открыть проводник', 'Could not open File Explorer');
  String get pickFolderDialogFailedPrefix =>
      _t('Не удалось открыть диалог выбора папки', 'Could not open the folder picker');

  // ---- FFmpeg / planner ----------------------------------------------------

  String ffmpegNotFound(String configured) => _t(
        'FFmpeg не найден («$configured»). Установите FFmpeg и добавьте его в PATH '
            'или укажите полный путь в config.json → ffmpegPath.',
        'FFmpeg was not found ("$configured"). Install FFmpeg and add it to PATH '
            'or set the full path in config.json → ffmpegPath.',
      );

  String get ffprobeNotFound => _t(
        'ffprobe не найден рядом с FFmpeg. Обычно он ставится вместе с FFmpeg; '
            'проверьте PATH или config.json → ffprobePath.',
        'ffprobe was not found next to FFmpeg. It is usually installed together with FFmpeg; '
            'check PATH or config.json → ffprobePath.',
      );

  String ffprobeStartFailed(Object error) =>
      _t('Не удалось запустить ffprobe: $error', 'Could not start ffprobe: $error');

  String ffprobeReadFailed(int exitCode, String tail) {
    final details = tail.isEmpty ? '' : '\n$tail';
    return _t(
      'ffprobe не смог прочитать файл (код $exitCode).$details',
      'ffprobe could not read the file (exit code $exitCode).$details',
    );
  }

  String ffprobeInvalidResponse(Object error) => _t(
        'ffprobe вернул некорректный ответ: $error',
        'ffprobe returned an invalid response: $error',
      );
  String get ffprobeEmptyResponse =>
      _t('ffprobe вернул пустой ответ.', 'ffprobe returned an empty response.');
  String get noVideoStream =>
      _t('В файле не найдена видеодорожка.', 'No video stream was found in the file.');
  String get ffprobeNoResolution => _t(
        'ffprobe не сообщил разрешение видео.',
        'ffprobe did not report the video resolution.',
      );
  String get durationUnknown => _t(
        'Не удалось определить длительность видео.',
        'Could not determine the video duration.',
      );

  String invalidSizeLimit(Object targetMB) => _t(
        'Некорректный лимит размера: $targetMB МБ.',
        'Invalid size limit: $targetMB MB.',
      );

  String get videoTooShort =>
      _t('Видео слишком короткое для сжатия.', 'The video is too short to compress.');

  String videoTooLongForLimit(String limitLabel, String maxDuration, String currentDuration) => _t(
        'Видео слишком длинное для лимита $limitLabel: '
            'нужно примерно $maxDuration или меньше (сейчас $currentDuration).',
        'The video is too long for the $limitLabel limit: '
            'it needs to be about $maxDuration or shorter (currently $currentDuration).',
      );

  String sourceFileNotFound(String path) =>
      _t('Исходный файл не найден: $path', 'Source file not found: $path');
  String sourceFileEmpty(String name) =>
      _t('Исходный файл пуст (0 байт): $name', 'Source file is empty (0 bytes): $name');
  String get ffmpegNoOutput => _t(
        'FFmpeg завершился, но не создал выходной файл.',
        'FFmpeg finished without creating an output file.',
      );

  String couldNotFitLimit(String limitLabel, int attempts) => _t(
        'Не удалось уложиться в $limitLabel за $attempts попытки. '
            'Попробуйте увеличить лимит или включить более медленный preset.',
        'Could not fit under $limitLabel in $attempts attempts. '
            'Try increasing the limit or using a slower preset.',
      );

  String compressionFailed(Object error) =>
      _t('Не удалось сжать видео: $error', 'Could not compress the video: $error');
  String ffmpegStartFailed(Object error) =>
      _t('Не удалось запустить FFmpeg: $error', 'Could not start FFmpeg: $error');

  String ffmpegExitedWithError(int exitCode, String tail) {
    final details = tail.isEmpty ? '' : '\n$tail';
    return _t(
      'FFmpeg завершился с ошибкой (код $exitCode).$details',
      'FFmpeg exited with an error (exit code $exitCode).$details',
    );
  }

  // ---- File scanner / browser errors --------------------------------------

  String get folderNotSelected =>
      _t('Папка с видео не выбрана.', 'No folder with videos is selected.');
  String folderNotFound(String path) =>
      _t('Папка не найдена: $path', 'Folder not found: $path');
  String folderReadFailed(Object error) =>
      _t('Не удалось прочитать папку: $error', 'Could not read the folder: $error');
  String folderAccessDenied(String message) =>
      _t('Нет доступа к папке: $message', 'Cannot access the folder: $message');

  // ---- File browser --------------------------------------------------------

  String get browserFavoritesHeading => _t('ИЗБРАННОЕ', 'FAVORITES');
  String get browserPlacesHeading => _t('МЕСТА', 'PLACES');
  String get browserDrivesHeading => _t('ДИСКИ', 'DRIVES');
  String get browserVolumesHeading => _t('ТОМА', 'VOLUMES');
  String get browserFavoritesEmpty => _t(
        'Папок пока нет.\nНажмите +, чтобы добавить любую папку.',
        'No folders yet.\nPress + to add any folder.',
      );
  String get browserAddFavoriteTooltip =>
      _t('Добавить папку в избранное', 'Add a folder to favorites');
  String get browserRemoveFavoriteTooltip =>
      _t('Убрать из избранного', 'Remove from favorites');
  String get browserAddFavoriteDialog => _t('Добавить в избранное', 'Add to favorites');

  String get browserPlaceHome => _t('Домашняя', 'Home');
  String get browserPlaceVideos => _t('Видео', 'Videos');
  String get browserPlaceOutput => _t('Готовые файлы', 'Output files');
  String get browserPlaceYouTube => _t('YouTube', 'YouTube');

  // ---- YouTube / Shorts sources ---------------------------------------------

  String get youtubeTabTitle => _t('YouTube / Shorts', 'YouTube / Shorts');
  String get youtubeTabHint => _t(
        'Вставьте ссылку на видео или Shorts. Ctrl+V работает в любом месте окна, ссылку также можно перетащить в окно.',
        'Paste a video or Shorts link. Ctrl+V works anywhere in the window, and a link can also be dragged into the window.',
      );
  String get youtubeTabHintMobile => _t(
    'Вставьте ссылку на видео или Shorts и нажмите «Проверить». Скачанные файлы хранятся внутри приложения.',
    'Paste a video or Shorts link and tap Check. Downloaded files are stored inside the app.',
  );
  String get youtubeLibraryHintMobile => _t(
    'Нажмите, чтобы выбрать; затем нажмите «Сжать».',
    'Tap to select, then tap Compress.',
  );
  String get youtubeUrlHint => _t(
        'https://www.youtube.com/watch?v=… или https://youtube.com/shorts/…',
        'https://www.youtube.com/watch?v=… or https://youtube.com/shorts/…',
      );
  String get youtubeCheckButton => _t('Проверить', 'Check');
  String get youtubePasteButton => _t('Вставить', 'Paste');
  String get youtubeRangeLabel => _t('Участок:', 'Range:');
  String get youtubeRangeStartHint => _t('начало', 'start');
  String get youtubeRangeEndHint => _t('конец', 'end');
  String get youtubeRangeHint => _t(
        'Таймкоды диапазона в формате ЧЧ:ММ:СС',
        'Interval timecodes in HH:MM:SS format',
      );
  String get youtubeRangeInvalidTime => _t(
        'Неверное время: укажите Ч:ММ:СС или секунды (можно с дробной частью).',
        'Invalid time: use H:MM:SS or seconds (fractions allowed).',
      );
  String get youtubeRangeEndBeforeStart => _t(
        'Конец участка должен быть больше начала.',
        'Range end must be after its start.',
      );
  String get youtubeRangeOutOfBounds => _t(
        'Участок выходит за длительность видео.',
        'The range is outside the video duration.',
      );
  String youtubeLibraryRange(String range) => _t('фрагмент $range', 'clip $range');
  String get youtubeClipboardEmpty => _t(
        'В буфере обмена нет текста.',
        'There is no text in the clipboard.',
      );
  String get youtubeClipboardNotLink => _t(
        'В буфере обмена нет ссылки YouTube.',
        'The clipboard does not contain a YouTube link.',
      );
  String get youtubeRetry => _t('Повторить', 'Retry');
  String get youtubeErrorTitle => _t('Не удалось получить данные', 'Could not fetch details');
  String get youtubeCookiesHint => _t(
        'Если YouTube просит подтвердить, что вы не бот, или требует вход по возрасту, укажите путь к cookies.txt в config.json → youtubeCookiesFile и нажмите «Повторить».',
        'If YouTube asks you to confirm you are not a bot or requires an age-restricted sign-in, set a cookies.txt path in config.json → youtubeCookiesFile and click "Retry".',
      );
  String get youtubeMissingTitle => _t('yt-dlp не найден', 'yt-dlp not found');
  String youtubeMissingBody(String configured) => _t(
        'Для YouTube и Shorts нужен yt-dlp. Положите yt-dlp.exe рядом с VideoCompressor.exe, добавьте его в PATH или укажите путь в config.json → ytDlpPath (сейчас: «$configured»).',
        'YouTube and Shorts sources need yt-dlp. Put yt-dlp.exe next to VideoCompressor.exe, add it to PATH, or set config.json → ytDlpPath (currently "$configured").',
      );
  String get youtubeDownloadTool => _t('Скачать yt-dlp', 'Download yt-dlp');
  String get youtubeRecheckTool => _t('Проверить снова', 'Check again');
  String get youtubeLoadingInfo => _t('Получение метаданных…', 'Fetching metadata…');
  String youtubeAttemptStatus(int attempt, int total, String label) => _t(
        'Попытка $attempt из $total ($label)…',
        'Attempt $attempt of $total ($label)…',
      );
  String get youtubeSourceTitle => _t('Источник для скачивания', 'Download source');
  String get youtubeQualityLabel => _t('Потолок источника', 'Source ceiling');
  String youtubeQualityFollowMain(String value) =>
      _t('Как сверху ($value)', 'Same as top ($value)');
  String get youtubeQualityTooltip => _t(
        'Потолок качества скачиваемого источника. «Как сверху» каждый раз берёт значение из верхней настройки «Потолок»; изменение здесь не меняет верхнюю настройку.',
        'Quality ceiling for the downloaded source. "Same as top" follows the top Ceiling setting each time; changing it here does not modify the top setting.',
      );
  String get youtubeAvailableFormats => _t('Доступные форматы', 'Available formats');
  String youtubeAudioUpTo(int kbps) => _t('аудио до $kbps кбит/с', 'audio up to $kbps kbps');
  String get youtubeAvailableFormatsEmpty =>
      _t('список форматов недоступен', 'format list unavailable');
  String get youtubePredictedTitle => _t('После сжатия (прогноз)', 'After compression (estimate)');
  String youtubePredictionLine(
    String resolution,
    String duration,
    String video,
    String audio,
    String limit,
  ) =>
      _t(
        '$resolution · $duration · видео ~$video, звук $audio · лимит $limit',
        '$resolution · $duration · video ~$video, audio $audio · limit $limit',
      );
  String get youtubePredictedFits => _t(
        'Исходник уже не больше лимита — сжатие не потребуется.',
        'The source already fits the limit — no re-encode needed.',
      );
  String get youtubePredictedUnavailable => _t(
        'Не удалось построить прогноз сжатия для этого видео.',
        'Could not build a compression estimate for this video.',
      );
  String get youtubeDownloadButton => _t('Скачать и подготовить', 'Download and prepare');
  String get youtubeDownloadingTitle => _t('Скачивание…', 'Downloading…');
  String get youtubeMerging => _t('Объединение видео и звука…', 'Merging video and audio…');
  String youtubeDownloadStats(String bytes, String percent) =>
      _t('$bytes · $percent', '$bytes · $percent');
  String youtubeDownloadSpeedEta(String speed, String eta) =>
      _t('$speed · осталось $eta', '$speed · ETA $eta');
  String get youtubeCancel => _t('Отмена', 'Cancel');
  String get youtubeDownloadedReady =>
      _t('Файл скачан и выбран для сжатия', 'File downloaded and selected for compression');
  String get youtubeDownloadedSaved => _t('Видео скачано', 'Video downloaded');
  String get youtubeUnknownAudioTrack => _t('дорожка без названия', 'unnamed track');
  String get youtubeAudioTrackLabel => _t('Озвучка', 'Audio track');
  String get youtubeTabLink => _t('Ссылка', 'Link');
  String youtubeTabLibraryCount(int count) => _t('Скачанные ($count)', 'Downloaded ($count)');
  String get youtubeLibraryHint => _t(
        'Клик — выбрать, двойной клик или «Сжать» — сжать сразу.',
        'Click to select; double-click or "Compress" to encode right away.',
      );
  String get youtubeLibraryEmpty => _t(
        'Скачанных видео пока нет. Вставьте ссылку во вкладке «Ссылка» — после скачивания ролик появится здесь.',
        'No downloaded videos yet. Paste a link in the "Link" tab — downloaded videos appear here.',
      );
  String get youtubeLibraryCompress => _t('Сжать', 'Compress');
  String get youtubeLibraryDelete => _t('Удалить скачанное', 'Delete download');
  String get youtubeLibraryOpenFolder => _t('Папка загрузок', 'Downloads folder');
  String get youtubeUseDownloaded => _t('Выбрать скачанное', 'Select downloaded file');
  String get youtubeOpenPageButton => _t('Открыть на YouTube', 'Open on YouTube');
  String get youtubeInvalidLink => _t(
        'Не похоже на ссылку YouTube. Поддерживаются watch, youtu.be, Shorts, live и embed.',
        'That does not look like a YouTube link. watch, youtu.be, Shorts, live and embed links are supported.',
      );
  String get youtubeInvalidMetadata =>
      _t('yt-dlp вернул данные без информации о видео.', 'yt-dlp returned no video metadata.');
  String get youtubeNoVideoInfo => _t(
        'yt-dlp не нашёл видеодорожку или длительность ролика.',
        'yt-dlp found no video stream or duration.',
      );
  String get youtubeLiveUnsupported => _t(
        'Прямые эфиры и премьеры пока не поддерживаются.',
        'Live streams and premieres are not supported yet.',
      );
  String get youtubeRequestTimedOut => _t(
        'YouTube не ответил вовремя.',
        'YouTube did not respond in time.',
      );
  String get youtubeBadMetadata => _t(
        'Не удалось разобрать ответ yt-dlp',
        'Could not parse yt-dlp output',
      );
  String get youtubeUnknownError => _t('неизвестная ошибка', 'unknown error');
  String youtubeFetchFailed(String detail) =>
      _t('Не удалось получить данные YouTube: $detail', 'Could not fetch YouTube metadata: $detail');
  String get youtubeDownloadCancelled => _t('Скачивание отменено.', 'Download cancelled.');
  String get youtubeDownloadNoFile => _t(
        'yt-dlp завершился без файла.',
        'yt-dlp finished without a file.',
      );
  String youtubeDownloadFailed(String detail) =>
      _t('Не удалось скачать видео: $detail', 'Could not download the video: $detail');
  String get ytDlpNotFoundError => _t(
        'yt-dlp не найден. Установите его или положите yt-dlp.exe рядом с программой, либо укажите путь в config.json → ytDlpPath.',
        'yt-dlp was not found. Install it, place yt-dlp.exe next to the app, or set config.json → ytDlpPath.',
      );
  String get youtubeFfmpegRequired => _t(
        'Для склейки видео и звука после скачивания нужен FFmpeg.',
        'FFmpeg is required to merge the downloaded video and audio.',
      );

  String get browserBackTooltip => _t('Назад', 'Back');
  String get browserForwardTooltip => _t('Вперёд', 'Forward');
  String get browserUpTooltip =>
      _t('На уровень выше (Backspace / Alt+←)', 'Up one level (Backspace / Alt+←)');
  String get browserRefreshTooltip => _t('Обновить папку (F5)', 'Refresh folder (F5)');
  String get browserCopyPathTooltip => _t('Копировать путь', 'Copy path');
  String get browserOpenInFileManagerTooltip =>
      _t('Открыть в системном файловом менеджере', 'Open in system file manager');
  String get openFolderFailedPrefix => _t(
        'Не удалось открыть папку в файловом менеджере',
        'Could not open the folder in the file manager',
      );
  String get browserPathCopied =>
      _t('Путь скопирован в буфер обмена', 'Path copied to clipboard');
  String get browserOpenInPlayerTooltip =>
      _t('Двойной клик — открыть в системном плеере', 'Double-click to open in system player');
  String get openPlayerFailedPrefix =>
      _t('Не удалось открыть видео в плеере', 'Could not open the video in the player');

  String get windowMinimize => _t('Свернуть', 'Minimize');
  String get windowMaximize => _t('Развернуть', 'Maximize');
  String get windowRestore => _t('Восстановить', 'Restore');
  String get windowCloseToTray => _t('Скрыть в трей', 'Hide to tray');

  String get browserComputer => _t('Компьютер', 'Computer');
  String browserDriveLabel(String letter) => _t('Диск $letter', 'Drive $letter');
  String get browserRootLabel => _t('Корень /', 'Root /');
  String browserVolumeLabel(String root) => _t('Том $root', 'Volume $root');

  String get browserReadingFolder => _t('Чтение папки…', 'Reading folder…');
  String get browserFolderUnavailable => _t('Папка недоступна', 'Folder unavailable');
  String get browserOpenFolderFailedTitle => _t('Не удалось открыть папку', 'Could not open the folder');
  String get browserUpOneLevel => _t('На уровень выше', 'Up one level');
  String get browserHomeButton => _t('Домашняя', 'Home');
  String get browserVideosFolderButton => _t('Папка «Видео»', 'Videos folder');
  String get browserRetry => _t('Повторить', 'Retry');

  String get browserNoVideosTitle => _t('В этой папке нет видео', 'No videos in this folder');
  String get browserNoVideosMessage => _t(
        'Сейчас включён фильтр «Видео». Снимите его, чтобы увидеть все файлы и папки.',
        'The "Videos" filter is on. Turn it off to see all files and folders.',
      );
  String get browserShowAllFiles => _t('Показать все файлы', 'Show all files');

  String get browserDisksNotFoundTitle => _t('Диски не найдены', 'No drives found');
  String get browserFolderEmptyTitle => _t('Папка пуста', 'Folder is empty');
  String get browserDisksUnavailable => _t(
        'Не удалось получить список логических дисков.',
        'Could not get the list of drives.',
      );

  String browserFolderEmptyMessage({required bool hasFavorites}) => _t(
        'В этой папке нет файлов и вложенных папок. Выберите другой раздел слева, поднимитесь выше'
            '${hasFavorites ? ' или откройте избранную папку' : ''}.',
        'This folder has no files or subfolders. Pick another section on the left, go up'
            '${hasFavorites ? ' or open a favorite folder' : ''}.',
      );
  String browserFolderEmptyMessageMobile({required bool hasFavorites}) => _t(
        'В этой папке нет файлов и вложенных папок. Поднимитесь выше или выберите другую папку сверху'
            '${hasFavorites ? ' — например, из избранного' : ''}.',
        'This folder has no files or subfolders. Go up or pick another folder above'
            '${hasFavorites ? ' — for example, from favorites' : ''}.',
      );

  String get browserColName => _t('ИМЯ', 'NAME');
  String get browserColSize => _t('РАЗМЕР', 'SIZE');
  String get browserColModified => _t('ИЗМЕНЁН', 'MODIFIED');
  String get browserTagDrive => _t('диск', 'drive');
  String get browserMetaDrive => _t('Логический диск', 'Drive');
  String get browserMetaFolder => _t('Папка', 'Folder');

  String get browserExternalFileTitle =>
      _t('ВЫБРАН ФАЙЛ ВНЕ ТЕКУЩЕЙ ПАПКИ', 'FILE SELECTED OUTSIDE THE CURRENT FOLDER');
  String get browserGoToFolder => _t('Перейти в папку', 'Go to folder');
  String get browserGoToFolderTooltip => _t(
        'Открыть в проводнике папку, где лежит выбранный файл',
        'Open the folder containing the selected file in the file manager',
      );
  String get browserClearSelectionTooltip => _t('Сбросить выбор', 'Clear selection');

  String get browserFilterVideos => _t('Видео', 'Videos');
  String get browserFilterOnTooltip => _t(
        'Показаны только папки и видео — нажмите, чтобы показать все файлы',
        'Showing folders and videos only — click to show all files',
      );
  String get browserFilterOffTooltip =>
      _t('Показывать только папки и видео', 'Show folders and videos only');

  String get browserViewList => _t('Список', 'List');
  String get browserViewGrid => _t('Плитка', 'Tiles');

  String browserStatusBarText({
    required int videos,
    required int other,
    required int folders,
    required bool onlyVideos,
  }) {
    if (isRu) {
      return '$videos видео · '
          '$other ${_ruPlural(other, 'другой файл', 'других файла', 'других файлов')} · '
          '$folders ${_ruPlural(folders, 'папка', 'папки', 'папок')}'
          '${onlyVideos ? ' · показаны только папки и видео' : ''}';
    }
    final videoWord = videos == 1 ? 'video' : 'videos';
    final otherWord = other == 1 ? 'other file' : 'other files';
    final folderWord = folders == 1 ? 'folder' : 'folders';
    return '$videos $videoWord · $other $otherWord · $folders $folderWord'
        '${onlyVideos ? ' · showing folders and videos only' : ''}';
  }

  String browserMobileStatus(int videos, int folders) => isRu
      ? '$videos ${_ruPlural(videos, 'видео', 'видео', 'видео')} · $folders ${_ruPlural(folders, 'папка', 'папки', 'папок')}'
      : '$videos ${videos == 1 ? 'video' : 'videos'} · $folders ${folders == 1 ? 'folder' : 'folders'}';

  String browserDisksCount(int count) => isRu
      ? '$count ${_ruPlural(count, 'диск', 'диска', 'дисков')}'
      : '$count ${count == 1 ? 'disk' : 'disks'}';

  String browserModeHint({required bool gridView}) => gridView
      ? _t(
          'Плитка · двойной клик — открыть папку или сжать видео',
          'Tiles · double-click to open a folder or compress a video',
        )
      : _t(
          'Список · двойной клик — открыть папку или сжать видео',
          'List · double-click to open a folder or compress a video',
        );

  // ---- Clip8 page: dialogs, header, settings --------------------------------

  String get videoTypeGroup => _t('Видео', 'Video');
  String get selectButton => _t('Выбрать', 'Select');
  String fileDialogFailed(Object error) => _t(
        'Не удалось открыть диалог выбора файла: $error',
        'Could not open the file picker: $error',
      );
  String get pickOutputFolderDialog => _t('Выбрать папку результатов', 'Select output folder');
  String pickFolderDialogFailed(Object error) => _t(
        'Не удалось открыть диалог выбора папки: $error',
        'Could not open the folder picker: $error',
      );

  String get dropBusySnack => _t(
        'Сейчас идёт сжатие — дождитесь завершения или отмените его (Esc), затем перетащите файл.',
        'Compression is in progress — wait for it to finish or cancel it (Esc), then drop the file again.',
      );
  String droppedSelected(String name, {required bool fromCurrentFolder}) => fromCurrentFolder
      ? _t('Выбран файл «$name»', 'Selected "$name"')
      : _t(
          'Выбран файл «$name» из другой папки — можно сразу нажимать «Сжать»',
          'Selected "$name" from another folder — you can press Compress right away',
        );
  String droppedSelectFailed(String name) =>
      _t('Не удалось выбрать файл «$name».', 'Could not select "$name".');
  String dropUnsupported(String name) => _t(
        '«$name» не поддерживается. Перетащите видеофайл: mp4, mov, mkv, webm, avi и т.п.',
        '"$name" is not supported. Drop a video file: mp4, mov, mkv, webm, avi, etc.',
      );
  String get dropUnrecognized =>
      _t('Не удалось распознать перетаскиваемый объект.', 'Could not recognize the dropped item.');
  String get backToFileSelectionSemantics =>
      _t('Вернуться к выбору файла', 'Return to file selection');

  String get hotkeyChipTooltipRegistered => _t(
        'Глобальная горячая клавиша: открывает VideoCompressor поверх любого окна. '
            'Повторное нажатие, когда окно VideoCompressor в фокусе, прячет его обратно в трей. '
            'Нажмите, чтобы изменить сочетание.',
        'Global hotkey: brings VideoCompressor to the front from any window. '
            'Pressing it again while VideoCompressor is focused hides it back to the tray. '
            'Click to change the shortcut.',
      );
  String get hotkeyChipTooltipUnregistered => _t(
        'Горячая клавиша не зарегистрирована (вероятно, занята другой программой). '
            'Нажмите, чтобы выбрать другое сочетание, или открывайте VideoCompressor из трея.',
        'The hotkey is not registered (another program is probably using it). '
            'Click to choose another shortcut, or open VideoCompressor from the tray.',
      );
  String get headerSubtitle =>
      _t('ЛОКАЛЬНЫЙ КОМПРЕССОР ВИДЕО ДЛЯ DISCORD', 'LOCAL VIDEO COMPRESSOR FOR DISCORD');

  String outputFolderTooltip(String folder) => _t(
        '$folder\nНажмите, чтобы выбрать папку для готовых файлов',
        '$folder\nClick to choose the folder for finished files',
      );
  String get outputFolderLabel => _t('ПАПКА РЕЗУЛЬТАТОВ', 'OUTPUT FOLDER');
  String get fileButton => _t('Файл', 'File');
  String get fileButtonTooltip => _t(
        'Выбрать конкретный видеофайл через системный диалог (Ctrl+O)',
        'Pick a specific video file with the system dialog (Ctrl+O)',
      );

  String get limitLabel => _t('Лимит', 'Limit');
  String get limitTooltip => _t(
        'Лимит размера файла для Discord. По умолчанию 20 МБ (лимит сервера без бустов); доступны '
            '8, 10, 12, 20, 25, 50 и 100 МБ, а также пункт «Другой размер…». Выбор запоминается между запусками. '
            'Сжатие всегда целится чуть ниже лимита.',
        'File size limit for Discord. Default is 20 MB (the limit for a server without boosts); available: '
            '8, 10, 12, 20, 25, 50 and 100 MB, plus "Custom size…". The choice is remembered between launches. '
            'Compression always targets slightly below the limit.',
      );
  String get customSizeOption => _t('Другой размер…', 'Custom size…');
  String get enterNumberError =>
      _t('Введите число, например 45 или 49,5.', 'Enter a number, for example 45 or 49.5.');
  String get rangeError =>
      _t('Допустимый диапазон: от 0,5 до 2000 МБ.', 'Allowed range: 0.5 to 2000 MB.');
  String get customSizeTitle => _t('Другой размер файла', 'Custom file size');
  String get customSizeHelp => _t(
        'Лимит в мегабайтах: 1 МБ = 1 000 000 байт, шаг — 0,1 МБ. '
            'Готовый файл гарантированно не превысит это значение (кодирование целится примерно в 96,5% лимита).',
        'Limit in megabytes: 1 MB = 1,000,000 bytes, step 0.1 MB. '
            'The finished file is guaranteed not to exceed this value (encoding targets about 96.5% of the limit).',
      );
  String get customSizeHint => _t('49,5', '49.5');

  String get ceilingLabel => _t('Потолок', 'Ceiling');
  String get ceilingTooltip => _t(
        'Потолок разрешения результата. VideoCompressor не апскейлит: если исходник меньше, он останется как есть. '
            'Потолок ограничивает высоту при любом соотношении сторон (16:9, 4:3, 9:16, 21:9 и т.д.) — пропорции сохраняются. '
            'Меньший потолок даёт более чистую картинку в пределах того же лимита.',
        'Maximum resolution of the result. VideoCompressor never upscales: if the source is smaller, it stays as it is. '
            'The ceiling caps the height for any aspect ratio (16:9, 4:3, 9:16, 21:9, etc.) and proportions are preserved. '
            'A lower ceiling gives a cleaner picture within the same limit.',
      );

  String get audioLabel => _t('Звук', 'Audio');
  String get audioAutoOption => _t('Авто', 'Auto');
  String get audioSourceOption => _t('Как в оригинале', 'Same as source');
  String get audioTooltip => _t(
        'Качество звука. «Авто» — баланс: на длинных и тесных роликах битрейт звука снижается автоматически (до 48–96 кбит/с). '
            'Фиксированные значения (64–256 кбит/с) резервируют выбранный битрейт под звук и уменьшают битрейт видео. '
            '«Как в оригинале» — min(битрейт звука исходника, 320 кбит/с). '
            'Значения выше битрейта исходника ограничиваются исходником: в расчёте и плане используется фактический битрейт.',
        'Audio quality. "Auto" balances: on long or tight clips the audio bitrate is reduced automatically (down to 48–96 kbps). '
            'Fixed values (64–256 kbps) reserve the chosen bitrate for audio and reduce the video bitrate. '
            '"Same as source" = min(source audio bitrate, 320 kbps). '
            'Values above the source bitrate are capped to the source: the plan uses the effective bitrate.',
      );
  String audioCappedBySource(int requested, int source, int effective) => _t(
        'В оригинале звук $source кбит/с — выше не будет: запрошено $requested, в расчёт взято $effective кбит/с.',
        'Source audio is $source kbps — no higher than the source: requested $requested, using $effective kbps in the plan.',
      );
  String audioOptionAboveSource(String selectedLabel, int sourceKbps) => _t(
        '$selectedLabel (ориг. $sourceKbps кбит/с)',
        '$selectedLabel (source $sourceKbps kbps)',
      );
  String audioSourceBitrate(int kbps) => _t(
        'Битрейт звука в исходнике: $kbps кбит/с.',
        'Source audio bitrate: $kbps kbps.',
      );
  String audioTooHighForLimit(String audio, String limit) => _t(
        'Звук $audio не помещается в лимит $limit: не остаётся места под видео. '
            'Увеличьте лимит или выберите звук ниже.',
        'Audio $audio does not fit into the $limit limit: no room is left for video. '
            'Increase the limit or choose a lower audio bitrate.',
      );
  String videoShareLabel(int percent) => _t('видео $percent%', 'video $percent%');
  String audioShareLabel(int percent) => _t('звук $percent%', 'audio $percent%');
  String bitrateSplitTooltip(String video, String audio, int videoPct, int audioPct) => _t(
        'Бюджет битрейта: видео ~$video ($videoPct%) · звук $audio ($audioPct%)',
        'Bitrate budget: video ~$video ($videoPct%) · audio $audio ($audioPct%)',
      );
  String audioBudgetWarning(int audioPct) => _t(
        'Звук забирает $audioPct% битрейта — видео может заметно потерять в качестве.',
        'Audio takes $audioPct% of the bitrate — video quality may drop noticeably.',
      );
  String get planFactSize => _t('РАЗМЕР', 'SIZE');
  String get planFactDuration => _t('ДЛИТЕЛЬНОСТЬ', 'DURATION');
  String get planFactResolution => _t('РАЗРЕШЕНИЕ', 'RESOLUTION');
  String get planFactVideo => _t('ВИДЕО', 'VIDEO');
  String get planFactAudio => _t('ЗВУК', 'AUDIO');
  String get audioNoTrackFact => _t('нет дорожки', 'no track');
  String audioSourceQualityLabel(int kbps) =>
      _t('звук $kbps кбит/с', 'audio $kbps kbps');
  String audioFactWithSource(int effective, int source) => _t(
        '$effective из $source кбит/с (оригинал)',
        '$effective of $source kbps (source)',
      );
  String audioFactSameAsSource(int kbps) => _t(
        '$kbps кбит/с (= оригинал)',
        '$kbps kbps (= source)',
      );

  // ---- Clip8 page: file details / status -----------------------------------

  String get noVideoSelectedHint => _t(
        'Видео не выбрано — кликните по видеофайлу в проводнике выше или нажмите «Файл».',
        'No video selected — click a video file in the browser above or press "File".',
      );
  String get fileStillWritingLine => _t(
        'Файл ещё дописывается — можно нажать «Сжать», VideoCompressor сам дождётся завершения рендера.',
        'The file is still being written — you can press "Compress"; VideoCompressor will wait for the render to finish.',
      );
  String get readingFileDetails => _t('Чтение параметров файла…', 'Reading file details…');
  String get detailsUnknown => _t('Параметры пока неизвестны.', 'Details are not available yet.');
  String get noCompressionNeededSuffix => _t('сжатие не требуется', 'no compression needed');
  String videoBitrate(int kbps) => _t('$kbps кбит/с видео', '$kbps kbps video');
  String audioBitrate(int kbps) => _t('$kbps аудио', '$kbps audio');
  String get kbpsUnit => _t('кбит/с', 'kbps');

  String get pillWriting => _t('ещё пишется — подожду', 'still writing — I will wait');
  String get pillWritingTooltip => _t(
        'Файл ещё пишется (рендерится). Нажмите «Сжать» (Enter) — VideoCompressor подождёт, пока рендер закончится, и только потом начнёт сжатие. Оригинал не изменяется.',
        'The file is still being written (rendered). Press "Compress" (Enter) — VideoCompressor will wait for the render to finish and only then start compressing. The original is not modified.',
      );
  String get pillUnavailable => _t('недоступно', 'unavailable');
  String get pillLimitUnsuitable => _t('лимит не подходит', 'does not fit the limit');
  String get pillCompressing => _t('сжимаю…', 'compressing…');
  String get pillDone => _t('готово', 'done');
  String get pillAlreadyFits => _t('уже ≤ лимита', 'already ≤ limit');
  String get pillChecking => _t('проверяю…', 'checking…');
  String get pillReady => _t('готов к сжатию', 'ready to compress');

  // ---- Clip8 page: action panel / waiting / encoding -----------------------

  String get copyToDiscordLabel =>
      _t('Скопировать файл', 'Copy file');
  String compressToLabel(String targetLabel) =>
      _t('Сжать до $targetLabel', 'Compress to $targetLabel');
  String get idleHintNoSelection => _t(
        'Выберите видео в проводнике выше или перетащите файл в окно.',
        'Select a video in the browser above or drag a file into the window.',
      );
  String idleHintFits(String targetLabel) => _t(
        'Файл уже не больше $targetLabel — сжатие не нужно. Enter скопирует оригинал в буфер для Discord.',
        'The file is already at most $targetLabel — no compression needed. Enter will copy the original to the clipboard for Discord.',
      );
  String get idleHintCompress => _t(
        'Enter — начать. Оригинал не изменяется; готовый файл автоматически попадёт в буфер обмена.',
        'Enter — start. The original is not modified; the finished file will be copied to the clipboard automatically.',
      );
  String saveToSubline(String folder) => _t('Сохраню в: $folder', 'Will be saved to: $folder');

  String get fileFallbackName => _t('файл', 'file');
  String get waitingStopping => _t('Останавливаю ожидание…', 'Stopping the wait…');
  String get waitingTitle => _t('Жду завершения рендера…', 'Waiting for the render to finish…');
  String waitingDescription(String name) => _t(
        '«$name» ещё записывается. Сжатие начнётся автоматически, как только файл перестанет меняться и рендер отпустит его.',
        '"$name" is still being written. Compression will start automatically as soon as the file stops changing and the renderer releases it.',
      );
  String waitingFor(String duration) => _t('жду $duration', 'waiting $duration');
  String get waitingFileOpenForWrite => _t('файл открыт на запись', 'file is open for writing');
  String waitingNotChanging(String duration) =>
      _t('не меняется $duration', 'unchanged for $duration');
  String get stoppingButton => _t('Останавливаю…', 'Stopping…');
  String get cancelEscButton => _t('Отмена (Esc)', 'Cancel (Esc)');

  String passTitle(int pass) => pass == 1
      ? _t('Проход 1 из 2 · анализ и сбор статистики', 'Pass 1 of 2 · analysis and statistics')
      : _t('Проход 2 из 2 · финальное кодирование', 'Pass 2 of 2 · final encoding');
  String get etaEstimating => _t('осталось — оцениваю…', 'time left — estimating…');
  String etaLeft(String duration) => _t('осталось ~$duration', 'about $duration left');
  String get speedUnknown => _t('скорость —', 'speed —');
  String speedValue(String value) => _t('скорость $value×', 'speed $value×');
  String attemptOf(int attempt, int total) =>
      _t('попытка $attempt из $total', 'attempt $attempt of $total');
  String elapsedTime(String duration) => _t('прошло $duration', 'elapsed $duration');
  String get stoppingFfmpegNote => _t(
        'Останавливаю FFmpeg и удаляю временные файлы…',
        'Stopping FFmpeg and deleting temporary files…',
      );

  // ---- Clip8 page: result / footer / overlays / hotkey dialog ---------------

  String get resultFitsTitle =>
      _t('Файл уже укладывается в лимит', 'The file already fits the limit');
  String resultDoneTitle(String size, int savedPercent) =>
      _t('Готово: $size  ·  −$savedPercent%', 'Done: $size  ·  −$savedPercent%');
  String resultFitsDetails(String outName, String size, String limitLabel) => _t(
        '$outName  ·  $size ≤ $limitLabel  ·  скопирую оригинал без изменений',
        '$outName  ·  $size ≤ $limitLabel  ·  the original will be copied unchanged',
      );
  String resultAttemptsSuffix(int attempts) =>
      _t('  ·  попыток: $attempts', '  ·  attempts: $attempts');
  String get resultCopyingClipboard =>
      _t('Копирую файл в буфер обмена…', 'Copying the file to the clipboard…');
  String get resultSavingFile =>
      _t('Сохраняю файл в папку результатов…', 'Saving the file to the output folder…');
  String get resultOpeningDiscord =>
      _t('Файл в буфере. Открываю Discord…', 'File is on the clipboard. Opening Discord…');
  String get resultDiscordOpenFailed => _t(
        'Файл уже в буфере, но открыть Discord автоматически не удалось. '
            'Откройте Discord вручную и нажмите Ctrl+V.',
        'The file is on the clipboard, but Discord could not be opened automatically. '
            'Open Discord manually and press Ctrl+V.',
      );
  String resultInClipboardWithError(String error) =>
      _t('Файл уже в буфере обмена. $error', 'The file is on the clipboard. $error');
  String get resultInClipboard => _t(
        'Файл уже в буфере обмена. Откройте Discord и нажмите Ctrl+V.',
        'The file is on the clipboard. Open Discord and press Ctrl+V.',
      );
  String resultClipboardFailed(String errorPart) => _t(
        'Не удалось положить файл в буфер обмена$errorPart. '
            'Нажмите «Скопировать файл» ещё раз или перетащите файл из папки вручную.',
        'Could not put the file on the clipboard$errorPart. '
            'Click "Copy file" again or drag the file from the folder manually.',
      );
  String get openingDiscordButton => _t('Открываю Discord…', 'Opening Discord…');
  String get copyingButton => _t('Копирую…', 'Copying…');
  String get copyAndOpenDiscord => _t('Скопировать и открыть Discord', 'Copy and open Discord');
  String get copyFile => _t('Скопировать файл', 'Copy file');
  String get copySourceTooltip => _t(
        'Скопировать исходный файл в буфер обмена (без сжатия)',
        'Copy the original file to the clipboard (without compression)',
      );
  String get sourceClipboardCopied => _t(
        'Исходный файл скопирован в буфер обмена. Вставьте его в Discord или другое приложение.',
        'Original file copied to the clipboard. Paste it into Discord or another app.',
      );
  String get sourceClipboardFailed => _t(
        'Не удалось скопировать файл в буфер обмена.',
        'Could not copy the file to the clipboard.',
      );
  String get copyFileTooltip => _t(
        'Положить готовый файл в буфер обмена (потом Ctrl+V в Discord)',
        'Put the finished file on the clipboard (then Ctrl+V in Discord)',
      );
  String get resultSavedButton => _t('Сохранено', 'Saved');
  String get resultSaveButton => _t('Сохранить', 'Save');
  String get resultSavingButton => _t('Сохраняю…', 'Saving…');
  String resultSaveTooltip(String folder) => _t(
        'Сохранить готовый файл в папку результатов: $folder',
        'Save the finished file to the output folder: $folder',
      );
  String resultSaveFailed(String detail) =>
      _t('Не удалось сохранить файл: $detail', 'Could not save the file: $detail');
  String get resultFileMissing =>
      _t('Готовый файл больше не найден во временной папке.', 'The finished file is no longer in the temp folder.');
  String get showInFolder => _t('Показать в папке', 'Show in folder');
  String get nextFile => _t('Ещё файл', 'Next file');
  String get nextFileTooltip =>
      _t('Вернуться к проводнику и выбрать следующий файл', 'Return to the browser and pick the next file');

  String get footerLeft => 'v$kAppVersion';
  String get footerRight => _t(
        'Enter — действие  ·  F5 — обновить  ·  Ctrl+O — файл  ·  Esc — в трей',
        'Enter — action  ·  F5 — refresh  ·  Ctrl+O — file  ·  Esc — to tray',
      );

  String get dropOverlayBusyTitle => _t('СЕЙЧАС ИДЁТ СЖАТИЕ', 'COMPRESSION IN PROGRESS');
  String get dropOverlayTitle => _t('ОТПУСТИТЕ ВИДЕО', 'DROP THE VIDEO');
  String get dropOverlayBusyBody => _t(
        'Дождитесь завершения текущего сжатия или отмените его (Esc), затем перетащите файл ещё раз.',
        'Wait for the current compression to finish or cancel it (Esc), then drop the file again.',
      );
  String get dropOverlayBody => _t(
        'Файл будет выбран для сжатия, даже если он лежит в другой папке. Переходить в его директорию не нужно.',
        'The file will be selected for compression even if it is in another folder. There is no need to navigate to its directory.',
      );

  String get hotkeyDialogUnsupportedKey => _t(
        'Эта клавиша пока не поддерживается. Используйте буквы, цифры, Numpad, F1–F12, Space, Enter, стрелки или навигационные клавиши.',
        'This key is not supported yet. Use letters, digits, Numpad, F1–F12, Space, Enter, arrows or navigation keys.',
      );
  String get hotkeyDialogNeedModifier =>
      _t('Добавьте хотя бы один модификатор: Ctrl, Alt, Shift или Win.', 'Add at least one modifier: Ctrl, Alt, Shift or Win.');
  String get hotkeyDialogUnsupportedCombo =>
      _t('Это сочетание не поддерживается. Попробуйте другое.', 'This key combination is not supported. Try another one.');
  String get hotkeyDialogTitle => _t('Глобальная горячая клавиша', 'Global hotkey');
  String get hotkeyDialogDescription => _t(
        'Нажмите новое сочетание клавиш. Старая клавиша временно отключена, пока открыт этот диалог.',
        'Press the new key combination. The old hotkey is temporarily disabled while this dialog is open.',
      );
  String get hotkeyDialogNewComboLabel => _t('НОВОЕ СОЧЕТАНИЕ', 'NEW SHORTCUT');
  String get hotkeyDialogPressCombo => _t('Нажмите сочетание клавиш…', 'Press a key combination…');
  String get hotkeyDialogExample => _t(
        'Например: Alt + Numpad 7, Ctrl + Alt + V или Ctrl + Shift + F9. '
            'Нужен хотя бы один модификатор: Ctrl, Alt, Shift или Win.',
        'For example: Alt + Numpad 7, Ctrl + Alt + V or Ctrl + Shift + F9. '
            'At least one modifier is required: Ctrl, Alt, Shift or Win.',
      );
  String get hotkeyDialogReset => _t('Сбросить на Alt+Numpad7', 'Reset to Alt+Numpad7');

  // ---- Edit mode (trim timeline + crop) ------------------------------------

  String get editButton => _t('Редактировать', 'Edit');
  String get editButtonModified => _t('Редактировать (изменено)', 'Edit (modified)');
  String get editButtonTooltip => _t(
        'Обрезать участок и кадр перед сжатием',
        'Trim a segment and crop the frame before compressing',
      );
  String get editBackToCompress => _t('К сжатию', 'Back to compress');
  String get editModeTitle => _t('Редактирование', 'Editing');
  String get editResetFile => _t('Сбросить правку файла', 'Reset file edits');
  String editResetAllCount(int count) =>
      _t('Сбросить правки всех файлов ($count)', 'Reset edits in all files ($count)');
  String get editResetAllButton =>
      _t('Сбросить правки всех файлов', 'Reset edits in all files');
  String get editEditsSessionHint => _t(
        'Правки действуют до закрытия программы и не меняют оригинал.',
        'Edits last until the app is closed and never change the original.',
      );
  String get editCropTitle => _t('Обрезка кадра', 'Crop frame');
  String get editAspectLabel => _t('Соотношение сторон', 'Aspect ratio');
  String get editAspectOriginal => _t('Как в оригинале', 'Original');
  String get editAspectFree => _t('Свободно', 'Free');
  String get editCropReset => _t('Сбросить обрезку', 'Reset crop');
  String get editCropZoomLabel => _t('Масштаб', 'Zoom');
  String get editCropZoomReset => _t('Сбросить вид', 'Reset view');
  String get editCropHint => _t(
        'Тяните рамку, чтобы двигать, углы или стороны — чтобы менять размер. Колесо мыши над кадром — масштаб, средняя или правая кнопка мыши — сдвиг вида.',
        'Drag the rectangle to move it; drag its corners or edges to resize. Mouse wheel over the frame zooms the view; middle or right mouse button drags it.',
      );
  String get editCropHintMobile => _t(
        'Тяните рамку, чтобы двигать, углы или стороны — чтобы менять размер. Двумя пальцами по превью — масштаб и сдвиг вида.',
        'Drag the rectangle to move it; drag its corners or edges to resize. Pinch with two fingers over the preview to zoom and pan.',
      );
  String editCropSummary(String value) => _t('Кадр: $value', 'Frame: $value');
  String get editCanvasToggle =>
      _t('Холст с фоном', 'Canvas with background');
  String get editCanvasToggleHint => _t(
        'Разрешить рамке выходить за края видео и заполнять пустое место',
        'Allow the frame to extend past the video edges and fill the empty space',
      );
  String get editCanvasFitVideo => _t('Вписать видео', 'Fit video');
  String get editCanvasFillFrame => _t('Заполнить кадр', 'Fill frame');
  String get editCanvasVideoScale =>
      _t('Масштаб видео в холсте', 'Video scale in canvas');
  String get editCanvasPositionLabel => _t('Положение видео', 'Video position');
  String get editViewZoomOut => _t('Отдалить вид', 'Zoom view out');
  String get editViewZoomIn => _t('Приблизить вид', 'Zoom view in');
  String get editSnapToggle => _t('Привязка', 'Snap');
  String get editSnapToggleTooltip => _t(
        'Привязывать края и центр рамки к краям и центру видео',
        'Snap frame edges and center to the video edges and center',
      );
  String get editAnchorTop => _t('Сверху', 'Top');
  String get editAnchorBottom => _t('Снизу', 'Bottom');
  String get editAnchorLeft => _t('Слева', 'Left');
  String get editAnchorRight => _t('Справа', 'Right');
  String get editAnchorCenter => _t('По центру', 'Center');
  String get editCanvasFillLabel =>
      _t('Фон пустого места', 'Empty-space fill');
  String get editCanvasFillSolid => _t('Цвет', 'Color');
  String get editCanvasFillGradient => _t('Градиент', 'Gradient');
  String get editCanvasFillBlur => _t('Размытие', 'Blur');
  String get editCanvasFillAmbient => _t('Средний цвет', 'Average color');
  String get editCanvasFillColor1 => _t('Цвет 1', 'Color 1');
  String get editCanvasFillColor2 => _t('Цвет 2', 'Color 2');
  String get editCanvasGradientDirection =>
      _t('Направление', 'Direction');
  String get editCanvasGradientVertical => _t('Вертикально', 'Vertical');
  String get editCanvasGradientHorizontal =>
      _t('Горизонтально', 'Horizontal');
  String get editCanvasGradientDiagonal => _t('Диагональ', 'Diagonal');
  String get editCanvasBlurStrength =>
      _t('Сила размытия', 'Blur strength');
  String get editCanvasBackgroundZoom =>
      _t('Масштаб фона', 'Background zoom');
  String get editCanvasAmbientHint => _t(
        'Фон заливается средним цветом текущего кадра видео и плавно меняется при воспроизведении.',
        'The background is filled with the average color of the current video frame and changes smoothly during playback.',
      );
  String get editCanvasDarken => _t('Затемнение', 'Darken');
  String get editCanvasSaturation => _t('Насыщенность', 'Saturation');
  String get editTabFrame => _t('Кадр', 'Frame');
  String get editTabFrameTooltip =>
      _t('Кадр, кроп и холст', 'Frame, crop and canvas');
  String get editTabAudio => _t('Аудио', 'Audio');
  String get editTabAudioTooltip =>
      _t('Звуковые дорожки', 'Audio tracks');
  String get editAudioTitle => _t('Звуковые дорожки', 'Audio tracks');
  String get editAudioNoTracks => _t(
        'В этом видео нет звуковых дорожек.',
        'This video has no audio tracks.',
      );
  String editAudioTrackTitle(int number) =>
      _t('Дорожка $number', 'Track $number');
  String get editAudioMuteOn => _t('Заглушить дорожку', 'Mute track');
  String get editAudioMuteOff => _t('Включить дорожку', 'Unmute track');
  String get editAudioSoloOn =>
      _t('Соло: только эта дорожка', 'Solo: only this track');
  String get editAudioSoloOff => _t('Снять соло', 'Unsolo track');
  String get editAudioGain => _t('Усиление', 'Gain');
  String get editAudioPeak => _t('Пик', 'Peak');
  String get editAudioPeakAnalyzing => _t('Анализ…', 'Analyzing…');
  String get editAudioPeakClipping => _t('перегрузка', 'clipping');
  String editAudioPeakTooltip(String source, String gain, String result) => _t(
        'Пик исходной дорожки (первые 45 с): $source. С усилением $gain: $result.',
        'Source track peak (first 45 s): $source. With gain $gain: $result.',
      );
  String get editAudioReset => _t('Сбросить звук', 'Reset audio');
  String editAudioMixSummary(int active, int total) =>
      _t('В миксе: $active из $total', 'In mix: $active of $total');
  String get editAudioHint => _t(
        'M — заглушить дорожку, S — оставить только эту. Включённые дорожки смешиваются в один звук при сжатии; gain задаётся в дБ.',
        'M mutes a track, S makes it the only audible one. Enabled tracks are mixed into one audio stream on compression; gain is in dB.',
      );
  String get editAudioPreviewHint => _t(
        'Предпросмотр играет дорожку, которую вы сейчас настраиваете (или первую включённую/соло), с её gain; в итоговый файл попадают все включённые дорожки.',
        'Preview plays the track you are adjusting (or the first audible/soloed track) with its gain; the output mixes all enabled tracks.',
      );
  String get editAudioDefaultHint => _t(
        'По умолчанию в экспорт идёт первая дорожка — остальные показаны заглушёнными.',
        'By default only the first track is exported — further tracks start muted.',
      );
  String get editSegmentStart => _t('Начало здесь', 'Start here');
  String get editSegmentEnd => _t('Конец здесь', 'End here');
  String get editGoSegmentStart =>
      _t('Перейти к началу участка', 'Go to segment start');
  String get editGoSegmentEnd =>
      _t('Перейти к концу участка', 'Go to segment end');
  String get editAbMode => _t('A-B', 'A-B');
  String get editAbModeTooltip => _t(
        'Режим A-B: воспроизведение остановится в конце участка',
        'A-B mode: playback stops at the end of the segment',
      );
  String get editPlay => _t('Воспроизвести', 'Play');
  String get editPause => _t('Пауза', 'Pause');
  String get editPlayTooltip =>
      _t('Воспроизведение со звуком (Пробел)', 'Playback with sound (Space)');
  String get editVolumeLabel => _t('Громкость', 'Volume');
  String get editVolumeTooltip => _t(
        'Громкость предпросмотра (сохраняется между запусками)',
        'Preview volume (remembered between launches)',
      );
  String get editPlaybackLoading =>
      _t('Запуск воспроизведения…', 'Starting playback…');
  String get editPlaybackBuffering => _t('Буферизация…', 'Buffering…');
  String get editSyncingPlayback =>
      _t('Синхронизация воспроизведения…', 'Syncing playback…');
  String get editPlaybackSynced =>
      _t('Воспроизведение синхронизировано', 'Playback in sync');
  String get editPlaybackEnded =>
      _t('Воспроизведение завершено', 'Playback finished');
  String get editZoomOut => _t('Отдалить таймлайн', 'Zoom timeline out');
  String get editZoomIn => _t('Приблизить таймлайн', 'Zoom timeline in');
  String get editZoomFit => _t('Весь таймлайн', 'Full timeline');
  String get editPrevFrame => _t('Предыдущий кадр', 'Previous frame');
  String get editNextFrame => _t('Следующий кадр', 'Next frame');
  String get editSyncingFrame => _t('Синхронизация кадра…', 'Syncing frame…');
  String get editFrameSynced =>
      _t('Кадр совпадает с плейхедом', 'Frame matches the playhead');
  String get editFrameUnavailable =>
      _t('Не удалось получить кадр', 'Could not extract frame');
  String editSegmentSummary(String value) => _t('Участок: $value', 'Segment: $value');
  String editDurationOfSource(String effective, String source) =>
      _t('$effective (из $source)', '$effective (of $source)');
  String get editTimelineHint => _t(
        'Клик или перетаскивание по линейке двигают плейхед; края участка можно тянуть. Колесо мыши — масштаб таймлайна, Shift+колесо — прокрутка. Пробел — воспроизведение, стрелки ←/→ и , . — шаг по кадрам.',
        'Click or drag the ruler to move the playhead; drag the segment edges to trim. Mouse wheel zooms the timeline, Shift+wheel scrolls. Space toggles playback; Left/Right arrows and , . step by frame.',
      );
  String get editTimelineHintMobile => _t(
        'Проведите по линейке, чтобы двигать плейхед; края участка можно тянуть. При увеличении таймлайн листается одним пальцем; двумя пальцами — масштаб; кнопки ◀ ▶ — шаг по кадрам.',
        'Drag the ruler to move the playhead; drag the segment edges to trim. When zoomed, drag the timeline body with one finger to pan; pinch with two fingers to zoom; ◀ ▶ buttons step by frame.',
      );

  // ---- Units, numbers, dates ------------------------------------------------

  String get unitGB => _t('ГБ', 'GB');
  String get unitMB => _t('МБ', 'MB');
  String get unitKB => _t('КБ', 'KB');
  String get unitB => _t('Б', 'B');
  String get unitMs => _t('мс', 'ms');
  String get unitSeconds => _t('с', 's');

  String decimal(num value, int digits) {
    final text = value.toStringAsFixed(digits);
    return isRu ? text.replaceAll('.', ',') : text;
  }

  // ---- Android / mobile UI ------------------------------------------------

  String get mobilePickVideo => _t('Выбрать видео', 'Choose video');
  String get mobileResultBack => _t('Назад', 'Back');
  String get mobileResultAction => _t('Продолжить', 'Continue');
  String get mobileResultReady => _t(
        'Файл готов. Отправьте его через «Поделиться» или сохраните в Pictures.',
        'File is ready. Send it via Share or save it to Pictures.',
      );
  String mobileResultFitsDetails(String outName, String size, String limitLabel) => _t(
        '$outName  ·  $size ≤ $limitLabel  ·  исходный файл не изменялся',
        '$outName  ·  $size ≤ $limitLabel  ·  source file is unchanged',
      );
  String get mobileIntroTitle => _t('Сжать видео под лимит', 'Compress a video to fit');
  String get mobileIntroBody => _t(
    'Выберите ролик из памяти телефона. Оригинал не изменится. Готовый файл можно отправить через «Поделиться» или сохранить в Pictures/VideoCompressor.',
    'Pick a video from your phone. The original is never changed. The result can be shared to another app or saved to Pictures/VideoCompressor.',
  );
  String get mobileFilesTab => _t('Файлы', 'Files');
  String get mobileYoutubeTab => _t('YouTube / Shorts', 'YouTube / Shorts');
  String get mobileStorageTitle => _t('Доступ к файлам', 'File access');
  String get mobileStorageBody => _t(
    'Чтобы просматривать видео на устройстве, разрешите приложению доступ ко всем файлам. Скачивание с YouTube, выбор отдельного файла и сохранение результата работают и без этого разрешения.',
    'To browse videos on this device, allow the app access to all files. YouTube downloads, picking a single file and saving the result work without this permission.',
  );
  String get mobileStorageGrant => _t('Разрешить доступ', 'Allow access');
  String get mobileStorageRequesting => _t('Открываем настройки…', 'Opening settings…');
  String get mobileStorageSingleFileHint =>
      _t('Или выберите один файл вручную:', 'Or pick a single file manually:');
  String get mobileStorageDenied => _t(
    'Доступ не предоставлен. Полный список файлов недоступен, но можно выбрать отдельный файл вручную.',
    'Access was not granted. The full file list is unavailable, but you can still pick a single file manually.',
  );
  String get mobilePickSingleFile => _t('Выбрать файл', 'Pick file');
  String get mobileSelectSourceHint => _t(
    'Выберите видео в списке или скачайте с YouTube.',
    'Select a video from the list or download one from YouTube.',
  );
  String get mobileAddFolder => _t('Добавить', 'Add');
  String get mobileManageFolders => _t('Изменить', 'Edit');
  String get mobileFavoriteFoldersTitle =>
      _t('Избранные папки', 'Favorite folders');
  String get mobileFavoriteFoldersHint => _t(
    'Нажмите на папку, чтобы открыть её. Корзина убирает папку из избранного.',
    'Tap a folder to open it. The trash icon removes it from favorites.',
  );
  String get mobilePinnedFolderHint => _t(
    'Нажмите, чтобы открыть. Долгое нажатие — управление избранными папками.',
    'Tap to open. Long press to manage favorite folders.',
  );
  String get favoriteRemoveTitle =>
      _t('Убрать из избранного?', 'Remove from favorites?');
  String get favoriteRemoveBody => _t(
    'Папка останется на устройстве. Её можно снова добавить кнопкой «Добавить».',
    'The folder stays on the device. You can pin it again with Add.',
  );
  String get favoriteRemoveConfirm => _t('Убрать', 'Remove');
  String get mobileYoutubeNav => _t('YouTube', 'YouTube');
  String get mobileSettingsTab => _t('Настройки', 'Settings');
  String get mobileSettingLimitHint =>
      _t('Целевой размер файла', 'Target file size');
  String get mobileSettingCeilingHint =>
      _t('Максимальное разрешение', 'Maximum resolution');
  String get mobileSettingAudioHint =>
      _t('Качество звука', 'Audio quality');
  String get mobileSettingsStorageTitle =>
      _t('Файлы и сохранение', 'Files and saving');
  String get mobileSettingsResultTitle =>
      _t('Сохранённый результат', 'Saved result');
  String get mobileSettingsResultHint => _t(
    'Pictures/VideoCompressor · кнопка «Сохранить в Pictures»',
    'Pictures/VideoCompressor · via "Save to Pictures"',
  );
  String get mobileSettingsYoutubeTitle => _t('YouTube / Shorts', 'YouTube / Shorts');
  String get mobileSettingsYoutubeHint => _t(
    'Загрузки хранятся внутри приложения и не требуют доступа к памяти.',
    'Downloads are stored inside the app and need no storage permission.',
  );
  String get mobileSettingsVersionTitle =>
      _t('Версия приложения', 'App version');
  String get mobileFolderPickerTitle => _t('Выберите папку', 'Choose a folder');
  String get mobileFolderPickerHint => _t(
    'Откройте нужную папку и нажмите «Закрепить».',
    'Open the folder you want and tap Pin.',
  );
  String get mobileFolderPickerUse => _t('Закрепить', 'Pin');
  String get mobileFolderPickerUp => _t('Наверх', 'Up');
  String get mobileFolderPickerEmpty => _t('Вложенных папок нет', 'No subfolders');
  String get mobileCameraFolder => _t('Камера', 'Camera');
  String get mobileDownloadsFolder => _t('Загрузки', 'Downloads');
  String get audioSourceCompact => _t('Источник', 'Source');
  String get mobilePinFolderNoAccess => _t(
    'Сначала разрешите доступ к файлам',
    'Allow file access first',
  );
  String get mobileNoFile => _t('Видео не выбрано', 'No video selected');
  String get mobileSourceTitle => _t('Исходное видео', 'Source video');
  String get mobileSettingsTitle => _t('Параметры сжатия', 'Compression settings');
  String get mobileShare => _t('Поделиться', 'Share');
  String get mobileSavePictures => _t('Сохранить в Pictures', 'Save to Pictures');
  String mobileSavedPictures(String location) =>
      _t('Сохранено: $location', 'Saved to $location');
  String get shareFailedPrefix =>
      _t('Не удалось открыть меню «Поделиться»', 'Could not open the share sheet');
  String get mobileChooseFileFailed =>
      _t('Не удалось выбрать видео', 'Could not pick the video');
  String get mobileNoEdits => _t('Без правок', 'No edits');

  String targetNumber(double mb) {
    final text = mb == mb.roundToDouble() ? mb.round().toString() : mb.toStringAsFixed(1);
    return isRu ? text.replaceAll('.', ',') : text;
  }

  static const List<String> _enMonths = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _two(int v) => v.toString().padLeft(2, '0');

  String todayComma(String time) => _t('сегодня, $time', 'today, $time');
  String yesterdayComma(String time) => _t('вчера, $time', 'yesterday, $time');
  String dayMonthComma(DateTime d, String time) =>
      isRu ? '${_two(d.day)}.${_two(d.month)}, $time' : '${_enMonths[d.month - 1]} ${d.day}, $time';
  String dayMonthYearComma(DateTime d, String time) => isRu
      ? '${_two(d.day)}.${_two(d.month)}.${d.year}, $time'
      : '${_enMonths[d.month - 1]} ${d.day}, ${d.year}, $time';

  String todayShort(String time) => _t('сегодня $time', 'today $time');
  String yesterdayShort(String time) => _t('вчера $time', 'yesterday $time');
  String dayMonthTime(DateTime d, String time) =>
      isRu ? '${_two(d.day)}.${_two(d.month)} $time' : '${_enMonths[d.month - 1]} ${d.day}, $time';
  String dayMonthYearShort(DateTime d) => isRu
      ? '${_two(d.day)}.${_two(d.month)}.${_two(d.year % 100)}'
      : '${_enMonths[d.month - 1]} ${d.day}, ${_two(d.year % 100)}';

  String _ruPlural(int n, String one, String few, String many) {
    final abs = n.abs();
    final mod10 = abs % 10;
    final mod100 = abs % 100;
    if (mod10 == 1 && mod100 != 11) return one;
    if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return few;
    return many;
  }
}
