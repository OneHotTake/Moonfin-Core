import 'package:server_core/server_core.dart';

import '../models/aggregated_item.dart';

/// A sports replay uses the server's normal Series, Season and Episode items.
class SportsReplayLibrary {
  const SportsReplayLibrary({
    required this.id,
    required this.serverId,
    required this.items,
  });

  final String id;
  final String serverId;
  final ItemsApi items;

  static const _window = 20;
  static const _imageFields = 'PrimaryImageAspectRatio';
  static const _episodeTypes = ['Episode'];

  Future<({List<AggregatedItem> latest, List<AggregatedItem> series})>
  browse() async {
    final (recent, leagues) = await (
      items.getRecentlyReleasedItems(
        parentId: id,
        includeItemTypes: _episodeTypes,
        limit: _window,
        fields: _imageFields,
        recursive: true,
      ),
      items.getItems(
        parentId: id,
        includeItemTypes: const ['Series'],
        fields: _imageFields,
        recursive: true,
        sortBy: 'SortName',
        sortOrder: 'Ascending',
        enableTotalRecordCount: false,
      ),
    ).wait;
    final series = _read(leagues, 'Series');
    final listed = _read(recent, 'Episode');
    if (listed.isNotEmpty || series.isEmpty) {
      return (latest: listed, series: series);
    }
    return (latest: await _recentFromSeries(series), series: series);
  }

  // Some Jellyfin-compatible servers list episodes only through Shows.
  // Batch the fallback to avoid flooding a server with a request per league.
  Future<List<AggregatedItem>> _recentFromSeries(
    List<AggregatedItem> series,
  ) async {
    final now = DateTime.now();
    final episodes = <String, AggregatedItem>{};
    const parallel = 4;
    for (var index = 0; index < series.length; index += parallel) {
      final responses = await Future.wait(
        series
            .skip(index)
            .take(parallel)
            .map(
              (league) => items.getEpisodes(league.id, fields: _imageFields),
            ),
      );
      for (final response in responses) {
        for (final episode in _read(response, 'Episode')) {
          final date = episode.premiereDate;
          if (date != null && !date.isAfter(now)) {
            episodes.putIfAbsent(episode.id, () => episode);
          }
        }
      }
    }
    final recent = episodes.values.toList()
      ..sort((a, b) {
        final byDate = b.premiereDate!.compareTo(a.premiereDate!);
        return byDate == 0 ? a.id.compareTo(b.id) : byDate;
      });
    return recent.take(_window).toList(growable: false);
  }

  Future<List<AggregatedItem>> resume(
    Future<List<AggregatedItem>> leagues,
  ) async {
    final (response, series) = await (
      items.getResumeItems(
        parentId: id,
        includeItemTypes: _episodeTypes,
        limit: _window,
        fields: _imageFields,
      ),
      leagues,
    ).wait;
    // A compatible server can ignore ParentId on Resume. Keep only episodes
    // tied to a series that the selected library actually returned.
    final allowed = series.map((item) => item.id).toSet();
    return _read(response, 'Episode')
        .where((item) => allowed.contains(item.rawData['SeriesId']?.toString()))
        .toList(growable: false);
  }

  List<AggregatedItem> _read(Map<String, dynamic> response, String type) {
    final seen = <String>{};
    final parsed = <AggregatedItem>[];
    for (final raw in response['Items'] as List? ?? const []) {
      if (raw is! Map<String, dynamic> || raw['Type'] != type) continue;
      final itemId = raw['Id']?.toString() ?? '';
      if (itemId.isEmpty || !seen.add(itemId)) continue;
      parsed.add(AggregatedItem(id: itemId, serverId: serverId, rawData: raw));
    }
    return parsed;
  }
}
