import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'api.dart';
import 'covers.dart';
import 'format.dart';
import 'theme.dart';
import 'library.dart';
import 'platform_actions.dart';

class LibraryScope extends InheritedNotifier<EpisodeLibrary> {
  const LibraryScope({super.key, required super.notifier, required super.child});
  static EpisodeLibrary? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<LibraryScope>()?.notifier;
}

class Artwork extends StatefulWidget {
  const Artwork({super.key, required this.src, this.darkSrc = '', this.width, this.height, this.radius = 8});

  final String src;
  final String darkSrc;
  final double? width;
  final double? height;
  final double radius;

  @override
  State<Artwork> createState() => _ArtworkState();
}

class _ArtworkState extends State<Artwork> {
  String _url = '';
  File? _file;

  static String? _assetPath(String url) {
    if (url.startsWith('asset:')) return url.substring('asset:'.length);
    // Bare assets/ paths from older payloads.
    if (url.startsWith('assets/')) return url;
    return null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(Artwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final palette = NioPalette(Theme.of(context).brightness);
    final url = palette.dark && widget.darkSrc.isNotEmpty ? widget.darkSrc : widget.src;
    if (url == _url) return;
    _url = url;
    if (_assetPath(url) != null || url.isEmpty) {
      _file = null;
      return;
    }
    _file = CoverStore.lookup(url);
    if (_file != null) return;
    CoverStore.ensure(url).then((file) {
      if (!mounted || _url != url) return;
      setState(() => _file = file);
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    final size = SizedBox(
      width: widget.width ?? double.infinity,
      height: widget.height ?? double.infinity,
      child: Icon(Icons.music_note_outlined, color: palette.tealDark, size: 22),
    );
    final asset = _assetPath(_url);
    final Widget child;
    if (_url.isEmpty) {
      child = size;
    } else if (asset != null) {
      child = Image.asset(
        asset,
        width: widget.width ?? double.infinity,
        height: widget.height ?? double.infinity,
        cacheWidth: artworkCacheWidth(context, widget.width),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => size,
      );
    } else if (_file == null) {
      child = size;
    } else {
      child = Image.file(
        _file!,
        width: widget.width ?? double.infinity,
        height: widget.height ?? double.infinity,
        cacheWidth: artworkCacheWidth(context, widget.width),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => size,
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: ColoredBox(
        color: palette.surfaceSoft,
        child: child,
      ),
    );
  }
}

class TopBar extends StatelessWidget {
  const TopBar({
    super.key,
    required this.title,
    this.leading,
    this.trailing,
    this.background,
    this.scrolled = false,
  });

  final Widget title;
  final Widget? leading;
  final Widget? trailing;
  final Color? background;
  final bool scrolled;

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    final top = MediaQuery.paddingOf(context).top;
    return Container(
      constraints: BoxConstraints(minHeight: 56 + top),
      padding: EdgeInsets.fromLTRB(16, top, 16, 0),
      decoration: BoxDecoration(
        color: background ?? palette.surface,
        border: Border(bottom: BorderSide(color: scrolled ? palette.line : palette.line.withValues(alpha: 0.72))),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              SizedBox(width: 44, child: Center(child: leading)),
              Flexible(
                fit: FlexFit.tight,
                child: Center(
                  child: DefaultTextStyle.merge(
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    child: title,
                  ),
                ),
              ),
              trailing ?? const SizedBox(width: 44),
            ],
          ),
        ),
      ),
    );
  }
}

class IconCircleButton extends StatelessWidget {
  const IconCircleButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.size = 24,
    this.showBadge = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final bool showBadge;

  @override
  Widget build(BuildContext context) {
    final button = IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      iconSize: size,
      style: IconButton.styleFrom(
        minimumSize: const Size(kMinTouchTarget, kMinTouchTarget),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon),
    );
    if (!showBadge) return button;
    final palette = NioPalette(Theme.of(context).brightness);
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        button,
        Positioned(
          top: 8,
          right: 8,
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: DecoratedBox(
                key: const Key('favorites-update-dot'),
                decoration: BoxDecoration(
                  color: palette.teal,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: palette.surface, spreadRadius: 2)],
                ),
                child: const SizedBox(width: 8, height: 8),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class FavoriteButton extends StatelessWidget {
  const FavoriteButton({
    super.key,
    required this.favorited,
    required this.onPressed,
    this.name = '',
  });

  final bool favorited;
  final VoidCallback onPressed;
  final String name;

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    return MergeSemantics(
      child: Semantics(
        toggled: favorited,
        child: IconButton(
          tooltip: favorited ? '取消收藏 $name' : '收藏 $name',
          onPressed: onPressed,
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.padded,
            minimumSize: const Size(kMinTouchTarget, kMinTouchTarget),
            padding: EdgeInsets.zero,
          ),
          icon: Icon(
            favorited ? Icons.favorite : Icons.favorite_border,
            size: 18,
            color: favorited ? (palette.dark ? NioColors.logoTeal : palette.tealDark) : palette.muted,
          ),
        ),
      ),
    );
  }
}

class PrimaryPillButton extends StatelessWidget {
  const PrimaryPillButton({super.key, required this.label, required this.icon, this.onPressed});

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    return SizedBox(
      width: double.infinity,
      height: 44,
      child: FilledButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 18, color: NioColors.accentInk),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w600, color: NioColors.accentInk)),
        style: FilledButton.styleFrom(
          backgroundColor: palette.teal,
          disabledBackgroundColor: palette.teal.withValues(alpha: 0.45),
          shape: const StadiumBorder(),
        ),
      ),
    );
  }
}

class EpisodeRow extends StatelessWidget {
  const EpisodeRow({
    super.key,
    required this.episode,
    required this.onPlay,
    this.active = false,
    this.progress = 0,
    this.dateLabel,
    this.action,
  });

  final Episode episode;
  final VoidCallback onPlay;
  final bool active;
  final double progress;
  final String? dateLabel;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    final live = episode.isLive;
    final library = LibraryScope.of(context);
    final saved = library?.contains(episode.id) == true;
    final entry = library?.progress(episode.id);
    final upcoming = episode.isUpcoming;
    final disabled = live && episode.audioUrl.isEmpty;
    return Opacity(
      opacity: disabled ? 0.45 : 1,
      child: Container(
        constraints: const BoxConstraints(minHeight: 92),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: palette.line))),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: disabled ? null : upcoming ? () => addReminder(context, episode) : onPlay,
                child: Row(
                  children: [
                    Artwork(src: episode.albumPic, darkSrc: episode.albumPicDark, width: 68, height: 68),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (live) ...[
                                Container(
                                  key: const Key('live-badge'),
                                  padding: const EdgeInsets.symmetric(horizontal: 5.1, vertical: 1.6),
                                  decoration: BoxDecoration(
                                    color: palette.danger,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    'LIVE',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: TextStyle(
                                      fontSize: 10.88,
                                      height: 1.15,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.44,
                                      color: palette.surface,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 7),
                              ],
                              Expanded(
                                child: Text(
                                  episode.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16,
                                    height: 1.35,
                                    color: active ? palette.tealDark : palette.ink,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          DefaultTextStyle(
                            style: TextStyle(color: palette.muted, fontSize: 12.5, height: 1.25),
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(episode.albumName.isEmpty ? 'NIO Radio' : episode.albumName),
                                if (episode.isReplay) Text('回放', style: TextStyle(color: palette.tealDark)),
                                if (upcoming)
                                  Text('直播预告 · ${previewTime(episode)}', style: TextStyle(color: palette.tealDark))
                                else if (live) ...[
                                  if (episode.audioUrl.isEmpty) const Text('暂无音源'),
                                ] else ...[
                                  Text('|', style: TextStyle(color: palette.line)),
                                  Icon(Icons.schedule, size: 14, color: palette.muted),
                                  Text(formatDuration(episode.durationMs)),
                                  if (episode.onlineTime > 0) ...[
                                    Text('|', style: TextStyle(color: palette.line)),
                                    Text(dateLabel ?? formatDate(episode.onlineTime)),
                                  ],
                                  if (progress > 0 || entry != null)
                                    Text(entry?.done == true || progress <= 0 ? entry!.label : '已听${progress.round()}%',
                                      style: TextStyle(color: palette.tealDark)),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (upcoming)
              IconButton(tooltip: '加入日历', icon: const Icon(Icons.event_available), onPressed: () => addReminder(context, episode))
            else if (!live && library != null)
              Column(children: [
                IconButton(tooltip: saved ? '取消单集收藏' : '收藏单集', onPressed: () => library.toggle(episode),
                  icon: Icon(saved ? Icons.bookmark : Icons.bookmark_outline, color: saved ? palette.tealDark : palette.muted)),
                ?action,
              ])
            else if (action != null) action!,
          ],
        ),
      ),
    );
  }
}

class AlbumRow extends StatelessWidget {
  const AlbumRow({
    super.key,
    required this.album,
    required this.onOpen,
    this.grid = false,
    this.favorited = false,
    this.onToggleFavorite,
  });

  final Album album;
  final VoidCallback onOpen;
  final bool grid;
  final bool favorited;
  final VoidCallback? onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    final subtitle = album.directorySubtitle.isNotEmpty
        ? album.directorySubtitle
        : (album.latestEpisode?.title ?? (album.description.isEmpty ? '暂无节目' : album.description));
    final toggle = onToggleFavorite;
    final heart = toggle == null
        ? null
        : FavoriteButton(favorited: favorited, name: album.name, onPressed: toggle);
    if (grid) {
      // 对齐 web `.album-results.is-grid .album-action` 的
      // `top: calc(100cqw + var(--space-3))`：心形贴封面底边再加 12px 间距。
      return LayoutBuilder(
        builder: (context, constraints) {
          final coverSide = constraints.maxWidth;
          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              ConstrainedBox(
                // Keep the full 48dp padded FavoriteButton target inside the card bounds.
                constraints: BoxConstraints(minHeight: coverSide + 12 + 48),
                child: InkWell(
                  onTap: onOpen,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AspectRatio(
                        aspectRatio: 1,
                        child: Artwork(src: album.imageUrl, darkSrc: album.imageUrlDark, radius: 8),
                      ),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.only(right: 48),
                        child: Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                      ),
                      const SizedBox(height: 4),
                      Padding(
                        padding: const EdgeInsets.only(right: 48),
                        child: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: palette.muted, fontSize: 13)),
                      ),
                    ],
                  ),
                ),
              ),
              if (heart != null) Positioned(right: 0, top: coverSide + 12, child: heart),
            ],
          );
        },
      );
    }
    return Container(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: palette.line))),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    Artwork(src: album.imageUrl, darkSrc: album.imageUrlDark, width: 68, height: 68),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: palette.muted, fontSize: 13)),
                        ],
                      ),
                    ),
                    if (onToggleFavorite == null) Icon(Icons.chevron_right, color: palette.muted),
                  ],
                ),
              ),
            ),
          ),
          ?heart,
        ],
      ),
    );
  }
}

class SearchField extends StatefulWidget {
  const SearchField({
    super.key,
    required this.value,
    required this.onChanged,
    this.onSubmitted,
    this.hint = '搜索专辑',
    this.autofocus = true,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onSubmitted;
  final String hint;
  final bool autofocus;

  @override
  State<SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<SearchField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
  }

  @override
  void didUpdateWidget(SearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    return Container(
      constraints: const BoxConstraints(minHeight: kMinTouchTarget),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: palette.surfaceSoft,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          Icon(Icons.search, size: 18, color: palette.mutedStrong),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _controller,
              onChanged: widget.onChanged,
              textInputAction: TextInputAction.search,
              autofocus: widget.autofocus,
              onSubmitted: (value) {
                widget.onSubmitted?.call(value);
                FocusManager.instance.primaryFocus?.unfocus();
              },
              decoration: InputDecoration(
                hintText: widget.hint,
                isDense: true,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(horizontal: 0, vertical: 12),
                constraints: const BoxConstraints(minHeight: 48),
                hintStyle: TextStyle(color: palette.muted),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SectionHeading extends StatelessWidget {
  const SectionHeading({super.key, required this.title, required this.count, this.titleColor});
  final String title;
  final int count;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(title, style: TextStyle(fontSize: 25, fontWeight: FontWeight.w600, height: 1.2, color: titleColor)),
          const SizedBox(width: 8),
          Text('$count', style: TextStyle(color: palette.muted, fontSize: 15)),
        ],
      ),
    );
  }
}

int artworkCacheWidth(BuildContext context, double? width) {
  final dpr = MediaQuery.devicePixelRatioOf(context);
  final logical = width ?? MediaQuery.sizeOf(context).width / 2;
  return (logical * dpr).round().clamp(64, 720);
}

/// Minimum touch target size (44dp) shared by interactive controls.
const double kMinTouchTarget = 44;

/// List pages keep the same bottom clearance as web:
/// `calc(max(10rem, mini-player-height) + max(0.75rem, safe-area-inset-bottom) + 0.5rem)`.
const double kListPageHorizontalPadding = 20;
const double kListPageTopPadding = 32;
const double kMiniPlayerReserveHeight = 160;
const double kMiniPlayerMinBottomGap = 12;
const double kMiniPlayerListGap = 8;

double miniPlayerBottomOffset(double bottomInset) => math.max(kMiniPlayerMinBottomGap, bottomInset);

double listBottomPadding(double bottomInset, {double miniPlayerHeight = 0, bool miniPlayerVisible = true}) {
  if (!miniPlayerVisible) return kListPageTopPadding + bottomInset;
  return math.max(kMiniPlayerReserveHeight, miniPlayerHeight) +
      miniPlayerBottomOffset(bottomInset) +
      kMiniPlayerListGap;
}

EdgeInsets listPagePadding(BuildContext context, {double miniPlayerHeight = 0, bool miniPlayerVisible = true}) {
  return EdgeInsets.fromLTRB(
    kListPageHorizontalPadding,
    kListPageTopPadding,
    kListPageHorizontalPadding,
    listBottomPadding(
      MediaQuery.paddingOf(context).bottom,
      miniPlayerHeight: miniPlayerHeight,
      miniPlayerVisible: miniPlayerVisible,
    ),
  );
}
