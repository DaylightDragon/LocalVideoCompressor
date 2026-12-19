import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app_controller.dart';
import 'l10n.dart';
import 'ui/clip8_page.dart';
import 'ui/widgets.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

class Clip8App extends StatelessWidget {
  const Clip8App({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: ClipColors.accent,
      brightness: Brightness.light,
    ).copyWith(
      primary: ClipColors.accent,
      onPrimary: Colors.white,
      surface: ClipColors.card,
      onSurface: ClipColors.text,
    );

    return MaterialApp(
      title: 'VideoCompressor',
      locale: S.locale,
      supportedLocales: const [Locale('en'), Locale('ru')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      debugShowCheckedModeBanner: false,
      navigatorKey: appNavigatorKey,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        colorScheme: scheme,
        scaffoldBackgroundColor: ClipColors.bgTop,
        splashFactory: InkRipple.splashFactory,
        tooltipTheme: TooltipThemeData(
          waitDuration: const Duration(milliseconds: 450),
          decoration: BoxDecoration(
            color: const Color(0xFF1B202E),
            borderRadius: BorderRadius.circular(3),
            boxShadow: const [
              BoxShadow(color: Color(0x33101524), blurRadius: 8, offset: Offset(0, 3)),
            ],
          ),
          textStyle: const TextStyle(
            color: Colors.white,
            fontSize: 11.8,
            fontWeight: FontWeight.w500,
            height: 1.3,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        ),
        popupMenuTheme: PopupMenuThemeData(
          color: Colors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 8,
          shadowColor: const Color(0x33101524),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: const BorderSide(color: ClipColors.border),
          ),
          textStyle: const TextStyle(fontSize: 12.5, color: ClipColors.text, fontWeight: FontWeight.w500),
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          titleTextStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: ClipColors.text),
          contentTextStyle: const TextStyle(fontSize: 13, color: ClipColors.textSecondary, height: 1.4),
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          contentTextStyle: const TextStyle(fontSize: 12.5, color: Colors.white, fontWeight: FontWeight.w600),
        ),
      ),
      home: Clip8Page(controller: controller),
    );
  }
}
