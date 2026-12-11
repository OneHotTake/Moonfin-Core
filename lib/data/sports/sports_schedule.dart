import 'dart:convert';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:http/http.dart' as http;

enum SportsLeague {
  nfl('NFL', 'football', 'nfl'),
  collegeFootball('College Football', 'football', 'college-football'),
  wnba('WNBA', 'basketball', 'wnba'),
  nba('NBA', 'basketball', 'nba'),
  mensCollegeBasketball(
    'Men’s College Basketball',
    'basketball',
    'mens-college-basketball',
  ),
  womensCollegeBasketball(
    'Women’s College Basketball',
    'basketball',
    'womens-college-basketball',
  ),
  mlb('MLB', 'baseball', 'mlb'),
  nhl('NHL', 'hockey', 'nhl'),
  mls('MLS', 'soccer', 'usa.1'),
  premierLeague('Premier League', 'soccer', 'eng.1'),
  championship('EFL Championship', 'soccer', 'eng.2'),
  laLiga('La Liga', 'soccer', 'esp.1'),
  bundesliga('Bundesliga', 'soccer', 'ger.1'),
  serieA('Serie A', 'soccer', 'ita.1'),
  ligue1('Ligue 1', 'soccer', 'fra.1'),
  championsLeague('UEFA Champions League', 'soccer', 'uefa.champions'),
  europaLeague('UEFA Europa League', 'soccer', 'uefa.europa'),
  worldCup('FIFA World Cup', 'soccer', 'fifa.world'),
  euros('UEFA European Championship', 'soccer', 'uefa.euro'),
  ligaMx('Liga MX', 'soccer', 'mex.1');

  const SportsLeague(this.label, this.sport, this.slug);

  final String label;
  final String sport;
  final String slug;

  // The same schools play multiple sports. Require a guide hint for
  // college fixtures, including gender for women's basketball.
  bool guideNamesSport(String description) => switch (this) {
    collegeFootball =>
      description.contains('college football') ||
          description.contains('ncaa football'),
    mensCollegeBasketball =>
      (description.contains('college basketball') ||
              description.contains('ncaa basketball')) &&
          (description.contains("men's") || description.contains('men’s')) &&
          !description.contains('women'),
    womensCollegeBasketball =>
      (description.contains('college basketball') ||
              description.contains('ncaa basketball')) &&
          description.contains('women'),
    _ => true,
  };
}

typedef SportsTeam = ({
  String id,
  String name,
  String shortName,
  String abbreviation,
});

enum SportsGameState { upcoming, live, finished, postponed }

class SportsGame {
  const SportsGame({
    required this.id,
    required this.league,
    required this.start,
    required this.state,
    required this.home,
    required this.away,
    required this.homeScore,
    required this.awayScore,
    required this.status,
    required this.venue,
    this.homeColor,
    this.awayColor,
    this.timeConfirmed = true,
  });

  final String id;
  final SportsLeague league;
  final DateTime start;
  final SportsGameState state;
  final SportsTeam home;
  final SportsTeam away;
  final String? homeScore;
  final String? awayScore;
  final String status;
  final String? venue;
  final int? homeColor;
  final int? awayColor;
  final bool timeConfirmed;

  String get matchup => '${away.name} @ ${home.name}';

  bool features(Set<String> followed) =>
      followed.contains(sportsTeamKey(league, home.id)) ||
      followed.contains(sportsTeamKey(league, away.id));
}

Set<String> sportsFollowIds(String value) =>
    value.split(',').where((id) => id.isNotEmpty).toSet();

String sportsTeamKey(SportsLeague league, String id) => '${league.name}:$id';

typedef SportsStanding = ({String team, String record, String? group});
typedef SportsGameFact = ({String name, String value});
typedef SportsGameStat = ({String label, String? away, String? home});

class SportsGameDetails {
  const SportsGameDetails({
    required this.leaders,
    required this.stats,
    required this.lineups,
    required this.plays,
  });

  final List<SportsGameFact> leaders;
  final List<SportsGameStat> stats;
  final List<SportsGameFact> lineups;
  final List<SportsGameFact> plays;
}

class SportsSchedule {
  SportsSchedule(this._client, {Uri? feed}) : _feed = feed ?? configuredFeed;

  static final Uri? configuredFeed = feedOrigin(
    const String.fromEnvironment(
      'MOONFIN_SPORTS_FEED',
      defaultValue: 'https://site.api.espn.com',
    ),
  );

  static Uri? feedOrigin(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        (uri.scheme != 'https' &&
            !(kDebugMode && uri.scheme == 'http' && uri.host == '127.0.0.1')) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    return uri;
  }

  final http.Client _client;
  final Uri? _feed;
  final _calendar =
      <
        (SportsLeague, String),
        ({DateTime fetchedAt, Future<List<SportsGame>> games})
      >{};

  Future<List<SportsGame>> followedFixtures(
    Set<String> teams,
    Set<String> leagues,
    DateTime now, {
    bool includeResults = true,
  }) async {
    final requested = <SportsLeague>[
      for (final league in SportsLeague.values)
        if (leagues.contains(league.name) ||
            teams.any((id) => id.startsWith('${league.name}:')))
          league,
    ];
    final games = <SportsGame>[];
    Exception? failure;
    var completed = 0;
    // Each competition needs several date requests. Limit concurrency when
    // profiles follow many competitions and keep the leagues that respond.
    const concurrentLeagues = 3;
    for (
      var offset = 0;
      offset < requested.length;
      offset += concurrentLeagues
    ) {
      await Future.wait([
        for (final league in requested.skip(offset).take(concurrentLeagues))
          () async {
            try {
              final leagueFollowed = leagues.contains(league.name);
              final rows = leagueFollowed
                  ? await fixtures(league, now, includeResults: includeResults)
                  : await _teamFixtures(
                      league,
                      now,
                      teams,
                      includeResults: includeResults,
                    );
              completed++;
              games.addAll(rows);
            } on Exception catch (error) {
              failure ??= error;
            }
          }(),
      ]);
    }
    if (completed == 0 && failure != null) throw failure!;
    return games..sort((a, b) => a.start.compareTo(b.start));
  }

  Future<List<SportsGame>> fixtures(
    SportsLeague league,
    DateTime now, {
    bool includeResults = true,
  }) async {
    final today = now.toUtc();
    final first = includeResults
        ? today.subtract(const Duration(days: 3))
        : today;
    final last = today.add(const Duration(days: 7));
    final calendarRequest = _calendarGames(league, today, {
      _month(first),
      _month(last),
    });
    final [calendar, earlier, current] = await Future.wait([
      calendarRequest,
      if (today.hour < 9)
        _scoreboard(
          league,
          day: _day(today.subtract(const Duration(days: 1))),
        ).onError<Exception>((_, _) => const [])
      else
        Future.value(const <SportsGame>[]),
      _scoreboard(league, day: _day(today)).onError<Exception>((
        error,
        stack,
      ) async {
        if ((await calendarRequest).isEmpty) {
          Error.throwWithStackTrace(error, stack);
        }
        return const [];
      }),
    ]);
    final schedule = calendar.where(
      (game) =>
          game.state != SportsGameState.live &&
          (game.state != SportsGameState.upcoming ||
              !game.start.isBefore(today)),
    );
    return _fixtureWindow(
      [...schedule, ...earlier, ...current],
      today,
      includeResults,
    );
  }

  Future<List<SportsGame>> _calendarGames(
    SportsLeague league,
    DateTime now,
    Set<String> months,
  ) async {
    _calendar.removeWhere(
      (_, value) =>
          now.difference(value.fetchedAt) >= const Duration(minutes: 10),
    );
    final schedules = await Future.wait([
      for (final month in months)
        (_calendar.putIfAbsent((league, month), () {
          final games = _scoreboard(league, day: month);
          return (fetchedAt: now, games: games);
        }).games).onError<Exception>((_, _) {
          _calendar.remove((league, month));
          return const [];
        }),
    ]);
    return schedules.expand((games) => games).toList(growable: false);
  }

  static String _month(DateTime date) => _day(date).substring(0, 6);

  Future<List<SportsGame>> gamesForTeam(
    SportsLeague league,
    SportsTeam team,
    DateTime now,
  ) => _teamFixtures(
    league,
    now,
    {sportsTeamKey(league, team.id)},
    includeResults: true,
    wholeSchedule: true,
  );

  Future<bool> confirmGameTime(SportsGame game) async {
    final day = _day(game.start.toUtc());
    final games = await _scoreboard(game.league, day: day);
    return games.any(
      (current) =>
          game.id == current.id &&
          current.timeConfirmed &&
          (current.state == SportsGameState.live ||
              current.state == SportsGameState.upcoming) &&
          current.start.isAtSameMomentAs(game.start),
    );
  }

  Future<List<SportsGame>> _teamFixtures(
    SportsLeague league,
    DateTime now,
    Set<String> teams, {
    required bool includeResults,
    bool wholeSchedule = false,
  }) async {
    // College football scoreboards can omit followed teams. The team route
    // lets the feed return that team's own schedule and stable event IDs.
    if (league != SportsLeague.nfl &&
        league != SportsLeague.collegeFootball &&
        league != SportsLeague.wnba) {
      final rows = await fixtures(league, now, includeResults: includeResults);
      return rows.where((game) => game.features(teams)).toList(growable: false);
    }
    final prefix = '${league.name}:';
    final games = <SportsGame>[];
    Exception? failed;
    var responded = false;
    for (final key in teams.where((id) => id.startsWith(prefix))) {
      final team = key.substring(prefix.length);
      if (!RegExp(r'^[0-9]+$').hasMatch(team)) continue;
      try {
        final response = await _get(league, 'schedule', teamId: team);
        final rows = _objects(response['events'])
            .map((event) => _game(league, event))
            .nonNulls
            .where((game) => game.features({key}));
        games.addAll(rows);
        responded = true;
      } on Exception catch (error) {
        failed ??= error;
      }
    }
    if (!responded && failed != null) throw failed;
    return _fixtureWindow(
      games,
      now.toUtc(),
      includeResults,
      wholeSchedule: wholeSchedule,
    );
  }

  List<SportsGame> _fixtureWindow(
    Iterable<SportsGame> games,
    DateTime today,
    bool includeResults, {
    bool wholeSchedule = false,
  }) {
    final start = today.subtract(const Duration(days: 3));
    final end = today.add(const Duration(days: 7));
    final distinct = {
      for (final game in games)
        if (!game.start.isBefore(start) &&
            (wholeSchedule || !game.start.isAfter(end)) &&
            (includeResults || game.state != SportsGameState.finished))
          game.id: game,
    };
    return distinct.values.toList()..sort((a, b) => a.start.compareTo(b.start));
  }

  Future<List<SportsGame>> _scoreboard(
    SportsLeague league, {
    String? day,
  }) async {
    final response = await _get(
      league,
      'scoreboard',
      query: {
        'dates': ?day,
        'limit': '300',
        if (league == SportsLeague.collegeFootball) 'groups': '80',
      },
    );
    if (response['events'] is! List) {
      throw const FormatException('Invalid scoreboard response');
    }
    return _objects(response['events'])
        .map((event) => _game(league, event))
        .nonNulls
        .toList(growable: false);
  }

  static String _day(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}'
      '${date.month.toString().padLeft(2, '0')}'
      '${date.day.toString().padLeft(2, '0')}';

  Future<List<SportsTeam>> teams(SportsLeague league) async {
    final response = await _get(league, 'teams', query: {'limit': '500'});
    final teams = _objects(response['sports'])
        .expand((sport) => _objects(sport['leagues']))
        .expand((league) => _objects(league['teams']))
        .map((entry) => _team(_object(entry['team'])))
        .nonNulls
        .toList();
    teams.sort((a, b) => a.name.compareTo(b.name));
    return teams;
  }

  Future<List<SportsStanding>> standings(SportsLeague league) async {
    final response = await _get(league, 'standings', site: false);
    final rows = <SportsStanding>[];
    void visit(Map<String, dynamic> node, [String? parent]) {
      final label = node['shortName']?.toString() ?? node['name']?.toString();
      final group = label == null || label.isEmpty ? parent : label;
      final nflRows = <({SportsStanding row, int? seed, int order})>[];
      for (final row in _objects(_object(node['standings'])['entries'])) {
        final team = _team(_object(row['team']));
        final stats = _objects(row['stats']);
        final table = {
          for (final stat in stats) stat['name']: stat['displayValue'],
        };
        final nflRecord = [
          table['wins'],
          table['losses'],
          table['ties'],
        ].whereType<String>().toList();
        final record = league == SportsLeague.nfl && nflRecord.length == 3
            ? nflRecord.join('-')
            : league.sport == 'soccer'
            ? [
                table['overall'],
                if (table['points'] != null) '${table['points']} pts',
              ].whereType<String>().join(' · ')
            : table['overall']?.toString();
        if (team != null && record != null && record.isNotEmpty) {
          final standing = (team: team.name, record: record, group: group);
          if (league != SportsLeague.nfl) {
            rows.add(standing);
            continue;
          }
          final seed = int.tryParse(table['playoffSeed']?.toString() ?? '');
          nflRows.add((
            row: standing,
            seed: seed != null && seed > 0 ? seed : null,
            order: nflRows.length,
          ));
        }
      }
      nflRows.sort((a, b) {
        final bySeed = (a.seed ?? double.infinity).compareTo(
          b.seed ?? double.infinity,
        );
        return bySeed == 0 ? a.order.compareTo(b.order) : bySeed;
      });
      rows.addAll(nflRows.map((entry) => entry.row));
      for (final child in _objects(node['children'])) {
        visit(child, group);
      }
    }

    visit(response);
    return rows;
  }

  Future<SportsGameDetails> details(SportsGame game) async {
    final response = await _get(
      game.league,
      'summary',
      query: {'event': game.id},
    );

    const seasonAverageKeys = {
      'totalPointsPerGame',
      'yardsPerGame',
      'passingYardsPerGame',
      'rushingYardsPerGame',
      'totalPointsPerGameAllowed',
      'yardsPerGameAllowed',
      'passingYardsPerGameAllowed',
      'rushingYardsPerGameAllowed',
    };
    final pregame = game.state == SportsGameState.upcoming;
    final leaders = <SportsGameFact>[];
    for (final team in _objects(pregame ? null : response['leaders'])) {
      for (final category in _objects(team['leaders'])) {
        final player = _objects(category['leaders']).firstOrNull;
        final athlete = _object(player?['athlete'])['displayName'];
        final value = player?['displayValue'];
        final name = category['displayName'];
        if (athlete is String && value is String && name is String) {
          leaders.add((name: name, value: '$athlete · $value'));
        }
      }
    }

    final boxScore = _object(response['boxscore']);
    final stats = <String, ({String label, String? away, String? home})>{};
    for (final entry in _objects(boxScore['teams'])) {
      final team = _team(_object(entry['team']));
      if (team == null ||
          (team.id != game.home.id && team.id != game.away.id)) {
        continue;
      }
      for (final row in _objects(entry['statistics'])) {
        final key = row['name'] ?? row['abbreviation'] ?? row['label'];
        final label = row['label'] ?? row['displayName'];
        final value = row['displayValue']?.toString();
        if (key is! String ||
            label is! String ||
            value == null ||
            (pregame && !seasonAverageKeys.contains(key))) {
          continue;
        }
        final cached = stats[key];
        stats[key] = team.id == game.away.id
            ? (label: label, away: value, home: cached?.home)
            : (label: label, away: cached?.away, home: value);
      }
    }

    final lineups = <String, SportsGameFact>{};
    void addLineup(
      Map<String, dynamic> entry,
      Iterable<Map<String, dynamic>> athletes,
    ) {
      final team = _team(_object(entry['team']));
      if (team == null ||
          (team.id != game.home.id && team.id != game.away.id)) {
        return;
      }
      final starters = athletes
          .where((player) => player['starter'] == true)
          .map((player) => _object(player['athlete'])['displayName'])
          .whereType<String>()
          .where((name) => name.isNotEmpty)
          .toSet();
      if (starters.isEmpty) return;
      final formation = entry['formation'];
      lineups.putIfAbsent(
        team.id,
        () => (
          name: [team.name, if (formation is String) formation].join(' · '),
          value: starters.join(', '),
        ),
      );
    }

    for (final entry in _objects(response['rosters'])) {
      addLineup(entry, _objects(entry['roster']));
    }
    for (final entry in _objects(boxScore['players'])) {
      addLineup(
        entry,
        _objects(entry['statistics'])
            .expand((section) => _objects(section['athletes'])),
      );
    }

    final rawPlays = _objects(response['plays']);
    final soccerEvents = _objects(response['keyEvents']);
    final drives = _object(response['drives']);
    final timeline = rawPlays.isNotEmpty
        ? rawPlays
        : soccerEvents.isNotEmpty
        ? soccerEvents
        : [
            for (final drive in _objects(drives['previous']))
              ..._objects(drive['plays']),
            ..._objects(_object(drives['current'])['plays']),
          ];
    final plays = <SportsGameFact>[];
    for (final play in timeline.toList(growable: false).reversed) {
      final summary = play['text'] ?? play['shortText'];
      if (summary is! String || summary.isEmpty) continue;
      final clock = _object(play['clock'])['displayValue'];
      final period = _object(play['period'])['displayValue'];
      plays.add((
        name: [
          period,
          clock,
        ].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
        value: summary,
      ));
    }
    return SportsGameDetails(
      leaders: leaders,
      stats: stats.values.toList(growable: false),
      lineups: pregame ? const [] : lineups.values.toList(growable: false),
      plays: pregame ? const [] : plays,
    );
  }

  Future<Map<String, dynamic>> _get(
    SportsLeague league,
    String resource, {
    Map<String, String>? query,
    bool site = true,
    String? teamId,
  }) async {
    final feed = _feed;
    if (feed == null) {
      throw http.ClientException('Sports metadata feed is not configured');
    }
    final uri = feed.replace(
      host: !site && feed.host == 'site.api.espn.com'
          ? 'site.web.api.espn.com'
          : feed.host,
      pathSegments: [
        ...feed.pathSegments.where((segment) => segment.isNotEmpty),
        'apis',
        if (site) 'site',
        'v2',
        'sports',
        league.sport,
        league.slug,
        if (teamId != null) ...['teams', teamId],
        resource,
      ],
      queryParameters: query,
    );
    final response = await _fetch(uri);
    if (response.statusCode != 200) {
      throw http.ClientException('Sports feed HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Expected a sports response object');
    }
    return decoded;
  }

  Future<http.Response> _fetch(Uri uri) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final response = await _client
            .get(uri, headers: const {'Accept': 'application/json'})
            .timeout(const Duration(seconds: 5));
        if (attempt == 1 || response.statusCode < 500) return response;
      } on Exception {
        if (attempt == 1) rethrow;
      }
    }
  }

  static SportsGame? _game(SportsLeague league, Map<String, dynamic> event) {
    final id = event['id']?.toString();
    final time = DateTime.tryParse(event['date']?.toString() ?? '');
    final match = _objects(event['competitions']).firstOrNull;
    if (id == null || time == null || match == null) return null;
    final competitors = _objects(match['competitors']);
    final home = competitors
        .where((team) => team['homeAway'] == 'home')
        .firstOrNull;
    final away = competitors
        .where((team) => team['homeAway'] == 'away')
        .firstOrNull;
    final homeTeam = _team(_object(home?['team']));
    final awayTeam = _team(_object(away?['team']));
    if (homeTeam == null || awayTeam == null) return null;
    final status = _object(_object(match['status'] ?? event['status'])['type']);
    final statusName = status['name']?.toString().toUpperCase() ?? '';
    final interrupted =
        status['state'] == 'post' && status['completed'] == false ||
        const [
          'POSTPONED',
          'CANCELLED',
          'CANCELED',
          'ABANDONED',
          'SUSPENDED',
        ].any(statusName.contains);
    final state = switch (status['state']) {
      _ when interrupted => SportsGameState.postponed,
      'in' => SportsGameState.live,
      'post' => SportsGameState.finished,
      _ => SportsGameState.upcoming,
    };
    return SportsGame(
      id: id,
      league: league,
      start: time,
      state: state,
      home: homeTeam,
      away: awayTeam,
      homeScore: state == SportsGameState.upcoming
          ? null
          : home?['score']?.toString(),
      awayScore: state == SportsGameState.upcoming
          ? null
          : away?['score']?.toString(),
      status: status['shortDetail']?.toString() ?? '',
      venue: _object(match['venue'])['fullName']?.toString(),
      homeColor: _teamColor(home),
      awayColor: _teamColor(away),
      timeConfirmed:
          status['timeValid'] != false &&
          match['timeValid'] != false &&
          event['timeValid'] != false,
    );
  }

  static int? _teamColor(Map<String, dynamic>? competitor) {
    final value = _object(competitor?['team'])['color'];
    if (value is! String || !RegExp(r'^[a-fA-F0-9]{6}$').hasMatch(value)) {
      return null;
    }
    return 0xFF000000 | int.parse(value, radix: 16);
  }

  static SportsTeam? _team(Map<String, dynamic> value) {
    final id = value['id']?.toString() ?? '';
    final name = value['displayName']?.toString() ?? '';
    if (id.isEmpty || name.isEmpty) return null;
    return (
      id: id,
      name: name,
      shortName: value['shortDisplayName']?.toString() ?? name,
      abbreviation: value['abbreviation']?.toString() ?? '',
    );
  }

  static Map<String, dynamic> _object(Object? value) =>
      value is Map<String, dynamic> ? value : const {};
  static Iterable<Map<String, dynamic>> _objects(Object? value) =>
      value is List ? value.whereType<Map<String, dynamic>>() : const [];
}
