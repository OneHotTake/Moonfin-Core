import 'package:flutter/material.dart';

import '../../../data/sports/sports_live_channels.dart';
import '../../../data/sports/sports_pass_api.dart';
import '../../../data/sports/sports_schedule.dart';
import '../../../l10n/app_localizations.dart';
import '../../widgets/focus/dpad_list_tile.dart';
import '../../widgets/focus/request_initial_focus.dart';
import 'sports_game_detail_panel.dart';

enum SportsGameAction { watch, schedule, guide }

class SportsGameScreen extends StatefulWidget {
  const SportsGameScreen({
    super.key,
    required this.game,
    required this.description,
    required this.showScores,
    required this.followedTeams,
    required this.onFollow,
    required this.onWatchChannel,
    required this.loadStandings,
    this.preferredLiveChannel,
    this.loadDetails,
    this.loadAirings,
    this.onRecord,
    this.loadReplay,
    this.onWatchReplay,
  });

  final SportsGame game;
  final String description;
  final String? preferredLiveChannel;
  final bool showScores;
  final Set<String> followedTeams;
  final Future<void> Function(SportsTeam) onFollow;
  final ValueChanged<String> onWatchChannel;
  final Future<List<SportsStanding>> Function() loadStandings;
  final Future<SportsGameDetails> Function()? loadDetails;
  final Future<List<SportsAiring>> Function()? loadAirings;
  final Future<SportsAiring?> Function(SportsAiring)? onRecord;
  final Future<List<SportsReplayEdition>> Function()? loadReplay;
  final Future<void> Function(String)? onWatchReplay;

  @override
  State<SportsGameScreen> createState() => _SportsGameScreenState();
}

class _SportsGameScreenState extends State<SportsGameScreen> {
  late bool _showScores = widget.showScores;
  late Future<SportsGameDetails>? _details =
      _showScores || widget.game.state == SportsGameState.upcoming
      ? widget.loadDetails?.call()
      : null;
  late final _replay = widget.loadReplay?.call();
  late Future<List<SportsAiring>>? _airings = widget.loadAirings?.call();
  late final _followed = {...widget.followedTeams};
  Future<List<SportsStanding>>? _standings;
  SportsAiring? _selected;
  SportsAiring? _scheduled;
  bool _recording = false;
  bool _following = false;

  bool get _playing => widget.game.state == SportsGameState.live;

  Future<void> _follow(SportsTeam team) async {
    if (_following) return;
    setState(() => _following = true);
    try {
      await widget.onFollow(team);
      if (!mounted) return;
      final key = sportsTeamKey(widget.game.league, team.id);
      setState(() {
        if (!_followed.remove(key)) _followed.add(key);
      });
    } finally {
      if (mounted) setState(() => _following = false);
    }
  }

  Future<void> _record(SportsAiring airing) async {
    setState(() => _recording = true);
    try {
      final result = await widget.onRecord!(airing);
      if (mounted && result != null) setState(() => _scheduled = result);
    } finally {
      if (mounted) setState(() => _recording = false);
    }
  }

  String _airtime(SportsAiring airing) {
    final material = MaterialLocalizations.of(context);
    final date = airing.start.toLocal();
    return '${material.formatShortDate(date)} · ${material.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.game.league.label)),
    body: PopScope(
      canPop: !_recording,
      child: SafeArea(
        child: RequestInitialFocus(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 770;
                  final overview = Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _matchup(context),
                      if (_replay case final replay?) _watchReplay(replay),
                      if (_airings != null) _channels(context),
                    ],
                  );
                  final details = _statistics(context);
                  return ListView(
                    padding: EdgeInsets.fromLTRB(
                      wide ? 26 : 16,
                      12,
                      wide ? 26 : 16,
                      30,
                    ),
                    children: [
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: overview),
                            const SizedBox(width: 24),
                            Expanded(child: details),
                          ],
                        )
                      else ...[
                        overview,
                        details,
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _matchup(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final game = widget.game;
    final away = sportsTeamAccent(game.awayColor, scheme.primary);
    final home = sportsTeamAccent(game.homeColor, scheme.tertiary);

    Widget team(SportsTeam team, Color color, String? score) {
      final following = _followed.contains(sportsTeamKey(game.league, team.id));
      final action = following
          ? l10n.sportsUnfollowTeam(team.shortName)
          : l10n.sportsFollowTeam(team.shortName);
      return Expanded(
        child: Column(
          children: [
            _TeamScore(
              team: team,
              accent: color,
              score: _showScores ? score : null,
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                Tooltip(
                  message: action,
                  child: FilterChip(
                    label: Text(
                      following ? l10n.sportsFollowing : l10n.sportsFollow,
                    ),
                    selected: following,
                    onSelected: _following ? null : (_) => _follow(team),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          colors: [
            Color.alphaBlend(
              away.withValues(alpha: 0.19),
              scheme.surfaceContainer,
            ),
            scheme.surfaceContainer,
            Color.alphaBlend(
              home.withValues(alpha: 0.19),
              scheme.surfaceContainer,
            ),
          ],
        ),
      ),
      child: Column(
        children: [
          Text(
            widget.description,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          if (game.venue case final venue?)
            Text(venue, style: theme.textTheme.bodySmall),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              team(game.away, away, game.awayScore),
              const SizedBox(width: 8),
              team(game.home, home, game.homeScore),
            ],
          ),
        ],
      ),
    );
  }

  Widget _watchReplay(Future<List<SportsReplayEdition>> replay) =>
      FutureBuilder(
        future: replay,
        builder: (context, snapshot) {
          final editions = snapshot.data ?? const [];
          final onWatch = widget.onWatchReplay;
          if (editions.isEmpty || onWatch == null) {
            return const SizedBox.shrink();
          }
          final l10n = AppLocalizations.of(context);
          return Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (editions.length > 1)
                  Text(
                    l10n.sportsReplays,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                for (final edition in editions)
                  FilledButton.icon(
                    icon: const Icon(Icons.play_arrow),
                    onPressed: () => onWatch(edition.itemId),
                    label: Text(
                      editions.length == 1
                          ? l10n.sportsWatchReplay
                          : switch (edition.kind) {
                              'dvr' => l10n.sportsReplayDvrEdition,
                              'archive' => l10n.sportsReplayLibraryEdition,
                              'full' => l10n.sportsReplayFullGame,
                              'condensed' => l10n.sportsReplayCondensed,
                              'highlights' => l10n.sportsReplayHighlights,
                              _ => l10n.sportsWatchReplay,
                            },
                    ),
                  ),
              ],
            ),
          );
        },
      );

  Widget _channels(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.sportsOnYourChannels,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          FutureBuilder(
            future: _airings,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const LinearProgressIndicator();
              }
              final airings = snapshot.data ?? const <SportsAiring>[];
              if (airings.isEmpty) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      snapshot.hasError
                          ? l10n.unableToConnectToServer
                          : l10n.sportsNoVerifiedBroadcast,
                    ),
                    TextButton(
                      onPressed: () =>
                          Navigator.pop(context, SportsGameAction.guide),
                      child: Text(l10n.guide),
                    ),
                    if (snapshot.hasError)
                      TextButton(
                        onPressed: () => setState(() {
                          _airings = widget.loadAirings!();
                        }),
                        child: Text(l10n.retry),
                      ),
                  ],
                );
              }
              final scheduled =
                  _scheduled ??
                  airings
                      .where(
                        (airing) =>
                            airing.program['TimerId']?.toString().isNotEmpty ==
                            true,
                      )
                      .firstOrNull;
              final preferred = _playing
                  ? airings
                        .where(
                          (airing) =>
                              airing.channel.id == widget.preferredLiveChannel,
                        )
                        .firstOrNull
                  : null;
              final selected =
                  _selected ?? preferred ?? scheduled ?? airings.first;
              final canWatch =
                  _playing &&
                  matchesSportsBroadcast(
                    widget.game,
                    selected.program,
                    DateTime.now(),
                  );
              bool isSelected(SportsAiring airing) =>
                  selected.program['Id'] == airing.program['Id'] &&
                  selected.channel.id == airing.channel.id;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final airing in airings)
                    Card(
                      margin: const EdgeInsets.only(bottom: 6),
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: isSelected(airing)
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                      child: Semantics(
                        selected: isSelected(airing),
                        child: DpadListTile(
                          outerPadding: EdgeInsets.zero,
                          title: Text(airing.channel.name),
                          subtitle: Text(_airtime(airing)),
                          trailing: isSelected(airing)
                              ? const Icon(Icons.check_circle_outline)
                              : null,
                          onTap: _recording
                              ? null
                              : () => setState(() => _selected = airing),
                        ),
                      ),
                    ),
                  if (canWatch)
                    FilledButton.icon(
                      onPressed: () {
                        widget.onWatchChannel(selected.channel.id);
                        Navigator.pop(context, SportsGameAction.watch);
                      },
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text(l10n.sportsWatchLive),
                    ),
                  if (scheduled != null) ...[
                    Text(
                      l10n.sportsAlreadyRecording(
                        '${scheduled.channel.name} · ${_airtime(scheduled)}',
                      ),
                    ),
                    OutlinedButton(
                      onPressed: () =>
                          Navigator.pop(context, SportsGameAction.schedule),
                      child: Text(l10n.schedule),
                    ),
                  ] else if (widget.onRecord != null &&
                      selected.program['Id']?.toString().isNotEmpty == true)
                    FilledButton.icon(
                      onPressed: _recording ? null : () => _record(selected),
                      icon: const Icon(Icons.fiber_manual_record),
                      label: Text(l10n.sportsRecordGame),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _statistics(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_showScores && _details == null && widget.loadDetails != null)
          OutlinedButton(
            onPressed: () => setState(() {
              _showScores = true;
              _details = widget.loadDetails!();
            }),
            child: Text(l10n.sportsShowScores),
          ),
        if (_details case final data?) ...[
          const SizedBox(height: 18),
          SportsGameDetailPanel(details: data, game: widget.game),
        ],
        const SizedBox(height: 14),
        if (_standings case final data?)
          FutureBuilder(
            future: data,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Text(l10n.unableToConnectToServer);
              final rows = snapshot.data;
              if (rows == null) return const LinearProgressIndicator();
              final teams = {widget.game.away.name, widget.game.home.name};
              final groups = <String?, List<SportsStanding>>{};
              for (final row in rows) {
                groups.putIfAbsent(row.group, () => []).add(row);
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.sportsStandings,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (rows.isEmpty) Text(l10n.noItems),
                  for (final entry in groups.entries) ...[
                    if (entry.key case final group?)
                      Padding(
                        padding: const EdgeInsets.only(top: 12, bottom: 4),
                        child: Text(
                          group,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                    for (final row in entry.value)
                      ListTile(
                        selected: teams.contains(row.team),
                        title: Text(row.team),
                        trailing: Text(row.record),
                      ),
                  ],
                ],
              );
            },
          )
        else
          OutlinedButton(
            onPressed: () => setState(() {
              _standings = widget.loadStandings();
            }),
            child: Text(l10n.sportsStandings),
          ),
      ],
    );
  }
}

class _TeamScore extends StatelessWidget {
  const _TeamScore({required this.team, required this.accent, this.score});

  final SportsTeam team;
  final Color accent;
  final String? score;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        if (team.abbreviation.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: accent.withValues(alpha: 0.50)),
            ),
            child: Text(
              team.abbreviation,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          team.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (score != null)
          Text(
            score!,
            style: theme.textTheme.displayMedium?.copyWith(
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );
  }
}
