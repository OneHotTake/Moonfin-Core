import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/sports/replay_editions.dart';
import 'package:moonfin/data/sports/sports_replay_library.dart';
import 'package:moonfin/preference/bottom_nav_tabs.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/widgets/bottom_nav/bottom_nav_model.dart';
import 'package:server_core/server_core.dart';
import 'package:server_jellyfin/server_jellyfin.dart';

void main() {
  final replay = {
    'Id': 'game-1',
    'SeriesId': 'league-1',
    'Type': 'Episode',
    'Name': 'Iowa State at Iowa',
    'MediaSources': [
      {'Id': 'full', 'Name': 'Full Game'},
      {'Id': 'condensed', 'Name': 'Condensed'},
    ],
  };
  final league = {
    'Id': 'league-1',
    'Name': 'College Football',
    'Type': 'Series',
  };

  test(
    'Sports uses scoped Jellyfin requests and one item per published game',
    () async {
      final requests = <RequestOptions>[];
      final client = JellyfinMediaServerClient(
        baseUrl: 'http://localhost:9999',
        deviceInfo: const DeviceInfo(
          id: 'test',
          name: 'Moonfin test',
          appName: 'Moonfin',
          appVersion: '1',
        ),
        interceptors: [
          InterceptorsWrapper(
            onRequest: (request, handler) {
              requests.add(request);
              final type = request.queryParameters['IncludeItemTypes'];
              final rows = type == 'Series'
                  ? [league, replay]
                  : [
                      replay,
                      replay,
                      league,
                      <String, dynamic>{},
                      if (request.path == '/UserItems/Resume')
                        {
                          'Id': 'other-game',
                          'Type': 'Episode',
                          'SeriesId': 'other-league',
                        },
                    ];
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: 200,
                  data: {'Items': rows},
                ),
              );
            },
          ),
        ],
      )..userId = 'viewer';
      addTearDown(client.dispose);
      final library = SportsReplayLibrary(
        id: 'sports',
        serverId: 'replay-server',
        items: client.itemsApi,
      );

      final rows = await library.browse();
      final resume = await library.resume(Future.value(rows.series));
      expect(rows.latest.map((item) => item.id), ['game-1']);
      expect(rows.series.map((item) => item.id), ['league-1']);
      expect(resume.single.serverId, 'replay-server');
      expect(rows.latest.single.name, 'Iowa State at Iowa');
      expect(requests, hasLength(3));
      expect(
        requests.every((r) => r.queryParameters['ParentId'] == 'sports'),
        isTrue,
      );
      final latest = requests.singleWhere(
        (r) => r.queryParameters['SortBy'] == 'PremiereDate',
      );
      expect(latest.queryParameters['SortOrder'], 'Descending');
      expect(latest.queryParameters['Recursive'], true);
      expect(requests.last.path, '/UserItems/Resume');

      final editions = ReplayEditions.decode('')
        ..select(rows.latest.single, 'condensed');
      expect(
        ReplayEditions.decode(editions.encode()).preferredSource(resume.single),
        'condensed',
      );
      final expired = SportsReplayLibrary(
        id: 'sports',
        serverId: 'other-server',
        items: client.itemsApi,
      );
      expect(
        editions.preferredSource(
          (await expired.resume(Future.value(rows.series))).single,
        ),
        isNull,
      );
      expect(ReplayEditions.decode('{').preferredSource(resume.single), isNull);
      (replay['MediaSources'] as List).removeLast();
      expect(editions.preferredSource(resume.single), isNull);
    },
  );

  test('Sports falls back to dated episodes through Shows', () async {
    final client = JellyfinMediaServerClient(
      baseUrl: 'http://localhost:9999',
      deviceInfo: const DeviceInfo(
        id: 'test',
        name: 'Moonfin test',
        appName: 'Moonfin',
        appVersion: '1',
      ),
      interceptors: [
        InterceptorsWrapper(
          onRequest: (request, handler) {
            final rows = switch (request.path) {
              '/Shows/league-1/Episodes' => [
                {
                  'Id': 'older',
                  'Type': 'Episode',
                  'PremiereDate': '2025-01-01T00:00:00Z',
                },
                {
                  'Id': 'newer',
                  'Type': 'Episode',
                  'PremiereDate': '2025-01-02T00:00:00Z',
                },
                {
                  'Id': 'future',
                  'Type': 'Episode',
                  'PremiereDate': '9999-01-02T00:00:00Z',
                },
              ],
              _ when request.queryParameters['IncludeItemTypes'] == 'Series' =>
                [league],
              _ => [],
            };
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: {'Items': rows},
              ),
            );
          },
        ),
      ],
    )..userId = 'viewer';
    addTearDown(client.dispose);
    final rows = await SportsReplayLibrary(
      id: 'sports',
      serverId: 'server',
      items: client.itemsApi,
    ).browse();
    expect(rows.latest.map((item) => item.id), ['newer', 'older']);
  });

  test('Edition labels keep the cut and resolution without the file name', () {
    expect(
      ReplayEditions.displayName('Full Game · 1080p · broadcast.mkv · 7 GB'),
      'Full Game · 1080p',
    );
    expect(
      ReplayEditions.displayName('Condensed · stadium feed'),
      'Condensed · stadium feed',
    );
    expect(ReplayEditions.displayName('Director’s cut'), 'Director’s cut');
  });

  test('Sports is opt-in and unavailable in Kids Mode', () {
    expect(const BottomNavTabGates().offers(BottomNavTab.sports), isFalse);
    expect(
      const BottomNavTabGates(showSports: true).offers(BottomNavTab.sports),
      isTrue,
    );
    expect(
      const BottomNavTabGates(
        showSports: true,
        kidsMode: true,
      ).offers(BottomNavTab.sports),
      isFalse,
    );
    expect(
      bottomNavTabMatchesRoute(BottomNavTab.sports, Destinations.sports),
      isTrue,
    );
    final target = Uri.parse(
      Destinations.item(
        'game-1',
        serverId: 'replay-server',
        full: true,
        rememberReplayEdition: true,
      ),
    );
    expect(target.queryParameters['serverId'], 'replay-server');
    expect(target.queryParameters['rememberReplayEdition'], 'true');
  });
}
