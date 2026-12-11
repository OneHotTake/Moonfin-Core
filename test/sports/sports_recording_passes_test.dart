import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/sports/sports_pass_api.dart';
import 'package:moonfin/data/sports/sports_schedule.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/screens/sports/sports_recording_passes_screen.dart';
import 'package:server_core/server_core.dart';

class _Client extends Mock implements MediaServerClient {}

_Client _client() {
  final client = _Client();
  when(() => client.baseUrl).thenReturn('https://jellyfin.example');
  when(() => client.deviceInfo).thenReturn(
    const DeviceInfo(
      appName: 'Moonfin',
      name: 'Tests',
      id: 'sports-test',
      appVersion: '1.0',
    ),
  );
  when(() => client.accessToken).thenReturn('test-access-token');
  return client;
}

void main() {
  const bears = (
    id: '3',
    name: 'Chicago Bears',
    shortName: 'Bears',
    abbreviation: 'CHI',
  );
  test(
    'sends an exact booking once and only falls back for a missing endpoint',
    () async {
      final dio = Dio();
      final requests = <RequestOptions>[];
      var statusCode = 200;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request);
            final response = Response<Object?>(
              requestOptions: request,
              statusCode: statusCode,
              data: {'State': 'scheduled'},
            );
            if (statusCode == 200) {
              handler.resolve(response);
            } else {
              handler.reject(
                DioException.badResponse(
                  statusCode: statusCode,
                  requestOptions: request,
                  response: response,
                ),
              );
            }
          },
        ),
      );
      final api = SportsPassApi(_client(), () => true, dio: dio);
      final kickoff = DateTime.utc(2026, 12, 13, 18);
      final airing = kickoff.subtract(const Duration(minutes: 5));
      final game = SportsGame(
        id: '401',
        league: SportsLeague.nfl,
        start: kickoff,
        state: SportsGameState.upcoming,
        home: bears,
        away: (
          id: '8',
          name: 'Detroit Lions',
          shortName: 'Lions',
          abbreviation: 'DET',
        ),
        homeScore: null,
        awayScore: null,
        status: '',
        venue: null,
      );
      expect(
        await api.recordGame(game, 'program', airing),
        SportsGameBooking.scheduled,
      );
      expect(requests.single.method, 'POST');
      expect(
        requests.single.path,
        'https://jellyfin.example/Moonfin/LiveTv/SportsPasses/RecordGame',
      );
      expect(requests.single.data, {
        'league': 'nfl',
        'fixtureId': '401',
        'programId': 'program',
        'kickoff': kickoff.toIso8601String(),
        'airingStart': airing.toIso8601String(),
      });

      statusCode = 404;
      expect(await api.recordGame(game, 'program', airing), isNull);
      statusCode = 503;
      await expectLater(
        api.recordGame(game, 'program', airing),
        throwsA(isA<DioException>()),
      );
      expect(requests.length, 3);
    },
  );

  for (final (label, size, team) in [
    ('phone', const Size(393, 852), bears),
    ('tablet', const Size(1024, 768), null),
    ('TV', const Size(1920, 1080), bears),
  ]) {
    testWidgets('previews, creates and pauses a pass on $label', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final client = _client();
      final scope = {'League': 'nfl', 'TeamName': team?.name, 'Season': 2026};
      final games = [
        {
          'FixtureId': '401',
          'Title': 'Chicago Bears at Detroit Lions',
          'StartUtc': DateTime.now()
              .toUtc()
              .add(const Duration(days: 3))
              .toIso8601String(),
          'State': 'waitingForGuide',
        },
      ];
      final dio = Dio();
      final requests = <RequestOptions>[];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request);
            final body = <String, Object?>{'Scope': scope, 'Games': games};
            if (!request.uri.path.endsWith('/Preview')) {
              body.addAll({
                'Id': 'saved-pass',
                'Paused': request.method == 'PATCH',
                'Revision': request.method == 'PATCH' ? 2 : 1,
              });
            }
            handler.resolve(Response(requestOptions: request, data: body));
          },
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SportsRecordingPassesScreen(
            api: SportsPassApi(client, () => true, dio: dio),
            draft: SportsPassDraft(SportsLeague.nfl, team: team),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(
        find.text(team == null ? 'Record Season' : 'Record Team'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Waiting for a TV guide listing'),
        findsOneWidget,
      );
      final create = find.text('Create Pass');
      await tester.ensureVisible(create);
      await tester.tap(create);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.text('Recording Passes'), findsOneWidget);
      expect(
        find.textContaining(team == null ? 'Season Pass' : 'Team Pass'),
        findsOneWidget,
      );
      final pause = find.text('Pause');
      await tester.ensureVisible(pause);
      await tester.tap(pause);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.text('Resume'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(requests.map((request) => request.method), [
        'POST',
        'POST',
        'PATCH',
      ]);
      expect(requests[1].data, {
        'league': 'nfl',
        if (team != null) 'teamId': '3',
        'season': 2026,
        'includePreseason': false,
      });
      expect(requests[2].data, {'revision': 1, 'paused': true});
    });
  }
}
