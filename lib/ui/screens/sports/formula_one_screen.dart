import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:server_core/server_core.dart';

import '../../../auth/repositories/session_repository.dart';
import '../../../data/sports/formula_one_channels.dart';
import '../../../data/sports/formula_one_schedule.dart';
import '../../../data/sports/sports_live_channels.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/user_preferences.dart';
import '../../navigation/destinations.dart';
import '../../widgets/focus/request_initial_focus.dart';
import '../../widgets/navigation_layout.dart';
import 'sports_content_padding.dart';

class FormulaOneScreen extends StatefulWidget {
  const FormulaOneScreen({super.key, required this.feed});
  final Uri feed;

  @override
  State<FormulaOneScreen> createState() => _FormulaOneScreenState();
}

class _FormulaOneScreenState extends State<FormulaOneScreen> {
  final _client = http.Client();
  late final _schedule = FormulaOneSchedule(_client, widget.feed);
  late final _currentYear = DateTime.now().year;
  late int _year = _currentYear;
  late Future<List<FormulaOneWeekend>> _calendar = _schedule.calendar(_year);
  bool _checkingGuide = false;

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  String _sessionLabel(AppLocalizations l10n, FormulaOneSessionType type) =>
      switch (type) {
        FormulaOneSessionType.practiceOne => l10n.sportsPracticeOne,
        FormulaOneSessionType.practiceTwo => l10n.sportsPracticeTwo,
        FormulaOneSessionType.practiceThree => l10n.sportsPracticeThree,
        FormulaOneSessionType.sprintQualifying => l10n.sportsSprintQualifying,
        FormulaOneSessionType.sprint => l10n.sportsSprint,
        FormulaOneSessionType.qualifying => l10n.sportsQualifying,
        FormulaOneSessionType.race => l10n.sportsRace,
      };

  Future<void> _watch(
    FormulaOneWeekend weekend,
    FormulaOneSession session,
  ) async {
    if (_checkingGuide) return;
    setState(() => _checkingGuide = true);
    final l10n = AppLocalizations.of(context);
    final deps = GetIt.instance;
    final account = deps<SessionRepository>();
    final generation = account.accountSelectionGeneration;
    final now = DateTime.now();
    List<SportsChannel> matches;
    try {
      matches = await channelsWithMatchingProgram(
        deps<MediaServerClient>().liveTvApi,
        now,
        (program) => matchesFormulaOneBroadcast(weekend, session, program, now),
      ).timeout(const Duration(seconds: 15));
    } on Exception {
      matches = const [];
    } finally {
      if (mounted) setState(() => _checkingGuide = false);
    }
    if (!mounted ||
        generation == null ||
        account.accountSelectionGeneration != generation) {
      return;
    }
    if (matches.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.sportsNoVerifiedBroadcast),
          action: SnackBarAction(
            label: l10n.guide,
            onPressed: () =>
                context.push('${Destinations.liveTvGuide}?filter=sports'),
          ),
        ),
      );
      return;
    }
    final selected = matches.length == 1
        ? matches.single
        : await showDialog<SportsChannel>(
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
    if (mounted &&
        selected != null &&
        account.accountSelectionGeneration == generation) {
      await context.push(Destinations.liveTvChannel(selected.id));
    }
  }

  void _openWeekend(FormulaOneWeekend weekend) {
    final l10n = AppLocalizations.of(context);
    final now = DateTime.now();
    showDialog<void>(
      context: context,
      builder: (context) {
        final material = MaterialLocalizations.of(context);
        return AlertDialog(
          title: Text(weekend.name),
          content: SizedBox(
            width: 520,
            child: ListView(
              shrinkWrap: true,
              children: [
                if (weekend.circuit.isNotEmpty) Text(weekend.circuit),
                for (final session in weekend.sessions)
                  ListTile(
                    title: Text(_sessionLabel(l10n, session.type)),
                    subtitle: Text(switch (session.start?.toLocal()) {
                      final DateTime start =>
                        '${material.formatShortDate(start)} · '
                            '${material.formatTimeOfDay(TimeOfDay.fromDateTime(start))}',
                      null =>
                        '${material.formatShortDate(session.date)} · ${l10n.sportsTimeTbd}',
                    }),
                    trailing: switch (session.start) {
                      final DateTime start
                          when !start.isAfter(
                                now.add(const Duration(minutes: 45)),
                              ) &&
                              start.isAfter(
                                now.subtract(const Duration(hours: 5)),
                              ) =>
                        IconButton(
                          tooltip: l10n.sportsWatchLive,
                          icon: const Icon(Icons.play_circle),
                          onPressed: () {
                            Navigator.pop(context);
                            unawaited(_watch(weekend, session));
                          },
                        ),
                      _ => null,
                    },
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.done),
            ),
          ],
        );
      },
    );
  }

  void _showStandings(bool constructors) {
    final l10n = AppLocalizations.of(context);
    final result = _schedule.standings(_year, constructors: constructors);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          constructors ? l10n.sportsF1Constructors : l10n.sportsF1Drivers,
        ),
        content: SizedBox(
          width: 480,
          child: FutureBuilder(
            future: result,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Text(l10n.unableToConnectToServer);
              final rows = snapshot.data;
              if (rows == null) return const LinearProgressIndicator();
              if (rows.isEmpty) return Text(l10n.noItems);
              return ListView.builder(
                shrinkWrap: true,
                itemCount: rows.length,
                itemBuilder: (_, index) => ListTile(
                  leading: Text(rows[index].rank),
                  title: Text(rows[index].name),
                  trailing: Text(rows[index].points),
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final material = MaterialLocalizations.of(context);
    final prefs = GetIt.instance<UserPreferences>();
    return Scaffold(
      body: NavigationLayout(
        activeRoute: Destinations.formulaOne,
        pinTopToolbar: true,
        child: RequestInitialFocus(
          child: ListView(
            padding: sportsContentPadding(context, prefs),
            children: [
              Text(
                l10n.sportsFormulaOne,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DropdownButton<int>(
                    value: _year,
                    onChanged: (year) {
                      if (year == null || year == _year) return;
                      setState(() {
                        _year = year;
                        _calendar = _schedule.calendar(year);
                      });
                    },
                    items: [
                      for (final year in [
                        _currentYear - 1,
                        _currentYear,
                        _currentYear + 1,
                      ])
                        DropdownMenuItem(value: year, child: Text('$year')),
                    ],
                  ),
                  OutlinedButton(
                    onPressed: () => _showStandings(false),
                    child: Text(l10n.sportsF1Drivers),
                  ),
                  OutlinedButton(
                    onPressed: () => _showStandings(true),
                    child: Text(l10n.sportsF1Constructors),
                  ),
                ],
              ),
              if (_checkingGuide) const LinearProgressIndicator(),
              FutureBuilder(
                future: _calendar,
                key: ValueKey(_year),
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return ListTile(
                      title: Text(l10n.unableToConnectToServer),
                      trailing: TextButton(
                        child: Text(l10n.retry),
                        onPressed: () => setState(
                          () => _calendar = _schedule.calendar(_year),
                        ),
                      ),
                    );
                  }
                  final races = snapshot.data;
                  if (races == null) return const LinearProgressIndicator();
                  if (races.isEmpty) {
                    return ListTile(title: Text(l10n.noItems));
                  }
                  return Column(
                    children: [
                      for (final weekend in races)
                        ListTile(
                          leading: const Icon(Icons.sports_motorsports),
                          title: Text(weekend.name),
                          subtitle: Text(material.formatShortDate(weekend.day)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _openWeekend(weekend),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
