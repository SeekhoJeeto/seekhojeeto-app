import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/question.dart';

/// Holds all app data: the question bank (fetched live, with an offline
/// fallback bundled in the app) and the user's chosen language.
///
/// The list of subjects is built from the JSON itself, so adding a new
/// subject to questions.json makes it appear without a new app build.
class AppState extends ChangeNotifier {
  /// Single source of truth: the questions.json that the daily job updates.
  static const String dataUrl =
      'https://raw.githubusercontent.com/SeekhoJeeto/seekhojeeto.github.io/main/questions.json';

  static const String baseUrl =
      'https://raw.githubusercontent.com/SeekhoJeeto/seekhojeeto.github.io/main/';

  /// The bank is split across several files so no single file hits the size
  /// limit of the tools that write it. manifest.json lists them, so a file can
  /// be added or split later without another app build.
  static const String manifestUrl = baseUrl + 'manifest.json';

  static const List<String> fallbackFiles = [
    'science.json',
    'maths.json',
    'sst.json',
    'values.json',
    'english.json',
    'languages.json',
    'meta.json',
  ];

  Future<List<String>> _dataFiles() async {
    try {
      final r = await http
          .get(Uri.parse(manifestUrl))
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) {
        final m = json.decode(utf8.decode(r.bodyBytes, allowMalformed: true));
        if (m is Map && m['files'] is List) {
          final files = (m['files'] as List).map((e) => '$e').toList();
          if (files.isNotEmpty) return files;
        }
      }
    } catch (_) {
      // fall through to the built-in list
    }
    return fallbackFiles;
  }

  static const Map<String, String> _titles = {
    'science': 'Science',
    'maths': 'Maths',
    'sst': 'SST',
    'traditions': 'Values & Religion',
  };

  String lang = 'en';
  bool loading = true;
  String? error;

  /// Data files that could not be fetched in the last load, if any.
  List<String> missingFiles = [];

  List<Subject> subjects = [];
  String lastUpdated = '';

  int get totalQuestions =>
      subjects.fold(0, (sum, s) => sum + s.count);

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      lang = prefs.getString('lang') ?? 'en';
    } catch (_) {}
    await loadData();
  }

  Future<void> setLang(String l) async {
    lang = l;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('lang', l);
    } catch (_) {}
  }

  /// Files that carry the biggest sections are fetched first, so the subjects
  /// a student is most likely to open are ready soonest.
  static const List<String> _firstFiles = [
    'languages_2.json',
    'english_2.json',
    'science_2.json',
  ];

  List<String> _priorityOrder(List<String> files) {
    final first = <String>[];
    final rest = <String>[];
    for (final f in files) {
      (_firstFiles.contains(f) ? first : rest).add(f);
    }
    return [...first, ...rest];
  }

  Future<void> loadData() async {
    loading = true;
    error = null;
    missingFiles = [];
    notifyListeners();

    // The bank is ~33 MB across the manifest files. Downloading them one after
    // another and only then drawing the home screen made the app feel stuck on
    // open, so the files arrive in parallel, are merged in manifest order, and
    // the home screen shows the first subject as soon as it is parsed.
    final files = _priorityOrder(await _dataFiles());
    final received = <String, Map<String, dynamic>>{};
    final rawText = <String, String>{};

    void rebuild() {
      final merged = <String, dynamic>{};
      for (final name in files) {
        final m = received[name];
        if (m == null) continue;
        if (name == 'meta.json') {
          merged['meta'] = m;
        } else {
          m.forEach((k, v) => _mergeSection(merged, '$k', v));
        }
      }
      _build(merged);
      if (loading && subjects.isNotEmpty) loading = false;
      notifyListeners();
    }

    // meta.json is tiny and tells us whether the copy saved on this phone is
    // still the current one.
    String? stamp;
    try {
      final r = await http
          .get(Uri.parse(baseUrl + 'meta.json'))
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) {
        final text = utf8.decode(r.bodyBytes, allowMalformed: true);
        final m = json.decode(text);
        if (m is Map) {
          received['meta.json'] = Map<String, dynamic>.from(m);
          rawText['meta.json'] = text;
          stamp = '${m['last_updated'] ?? ''}';
        }
      }
    } catch (_) {
      // Offline: the cached copy, if any, is still good enough.
    }

    final cachedStamp = await _readCache('_stamp');
    final cacheFresh = stamp != null && stamp.isNotEmpty && cachedStamp == stamp;

    Future<void> fetchOne(String name) async {
      // Test papers are not part of the question bank and are not listed in
      // the manifest; the guard stays so they are never pulled in here.
      if (name == 'tests.json' || name == 'meta.json') return;

      if (cacheFresh) {
        final cached = await _readCache(name);
        if (cached != null) {
          try {
            final m = json.decode(cached);
            if (m is Map) {
              received[name] = Map<String, dynamic>.from(m);
              rebuild();
              return;
            }
          } catch (_) {
            // fall through to the network copy
          }
        }
      }

      // Two attempts: a big file on a weak connection often needs a retry,
      // and a silently missing file means a whole subject disappears.
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final r = await http
              .get(Uri.parse(baseUrl + name))
              .timeout(const Duration(seconds: 45));
          if (r.statusCode != 200 || r.bodyBytes.isEmpty) {
            if (r.statusCode == 404) return; // genuinely absent, no retry
            continue;
          }
          // raw.githubusercontent.com serves these files as
          // application/octet-stream with no charset, and package:http then
          // falls back to Latin-1. Decode the raw bytes as UTF-8 ourselves so
          // Hindi and the other Indian scripts show up correctly.
          final text = utf8.decode(r.bodyBytes, allowMalformed: true);
          final m = json.decode(text);
          if (m is! Map) return;
          received[name] = Map<String, dynamic>.from(m);
          rawText[name] = text;
          rebuild();
          return;
        } catch (_) {
          // try again, then give up on this file
        }
      }
    }

    // Six downloads at a time: much faster on mobile data, still gentle on
    // the host.
    const int workers = 6;
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final i = next++;
        if (i >= files.length) return;
        await fetchOne(files[i]);
      }
    }

    await Future.wait(List<Future<void>>.generate(workers, (_) => worker()));

    missingFiles = files
        .where((f) => f != 'meta.json' && !received.containsKey(f))
        .toList();

    // Save what came through so the next open needs no network at all. Done in
    // the background: it must never delay the list the student is reading.
    if (!cacheFresh && stamp != null && stamp.isNotEmpty && rawText.isNotEmpty) {
      unawaited(_saveCache(rawText, stamp));
    }

    if (subjects.isEmpty) {
      // Nothing came through from the manifest: fall back to the old single
      // file snapshot, then to the copy bundled inside the app.
      String? body;
      try {
        final resp = await http
            .get(Uri.parse(dataUrl))
            .timeout(const Duration(seconds: 15));
        if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
          final text = utf8.decode(resp.bodyBytes, allowMalformed: true);
          if (text.trim().isNotEmpty) body = text;
        }
      } catch (_) {
        // Offline or blocked - fall back to the bundled copy.
      }
      body ??= await _bundled();
      try {
        final decoded = json.decode(body);
        if (decoded is Map<String, dynamic>) _build(decoded);
      } catch (_) {}
      if (subjects.isEmpty) error = 'Questions could not be loaded.';
    }

    loading = false;
    notifyListeners();
  }

  // ---------------------------------------------------------------- cache
  // Raw file copies kept in the app's cache directory. They only save the
  // download, never change what the data means, and every step is best effort:
  // a cache problem must never stop the app from loading.

  Directory? _cacheDir() {
    try {
      final d = Directory('${Directory.systemTemp.path}/sj_bank');
      if (!d.existsSync()) d.createSync(recursive: true);
      return d;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _readCache(String name) async {
    try {
      final d = _cacheDir();
      if (d == null) return null;
      final f = File('${d.path}/$name');
      if (!f.existsSync()) return null;
      final s = await f.readAsString();
      return s.isEmpty ? null : s;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(String name, String text) async {
    try {
      final d = _cacheDir();
      if (d == null) return;
      await File('${d.path}/$name').writeAsString(text);
    } catch (_) {}
  }

  Future<void> _saveCache(Map<String, String> texts, String stamp) async {
    for (final e in texts.entries) {
      await _writeCache(e.key, e.value);
    }
    await _writeCache('_stamp', stamp);
  }

  Future<String> _bundled() async {
    try {
      return await rootBundle.loadString('assets/questions.json');
    } catch (_) {
      return '{"meta":{}}';
    }
  }

  void _build(Map<String, dynamic> d) {
    final built = <Subject>[];

    for (final entry in d.entries) {
      if (entry.key == 'meta') continue;
      final value = entry.value;
      if (value is! Map) continue;

      final groups = _groupsFrom(value);
      if (groups.isEmpty) continue;

      built.add(_withParts(Subject(
        id: entry.key,
        title: _titles[entry.key] ?? _prettify(entry.key),
        groups: groups,
      )));
    }

    subjects = built;

    final meta = d['meta'];
    if (meta is Map) lastUpdated = '${meta['last_updated'] ?? ''}';
  }

  /// Part names for subjects that are split into sub-sections.
  static const Map<String, Map<String, String>> _partNames = {
    'grammar': {'en': 'Grammar', 'hi': '\u0935\u094d\u092f\u093e\u0915\u0930\u0923'},
    'vocabulary': {'en': 'Vocabulary', 'hi': '\u0936\u092c\u094d\u0926\u093e\u0935\u0932\u0940'},
    'literature': {'en': 'Literature', 'hi': '\u0938\u093e\u0939\u093f\u0924\u094d\u092f'},
  };

  /// If every group key looks like "part_class" (e.g. grammar_5) and the part
  /// is a known one, fold the flat group list into parts. Anything else is
  /// returned unchanged, so Science/Maths/SST keep working exactly as before.
  Subject _withParts(Subject subject) {
    final buckets = <String, List<SubjectGroup>>{};
    for (final g in subject.groups) {
      final i = g.key.lastIndexOf('_');
      if (i <= 0) return subject;
      final part = g.key.substring(0, i);
      if (!_partNames.containsKey(part)) return subject;
      buckets.putIfAbsent(part, () => []).add(g);
    }
    if (buckets.isEmpty) return subject;

    final parts = <SubjectPart>[];
    for (final entry in _partNames.entries) {
      final list = buckets[entry.key];
      if (list == null || list.isEmpty) continue;
      final renamed = <SubjectGroup>[];
      for (final g in list) {
        final cls = g.key.substring(g.key.lastIndexOf('_') + 1);
        renamed.add(SubjectGroup(
          key: g.key,
          names: {'en': 'Class $cls', 'hi': '\u0915\u0915\u094d\u0937\u093e $cls'},
          icon: g.icon,
          questions: g.questions,
        ));
      }
      renamed.sort((a, b) {
        final ai = int.tryParse(a.key.substring(a.key.lastIndexOf('_') + 1)) ?? 0;
        final bi = int.tryParse(b.key.substring(b.key.lastIndexOf('_') + 1)) ?? 0;
        return ai.compareTo(bi);
      });
      parts.add(SubjectPart(id: entry.key, names: entry.value, groups: renamed));
    }
    if (parts.isEmpty) return subject;

    return Subject(
      id: subject.id,
      title: subject.title,
      groups: const [],
      parts: parts,
    );
  }

  /// Handles both JSON shapes:
  ///  - grouped  : { "values": { "name": {...}, "icon": "..", "qs": [ ... ] }, ... }
  ///  - classed  : { "5": [ ... ], "6": [ ... ], ... }
  List<SubjectGroup> _groupsFrom(Map<dynamic, dynamic> subjectMap) {
    final grouped = subjectMap.values
        .any((v) => v is Map && v['qs'] is List);

    final groups = <SubjectGroup>[];

    if (grouped) {
      for (final e in subjectMap.entries) {
        final v = e.value;
        if (v is! Map) continue;
        final names = <String, String>{};
        final nm = v['name'];
        if (nm is Map) {
          nm.forEach((k, val) => names['$k'] = '$val');
        }
        if (names.isEmpty) names['en'] = _prettify('${e.key}');
        groups.add(SubjectGroup(
          key: '${e.key}',
          names: names,
          icon: '${v['icon'] ?? ''}',
          questions: _questionsOf(v['qs']),
        ));
      }
    } else {
      for (final e in subjectMap.entries) {
        final v = e.value;
        if (v is! List) continue;
        groups.add(SubjectGroup(
          key: '${e.key}',
          names: {'en': 'Class ${e.key}'},
          icon: '',
          questions: _questionsOf(v),
        ));
      }
      groups.sort((a, b) {
        final ai = int.tryParse(a.key) ?? 0;
        final bi = int.tryParse(b.key) ?? 0;
        return ai.compareTo(bi);
      });
    }

    groups.removeWhere((g) => g.questions.isEmpty);
    return groups;
  }

  /// Merge one section of a data file into the bank that is being built.
  /// Class lists and {name, qs} groups are appended, anything else replaced.
  void _mergeSection(Map<String, dynamic> into, String key, dynamic value) {
    final current = into[key];
    if (current is Map && value is Map) {
      final dst = Map<String, dynamic>.from(current);
      value.forEach((g, item) {
        final have = dst['$g'];
        if (have is List && item is List) {
          dst['$g'] = [...have, ...item];
        } else if (have is Map &&
            item is Map &&
            have['qs'] is List &&
            item['qs'] is List) {
          dst['$g'] = {
            ...have,
            ...item,
            'qs': [...(have['qs'] as List), ...(item['qs'] as List)],
          };
        } else {
          dst['$g'] = item;
        }
      });
      into[key] = dst;
    } else {
      into[key] = value;
    }
  }

  /// Parse a question list. A single malformed item must never blank the app,
  /// so each one is parsed defensively and skipped when it does not fit.
  List<Question> _questionsOf(dynamic list) {
    final out = <Question>[];
    if (list is List) {
      for (final e in list) {
        if (e is Map) {
          final q = Question.tryFromJson(Map<String, dynamic>.from(e));
          if (q != null) out.add(q);
        }
      }
    }
    return out;
  }

  int _classOf(String key) {
    final i = key.lastIndexOf('_');
    return int.tryParse(i >= 0 ? key.substring(i + 1) : key) ?? 0;
  }

  /// Every question of one class across all subjects - used by Test Series.
  List<Question> questionsForClass(int cls) {
    final out = <Question>[];
    for (final s in subjects) {
      if (s.parts.isNotEmpty) {
        for (final p in s.parts) {
          for (final g in p.groups) {
            if (_classOf(g.key) == cls) out.addAll(g.questions);
          }
        }
      } else {
        for (final g in s.groups) {
          if (_classOf(g.key) == cls) out.addAll(g.questions);
        }
      }
    }
    return out;
  }

  String _prettify(String key) {
    if (key.isEmpty) return key;
    return key[0].toUpperCase() + key.substring(1).replaceAll('_', ' ');
  }
}
