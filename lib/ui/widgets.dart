import 'package:flutter/material.dart';

/// VideoCompressor palette: graphite + cold neutral grays with one restrained blue
/// accent. Flat surfaces, hairline borders, sharp 3–4 px corners.
class ClipColors {
  static const Color accent = Color(0xFF2F5BEA);
  static const Color accentDark = Color(0xFF1E3FA8);
  static const Color accentSoft = Color(0xFFEAF0FF);
  static const Color accentBorder = Color(0xFF9DB5F5);

  static const Color ink = Color(0xFF12151C);
  static const Color text = Color(0xFF1B1F2A);
  static const Color textSecondary = Color(0xFF4C5565);
  static const Color muted = Color(0xFF727B8D);
  static const Color faint = Color(0xFF9AA2B0);

  static const Color bgTop = Color(0xFFF1F2F4);
  static const Color bgBottom = Color(0xFFEAECEF);
  static const Color card = Color(0xFFFFFFFF);
  static const Color border = Color(0xFFD5DAE3);
  static const Color borderStrong = Color(0xFFBFC6D2);
  static const Color divider = Color(0xFFE3E6EC);
  static const Color field = Color(0xFFF2F4F7);
  static const Color hover = Color(0xFFF1F3F7);
  static const Color rowSelected = Color(0xFFE9EFFF);

  static const Color success = Color(0xFF16794A);
  static const Color successBg = Color(0xFFE9F4EE);
  static const Color successBorder = Color(0xFFB9D8C7);

  static const Color warning = Color(0xFF96580A);
  static const Color warningBg = Color(0xFFFFF4E0);
  static const Color warningBorder = Color(0xFFE6C98E);

  static const Color danger = Color(0xFFB42318);
  static const Color dangerBg = Color(0xFFFDEDEC);
  static const Color dangerBorder = Color(0xFFEBB9B5);

  static const Color headerStart = Color(0xFF141720);
  static const Color headerEnd = Color(0xFF1C212F);

  static const Color folder = Color(0xFFB98527);
  static const Color folderSoft = Color(0xFFF6EFE1);
  static const Color thumbBg = Color(0xFF12151D);
}

BoxDecoration cardDecoration({
  double radius = 4,
  Color color = ClipColors.card,
  bool elevated = true,
  bool border = true,
}) {
  return BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(radius),
    border: border ? Border.all(color: ClipColors.border) : null,
    boxShadow: elevated
        ? const [
            BoxShadow(
              color: Color(0x0A101828),
              blurRadius: 2,
              offset: Offset(0, 1),
            ),
          ]
        : null,
  );
}

/// Flat solid primary action button.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.height = 42,
    this.fontSize = 13.2,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.radius = 3,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;
  final double fontSize;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final foreground = enabled ? Colors.white : const Color(0xFF99A1AF);
    final radius = BorderRadius.circular(this.radius);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Material(
        color: enabled ? ClipColors.accent : const Color(0xFFE4E7ED),
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          hoverColor: Colors.white.withValues(alpha: 0.10),
          splashColor: Colors.white.withValues(alpha: 0.16),
          highlightColor: Colors.white.withValues(alpha: 0.06),
          child: SizedBox(
            height: height,
            child: Padding(
              padding: padding,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: fontSize + 4, color: foreground),
                    const SizedBox(width: 7),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: foreground,
                        fontSize: fontSize,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.1,
                        height: 1.1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Flat secondary button: white fill, hairline border, sharp corners.
class SecondaryButton extends StatelessWidget {
  const SecondaryButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.height = 34,
    this.fontSize = 12.6,
    this.iconSize = 15.5,
    this.horizontalPadding = 11,
    this.foreground,
    this.background,
    this.borderColor,
    this.tooltip,
    this.radius = 3,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;
  final double fontSize;
  final double iconSize;
  final double horizontalPadding;
  final Color? foreground;
  final Color? background;
  final Color? borderColor;
  final String? tooltip;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final fg = enabled ? (foreground ?? ClipColors.text) : const Color(0xFF9EA5B3);
    final radius = BorderRadius.circular(this.radius);
    final button = Material(
      color: enabled ? (background ?? Colors.white) : const Color(0xFFF2F3F6),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color: enabled ? (borderColor ?? ClipColors.border) : const Color(0xFFE3E6EC),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        hoverColor: const Color(0xFFF0F3F8),
        splashColor: ClipColors.accent.withValues(alpha: 0.08),
        child: SizedBox(
          height: height,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: iconSize, color: fg),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fg,
                      fontSize: fontSize,
                      fontWeight: FontWeight.w600,
                      height: 1.1,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, waitDuration: const Duration(milliseconds: 450), child: button);
  }
}

/// Square toolbar icon button with optional active state.
class IconAction extends StatelessWidget {
  const IconAction({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.active = false,
    this.size = 30,
    this.iconSize = 17,
    this.activeBackground = ClipColors.accent,
    this.activeForeground = Colors.white,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final bool active;
  final double size;
  final double iconSize;
  final Color activeBackground;
  final Color activeForeground;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final child = Material(
      color: active && enabled ? activeBackground : Colors.transparent,
      borderRadius: BorderRadius.circular(3),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        hoverColor: active ? Colors.white.withValues(alpha: 0.10) : const Color(0xFFE8EBF0),
        splashColor: ClipColors.accent.withValues(alpha: 0.10),
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(
            icon,
            size: iconSize,
            color: !enabled
                ? ClipColors.faint
                : (active ? activeForeground : ClipColors.textSecondary),
          ),
        ),
      ),
    );
    if (tooltip == null || tooltip!.isEmpty) return child;
    return Tooltip(message: tooltip!, waitDuration: const Duration(milliseconds: 450), child: child);
  }
}

/// Low-emphasis outlined icon button (used for optional actions such as
/// copying the original file without making them compete with primary ones).
class SubtleIconButton extends StatelessWidget {
  const SubtleIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 34,
    this.width,
    this.height,
    this.iconSize = 16,
    this.radius = 3,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final double? width;
  final double? height;
  final double iconSize;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final button = Semantics(
      button: true,
      enabled: enabled,
      label: tooltip,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(
            color: enabled ? ClipColors.border : ClipColors.divider,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          hoverColor: const Color(0xFFF0F3F8),
          splashColor: ClipColors.accent.withValues(alpha: 0.10),
          child: SizedBox(
            width: width ?? size,
            height: height ?? size,
            child: Icon(
              icon,
              size: iconSize,
              color: enabled ? ClipColors.textSecondary : ClipColors.faint,
            ),
          ),
        ),
      ),
    );
    if (tooltip == null || tooltip!.isEmpty) return button;
    return Tooltip(
      message: tooltip!,
      waitDuration: const Duration(milliseconds: 450),
      child: button,
    );
  }
}

/// Square-cornered status badge.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.text,
    required this.foreground,
    required this.background,
    this.border,
    this.icon,
    this.spinner = false,
    this.tooltip,
    this.fontSize = 10.8,
  });

  final String text;
  final Color foreground;
  final Color background;
  final Color? border;
  final IconData? icon;
  final bool spinner;
  final String? tooltip;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: border ?? background),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (spinner) ...[
            SizedBox(
              width: 9,
              height: 9,
              child: CircularProgressIndicator(strokeWidth: 1.7, color: foreground),
            ),
            const SizedBox(width: 5),
          ] else if (icon != null) ...[
            Icon(icon, size: fontSize + 2.5, color: foreground),
            const SizedBox(width: 5),
          ],
          Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: foreground,
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              height: 1.1,
              letterSpacing: 0.1,
            ),
          ),
        ],
      ),
    );
    if (tooltip == null) return content;
    return Tooltip(message: tooltip!, waitDuration: const Duration(milliseconds: 450), child: content);
  }
}

/// Small inline icon + text used for metadata rows.
class MetaItem extends StatelessWidget {
  const MetaItem({
    super.key,
    required this.icon,
    required this.text,
    this.color = ClipColors.textSecondary,
    this.iconSize = 13.5,
    this.fontSize = 11.8,
    this.bold = false,
  });

  final IconData icon;
  final String text;
  final Color color;
  final double iconSize;
  final double fontSize;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: iconSize, color: color),
        const SizedBox(width: 5),
        Text(
          text,
          style: TextStyle(
            color: color,
            fontSize: fontSize,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
            height: 1.15,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// Thin flat progress bar with implicit animation.
class ProgressBarFlat extends StatelessWidget {
  const ProgressBarFlat({
    super.key,
    required this.value,
    this.height = 8,
    this.trackColor = const Color(0xFFE1E5EC),
    this.color = ClipColors.accent,
  });

  final double value;
  final double height;
  final Color trackColor;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final target = value.isFinite ? value.clamp(0.0, 1.0).toDouble() : 0.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: height,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: target),
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          builder: (context, animated, _) {
            return Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: trackColor),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: animated.clamp(0.0, 1.0),
                    heightFactor: 1,
                    child: ColoredBox(color: color),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
