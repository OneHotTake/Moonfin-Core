import 'dart:convert';

import 'package:http/http.dart' as http;

import 'sports_schedule.dart';

enum FormulaOneSessionType {
  practiceOne,
  practiceTwo,
  practiceThree,
  sprintQualifying,
  sprint,
  qualifying,
  race,
}

typedef FormulaOneSession = ({
  FormulaOneSessionType type,
  DateTime date,
  DateTime? start,
});

typedef FormulaOneWeekend = ({
  int round,
  String name,
  String circuit,
  DateTime day,
  List<FormulaOneSession> sessions,
});

typedef FormulaOneStanding = ({String rank, String name, String points});

class FormulaOneSchedule {
  FormulaOneSchedule(this._client, this.feed);

  static final configuredFeed = SportsSchedule.feedOrigin(
    const String.fromEnvironment('MOONFIN_F1_FEED'),
  );

  final http.Client _client;
  final Uri feed;

  Future<List<FormulaOneWeekend>> calendar(int year) async {
    final data = await _get(year, 'races');
    final table = _object(data['RaceTable']);
    final weekends = <FormulaOneWeekend>[];
    for (final race in _objects(table['Races'])) {
      final name = race['raceName'];
      final round = int.tryParse(race['round']?.toString() ?? '');
      final raceDay = _date(race);
      if (name is! String || round == null || raceDay == null) continue;

      final sessions = <FormulaOneSession>[];
      for (final (type, value) in [
        (FormulaOneSessionType.practiceOne, race['FirstPractice']),
        (FormulaOneSessionType.practiceTwo, race['SecondPractice']),
        (FormulaOneSessionType.practiceThree, race['ThirdPractice']),
        (
          FormulaOneSessionType.sprintQualifying,
          race['SprintQualifying'] ?? race['SprintShootout'],
        ),
        (FormulaOneSessionType.sprint, race['Sprint']),
        (FormulaOneSessionType.qualifying, race['Qualifying']),
        (FormulaOneSessionType.race, race),
      ]) {
        final row = _object(value);
        final date = _date(row);
        if (date == null) continue;
        final rawTime = row['time'];
        final start = rawTime is String && rawTime.endsWith('Z')
            ? DateTime.tryParse('${row['date']}T$rawTime')
            : null;
        sessions.add((type: type, date: date, start: start));
      }
      sessions.sort((a, b) => (a.start ?? a.date).compareTo(b.start ?? b.date));
      weekends.add((
        round: round,
        name: name,
        circuit: _object(race['Circuit'])['circuitName']?.toString() ?? '',
        day: raceDay,
        sessions: sessions,
      ));
    }
    return weekends..sort((a, b) => a.round.compareTo(b.round));
  }

  Future<List<FormulaOneStanding>> standings(
    int year, {
    required bool constructors,
  }) async {
    final data = await _get(
      year,
      constructors ? 'constructorstandings' : 'driverstandings',
    );
    final rows = _objects(_object(data['StandingsTable'])['StandingsLists']);
    final latest = rows.firstOrNull;
    return [
      for (final entry in _objects(
        latest?[constructors ? 'ConstructorStandings' : 'DriverStandings'],
      ))
        (
          rank: entry['position']?.toString() ?? '',
          name: constructors
              ? _object(entry['Constructor'])['name']?.toString() ?? ''
              : [
                  _object(entry['Driver'])['givenName'],
                  _object(entry['Driver'])['familyName'],
                ].whereType<String>().join(' '),
          points: entry['points']?.toString() ?? '',
        ),
    ];
  }

  Future<Map<String, dynamic>> _get(int year, String resource) async {
    final uri = feed.replace(
      pathSegments: [
        ...feed.pathSegments.where((segment) => segment.isNotEmpty),
        'ergast',
        'f1',
        '$year',
        '$resource.json',
      ],
      queryParameters: {'limit': '30'},
    );
    final response = await _client
        .get(uri)
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw http.ClientException(
        'Formula 1 metadata HTTP ${response.statusCode}',
      );
    }
    final data = _object(_object(jsonDecode(response.body))['MRData']);
    if (data.isEmpty) throw const FormatException('Invalid Formula 1 metadata');
    return data;
  }

  static DateTime? _date(Map<String, dynamic> row) {
    final date = row['date'];
    return date is String ? DateTime.tryParse('${date}T00:00:00Z') : null;
  }

  static Map<String, dynamic> _object(Object? value) =>
      value is Map<String, dynamic> ? value : const {};
  static Iterable<Map<String, dynamic>> _objects(Object? value) =>
      value is List ? value.whereType<Map<String, dynamic>>() : const [];
}
