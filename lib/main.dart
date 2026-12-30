import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'screens/day15_vision_screen.dart';
import 'screens/day16_embeddings_screen.dart';
import 'screens/day17_search_screen.dart';
import 'screens/day18_ask_screen.dart';
import 'screens/day19_assistant_screen.dart';
import 'screens/day20_goals_screen.dart';
import 'screens/day21_talk_screen.dart';
import 'screens/day22_exam_screen.dart';
import 'screens/day24_attack_screen.dart';
import 'screens/day25_26_health_screen.dart';
import 'screens/day27_this_week_screen.dart';
import 'screens/home_screen.dart';
import 'services/cost_meter_service.dart';
import 'services/embedding_service.dart';
import 'services/generative_ui_service.dart';
import 'services/memory_store.dart';
import 'services/note_index_service.dart';
import 'services/note_store.dart';
import 'services/observability_service.dart';
import 'services/rag_service.dart';
import 'services/task_store.dart';

void main() {
  runApp(const YaadApp());
}

class YaadApp extends StatefulWidget {
  const YaadApp({
    super.key,
    this.initialIndex = kDebugMode ? 11 : 0,
    this.autoInitializeSearch = true,
    this.autoLoadTasks = true,
  });

  final int initialIndex;
  final bool autoInitializeSearch;
  final bool autoLoadTasks;

  @override
  State<YaadApp> createState() => _YaadAppState();
}

class _YaadAppState extends State<YaadApp> {
  late int _selectedIndex = widget.initialIndex;

  late final EmbeddingService _embeddingService = EmbeddingService();
  late final NoteIndexService _indexService = NoteIndexService(
    notesRepo: SqliteNotesRepository(),
    chunksRepo: SqliteChunksRepository(),
    embedder: _embeddingService,
  );

  late final CostMeter _costMeter = CostMeter();
  late final RecentCallsLog _callsLog = RecentCallsLog();
  late final AnswerCache _answerCache = AnswerCache(
    embed: (text) async => (await _embeddingService.forQuery(text)).vector,
  );

  late final RagService _ragService = RagService(
    indexService: _indexService,
    meter: _costMeter,
    callsLog: _callsLog,
    answerCache: _answerCache,
  );
  late final TasksRepository _tasksRepo = SqliteTasksRepository();
  late final NotesRepository _notesRepo = SqliteNotesRepository();
  late final MemoryRepository _memoryRepo = SqliteMemoryRepository();
  late final GenerativeUiService _generativeUiService = GenerativeUiService(
    meter: _costMeter,
    callsLog: _callsLog,
  );
  final ValueNotifier<String?> _searchQueryNotifier = ValueNotifier<String?>(null);

  void _goToTab(int debugIndex, int releaseIndex) {
    setState(() => _selectedIndex = kDebugMode ? debugIndex : releaseIndex);
  }

  late final Widget _homeScreen = HomeScreen(
    coreFeatures: [
      HomeDestination(
        title: 'Capture Note from Photo',
        subtitle: 'Extract title, ₹ amount, due date & to-dos from a bill or note.',
        icon: Icons.visibility_outlined,
        onTap: () => _goToTab(0, 1),
      ),
      HomeDestination(
        title: 'Meaning Lab (On-Device)',
        subtitle: 'Compare sentence similarity offline with EmbeddingGemma.',
        icon: Icons.hub_outlined,
        onTap: () => _goToTab(1, 2),
      ),
      HomeDestination(
        title: 'Hybrid Note Search',
        subtitle: 'Combine semantic vectors + keyword matching (RRF).',
        icon: Icons.manage_search_outlined,
        onTap: () => _goToTab(2, 3),
      ),
      HomeDestination(
        title: 'Ask Your Notes (RAG)',
        subtitle: 'Grounded answers with verified citations & strict refusals.',
        icon: Icons.question_answer_outlined,
        onTap: () => _goToTab(3, 4),
      ),
      HomeDestination(
        title: 'This Week (Generative UI)',
        subtitle: 'AI-designed cards, checklists & countdowns backed by SQLite.',
        icon: Icons.dashboard_customize_outlined,
        onTap: () => _goToTab(10, 8),
      ),
    ],
    agentFeatures: [
      HomeDestination(
        title: 'Assistant (Tools + Allow Gate)',
        subtitle: 'Create tasks & reminders only after your explicit Allow tap.',
        icon: Icons.bolt_outlined,
        onTap: () => _goToTab(4, 5),
      ),
      HomeDestination(
        title: 'Multi-Step Goals (Agent)',
        subtitle: 'Plan, search, act & verify with step/token brakes.',
        icon: Icons.auto_awesome_outlined,
        onTap: () => _goToTab(5, 6),
      ),
      HomeDestination(
        title: 'Voice Assistant',
        subtitle: 'Ask & confirm actions by voice with spoken safety rules.',
        icon: Icons.mic_none,
        onTap: () => _goToTab(6, 7),
      ),
    ],
    debugFeatures: [
      HomeDestination(
        title: 'Exam & LLM Judge',
        subtitle: '20-question eval + 7-trap LLM judge.',
        icon: Icons.fact_check_outlined,
        badge: 'Debug',
        onTap: () => _goToTab(7, 0),
      ),
      HomeDestination(
        title: 'Attack Lab',
        subtitle: 'Test indirect prompt injection with 4 defence layers.',
        icon: Icons.shield_outlined,
        badge: 'Debug',
        onTap: () => _goToTab(8, 0),
      ),
      HomeDestination(
        title: 'Costs & AI Health',
        subtitle: 'Token budget, answer cache, p50/p90 latency & feedback.',
        icon: Icons.monitor_heart_outlined,
        badge: 'Debug',
        onTap: () => _goToTab(9, 0),
      ),
    ],
  );

  late final _screens = <Widget>[
    if (!kDebugMode) _homeScreen,
    const Day15VisionScreen(),
    const Day16EmbeddingsScreen(),
    Day17SearchScreen(
      indexService: _indexService,
      autoInitialize: widget.autoInitializeSearch,
      externalQueryNotifier: _searchQueryNotifier,
    ),
    Day18AskScreen(
      ragService: _ragService,
      onSearchInstead: (query) {
        _searchQueryNotifier.value = query;
        setState(() => _selectedIndex = 2);
      },
    ),
    Day19AssistantScreen(
      ragService: _ragService,
      tasksRepo: _tasksRepo,
      autoLoadTasks: widget.autoLoadTasks,
    ),
    Day20GoalsScreen(
      ragService: _ragService,
      tasksRepo: _tasksRepo,
      memoryRepo: _memoryRepo,
      autoLoadMemory: widget.autoLoadTasks,
    ),
    Day21TalkScreen(
      ragService: _ragService,
      tasksRepo: _tasksRepo,
      memoryRepo: _memoryRepo,
    ),
    if (kDebugMode)
      Day22ExamScreen(
        ragService: _ragService,
        autoLoadHistory: widget.autoLoadTasks,
      ),
    if (kDebugMode)
      Day24AttackScreen(
        ragService: _ragService,
      ),
    if (kDebugMode)
      Day2526HealthScreen(
        meter: _costMeter,
        callsLog: _callsLog,
        answerCache: _answerCache,
        ragService: _ragService,
      ),
    Day27ThisWeekScreen(
      generativeUiService: _generativeUiService,
      notesRepo: _notesRepo,
      tasksRepo: _tasksRepo,
    ),
    if (kDebugMode) _homeScreen,
  ];

  @override
  void dispose() {
    _searchQueryNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final safeIndex = _selectedIndex.clamp(0, _screens.length - 1);

    return MaterialApp(
      title: 'Yaad • 31 Days of Android AI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      home: Scaffold(
        body: IndexedStack(
          index: safeIndex,
          children: _screens,
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: safeIndex,
          labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
          onDestinationSelected: (index) {
            setState(() => _selectedIndex = index);
          },
          destinations: [
            if (!kDebugMode)
              const NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home),
                label: 'Home',
              ),
            const NavigationDestination(
              icon: Icon(Icons.visibility_outlined),
              selectedIcon: Icon(Icons.visibility),
              label: 'Day 15',
            ),
            const NavigationDestination(
              icon: Icon(Icons.hub_outlined),
              selectedIcon: Icon(Icons.hub),
              label: 'Day 16',
            ),
            const NavigationDestination(
              icon: Icon(Icons.manage_search_outlined),
              selectedIcon: Icon(Icons.manage_search),
              label: 'Day 17',
            ),
            const NavigationDestination(
              icon: Icon(Icons.question_answer_outlined),
              selectedIcon: Icon(Icons.question_answer),
              label: 'Day 18',
            ),
            const NavigationDestination(
              icon: Icon(Icons.bolt_outlined),
              selectedIcon: Icon(Icons.bolt),
              label: 'Day 19',
            ),
            const NavigationDestination(
              icon: Icon(Icons.auto_awesome_outlined),
              selectedIcon: Icon(Icons.auto_awesome),
              label: 'Day 20',
            ),
            const NavigationDestination(
              icon: Icon(Icons.mic_none),
              selectedIcon: Icon(Icons.mic),
              label: 'Day 21',
            ),
            if (kDebugMode)
              const NavigationDestination(
                icon: Icon(Icons.fact_check_outlined),
                selectedIcon: Icon(Icons.fact_check),
                label: 'Day 22–23',
              ),
            if (kDebugMode)
              const NavigationDestination(
                icon: Icon(Icons.shield_outlined),
                selectedIcon: Icon(Icons.shield),
                label: 'Day 24',
              ),
            if (kDebugMode)
              const NavigationDestination(
                icon: Icon(Icons.monitor_heart_outlined),
                selectedIcon: Icon(Icons.monitor_heart),
                label: 'Day 25–26',
              ),
            const NavigationDestination(
              icon: Icon(Icons.dashboard_customize_outlined),
              selectedIcon: Icon(Icons.dashboard_customize),
              label: 'Day 27',
            ),
            if (kDebugMode)
              const NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home),
                label: 'Home',
              ),
          ],
        ),
      ),
    );
  }
}
