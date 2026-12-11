import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/sports/formula_one_channels.dart';
import 'package:moonfin/data/sports/formula_one_schedule.dart';

void main() {
  test(
    'race calendar keeps qualifying sessions and unscheduled times distinct',
    () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/feed/ergast/f1/2026/races.json');
        return http.Response(
          jsonEncode({
            'MRData': {
              'RaceTable': {
                'Races': [
                  {
                    'round': '1',
                    'raceName': 'Australian Grand Prix',
                    'Circuit': {'circuitName': 'Albert Park'},
                    'date': '2026-03-08',
                    'time': '04:00:00Z',
                    'FirstPractice': {
                      'date': '2026-03-06',
                      'time': '01:30:00Z',
                    },
                    'SprintQualifying': {
                      'date': '2026-03-06',
                      'time': '05:00:00Z',
                    },
                    'Qualifying': {'date': '2026-03-07'},
                  },
                ],
              },
            },
          }),
          200,
        );
      });
      addTearDown(client.close);
      final schedule = FormulaOneSchedule(
        client,
        Uri.https('sports.example.test', '/feed'),
      );
      final weekend = (await schedule.calendar(2026)).single;
      expect(weekend.sessions.map((session) => session.type), [
        FormulaOneSessionType.practiceOne,
        FormulaOneSessionType.sprintQualifying,
        FormulaOneSessionType.qualifying,
        FormulaOneSessionType.race,
      ]);
      expect(weekend.sessions[2].start, isNull);
      expect(weekend.sessions.last.start, DateTime.utc(2026, 3, 8, 4));
    },
  );

  test(
    'the guide check distinguishes qualifying, sprint qualifying and replays',
    () {
      final kickoff = DateTime.utc(2026, 12, 5, 15);
      final now = kickoff.add(const Duration(minutes: 20));
      final session = (
        type: FormulaOneSessionType.qualifying,
        date: kickoff,
        start: kickoff,
      );
      final weekend = (
        round: 24,
        name: 'Abu Dhabi Grand Prix',
        circuit: 'Yas Marina',
        day: kickoff,
        sessions: <FormulaOneSession>[session],
      );
      final row = {
        'Name': 'Formula 1',
        'EpisodeTitle': 'Abu Dhabi Grand Prix Qualifying',
        'StartDate': kickoff.toIso8601String(),
        'EndDate': kickoff.add(const Duration(hours: 2)).toIso8601String(),
      };

      expect(matchesFormulaOneBroadcast(weekend, session, row, now), isTrue);
      for (final title in [
        'Abu Dhabi Grand Prix Sprint Qualifying',
        'Qatar Grand Prix Qualifying',
        'Abu Dhabi Grand Prix Qualifying Replay',
        'Abu Dhabi Grand Prix Qualifying Preview',
      ]) {
        expect(
          matchesFormulaOneBroadcast(weekend, session, {
            ...row,
            'EpisodeTitle': title,
          }, now),
          isFalse,
        );
      }
      expect(
        matchesFormulaOneBroadcast(weekend, session, {
          ...row,
          'IsRepeat': true,
        }, now),
        isFalse,
      );
    },
  );
}
