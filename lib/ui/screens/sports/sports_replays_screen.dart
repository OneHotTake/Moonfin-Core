import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../auth/repositories/session_repository.dart';
import '../../../data/models/aggregated_item.dart';
import '../../../data/repositories/multi_server_repository.dart';
import '../../../data/repositories/user_views_repository.dart';
import '../../../data/sports/sports_replay_library.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/focus/key_event_utils.dart';
import '../../../util/platform_detection.dart';
import '../../navigation/destinations.dart';
import '../../widgets/focus/request_initial_focus.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/offline_aware_image.dart';
import 'sports_content_padding.dart';

typedef _Source = ({String id, String name, ServerUserSession session});

typedef _ReplayRows = ({
  List<AggregatedItem> latest,
  List<AggregatedItem> series,
});

class SportsReplaysScreen extends StatefulWidget {
  const SportsReplaysScreen({super.key});

  @override
  State<SportsReplaysScreen> createState() => _SportsReplaysScreenState();
}

class _SportsReplaysScreenState extends State<SportsReplaysScreen> {
  final _prefs = GetIt.instance<UserPreferences>();
  late Future<List<_Source>> _sources;
  Future<_ReplayRows>? _replays;
  Future<List<AggregatedItem>>? _resume;
  _Source? _source;

  @override
  void initState() {
    super.initState();
    _sources = _loadSources();
  }

  String _selectionKey(_Source source) =>
      jsonEncode([source.session.server.id, source.session.userId, source.id]);

  Future<List<_Source>> _loadSources() async {
    final services = GetIt.instance;
    final activeId = services.isRegistered<SessionRepository>()
        ? services<SessionRepository>().activeServerId
        : null;
    final sessions = await services<MultiServerRepository>()
        .getLoggedInServers();
    final jellyfinSessions = sessions.where(
      (session) => session.client.serverType == ServerType.jellyfin,
    );
    final results = await Future.wait(
      jellyfinSessions.map((session) async {
        try {
          final views = await _visibleViews(session, activeId);
          return (session: session, views: views['Items'] as List?);
        } catch (_) {
          return (session: session, views: null);
        }
      }),
    );
    if (results.isNotEmpty && results.every((entry) => entry.views == null)) {
      throw StateError('Sports library discovery failed');
    }

    final sources = <_Source>[];
    for (final entry in results) {
      for (final view in entry.views?.whereType<Map>() ?? const <Map>[]) {
        final type = view['CollectionType']?.toString().toLowerCase();
        if (type != 'tvshows') continue;
        final id = view['Id']?.toString() ?? '';
        final name = view['Name']?.toString() ?? '';
        if (id.isEmpty || name.isEmpty) continue;
        sources.add((id: id, name: name, session: entry.session));
      }
    }

    if (mounted) {
      final selected = _prefs.get(UserPreferences.sportsReplayLibrary);
      for (final source in sources) {
        if (_selectionKey(source) == selected) {
          _loadReplays(source);
          break;
        }
      }
    }
    return sources;
  }

  Future<Map<String, dynamic>> _visibleViews(
    ServerUserSession session,
    String? activeId,
  ) async {
    final services = GetIt.instance;
    const timeout = Duration(seconds: 10);
    try {
      if (session.server.id == activeId &&
          services.isRegistered<UserViewsRepository>()) {
        return await services<UserViewsRepository>()
            .getVisibleViewsResponse()
            .timeout(timeout);
      }
      return await loadVisibleUserViews(session.client).timeout(timeout);
    } catch (_) {
      // The basic server views already respect the user's visibility when
      // reading the full view list and the user configuration is unavailable.
      return session.client.userViewsApi.getUserViews().timeout(timeout);
    }
  }

  SportsReplayLibrary _library(_Source source) => SportsReplayLibrary(
    id: source.id,
    serverId: source.session.server.id,
    items: source.session.client.itemsApi,
  );

  void _loadReplays(_Source source) {
    _source = source;
    _replays = _library(source).browse().timeout(const Duration(seconds: 15));
    _refreshResume(source);
  }

  void _refreshResume(_Source source) {
    _resume = _library(source)
        .resume(_replays!.then((rows) => rows.series))
        .timeout(const Duration(seconds: 15));
  }

  Future<void> _select(_Source source) async {
    setState(() => _loadReplays(source));
    await _prefs.set(
      UserPreferences.sportsReplayLibrary,
      _selectionKey(source),
    );
  }

  Future<void> _open(AggregatedItem item, _Source source) async {
    await context.push(
      Destinations.item(
        item.id,
        serverId: item.serverId,
        libraryId: source.id,
        full: true,
        rememberReplayEdition: item.type == 'Episode',
      ),
    );
    if (mounted && identical(_source, source)) {
      setState(() => _refreshResume(source));
    }
  }

  void _reloadLibraries() {
    setState(() {
      _source = null;
      _replays = null;
      _resume = null;
      _sources = _loadSources();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      body: NavigationLayout(
        activeRoute: Destinations.sportsReplays,
        pinTopToolbar: true,
        child: FutureBuilder(
          future: _sources,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l10n.failedToLoadLibraries),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _reloadLibraries,
                      child: Text(l10n.retry),
                    ),
                  ],
                ),
              );
            }
            final data = snapshot.data;
            if (data == null) {
              return const Center(child: CircularProgressIndicator());
            }
            return RequestInitialFocus(
              child: ListView(
                padding: sportsContentPadding(context, _prefs),
                children: [
                  Text(
                    l10n.sportsReplays,
                    style: Theme.of(context).textTheme.headlineMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 18),
                  if (_source case final source?)
                    _SportsActionTile(
                      leading: const Icon(Icons.video_library_outlined),
                      title: Text(source.name),
                      trailing: const Icon(Icons.swap_horiz),
                      onTap: () => setState(() {
                        _source = null;
                        _replays = null;
                        _resume = null;
                      }),
                    )
                  else ...[
                    _heading(context, l10n.library),
                    if (data.isEmpty)
                      _SportsActionTile(
                        title: Text(l10n.noLibrariesFound),
                        trailing: const Icon(Icons.refresh),
                        onTap: _reloadLibraries,
                      ),
                    for (final choice in data)
                      _SportsActionTile(
                        leading: const Icon(Icons.video_library_outlined),
                        title: Text(choice.name),
                        subtitle: Text(choice.session.server.name),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _select(choice),
                      ),
                  ],
                  if (_source case final source?) ...[
                    FutureBuilder(
                      key: ObjectKey(source),
                      future: _resume,
                      builder: (context, snapshot) {
                        final games = snapshot.data ?? const <AggregatedItem>[];
                        if (snapshot.hasError) {
                          return _SportsActionTile(
                            title: Text(l10n.continueWatching),
                            trailing: const Icon(Icons.refresh),
                            onTap: () => setState(() => _refreshResume(source)),
                          );
                        }
                        if (games.isEmpty) return const SizedBox.shrink();
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _heading(context, l10n.continueWatching),
                            for (final item in games) _itemTile(item, source),
                          ],
                        );
                      },
                    ),
                    FutureBuilder(
                      key: ObjectKey(source),
                      future: _replays,
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return _SportsActionTile(
                            title: Text(l10n.retry),
                            leading: const Icon(Icons.refresh),
                            onTap: () => setState(() => _loadReplays(source)),
                          );
                        }
                        final rows = snapshot.data;
                        if (rows == null) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (rows.series.isNotEmpty) ...[
                              _heading(context, l10n.browse),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: Wrap(
                                  spacing: 12,
                                  runSpacing: 8,
                                  children: [
                                    for (final item in rows.series)
                                      OutlinedButton(
                                        onPressed: () => _open(item, source),
                                        child: Text(item.name),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                            _heading(context, l10n.recentlyReleased),
                            if (rows.latest.isEmpty)
                              ListTile(title: Text(l10n.noItems)),
                            for (final item in rows.latest)
                              _itemTile(item, source),
                          ],
                        );
                      },
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _heading(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 20, 12, 8),
    child: Text(title, style: Theme.of(context).textTheme.titleLarge),
  );

  Widget _itemTile(AggregatedItem item, _Source source) {
    final imageTag = item.primaryImageTag;
    final imageUrl = imageTag == null
        ? null
        : source.session.client.imageApi.getPrimaryImageUrl(
            item.id,
            maxWidth: 256,
            tag: imageTag,
          );
    final width = PlatformDetection.isTV ? 112.0 : 80.0;
    final placeholder = ColoredBox(
      color: AppColorScheme.accent.withValues(alpha: 0.10),
      child: Center(child: Icon(Icons.sports, color: AppColorScheme.accent)),
    );
    return _SportsActionTile(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: width,
          height: width * 9 / 16,
          child: imageUrl == null
              ? placeholder
              : OfflineAwareImage(
                  imageUrl: imageUrl,
                  fit: BoxFit.cover,
                  placeholder: (_, _) => placeholder,
                  errorWidget: (_, _, _) => placeholder,
                ),
        ),
      ),
      title: Text(item.name),
      subtitle: item.seriesName == null ? null : Text(item.seriesName!),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _open(item, source),
    );
  }
}

class _SportsActionTile extends StatefulWidget {
  const _SportsActionTile({
    required this.title,
    required this.onTap,
    this.leading,
    this.subtitle,
    this.trailing,
  });

  final Widget title;
  final VoidCallback onTap;
  final Widget? leading;
  final Widget? subtitle;
  final Widget? trailing;

  @override
  State<_SportsActionTile> createState() => _SportsActionTileState();
}

class _SportsActionTileState extends State<_SportsActionTile> {
  late final _focus = FocusNode(
    debugLabel: 'sports-action',
    onKeyEvent: (_, event) => handleOneShotSelect(event, widget.onTap),
  );

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListTile(
    focusNode: _focus,
    focusColor: AppColorScheme.accent.withValues(alpha: 0.20),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    title: widget.title,
    subtitle: widget.subtitle,
    leading: widget.leading,
    trailing: widget.trailing,
    onTap: widget.onTap,
  );
}
