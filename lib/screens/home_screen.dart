import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/languages.dart';
import '../models/progress.dart';
import '../models/question.dart';
import '../services/app_state.dart';
import '../services/auth_service.dart';
import '../services/progress_service.dart';
import 'login_screen.dart';
import 'quiz_screen.dart';
import 'test_series_screen.dart';
import 'rewards_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  static const List<Color> _colors = [
    Colors.blue,
    Colors.orange,
    Colors.green,
    Colors.purple,
    Colors.teal,
    Colors.redAccent,
  ];

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final progress = context.watch<ProgressService>();
    final auth = context.read<AuthService>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Seekho Jeeto'),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.language),
            tooltip: 'Language',
            onSelected: (v) => context.read<AppState>().setLang(v),
            itemBuilder: (_) => kLanguages
                .map((l) => PopupMenuItem<String>(
                      value: l.code,
                      child: Text(l.name),
                    ))
                .toList(),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh questions',
            onPressed: () => context.read<AppState>().loadData(),
          ),
          if (auth.firebaseReady && auth.currentUser != null)
            IconButton(
              icon: const Icon(Icons.logout),
              tooltip: 'Log out',
              onPressed: () => auth.signOut(),
            ),
        ],
      ),
      body: state.loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _progressHeader(context, progress, auth),
                const SizedBox(height: 12),
                Text(
                  'Namaste! Choose a subject',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                _testSeriesCard(context),
                for (var i = 0; i < state.subjects.length; i++)
                  _subjectCard(
                    context,
                    state.subjects[i],
                    _colors[i % _colors.length],
                  ),
                const SizedBox(height: 16),
                Center(
                  child: Text(
                    '${state.totalQuestions} questions \u2022 '
                    'Updated ${state.lastUpdated.isEmpty ? '-' : state.lastUpdated}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (state.error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Center(
                      child: Text(
                        state.error!,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                  ),
                if (state.missingFiles.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Center(
                      child: Text(
                        'Some data did not load: '
                        '${state.missingFiles.join(', ')}. '
                        'Check the internet and tap refresh.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.orange),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _progressHeader(
    BuildContext context,
    ProgressService progress,
    AuthService auth,
  ) {
    final p = progress.progress;

    if (progress.saved) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.military_tech, color: Colors.amber, size: 32),
          title: Text('Level ${p.level} \u2022 ${p.points} points'),
          subtitle: Text('${p.streak} day streak \u2022 '
              'today ${p.dailyCount}/${Progress.dailyGoal}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const RewardsScreen()),
          ),
        ),
      );
    }

    return Card(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Create an account to save your progress',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'Your points, badges and streak stay safe, and you can continue '
              'on any phone.',
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                FilledButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const LoginScreen()),
                  ),
                  child: const Text('Log in / Sign up'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _testSeriesCard(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: CircleAvatar(
          backgroundColor: Colors.deepOrange.withAlpha(38),
          child: const Icon(Icons.timer, color: Colors.deepOrange),
        ),
        title: const Text(
          'Test Series',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        subtitle: const Text('20 questions \u2022 all subjects'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const TestSeriesScreen()),
        ),
      ),
    );
  }

  Widget _subjectCard(BuildContext context, Subject subject, Color color) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: CircleAvatar(
          backgroundColor: color.withAlpha(38),
          child: Icon(_iconFor(subject.id), color: color),
        ),
        title: Text(
          subject.title,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _openGroups(context, subject),
      ),
    );
  }

  void _openGroups(BuildContext context, Subject subject) {
    if (subject.parts.isNotEmpty) {
      _openParts(context, subject);
      return;
    }
    _openGroupList(context, subject.id, subject.title, subject.groups);
  }

  void _openParts(BuildContext context, Subject subject) {
    final state = context.read<AppState>();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(subject.title)),
          body: ListView(
            children: [
              for (final part in subject.parts)
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor:
                        Theme.of(context).colorScheme.primary.withAlpha(30),
                    child: Icon(_iconForPart(part.id)),
                  ),
                  title: Text(
                    part.titleIn(state.lang),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text('${part.groups.length} classes'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openGroupList(
                    context,
                    subject.id,
                    '${subject.title} \u2022 ${part.titleIn(state.lang)}',
                    part.groups,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _openGroupList(
    BuildContext context,
    String subjectId,
    String subjectTitle,
    List<SubjectGroup> groups,
  ) {
    final state = context.read<AppState>();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(subjectTitle)),
          body: ListView(
            children: [
              for (var i = 0; i < groups.length; i++)
                ListTile(
                  leading: CircleAvatar(
                    child: Text(groups[i].icon.isEmpty ? '\u2022' : groups[i].icon),
                  ),
                  title: Text(groups[i].titleIn(state.lang)),
                  trailing: const Icon(Icons.play_arrow),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => QuizScreen(
                        subjectId: subjectId,
                        subjectTitle: subjectTitle,
                        title: '$subjectTitle \u2022 ${groups[i].titleIn(state.lang)}',
                        questions: groups[i].questions,
                        groups: groups,
                        groupIndex: i,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _iconForPart(String id) {
    switch (id) {
      case 'grammar':
        return Icons.spellcheck;
      case 'vocabulary':
        return Icons.menu_book;
      case 'literature':
        return Icons.auto_stories;
      default:
        return Icons.article;
    }
  }

  IconData _iconFor(String id) {
    switch (id) {
      case 'science':
        return Icons.science;
      case 'maths':
        return Icons.calculate;
      case 'traditions':
        return Icons.spa;
      case 'english':
        return Icons.translate;
      case 'gk':
        return Icons.public;
      default:
        return Icons.menu_book;
    }
  }
}
