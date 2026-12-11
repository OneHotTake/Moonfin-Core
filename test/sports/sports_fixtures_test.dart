import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/models/user.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/sports/sports_live_channels.dart';
import 'package:moonfin/data/sports/sports_schedule.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/sports/sports_fixtures_screen.dart';
import 'package:moonfin/ui/screens/sports/sports_game_screen.dart';
import 'package:moonfin/ui/screens/sports/sports_schedule_cards.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:server_core/server_core.dart';

import '../ui/widgets/bottom_nav/bottom_nav_fakes.dart';

class _Server extends Mock implements MediaServerClient {}

class _Session extends Mock implements SessionRepository {}

class _UserRepository extends Mock implements UserRepository {}

class _LiveTv extends Mock implements LiveTvApi {}

const _iowa = (
  id: '2294',
  name: 'Iowa Hawkeyes',
  shortName: 'Iowa',
  abbreviation: 'IOWA',
);
const _state = (
  id: '66',
  name: 'Iowa State Cyclones',
  shortName: 'Iowa State',
  abbreviation: 'ISU',
);
const _opponent = (
  id: '2641',
  name: 'Texas Tech Red Raiders',
  shortName: 'Texas Tech',
  abbreviation: 'TTU',
);

SportsGame _fixture(
  DateTime start, {
  SportsGameState state = SportsGameState.live,
}) => SportsGame(
  id: 'event-1',
  league: SportsLeague.collegeFootball,
  start: start,
  state: state,
  home: _opponent,
  away: _state,
  homeScore: '7',
  awayScore: '14',
  status: '3rd',
  venue: null,
);

void main() {
  tearDown(tearDownBottomNav);
  setUpAll(() => registerFallbackValue(DateTime.utc(2026)));
  final start = DateTime.utc(2026, 12, 11, 1, 15);
  final now = start.add(const Duration(minutes: 15));

  test('orders NFL conference standings by ESPN playoff seed', () async {
    Map<String, Object> entry(String id, String name, int seed) => {
      'team': {'id': id, 'displayName': name, 'abbreviation': id},
      'stats': [
        {'name': 'playoffSeed', 'displayValue': '$seed'},
        {'name': 'wins', 'displayValue': '8'},
        {'name': 'losses', 'displayValue': '4'},
        {'name': 'ties', 'displayValue': '0'},
      ],
    };
    final service = SportsSchedule(
      MockClient(
        (_) async => http.Response(
          jsonEncode({
            'children': [
              {
                'name': 'American Football Conference',
                'standings': {
                  'entries': [
                    entry('10', 'Tennessee Titans', 14),
                    entry('2', 'Buffalo Bills', 1),
                    entry('30', 'Jacksonville Jaguars', 3),
                  ],
                },
              },
            ],
          }),
          200,
        ),
      ),
      feed: Uri.https('fixtures.example.test'),
    );
    final standings = await service.standings(SportsLeague.nfl);
    expect(standings.map((item) => item.team), [
      'Buffalo Bills',
      'Jacksonville Jaguars',
      'Tennessee Titans',
    ]);
    expect(standings.first.record, '8-4-0');
    expect(standings.first.group, 'American Football Conference');
  });

  testWidgets('offers the server editions on the original game', (
    tester,
  ) async {
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SportsGameScreen(
          game: _fixture(start, state: SportsGameState.finished),
          description: 'Final',
          showScores: false,
          followedTeams: const {},
          onFollow: (_) async {},
          onWatchChannel: (_) {},
          loadStandings: () async => [],
          loadReplay: () async => [
            (itemId: 'dvr-item', kind: 'dvr'),
            (itemId: 'condensed-item', kind: 'condensed'),
          ],
          onWatchReplay: (id) async => opened = id,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('DVR Recording'), findsOneWidget);
    await tester.tap(find.text('Condensed'));
    expect(opened, 'condensed-item');
    expect(find.text('7'), findsNothing);
  });

  testWidgets('lays out schedule cards for phone, tablet, and TV widths', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final (width, columns) in [(320.0, 1), (820.0, 2), (1280.0, 3)]) {
      tester.view.physicalSize = Size(width, 800);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SportsScheduleCards(
              games: List.generate(
                3,
                (index) => _fixture(start.add(Duration(hours: index))),
              ),
              description: (game) => '7:00 PM',
              openGame: (_) {},
              showScores: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final cards = find.byType(Card);
      final first = tester.getTopLeft(cards.at(0));
      for (var index = 0; index < 3; index++) {
        final row = tester.getTopLeft(cards.at(index)).dy;
        if (index < columns) {
          expect(row, first.dy);
        } else {
          expect(row, greaterThan(first.dy));
        }
      }
      expect(find.text('14'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  test(
    'only exposes explicitly identified season averages before kickoff',
    () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'boxscore': {
              'teams': [
                for (final team in [_state, _opponent])
                  {
                    'team': {'id': team.id, 'displayName': team.name},
                    'statistics': [
                      {
                        'name': 'yardsPerGame',
                        'label': 'Total Yards',
                        'displayValue': '225.0',
                      },
                      {
                        'name': 'firstDowns',
                        'label': 'First Downs',
                        'displayValue': '7',
                      },
                    ],
                  },
              ],
            },
            'plays': [
              {'text': 'A score'},
            ],
          }),
          200,
        ),
      );
      addTearDown(client.close);
      final schedule = SportsSchedule(
        client,
        feed: Uri.https('fixtures.example.test'),
      );
      final details = await schedule.details(
        _fixture(start, state: SportsGameState.upcoming),
      );
      expect(details.stats, [
        (label: 'Total Yards', away: '225.0', home: '225.0'),
      ]);
      expect(details.plays, isEmpty);
    },
  );

  testWidgets('a two-column TV card updates the featured game on focus', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 600);
    PlatformDetection.setTvMode(true);
    addTearDown(() => PlatformDetection.setTvMode(false));
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final game = _fixture(start);
    SportsGame? featured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SportsScheduleCards(
            games: [game],
            description: (_) => '7:00 PM',
            openGame: (_) {},
            showScores: false,
            onFocusGame: (game) => featured = game,
          ),
        ),
      ),
    );
    Focus.of(tester.element(find.text(_state.name))).requestFocus();
    await tester.pumpAndSettle();
    expect(featured, same(game));
  });

  test(
    'loads scores and team follows without exposing upcoming zero scores',
    () async {
      final seen = <Uri>[];
      final client = MockClient((request) async {
        seen.add(request.url);
        final match = {
          'id': 'event-1',
          'date': start.toIso8601String(),
          'competitions': [
            {
              'status': {
                'type': {'state': 'pre', 'shortDetail': 'Scheduled'},
              },
              'competitors': [
                for (final (side, team) in [
                  ('home', _opponent),
                  ('away', _state),
                ])
                  {
                    'homeAway': side,
                    'score': '0',
                    'team': {
                      'id': team.id,
                      'displayName': team.name,
                      'shortDisplayName': team.shortName,
                      'abbreviation': team.abbreviation,
                    },
                  },
              ],
            },
          ],
        };
        return http.Response(
          jsonEncode({
            'events': [match],
          }),
          200,
        );
      });
      final service = SportsSchedule(
        client,
        feed: Uri.https('fixtures.example.test'),
      );
      final rows = await service.fixtures(SportsLeague.collegeFootball, now);
      expect(rows, hasLength(1));
      expect(
        rows.single.matchup,
        'Iowa State Cyclones @ Texas Tech Red Raiders',
      );
      expect(rows.single.awayScore, isNull);
      expect(
        rows.single.features({
          sportsTeamKey(SportsLeague.collegeFootball, _state.id),
        }),
        isTrue,
      );
      expect(
        rows.single.features({
          sportsTeamKey(SportsLeague.collegeFootball, _iowa.id),
        }),
        isFalse,
      );
      expect(
        seen.map((url) => url.queryParameters['dates']),
        unorderedEquals(['202612', '20261210', '20261211']),
      );
      expect(seen.every((uri) => uri.host == 'fixtures.example.test'), isTrue);

      await service.fixtures(SportsLeague.collegeFootball, now);
      expect(
        seen.where((url) => url.queryParameters['dates'] == '202612'),
        hasLength(1),
      );
      expect(
        seen.where((url) => url.queryParameters['dates'] == '20261211'),
        hasLength(2),
      );
    },
  );

  test(
    'following college teams asks the feed for their exact schedules',
    () async {
      final client = MockClient((request) async {
        expect(
          request.url.path,
          '/apis/site/v2/sports/football/college-football/teams/66/schedule',
        );
        return http.Response(
          jsonEncode({
            'events': [
              {
                'id': 'exact-week-game',
                'date': start.toIso8601String(),
                'timeValid': false,
                'competitions': [
                  {
                    'status': {
                      'type': {'state': 'pre'},
                    },
                    'competitors': [
                      for (final (side, team) in [
                        ('home', _opponent),
                        ('away', _state),
                      ])
                        {
                          'homeAway': side,
                          'team': {'id': team.id, 'displayName': team.name},
                        },
                    ],
                  },
                ],
              },
            ],
          }),
          200,
        );
      });
      addTearDown(client.close);
      final service = SportsSchedule(
        client,
        feed: Uri.https('fixtures.example.test'),
      );
      final games = await service.followedFixtures(
        {sportsTeamKey(SportsLeague.collegeFootball, _state.id)},
        {},
        now,
        includeResults: false,
      );
      expect(games.single.id, 'exact-week-game');
      expect(games.single.timeConfirmed, isFalse);
    },
  );

  test(
    'retries a transient scoreboard error and marks a postponed game',
    () async {
      var requests = 0;
      final kickoff = DateTime.utc(2026, 12, 12, 18);
      final client = MockClient((request) async {
        if (request.url.queryParameters['dates']?.length == 6) {
          return http.Response('{"events":[]}', 200);
        }
        requests++;
        if (requests == 1) return http.Response('Busy', 503);
        return http.Response(
          jsonEncode({
            'events': [
              {
                'id': 'postponed-1',
                'date': kickoff.toIso8601String(),
                'status': {
                  'type': {
                    'state': 'pre',
                    'name': 'STATUS_POSTPONED',
                    'shortDetail': 'Postponed',
                  },
                },
                'competitions': [
                  {
                    'competitors': [
                      {
                        'homeAway': 'away',
                        'team': {'id': '3', 'displayName': 'Chicago Bears'},
                      },
                      {
                        'homeAway': 'home',
                        'team': {'id': '8', 'displayName': 'Detroit Lions'},
                      },
                    ],
                  },
                ],
              },
            ],
          }),
          200,
        );
      });
      addTearDown(client.close);
      final service = SportsSchedule(
        client,
        feed: Uri.https('fixtures.example.test'),
      );
      final game = (await service.fixtures(
        SportsLeague.nfl,
        DateTime.utc(2026, 12, 12, 10),
      )).single;
      expect(requests, 2);
      expect(game.state, SportsGameState.postponed);
      expect(
        matchesSportsRecording(game, {
          'Id': 'wrongly-listed',
          'EpisodeTitle': 'Chicago Bears at Detroit Lions',
          'StartDate': kickoff.toIso8601String(),
          'EndDate': kickoff.add(const Duration(hours: 3)).toIso8601String(),
        }, DateTime.utc(2026, 12, 12, 10)),
        isFalse,
      );
    },
  );

  test(
    'a guide match requires the exact teams, football and a live window',
    () {
      final game = _fixture(start);
      final row = {
        'Name': 'College Football',
        'EpisodeTitle': 'Iowa State at Texas Tech',
        'StartDate': start.toIso8601String(),
        'EndDate': start.add(const Duration(hours: 4)).toIso8601String(),
      };
      expect(matchesSportsBroadcast(game, row, now), isTrue);
      expect(
        matchesSportsBroadcast(game, {
          ...row,
          'EpisodeTitle': 'Iowa at Texas Tech',
        }, now),
        isFalse,
      );
      expect(
        matchesSportsBroadcast(game, {
          ...row,
          'Name': 'College Basketball',
        }, now),
        isFalse,
      );
      expect(
        matchesSportsBroadcast(game, {...row, 'IsRepeat': true}, now),
        isFalse,
      );
      expect(
        matchesSportsBroadcast(
          game,
          row,
          start.subtract(const Duration(seconds: 1)),
        ),
        isFalse,
      );
      expect(
        matchesSportsBroadcast(
          _fixture(start, state: SportsGameState.finished),
          row,
          now,
        ),
        isFalse,
      );
    },
  );

  test(
    'shows both exact airings when two permitted channels carry one game',
    () async {
      final api = _LiveTv();
      when(
        () => api.getChannels(
          startIndex: 0,
          limit: 100,
          enableTotalRecordCount: true,
        ),
      ).thenAnswer(
        (_) async => {
          'Items': [
            {'Id': 'one', 'Name': 'Station 1'},
            {'Id': 'two', 'Name': 'Station 2'},
            {'Id': 'three', 'Name': 'Station 3'},
          ],
        },
      );
      when(
        () => api.getGuide(
          channelIds: ['one', 'two', 'three'],
          startDate: now.subtract(const Duration(seconds: 1)),
          endDate: now.add(const Duration(seconds: 1)),
          fields: 'EpisodeTitle,Genres',
          enableImages: false,
          enableUserData: false,
        ),
      ).thenAnswer(
        (_) async => {
          'Items': [
            for (final channel in ['one', 'two', 'three'])
              {
                'ChannelId': channel,
                'Name': 'College Football',
                'EpisodeTitle': channel == 'three'
                    ? 'Iowa at Texas Tech'
                    : 'Iowa State at Texas Tech',
                'StartDate': start.toIso8601String(),
                'EndDate': start
                    .add(const Duration(hours: 4))
                    .toIso8601String(),
              },
          ],
        },
      );
      final matches = await channelsForSportsGame(api, _fixture(start), now);
      expect(matches.map((channel) => channel.id), ['one', 'two']);
    },
  );
  test('game details preserve paired stats, starting lineups and the play timeline', () async {
    final client = MockClient((request) async {
      expect(request.url.queryParameters['event'], 'event-1');
      return http.Response(
        jsonEncode({
          'boxscore': {
            'teams': [
              for (final (team, yards) in [(_opponent, '230'), (_state, '184')])
                {
                  'team': {'id': team.id, 'displayName': team.name},
                  'statistics': [
                    {
                      'name': 'yards',
                      'label': 'Total Yards',
                      'displayValue': yards,
                    },
                  ],
                },
            ],
          },
          'rosters': [
            {
              'team': {'id': _state.id, 'displayName': _state.name},
              'roster': [
                {
                  'starter': true,
                  'athlete': {'displayName': 'Starter One'},
                },
                {
                  'starter': false,
                  'athlete': {'displayName': 'Reserve Two'},
                },
              ],
            },
          ],
          'drives': {
            'previous': [
              {
                'plays': [
                  {
                    'text': 'Pass complete',
                    'clock': {'displayValue': '3:12'},
                  },
                ],
              },
            ],
            'current': {
              'plays': [
                {
                  'text': 'Runner out of bounds',
                  'clock': {'displayValue': '2:45'},
                },
              ],
            },
          },
        }),
        200,
      );
    });
    addTearDown(client.close);
    final details = await SportsSchedule(
      client,
      feed: Uri.https('fixtures.example.test'),
    ).details(_fixture(start));
    expect(details.stats.single, (
      label: 'Total Yards',
      away: '184',
      home: '230',
    ));
    expect(details.lineups.single.value, 'Starter One');
    expect(details.plays.map((play) => play.value), [
      'Runner out of bounds',
      'Pass complete',
    ]);
  });

  testWidgets('opens a fixture and remembers a verified channel choice', (
    tester,
  ) async {
    final setup = await setUpBottomNav();
    usePhoneView(tester);
    await setup.prefs.set(UserPreferences.showSportsButton, true);
    final sessions = _Session();
    when(() => sessions.activeServerId).thenReturn('jellyfin');
    when(() => sessions.accountSelectionGeneration).thenReturn(0);
    final media = _Server();
    final tv = _LiveTv();
    when(() => media.liveTvApi).thenReturn(tv);
    when(() => media.serverType).thenReturn(ServerType.plex);
    final deps = GetIt.instance;
    deps.registerSingleton<SessionRepository>(sessions);
    deps.registerSingleton<MediaServerClient>(media);

    final kickoff = DateTime.now().toUtc().subtract(
      const Duration(minutes: 10),
    );
    final client = MockClient((_) async {
      return http.Response(
        jsonEncode({
          'events': [
            {
              'id': 'current-event',
              'date': kickoff.toIso8601String(),
              'competitions': [
                {
                  'status': {
                    'type': {'state': 'in', 'shortDetail': 'Q4'},
                  },
                  'competitors': [
                    for (final (side, name) in [
                      ('away', 'Giants'),
                      ('home', 'Eagles'),
                    ])
                      {
                        'homeAway': side,
                        'team': {'id': side, 'displayName': name},
                        'score': '42',
                      },
                  ],
                },
              ],
            },
          ],
        }),
        200,
      );
    });
    when(
      () => tv.getChannels(
        startIndex: 0,
        limit: 100,
        enableTotalRecordCount: true,
      ),
    ).thenAnswer(
      (_) async => {
        'Items': [
          {'Id': 'feed-one', 'Name': 'Station One'},
          {'Id': 'feed-two', 'Name': 'Station Two'},
        ],
      },
    );
    when(
      () => tv.getGuide(
        channelIds: ['feed-one', 'feed-two'],
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
        fields: 'EpisodeTitle,Genres',
        enableImages: false,
        enableUserData: false,
      ),
    ).thenAnswer(
      (_) async => {
        'Items': [
          for (final channel in ['feed-one', 'feed-two'])
            {
              'ChannelId': channel,
              'Name': 'NFL Football',
              'EpisodeTitle': 'Giants at Eagles',
              'StartDate': kickoff.toIso8601String(),
              'EndDate': kickoff
                  .add(const Duration(hours: 3))
                  .toIso8601String(),
            },
        ],
      },
    );
    final router = GoRouter(
      initialLocation: Destinations.sportsFixtures,
      routes: [
        GoRoute(
          path: Destinations.sportsFixtures,
          builder: (_, _) => SportsFixturesScreen(
            schedule: SportsSchedule(
              client,
              feed: Uri.https('fixtures.example.test'),
            ),
          ),
        ),
        GoRoute(
          path: Destinations.liveTvPlayer,
          builder: (_, state) => Scaffold(
            body: Text('Playing ${state.uri.queryParameters['channelId']}'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Giants'), findsOneWidget);
    expect(find.textContaining('42 – 42'), findsNothing);
    final game = find.text('Giants');
    await tester.ensureVisible(game);
    await tester.tap(game);
    await tester.pumpAndSettle();
    expect(find.text('On Your Channels'), findsOneWidget);
    await tester.tap(find.text('Station Two'));
    await tester.pumpAndSettle();
    final watch = find.widgetWithText(FilledButton, 'Watch Live');
    await tester.ensureVisible(watch);
    await tester.tap(watch);
    await tester.pumpAndSettle();
    expect(find.text('Playing feed-two'), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(game);
    await tester.pumpAndSettle();
    await tester.ensureVisible(watch);
    await tester.tap(watch);
    await tester.pumpAndSettle();
    expect(find.text('Playing feed-two'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    client.close();
  });
  testWidgets('finds the Bears and records one confirmed airing', (
    tester,
  ) async {
    final setup = await setUpBottomNav();
    usePhoneView(tester, size: const Size(490, 960));
    await setup.prefs.set(UserPreferences.showSportsButton, true);
    final deps = GetIt.instance;
    await deps.unregister<UserRepository>();
    final user = _UserRepository();
    when(() => user.currentUser).thenReturn(
      PrivateUser(
        id: 'viewer',
        name: 'Viewer',
        serverId: 'server',
        accessToken: 'lab',
        lastUsed: DateTime(2026),
        canManageLiveTv: true,
      ),
    );
    when(() => user.currentUserStream).thenAnswer((_) => const Stream.empty());
    deps.registerSingleton<UserRepository>(user);
    final sessions = _Session();
    when(() => sessions.activeServerId).thenReturn('server');
    when(() => sessions.accountSelectionGeneration).thenReturn(1);
    deps.registerSingleton<SessionRepository>(sessions);

    final tv = _LiveTv();
    final server = _Server();
    when(() => server.serverType).thenReturn(ServerType.plex);
    when(() => server.liveTvApi).thenReturn(tv);
    deps.registerSingleton<MediaServerClient>(server);
    final kickoff = DateTime.now().add(const Duration(days: 2)).toUtc();
    final airing = <String, dynamic>{
      'Id': 'guide-one',
      'ChannelId': 'channel-one',
      'Name': 'NFL Football',
      'EpisodeTitle': 'Chicago Bears at Detroit Lions',
      'StartDate': kickoff.toIso8601String(),
      'EndDate': kickoff.add(const Duration(hours: 4)).toIso8601String(),
      'IsSports': true,
    };
    when(
      () => tv.getChannels(
        startIndex: 0,
        limit: 100,
        enableTotalRecordCount: true,
      ),
    ).thenAnswer(
      (_) async => {
        'Items': [
          {'Id': 'channel-one', 'Name': 'Channel 5'},
        ],
      },
    );
    when(
      () => tv.getGuide(
        channelIds: ['channel-one'],
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
        fields: 'EpisodeTitle,Genres',
        enableImages: false,
        enableUserData: false,
      ),
    ).thenAnswer(
      (_) async => {
        'Items': [airing],
      },
    );
    when(() => tv.getProgram('guide-one')).thenAnswer((_) async => airing);
    when(() => tv.createTimer('guide-one')).thenAnswer((_) async {
      airing['TimerId'] = 'booking-one';
    });

    const bears = {
      'id': '3',
      'displayName': 'Chicago Bears',
      'abbreviation': 'CHI',
    };
    final event = {
      'id': 'bears-game',
      'date': kickoff.toIso8601String(),
      'competitions': [
        {
          'status': {
            'type': {'state': 'pre'},
          },
          'competitors': [
            {'homeAway': 'away', 'team': bears},
            {
              'homeAway': 'home',
              'team': {'id': '8', 'displayName': 'Detroit Lions'},
            },
          ],
        },
      ],
    };
    final client = MockClient((request) async {
      final path = request.url.path;
      return http.Response(
        jsonEncode(
          path.endsWith('/teams')
              ? {
                  'sports': [
                    {
                      'leagues': [
                        {
                          'teams': [
                            {'team': bears},
                          ],
                        },
                      ],
                    },
                  ],
                }
              : {
                  'events': [event],
                },
        ),
        200,
      );
    });
    addTearDown(client.close);
    final router = GoRouter(
      initialLocation: Destinations.sports,
      routes: [
        GoRoute(
          path: Destinations.sports,
          builder: (_, _) => SportsFixturesScreen(
            schedule: SportsSchedule(
              client,
              feed: Uri.https('fixtures.example.test'),
            ),
          ),
          routes: [
            GoRoute(
              path: 'replays',
              builder: (_, _) => const Text('Replay library'),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Upcoming Games'), findsOneWidget);
    expect(find.text('Replays'), findsOneWidget);
    await tester.tap(find.text('Find a Team'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'bears');
    await tester.tap(find.text('Chicago Bears'));
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsOneWidget);

    final game = find.descendant(
      of: find.byType(SportsScheduleCards),
      matching: find.text('Chicago Bears'),
    );
    await tester.ensureVisible(game);
    await tester.tap(game);
    await tester.pumpAndSettle();
    expect(find.text('Channel 5'), findsOneWidget);
    final record = find.widgetWithText(FilledButton, 'Record Game');
    await tester.ensureVisible(record);
    await tester.tap(record);
    await tester.pumpAndSettle();
    verifyNever(() => tv.createTimer(any()));
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: record),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('already set to record · Channel 5'),
      findsOneWidget,
    );
    verify(() => tv.createTimer('guide-one')).called(1);
    final standings = find.widgetWithText(OutlinedButton, 'Standings');
    await tester.ensureVisible(standings);
    await tester.tap(standings);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Standings'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('uses the TV guide when ESPN is temporarily unavailable', (
    tester,
  ) async {
    final setup = await setUpBottomNav();
    usePhoneView(tester);
    await setup.prefs.set(UserPreferences.showSportsButton, true);
    final deps = GetIt.instance;
    final server = _Server();
    final tv = _LiveTv();
    when(() => server.serverType).thenReturn(ServerType.plex);
    when(() => server.liveTvApi).thenReturn(tv);
    deps.registerSingleton<MediaServerClient>(server);

    final time = DateTime.now().toUtc();
    when(
      () => tv.getGuide(
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
        isSports: true,
        enableImages: false,
        enableUserData: false,
      ),
    ).thenAnswer(
      (_) async => {
        'Items': [
          {
            'ChannelId': 'sports-one',
            'EpisodeTitle': 'Bears at Lions',
            'StartDate': time
                .subtract(const Duration(minutes: 20))
                .toIso8601String(),
            'EndDate': time.add(const Duration(hours: 2)).toIso8601String(),
            'IsSports': true,
          },
        ],
      },
    );
    final client = MockClient((_) async => http.Response('Unavailable', 503));
    addTearDown(client.close);
    final router = GoRouter(
      initialLocation: Destinations.sports,
      routes: [
        GoRoute(
          path: Destinations.sports,
          builder: (_, _) => SportsFixturesScreen(
            schedule: SportsSchedule(
              client,
              feed: Uri.https('fixtures.example.test'),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Couldn’t load the sports schedule'), findsOneWidget);
    expect(find.text('Live Now'), findsOneWidget);
    expect(find.text('Bears at Lions'), findsOneWidget);
    expect(find.text('Replays'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
