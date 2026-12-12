import 'package:flutter/material.dart';

extension StudioDesign on BuildContext {
  String t(String ru, String en) =>
      Localizations.localeOf(this).languageCode == 'en' ? en : ru;
  bool get night => Theme.of(this).brightness == Brightness.dark;
  Color get paper => night ? const Color(0xff14151d) : const Color(0xfffaf9fc);
  Color get panel => night ? const Color(0xff1a1b25) : const Color(0xfff1eff5);
  Color get raised => night ? const Color(0xff22232f) : Colors.white;
  Color get line => night ? const Color(0xff343542) : const Color(0xffdedbe6);
  Color get ink => night ? const Color(0xfff1edf5) : const Color(0xff252332);
  Color get muted => night ? const Color(0xffaba9bd) : const Color(0xff626073);
  Color get accent => night ? const Color(0xffc6aff8) : const Color(0xff7050a2);
  Color get tint => night ? const Color(0xff363044) : const Color(0xffe6def3);
}

ThemeData studioTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xff9273bd),
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xffc6aff8) : const Color(0xff7050a2),
        surface: dark ? const Color(0xff1a1b25) : const Color(0xfffaf9fc),
      );
  final overlay = dark ? const Color(0xff2b2936) : Colors.white;
  final overlayText = dark ? const Color(0xfff1edf5) : const Color(0xff252332);
  final edge = dark ? const Color(0xff514b61) : const Color(0xffd5cedf);
  final overlayShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
    side: BorderSide(color: edge),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    fontFamily: 'Inter',
    scaffoldBackgroundColor: dark
        ? const Color(0xff14151d)
        : const Color(0xfffaf9fc),
    dividerColor: dark ? const Color(0xff343542) : const Color(0xffdedbe6),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        iconSize: 19,
        minimumSize: const Size(36, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: overlay,
      contentTextStyle: TextStyle(color: overlayText, fontFamily: 'Inter'),
      closeIconColor: overlayText,
      shape: overlayShape,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: ShapeDecoration(color: overlay, shape: overlayShape),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      textStyle: TextStyle(
        color: overlayText,
        fontFamily: 'Inter',
        fontSize: 13,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surface,
      shape: overlayShape,
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: scheme.surfaceContainerHigh,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: scheme.error),
      ),
    ),
  );
}

class Mark extends StatelessWidget {
  const Mark({super.key});
  @override
  Widget build(BuildContext context) => Container(
    width: 35,
    height: 35,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(11),
      color: const Color(0xffc6aff8),
    ),
    child: const Icon(
      Icons.auto_stories_rounded,
      color: Color(0xff30253f),
      size: 22,
    ),
  );
}

class Caption extends StatelessWidget {
  const Caption(this.label, {super.key});
  final String label;
  @override
  Widget build(BuildContext context) => Text(
    label.toUpperCase(),
    style: TextStyle(
      color: context.muted,
      fontSize: 10.5,
      letterSpacing: 1.55,
      fontWeight: FontWeight.w700,
    ),
  );
}

class ToolIcon extends StatefulWidget {
  const ToolIcon(this.icon, this.label, this.action, {super.key, this.color});
  final IconData icon;
  final String label;
  final VoidCallback? action;
  final Color? color;
  @override
  State<ToolIcon> createState() => _ToolIconState();
}

class _ToolIconState extends State<ToolIcon> {
  bool pressed = false;

  void setPressed(bool value) {
    if (pressed != value) setState(() => pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final button = IconButton(
      icon: Icon(
        widget.icon,
        color: widget.action == null ? null : widget.color,
      ),
      onPressed: widget.action,
      tooltip: widget.label,
    );
    if (MediaQuery.disableAnimationsOf(context) || widget.action == null) {
      return button;
    }
    return Listener(
      onPointerDown: (_) => setPressed(true),
      onPointerUp: (_) => setPressed(false),
      onPointerCancel: (_) => setPressed(false),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: pressed ? 1.0 : 0.0),
        duration: Duration(milliseconds: pressed ? 85 : 240),
        curve: pressed ? Curves.easeOut : Curves.easeOutBack,
        builder: (_, amount, child) => Transform.scale(
          scaleX: 1 + .035 * amount,
          scaleY: 1 - .075 * amount,
          transformHitTests: false,
          child: child,
        ),
        child: button,
      ),
    );
  }
}

class NavItem extends StatelessWidget {
  const NavItem(
    this.icon,
    this.label,
    this.action, {
    super.key,
    this.selected = false,
    this.trailing,
  });
  final IconData icon;
  final String label;
  final VoidCallback action;
  final bool selected;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Material(
      color: selected ? context.tint : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: action,
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              Icon(
                icon,
                size: 17,
                color: selected ? context.accent : context.muted,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? context.ink : context.muted,
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    ),
  );
}

class Sheet extends StatelessWidget {
  const Sheet(
    this.title,
    this.body, {
    super.key,
    this.actions = const [],
    this.width = 540,
  });
  final String title;
  final Widget body;
  final List<Widget> actions;
  final double width;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      title,
      style: const TextStyle(
        fontFamily: 'Spectral',
        fontSize: 27,
        fontWeight: FontWeight.w600,
      ),
    ),
    constraints: BoxConstraints(maxWidth: width + 48),
    content: SizedBox(width: width, child: body),
    scrollable: true,
    actions: actions,
  );
}

Future<String?> askText(
  BuildContext context,
  String title,
  String label, {
  String initial = '',
  int lines = 1,
  bool allowEmpty = false,
  String? Function(String value)? validate,
}) async {
  final field = GlobalKey<FormFieldState<String>>();
  void submit(BuildContext c) {
    final state = field.currentState!;
    if (state.validate()) Navigator.pop(c, (state.value ?? '').trim());
  }

  return showDialog<String>(
    context: context,
    builder: (c) => Sheet(
      title,
      TextFormField(
        key: field,
        initialValue: initial,
        autofocus: true,
        minLines: lines,
        maxLines: lines == 1 ? 1 : 12,
        validator: (value) => !allowEmpty && (value ?? '').trim().isEmpty
            ? c.t('Заполните это поле', 'Enter a value')
            : validate?.call((value ?? '').trim()),
        autovalidateMode: AutovalidateMode.onUserInteractionIfError,
        onEditingComplete: lines == 1 ? () {} : null,
        onFieldSubmitted: lines == 1 ? (_) => submit(c) : null,
        decoration: InputDecoration(labelText: label),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(c.t('Отмена', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => submit(c),
          child: Text(c.t('Сохранить', 'Save')),
        ),
      ],
    ),
  );
}
