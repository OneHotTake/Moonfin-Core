import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/sports/sports_follows_store.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DisplayStore implements DisplayPreferencesApi {
  DisplayPreferences remote = const DisplayPreferences(
    id: 'sports-record',
    customPrefs: {'otherSetting': 'keep'},
  );
  bool offline = false;
  void Function()? onRead;

  @override
  Future<DisplayPreferences> getDisplayPreferences(
    String id, {
    String? client,
  }) async {
    expect(id, 'moonfin-sports-follows');
    expect(client, 'moonfin-sports');
    onRead?.call();
    return remote;
  }

  @override
  Future<void> saveDisplayPreferences(
    String id,
    DisplayPreferences prefs, {
    String? client,
  }) async {
    expect(id, 'moonfin-sports-follows');
    expect(client, 'moonfin-sports');
    if (offline) throw Exception('Offline');
    remote = prefs;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<UserPreferences> freshDevice() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    return UserPreferences(store);
  }

  test(
    'a second device reads follows from the existing server account',
    () async {
      final api = _DisplayStore();
      final first = await freshDevice();
      final source = SportsFollowsStore(
        first,
        api: api,
        isCurrentAccount: () => true,
      );
      await source.update(SportsFollowKind.teams, {}, {'nfl:14'});
      await source.update(SportsFollowKind.leagues, {}, {'collegeFootball'});
      await source.synchronize();

      final second = await freshDevice();
      await SportsFollowsStore(
        second,
        api: api,
        isCurrentAccount: () => true,
      ).synchronize();
      expect(second.get(UserPreferences.sportsTeamFollows), 'nfl:14');
      expect(
        second.get(UserPreferences.sportsLeagueFollows),
        'collegeFootball',
      );
      expect(api.remote.customPrefs['otherSetting'], 'keep');
      expect(first.get(UserPreferences.sportsFollowChanges), isEmpty);
    },
  );

  test(
    'pending offline changes merge into the latest server follows',
    () async {
      final prefs = await freshDevice();
      final api = _DisplayStore()..offline = true;
      final follows = SportsFollowsStore(
        prefs,
        api: api,
        isCurrentAccount: () => true,
      );
      await follows.update(SportsFollowKind.teams, {}, {'nfl:14'});
      await follows.synchronize();

      expect(prefs.get(UserPreferences.sportsTeamFollows), 'nfl:14');
      expect(prefs.get(UserPreferences.sportsFollowChanges), isNotEmpty);

      api.offline = false;
      api.remote = const DisplayPreferences(
        id: 'sports-record',
        customPrefs: {
          'followedTeams': 'collegeFootball:66',
          'followedLeagues': 'wnba',
        },
      );
      await follows.synchronize();
      expect(
        prefs.get(UserPreferences.sportsTeamFollows).split(','),
        unorderedEquals(['nfl:14', 'collegeFootball:66']),
      );
      expect(prefs.get(UserPreferences.sportsLeagueFollows), 'wnba');
      expect(prefs.get(UserPreferences.sportsFollowChanges), isEmpty);
    },
  );

  test(
    'a read finishing after switching accounts leaves local state alone',
    () async {
      final prefs = await freshDevice();
      var isCurrent = true;
      final api = _DisplayStore()
        ..remote = const DisplayPreferences(
          id: 'sports-record',
          customPrefs: {'followedTeams': 'nfl:14'},
        )
        ..onRead = () => isCurrent = false;
      await SportsFollowsStore(
        prefs,
        api: api,
        isCurrentAccount: () => isCurrent,
      ).synchronize();
      expect(prefs.get(UserPreferences.sportsTeamFollows), isEmpty);
    },
  );
}
