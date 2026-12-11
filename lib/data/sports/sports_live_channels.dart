import 'package:server_core/server_core.dart';

import 'sports_schedule.dart';

typedef SportsChannel = ({String id, String name});
typedef SportsAiring = ({
  SportsChannel channel,
  Map<String, dynamic> program,
  DateTime start,
});
const _kickoffWindow = Duration(minutes: 90);

/// Only returns a live programme when the existing guide names both teams
/// exactly, starts around kickoff and is currently airing.
Future<List<SportsChannel>> channelsForSportsGame(
  LiveTvApi api,
  SportsGame game,
  DateTime now,
) async {
  final airings = await liveAiringsForSportsGame(api, game, now);
  return {for (final airing in airings) airing.channel.id: airing.channel}
      .values
      .toList(growable: false);
}

Future<List<SportsAiring>> liveAiringsForSportsGame(
  LiveTvApi api,
  SportsGame game,
  DateTime now,
) {
  if (game.state != SportsGameState.live) return Future.value(const []);
  return _matchingAirings(
    api,
    now.subtract(const Duration(seconds: 1)),
    now.add(const Duration(seconds: 1)),
    (program) => matchesSportsBroadcast(game, program, now),
  );
}

Future<List<SportsChannel>> channelsWithMatchingProgram(
  LiveTvApi api,
  DateTime now,
  bool Function(Map program) matches,
) async {
  final airings = await _matchingAirings(
    api,
    now.subtract(const Duration(seconds: 1)),
    now.add(const Duration(seconds: 1)),
    matches,
  );
  return {for (final airing in airings) airing.channel.id: airing.channel}
      .values
      .toList(growable: false);
}

Future<List<SportsAiring>> recordingAiringsForSportsGame(
  LiveTvApi api,
  SportsGame game,
  DateTime now,
) {
  if (!game.timeConfirmed ||
      (game.state != SportsGameState.live &&
          game.state != SportsGameState.upcoming) ||
      game.start.add(_kickoffWindow).isBefore(now) &&
          game.state == SportsGameState.upcoming) {
    return Future.value(const []);
  }
  return _matchingAirings(
    api,
    game.start.subtract(_kickoffWindow),
    game.start.add(_kickoffWindow),
    (row) => matchesSportsRecording(game, row, now),
  );
}

bool matchesSportsRecording(SportsGame game, Map row, DateTime now) {
  final start = DateTime.tryParse(row['StartDate']?.toString() ?? '');
  final end = DateTime.tryParse(row['EndDate']?.toString() ?? '');
  return game.timeConfirmed &&
      (game.state == SportsGameState.live ||
          game.state == SportsGameState.upcoming) &&
      (row['Id']?.toString().isNotEmpty ?? false) &&
      start != null &&
      end != null &&
      (game.state == SportsGameState.live || start.isAfter(now)) &&
      end.isAfter(now) &&
      end.isAfter(start) &&
      start.difference(game.start).abs() <= _kickoffWindow &&
      _matchesTeams(game, row);
}

Future<List<SportsAiring>> _matchingAirings(
  LiveTvApi api,
  DateTime start,
  DateTime end,
  bool Function(Map program) matches,
) async {
  final channels = <String, SportsChannel>{};
  const pageSize = 100;
  for (var start = 0; ; start += pageSize) {
    final page = await api.getChannels(
      startIndex: start,
      limit: pageSize,
      enableTotalRecordCount: true,
    );
    final rows = (page['Items'] as List? ?? const []).whereType<Map>();
    var added = 0;
    for (final row in rows) {
      final id = row['Id']?.toString();
      final name = row['Name']?.toString();
      if (id == null || name == null || channels.containsKey(id)) continue;
      channels[id] = (id: id, name: name);
      added++;
    }
    final total = page['TotalRecordCount'];
    if (added < pageSize || (total is int && channels.length >= total)) break;
  }
  final found = <(String, String?), SportsAiring>{};
  final ids = channels.keys.toList(growable: false);
  for (var offset = 0; offset < ids.length; offset += 60) {
    final batch = ids.skip(offset).take(60).toList(growable: false);
    final guide = await api.getGuide(
      channelIds: batch,
      startDate: start,
      endDate: end,
      fields: 'EpisodeTitle,Genres',
      enableImages: false,
      enableUserData: false,
    );
    for (final row in (guide['Items'] as List? ?? const []).whereType<Map>()) {
      final channel = channels[row['ChannelId']?.toString()];
      if (channel == null || !matches(row)) continue;
      final kickoff = DateTime.tryParse(row['StartDate']?.toString() ?? '');
      if (kickoff == null) continue;
      found[(channel.id, row['Id']?.toString())] = (
        channel: channel,
        program: Map<String, dynamic>.from(row),
        start: kickoff,
      );
    }
  }
  return found.values.toList(growable: false);
}

bool matchesSportsBroadcast(SportsGame game, Map row, DateTime now) {
  if (game.state != SportsGameState.live || !game.timeConfirmed) return false;
  final start = DateTime.tryParse(row['StartDate']?.toString() ?? '');
  final end = DateTime.tryParse(row['EndDate']?.toString() ?? '');
  if (start == null ||
      end == null ||
      start.isAfter(now) ||
      !end.isAfter(now) ||
      start.difference(game.start).abs() > _kickoffWindow) {
    return false;
  }
  return _matchesTeams(game, row);
}

bool _matchesTeams(SportsGame game, Map row) {
  if (row['IsRepeat'] == true) return false;
  final genres = row['Genres'] as List? ?? const [];
  final description = [row['Name'], ...genres].join(' ').toLowerCase();
  if (!game.league.guideNamesSport(description)) return false;

  Set<String> names(SportsTeam team) {
    final guideAlias = switch ((game.league, team.id)) {
      (SportsLeague.bundesliga, '127') => 'Hamburger SV',
      (SportsLeague.bundesliga, '133') => 'FC Schalke 04',
      _ => null,
    };
    return {team.name, team.shortName, ?guideAlias}.map(_canonical).toSet();
  }

  final homeNames = names(game.home);
  final awayNames = names(game.away);
  for (final value in [row['EpisodeTitle'], row['Name']].whereType<String>()) {
    final teams = value
        .split(':')
        .last
        .split(RegExp(r'\s+(?:at|vs\.?|versus|@)\s+', caseSensitive: false));
    if (teams.length != 2) continue;
    final first = _canonical(teams[0]);
    final second = _canonical(teams[1]);
    if ((homeNames.contains(first) && awayNames.contains(second)) ||
        (awayNames.contains(first) && homeNames.contains(second))) {
      return true;
    }
  }
  return false;
}

String _canonical(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[’\x27.]'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
