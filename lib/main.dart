import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'core/models.dart';
import 'core/store.dart';
import 'ui/design.dart';
import 'ui/studio.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final root = Directory(
    Platform.environment['FOLIO_HOME'] ??
        p.join(Platform.environment['LOCALAPPDATA']!, 'Folio'),
  );
  try {
    final lib = Library(root)..open(),
        prefs = lib.loadPrefs(),
        projects = lib.withStarter(lib.load(), prefs.player);
    runApp(Folio(lib: lib, prefs: prefs, projects: projects));
  } catch (e) {
    setWindowTheme('dark');
    runApp(
      MaterialApp(
        title: 'Folio',
        debugShowCheckedModeBanner: false,
        theme: studioTheme(Brightness.dark),
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: SelectableText(
                'Не удалось открыть библиотеку Folio. Проверьте, открыто ли другое окно приложения.\n\n$e\n\n${root.path}',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> setWindowTheme(String mode) async {
  if (!Platform.isWindows) return;
  try {
    await const MethodChannel(
      'folio/window',
    ).invokeMethod<void>('setTheme', mode);
  } on MissingPluginException {
    // Widget tests run without the native window.
  }
}

class Folio extends StatefulWidget {
  const Folio({
    super.key,
    required this.lib,
    required this.prefs,
    required this.projects,
  });
  final Library lib;
  final Preferences prefs;
  final List<Project> projects;
  @override
  State<Folio> createState() => _FolioState();
}

class _FolioState extends State<Folio> {
  late Preferences prefs = widget.prefs;
  @override
  void initState() {
    super.initState();
    setWindowTheme(prefs.theme);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Folio',
    debugShowCheckedModeBanner: false,
    theme: studioTheme(Brightness.light),
    darkTheme: studioTheme(Brightness.dark),
    themeMode: ThemeMode.values.byName(prefs.theme),
    locale: Locale(prefs.language),
    supportedLocales: const [Locale('ru'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Studio(
      lib: widget.lib,
      projects: widget.projects,
      settings: prefs,
      onSettings: (s) {
        widget.lib.savePrefs(s);
        if (prefs.theme != s.theme) setWindowTheme(s.theme);
        setState(() => prefs = s);
      },
    ),
  );
}
