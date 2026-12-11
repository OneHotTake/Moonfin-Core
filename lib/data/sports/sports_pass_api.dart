import 'package:dio/dio.dart';
import 'package:server_core/server_core.dart';

import '../services/plugin_sync_service.dart';
import 'sports_schedule.dart';

enum SportsGameBooking { scheduled, alreadyScheduled, pending }

typedef SportsReplayEdition = ({String itemId, String kind});

class SportsPassDraft {
  const SportsPassDraft(this.league, {this.team});

  final SportsLeague league;
  final SportsTeam? team;

  Map<String, Object?> request({int? season, bool includePreseason = false}) =>
      {
        'league': league.name,
        if (team != null) 'teamId': team!.id,
        'season': ?season,
        'includePreseason': includePreseason,
      };
}

class SportsPassGame {
  SportsPassGame.fromJson(Map<String, dynamic> json)
    : id = json['fixtureId'] as String,
      title = json['title'] as String,
      starts = DateTime.parse(json['startUtc'] as String),
      state = json['state'] as String,
      channel = json['channel'] as String?,
      airTime = DateTime.tryParse(json['airsUtc']?.toString() ?? ''),
      detail = json['detail'] as String?;

  final String id;
  final String title;
  final DateTime starts;
  final String state;
  final String? channel;
  final DateTime? airTime;
  final String? detail;
}

class SportsPassScope {
  SportsPassScope.fromJson(Map<String, dynamic> json)
    : league = json['league'] as String,
      teamName = json['teamName'] as String?,
      season = json['season'] as int;

  final String league;
  final String? teamName;
  final int season;

  String get label =>
      SportsLeague.values
          .where((item) => item.name == league)
          .firstOrNull
          ?.label ??
      league;
}

class SportsPassPreview {
  SportsPassPreview.fromJson(Map<String, dynamic> json)
    : scope = SportsPassScope.fromJson(_object(json['scope'])),
      games = _games(json['games']);

  final SportsPassScope scope;
  final List<SportsPassGame> games;
}

class SportsPass {
  SportsPass.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      scope = SportsPassScope.fromJson(_object(json['scope'])),
      paused = json['paused'] as bool,
      revision = json['revision'] as int,
      lastChecked = DateTime.tryParse(json['lastCheckedUtc']?.toString() ?? ''),
      error = json['error'] as String?,
      games = _games(json['games']);

  final String id;
  final SportsPassScope scope;
  final bool paused;
  final int revision;
  final DateTime? lastChecked;
  final String? error;
  final List<SportsPassGame> games;
}

Map<String, dynamic> _object(Object? value) => {
  for (final entry in (value as Map).cast<String, dynamic>().entries)
    if (entry.key.isNotEmpty)
      '${entry.key[0].toLowerCase()}${entry.key.substring(1)}': entry.value,
};

List<SportsPassGame> _games(Object? value) => (value as List)
    .map((game) => SportsPassGame.fromJson(_object(game)))
    .toList(growable: false);

/// Passes are persisted and scheduled by Moonbase. The app only previews,
/// submits and displays them, using the active account's permissions.
class SportsPassApi {
  SportsPassApi(MediaServerClient client, this._isCurrent, {Dio? dio})
    : _dio = dio ?? Dio(pluginRequestOptions()),
      _baseUrl = client.baseUrl,
      _authorization = buildServerAuthorizationHeader(
        scheme: 'MediaBrowser',
        deviceInfo: client.deviceInfo,
        accessToken: client.accessToken,
      ) {
    if (dio == null) configureServerDio(_dio);
  }

  final Dio _dio;
  final String _baseUrl;
  final String _authorization;
  final bool Function() _isCurrent;
  static const _path = '/Moonfin/LiveTv/SportsPasses';

  Future<List<SportsReplayEdition>> replays(SportsGame game) async {
    final day = game.start.toUtc().toIso8601String().substring(0, 10);
    try {
      final data = await _request(
        'GET',
        '/Moonfin/Sports/Replays/${game.league.name}/${Uri.encodeComponent(game.id)}?day=$day',
      );
      return [
        for (final entry in _object(data)['editions'] as List)
          (
            itemId: _object(entry)['itemId'] as String,
            kind: _object(entry)['kind'] as String,
          ),
      ];
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) return const [];
      rethrow;
    }
  }

  Future<SportsGameBooking?> recordGame(
    SportsGame game,
    String programId,
    DateTime airingStart,
  ) async {
    try {
      final data = await _request('POST', '$_path/RecordGame', {
        'league': game.league.name,
        'fixtureId': game.id,
        'programId': programId,
        'kickoff': game.start.toUtc().toIso8601String(),
        'airingStart': airingStart.toUtc().toIso8601String(),
      });
      return SportsGameBooking.values.byName(_object(data)['state'] as String);
    } on DioException catch (error) {
      // An older server or a disabled feature can still record via Live TV.
      // Never fall back after an error that could have followed a DVR write.
      if (error.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<bool> available() async {
    try {
      await list();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<List<SportsPass>> list() async {
    final result = await _request('GET', _path);
    return (result as List)
        .map((pass) => SportsPass.fromJson(_object(pass)))
        .toList(growable: false);
  }

  Future<SportsPassPreview> preview(
    SportsPassDraft draft, {
    int? season,
    bool includePreseason = false,
  }) async {
    final result = await _request(
      'POST',
      '$_path/Preview',
      draft.request(season: season, includePreseason: includePreseason),
    );
    return SportsPassPreview.fromJson(_object(result));
  }

  Future<SportsPass> create(
    SportsPassDraft draft, {
    required int season,
    bool includePreseason = false,
  }) async {
    final result = await _request(
      'POST',
      _path,
      draft.request(season: season, includePreseason: includePreseason),
    );
    return SportsPass.fromJson(_object(result));
  }

  Future<SportsPass> change(
    SportsPass pass, {
    bool? paused,
    SportsPassGame? game,
    bool? skip,
  }) async {
    final result = await _request(
      'PATCH',
      '$_path/${Uri.encodeComponent(pass.id)}',
      {
        'revision': pass.revision,
        'paused': ?paused,
        'fixtureId': ?game?.id,
        'skip': ?skip,
      },
    );
    return SportsPass.fromJson(_object(result));
  }

  Future<Object?> _request(String method, String path, [Object? data]) async {
    if (!_isCurrent()) {
      throw StateError('The active server or account changed.');
    }
    final response = await _dio.request<Object?>(
      '$_baseUrl$path',
      data: data,
      options: Options(
        method: method,
        headers: {
          'Authorization': _authorization,
          'Accept': 'application/json',
        },
      ),
    );
    if (!_isCurrent()) {
      throw StateError('The active server or account changed.');
    }
    return response.data;
  }
}
