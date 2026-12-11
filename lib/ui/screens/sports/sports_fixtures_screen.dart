import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../auth/repositories/session_repository.dart';
import '../../../data/services/recording_owners_service.dart';
import '../../../data/sports/formula_one_schedule.dart';
import '../../../data/sports/sports_follows_store.dart';
import '../../../data/sports/sports_live_channels.dart';
import '../../../data/sports/sports_pass_api.dart';
import '../../../data/sports/sports_schedule.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/user_preferences.dart';
import '../../navigation/destinations.dart';
import '../../widgets/focus/request_initial_focus.dart';
import '../../widgets/live_tv/incomplete_recording.dart';
import '../../widgets/navigation_layout.dart';
import 'sports_content_padding.dart';
import 'sports_game_screen.dart';
import 'sports_schedule_cards.dart';
import 'sports_recording_passes_screen.dart';

typedef _GuideListing = ({
  String title,
  String channelId,
  DateTime start,
  bool live,
});

enum _ScheduleRange { today, upcoming, yesterday }

class SportsFixturesScreen extends StatefulWidget {
  const SportsFixturesScreen({
    super.key,
    this.league,
    this.gameId,
    this.schedule,
  });

  final String? league;
  final String? gameId;
  final SportsSchedule? schedule;

  @override
  State<SportsFixturesScreen> createState() => _SportsFixturesScreenState();
}

class _SportsFixturesScreenState extends State<SportsFixturesScreen> {
  late final _http = widget.schedule == null ? http.Client() : null;
  final _prefs = GetIt.instance<UserPreferences>();
  late final _schedule = widget.schedule ?? SportsSchedule(_http!);
  late Future<List<SportsGame>> _games;
  late final Timer _refreshTimer;
  Future<List<_GuideListing>>? _guide;
  late final _passApi = _sportsPassApi();
  late final _passesAvailable = _passApi?.available();
  bool get _hasFixtures =>
      widget.schedule != null || SportsSchedule.configuredFeed != null;
  MediaServerClient? get _guideServer {
    final deps = GetIt.instance;
    if (!deps.isRegistered<MediaServerClient>()) return null;
    final client = deps<MediaServerClient>();
    return client.serverType == ServerType.silo ? null : client;
  }

  SportsLeague _league = SportsLeague.nfl;
  bool _myTeams = false;
  late final _follows = _activeFollowsStore();
  bool _watching = false;
  bool _recording = false;
  SportsTeam? _team;
  int _limit = 12;
  _ScheduleRange _range = _ScheduleRange.today;
  (SportsLeague, String)? _featured;

  Set<String> get _teams =>
      sportsFollowIds(_prefs.get(UserPreferences.sportsTeamFollows));
  Set<String> get _leagues =>
      sportsFollowIds(_prefs.get(UserPreferences.sportsLeagueFollows));
  bool get _showScores => _prefs.get(UserPreferences.sportsShowScores);

  @override
  void initState() {
    super.initState();
    _league =
        SportsLeague.values
            .where((league) => league.name == widget.league)
            .firstOrNull ??
        SportsLeague.nfl;
    _load();
    if (_hasFixtures) {
      unawaited(_loadFollows());
      if (widget.gameId != null) unawaited(_openRequestedGame());
    }
    _prefs.addListener(_prefsChanged);
    _refreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted &&
          ModalRoute.of(context)?.isCurrent == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        setState(_load);
      }
    });
  }

  @override
  void dispose() {
    _refreshTimer.cancel();
    _prefs.removeListener(_prefsChanged);
    _http?.close();
    super.dispose();
  }

  Future<void> _openRequestedGame() async {
    try {
      final games = await _games;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final game = games.where((game) => game.id == widget.gameId).firstOrNull;
      if (game != null) _showGame(game);
    } on Exception {
      // The fixtures list displays the fetch error and its retry action.
    }
  }

  void _prefsChanged() {
    if (mounted) setState(() {});
  }

  void _load() {
    if (!_hasFixtures) {
      _guide = _loadGuide();
      return;
    }
    final now = DateTime.now();
    final lookup = switch (_team) {
      final SportsTeam team => _schedule.gamesForTeam(_league, team, now),
      null when _myTeams => _schedule.followedFixtures(_teams, _leagues, now),
      null => _schedule.fixtures(_league, now),
    };
    _games = lookup.onError<Exception>((error, stack) {
      if (mounted && _guideServer != null) {
        // Catch this separately until the fallback widget attaches.
        _guide = _loadGuide().onError<Exception>((_, _) => const []);
      }
      Error.throwWithStackTrace(error, stack);
    });
  }

  Future<List<_GuideListing>> _loadGuide() async {
    final server = _guideServer;
    if (server == null) return const [];
    final now = DateTime.now();
    final end = now.add(const Duration(hours: 4));
    final response = await server.liveTvApi
        .getGuide(
          startDate: now,
          endDate: end,
          isSports: true,
          enableImages: false,
          enableUserData: false,
        )
        .timeout(const Duration(seconds: 10));
    final listings = <_GuideListing>[];
    final seen = <(String, String, DateTime)>{};
    for (final row
        in (response['Items'] as List? ?? const []).whereType<Map>()) {
      final channelId = row['ChannelId']?.toString() ?? '';
      final title = (row['EpisodeTitle'] ?? row['Name'])?.toString() ?? '';
      final start = DateTime.tryParse(row['StartDate']?.toString() ?? '');
      final finish = DateTime.tryParse(row['EndDate']?.toString() ?? '');
      if (row['IsSports'] != true ||
          title.isEmpty ||
          channelId.isEmpty ||
          start == null ||
          finish == null ||
          start.isAfter(end) ||
          !finish.isAfter(now) ||
          !seen.add((channelId, title, start))) {
        continue;
      }
      listings.add((
        title: title,
        channelId: channelId,
        start: start,
        live: !start.isAfter(now),
      ));
    }
    return listings..sort((a, b) => a.start.compareTo(b.start));
  }

  Iterable<Widget> _guidePreview(AppLocalizations l10n) sync* {
    if (_guideServer == null) return;
    yield FutureBuilder(
      future: _guide,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return ListTile(
            title: Text(l10n.unableToConnectToServer),
            trailing: TextButton(
              onPressed: () => setState(_load),
              child: Text(l10n.retry),
            ),
          );
        }
        final listings = snapshot.data;
        if (listings == null) return const LinearProgressIndicator();
        if (listings.isEmpty) {
          return ListTile(title: Text(l10n.sportsNoGuideListings));
        }
        final material = MaterialLocalizations.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (live, label) in [
              (true, l10n.sportsLiveNow),
              (false, l10n.sportsUpcoming),
            ])
              if (listings.any((listing) => listing.live == live)) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 24, 12, 8),
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                for (final listing
                    in listings
                        .where((listing) => listing.live == live)
                        .take(6))
                  ListTile(
                    title: Text(listing.title),
                    subtitle: Text(
                      material.formatTimeOfDay(
                        TimeOfDay.fromDateTime(listing.start.toLocal()),
                      ),
                    ),
                    trailing: Icon(
                      live ? Icons.play_circle : Icons.chevron_right,
                    ),
                    onTap: () => context.push(
                      live
                          ? Destinations.liveTvChannel(listing.channelId)
                          : '${Destinations.liveTvGuide}?filter=sports',
                    ),
                  ),
              ],
          ],
        );
      },
    );
  }

  Map<String, dynamic> _channelChoices() {
    try {
      final value = jsonDecode(
        _prefs.get(UserPreferences.sportsChannelChoices),
      );
      return value is Map<String, dynamic> ? value : {};
    } on FormatException {
      return {};
    }
  }

  SportsPassApi? _sportsPassApi({bool requireRecordingPermission = true}) {
    final client = _guideServer;
    final deps = GetIt.instance;
    if (client == null ||
        client.serverType != ServerType.jellyfin ||
        client.accessToken?.isNotEmpty != true ||
        (requireRecordingPermission && !canManageLiveTv()) ||
        !deps.isRegistered<SessionRepository>()) {
      return null;
    }
    final session = deps<SessionRepository>();
    final generation = session.accountSelectionGeneration;
    if (generation == null) return null;
    return SportsPassApi(
      client,
      () =>
          session.accountSelectionGeneration == generation &&
          identical(client, _guideServer),
    );
  }

  Future<void> _openPasses([SportsPassDraft? draft]) async {
    final api = _passApi;
    if (api == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) =>
            SportsRecordingPassesScreen(api: api, draft: draft),
      ),
    );
  }

  Widget _passActions(AppLocalizations l10n) => FutureBuilder(
    future: _passesAvailable,
    builder: (context, snapshot) {
      if (snapshot.data != true) return const SizedBox.shrink();
      final team = _team;
      return Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          if (!_myTeams)
            FilledButton.tonalIcon(
              onPressed: () =>
                  _openPasses(SportsPassDraft(_league, team: team)),
              icon: const Icon(Icons.fiber_manual_record),
              label: Text(
                team == null ? l10n.sportsRecordSeason : l10n.sportsRecordTeam,
              ),
            ),
          OutlinedButton(
            onPressed: _openPasses,
            child: Text(l10n.sportsRecordingPasses),
          ),
        ],
      );
    },
  );

  SportsFollowsStore _activeFollowsStore() {
    final deps = GetIt.instance;
    if (!deps.isRegistered<SessionRepository>() ||
        !deps.isRegistered<MediaServerClient>()) {
      return SportsFollowsStore(_prefs, isCurrentAccount: () => mounted);
    }
    return SportsFollowsStore.forSession(
      _prefs,
      deps<SessionRepository>(),
      deps<MediaServerClient>(),
    );
  }

  Future<void> _loadFollows() async {
    await _follows.synchronize();
    if (mounted && _myTeams) setState(_load);
  }

  void _selectLeague(SportsLeague league) {
    if (league == _league && !_myTeams) return;
    setState(() {
      _league = league;
      _myTeams = false;
      _team = null;
      _limit = 12;
      _load();
    });
  }

  Future<void> _toggleLeague() async {
    final before = _leagues;
    final after = {...before};
    if (!after.remove(_league.name)) after.add(_league.name);
    await _follows.update(SportsFollowKind.leagues, before, after);
    if (mounted && _myTeams) setState(_load);
    unawaited(_loadFollows());
  }

  Future<void> _findTeam() async {
    final league = _league;
    final team = await showDialog<SportsTeam>(
      context: context,
      builder: (_) => _FollowTeamsDialog(
        league: league,
        roster: _schedule.teams(league),
        followed: const {},
        findTeam: true,
      ),
    );
    if (!mounted || team == null || league != _league) return;
    setState(() {
      _team = team;
      _range = _ScheduleRange.upcoming;
      _myTeams = false;
      _limit = 12;
      _load();
    });
  }

  Future<void> _pickTeams() async {
    final before = _teams;
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _FollowTeamsDialog(
        league: _league,
        roster: _schedule.teams(_league),
        followed: before,
      ),
    );
    if (selected == null || !mounted) return;
    await _follows.update(SportsFollowKind.teams, before, selected);
    if (mounted && _myTeams) setState(_load);
    unawaited(_loadFollows());
  }

  void _showStandings() {
    final l10n = AppLocalizations.of(context);
    final rows = _schedule.standings(_league);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${_league.label} · ${l10n.sportsStandings}'),
        content: SizedBox(
          width: 460,
          child: FutureBuilder(
            future: rows,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Text(l10n.unableToConnectToServer);
              final table = snapshot.data;
              if (table == null) return const LinearProgressIndicator();
              if (table.isEmpty) return Text(l10n.noItems);
              return ListView.builder(
                shrinkWrap: true,
                itemCount: table.length,
                itemBuilder: (_, i) => ListTile(
                  title: Text(table[i].team),
                  trailing: Text(table[i].record),
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.done),
          ),
        ],
      ),
    );
  }

  Future<void> _watch(SportsGame game, {String? channelId}) async {
    if (_watching) return;
    setState(() => _watching = true);
    final l10n = AppLocalizations.of(context);
    final sessions = GetIt.instance<SessionRepository>();
    final serverId = sessions.activeServerId;
    final generation = sessions.accountSelectionGeneration;
    List<SportsChannel> matches;
    try {
      final api = GetIt.instance<MediaServerClient>().liveTvApi;
      matches = await channelsForSportsGame(
        api,
        game,
        DateTime.now(),
      ).timeout(const Duration(seconds: 15));
    } on Exception {
      matches = const [];
    } finally {
      if (mounted) setState(() => _watching = false);
    }

    if (!mounted ||
        generation == null ||
        sessions.accountSelectionGeneration != generation) {
      return;
    }
    if (matches.isEmpty ||
        (channelId != null && !matches.any((match) => match.id == channelId))) {
      _offerGuide(l10n);
      return;
    }

    final choices = _channelChoices();
    final key = '${serverId ?? ''}:${game.league.name}';
    final preferred = matches
        .where((match) => match.id == (channelId ?? choices[key]))
        .firstOrNull;
    final channel = matches.length == 1
        ? matches.single
        : preferred ??
              await showDialog<SportsChannel>(
                context: context,
                builder: (context) => SimpleDialog(
                  title: Text(l10n.sportsChooseChannel),
                  children: [
                    for (final match in matches)
                      SimpleDialogOption(
                        child: Text(match.name),
                        onPressed: () => Navigator.pop(context, match),
                      ),
                  ],
                ),
              );
    if (!mounted ||
        channel == null ||
        sessions.accountSelectionGeneration != generation) {
      return;
    }
    if (serverId != null && matches.length > 1) {
      choices[key] = channel.id;
      unawaited(
        _prefs.set(UserPreferences.sportsChannelChoices, jsonEncode(choices)),
      );
    }
    await context.push(Destinations.liveTvChannel(channel.id));
  }

  void _offerGuide(AppLocalizations l10n, {String? message}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message ?? l10n.sportsNoVerifiedBroadcast),
        action: SnackBarAction(
          label: l10n.guide,
          onPressed: () =>
              context.push('${Destinations.liveTvGuide}?filter=sports'),
        ),
      ),
    );
  }

  bool _canRecord(SportsGame game) =>
      !_recording &&
      _guideServer != null &&
      canManageLiveTv() &&
      (game.state == SportsGameState.live ||
          game.state == SportsGameState.upcoming) &&
      game.timeConfirmed;

  Future<SportsAiring?> _recordGame(
    SportsGame game,
    SportsAiring selected,
  ) async {
    if (!_canRecord(game)) return null;
    final deps = GetIt.instance;
    final session = deps<SessionRepository>();
    final generation = session.accountSelectionGeneration;
    if (generation == null) return null;
    final api = _guideServer!.liveTvApi;
    final l10n = AppLocalizations.of(context);
    final material = MaterialLocalizations.of(context);
    bool valid() =>
        mounted &&
        canManageLiveTv() &&
        session.accountSelectionGeneration == generation;
    String channelAndTime(SportsAiring airing) =>
        '${airing.channel.name} · ${material.formatShortDate(airing.start.toLocal())} '
        '${material.formatTimeOfDay(TimeOfDay.fromDateTime(airing.start.toLocal()))}';
    void announce(String message) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }

    setState(() => _recording = true);
    try {
      final matches = await recordingAiringsForSportsGame(
        api,
        game,
        DateTime.now(),
      ).timeout(const Duration(seconds: 15));
      if (!mounted || !valid()) return null;
      final airing = matches
          .where(
            (airing) =>
                airing.channel.id == selected.channel.id &&
                airing.program['Id'] == selected.program['Id'] &&
                airing.start.isAtSameMomentAs(selected.start),
          )
          .firstOrNull;
      if (airing == null) {
        _offerGuide(l10n, message: l10n.sportsGameTimeUnconfirmed);
        return null;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.sportsRecordGame),
          content: Text('${game.matchup}\n${channelAndTime(airing)}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.sportsRecordGame),
            ),
          ],
        ),
      );
      if (!valid() || confirmed != true) return null;
      final programId = airing.program['Id'].toString();
      final booking = await _sportsPassApi()?.recordGame(
        game,
        programId,
        airing.start,
      );
      if (!valid()) return null;
      if (booking != null) {
        switch (booking) {
          case SportsGameBooking.scheduled:
            announce(
              l10n.sportsRecordingSet(game.matchup, channelAndTime(airing)),
            );
            return airing;
          case SportsGameBooking.alreadyScheduled:
            announce(l10n.sportsAlreadyRecording(channelAndTime(airing)));
            return airing;
          case SportsGameBooking.pending:
            announce(l10n.sportsRecordingPending);
            return null;
        }
      }

      final gameConfirmed = await _schedule
          .confirmGameTime(game)
          .onError<Exception>((_, _) => false);
      if (!mounted || !valid()) return null;
      final current = await api.getProgram(programId);
      if (!mounted || !valid()) return null;
      final currentStart = DateTime.tryParse(
        current['StartDate']?.toString() ?? '',
      );
      if (!gameConfirmed ||
          current['Id']?.toString() != programId ||
          current['ChannelId']?.toString() != airing.channel.id ||
          currentStart?.isAtSameMomentAs(airing.start) != true ||
          !matchesSportsRecording(game, current, DateTime.now())) {
        _offerGuide(l10n, message: l10n.sportsGameTimeUnconfirmed);
        return null;
      }
      if (current['TimerId']?.toString().isNotEmpty == true ||
          airing.program['TimerId']?.toString().isNotEmpty == true) {
        announce(l10n.sportsAlreadyRecording(channelAndTime(airing)));
        return airing;
      }
      final outcome = await recordAiring(
        context: context,
        programId: programId,
        programName: game.matchup,
        programStart: airing.start,
        rawProgram: current,
        createTimer: () => createTimerWithOwner(api, programId),
        stillValid: valid,
        channel: airing.channel.name,
      );
      if (!mounted || !valid()) return null;
      final message = outcome == RecordAiringOutcome.recorded
          ? l10n.sportsRecordingSet(game.matchup, channelAndTime(airing))
          : recordAiringMessage(l10n, outcome, programId: programId);
      if (message != null) announce(message);
      return outcome == RecordAiringOutcome.recorded ? airing : null;
    } on StateError {
      if (valid()) rethrow;
      return null;
    } on Exception {
      if (valid()) announce(l10n.sportsRecordingUnavailable);
      return null;
    } finally {
      if (mounted) setState(() => _recording = false);
    }
  }

  Future<void> _showGame(SportsGame game) async {
    final server = _guideServer;
    final deps = GetIt.instance;
    final sessions = deps.isRegistered<SessionRepository>()
        ? deps<SessionRepository>()
        : null;
    final generation = sessions?.accountSelectionGeneration;
    bool valid() =>
        mounted && sessions?.accountSelectionGeneration == generation;
    final serverId = sessions?.activeServerId;
    final replayApi = serverId != null && game.state == SportsGameState.finished
        ? _sportsPassApi(requireRecordingPermission: false)
        : null;
    String? watchChannel;
    final action = await Navigator.of(context).push<SportsGameAction>(
      MaterialPageRoute(
        builder: (context) => SportsGameScreen(
          game: game,
          loadReplay: replayApi == null ? null : () => replayApi.replays(game),
          onWatchReplay: replayApi == null
              ? null
              : (itemId) async {
                  final router = GoRouter.of(context);
                  var current = <SportsReplayEdition>[];
                  try {
                    current = await replayApi.replays(game);
                  } catch (_) {
                    // A replay can disappear if the recording was moved or deleted.
                  }
                  if (!context.mounted ||
                      !valid() ||
                      sessions?.activeServerId != serverId) {
                    return;
                  }
                  if (current.any((edition) => edition.itemId == itemId)) {
                    await router.push<void>(
                      Destinations.item(
                        itemId,
                        serverId: serverId,
                        full: true,
                        rememberReplayEdition: true,
                      ),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          AppLocalizations.of(context).sportsReplayUnavailable,
                        ),
                      ),
                    );
                  }
                },
          onRecord: _canRecord(game)
              ? (airing) => _recordGame(game, airing)
              : null,
          onWatchChannel: (channel) => watchChannel = channel,
          preferredLiveChannel:
              _channelChoices()['${sessions?.activeServerId ?? ''}:${game.league.name}']
                  ?.toString(),
          description: _description(context, game, includeScore: false),
          showScores: _showScores,
          followedTeams: _teams,
          onFollow: (team) async {
            if (!valid()) return;
            final before = _teams;
            final after = {...before};
            final key = sportsTeamKey(game.league, team.id);
            if (!after.remove(key)) after.add(key);
            await _follows.update(SportsFollowKind.teams, before, after);
            if (valid() && _myTeams) setState(_load);
            if (valid()) unawaited(_loadFollows());
          },
          loadAirings:
              server == null ||
                  !game.timeConfirmed ||
                  (game.state != SportsGameState.upcoming &&
                      game.state != SportsGameState.live)
              ? null
              : () async {
                  final now = DateTime.now();
                  final match = game.state == SportsGameState.live
                      ? liveAiringsForSportsGame
                      : recordingAiringsForSportsGame;
                  final result = await match(
                    server.liveTvApi,
                    game,
                    now,
                  ).timeout(const Duration(seconds: 15));
                  if (!valid()) return const [];
                  return result;
                },
          loadStandings: () => _schedule.standings(game.league),
          loadDetails: game.state != SportsGameState.postponed
              ? () => _schedule.details(game)
              : null,
        ),
      ),
    );
    if (!mounted || !valid() || action == null) return;
    switch (action) {
      case SportsGameAction.watch:
        await _watch(game, channelId: watchChannel);
      case SportsGameAction.schedule:
        await context.push(Destinations.liveTvSchedule);
      case SportsGameAction.guide:
        await context.push('${Destinations.liveTvGuide}?filter=sports');
    }
  }

  String _description(
    BuildContext context,
    SportsGame game, {
    bool includeScore = true,
  }) {
    final localTime = game.start.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatShortDate(
      game.timeConfirmed ? localTime : game.start.toUtc(),
    );
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(localTime),
    );
    final awayScore = game.awayScore;
    final homeScore = game.homeScore;
    return [
      '$date · ${game.timeConfirmed ? time : AppLocalizations.of(context).sportsTimeTbd}',
      if (includeScore && _showScores && awayScore != null && homeScore != null)
        '$awayScore – $homeScore',
      if (game.state == SportsGameState.postponed)
        game.status.isEmpty
            ? AppLocalizations.of(context).sportsScheduleChanges
            : game.status,
      if (_showScores &&
          game.state != SportsGameState.upcoming &&
          game.status.isNotEmpty)
        game.status,
    ].join('  ·  ');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final followedLeagues = _leagues;
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      body: NavigationLayout(
        activeRoute: Destinations.sports,
        pinTopToolbar: true,
        child: RequestInitialFocus(
          child: ListView(
            padding: sportsContentPadding(context, _prefs),
            children: [
              Text(
                l10n.sports,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (_hasFixtures)
                    FilledButton.icon(
                      onPressed: _findTeam,
                      icon: const Icon(Icons.search),
                      label: Text(l10n.sportsFindTeam),
                    ),
                  if (_guideServer != null)
                    OutlinedButton.icon(
                      onPressed: () => context.push(
                        '${Destinations.liveTvGuide}?filter=sports',
                      ),
                      icon: const Icon(Icons.live_tv),
                      label: Text(l10n.sportsGuide),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => context.push(Destinations.sportsReplays),
                    icon: const Icon(Icons.video_library_outlined),
                    label: Text(l10n.sportsReplays),
                  ),
                  if (FormulaOneSchedule.configuredFeed != null)
                    OutlinedButton.icon(
                      onPressed: () => context.push(Destinations.formulaOne),
                      icon: const Icon(Icons.sports_motorsports),
                      label: Text(l10n.sportsFormulaOne),
                    ),
                ],
              ),
              if (!_hasFixtures) ..._guidePreview(l10n),
              if (_hasFixtures) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 250),
                      child: DropdownButton<SportsLeague?>(
                        isExpanded: true,
                        value: _myTeams ? null : _league,
                        onChanged: (league) {
                          if (league != null) {
                            _selectLeague(league);
                            return;
                          }
                          setState(() {
                            _myTeams = true;
                            _team = null;
                            _limit = 12;
                            _load();
                          });
                        },
                        items: [
                          DropdownMenuItem(child: Text(l10n.sportsMyTeams)),
                          for (final league in SportsLeague.values)
                            DropdownMenuItem(
                              value: league,
                              child: Text(
                                followedLeagues.contains(league.name)
                                    ? '★ ${league.label}'
                                    : league.label,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: l10n.filters,
                      icon: const Icon(Icons.tune),
                      onSelected: (action) {
                        switch (action) {
                          case 'teams':
                            _pickTeams();
                          case 'league':
                            _toggleLeague();
                          case 'home':
                            _prefs.set(
                              UserPreferences.sportsHomeRow,
                              !_prefs.get(UserPreferences.sportsHomeRow),
                            );
                          case 'standings':
                            _showStandings();
                          case 'scores':
                            _prefs.set(
                              UserPreferences.sportsShowScores,
                              !_showScores,
                            );
                        }
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'teams',
                          child: Text(l10n.sportsFollowTeams),
                        ),
                        CheckedPopupMenuItem(
                          value: 'league',
                          checked: followedLeagues.contains(_league.name),
                          child: Text(l10n.sportsFollowLeague),
                        ),
                        CheckedPopupMenuItem(
                          value: 'home',
                          checked: _prefs.get(UserPreferences.sportsHomeRow),
                          child: Text(l10n.sportsShowOnHome),
                        ),
                        PopupMenuItem(
                          value: 'standings',
                          child: Text(l10n.sportsStandings),
                        ),
                        CheckedPopupMenuItem(
                          value: 'scores',
                          checked: _showScores,
                          child: Text(l10n.sportsShowScores),
                        ),
                      ],
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (range, label) in [
                      (_ScheduleRange.today, l10n.sportsToday),
                      (_ScheduleRange.upcoming, l10n.sportsUpcoming),
                      (_ScheduleRange.yesterday, l10n.sportsYesterday),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: _range == range,
                        onSelected: (_) => setState(() {
                          _range = range;
                          _limit = 12;
                        }),
                      ),
                  ],
                ),
                if (_team case final team?)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: InputChip(
                      label: Text(team.name),
                      onDeleted: () => setState(() {
                        _team = null;
                        _load();
                      }),
                    ),
                  ),
                if (_passApi != null) _passActions(l10n),
                if (_watching) const LinearProgressIndicator(),
                FutureBuilder(
                  key: ValueKey((_league, _myTeams, _team?.id)),
                  future: _games,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Column(
                        children: [
                          ListTile(
                            title: Text(l10n.sportsScheduleUnavailable),
                            trailing: TextButton(
                              onPressed: () => setState(_load),
                              child: Text(l10n.retry),
                            ),
                          ),
                          ..._guidePreview(l10n),
                        ],
                      );
                    }
                    if (!snapshot.hasData) {
                      return const LinearProgressIndicator();
                    }
                    final games = _rangeGames(snapshot.data!);
                    if (games.isEmpty) {
                      return ListTile(title: Text(l10n.noItems));
                    }
                    final featured =
                        games
                            .where(
                              (game) => (game.league, game.id) == _featured,
                            )
                            .firstOrNull ??
                        games.first;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        LayoutBuilder(
                          builder: (context, constraints) {
                            if (!sportsUsesWideSchedule(constraints.maxWidth)) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding: const EdgeInsets.only(top: 14),
                              child: Card(
                                margin: EdgeInsets.zero,
                                child: ListTile(
                                  title: Text(featured.matchup),
                                  subtitle: Text(
                                    _description(context, featured),
                                  ),
                                  trailing: FilledButton(
                                    onPressed: () => _showGame(featured),
                                    child: Text(l10n.details),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                        ..._scheduleGroups(context, games),
                        if (games.length > _limit)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TextButton(
                              onPressed: () => setState(() => _limit += 12),
                              child: Text(l10n.seeAll),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<SportsGame> _rangeGames(List<SportsGame> games) {
    final now = DateTime.now();
    final today = DateUtils.dateOnly(now);
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final result = games.where((game) {
      final local = game.start.toLocal();
      return switch (_range) {
        _ScheduleRange.today =>
          DateUtils.isSameDay(local, today) ||
              game.state == SportsGameState.live,
        _ScheduleRange.upcoming =>
          game.state == SportsGameState.upcoming ||
              (game.state == SportsGameState.postponed &&
                  !local.isBefore(today)),
        _ScheduleRange.yesterday => DateUtils.isSameDay(local, yesterday),
      };
    }).toList();
    result.sort((first, second) {
      if (_range == _ScheduleRange.today && first.state != second.state) {
        if (first.state == SportsGameState.live) return -1;
        if (second.state == SportsGameState.live) return 1;
      }
      return first.start.compareTo(second.start);
    });
    return result;
  }

  Iterable<Widget> _scheduleGroups(
    BuildContext context,
    List<SportsGame> games,
  ) sync* {
    final material = MaterialLocalizations.of(context);
    final groups = <DateTime, List<SportsGame>>{};
    for (final game in games.take(_limit)) {
      final day = DateUtils.dateOnly(game.start.toLocal());
      groups.putIfAbsent(day, () => []).add(game);
    }
    for (final entry in groups.entries) {
      yield Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(
          material.formatFullDate(entry.key),
          style: Theme.of(context).textTheme.titleLarge,
        ),
      );
      yield SportsScheduleCards(
        games: entry.value,
        description: (game) => [
          _description(context, game, includeScore: false),
          if (game.state == SportsGameState.live)
            AppLocalizations.of(context).sportsLiveNow,
        ].join(' · '),
        openGame: _showGame,
        onFocusGame: (game) {
          final key = (game.league, game.id);
          if (_featured != key) setState(() => _featured = key);
        },
        showScores: _showScores,
      );
    }
  }
}

class _FollowTeamsDialog extends StatefulWidget {
  const _FollowTeamsDialog({
    required this.league,
    required this.roster,
    required this.followed,
    this.findTeam = false,
  });

  final SportsLeague league;
  final Future<List<SportsTeam>> roster;
  final Set<String> followed;
  final bool findTeam;

  @override
  State<_FollowTeamsDialog> createState() => _FollowTeamsDialogState();
}

class _FollowTeamsDialogState extends State<_FollowTeamsDialog> {
  late final _selection = {...widget.followed};
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(
        widget.findTeam
            ? l10n.sportsFindTeam
            : '${l10n.sportsFollowTeams} · ${widget.league.label}',
      ),
      content: SizedBox(
        width: 440,
        child: FutureBuilder(
          future: widget.roster,
          builder: (context, snapshot) {
            if (snapshot.hasError) return Text(l10n.unableToConnectToServer);
            final roster = snapshot.data;
            if (roster == null) return const LinearProgressIndicator();
            final filtered = roster
                .where(
                  (team) =>
                      team.name.toLowerCase().contains(_search) ||
                      team.abbreviation.toLowerCase() == _search,
                )
                .toList();
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  onChanged: (text) =>
                      setState(() => _search = text.trim().toLowerCase()),
                  decoration: InputDecoration(labelText: l10n.search),
                ),
                const SizedBox(height: 8),
                if (filtered.isEmpty) Text(l10n.noResults),
                if (filtered.isNotEmpty)
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final team = filtered[i];
                        if (widget.findTeam) {
                          return ListTile(
                            title: Text(team.name),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => Navigator.pop(context, team),
                          );
                        }
                        final key = sportsTeamKey(widget.league, team.id);
                        return CheckboxListTile(
                          title: Text(team.name),
                          value: _selection.contains(key),
                          onChanged: (value) => setState(() {
                            if (value == true) {
                              _selection.add(key);
                            } else {
                              _selection.remove(key);
                            }
                          }),
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        if (!widget.findTeam)
          FilledButton(
            onPressed: () => Navigator.pop(context, _selection),
            child: Text(l10n.done),
          ),
      ],
    );
  }
}
