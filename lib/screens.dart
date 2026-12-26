import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'catalog.dart';
import 'episode_index.dart';
import 'episode_links.dart';
import 'platform_actions.dart';
import 'personal_radio.dart';
import 'subscriptions.dart';
import 'custom_albums.dart';
import 'covers.dart';
import 'format.dart';
import 'player.dart';
import 'library.dart';
import 'listening_report.dart';
import 'store.dart';
import 'launch_splash.dart';
import 'theme.dart';
import 'widgets.dart';

enum AppScreen { home, albums, search, album, favorites }

class RadioApp extends StatefulWidget {
  const RadioApp({super.key, required this.api, required this.player});

  final NioApi api;
  final RadioPlayer player;

  @override
  State<RadioApp> createState() => _RadioAppState();
}

class _RadioAppState extends State<RadioApp> with TickerProviderStateMixin {
  /// Page stack: the top is the current screen. List screens keep their state
  /// (scroll offset, category expansion, search query) while covered.
  final List<AppScreen> _stack = [AppScreen.home];
  AppScreen get _screen => _stack.last;
  Album? _album;
  EpisodeLink? _pendingLink;
  EpisodeLink? _activeLink;
  String _searchQuery = '';
  Catalog? _catalog;
  HomeSelection? _home;
  List<Episode> _daytime = const [];
  List<Episode> _liveEpisodes = const [];
  List<Episode> _upcoming = const [];
  Object? _error;
  var _loading = true;
  var _refreshing = false;
  var _stale = false;
  var _daytimeRefreshing = false;
  var _loadSeq = 0;
  Timer? _daytimeTimer;
  final _favoriteIds = <int>[];
  final _later = <Episode>[];
  final _cities = <int>{};
  var _radio = const RadioPreferences();
  (double, int)? _radioState;
  final _readTimes = <int,int>{};
  EpisodeIndex? _index;
  EpisodeIndex get _episodeIndex {
    if (_index?.catalog != _catalog) _index = EpisodeIndex(widget.api, _catalog!);
    return _index!;
  }
  SharedPreferences? _prefs;
  int? _savedEpisodeId;
  var _savedQueueLength = -1;
  List<Episode>? _savedHistory;
  bool _wasPlaying = false;
  var _savedPositionBucket = -1;
  String _queueTab = 'queue';
  Timer? _sleep;
  String? _sleepLabel;
  AppLifecycleListener? _lifecycle;
  late final AnimationController _pageSlide;
  late final Animation<Offset> _pageOffset;
  late final AnimationController _coverSlide;
  late final Animation<Offset> _coverOffset;
  final _navTick = ValueNotifier(0);
  final _coverTick = ValueNotifier(0);
  double _miniPlayerHeight = 0;
  static const double _miniHideDistance = 48;
  var _miniHidden = false;
  var _miniHideTravel = 0.0;
  var _miniFocusWithin = false;
  int? _miniEpisodeId;

  @override
  void initState() {
    super.initState();
    _pageSlide = _newSlide();
    _pageOffset = _slideOffset(_pageSlide);
    _coverSlide = _newSlide();
    _coverOffset = _slideOffset(_coverSlide);
    _pageSlide.addStatusListener((status) {
      if (status == AnimationStatus.completed || status == AnimationStatus.dismissed) {
        _navTick.value++;
      }
    });
    _lifecycle = AppLifecycleListener(onPause: () {
      widget.player.library.flush();
      _persistPlayback(force: true);
    }, onResume: _handleResume);
    _miniEpisodeId = widget.player.current?.id;
    widget.player.addListener(_persistPlayback);
    widget.player.library.addListener(_refreshRadio);
    widget.player.addListener(_syncMiniHide);
    actions.setMethodCallHandler((call) async {
      if (call.method == 'link') _receiveLink(call.arguments as String?);
    });
    unawaited(_initialLink());
    unawaited(_start());
    _daytimeTimer = Timer.periodic(daytimeRefreshInterval, (_) => unawaited(_refreshDaytime()));
  }

  Future<void> _initialLink() async {
    try {
      final raw = await actions.invokeMethod<String>('initialLink');
      if (mounted && _pendingLink == null && _activeLink == null) _receiveLink(raw);
    } on Exception {
      // The platform channel is available on Android.
    }
  }

  void _receiveLink(String? raw) {
    final link = parseLink(raw);
    if (link == null || !mounted) return;
    _pendingLink = link;
    _openPendingLink();
  }

  void _openPendingLink({bool refreshed = false}) {
    final link = _pendingLink;
    final catalog = _catalog;
    if (link == null || catalog == null) return;
    final album = catalog.albums.where((a) => a.id == link.album).firstOrNull;
    if (album == null && _stale && !refreshed) return;
    _pendingLink = null;
    if (album == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('找不到分享的专辑')));
      return;
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (_screen == AppScreen.home || _pageSlide.status == AnimationStatus.reverse) {
      _pageSlide.forward();
      _stack..clear()..addAll([AppScreen.home, AppScreen.albums]);
      _navTick.value++;
    }
    _go(AppScreen.album, album: album, link: link);
  }

  /// Restores local data and hydrates the cached catalog before touching the
  /// network, so a cold start with a cache paints the home screen immediately.
  Future<void> _start() async {
    try {
      await _restore();
    } catch (_) {
      // Storage unavailable: still try the network so the user is not stuck on the splash.
    }
    if (!mounted) return;
    _hydrateCache();
    _openPendingLink();
    await _load();
  }

  @override
  void dispose() {
    actions.setMethodCallHandler(null);
    _pageSlide.dispose();
    _coverSlide.dispose();
    _navTick.dispose();
    _coverTick.dispose();
    _sleep?.cancel();
    _daytimeTimer?.cancel();
    widget.player.removeListener(_persistPlayback);
    widget.player.library.removeListener(_refreshRadio);
    widget.player.removeListener(_syncMiniHide);
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotionDurations();
  }

  void _syncMotionDurations() {
    final forward = nioMotion(context, const Duration(milliseconds: 300));
    final reverse = nioMotion(context, const Duration(milliseconds: 260));
    _pageSlide.duration = forward;
    _pageSlide.reverseDuration = reverse;
    _coverSlide.duration = forward;
    _coverSlide.reverseDuration = reverse;
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    _prefs = prefs;
    widget.player.library.restore(prefs);
    _radio = RadioPreferences.load(prefs);
    final playback = loadPlayback(prefs);
    final storedSeenAt = loadAlbumsSeenAt(prefs);
    setState(() {
      _favoriteIds.addAll(loadFavorites(prefs));
      _later.addAll(loadLater(prefs));
      _cities.addAll((prefs.getStringList('cities') ?? []).map(int.tryParse).whereType<int>());
      for (final id in _favoriteIds) {
        _readTimes[id] = prefs.getInt('read.$id') ?? (storedSeenAt > 0 ? storedSeenAt : DateTime.now().millisecondsSinceEpoch);
        if (!prefs.containsKey('read.$id')) unawaited(prefs.setInt('read.$id', _readTimes[id]!));
      }
    });
    widget.player.restore(
      queue: playback?.queue ?? const [],
      index: playback?.index ?? -1,
      history: loadHistory(prefs),
      position: playback?.position ?? Duration.zero,
      duration: playback?.duration ?? Duration.zero,
    );
  }

  /// Paints the last successful catalog and daytime list from disk while the
  /// network refresh runs in the background.
  void _hydrateCache() {
    final prefs = _prefs;
    if (prefs == null) return;
    final cached = loadCachedCatalog(prefs);
    if (cached == null) return;
    final catalog = widget.api.augmentCatalog(cached);
    final daytime = loadCachedDaytime(prefs);
    if (daytime != null) {
      if (daytime.episodes.isNotEmpty) _daytime = daytime.episodes;
      _liveEpisodes = daytime.liveEpisodes;
      _upcoming = daytime.upcoming;
    }
    setState(() {
      _catalog = catalog;
      _home = _selectHome(catalog);
      _loading = false;
      _stale = true;
    });
  }

  void _persistCatalog(Catalog catalog) {
    final prefs = _prefs;
    if (prefs == null) return;
    unawaited(saveCachedCatalog(prefs, catalog));
  }

  void _applyDaytime(DaytimeEpisodes daytime) {
    // A live-only response still carries fresh live status; keep the previous recordings.
    if (daytime.episodes.isNotEmpty) {
      final fresh = {for (final e in daytime.episodes) e.id: e};
      _daytime = [
        ...fresh.values,
        if (fresh.values.every((e) => e.isReplay))
          ..._daytime.where((e) => !e.isReplay && !fresh.containsKey(e.id)),
      ];
    }
    _liveEpisodes = daytime.liveEpisodes;
    _upcoming = daytime.upcoming;
    _syncLivePlayback();
    final prefs = _prefs;
    if (prefs != null) {
      unawaited(saveCachedDaytime(prefs, episodes: _daytime, liveEpisodes: _liveEpisodes, upcoming: _upcoming));
    }
  }

  /// The initial daytime request is capped so a slow daytime service cannot
  /// hold the catalog-driven home screen hostage.
  Future<DaytimeEpisodes?> _fetchDaytime() async {
    try {
      return await widget.api.fetchDaytimeEpisodes().timeout(daytimeLoadTimeout);
    } catch (_) {
      return null;
    }
  }

  void _persistPlayback({bool force = false}) {
    final prefs = _prefs;
    if (prefs == null) return;
    final player = widget.player;
    final episodeId = player.current?.id;
    final queueLength = player.queue.length;
    final positionBucket = player.position.inSeconds ~/ 5;
    if (player.history != _savedHistory) {
      _savedHistory = player.history;
      unawaited(saveHistory(prefs, player.history));
    }
    final paused = _wasPlaying && !player.playing;
    _wasPlaying = player.playing;
    if (!force && !paused && episodeId == _savedEpisodeId && queueLength == _savedQueueLength && positionBucket == _savedPositionBucket) {
      return;
    }
    if (!player.isLive && (player.playing || paused || force || player.library.progress(episodeId ?? 0) == null)) {
      player.saveProgress();
    }
    _savedEpisodeId = episodeId;
    _savedQueueLength = queueLength;
    _savedPositionBucket = positionBucket;
    unawaited(savePlayback(
      prefs,
      queue: player.queue,
      index: player.index,
      positionMs: player.position.inMilliseconds,
      durationMs: player.duration.inMilliseconds,
    ));
  }

  void _handleResume() {
    unawaited(_refreshDaytime());
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    setState(() {
      if (_catalog == null) {
        _loading = true;
      } else {
        _refreshing = true;
      }
      _error = null;
    });
    // Daytime runs in parallel with the catalog: whichever finishes first
    // updates its part of the home screen (P1-17).
    unawaited(_fetchDaytime().then((daytime) {
      if (daytime == null || !mounted || seq != _loadSeq) return;
      _applyDaytime(daytime);
      final catalog = _catalog;
      if (catalog == null) return;
      setState(() {
        _home = _selectHome(catalog);
      });
    }));
    try {
      final catalog = await widget.api.fetchCatalog();
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _catalog = catalog;
        _home = _selectHome(catalog);
        _loading = false;
        _refreshing = false;
        _stale = false;
      });
      _persistCatalog(catalog);
      _openPendingLink(refreshed: true);
      final sections = groupAlbumsByCategory(catalog.albums, _favoriteIds);
      unawaited(CoverStore.prefetch([
        for (final group in sections.groups) ...group.albums,
        ...sections.rest,
      ]));
    } catch (error) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = error;
        _loading = false;
        _refreshing = false;
        _stale = _catalog != null;
      });
    }
  }

  Future<void> _refreshDaytime() async {
    final catalog = _catalog;
    if (catalog == null || _daytimeRefreshing) return;
    _daytimeRefreshing = true;
    try {
      final daytime = await widget.api.fetchDaytimeEpisodes();
      if (!mounted) return;
      _applyDaytime(daytime);
      setState(() {
        _home = _selectHome(catalog);
      });
    } catch (_) {
      // Recalculate the time slot even while offline.
      if (mounted && _radio.enabled) setState(() => _home = _selectHome(catalog));
    } finally {
      _daytimeRefreshing = false;
    }
  }

  void _syncLivePlayback() {
    final currentLive = widget.player.liveEpisode;
    if (currentLive == null) return;
    Episode? updated;
    for (final episode in _liveEpisodes) {
      if (episode.id == currentLive.id && episode.audioUrl.isNotEmpty) {
        updated = episode;
        break;
      }
    }
    if (updated == null) {
      unawaited(widget.player.stopLive());
    } else {
      widget.player.updateLiveEpisode(updated);
    }
  }

  AnimationController _newSlide() => AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 300),
        reverseDuration: const Duration(milliseconds: 260),
      );

  Animation<Offset> _slideOffset(AnimationController controller) =>
      Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero).animate(
        CurvedAnimation(parent: controller, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic),
      );

  void _go(AppScreen screen, {Album? album, String? query, EpisodeLink? link}) {
    // Ignore taps while the list overlay is sliding back to home.
    if (_pageSlide.status == AnimationStatus.reverse) return;
    final previous = _screen;
    if (screen == AppScreen.album) {
      // Dismiss the search keyboard before the album page covers the list.
      FocusManager.instance.primaryFocus?.unfocus();
      if (previous != AppScreen.album) _stack.add(AppScreen.album);
      if (album != null) {
        _activeLink = link;
        _album = album;
        if (_updates.contains(album)) _markRead([album]);
      }
      _coverTick.value++;
      if (_pageSlide.isDismissed) _pageSlide.forward();
      _coverSlide.forward();
      setState(_resetMiniHide);
      return;
    }
    if (previous == screen) return;
    final fromHome = previous == AppScreen.home || _pageSlide.isDismissed;
    _stack.add(screen);
    if (query != null) _searchQuery = query;
    _navTick.value++;
    if (fromHome) _pageSlide.forward();
    setState(_resetMiniHide);
  }

  void _back() {
    if (_screen == AppScreen.album) {
      if (_coverSlide.status == AnimationStatus.reverse) return;
      _coverSlide.reverse().whenComplete(() {
        if (!mounted || _coverSlide.isAnimating) return;
        if (_stack.length < 2 || _stack.last != AppScreen.album) return;
        _stack.removeLast();
        _album = null;
        _coverTick.value++;
        setState(_resetMiniHide);
      });
      return;
    }
    if (_screen == AppScreen.home) return;
    final previous = _screen;
    final target = _stack.length >= 2 ? _stack[_stack.length - 2] : AppScreen.home;
    if (target == AppScreen.home) {
      if (_pageSlide.status == AnimationStatus.reverse) return;
      _pageSlide.reverse().whenComplete(() {
        if (!mounted || _pageSlide.isAnimating) return;
        if (_stack.length < 2 || _stack.last != previous) return;
        _stack.removeLast();
        _navTick.value++;
        setState(_resetMiniHide);
      });
      return;
    }
    // Pop to the previous list screen: it stayed mounted underneath, so its
    // scroll offset, expanded categories and search text survive.
    _stack.removeLast();
    _navTick.value++;
    setState(_resetMiniHide);
  }

  List<Album> get _updates => selectUpdatedAlbums(_catalog!.albums, _favoriteIds, 0, _readTimes);

  void _markRead(List<Album> albums) {
    setState(() {
      for (final album in albums) {
        final time = math.max(_readTimes[album.id] ?? 0, album.latestEpisode?.onlineTime ?? DateTime.now().millisecondsSinceEpoch);
        _readTimes[album.id] = time;
        unawaited(_prefs?.setInt('read.${album.id}', time));
      }
    });
  }

  void _changeRadio(RadioPreferences value) {
    setState(() {
      _radio = value;
      _home = _selectHome(_catalog!);
    });
    if (_prefs != null) unawaited(value.save(_prefs!));
  }

  void _refreshRadio() {
    if (!_radio.enabled || _catalog == null) return;
    final library = widget.player.library;
    if (_radioState != (library.speed, library.completionRevision)) {
      setState(() => _home = _selectHome(_catalog!));
    }
  }

  HomeSelection _selectHome(Catalog catalog) {
    if (_radio.enabled) {
      final library = widget.player.library;
      _radioState = (library.speed, library.completionRevision);
      return personalRadio(
        albums: catalog.albums, preferences: _radio, library: library,
        now: DateTime.now().millisecondsSinceEpoch, daytime: _daytime,
        live: _liveEpisodes, upcoming: _upcoming, cities: _cities, favorites: _favoriteIds,
      );
    }
    final regular = mergeDaytime(selectHomeEpisodes(catalog.albums), _daytime);
    final ordered = prioritizeCities(regular.recordings, catalog.albums, _cities, DateTime.now().millisecondsSinceEpoch);
    return mergeDaytime(HomeSelection(heading: regular.heading, episodes: ordered), const [],
      liveEpisodes: _liveEpisodes, upcoming: _upcoming);
  }

  void _toggleCity(int id) {
    setState(() {
      if (!_cities.remove(id)) _cities.add(id);
      _home = _selectHome(_catalog!);
    });
    unawaited(_prefs?.setStringList('cities', [for (final value in _cities) '$value']));
  }

  String _backTooltipFor(AppScreen screen) {
    final index = _stack.lastIndexOf(screen);
    final below = index > 0 ? _stack[index - 1] : AppScreen.home;
    return switch (screen) {
      AppScreen.album => switch (below) {
          AppScreen.search => '返回搜索',
          AppScreen.favorites => '返回专辑收藏',
          _ => '返回全部专辑',
        },
      AppScreen.albums => below == AppScreen.favorites ? '返回专辑收藏' : '返回主页',
      AppScreen.search => below == AppScreen.favorites ? '返回专辑收藏' : '返回全部专辑',
      AppScreen.favorites => '返回主页',
      AppScreen.home => '返回主页',
    };
  }

  int get _visibleUpdatesCount => _screen == AppScreen.favorites || _catalog == null ? 0 : _updates.length;

  Future<void> _play(Episode episode, [List<Episode>? queue]) {
    if (episode.isUpcoming) return Future.value();
    if (episode.isLive) return widget.player.playLive(episode);
    if (isLoopingEpisode(episode) && _sleepLabel == '本集结束') {
      _sleep?.cancel();
      setState(() => _sleepLabel = null);
    }
    return widget.player.playEpisode(episode, queue);
  }

  Future<void> _playHomeEpisode(Episode episode) {
    if (episode.isLive) return widget.player.playLive(episode);
    return _play(episode, _home!.recordings);
  }

  void _showReport() {
    final prefs = _prefs;
    if (prefs == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('本机收听记录不可用')));
      return;
    }
    showModalBottomSheet<void>(
      context: context, isScrollControlled: true, useSafeArea: true, showDragHandle: true,
      builder: (_) => ListeningReportSheet(prefs: prefs, library: widget.player.library),
    );
  }

  void _showOnThisDay() {
    final today = beijingTime(DateTime.now().millisecondsSinceEpoch);
    showModalBottomSheet<void>(
      context: context, isScrollControlled: true, useSafeArea: true, showDragHandle: true,
      builder: (sheet) => LibraryScope(
        notifier: widget.player.library,
        child: SafeArea(child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          child: EpisodeSearch(index: _episodeIndex, onThisDay: today, onPlay: (episode, queue) {
            Navigator.pop(sheet);
            _play(episode, queue);
          }),
        )),
      ),
    );
  }

  void _toggleFavorite(int albumId) {
    setState(() {
      if (_favoriteIds.contains(albumId)) {
        _favoriteIds.remove(albumId);
      } else {
        _favoriteIds.insert(0, albumId);
        final now = DateTime.now().millisecondsSinceEpoch;
        _readTimes[albumId] = now;
        unawaited(_prefs?.setInt('read.$albumId', now));
      }
      if (_radio.enabled) _home = _selectHome(_catalog!);
    });
    final prefs = _prefs;
    if (prefs != null) unawaited(saveFavorites(prefs, _favoriteIds));
  }

  LaterAddResult _addLater(Episode episode) {
    if (_later.any((item) => item.id == episode.id)) {
      return LaterAddResult(added: false, items: _later);
    }
    if (_later.length >= 50) {
      return LaterAddResult(added: false, reason: 'limit', items: _later);
    }
    setState(() => _later.add(episode));
    final prefs = _prefs;
    if (prefs != null) unawaited(saveLater(prefs, _later));
    return LaterAddResult(added: true, items: _later);
  }

  void _removeLater(int episodeId) {
    final before = _later.length;
    _later.removeWhere((item) => item.id == episodeId);
    if (_later.length == before) return;
    final prefs = _prefs;
    if (prefs != null) unawaited(saveLater(prefs, _later));
  }

  void _setSleep(int? minutes, {bool episodeEnd = false}) {
    _sleep?.cancel();
    // Web disables episode-end sleep for loop-one white-noise tracks and live streams.
    if (episodeEnd && (isLoopingEpisode(widget.player.current) || widget.player.liveEpisode != null)) {
      widget.player.stopAfterEpisode = false;
      setState(() => _sleepLabel = null);
      return;
    }
    widget.player.stopAfterEpisode = episodeEnd;
    if (episodeEnd) {
      setState(() => _sleepLabel = '本集结束');
      return;
    }
    if (minutes == null) {
      setState(() => _sleepLabel = null);
      return;
    }
    setState(() => _sleepLabel = '$minutes 分钟');
    _sleep = Timer(Duration(minutes: minutes), () {
      if (widget.player.liveEpisode != null) {
        unawaited(widget.player.stopLive());
      } else if (widget.player.playing) {
        widget.player.toggle();
      }
      if (mounted) setState(() => _sleepLabel = null);
    });
  }

  Future<void> _openQueue() async {
    final overlay = Overlay.of(context, rootOverlay: true);
    OverlayEntry? noticeEntry;
    void hideNotice() {
      if (noticeEntry?.mounted ?? false) noticeEntry!.remove();
      noticeEntry = null;
    }

    void showRemovalNotice(QueueRemoval removal) {
      hideNotice();
      // The queue sheet is a modal route above the root Scaffold, so the notice
      // lives in the root overlay. It covers only its own bar so rows above it
      // stay tappable, and it dismisses itself after 4s.
      late final OverlayEntry entry;
      entry = OverlayEntry(
        builder: (context) => Positioned(
          left: 16,
          right: 16,
          bottom: math.max(16.0, MediaQuery.paddingOf(context).bottom),
          child: _QueueRemovalNotice(
            removal: removal,
            onUndo: () {
              if (identical(noticeEntry, entry)) hideNotice();
              unawaited(widget.player.undoRemove(removal));
            },
            onTimeout: () {
              if (identical(noticeEntry, entry)) hideNotice();
            },
          ),
        ),
      );
      noticeEntry = entry;
      overlay.insert(entry);
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: NioColors.scrim,
      barrierLabel: '关闭播放列表',
      builder: (context) {
        return ListenableBuilder(
          listenable: widget.player,
          builder: (context, _) {
            return QueueSheet(
              player: widget.player,
              later: _later,
              tab: _queueTab,
              sleepLabel: _sleepLabel,
              onTab: (tab) => setState(() => _queueTab = tab),
              onPlay: (episode) => _play(episode, widget.player.queue),
              onPlayLater: (episode) => _play(episode, _later),
              onRemove: (id) async {
                final removal = await widget.player.removeFromQueue(id);
                if (removal != null && mounted) showRemovalNotice(removal);
              },
              onPlayNext: widget.player.playNext,
              onRemoveLater: _removeLater,
              onSleepMinutes: (minutes) => _setSleep(minutes),
              onSleepEpisodeEnd: () => _setSleep(null, episodeEnd: true),
              onClearSleep: () => _setSleep(null),
              onClose: () => Navigator.pop(context),
            );
          },
        );
      },
    );
    if (mounted) hideNotice();
  }

  void _onMiniPlayerSize(Size size) {
    if (!mounted) return;
    final height = size.height;
    if ((height - _miniPlayerHeight).abs() < 0.5) return;
    setState(() => _miniPlayerHeight = height);
  }

  void _resetMiniHide() {
    _miniHidden = false;
    _miniHideTravel = 0;
  }

  void _syncMiniHide() {
    final player = widget.player;
    final episodeId = player.current?.id;
    final blocked = player.error != null || player.liveFailed;
    final episodeChanged = episodeId != _miniEpisodeId;
    _miniEpisodeId = episodeId;
    if (!episodeChanged && !(blocked && _miniHidden)) return;
    if (!mounted) return;
    setState(_resetMiniHide);
  }

  void _onMiniPlayerFocusChange(bool hasFocus) {
    _miniFocusWithin = hasFocus;
    if (hasFocus && _miniHidden && mounted) setState(_resetMiniHide);
  }

  bool _onBodyScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) return false;
    if (notification is! ScrollUpdateNotification) return false;
    final delta = notification.scrollDelta;
    if (delta == null || delta == 0) return false;
    final player = widget.player;
    final blocked = player.error != null || player.liveFailed || _miniFocusWithin;
    final atTop = notification.metrics.pixels <= notification.metrics.minScrollExtent;
    if (delta < 0 || atTop || blocked) {
      _miniHideTravel = 0;
      if (_miniHidden) setState(() => _miniHidden = false);
      return false;
    }
    if (_miniHidden) return false;
    _miniHideTravel += delta;
    if (_miniHideTravel >= _miniHideDistance) setState(() => _miniHidden = true);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final hideMiniPlayer = _screen == AppScreen.search && keyboardOpen;
    final miniMotion = nioMotion(context, const Duration(milliseconds: 220));
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_screen == AppScreen.home) {
          SystemNavigator.pop();
          return;
        }
        _back();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: Theme.of(context).appBarTheme.systemOverlayStyle ?? SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: palette.surface,
        body: Stack(
          children: [
            Positioned.fill(
              child: NotificationListener<ScrollNotification>(
                onNotification: _onBodyScroll,
                child: LibraryScope(notifier: widget.player.library, child: _body()),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: miniPlayerBottomOffset(MediaQuery.paddingOf(context).bottom),
              child: Focus(
                canRequestFocus: false,
                onFocusChange: _onMiniPlayerFocusChange,
                child: ListenableBuilder(
                listenable: widget.player,
                builder: (context, _) {
                  final show = !_loading && (widget.player.current != null || widget.player.liveEpisode != null) && !hideMiniPlayer;
                  final hidden = _miniHidden && show;
                  return IgnorePointer(
                    ignoring: hidden,
                    child: AnimatedSlide(
                      offset: hidden ? const Offset(0, 1.4) : Offset.zero,
                      duration: miniMotion,
                      curve: Curves.easeOutCubic,
                      child: AnimatedOpacity(
                        opacity: hidden ? 0 : 1,
                        duration: miniMotion,
                        child: ExcludeSemantics(
                          excluding: hidden,
                          child: ExcludeFocus(
                            excluding: hidden,
                            child: AnimatedSwitcher(
                              duration: miniMotion,
                              switchInCurve: Curves.easeOutCubic,
                              switchOutCurve: Curves.easeInCubic,
                              transitionBuilder: (child, animation) {
                                return SlideTransition(
                                  position: Tween<Offset>(
                                    begin: reduceMotion ? Offset.zero : const Offset(0, 0.35),
                                    end: Offset.zero,
                                  ).animate(animation),
                                  child: FadeTransition(opacity: animation, child: child),
                                );
                              },
                              child: show
                                  ? _MeasureSize(
                                      key: const ValueKey('mini'),
                                      onChange: _onMiniPlayerSize,
                                      child: MiniPlayerBar(
                                        player: widget.player,
                                        onToggle: widget.player.toggle,
                                        onSeek: widget.player.seek,
                                        onOpenQueue: _openQueue,
                                        onStopLive: widget.player.stopLive,
                                        onRetryLive: widget.player.retryLive,
                                        onRetry: widget.player.retry,
                                      ),
                                    )
                                  : const SizedBox.shrink(key: ValueKey('mini-off')),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _splash(BuildContext context) {
    return const LaunchSplash();
  }

  Widget _body() {
    if (_loading) {
      return _splash(context);
    }
    if (_catalog == null) {
      return CatalogErrorView(
        error: _error,
        onRetry: _load,
        miniPlayerHeight: _miniPlayerHeight,
        miniPlayerVisible: widget.player.current != null || widget.player.liveEpisode != null,
      );
    }
    final catalog = _catalog!;
    final palette = NioPalette(Theme.of(context).brightness);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final pagePosition = reduceMotion ? const AlwaysStoppedAnimation<Offset>(Offset.zero) : _pageOffset;
    final coverPosition = reduceMotion ? const AlwaysStoppedAnimation<Offset>(Offset.zero) : _coverOffset;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: SizedBox.expand(
          child: HomeScreen(
            home: _home!,
            onThisDay: _showOnThisDay,
            onSwitchRadio: () => _changeRadio(_radio.copyWith(enabled: !_radio.enabled)),
            options: Column(children: [
              if (_radio.enabled) RadioOptions(preferences: _radio, seconds: _home!.estimatedSeconds!, onChange: _changeRadio),
              CityOptions(albums: catalog.albums, cities: _cities, toggle: _toggleCity),
            ]),
            player: widget.player,
            miniPlayerHeight: _miniPlayerHeight,
            stale: _stale,
            refreshing: _refreshing,
            error: _error,
            onRetry: _load,
            onPlay: _playHomeEpisode,
            onPlayAll: () {
              final recordings = _home!.recordings;
              if (recordings.isEmpty) return;
              final rec = recordings.first;
              if (widget.player.atStartOf(recordings)) {
                widget.player.toggle();
              } else {
                _play(rec, recordings);
              }
            },
            onResume: () {
              if (!widget.player.playing) widget.player.toggle();
            },
            updatesCount: _visibleUpdatesCount,
            onOpenFavorites: () => _go(AppScreen.favorites),
            onOpenAlbums: () => _go(AppScreen.albums),
          ),
          ),
        ),
        RepaintBoundary(
          child: ClipRect(
            child: SlideTransition(
              position: pagePosition,
              child: ValueListenableBuilder<int>(
                valueListenable: _navTick,
                builder: (context, _, _) {
                  return IgnorePointer(
                    ignoring: _screen == AppScreen.home,
                    child: ColoredBox(
                      color: palette.surface,
                      child: _screen == AppScreen.home
                          ? const SizedBox.expand()
                          : _listPages(catalog),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        RepaintBoundary(
          child: ClipRect(
            child: SlideTransition(
              position: coverPosition,
              child: ValueListenableBuilder<int>(
                valueListenable: _coverTick,
                builder: (context, _, _) {
                  return IgnorePointer(
                    ignoring: _album == null,
                    child: ColoredBox(
                      color: palette.surface,
                      child: _album == null ? const SizedBox.expand() : _albumPage(),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  AppScreen? get _listScreen {
    if (_screen == AppScreen.home) return null;
    if (_screen == AppScreen.album) return _stack.length >= 2 ? _stack[_stack.length - 2] : AppScreen.albums;
    return _screen;
  }

  /// Keeps every list screen on the stack mounted (hidden pages are [Offstage])
  /// so scroll offsets, category expansion and search text survive push/pop.
  Widget _listPages(Catalog catalog) {
    final pages = <AppScreen>[
      for (final screen in _stack)
        if (screen == AppScreen.albums || screen == AppScreen.search || screen == AppScreen.favorites) screen,
    ];
    if (pages.isEmpty) return const SizedBox.expand();
    final active = _listScreen;
    final showGrid = _pageSlide.status != AnimationStatus.forward;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final page in pages)
          Positioned.fill(
            child: Offstage(
              offstage: page != active,
              child: KeyedSubtree(
                key: ValueKey(page),
                child: _listPage(
                  catalog,
                  page,
                  showGrid: page == active ? showGrid : true,
                  keyboardOpen: keyboardOpen,
                  active: page == active,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _listPage(
    Catalog catalog,
    AppScreen screen, {
    required bool showGrid,
    required bool keyboardOpen,
    required bool active,
  }) {
    if (screen == AppScreen.search) {
      return SearchView(
        index: _episodeIndex,
        onPlay: _play,
        catalog: catalog,
        query: _searchQuery,
        favoriteIds: _favoriteIds,
        showGrid: showGrid,
        miniPlayerHeight: _miniPlayerHeight,
        miniPlayerVisible: !(active && keyboardOpen),
        backTooltip: _backTooltipFor(AppScreen.search),
        onBack: _back,
        onQuery: (value) => setState(() => _searchQuery = value),
        onOpenAlbum: (album) => _go(AppScreen.album, album: album),
        onToggleFavorite: _toggleFavorite,
      );
    }
    if (screen == AppScreen.favorites) {
      final updates = _updates;
      return FavoritesView(
        onReport: _showReport,
        onPlayEpisode: (episode) => _play(episode, widget.player.library.saved),
        catalog: catalog,
        favoriteIds: _favoriteIds,
        updatedAlbums: updates,
        updates: SubscriptionUpdates(
          key: ValueKey((catalog, updates.map((a) => a.id).join(','))),
          index: _episodeIndex, albums: updates, since: Map.of(_readTimes),
          onRead: _markRead, onPlay: _play,
        ),
        miniPlayerHeight: _miniPlayerHeight,
        onBack: _back,
        onBrowse: () => _go(AppScreen.albums),
        onOpenAlbum: (album) => _go(AppScreen.album, album: album),
        onToggleFavorite: _toggleFavorite,
      );
    }
    return AlbumsScreen(
      catalog: catalog,
      favoriteIds: _favoriteIds,
      showGrid: showGrid,
      miniPlayerHeight: _miniPlayerHeight,
      backTooltip: _backTooltipFor(AppScreen.albums),
      onBack: _back,
      onSearch: () => _go(AppScreen.search),
      onOpenAlbum: (album) => _go(AppScreen.album, album: album),
      onToggleFavorite: _toggleFavorite,
    );
  }

  Widget _albumPage() {
    final link = _activeLink;
    return AlbumView(
      key: ValueKey((_album!.id, link)),
      shared: link?.episode == null ? null : SharedEpisode(
        index: _episodeIndex, link: link!, album: _album!,
        onPlay: (episode, offset) => widget.player.playQueue([episode], 0, startAt: offset),
      ),      api: widget.api,
      album: _album!,
      favorited: _favoriteIds.contains(_album!.id),
      miniPlayerHeight: _miniPlayerHeight,
      backTooltip: _backTooltipFor(AppScreen.album),
      onBack: _back,
      onPlay: (episode, queue) => _play(episode, queue),
      onAddLater: _addLater,
      onToggleFavorite: () => _toggleFavorite(_album!.id),
    );
  }
}

/// Full-screen catalog failure state: scrollable, centered and readable,
/// replacing the raw exception text.
class CatalogErrorView extends StatelessWidget {
  const CatalogErrorView({
    super.key,
    required this.error,
    required this.onRetry,
    this.miniPlayerHeight = 0,
    this.miniPlayerVisible = false,
  });

  final Object? error;
  final Future<void> Function() onRetry;
  final double miniPlayerHeight;
  final bool miniPlayerVisible;

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    final media = MediaQuery.of(context);
    final top = media.padding.top + 24;
    final bottom = miniPlayerVisible
        ? listBottomPadding(media.padding.bottom, miniPlayerHeight: miniPlayerHeight)
        : media.padding.bottom + 24;
    final error = this.error;
    final detail = error is ApiException ? error.message : '请检查网络后重试';
    return LayoutBuilder(
      builder: (context, constraints) {
        final minHeight = math.max(0.0, constraints.maxHeight - top - bottom);
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(24, top, 24, bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.cloud_off_outlined, size: 40, color: palette.mutedStrong),
                  const SizedBox(height: 16),
                  Semantics(
                    header: true,
                    child: Text(
                      '目录暂时无法加载',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: palette.ink),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    detail,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, height: 1.5, color: palette.mutedStrong),
                  ),
                  const SizedBox(height: 24),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 240),
                    child: PrimaryPillButton(
                      label: '重新加载',
                      icon: Icons.refresh,
                      onPressed: () {
                        unawaited(onRetry());
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class LaterAddResult {
  LaterAddResult({required this.added, this.reason, required this.items});
  final bool added;
  final String? reason;
  final List<Episode> items;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.home,
    this.options,
    this.onSwitchRadio,
    this.onThisDay,
    required this.player,
    this.miniPlayerHeight = 0,
    required this.stale,
    required this.refreshing,
    required this.error,
    required this.onRetry,
    required this.onPlay,
    required this.onPlayAll,
    required this.onResume,
    required this.updatesCount,
    required this.onOpenFavorites,
    required this.onOpenAlbums,
  });

  final HomeSelection home;
  final Widget? options;
  final VoidCallback? onSwitchRadio;
  final VoidCallback? onThisDay;
  final RadioPlayer player;
  final double miniPlayerHeight;
  final bool stale;
  final bool refreshing;
  final Object? error;
  final Future<void> Function() onRetry;
  final ValueChanged<Episode> onPlay;
  final VoidCallback onPlayAll;
  final VoidCallback onResume;
  final int updatesCount;
  final VoidCallback onOpenFavorites;
  final VoidCallback onOpenAlbums;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _recKey = GlobalKey();
  var _scrolled = false;
  var _visible = 20;

  bool _onScroll(ScrollNotification notification) {
    final box = _recKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      final bottom = box.localToGlobal(Offset.zero).dy + box.size.height;
      final headerBottom = 56 + MediaQuery.paddingOf(context).top;
      final next = notification.metrics.pixels > 0 && bottom <= headerBottom;
      if (next != _scrolled) setState(() => _scrolled = next);
    }
    if (notification.metrics.extentAfter < 240 && _visible < widget.home.episodes.length) {
      setState(() => _visible = (_visible + 20).clamp(0, widget.home.episodes.length));
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.player,
      builder: (context, _) {
    final palette = NioPalette(Theme.of(context).brightness);
    final rec = widget.home.recordings.isEmpty ? null : widget.home.recordings.first;
    final liveActive = widget.player.liveEpisode != null;
    final playingRec = widget.player.atStartOf(widget.home.recordings);
    final personal = widget.home.estimatedSeconds != null;
    final episodes = widget.home.episodes.take(_visible).toList();
    final showContinue = MediaQuery.sizeOf(context).width >= 360;
    String playLabel = '全部播放';
    var playIcon = Icons.play_arrow;
    if (playingRec) {
      playLabel = widget.player.playing ? '暂停' : widget.player.ended ? '重播' : '继续播放';
      playIcon = widget.player.playing ? Icons.pause : widget.player.ended ? Icons.replay : Icons.play_arrow;
    }

    return RefreshIndicator(
      color: palette.tealDark,
      onRefresh: widget.onRetry,
      child: NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: TopBar(
              background: _scrolled ? palette.surface : palette.aqua,
              scrolled: _scrolled,
              leading: IconCircleButton(icon: Icons.menu, tooltip: '全部专辑', onPressed: widget.onOpenAlbums),
              title: Text(
                'NIO Radio',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: palette.ink),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_scrolled && liveActive && showContinue)
                    TextButton(
                      onPressed: widget.player.stopLive,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 9.6, vertical: 6.4),
                        textStyle: const TextStyle(fontSize: 12.5, height: 1.2, fontWeight: FontWeight.w600),
                        foregroundColor: palette.danger,
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.stop, size: 14),
                          SizedBox(width: 4),
                          Text('直播中 · 停止'),
                        ],
                      ),
                    )
                  else if (_scrolled && widget.player.current != null && showContinue)
                    TextButton(
                      onPressed: widget.onResume,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 9.6, vertical: 6.4),
                        textStyle: const TextStyle(fontSize: 12.5, height: 1.2, fontWeight: FontWeight.w600),
                      ),
                      child: Text(widget.player.ended ? '▶ 重播' : '▶ 继续播放'),
                    ),
                  IconCircleButton(
                    icon: Icons.favorite_border,
                    tooltip: '专辑收藏',
                    size: 22,
                    showBadge: widget.updatesCount > 0,
                    onPressed: widget.onOpenFavorites,
                  ),
                ],
              ),
            ),
          ),
          if (widget.stale || widget.refreshing || widget.error != null)
            SliverToBoxAdapter(
              child: ColoredBox(
                color: palette.aqua,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                  child: Row(
                    children: [
                      Expanded(child: Text(widget.refreshing ? '正在刷新目录…' : widget.error != null ? '目录刷新失败，继续使用缓存内容' : '显示的是上次缓存的目录')),
                      TextButton(onPressed: widget.onRetry, child: Text(widget.refreshing ? '刷新中' : '刷新目录')),
                    ],
                  ),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: Container(
              key: _recKey,
              color: palette.aqua,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
              child: Column(
                children: [
                  Row(children: [
                    Expanded(child: Text(personal ? 'RADIO' : 'TODAY', style: TextStyle(color: palette.tealDark, fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 1.1))),
                    if (widget.onSwitchRadio != null)
                      TextButton.icon(onPressed: widget.onSwitchRadio, icon: const Icon(Icons.swap_horiz, size: 18),
                        label: Text(personal ? '今日推荐' : '我的电台')),
                  ]),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(personal ? '我的电台' : '今日推荐', style: TextStyle(fontSize: 32, height: 1.12, fontWeight: FontWeight.w700, color: palette.ink)),
                            const SizedBox(height: 16),
                            if (rec == null)
                              Text(personal ? '没有合适的未听节目，试试更长的通勤时间' : '今天还没有新的节目', style: TextStyle(color: palette.mutedStrong))
                            else ...[
                              Text(rec.title, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, height: 1.35)),
                              const SizedBox(height: 8),
                              Text(
                                '${rec.albumName.isEmpty ? 'NIO Radio' : rec.albumName} · ${formatDuration(rec.durationMs)}',
                                style: TextStyle(color: palette.mutedStrong, fontSize: 13),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 20),
                      Artwork(src: rec?.albumPic ?? '', darkSrc: rec?.albumPicDark ?? '', width: 120, height: 120),
                    ],
                  ),
                  const SizedBox(height: 20),
                  PrimaryPillButton(
                    label: playLabel,
                    icon: playIcon,
                    onPressed: widget.home.recordings.isEmpty ? null : widget.onPlayAll,
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: listPagePadding(context, miniPlayerHeight: widget.miniPlayerHeight),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                ?widget.options,
                Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  SectionHeading(title: widget.home.heading, count: widget.home.episodes.length),
                  if (widget.onThisDay != null)
                    TextButton.icon(
                      style: TextButton.styleFrom(minimumSize: const Size(44, 44), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                      onPressed: widget.onThisDay, icon: const Icon(Icons.history, size: 18), label: const Text('那年今日'),
                    ),
                ]),
                if (episodes.isEmpty)
                  Padding(padding: const EdgeInsets.symmetric(vertical: 48), child: Center(child: Text('暂无可播放的节目', style: TextStyle(color: palette.mutedStrong))))
                else
                  DecoratedBox(
                    decoration: BoxDecoration(border: Border(top: BorderSide(color: palette.line))),
                    child: Column(
                      children: [
                        for (final episode in episodes)
                          EpisodeRow(
                            episode: episode,
                            active: (widget.player.liveEpisode?.id ?? widget.player.current?.id) == episode.id,
                            progress: !episode.isLive &&
                                    widget.player.liveEpisode == null &&
                                    widget.player.current?.id == episode.id &&
                                    widget.player.duration.inSeconds > 0
                                ? (widget.player.position.inMilliseconds / widget.player.duration.inMilliseconds * 100).clamp(0, 100)
                                : 0,
                            onPlay: () => widget.onPlay(episode),
                          ),
                      ],
                    ),
                  ),
              ]),
            ),
          ),
        ],
      ),
      ),
    );
      },
    );
  }
}

class AlbumsScreen extends StatelessWidget {
  const AlbumsScreen({
    super.key,
    required this.catalog,
    required this.favoriteIds,
    this.showGrid = true,
    this.miniPlayerHeight = 0,
    this.backTooltip = '返回主页',
    required this.onBack,
    required this.onSearch,
    required this.onOpenAlbum,
    required this.onToggleFavorite,
  });

  final Catalog catalog;
  final List<int> favoriteIds;
  final bool showGrid;
  final double miniPlayerHeight;
  final String backTooltip;
  final VoidCallback onBack;
  final VoidCallback onSearch;
  final ValueChanged<Album> onOpenAlbum;
  final ValueChanged<int> onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    return Column(
      children: [
        TopBar(
          leading: IconCircleButton(icon: Icons.arrow_back, tooltip: backTooltip, onPressed: onBack),
          title: const Text('全部专辑', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          trailing: IconCircleButton(icon: Icons.search, tooltip: '搜索', onPressed: onSearch),
        ),
        Expanded(
          child: ListView(
            padding: listPagePadding(context, miniPlayerHeight: miniPlayerHeight),
            children: [
              SectionHeading(title: '全部专辑', count: catalog.albums.length),
              if (showGrid)
                CategoryAlbumSections(albums: catalog.albums, favoriteIds: favoriteIds, onOpenAlbum: onOpenAlbum, onToggleFavorite: onToggleFavorite),
              if (catalog.albums.isEmpty) Center(child: Padding(padding: const EdgeInsets.symmetric(vertical: 48), child: Text('暂无可用专辑', style: TextStyle(color: palette.mutedStrong)))),
            ],
          ),
        ),
      ],
    );
  }
}

/// Delay between the last keystroke and the search filter update.
const Duration searchDebounceDuration = Duration(milliseconds: 120);

class SearchView extends StatefulWidget {
  const SearchView({
    super.key,
    this.index,
    this.onPlay,
    required this.catalog,
    required this.query,
    required this.favoriteIds,
    this.showGrid = true,
    this.miniPlayerHeight = 0,
    this.miniPlayerVisible = true,
    this.backTooltip = '返回全部专辑',
    required this.onBack,
    required this.onQuery,
    required this.onOpenAlbum,
    required this.onToggleFavorite,
  });

  final Catalog catalog;
  final String query;
  final EpisodeIndex? index;
  final void Function(Episode, List<Episode>)? onPlay;
  final List<int> favoriteIds;
  final bool showGrid;
  final double miniPlayerHeight;
  final bool miniPlayerVisible;
  final String backTooltip;
  final VoidCallback onBack;
  final ValueChanged<String> onQuery;
  final ValueChanged<Album> onOpenAlbum;
  final ValueChanged<int> onToggleFavorite;

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  bool _episodes = false;
  late String _input = widget.query;
  late String _applied = widget.query;
  Timer? _debounce;

  @override
  void didUpdateWidget(SearchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query && widget.query != _input) {
      _debounce?.cancel();
      _input = widget.query;
      _applied = widget.query;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onChanged(String value) {
    setState(() => _input = value);
    widget.onQuery(value);
    _debounce?.cancel();
    _debounce = Timer(searchDebounceDuration, () {
      if (!mounted) return;
      setState(() => _applied = value);
    });
  }

  void _onSubmitted(String value) {
    _debounce?.cancel();
    if (_applied != value) setState(() => _applied = value);
    if (widget.query != value) widget.onQuery(value);
  }

  void _clear() {
    _debounce?.cancel();
    setState(() {
      _input = '';
      _applied = '';
    });
    widget.onQuery('');
  }

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    final query = _applied;
    final searching = query.trim().isNotEmpty;
    final value = query.trim().toLowerCase();
    final filtered = searching
        ? widget.catalog.albums.where((album) => '${album.name} ${album.description} ${album.host}'.toLowerCase().contains(value)).toList()
        : const <Album>[];
    return Column(
      children: [
        TopBar(
          leading: IconCircleButton(icon: Icons.arrow_back, tooltip: widget.backTooltip, onPressed: widget.onBack),
          title: SearchField(value: _input, hint: _episodes ? '搜索节目或主播' : '搜索专辑', onChanged: _onChanged, onSubmitted: _onSubmitted),
          trailing: _input.isEmpty
              ? const SizedBox(width: 44)
              : IconCircleButton(icon: Icons.close, tooltip: '清空搜索', size: 20, onPressed: _clear),
        ),
        Expanded(
          child: ListView(
            padding: listPagePadding(context, miniPlayerHeight: widget.miniPlayerHeight, miniPlayerVisible: widget.miniPlayerVisible),
            children: [
              if (widget.index != null && (searching || _episodes)) Wrap(spacing: 8, children: [
                ChoiceChip(label: const Text('专辑'), selected: !_episodes, onSelected: (_) => setState(() => _episodes = false)),
                ChoiceChip(label: const Text('节目'), selected: _episodes, onSelected: (_) => setState(() => _episodes = true)),
              ]),
              if (_episodes && searching)
                EpisodeSearch(key: ObjectKey(widget.index), index: widget.index!, query: value, onPlay: widget.onPlay!)
              else if (_episodes) const Text('输入节目名、专辑名或主播')
              else ...[
              SectionHeading(title: '全部专辑', count: searching ? filtered.length : widget.catalog.albums.length),
              if (searching) ...[
                AlbumGrid(albums: filtered, favoriteIds: widget.favoriteIds, onOpenAlbum: widget.onOpenAlbum, onToggleFavorite: widget.onToggleFavorite),
                if (filtered.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 48), child: Center(child: Text('没有找到匹配的专辑', style: TextStyle(color: palette.mutedStrong)))),
              ] else if (widget.showGrid)
                CategoryAlbumSections(albums: widget.catalog.albums, favoriteIds: widget.favoriteIds, onOpenAlbum: widget.onOpenAlbum, onToggleFavorite: widget.onToggleFavorite),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class AlbumView extends StatefulWidget {
  const AlbumView({
    super.key,
    this.shared,
    required this.api,
    required this.album,
    this.miniPlayerHeight = 0,
    this.backTooltip = '返回全部专辑',
    required this.onBack,
    required this.onPlay,
    required this.onAddLater,
    required this.favorited,
    required this.onToggleFavorite,
  });

  final NioApi api;
  final Widget? shared;
  final Album album;
  final double miniPlayerHeight;
  final String backTooltip;
  final bool favorited;
  final VoidCallback onBack;
  final void Function(Episode episode, List<Episode> queue) onPlay;
  final LaterAddResult Function(Episode episode) onAddLater;
  final VoidCallback onToggleFavorite;

  @override
  State<AlbumView> createState() => _AlbumViewState();
}

class _AlbumViewState extends State<AlbumView> {
  final _episodes = <Episode>[];
  final _scroll = ScrollController();
  bool _ascending = false;
  int _request = 0;
  var _page = 1;
  int? _retryPage;
  var _hasMore = false;
  var _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_tryLoadMore);
    _load(1);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _tryLoadMore() {
    if (!_scroll.hasClients || _loading || !_hasMore || _error != null) return;
    if (_scroll.position.extentAfter < 400) _load(_page + 1);
  }

  Future<void> _load(int page) async {
    if (page > 1 && _loading) return;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
      if (page == 1) _episodes.clear();
    });
    try {
      final result = await widget.api.fetchAlbumPage(widget.album.id, page: page, ascending: _ascending);
      if (!mounted || request != _request) return;
      setState(() {
        _episodes.addAll(result.episodes);
        _page = page;
        _retryPage = null;
        _hasMore = result.hasMore;
        _loading = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _tryLoadMore();
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = error;
        _retryPage = page;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    final album = widget.album;
    // Hide the episode count once effective 14px text grows past ~1.3x.
    final showCount = MediaQuery.textScalerOf(context).scale(14) <= 18.2 + 0.01;
    return Column(
      children: [
        TopBar(
          leading: IconCircleButton(icon: Icons.arrow_back, tooltip: widget.backTooltip, onPressed: widget.onBack),
          trailing: SizedBox(
            width: 44,
            child: Center(
              child: FavoriteButton(favorited: widget.favorited, name: album.name, onPressed: widget.onToggleFavorite),
            ),
          ),
          title: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(album.name, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              if (showCount)
                Text('${album.episodeCount} 集', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(color: palette.muted, fontSize: 12)),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            controller: _scroll,
            padding: listPagePadding(context, miniPlayerHeight: widget.miniPlayerHeight),
            children: [
              Row(
                children: [
                  Artwork(src: album.imageUrl, darkSrc: album.imageUrlDark, width: 88, height: 88),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('节目列表', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        Text(album.description.isEmpty ? 'NIO Radio 精选内容' : album.description, style: TextStyle(color: palette.mutedStrong)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              ?widget.shared,
              if (!isCustomAlbumId(album.id))
                Align(alignment: Alignment.centerRight, child: TextButton.icon(
                  onPressed: () {
                    _ascending = !_ascending;
                    _load(1);
                  },
                  icon: const Icon(Icons.swap_vert),
                  label: Text(_ascending ? '最早优先' : '最新优先'),
                )),
              if (_loading && _episodes.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 32), child: Center(child: Text('正在加载节目…'))),
              for (final episode in _episodes)
                EpisodeRow(
                  episode: episode,
                  onPlay: () => widget.onPlay(episode, _episodes),
                  action: IconButton(
                    tooltip: '稍后播放',
                    onPressed: () {
                      final result = widget.onAddLater(episode);
                      final text = result.reason == 'limit'
                          ? '稍后播放最多保存 50 条'
                          : !result.added
                              ? '已在稍后播放'
                              : '已添加到稍后播放';
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
                    },
                    icon: const Icon(Icons.more_horiz, size: 15),
                  ),
                ),
              if (_loading && _episodes.isNotEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: Center(child: Text('正在加载下一页…'))),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Semantics(
                    liveRegion: true,
                    child: Row(
                      children: [
                        Icon(Icons.error_outline, color: palette.danger),
                        const SizedBox(width: 8),
                        const Expanded(child: Text('节目加载失败，请检查网络后重试')),
                        TextButton.icon(
                          onPressed: () => _load(_retryPage ?? _page),
                          icon: const Icon(Icons.refresh, size: 16),
                          label: const Text('重新加载'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (!_loading && _error == null && _episodes.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 48), child: Center(child: Text('这个专辑还没有节目'))),
            ],
          ),
        ),
      ],
    );
  }
}

class FavoritesView extends StatelessWidget {
  const FavoritesView({
    super.key,
    required this.catalog,
    required this.favoriteIds,
    required this.updatedAlbums,
    this.onPlayEpisode,
    this.onReport,
    this.updates,
    this.miniPlayerHeight = 0,
    required this.onBack,
    required this.onBrowse,
    required this.onOpenAlbum,
    required this.onToggleFavorite,
  });

  final Catalog catalog;
  final List<int> favoriteIds;
  final List<Album> updatedAlbums;
  final ValueChanged<Episode>? onPlayEpisode;
  final Widget? updates;
  final VoidCallback? onReport;
  final double miniPlayerHeight;
  final VoidCallback onBack;
  final VoidCallback onBrowse;
  final ValueChanged<Album> onOpenAlbum;
  final ValueChanged<int> onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    final byId = {for (final album in catalog.albums) album.id: album};
    final favorites = favoriteIds.map((id) => byId[id]).whereType<Album>().toList();
    return Column(
      children: [
        TopBar(
          leading: IconCircleButton(icon: Icons.arrow_back, tooltip: '返回主页', onPressed: onBack),
          trailing: onReport == null ? null : TextButton(onPressed: onReport, child: const Text('收听统计')),
          title: const Text('专辑收藏', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        ),
        Expanded(
          child: ListView(
            padding: listPagePadding(context, miniPlayerHeight: miniPlayerHeight),
            children: [
              if (LibraryScope.of(context)?.saved case final saved? when saved.isNotEmpty) ...[
                SectionHeading(title: '单集收藏', count: saved.length),
                for (final episode in saved)
                  EpisodeRow(episode: episode, onPlay: () => onPlayEpisode?.call(episode)),
                const SizedBox(height: 20),
              ],
              SectionHeading(title: '专辑收藏', count: favorites.length),
              if (updatedAlbums.isNotEmpty && updates != null) updates!,
              if (favorites.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: Column(
                    children: [
                      Icon(Icons.favorite_border, size: 32, color: palette.tealDark),
                      const SizedBox(height: 12),
                      const Text('还没有收藏专辑', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Text(
                        '在「全部专辑」里点击专辑标题右侧的 ☆ 即可订阅，之后这里会显示有更新的专辑。',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: palette.mutedStrong, fontSize: 14),
                      ),
                      const SizedBox(height: 16),
                      TextButton(onPressed: onBrowse, child: const Text('去全部专辑看看')),
                    ],
                  ),
                )
              else
                AlbumGrid(albums: favorites, favoriteIds: favoriteIds, onOpenAlbum: onOpenAlbum, onToggleFavorite: onToggleFavorite),
            ],
          ),
        ),
      ],
    );
  }
}

class CategoryAlbumSections extends StatefulWidget {
  const CategoryAlbumSections({super.key, required this.albums, required this.favoriteIds, required this.onOpenAlbum, required this.onToggleFavorite});
  final List<Album> albums;
  final List<int> favoriteIds;
  final ValueChanged<Album> onOpenAlbum;
  final ValueChanged<int> onToggleFavorite;

  @override
  State<CategoryAlbumSections> createState() => _CategoryAlbumSectionsState();
}

class _CategoryAlbumSectionsState extends State<CategoryAlbumSections> {
  String? _expanded;
  var _expandedRest = false;

  @override
  Widget build(BuildContext context) {
    final data = groupAlbumsByCategory(widget.albums, widget.favoriteIds);
    return Column(
      children: [
        for (final group in data.groups)
          if (group.albums.isNotEmpty) ...[
            _heading(group.label, group.albums.length, _expanded == group.id, () {
              setState(() => _expanded = _expanded == group.id ? null : group.id);
            }),
            AlbumGrid(
              albums: _expanded == group.id ? group.albums : group.albums.take(12).toList(),
              favoriteIds: widget.favoriteIds,
              onOpenAlbum: widget.onOpenAlbum,
              onToggleFavorite: widget.onToggleFavorite,
            ),
          ],
        if (data.rest.isNotEmpty) ...[
          _heading('更多专辑', data.rest.length, _expandedRest, () => setState(() => _expandedRest = !_expandedRest)),
          AlbumGrid(
            albums: _expandedRest ? data.rest : data.rest.take(12).toList(),
            favoriteIds: widget.favoriteIds,
            onOpenAlbum: widget.onOpenAlbum,
            onToggleFavorite: widget.onToggleFavorite,
          ),
        ],
      ],
    );
  }

  Widget _heading(String label, int count, bool expanded, VoidCallback onTap) {
    final palette = NioPalette(Theme.of(context).brightness);
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            const Spacer(),
            Text('$count', style: TextStyle(color: palette.muted, fontSize: 13)),
            AnimatedRotation(
              turns: expanded ? 0.25 : 0,
              duration: nioMotion(context, const Duration(milliseconds: 160)),
              child: Icon(Icons.chevron_right, color: palette.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class AlbumGrid extends StatelessWidget {
  const AlbumGrid({super.key, required this.albums, required this.favoriteIds, required this.onOpenAlbum, required this.onToggleFavorite});
  final List<Album> albums;
  final List<int> favoriteIds;
  final ValueChanged<Album> onOpenAlbum;
  final ValueChanged<int> onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 16.0;
        final width = (constraints.maxWidth - gap) / 2;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Wrap(
            spacing: gap,
            runSpacing: 20,
            children: [
              for (final album in albums)
                SizedBox(
                  width: width,
                  child: AlbumRow(
                    album: album,
                    grid: true,
                    favorited: favoriteIds.contains(album.id),
                    onOpen: () => onOpenAlbum(album),
                    onToggleFavorite: () => onToggleFavorite(album.id),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class MiniPlayerBar extends StatelessWidget {
  const MiniPlayerBar({
    super.key,
    required this.player,
    required this.onToggle,
    required this.onSeek,
    required this.onOpenQueue,
    this.onStopLive,
    this.onRetryLive,
    this.onRetry,
  });

  final RadioPlayer player;
  final VoidCallback onToggle;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onOpenQueue;
  final VoidCallback? onStopLive;
  final VoidCallback? onRetryLive;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    final live = player.liveEpisode;
    if (live != null) return _buildLive(context, palette, live);
    final episode = player.current!;
    final playable = episode.audioUrl.isNotEmpty;
    final ended = player.ended;
    final toggleIcon = player.playing ? Icons.pause : ended ? Icons.replay : Icons.play_arrow;
    final toggleTooltip = player.playing ? '暂停' : ended ? '重播' : '播放';
    final maxSeconds = player.duration.inSeconds > 0 ? player.duration.inSeconds : (episode.durationMs ~/ 1000);
    final position = player.position.inSeconds.clamp(0, maxSeconds);
    return Material(
      color: palette.surface,
      elevation: 10,
      shadowColor: const Color(0x1F091C2F),
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Artwork(src: episode.albumPic, darkSrc: episode.albumPicDark, width: 48, height: 48),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(episode.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                      Text(episode.albumName.isEmpty ? 'NIO Radio' : episode.albumName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: palette.muted, fontSize: 12)),
                    ],
                  ),
                ),
                _roundButton(palette, toggleIcon, toggleTooltip, playable ? onToggle : null),
                const SizedBox(width: 8),
                _roundButton(palette, Icons.queue_music, '打开播放列表', onOpenQueue),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _timeLabel(palette, formatClock(position), alignEnd: true),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      thumbShape: NioSliderThumbShape(
                        enabledFill: palette.surface,
                        enabledStroke: palette.teal,
                        disabledFill: palette.line,
                        disabledStroke: palette.muted,
                      ),
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                      overlayColor: palette.teal.withValues(alpha: 0.30),
                      activeTrackColor: palette.teal,
                      inactiveTrackColor: palette.line,
                      disabledActiveTrackColor: palette.muted,
                      disabledInactiveTrackColor: palette.line,
                      thumbColor: palette.surface,
                    ),
                    child: Slider(
                      min: 0,
                      max: maxSeconds == 0 ? 1 : maxSeconds.toDouble(),
                      value: maxSeconds == 0 ? 0 : position.toDouble(),
                      onChanged: maxSeconds == 0 || !playable ? null : (value) => onSeek(Duration(seconds: value.round())),
                    ),
                  ),
                ),
                _timeLabel(palette, formatClock(maxSeconds), alignEnd: false),
              ],
            ),
            if (player.error != null)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      Expanded(child: Text(player.error!, style: TextStyle(color: palette.danger, fontSize: 12))),
                      TextButton(
                        onPressed: onRetry ?? player.retry,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(44, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLive(BuildContext context, NioPalette palette, Episode episode) {
    final failed = player.liveStatus == LivePlaybackStatus.failed;
    final statusText = switch (player.liveStatus) {
      LivePlaybackStatus.connecting => '连接中…',
      LivePlaybackStatus.failed => '连接失败',
      LivePlaybackStatus.playing => '正在直播',
      LivePlaybackStatus.idle => '正在直播',
    };
    return Material(
      color: palette.surface,
      elevation: 10,
      shadowColor: const Color(0x1F091C2F),
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Artwork(src: episode.albumPic, darkSrc: episode.albumPicDark, width: 48, height: 48),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(episode.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                      Text(statusText, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: failed ? palette.danger : palette.muted, fontSize: 12)),
                    ],
                  ),
                ),
                _roundButton(palette, Icons.stop, '停止直播', onStopLive ?? player.stopLive),
              ],
            ),
            if (failed)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      Expanded(child: Text('直播连接失败', style: TextStyle(color: palette.danger, fontSize: 12))),
                      TextButton(
                        onPressed: onRetryLive ?? player.retryLive,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(44, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _timeLabel(NioPalette palette, String text, {required bool alignEnd}) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 40),
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        textAlign: alignEnd ? TextAlign.end : TextAlign.start,
        style: TextStyle(
          color: palette.muted,
          fontSize: 11,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  Widget _roundButton(NioPalette palette, IconData icon, String tooltip, VoidCallback? onPressed) {
    return Material(
      color: palette.surfaceSoft,
      shape: const CircleBorder(),
      child: IconButton(tooltip: tooltip, onPressed: onPressed, icon: Icon(icon, size: 21)),
    );
  }
}

class QueueSheet extends StatefulWidget {
  const QueueSheet({
    super.key,
    required this.player,
    required this.later,
    required this.tab,
    required this.sleepLabel,
    required this.onTab,
    required this.onPlay,
    required this.onPlayLater,
    required this.onRemove,
    required this.onPlayNext,
    required this.onRemoveLater,
    required this.onSleepMinutes,
    required this.onSleepEpisodeEnd,
    required this.onClearSleep,
    required this.onClose,
  });

  final RadioPlayer player;
  final List<Episode> later;
  final String tab;
  final String? sleepLabel;
  final ValueChanged<String> onTab;
  final ValueChanged<Episode> onPlay;
  final ValueChanged<Episode> onPlayLater;
  final Future<void> Function(int id) onRemove;
  final ValueChanged<Episode> onPlayNext;
  final ValueChanged<int> onRemoveLater;
  final ValueChanged<int> onSleepMinutes;
  final VoidCallback onSleepEpisodeEnd;
  final VoidCallback onClearSleep;
  final VoidCallback onClose;

  @override
  State<QueueSheet> createState() => _QueueSheetState();
}

/// Owns tab/later/sleep state locally: the parent's setState cannot rebuild this
/// modal route, and the player's notifications are too coarse (none while paused).
class _QueueSheetState extends State<QueueSheet> {
  String _historyFilter = '全部';
  late String _tab = widget.tab;
  late final List<Episode> _later = List.of(widget.later);
  late String? _sleepLabel = widget.sleepLabel;

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    final later = _later;
    final tab = _tab;
    final sleepLabel = _sleepLabel;
    final palette = NioPalette(Theme.of(context).brightness);
    final media = MediaQuery.of(context);
    final items = tab == 'history'
        ? player.history.where((e) {
            final done = player.library.progress(e.id)?.done == true;
            return _historyFilter == '全部' || (_historyFilter == '已听完') == done;
          }).toList()
        : tab == 'later'
            ? later
            : player.queue;
    final empty = tab == 'queue'
        ? '播放列表是空的'
        : tab == 'history'
            ? (_historyFilter == '全部' ? '还没有听过的节目' : '没有符合筛选条件的节目')
            : '稍后播放是空的';
    final maxHeight = math.min(media.size.height * 0.78, 720.0);
    final bottomInset = math.max(16.0, media.padding.bottom);
    return Align(
      alignment: Alignment.bottomCenter,
      heightFactor: 1.0,
      child: Container(
        key: const Key('queue-sheet'),
        constraints: BoxConstraints(maxWidth: 430, maxHeight: maxHeight),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          boxShadow: [
            BoxShadow(
              color: palette.dark ? const Color(0x66000000) : const Color(0x24091C2F),
              offset: const Offset(0, -10),
              blurRadius: 40,
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          elevation: 0,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            key: const Key('queue-sheet-padding'),
            padding: EdgeInsets.fromLTRB(20, 12, 20, bottomInset),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  label: '向下拖动关闭播放列表',
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Container(
                      key: const Key('queue-sheet-handle'),
                      width: 56,
                      height: 4.8,
                      decoration: BoxDecoration(color: palette.line, borderRadius: BorderRadius.circular(999)),
                    ),
                  ),
                ),
                Row(
                  children: [
                    const Expanded(child: Text('播放列表', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 24.8, fontWeight: FontWeight(650)))),
                    if (!player.isLive && !isLoopingEpisode(player.current))
                      PopupMenuButton<double>(
                        tooltip: '播放速度',
                        initialValue: player.library.speed,
                        onSelected: player.setSpeed,
                        itemBuilder: (_) => [
                          for (final rate in playbackRates) PopupMenuItem(value: rate, child: Text('$rate×')),
                        ],
                        child: Padding(padding: const EdgeInsets.all(10), child: Text('${player.library.speed}×')),
                      ),
                    PopupMenuButton<String>(
                      tooltip: '睡眠定时',
                      icon: Icon(Icons.timer_outlined, color: sleepLabel != null ? palette.tealDark : palette.ink),
                      onSelected: (value) {
                        setState(() {
                          if (value == 'end') {
                            _sleepLabel = '本集结束';
                          } else if (value == 'off') {
                            _sleepLabel = null;
                          } else {
                            _sleepLabel = '$value 分钟';
                          }
                        });
                        if (value == 'end') {
                          widget.onSleepEpisodeEnd();
                        } else if (value == 'off') {
                          widget.onClearSleep();
                        } else {
                          widget.onSleepMinutes(int.parse(value));
                        }
                      },
                      itemBuilder: (context) => [
                        for (final minutes in [15, 30, 45, 60]) PopupMenuItem(value: '$minutes', child: Text('$minutes 分钟')),
                        if (!isLoopingEpisode(player.current) && player.liveEpisode == null)
                          const PopupMenuItem(value: 'end', child: Text('本集结束')),
                        if (sleepLabel != null) const PopupMenuItem(value: 'off', child: Text('关闭定时')),
                      ],
                    ),
                    IconButton(tooltip: '收起播放列表', onPressed: widget.onClose, icon: const Icon(Icons.close)),
                  ],
                ),
                Container(
                  key: const Key('queue-tabs'),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: palette.line))),
                  child: Row(
                    children: [
                      _tabButton(context, 'queue', '播放列表', player.queue.length),
                      _tabButton(context, 'history', '最近听过', player.history.length),
                      _tabButton(context, 'later', '稍后播放', later.length),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                if (tab == 'history')
                  DropdownButton<String>(
                    value: _historyFilter,
                    items: [for (final label in ['全部', '未听完', '已听完']) DropdownMenuItem(value: label, child: Text(label))],
                    onChanged: (value) => setState(() => _historyFilter = value ?? '全部'),
                  ),
                if (items.isEmpty)
                  Flexible(
                    fit: FlexFit.loose,
                    child: SingleChildScrollView(
                      primary: false,
                      child: IntrinsicHeight(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 40),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.music_note_outlined, size: 28, color: palette.muted),
                                const SizedBox(height: 8),
                                Text(empty, textAlign: TextAlign.center),
                                Text('选择一个节目后，它会出现在这里', textAlign: TextAlign.center, style: TextStyle(color: palette.muted)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  Flexible(
                    fit: FlexFit.loose,
                    child: ListView.builder(
                      padding: EdgeInsets.zero,
                      shrinkWrap: true,
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final episode = items[index];
                        final active = tab == 'queue' && player.current?.id == episode.id;
                        return _queueRow(context, episode, active: active, tab: tab);
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _queueRow(BuildContext context, Episode episode, {required bool active, required String tab}) {
    final palette = NioPalette(Theme.of(context).brightness);
    final progress = widget.player.library.progress(episode.id);
    final Widget? trailing = tab == 'queue'
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (active) ...[
                Icon(Icons.music_note, size: 18, color: palette.tealDark),
                const SizedBox(width: 4),
              ],
              PopupMenuButton<String>(
                tooltip: '管理 ${episode.title}',
                icon: Icon(Icons.more_horiz, size: 20, color: palette.ink),
                onSelected: (value) {
                  if (value == 'share') shareEpisode(context, episode);
                  if (value == 'timed') shareEpisode(context, episode, widget.player.position.inSeconds);
                  if (value == 'save') widget.player.library.toggle(episode);
                  if (value == 'next') widget.onPlayNext(episode);
                  if (value == 'remove') widget.onRemove(episode.id);
                },
                itemBuilder: (context) => [
                  // The current episode is already playing; it cannot be moved next.
                  PopupMenuItem(value: 'next', enabled: !active, child: const Text('下一首播放')),
                  if (episode.albumId > 0) const PopupMenuItem(value: 'share', child: Text('分享节目')),
                  if (episode.albumId > 0 && active && widget.player.position.inSeconds > 0)
                    PopupMenuItem(value: 'timed', child: Text('从 ${formatClock(widget.player.position.inSeconds)} 分享')),
                  PopupMenuItem(value: 'save', child: Text(widget.player.library.contains(episode.id) ? '取消单集收藏' : '收藏单集')),
                  const PopupMenuItem(value: 'remove', child: Text('移出列表')),
                ],
              ),
            ],
          )
        : tab == 'later'
            ? IconButton(
                tooltip: '移出稍后播放',
                onPressed: () {
                  setState(() => _later.removeWhere((item) => item.id == episode.id));
                  widget.onRemoveLater(episode.id);
                },
                icon: Icon(Icons.delete_outline, size: 20, color: palette.ink),
              )
            : null;
    return Container(
      constraints: const BoxConstraints(minHeight: 92),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: palette.line))),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () => tab == 'later' ? widget.onPlayLater(episode) : widget.onPlay(episode),
              child: Row(
                children: [
                  Artwork(src: episode.albumPic, darkSrc: episode.albumPicDark, width: 68, height: 68),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          episode.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.2,
                            height: 1.35,
                            color: active ? palette.tealDark : palette.ink,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${progress?.label ?? ''} ${episode.albumName.isEmpty ? 'NIO Radio' : episode.albumName} · ${formatDuration(episode.durationMs)}'.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: palette.muted, fontSize: 12.5, height: 1.25),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }

  Widget _tabButton(BuildContext context, String id, String label, int count) {
    final palette = NioPalette(Theme.of(context).brightness);
    final selected = _tab == id;
    final color = selected ? palette.ink : palette.muted;
    final weight = selected ? const FontWeight(650) : FontWeight.w500;
    return Expanded(
      child: InkWell(
        key: Key('queue-tab-$id'),
        onTap: () {
          setState(() => _tab = id);
          widget.onTab(id);
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: color, fontSize: 14.7, fontWeight: weight),
                    ),
                  ),
                  const SizedBox(width: 3),
                  Text('$count', maxLines: 1, style: TextStyle(color: color, fontSize: 12, fontWeight: weight)),
                ],
              ),
              if (selected)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(height: 2.88, color: palette.teal),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Reports its child's laid-out size so list pages can reserve the real mini player height.
class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({super.key, required this.onChange, required super.child});

  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasureSize(onChange);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasureSize renderObject) {
    renderObject.onChange = onChange;
  }
}

class _RenderMeasureSize extends RenderProxyBox {
  _RenderMeasureSize(this.onChange);

  ValueChanged<Size> onChange;
  Size? _lastSize;

  @override
  void performLayout() {
    super.performLayout();
    final measured = size;
    if (measured == _lastSize) return;
    _lastSize = measured;
    WidgetsBinding.instance.addPostFrameCallback((_) => onChange(measured));
  }
}

/// Floating undo notice shown above the modal queue sheet. It covers only its
/// own bar so rows above it stay tappable, and dismisses itself after 4s.
class _QueueRemovalNotice extends StatefulWidget {
  const _QueueRemovalNotice({
    required this.removal,
    required this.onUndo,
    required this.onTimeout,
  });

  final QueueRemoval removal;
  final VoidCallback onUndo;
  final VoidCallback onTimeout;

  @override
  State<_QueueRemovalNotice> createState() => _QueueRemovalNoticeState();
}

class _QueueRemovalNoticeState extends State<_QueueRemovalNotice> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 4), widget.onTimeout);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Material(
        key: const Key('queue-removal-notice'),
        color: scheme.inverseSurface,
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '已从播放列表移除：${widget.removal.episode.title}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: scheme.onInverseSurface, fontSize: 14, height: 1.4),
                ),
              ),
              TextButton(
                onPressed: widget.onUndo,
                style: TextButton.styleFrom(
                  foregroundColor: scheme.inversePrimary,
                  minimumSize: const Size(0, 44),
                ),
                child: const Text('撤销'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
