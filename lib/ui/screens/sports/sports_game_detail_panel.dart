import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../data/sports/sports_schedule.dart';
import '../../../l10n/app_localizations.dart';

class SportsGameDetailPanel extends StatefulWidget {
  const SportsGameDetailPanel({
    super.key,
    required this.details,
    required this.game,
  });

  final Future<SportsGameDetails> details;
  final SportsGame game;

  @override
  State<SportsGameDetailPanel> createState() => _SportsGameDetailPanelState();
}

class _SportsGameDetailPanelState extends State<SportsGameDetailPanel> {
  int _selected = 0;
  int _visiblePlays = 20;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return FutureBuilder(
      future: widget.details,
      builder: (context, snapshot) {
        if (snapshot.hasError) return Text(l10n.unableToConnectToServer);
        final details = snapshot.data;
        if (details == null) return const LinearProgressIndicator();
        final sections = [
          if (details.stats.isNotEmpty || details.leaders.isNotEmpty)
            (
              label: widget.game.state == SportsGameState.upcoming
                  ? l10n.sportsSeasonAverages
                  : l10n.sportsStats,
              children: () => [
                if (details.stats.isNotEmpty)
                  _TeamStats(game: widget.game, stats: details.stats),
                for (final leader in details.leaders)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(leader.name),
                    subtitle: Text(leader.value),
                  ),
              ],
            ),
          if (details.lineups.isNotEmpty)
            (
              label: l10n.sportsLineups,
              children: () => [
                for (final lineup in details.lineups)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(lineup.name),
                    subtitle: Text(lineup.value),
                  ),
              ],
            ),
          if (details.plays.isNotEmpty)
            (
              label: l10n.sportsTimeline,
              children: () => [
                for (final play in details.plays.take(_visiblePlays))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: play.name.isEmpty ? null : Text(play.name),
                    subtitle: Text(play.value),
                  ),
                if (details.plays.length > _visiblePlays)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: () => setState(() => _visiblePlays += 20),
                      child: Text(l10n.sportsMorePlays),
                    ),
                  ),
              ],
            ),
        ];
        if (sections.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (sections.length == 1)
              Text(
                sections.single.label,
                style: Theme.of(context).textTheme.titleLarge,
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (var index = 0; index < sections.length; index++)
                    ChoiceChip(
                      label: Text(sections[index].label),
                      selected: index == _selected,
                      onSelected: (_) => setState(() => _selected = index),
                    ),
                ],
              ),
            ...sections[_selected.clamp(0, sections.length - 1)].children(),
          ],
        );
      },
    );
  }
}

class _TeamStats extends StatelessWidget {
  const _TeamStats({required this.game, required this.stats});

  final SportsGame game;
  final List<SportsGameStat> stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final away = sportsTeamAccent(game.awayColor, scheme.primary);
    final home = sportsTeamAccent(game.homeColor, scheme.tertiary);
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: _TeamLabel(name: game.away.name, accent: away),
                ),
                const SizedBox(width: 22),
                Expanded(
                  child: _TeamLabel(name: game.home.name, accent: home),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (final stat in stats)
              _StatRow(stat: stat, awayColor: away, homeColor: home),
          ],
        ),
      ),
    );
  }
}

class _TeamLabel extends StatelessWidget {
  const _TeamLabel({required this.name, required this.accent});

  final String name;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.17),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        name,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.labelLarge
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({
    required this.stat,
    required this.awayColor,
    required this.homeColor,
  });

  final SportsGameStat stat;
  final Color awayColor;
  final Color homeColor;

  static double? _parse(String? value) {
    if (value == null) return null;
    final amount = double.tryParse(
      value.trim().replaceFirst(RegExp(r'%$'), ''),
    );
    return amount != null && amount.isFinite && amount >= 0 ? amount : null;
  }

  @override
  Widget build(BuildContext context) {
    final away = _parse(stat.away);
    final home = _parse(stat.home);
    final awayPercentage = stat.away?.trim().endsWith('%') ?? false;
    final homePercentage = stat.home?.trim().endsWith('%') ?? false;
    final scale =
        away == null || home == null || awayPercentage != homePercentage
        ? 0.0
        : awayPercentage
        ? 100.0
        : math.max(away, home);
    final theme = Theme.of(context);
    final digits = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w800,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: Text(stat.away ?? '—', style: digits)),
              Expanded(
                flex: 2,
                child: Text(
                  stat.label,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              Expanded(
                child: Text(
                  stat.home ?? '—',
                  style: digits,
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
          if (scale > 0) ...[
            const SizedBox(height: 6),
            ExcludeSemantics(
              child: Row(
                children: [
                  Expanded(
                    child: _StatBar(color: awayColor, fraction: away! / scale),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _StatBar(
                      color: homeColor,
                      fraction: home! / scale,
                      fromEnd: true,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatBar extends StatelessWidget {
  const _StatBar({
    required this.color,
    required this.fraction,
    this.fromEnd = false,
  });

  final Color color;
  final double fraction;
  final bool fromEnd;

  @override
  Widget build(BuildContext context) => Container(
    height: 7,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(8),
    ),
    alignment: fromEnd
        ? AlignmentDirectional.centerEnd
        : AlignmentDirectional.centerStart,
    child: FractionallySizedBox(
      widthFactor: fraction.clamp(0.0, 1.0),
      heightFactor: 1,
      child: ColoredBox(color: color),
    ),
  );
}

Color sportsTeamAccent(int? value, Color fallback) =>
    value == null ? fallback : Color.lerp(Color(value), fallback, 0.35)!;
