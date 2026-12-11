import 'package:flutter/material.dart';

import '../../../data/sports/sports_schedule.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/focus/dpad_list_tile.dart';
import 'sports_game_detail_panel.dart';

bool sportsUsesWideSchedule(double width) =>
    width >= (PlatformDetection.isTV ? 800 : 1050);

class SportsScheduleCards extends StatelessWidget {
  const SportsScheduleCards({
    super.key,
    required this.games,
    required this.description,
    required this.openGame,
    required this.showScores,
    this.onFocusGame,
  });

  final List<SportsGame> games;
  final String Function(SportsGame) description;
  final ValueChanged<SportsGame> openGame;
  final bool showScores;
  final ValueChanged<SportsGame>? onFocusGame;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final columns = width >= 1050
          ? 3
          : width >= 650
          ? 2
          : 1;
      const gap = 12.0;
      final cardWidth = (width - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final game in games)
            SizedBox(
              width: cardWidth,
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (focused) {
                  if (focused && sportsUsesWideSchedule(width)) {
                    onFocusGame?.call(game);
                  }
                },
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  margin: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  child: DpadListTile(
                    outerPadding: EdgeInsets.zero,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    title: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _TeamLine(
                          team: game.away,
                          color: game.awayColor,
                          score: showScores ? game.awayScore : null,
                        ),
                        const SizedBox(height: 4),
                        _TeamLine(
                          team: game.home,
                          color: game.homeColor,
                          score: showScores ? game.homeScore : null,
                        ),
                      ],
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(description(game)),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => openGame(game),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _TeamLine extends StatelessWidget {
  const _TeamLine({required this.team, this.color, this.score});

  final SportsTeam team;
  final int? color;
  final String? score;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = sportsTeamAccent(color, theme.colorScheme.primary);
    return Row(
      children: [
        if (team.abbreviation.isNotEmpty) ...[
          ExcludeSemantics(
            child: Container(
              constraints: const BoxConstraints(minWidth: 32),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
              alignment: AlignmentDirectional.center,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(team.abbreviation, style: theme.textTheme.labelSmall),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(child: Text(team.name, style: theme.textTheme.titleSmall)),
        if (score != null) ...[
          const SizedBox(width: 8),
          Text(score!, style: theme.textTheme.titleMedium),
        ],
      ],
    );
  }
}
