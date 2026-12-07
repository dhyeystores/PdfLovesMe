import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class ToolPrefsService {
  static const _starredKey = 'mypdf_starred_tools';
  static const _recentKey = 'mypdf_recent_tools';
  static const _countsKey = 'mypdf_tool_counts';

  static Future<Set<String>> getStarred() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_starredKey) ?? const <String>[]).toSet();
  }

  static Future<Set<String>> toggleStar(String toolId) async {
    final prefs = await SharedPreferences.getInstance();
    final set = (prefs.getStringList(_starredKey) ?? const <String>[]).toSet();
    if (set.contains(toolId)) {
      set.remove(toolId);
    } else {
      set.add(toolId);
    }
    await prefs.setStringList(_starredKey, set.toList());
    return set;
  }

  static Future<void> recordUsage(String toolId) async {
    final prefs = await SharedPreferences.getInstance();

    final recents = (prefs.getStringList(_recentKey) ?? const <String>[]).toList();
    recents.remove(toolId);
    recents.insert(0, toolId);
    if (recents.length > 10) {
      recents.removeRange(10, recents.length);
    }
    await prefs.setStringList(_recentKey, recents);

    final rawCounts = prefs.getString(_countsKey);
    final Map<String, dynamic> counts = rawCounts != null ? jsonDecode(rawCounts) : {};
    counts[toolId] = ((counts[toolId] as int?) ?? 0) + 1;
    await prefs.setString(_countsKey, jsonEncode(counts));
  }

  static Future<List<String>> getMostUsedAndRecent({int limit = 6}) async {
    final prefs = await SharedPreferences.getInstance();
    final recents = prefs.getStringList(_recentKey) ?? const <String>[];
    final rawCounts = prefs.getString(_countsKey);
    final Map<String, dynamic> counts = rawCounts != null ? jsonDecode(rawCounts) : {};

    final combined = <String>{...recents, ...counts.keys}.toList();
    combined.sort((a, b) {
      final ca = (counts[a] as int?) ?? 0;
      final cb = (counts[b] as int?) ?? 0;
      if (cb != ca) return cb.compareTo(ca);
      final ia = recents.indexOf(a);
      final ib = recents.indexOf(b);
      return (ia == -1 ? 999 : ia).compareTo(ib == -1 ? 999 : ib);
    });
    return combined.take(limit).toList();
  }
}
