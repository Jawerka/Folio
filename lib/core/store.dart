import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:path/path.dart' as p;
import 'models.dart';
part 'relocation.dart';

void _purgeRemoved(Directory base, Directory stage) {
  final name = p.basename(stage.path);
  if (!name.startsWith('.folio-removal-') ||
      FileSystemEntity.typeSync(stage.path, followLinks: false) !=
          FileSystemEntityType.directory ||
      !p.equals(
        p.dirname(stage.resolveSymbolicLinksSync()),
        base.resolveSymbolicLinksSync(),
      )) {
    return;
  }
  final receipt = File(p.join(stage.path, '.folio-removal'));
  if (FileSystemEntity.typeSync(receipt.path, followLinks: false) !=
          FileSystemEntityType.file ||
      receipt.lengthSync() != name.length ||
      receipt.readAsStringSync() != name) {
    return;
  }
  final contents = Directory(p.join(stage.path, 'contents'));
  if (FileSystemEntity.typeSync(contents.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    contents.deleteSync(recursive: true);
  }
  receipt.deleteSync();
  stage.deleteSync();
}

class Library {
  Library(this.root);
  final Directory root;
  RandomAccessFile? _lock;
  Directory? _location;
  RandomAccessFile? _storageLock;
  Directory get projectsDir =>
      _location ?? Directory(p.join(root.path, 'projects'));
  File get _locationFile => File(p.join(root.path, 'library-location.json'));
  static final _id = RegExp(r'^[a-zA-Z0-9_-]+$');

  void open() {
    root.createSync(recursive: true);
    _lock = File(p.join(root.path, '.lock')).openSync(mode: FileMode.append)
      ..lockSync(FileLock.exclusive);
    try {
      if (_locationFile.existsSync()) {
        _location = Directory(_read(_locationFile)['path'] as String);
        if (!projectsDir.existsSync()) {
          throw FileSystemException(
            'Папка приключений недоступна',
            projectsDir.path,
          );
        }
      }
      projectsDir.createSync();
      _storageLock = _lockDirectory(projectsDir);
    } catch (_) {
      close();
      rethrow;
    }
  }

  void close() {
    _storageLock?.closeSync();
    _storageLock = null;
    _lock?.closeSync();
    _lock = null;
  }

  String _checked(Directory parent, String name) {
    if (p.basename(name) != name ||
        name == '.' ||
        name == '..' ||
        name.isEmpty ||
        name.contains(':') ||
        name.contains('/') ||
        name.contains('\\')) {
      throw const FormatException('Invalid file name');
    }
    final path = p.join(parent.path, name);
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw const FormatException('Linked path');
    }
    return path;
  }

  Directory dir(Project project) {
    if (!_id.hasMatch(project.id)) {
      throw const FormatException('Invalid project ID');
    }
    return Directory(_checked(projectsDir, project.id));
  }

  Directory _sub(Project project, String name) =>
      Directory(_checked(dir(project), name));
  File media(Project project, Attachment a) =>
      File(_checked(_sub(project, 'media'), a.file));
  File portrait(Project project) =>
      File(_checked(dir(project), project.portrait));
  void _write(File file, Json data) {
    final temp = File('${file.path}.${newId()}.tmp');
    try {
      temp.writeAsStringSync(jsonEncode(data), flush: true);
      temp.renameSync(file.path);
    } finally {
      if (temp.existsSync()) temp.deleteSync();
    }
  }

  Json _read(File f) => Json.from(jsonDecode(f.readAsStringSync()) as Map);
  File get _prefs => File(p.join(root.path, 'settings.json'));
  Preferences loadPrefs() =>
      _prefs.existsSync() ? Preferences.from(_read(_prefs)) : Preferences();
  void savePrefs(Preferences s) => _write(_prefs, s.toJson());
  File get _personasFile => File(p.join(root.path, 'personas.json'));
  PersonaBook? _personas;
  PersonaBook get personas => _loadPersonas();
  PersonaBook _loadPersonas([String? oldPlayer]) {
    if (_personas != null) return _personas!;
    if (_personasFile.existsSync()) {
      return _personas = PersonaBook.from(_read(_personasFile));
    }
    final first = PlayerPersona(newId(), oldPlayer ?? loadPrefs().player, '');
    final book = PersonaBook([first], first.id, first.id);
    savePersonas(book);
    return book;
  }

  void savePersonas(PersonaBook book) {
    _write(_personasFile, book.toJson());
    _personas = book;
  }

  PlayerPersona playerFor(Story story) {
    final pinned = story.persona;
    return pinned == null
        ? personas.original
        : personas.lookup(pinned.id) ?? pinned;
  }

  void bindPlayer(Project owner, Story story, PlayerPersona next) {
    if (!owner.stories.contains(story)) {
      throw StateError('Story outside adventure');
    }
    final prior = story.persona;
    final previous = playerFor(story);
    final oldTurns = story.turns
        .where((t) => t.role == 'user' && t.author == null)
        .toList();
    final first = story.turns.firstOrNull, originalText = first?.text;
    for (final t in oldTurns) {
      t.author = prior?.name ?? previous.name;
    }
    if (story.turns.length == 1 &&
        first!.role == 'assistant' &&
        first.previousText == null &&
        first.files.isEmpty &&
        [prior?.name, previous.name].whereType<String>().any(
          (name) =>
              originalText ==
              owner.character.expand(owner.character.greeting, name),
        )) {
      first.text = owner.character.expand(owner.character.greeting, next.name);
    }
    story.persona = next;
    try {
      saveStory(owner, story);
    } catch (_) {
      story.persona = prior;
      if (first != null) first.text = originalText!;
      for (final t in oldTurns) {
        t.author = null;
      }
      rethrow;
    }
  }

  List<Project> load() => _loadFrom(projectsDir);
  File _noDemo(Directory location) =>
      File(_checked(location, '.folio-no-demo'));
  List<Project> withStarter(List<Project> projects, String player) {
    final book = _loadPersonas(player);
    for (final project in projects) {
      for (final story in project.stories.where((s) => s.persona == null)) {
        bindPlayer(project, story, book.original);
      }
    }
    if (projects.isEmpty && !_noDemo(projectsDir).existsSync()) {
      projects.add(seed(player));
    }
    return projects;
  }

  List<Project> _loadFrom(Directory location) {
    final all = <Project>[];
    for (final d
        in location.listSync(followLinks: false).whereType<Directory>()) {
      if (p.basename(d.path).startsWith('.folio-removal-')) {
        try {
          _purgeRemoved(location, d);
        } on FileSystemException {
          // A file can still be open in another program. Retry on the next load.
        }
        continue;
      }
      final f = File(_checked(d, 'project.json'));
      if (!f.existsSync()) continue;
      final project = Project.from(p.basename(d.path), _read(f));
      final sd = Directory(_checked(d, 'stories'));
      for (final f
          in sd
              .listSync(followLinks: false)
              .whereType<File>()
              .where((f) => p.extension(f.path) == '.json')) {
        project.stories.add(
          Story.from(p.basenameWithoutExtension(f.path), _read(f)),
        );
      }
      project.stories.sort((a, b) => a.title.compareTo(b.title));
      all.add(project);
    }
    return all..sort((a, b) => a.title.compareTo(b.title));
  }

  void saveProject(Project project) =>
      _write(File(_checked(dir(project), 'project.json')), project.toJson());

  // Renaming detaches the whole adventure atomically, before any file is erased.
  Directory stageProjectDeletion(Project project) {
    final source = dir(project);
    final base = projectsDir.resolveSymbolicLinksSync();
    if (!p.equals(
          source.resolveSymbolicLinksSync(),
          p.join(base, project.id),
        ) ||
        !File(_checked(source, 'project.json')).existsSync()) {
      throw FileSystemException('Invalid adventure folder', source.path);
    }
    _noDemo(projectsDir).createSync();
    final stage = projectsDir.createTempSync('.folio-removal-');
    final receipt = File(p.join(stage.path, '.folio-removal'));
    try {
      receipt.writeAsStringSync(p.basename(stage.path), flush: true);
      source.renameSync(p.join(stage.path, 'contents'));
    } catch (_) {
      if (receipt.existsSync()) receipt.deleteSync();
      stage.deleteSync();
      rethrow;
    }
    return stage;
  }

  Future<void> finishProjectDeletion(Directory stage) {
    final base = projectsDir;
    return Isolate.run(() => _purgeRemoved(base, stage));
  }

  File _storyFile(Project project, Story story) {
    if (!_id.hasMatch(story.id) || !project.stories.contains(story)) {
      throw StateError('Story outside project');
    }
    return File(_checked(_sub(project, 'stories'), '${story.id}.json'));
  }

  void saveStory(Project project, Story story) {
    final data = story.toJson();
    final pinned = story.persona;
    final current = pinned == null ? null : playerFor(story);
    if (current != null) data['persona'] = current.toJson();
    _write(_storyFile(project, story), data);
    story.persona = current;
  }

  Story deleteStory(
    Project project,
    Story story,
    String freshTitle,
    String player,
  ) {
    final file = _storyFile(project, story);
    final stories = project.stories, index = stories.indexOf(story);
    final replacement = stories.length == 1
        ? newStory(project, freshTitle, player)
        : null;
    try {
      file.deleteSync();
    } catch (_) {
      if (replacement != null) {
        _storyFile(project, replacement).deleteSync();
        stories.remove(replacement);
      }
      rethrow;
    }
    stories.removeAt(index);
    return index < stories.length ? stories[index] : stories.last;
  }

  Story newStory(
    Project project,
    String title,
    String player, {
    PlayerPersona? asPlayer,
    List<Turn>? importedTurns,
  }) {
    final persona = asPlayer ?? _loadPersonas(player).defaultProfile;
    final greeting = project.character.expand(
      project.character.greeting,
      persona.name,
    );
    final story = Story(
      newId(),
      title,
      importedTurns ??
          (greeting.trim().isEmpty ? [] : [Turn('assistant', greeting)]),
      persona: persona,
    );
    project.stories.add(story);
    try {
      saveStory(project, story);
    } catch (_) {
      project.stories.remove(story);
      rethrow;
    }
    return story;
  }

  Project create(
    String title,
    Character card,
    String storyTitle,
    String player, {
    List<int>? avatar,
    bool starter = false,
    String world = '',
  }) {
    final book = card.data['character_book'];
    final project = Project(
      newId(),
      title,
      card,
      starter: starter,
      lore: book is Map ? rows(book['entries']).map(Lore.from).toList() : [],
    );
    dir(project).createSync();
    _sub(project, 'stories').createSync();
    _sub(project, 'media').createSync();
    if (avatar != null) {
      project.portrait = 'portrait.png';
      portrait(project).writeAsBytesSync(avatar);
    }
    File(_checked(dir(project), 'world.md')).writeAsStringSync(world);
    newStory(project, storyTitle, player);
    saveProject(project);
    return project;
  }

  List<File> documents(Project project) {
    final folder = dir(project), found = <File>[];
    void visit(Directory d) {
      for (final f in d.listSync(followLinks: false)) {
        if (f is Directory) {
          if (!['stories', 'media'].contains(p.basename(f.path))) visit(f);
        } else if (f is File &&
            ['.txt', '.md'].contains(p.extension(f.path).toLowerCase())) {
          found.add(f);
        }
      }
    }

    visit(folder);
    return found..sort((a, b) => a.path.compareTo(b.path));
  }

  Future<Attachment> importMedia(Project project, File from) async {
    final item = Attachment(
      '${newId()}${p.extension(from.path).toLowerCase()}',
      p.basename(from.path),
    );
    await from.copy(media(project, item).path);
    return item;
  }

  Project seed(String player) {
    final project = create(
      'Атлас сумерек',
      Character({
        'name': 'Лира Вейл',
        'description':
            'Лисица-картограф, хранительница горной обсерватории. По ночам она наносит на карты звёзды, которых больше никто не видит.',
        'personality':
            'Любопытная, внимательная и немного ироничная. Носит медный компас на лиловом плаще.',
        'scenario':
            'Высокогорная обсерватория на краю известного мира. Сегодня на карте впервые проступил незнакомый путь.',
        'first_mes':
            '*Лира расправляет на столе звёздную карту. Под её лапой тонкая серебряная линия медленно проступает на бумаге.*\n\n— Вчера здесь ничего не было. Видишь эту тропу? Она начинается прямо у нашей двери.',
      }),
      'Тропа среди звёзд',
      player,
      starter: true,
      world:
          '# Обсерватория\n\nНа перевале стоит старая обсерватория с медным куполом. Здесь картографы хранят атлас исчезающих созвездий.',
    );
    project.lore.add(
      Lore(
        ['компас', 'компасе', 'compass'],
        'Медный компас Лиры указывает на последнюю звезду, которую вспомнил держащий его путник.',
      ),
    );
    saveProject(project);
    return project;
  }
}
