import 'dart:convert';

import '../models/aggregated_item.dart';

/// The last edition explicitly selected on this device for each replay.
class ReplayEditions {
  ReplayEditions.decode(String value) {
    if (value.isEmpty) return;
    try {
      final data = jsonDecode(value);
      if (data is! Map) return;
      for (final entry in data.entries) {
        if (entry.key is String && entry.value is String) {
          _choices[entry.key as String] = entry.value as String;
        }
      }
    } on FormatException {
      // Older or invalid settings leave the item's default available.
    }
  }

  /// The server's descriptive label can also contain a long filename and
  /// size. Let the picker subtitle carry the technical details.
  static String displayName(String label) {
    final pieces = label.split(' · ');
    final edition = pieces.first.toLowerCase();
    if (pieces.length > 2 &&
        (edition == 'full game' || edition == 'condensed') &&
        RegExp(r'^\d{3,4}p$').hasMatch(pieces[1])) {
      return '${pieces.first} · ${pieces[1]}';
    }
    return label;
  }

  static const _historySize = 100;
  final _choices = <String, String>{};

  String _key(AggregatedItem item) => jsonEncode([item.serverId, item.id]);

  String? preferredSource(AggregatedItem item) {
    final id = _choices[_key(item)];
    if (id == null) return null;
    return item.mediaSources.any((source) => source['Id']?.toString() == id)
        ? id
        : null;
  }

  void select(AggregatedItem item, String sourceId) {
    final key = _key(item);
    _choices.remove(key);
    _choices[key] = sourceId;
    while (_choices.length > _historySize) {
      _choices.remove(_choices.keys.first);
    }
  }

  String encode() => jsonEncode(_choices);
}
