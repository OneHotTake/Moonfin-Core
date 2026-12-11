import 'dart:convert';

import 'package:server_core/server_core.dart';

import '../../auth/repositories/session_repository.dart';
import '../../preference/user_preferences.dart';
import 'sports_schedule.dart';

enum SportsFollowKind { teams, leagues }

/// Uses the server's authenticated display preferences for the active user.
/// The custom record has its own client and ID, away from library ordering.
class SportsFollowsStore {
  SportsFollowsStore(this._prefs, {this.api, required this.isCurrentAccount});

  factory SportsFollowsStore.forSession(
    UserPreferences prefs,
    SessionRepository sessions,
    MediaServerClient client,
  ) {
    final generation = sessions.accountSelectionGeneration;
    final canSync =
        client.serverType == ServerType.jellyfin ||
        client.serverType == ServerType.emby;
    return SportsFollowsStore(
      prefs,
      api: canSync ? client.displayPreferencesApi : null,
      isCurrentAccount: () =>
          generation != null &&
          sessions.accountSelectionGeneration == generation,
    );
  }

  static const _id = 'moonfin-sports-follows';
  static const _client = 'moonfin-sports';
  final UserPreferences _prefs;
  final DisplayPreferencesApi? api;
  final bool Function() isCurrentAccount;
  Future<void>? _reconciliation;
  Future<void> _edit = Future.value();

  Future<void> update(
    SportsFollowKind kind,
    Set<String> before,
    Set<String> after,
  ) {
    final additions = after.difference(before);
    final removals = before.difference(after);
    if (additions.isEmpty && removals.isEmpty) return Future.value();

    final edit = _edit.then((_) async {
      if (!isCurrentAccount()) return;
      final pending = _changes(_pending);
      if (api != null) {
        for (final id in additions) {
          pending['${kind.name}/$id'] = true;
        }
        for (final id in removals) {
          pending['${kind.name}/$id'] = false;
        }
        await _prefs.set(
          UserPreferences.sportsFollowChanges,
          jsonEncode(pending),
        );
      }
      if (!isCurrentAccount()) return;
      final pref = kind == SportsFollowKind.teams
          ? UserPreferences.sportsTeamFollows
          : UserPreferences.sportsLeagueFollows;
      final values = sportsFollowIds(_prefs.get(pref));
      values.removeAll(removals);
      values.addAll(additions);
      await _prefs.set(pref, values.join(','));
    });
    _edit = edit;
    return edit;
  }

  String get _pending => _prefs.get(UserPreferences.sportsFollowChanges);

  Future<void> synchronize() {
    return _reconciliation ??= _sync().whenComplete(
      () => _reconciliation = null,
    );
  }

  Future<void> _sync() async {
    final server = api;
    if (server == null) return;
    try {
      while (isCurrentAccount()) {
        await _edit;
        if (!isCurrentAccount()) return;
        final remote = await server.getDisplayPreferences(_id, client: _client);
        await _edit;
        if (!isCurrentAccount() || remote.id.isEmpty) return;

        final rawChanges = _pending;
        final changes = _changes(rawChanges);
        final teamList = remote.customPrefs['followedTeams'];
        final leagueList = remote.customPrefs['followedLeagues'];
        if (teamList == null && leagueList == null && changes.isEmpty) return;

        final teams = sportsFollowIds(
          teamList ?? _prefs.get(UserPreferences.sportsTeamFollows),
        );
        final leagues = sportsFollowIds(
          leagueList ?? _prefs.get(UserPreferences.sportsLeagueFollows),
        );
        for (final entry in changes.entries) {
          final slash = entry.key.indexOf('/');
          if (slash < 0) continue;
          final values = switch (entry.key.substring(0, slash)) {
            'teams' => teams,
            'leagues' => leagues,
            _ => null,
          };
          final id = entry.key.substring(slash + 1);
          if (values == null || id.isEmpty) continue;
          if (entry.value) {
            values.add(id);
          } else {
            values.remove(id);
          }
        }
        final updatedTeams = teams.join(',');
        final updatedLeagues = leagues.join(',');
        if (changes.isNotEmpty) {
          await server.saveDisplayPreferences(
            _id,
            DisplayPreferences(
              id: remote.id,
              sortBy: remote.sortBy,
              sortOrder: remote.sortOrder,
              viewType: remote.viewType,
              customPrefs: {
                ...remote.customPrefs,
                'followedTeams': updatedTeams,
                'followedLeagues': updatedLeagues,
              },
            ),
            client: _client,
          );
        }
        await _edit;
        if (!isCurrentAccount()) return;
        if (_pending != rawChanges) continue;
        if (_prefs.get(UserPreferences.sportsTeamFollows) != updatedTeams) {
          await _prefs.set(UserPreferences.sportsTeamFollows, updatedTeams);
        }
        if (!isCurrentAccount()) return;
        if (_pending != rawChanges) continue;
        if (_prefs.get(UserPreferences.sportsLeagueFollows) != updatedLeagues) {
          await _prefs.set(UserPreferences.sportsLeagueFollows, updatedLeagues);
        }
        if (!isCurrentAccount()) return;
        if (_pending != rawChanges) continue;
        if (changes.isNotEmpty) {
          await _prefs.set(UserPreferences.sportsFollowChanges, '');
        }
        return;
      }
    } on Exception {
      // Compatible read-only and offline servers keep the local list and
      // pending edits. The next activation can retry for the same account.
    }
  }

  static Map<String, bool> _changes(String source) {
    if (source.isEmpty) return {};
    try {
      final value = jsonDecode(source);
      return {
        if (value is Map<String, dynamic>)
          for (final entry in value.entries)
            if (entry.value is bool) entry.key: entry.value as bool,
      };
    } on FormatException {
      return {};
    }
  }
}
