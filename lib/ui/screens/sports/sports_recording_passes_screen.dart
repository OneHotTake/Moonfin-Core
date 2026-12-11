import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../../data/sports/sports_pass_api.dart';
import '../../../data/sports/sports_schedule.dart';
import '../../../l10n/app_localizations.dart';
import '../../widgets/focus/request_initial_focus.dart';

class SportsRecordingPassesScreen extends StatefulWidget {
  const SportsRecordingPassesScreen({super.key, required this.api, this.draft});

  final SportsPassApi api;
  final SportsPassDraft? draft;

  @override
  State<SportsRecordingPassesScreen> createState() =>
      _SportsRecordingPassesScreenState();
}

class _SportsRecordingPassesScreenState
    extends State<SportsRecordingPassesScreen> {
  final _season = TextEditingController();
  final _previewFocus = FocusNode(debugLabel: "Preview games");
  bool _includePreseason = false;
  bool _busy = false;
  String? _error;
  SportsPassPreview? _preview;
  bool _created = false;
  List<SportsPass> _passes = [];

  @override
  void initState() {
    super.initState();
    if (widget.draft == null) {
      _load();
    } else {
      _loadPreview();
    }
  }

  @override
  void dispose() {
    _season.dispose();
    _previewFocus.dispose();
    super.dispose();
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      final data = error is DioException ? error.response?.data : null;
      final message = data is Map ? data['error'] ?? data['Error'] : null;
      setState(
        () => _error = message is String
            ? message
            : AppLocalizations.of(context).unableToConnectToServer,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() => _perform(() async {
    final passes = await widget.api.list();
    if (mounted) setState(() => _passes = passes);
  });

  Future<void> _loadPreview() => _perform(() async {
    final text = _season.text.trim();
    final explicitYear = int.tryParse(text);
    if (text.isNotEmpty && explicitYear == null) {
      setState(
        () => _error = AppLocalizations.of(context).sportsPassSeasonYear,
      );
      return;
    }
    final result = await widget.api.preview(
      widget.draft!,
      season: explicitYear,
      includePreseason: _includePreseason,
    );
    if (!mounted) return;
    setState(() {
      _preview = result;
      _season.text = result.scope.season.toString();
    });
  });

  Future<void> _create() => _perform(() async {
    final created = await widget.api.create(
      widget.draft!,
      season: _preview!.scope.season,
      includePreseason: _includePreseason,
    );
    if (mounted) {
      setState(() {
        _created = true;
        _passes = [created];
      });
    }
  });

  Future<void> _change(
    SportsPass pass, {
    bool? paused,
    SportsPassGame? game,
    bool? skip,
  }) => _perform(() async {
    final updated = await widget.api.change(
      pass,
      paused: paused,
      game: game,
      skip: skip,
    );
    if (mounted) {
      setState(
        () => _passes = [
          for (final item in _passes) item.id == updated.id ? updated : item,
        ],
      );
    }
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final draft = _created ? null : widget.draft;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          draft == null
              ? l10n.sportsRecordingPasses
              : draft.team == null
              ? l10n.sportsRecordSeason
              : l10n.sportsRecordTeam,
        ),
        actions: [
          if (draft == null)
            IconButton(
              onPressed: _busy ? null : _load,
              tooltip: l10n.sportsPassRefresh,
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: SafeArea(
        child: RequestInitialFocus(
          targetNode: draft == null ? null : _previewFocus,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (_error case final error?) ...[
                    Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (draft != null)
                    ..._draftWidgets(context, draft)
                  else if (_passes.isEmpty && !_busy && _error == null)
                    Text(l10n.noItems)
                  else ...[
                    if (_created)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(l10n.sportsPassSaving),
                      ),
                    for (final pass in _passes) _passCard(context, pass),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _draftWidgets(BuildContext context, SportsPassDraft draft) {
    final l10n = AppLocalizations.of(context);
    final preview = _preview;
    return [
      Text(
        draft.team?.name ?? draft.league.label,
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 10),
      Text(l10n.sportsPassWhileClosed),
      const SizedBox(height: 14),
      TextField(
        controller: _season,
        enabled: !_busy,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: l10n.sportsPassSeasonYear),
        onChanged: (_) => setState(() => _preview = null),
        onSubmitted: (_) => _loadPreview(),
      ),
      if (const {
        SportsLeague.nfl,
        SportsLeague.collegeFootball,
        SportsLeague.nba,
        SportsLeague.nhl,
        SportsLeague.mlb,
        SportsLeague.wnba,
      }.contains(draft.league))
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.sportsPassIncludePreseason),
          value: _includePreseason,
          onChanged: _busy
              ? null
              : (value) => setState(() {
                  _includePreseason = value ?? false;
                  _preview = null;
                }),
        ),
      Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          OutlinedButton(
            focusNode: _previewFocus,
            onPressed: _busy ? null : _loadPreview,
            child: Text(l10n.sportsPassPreview),
          ),
          if (preview != null)
            FilledButton(
              onPressed: _busy ? null : _create,
              child: Text(l10n.sportsCreatePass),
            ),
        ],
      ),
      if (preview != null) ...[
        const SizedBox(height: 20),
        Text(
          l10n.sportsPassUpcomingWindow,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (preview.games.isEmpty) Text(l10n.sportsPassNoGames),
        for (final game in preview.games) _gameTile(context, game),
      ],
    ];
  }

  Widget _passCard(BuildContext context, SportsPass pass) {
    final l10n = AppLocalizations.of(context);
    final scope = pass.scope;
    return Card(
      child: ExpansionTile(
        title: Text(scope.teamName ?? scope.label),
        initiallyExpanded: _created,
        subtitle: Text(
          [
            scope.teamName == null
                ? l10n.sportsSeasonPass
                : l10n.sportsTeamPass,
            '${scope.season}',
            if (pass.paused) l10n.sportsPassPaused,
          ].join(' · '),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        children: [
          if (pass.error case final error?) Text(error),
          if (pass.lastChecked case final checked?)
            Text(
              MaterialLocalizations.of(context)
                  .formatShortDate(checked.toLocal()),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _change(pass, paused: !pass.paused),
              child: Text(pass.paused ? l10n.resume : l10n.pause),
            ),
          ),
          Text(l10n.sportsPassExistingReservations),
          for (final game in pass.games) _gameTile(context, game, pass: pass),
        ],
      ),
    );
  }

  Widget _gameTile(
    BuildContext context,
    SportsPassGame game, {
    SportsPass? pass,
  }) {
    final l10n = AppLocalizations.of(context);
    final material = MaterialLocalizations.of(context);
    final date = (game.airTime ?? game.starts).toLocal();
    final status = switch (game.state) {
      'ready' => l10n.sportsPassReady,
      'waitingForGuide' => l10n.sportsPassWaitingGuide,
      'reviewNeeded' => l10n.sportsPassReview,
      'pending' => l10n.sportsPassPending,
      'scheduled' => l10n.sportsPassScheduled,
      'recording' => l10n.sportsPassRecording,
      'completed' => l10n.sportsPassCompleted,
      'skipped' => l10n.sportsPassSkipped,
      _ => game.state,
    };
    return ListTile(
      title: Text(game.title),
      subtitle: Text(
        [
          status,
          '${material.formatShortDate(date)} ${material.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
          if (game.channel != null) game.channel!,
          if (game.detail != null) game.detail!,
        ].join(' · '),
      ),
      trailing:
          pass == null ||
              _busy ||
              !game.starts.isAfter(DateTime.now()) ||
              !{
                'ready',
                'waitingForGuide',
                'reviewNeeded',
                'skipped',
              }.contains(game.state)
          ? null
          : IconButton(
              tooltip: game.state == 'skipped'
                  ? l10n.sportsPassUndoSkip
                  : l10n.sportsPassSkip,
              onPressed: () =>
                  _change(pass, game: game, skip: game.state != 'skipped'),
              icon: Icon(
                game.state == 'skipped' ? Icons.undo : Icons.skip_next,
              ),
            ),
    );
  }
}
