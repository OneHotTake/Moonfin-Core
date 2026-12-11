import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/models/server.dart';
import 'package:moonfin/data/repositories/multi_server_repository.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/sports/sports_replays_screen.dart';
import 'package:server_core/server_core.dart';

import '../ui/widgets/bottom_nav/bottom_nav_fakes.dart';

class _Servers extends Mock implements MultiServerRepository {}

class _Client extends Mock implements MediaServerClient {}

class _Views extends Mock implements UserViewsApi {}

class _Users extends Mock implements UsersApi {}

class _Items extends Mock implements ItemsApi {}

void main() {
  tearDown(tearDownBottomNav);

  testWidgets(
    'opens a replay with keyboard focus when only basic views are available',
    (tester) async {
      final setup = await setUpBottomNav();
      await setup.prefs.set(UserPreferences.showSportsButton, true);
      usePhoneView(tester);
      final client = _Client();
      final views = _Views();
      final users = _Users();
      final items = _Items();
      final servers = _Servers();
      when(() => client.userViewsApi).thenReturn(views);
      when(() => client.usersApi).thenReturn(users);
      when(() => client.itemsApi).thenReturn(items);
      when(() => client.serverType).thenReturn(ServerType.jellyfin);
      when(() => users.getUserConfiguration())
          .thenAnswer((_) async => const UserConfiguration());
      when(() => views.getUserViews(includeHidden: true)).thenAnswer((_) async {
        throw StateError('Full library listing unavailable');
      });
      when(() => views.getUserViews()).thenAnswer(
        (_) async => {
          'Items': [
            {
              'Id': 'sports',
              'Name': 'Sports Replays',
              'CollectionType': 'tvshows',
            },
            {'Id': 'movies', 'Name': 'Movies', 'CollectionType': 'movies'},
          ],
        },
      );
      when(() => servers.getLoggedInServers()).thenAnswer(
        (_) async => [
          ServerUserSession(
            userId: 'viewer',
            client: client,
            server: Server(
              id: 'server-replays',
              name: 'Test Jellyfin',
              address: 'http://localhost:9999',
              version: '10.11.0',
              serverType: ServerType.jellyfin,
              dateAdded: DateTime(2026),
            ),
          ),
        ],
      );
      const game = {
        'Type': 'Episode',
        'Id': 'game-1',
        'Name': 'Iowa State at Iowa',
        'SeriesName': 'College Football',
        'SeriesId': 'series-1',
      };
      when(
        () => items.getRecentlyReleasedItems(
          parentId: 'sports',
          includeItemTypes: ['Episode'],
          limit: 20,
          fields: 'PrimaryImageAspectRatio',
          recursive: true,
        ),
      ).thenAnswer(
        (_) async => {
          'Items': [game],
        },
      );
      when(
        () => items.getResumeItems(
          parentId: 'sports',
          includeItemTypes: ['Episode'],
          limit: 20,
          fields: 'PrimaryImageAspectRatio',
        ),
      ).thenAnswer(
        (_) async => {
          'Items': [game],
        },
      );
      when(
        () => items.getItems(
          parentId: 'sports',
          includeItemTypes: ['Series'],
          fields: 'PrimaryImageAspectRatio',
          recursive: true,
          sortBy: 'SortName',
          sortOrder: 'Ascending',
          enableTotalRecordCount: false,
        ),
      ).thenAnswer(
        (_) async => {
          'Items': [
            {'Type': 'Series', 'Id': 'series-1', 'Name': 'College Football'},
          ],
        },
      );
      GetIt.instance.registerSingleton<MultiServerRepository>(servers);
      Uri? navigated;
      final router = GoRouter(
        initialLocation: Destinations.sportsReplays,
        routes: [
          GoRoute(
            path: Destinations.sportsReplays,
            builder: (_, _) => const SportsReplaysScreen(),
          ),
          GoRoute(
            path: Destinations.itemDetail,
            builder: (_, state) {
              navigated = state.uri;
              return Text(state.pathParameters['itemId']!);
            },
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
      expect(find.text('Movies'), findsNothing);
      await tester.tap(find.text('Sports Replays'));
      await tester.pumpAndSettle();
      expect(find.text('Continue Watching'), findsOneWidget);
      final gameTile = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .firstWhere(
            (tile) =>
                tile.title is Text &&
                (tile.title as Text).data == 'Iowa State at Iowa',
          );
      gameTile.focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(navigated?.path, '/item/game-1');
      expect(navigated?.queryParameters['serverId'], 'server-replays');
      expect(navigated?.queryParameters['libraryId'], 'sports');
      expect(navigated?.queryParameters['rememberReplayEdition'], 'true');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
