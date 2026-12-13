import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:leap_sliver_list/leap_sliver_list.dart';
import 'package:path/path.dart' as p;
import '../core/api.dart';
import '../core/assistant_tasks.dart';
import '../core/compaction.dart';
import 'memory_meter.dart';
import 'history_scrollbar.dart';
import 'card_editor.dart';
import '../core/cards.dart';
import '../core/chat_import.dart';
import '../core/models.dart';
import '../core/store.dart';
import 'design.dart';
import 'settings.dart';
import 'personas.dart';
import 'text_dialog.dart';
import 'text_editor.dart';
import 'move_suggestions.dart';
import 'inline_writer.dart';
part 'conversation.dart';
part 'library_views.dart';
part 'memory_view.dart';
part 'post_actions.dart';
part 'chat_summary.dart';
part 'writing_assist.dart';

enum Section { chat, world, lore, gallery, memory }

class Studio extends StatefulWidget {
  const Studio({
    super.key,
    required this.lib,
    required this.projects,
    required this.settings,
    required this.onSettings,
  });
  final Library lib;
  final List<Project> projects;
  final Preferences settings;
  final ValueChanged<Preferences> onSettings;
  @override
  State<Studio> createState() => _StudioState();
}

class _StudioState extends State<Studio> {
  Library get lib => widget.lib;
  Preferences get prefs => widget.settings;
  Project? selectedProject;
  Story? selectedStory;
  Project get project => selectedProject!;
  Story get story => selectedStory!;
  Story? armedForDeletion;
  StorySummary? expandedSummary;
  bool showSummarySources = false;
  Section section = Section.chat;
  final editor = TextEditingController(),
      scroll = ScrollController(),
      focus = FocusNode();
  final scaffold = GlobalKey<ScaffoldState>();
  final historyItems = ListController(),
      measureHistory = HistoryPrecalculation();
  final responseText = ValueNotifier('');
  late final suggestion = MoveSuggestions(
    () => unawaited(suggestMove(project, story)),
  );
  String get ghostText => suggestion.current;
  late final writer = InlineWriter(editor, discardSuggestion, generateWriting);
  late final composerChanges = Listenable.merge([suggestion, writer]);
  Api? suggestionRequest;
  final drafts = <String, String>{}, pending = <String, List<Attachment>>{};
  bool inspector = true;
  bool relocating = false, memoryBusy = false, removingProject = false;
  Turn? replacing;
  int? readingReply;
  ContextPlan? cachedPlan;
  ContextPlan get memoryPlan =>
      cachedPlan ??= planContext(lib, project, story, prefs);
  int discoveryRevision = 0;
  Future<String> prepareLlm(Api api, Preferences s) async {
    final revision = ++discoveryRevision, source = prefs, conn = s.connection;
    final key = await vault.read(key: keyName(s.provider)) ?? '';
    if (!conn.autoModel && !conn.autoContext) return key;
    try {
      final catalog = await api.catalog(s, key);
      catalog.apply(conn);
    } on Exception catch (e) {
      final hasSelection =
          conn.confirmed || (!conn.autoModel && conn.model.isNotEmpty);
      if (hasSelection && (e is IOException || e is TimeoutException)) {
        return key;
      }
      rethrow;
    }
    if (!mounted ||
        revision != discoveryRevision ||
        !identical(prefs, source) ||
        prefs.provider != s.provider ||
        prefs.connection.url != conn.url ||
        prefs.connection.autoModel != conn.autoModel ||
        (!conn.autoModel && prefs.connection.model != conn.model)) {
      return key;
    }
    final current = prefs.connection;
    if (current.model != conn.model ||
        current.reportedLimit != conn.reportedLimit ||
        current.observedUrl != conn.observedUrl ||
        current.observedModel != conn.observedModel) {
      current.model = conn.model;
      current.reportedLimit = conn.reportedLimit;
      current.observedUrl = conn.observedUrl;
      current.observedModel = conn.observedModel;
      lib.savePrefs(prefs);
      refresh();
    }
    return key;
  }

  Future<void> syncConnection() async {
    if (!prefs.connection.autoModel && !prefs.connection.autoContext) return;
    final api = Api();
    try {
      await prepareLlm(api, Preferences.from(prefs.toJson()));
    } catch (_) {
      // The library stays readable offline. Sending or refreshing in settings retries.
    } finally {
      api.close();
    }
  }

  Future<String> ask(Preferences s, List<Json> messages) async {
    final api = Api();
    try {
      return await api.stringList(s, await prepareLlm(api, s), messages);
    } finally {
      api.close();
    }
  }

  @override
  void didUpdateWidget(Studio old) {
    super.didUpdateWidget(old);
    cachedPlan = null;
    if (!identical(old.settings, prefs)) {
      writer.cancel();
      discardSuggestion();
      unawaited(syncConnection());
    }
  }

  late int documentCount = lib.documents(project).length;
  Api? running;
  String busyStory = '', activity = '';
  String storyKey(Project owner, Story target) => '${owner.id}/${target.id}';
  String get draftKey => storyKey(project, story);
  List<Attachment> get attachments => pending.putIfAbsent(draftKey, () => []);
  bool get busy =>
      running != null || relocating || memoryBusy || removingProject;
  String t(String ru, String en) => context.t(ru, en);
  @override
  void initState() {
    super.initState();
    selectedProject =
        widget.projects.where((v) => v.id == prefs.projectId).firstOrNull ??
        widget.projects.firstOrNull;
    if (selectedProject != null) {
      selectedStory =
          project.stories.where((v) => v.id == prefs.storyId).firstOrNull ??
          project.stories.firstOrNull ??
          lib.newStory(project, 'Новая история', prefs.player);
    }
    unawaited(syncConnection());
    editor.addListener(onDraftChanged);
  }

  @override
  void dispose() {
    writer.dispose();
    discardSuggestion();
    suggestion.dispose();
    editor.removeListener(onDraftChanged);
    running?.close();
    editor.dispose();
    scroll.dispose();
    historyItems.dispose();
    responseText.dispose();
    focus.dispose();
    super.dispose();
  }

  void appendResponseToken(String token, int row) {
    if (!mounted) return;
    responseText.value += token;
    if (busyStory != draftKey ||
        !historyItems.isAttached ||
        row < 0 ||
        row >= historyItems.numberOfItems) {
      return;
    }
    final visible = historyItems.visibleRange;
    if (visible == null || row < visible.$1 || row > visible.$2) {
      historyItems.invalidateExtent(row);
    }
  }

  void refresh([VoidCallback? fn]) {
    if (mounted) {
      setState(() {
        cachedPlan = null;
        fn?.call();
      });
    }
  }

  void armChatDeletion(Story? target) =>
      setState(() => armedForDeletion = target);

  void notify(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            width: (MediaQuery.sizeOf(context).width - 32).clamp(1.0, 480.0),
            content: Text(text),
            showCloseIcon: true,
          ),
        );
    }
  }

  Future<void> guard(FutureOr<void> Function() work) async {
    try {
      await work();
    } catch (e) {
      if (mounted) notify('${t('Ошибка', 'Error')} · $e');
    }
  }

  void bottom({bool force = false}) {
    if (!force && scroll.hasClients && scroll.position.extentAfter > 140) {
      return;
    }
    final target = draftKey;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          selectedProject == null ||
          target != draftKey ||
          !scroll.hasClients ||
          !historyItems.isAttached) {
        return;
      }
      if (historyItems.numberOfItemsWithEstimatedExtent == 0) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
      } else if (historyItems.numberOfItems > 0) {
        historyItems.jumpToItem(
          index: historyItems.numberOfItems - 1,
          scrollController: scroll,
          alignment: 1,
        );
      }
    });
  }

  void choose(Project next, Story nextStory) {
    writer.cancel();
    discardSuggestion();
    if (selectedProject != null) drafts[draftKey] = editor.text;
    refresh(() {
      armedForDeletion = null;
      readingReply = null;
      expandedSummary = null;
      selectedProject = next;
      documentCount = lib.documents(next).length;
      selectedStory = nextStory;
      section = Section.chat;
      editor.text = drafts[draftKey] ?? '';
      prefs.projectId = project.id;
      prefs.storyId = story.id;
      lib.savePrefs(prefs);
    });
    bottom(force: nextStory.turns.length > 1);
  }

  void clearSelection() {
    writer.cancel();
    discardSuggestion();
    selectedProject = null;
    selectedStory = null;
    readingReply = null;
    armedForDeletion = null;
    expandedSummary = null;
    editor.clear();
    prefs.projectId = '';
    prefs.storyId = '';
    refresh();
  }

  void showSection(Section next) {
    writer.cancel();
    discardSuggestion();
    refresh(() {
      armedForDeletion = null;
      section = next;
    });
    scaffold.currentState?.closeDrawer();
    scaffold.currentState?.closeEndDrawer();
  }

  Future<void> settings([bool network = false]) async {
    final result = await showDialog<Preferences>(
      context: context,
      builder: (_) => SettingsPanel(
        prefs,
        connectionFirst: network,
        managePlayers: busy
            ? null
            : () => guard(() => playerPicker(forStory: false)),
        folder: () => lib.projectsDir.path,
        changeFolder: busy ? null : () => guard(changeFolder),
      ),
    );
    if (result != null) {
      result.projectId = selectedProject?.id ?? '';
      result.storyId = selectedStory?.id ?? '';
      widget.onSettings(result);
    }
  }

  Future<void> playerPicker({bool forStory = true}) async {
    writer.cancel();
    discardSuggestion();
    final scene = forStory ? selectedStory : null, owner = selectedProject;
    final next = await showDialog<PlayerPersona>(
      context: context,
      builder: (_) => PersonaPicker(lib, story: scene),
    );
    if (!mounted) return;
    if (next != null && owner != null && scene != null) {
      lib.bindPlayer(owner, scene, next);
    }
    refresh();
  }

  String sectionName(Section s) => switch (s) {
    Section.chat => t('Истории', 'Stories'),
    Section.world => t('Документы мира', 'World documents'),
    Section.lore => t('Триггеры', 'Lore triggers'),
    Section.gallery => t('Галерея', 'Gallery'),
    Section.memory => t('Память', 'Memory'),
  };
  Widget portrait({double size = 34, double radius = 10}) {
    Widget fallback() => ColoredBox(
      color: context.tint,
      child: Center(
        child: Icon(
          Icons.person_outline,
          color: context.accent,
          size: size * .54,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox.square(
        dimension: size,
        child: project.portrait.isNotEmpty
            ? Image.file(
                lib.portrait(project),
                fit: BoxFit.cover,
                alignment: const Alignment(0, -.55),
                errorBuilder: (_, _, _) => fallback(),
              )
            : project.starter
            ? Image.asset(
                'assets/lyra.jpg',
                fit: BoxFit.cover,
                alignment: const Alignment(0, -.55),
              )
            : fallback(),
      ),
    );
  }

  Future<void> folder() async {
    await Process.start('explorer.exe', [lib.dir(project).path]);
  }

  Widget sidebar() {
    return ColoredBox(
      color: context.panel,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(15, 18, 15, 12),
        child: CustomScrollView(
          slivers: [
            SliverList.list(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 8, bottom: 23),
                  child: Row(
                    children: [
                      const Mark(),
                      const SizedBox(width: 11),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Folio',
                            style: TextStyle(
                              fontFamily: 'Spectral',
                              fontSize: 30,
                              height: 1,
                              fontWeight: FontWeight.w600,
                              color: context.ink,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Caption(t('Приключение', 'Adventure')),
                ),
                const SizedBox(height: 8),
                Material(
                  color: context.raised,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: context.line),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      scaffold.currentState?.closeDrawer();
                      guard(projectPicker);
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          portrait(size: 32, radius: 8),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              project.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Icon(
                            Icons.unfold_more,
                            size: 17,
                            color: context.muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 21),
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Row(
                    children: [
                      Expanded(child: Caption(t('Истории', 'Stories'))),
                      ToolIcon(
                        Icons.file_download_outlined,
                        t('Импорт чата SillyTavern', 'Import SillyTavern chat'),
                        () => guard(importChat),
                      ),
                      ToolIcon(
                        Icons.add_rounded,
                        t('Новая история', 'New story'),
                        () => guard(addStory),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            SliverList.builder(
              itemCount: project.stories.length,
              itemBuilder: (context, index) {
                return storyRow(project.stories[index]);
              },
            ),
            SliverFillRemaining(
              hasScrollBody: false,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Divider(color: context.line),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.only(left: 8, bottom: 8),
                    child: Caption(t('Материалы', 'Adventure materials')),
                  ),
                  for (final entry in {
                    Section.world: Icons.menu_book_outlined,
                    Section.lore: Icons.hub_outlined,
                    Section.gallery: Icons.collections_outlined,
                    Section.memory: Icons.blur_circular_rounded,
                  }.entries)
                    NavItem(
                      entry.value,
                      sectionName(entry.key),
                      () => showSection(entry.key),
                      selected: section == entry.key,
                    ),
                  const SizedBox(height: 8),
                  Divider(color: context.line),
                  NavItem(Icons.tune_rounded, t('Настройки', 'Settings'), () {
                    scaffold.currentState?.closeDrawer();
                    guard(settings);
                  }),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget dossier({bool inDrawer = false}) {
    final docs = documentCount;
    return ColoredBox(
      color: context.panel,
      child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Row(
            children: [
              Icon(Icons.badge_outlined, size: 17, color: context.accent),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  t('Досье приключения', 'Adventure dossier'),
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
              if (inDrawer)
                ToolIcon(
                  Icons.close,
                  t('Закрыть досье', 'Close dossier'),
                  () => scaffold.currentState?.closeEndDrawer(),
                ),
            ],
          ),
          const SizedBox(height: 22),
          ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: AspectRatio(
              aspectRatio: 1.04,
              child: project.portrait.isNotEmpty
                  ? Image.file(
                      lib.portrait(project),
                      fit: BoxFit.cover,
                      alignment: const Alignment(0, -.6),
                      errorBuilder: (_, _, _) => portrait(size: 70),
                    )
                  : project.starter
                  ? Image.asset(
                      'assets/lyra.jpg',
                      fit: BoxFit.cover,
                      alignment: const Alignment(0, -.6),
                    )
                  : portrait(size: 80),
            ),
          ),
          const SizedBox(height: 16),
          Caption(t('Персонаж', 'Character')),
          const SizedBox(height: 4),
          Text(
            project.character.name,
            style: const TextStyle(
              fontFamily: 'Spectral',
              fontWeight: FontWeight.w600,
              fontSize: 25,
              height: 1.25,
            ),
          ),
          if (project.character.description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                project.character.expand(
                  project.character.description,
                  lib.playerFor(story).name,
                ),
                maxLines: 5,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.55,
                  color: context.muted,
                ),
              ),
            ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: busy ? null : () => guard(characterEditor),
            icon: const Icon(Icons.edit_outlined, size: 15),
            label: Text(
              t('Карточка персонажа', 'Character card'),
              style: const TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(height: 18),
          Divider(color: context.line),
          const SizedBox(height: 14),
          Caption(t('Общая память', 'Shared memory')),
          InkWell(
            onTap: () => showSection(Section.memory),
            child: MemoryMeter(plan: memoryPlan, compact: true),
          ),
          const SizedBox(height: 9),
          for (final entry in [
            (
              Icons.forum_outlined,
              sectionName(Section.chat),
              project.stories.length,
              Section.chat,
            ),
            (
              Icons.description_outlined,
              sectionName(Section.world),
              docs,
              Section.world,
            ),
            (
              Icons.hub_outlined,
              sectionName(Section.lore),
              project.lore.where((e) => e.enabled).length,
              Section.lore,
            ),
          ])
            NavItem(
              entry.$1,
              entry.$2,
              () => showSection(entry.$4),
              trailing: Text(
                '${entry.$3}',
                style: TextStyle(color: context.muted, fontSize: 12),
              ),
            ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline, size: 14, color: context.muted),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  t(
                    'Память доступна только внутри приключения.',
                    'Memory is shared only within this adventure.',
                  ),
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.4,
                    color: context.muted,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget toolbar(bool compact, bool wide) {
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.line)),
      ),
      child: Row(
        children: [
          if (compact)
            ToolIcon(
              Icons.menu,
              t('Навигация', 'Navigation'),
              () => scaffold.currentState?.openDrawer(),
            ),
          Expanded(
            child: Row(
              children: [
                Icon(Icons.folder_outlined, size: 16, color: context.muted),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    project.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: context.muted),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  child: Icon(
                    Icons.chevron_right,
                    size: 15,
                    color: context.muted,
                  ),
                ),
                Text(
                  sectionName(section),
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Tooltip(
            message: t('Герой игрока', 'Player character'),
            child: TextButton.icon(
              onPressed: busy ? null : () => guard(playerPicker),
              icon: const Icon(Icons.person_outline_rounded, size: 17),
              label: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 130),
                child: Text(
                  lib.playerFor(story).name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          ToolIcon(
            Icons.folder_open_outlined,
            t('Открыть папку приключения', 'Open adventure folder'),
            () => guard(folder),
          ),
          ToolIcon(
            Icons.vertical_split_outlined,
            t('Досье приключения', 'Adventure dossier'),
            () {
              if (wide) {
                refresh(() => inspector = !inspector);
              } else {
                scaffold.currentState?.openEndDrawer();
              }
            },
            color: wide && inspector ? context.accent : null,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (c, box) {
      if (selectedProject == null) return emptyLibrary();
      final compact = box.maxWidth < 900, wide = box.maxWidth >= 1160;
      return Scaffold(
        key: scaffold,
        drawer: compact ? Drawer(width: 246, child: sidebar()) : null,
        endDrawer: wide
            ? null
            : Drawer(
                width: 278,
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.escape): () =>
                        scaffold.currentState?.closeEndDrawer(),
                  },
                  child: Focus(autofocus: true, child: dossier(inDrawer: true)),
                ),
              ),
        body: CallbackShortcuts(
          bindings: section == Section.chat && prefs.writingTools && !busy
              ? writer.shortcuts
              : const {},
          child: Focus(
            autofocus: true,
            child: Row(
              children: [
                if (!compact) ...[
                  SizedBox(width: 222, child: sidebar()),
                  VerticalDivider(width: 1, color: c.line),
                ],
                Expanded(
                  child: Column(
                    children: [
                      toolbar(compact, wide),
                      Expanded(
                        child: switch (section) {
                          Section.chat => conversation(),
                          Section.world => worldView(),
                          Section.lore => loreView(),
                          Section.gallery => galleryView(),
                          Section.memory => memoryView(),
                        },
                      ),
                    ],
                  ),
                ),
                if (wide && inspector) ...[
                  VerticalDivider(width: 1, color: c.line),
                  SizedBox(width: 246, child: dossier()),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}
