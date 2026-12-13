import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_design/liquid_design.dart'
    show LiquidGlassNavigationBar, LiquidGlassNavItem, LiquidGlassStyle;
import 'package:path/path.dart' as p;

import '../models/media_item.dart';
import '../services/download_manager.dart';
import '../services/importer.dart' show ImportResult;
import '../services/media_converter.dart';
import '../state/providers.dart';
import 'artwork.dart';
import 'converter_page.dart';
import 'download_page.dart';
import 'glass.dart';
import 'legal_page.dart';
import 'now_playing.dart';

sealed class _Row {}

class _HeaderRow extends _Row {
  _HeaderRow(this.title, this.count);
  final String title;
  final int count;
}

class _TrackRow extends _Row {
  _TrackRow(this.item, this.queueIndex);
  final MediaItem item;
  final int queueIndex;
}

class LibraryPage extends ConsumerWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sections = ref.watch(sectionsProvider);
    final sort = ref.watch(sortModeProvider);
    final kindTab = ref.watch(kindFilterProvider);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final s = ref.watch(stringsProvider);
    final hasCurrent =
        ref.watch(currentItemProvider.select((v) => v.value != null));

    return Rtl(child: Scaffold(
      body: GlassBackground(
        child: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              Column(
                children: [
                  const _Header(),
                  Expanded(
                    child: _TabSwitcher(
                      index: switch (kindTab) {
                        KindFilter.settings => 0,
                        KindFilter.converter => 1,
                        KindFilter.download => 2,
                        KindFilter.favorites => 3,
                        KindFilter.video => 4,
                        _ => 5,
                      },
                      child: kindTab == KindFilter.settings
                          ? const _SettingsBody()
                          : kindTab == KindFilter.download
                              ? const DownloadBody()
                              : kindTab == KindFilter.converter
                                  ? const ConverterBody()
                                  : kindTab == KindFilter.favorites
                                      ? const _FavoritesBody()
                                      : sort == SortMode.folder
                                          ? const _FolderBody(path: '')
                                          : sections.when(
                                              loading: () => const Center(
                                                  child:
                                                      CircularProgressIndicator()),
                                              error: (e, _) => Center(
                                                  child: Text(
                                                      '${s.t('حصل خطأ', 'Error')}: $e')),
                                              data: (data) =>
                                                  _SectionList(sections: data),
                                            ),
                    ),
                  ),
                ],
              ),
              if (!keyboardOpen) ...[
                const _BottomFade(height: 230),
                if (hasCurrent)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: MediaQuery.paddingOf(context).bottom + 88,
                    child: const MiniPlayer(),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: MediaQuery.paddingOf(context).bottom + 10,
                  child: const _NavBar(),
                ),
              ],
            ],
          ),
        ),
      ),
    ));
  }
}

/// بيقلّب بين صفحات التابات بانزلاق + fade، واتجاه الانزلاق حسب ترتيب التاب (واتجاه اللغة).
class _TabSwitcher extends StatefulWidget {
  const _TabSwitcher({required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  State<_TabSwitcher> createState() => _TabSwitcherState();
}

class _TabSwitcherState extends State<_TabSwitcher> {
  int _prev = 0;

  @override
  void didUpdateWidget(_TabSwitcher old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) _prev = old.index;
  }

  @override
  Widget build(BuildContext context) {
    // التابات ثابتة على الشاشة (الشمال 0..2 واليمين 3..5) فالاتجاه دايماً أفقي ثابت.
    final forward = widget.index >= _prev;
    final dir = forward ? 1.0 : -1.0;
    final current = ValueKey<int>(widget.index);

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 360),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) {
        final incoming = child.key == current;
        final slide = Tween<Offset>(
          begin: Offset(incoming ? dir * 0.35 : -dir * 0.35, 0),
          end: Offset.zero,
        ).animate(anim);
        return FadeTransition(
          opacity: anim,
          child: SlideTransition(position: slide, child: child),
        );
      },
      child: KeyedSubtree(
        key: current,
        child: RepaintBoundary(child: widget.child),
      ),
    );
  }
}

/// تدرّج أسود تحت القايمة عشان الصفوف تختفي بنعومة قبل الشريط العايم.
class _BottomFade extends StatelessWidget {
  const _BottomFade({required this.height});
  final double height;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: height,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                context.bg.withValues(alpha: 0),
                context.bg.withValues(alpha: 0.88),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// شريط التابات الزجاجي: التابات الأساسية (المفضلة · الفيديو · المزيكا)
/// + زرار دائري منسدل لفوق للتحميل والتحويل والإعدادات.
class _NavBar extends ConsumerStatefulWidget {
  const _NavBar();

  @override
  ConsumerState<_NavBar> createState() => _NavBarState();
}

class _NavBarState extends ConsumerState<_NavBar> {
  KindFilter? _pending;
  int _token = 0;
  int _lastMainIdx = 2;

  void _select(KindFilter target) {
    HapticFeedback.selectionClick();
    final my = ++_token;
    setState(() => _pending = target);
    Future.delayed(const Duration(milliseconds: 240), () {
      if (!mounted || my != _token) return;
      ref.read(kindFilterProvider.notifier).set(target);
      setState(() => _pending = null);
    });
  }

  Future<void> _openExtraMenu(
    BuildContext context,
    S s,
    KindFilter active,
    List<(IconData, String, KindFilter)> items,
  ) {
    final bottomPad = MediaQuery.paddingOf(context).bottom + 84;
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'extra_tabs',
      barrierColor: Colors.black38,
      transitionDuration: const Duration(milliseconds: 340),
      transitionBuilder: (ctx, anim, _, child) => child,
      pageBuilder: (ctx, animation, _) {
        final t = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutBack,
          reverseCurve: Curves.easeInCubic,
        );
        final fade = CurvedAnimation(
          parent: animation,
          curve: const Interval(0.25, 1.0, curve: Curves.easeOut),
          reverseCurve: const Interval(0.0, 0.6),
        );
        final sheetBg = ctx.isDark
            ? const Color(0xEB16161C)
            : const Color(0xF2F7F7FA);

        return Rtl(
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Padding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, bottomPad),
              child: AnimatedBuilder(
                animation: animation,
                builder: (context, child) {
                  final k = (0.18 + 0.82 * t.value).clamp(0.0, 1.06);
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: sheetBg,
                          borderRadius: BorderRadius.circular(28),
                          border: Border.all(
                            color: context.fgA(0.16),
                            width: 0.6,
                          ),
                        ),
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          widthFactor: k,
                          heightFactor: k,
                          child: Opacity(
                            opacity: fade.value,
                            child: SizedBox(width: 224, child: child),
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final item in items)
                          _MenuItem(
                            item.$2,
                            icon: item.$1,
                            checked: active == item.$3,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              _select(item.$3);
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final KindFilter current = ref.watch(kindFilterProvider);
    final KindFilter kind = _pending ?? current;
    final s = ref.watch(stringsProvider);

    final extraTabs = <(IconData, String, KindFilter)>[
      (Icons.download_rounded, s.t('التحميل', 'Download'), KindFilter.download),
      (Icons.transform_rounded, s.t('التحويل', 'Convert'), KindFilter.converter),
      (Icons.settings_rounded, s.t('الإعدادات', 'Settings'), KindFilter.settings),
    ];
    final mainTabs = <(IconData, String, KindFilter)>[
      (Icons.favorite_rounded, s.t('المفضلة', 'Favs'), KindFilter.favorites),
      (Icons.videocam_rounded, s.t('الفيديو', 'Videos'), KindFilter.video),
      (Icons.music_note_rounded, s.t('المزيكا', 'Music'), KindFilter.audio),
    ];

    final effective = kind == KindFilter.all ? KindFilter.audio : kind;
    final mainIdx = mainTabs.indexWhere((t) => t.$3 == effective);
    if (mainIdx >= 0) _lastMainIdx = mainIdx;
    final activeIdx = mainIdx >= 0 ? mainIdx : _lastMainIdx;
    final extraIdx = extraTabs.indexWhere((t) => t.$3 == effective);
    final extraActive = extraIdx >= 0;

    // الاتجاه دايماً LTR: زرار القائمة المنسدلة على الشمال، والتابات الأساسية على اليمين.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            GlassIconButton(
              icon: extraActive
                  ? extraTabs[extraIdx].$1
                  : Icons.apps_rounded,
              size: 66,
              iconSize: 26,
              tint: extraActive ? const Color(0xFF0A84FF) : null,
              onPressed: () => _openExtraMenu(context, s, effective, extraTabs),
            ),
            const SizedBox(width: 10),
            Expanded(
              // native: true يخلّي البار UITabBar حقيقي من iOS 26 (زي واتساب):
              // العدسة بتعكس الضوء وبتكسر شكل الأيقونات تحتها. على أي منصة
              // تانية بيرجع للبار المرسوم بـ Flutter. البار النيتيف بيضيف
              // مسافة الـ home indicator لطوله، وإحنا حاطينه فوقها أصلاً،
              // فبنشيلها من الـ MediaQuery هنا.
              child: MediaQuery.removeViewPadding(
                context: context,
                removeBottom: true,
                child: LiquidGlassNavigationBar(
                  native: true,
                  height: 66,
                  currentIndex: activeIdx,
                  activeColor: mainIdx < 0 ? context.fg54 : context.fg,
                  inactiveColor: context.fg54,
                  items: [
                    for (final t in mainTabs)
                      LiquidGlassNavItem(icon: Icon(t.$1), label: t.$2),
                  ],
                  onTap: (i) => _select(mainTabs[i].$3),
                  onReselect: (i) {
                    if (mainIdx < 0) _select(mainTabs[i].$3);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _Act {
  sortFolder,
  sortDate,
  sortName,
  kindAll,
  kindAudio,
  kindVideo,
  newFolder,
  customizeFolder,
  importFiles,
  importFolder,
  moveFiles,
  reorder,
  background,
  refresh,
}

TextStyle _sectionLabel(BuildContext c) => TextStyle(
  fontSize: 12,
  fontWeight: FontWeight.w700,
  color: c.fg54,
);

class _Header extends ConsumerWidget {
  const _Header();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sort = ref.watch(sortModeProvider);
    final kind = ref.watch(kindFilterProvider);
    final s = ref.watch(stringsProvider);
    if (kind == KindFilter.settings ||
        kind == KindFilter.download ||
        kind == KindFilter.converter) {
      final isDl = kind == KindFilter.download;
      final isConv = kind == KindFilter.converter;
      final count = isDl
          ? ref.watch(downloadsProvider).length
          : (isConv ? ref.watch(converterProvider).length : 0);
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 16, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isDl
                        ? s.t('التحميل', 'Downloads')
                        : (isConv
                            ? s.t('المحول', 'Converter')
                            : s.t('الإعدادات', 'Settings')),
                    style: const TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      height: 1.15,
                    ),
                  ),
                  if (isDl || isConv) ...[
                    const SizedBox(height: 2),
                    Text(
                      isDl
                          ? s.t('$count عملية تحميل', '$count downloads')
                          : s.t('$count عملية تحويل', '$count conversions'),
                      style: TextStyle(fontSize: 13, color: context.fg54),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }
    final isFav = kind == KindFilter.favorites;
    final count = isFav
        ? (ref.watch(favoriteItemsProvider).value?.length ?? 0)
        : (ref
                .watch(sectionsProvider)
                .value
                ?.fold<int>(0, (n, s) => n + s.items.length) ??
            0);

    final sortLabel = switch (sort) {
      SortMode.folder => s.t('فولدرات', 'Folders'),
      SortMode.date => s.t('التاريخ', 'Date'),
      SortMode.name => s.t('الاسم', 'Name'),
    };
    final kindLabel = switch (kind) {
      KindFilter.all => s.t('الكل', 'All'),
      KindFilter.audio => s.t('صوت', 'Audio'),
      KindFilter.video => s.t('فيديو', 'Video'),
      KindFilter.download => s.t('تحميل', 'Download'),
      KindFilter.converter => s.t('تحويل', 'Convert'),
      KindFilter.favorites => s.t('المفضلة', 'Favorites'),
      KindFilter.settings => s.t('الإعدادات', 'Settings'),
    };

    void onSelected(_Act a) {
      final lib = ref.read(libraryProvider.notifier);
      switch (a) {
        case _Act.sortFolder:
          ref.read(sortModeProvider.notifier).set(SortMode.folder);
        case _Act.sortDate:
          ref.read(sortModeProvider.notifier).set(SortMode.date);
        case _Act.sortName:
          ref.read(sortModeProvider.notifier).set(SortMode.name);
        case _Act.kindAll:
          ref.read(kindFilterProvider.notifier).set(KindFilter.all);
        case _Act.kindAudio:
          ref.read(kindFilterProvider.notifier).set(KindFilter.audio);
        case _Act.kindVideo:
          ref.read(kindFilterProvider.notifier).set(KindFilter.video);
        case _Act.newFolder:
          _createNewFolderDialog(context, ref, s);
        case _Act.customizeFolder:
          _openFolderCustomizeChooser(context, ref, s);
        case _Act.importFiles:
          _import(context, s, lib.importFiles);
        case _Act.importFolder:
          _import(context, s, lib.importFolder);
        case _Act.moveFiles:
          _openMultiMoveSheet(context, ref, s);
        case _Act.reorder:
          _openReorder(context, ref, '', '');
        case _Act.background:
          _openBackgroundPicker(context, ref, s);
        case _Act.refresh:
          lib.refresh();
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isFav ? s.t('المفضلة', 'Favorites') : s.t('المكتبة', 'Library'),
                  style: TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isFav
                      ? '${s.t('المفضلة', 'Favorites')} · ${s.t('$count ملف', '$count files')}'
                      : '$sortLabel · $kindLabel · ${s.t('$count ملف', '$count files')}',
                  style: TextStyle(fontSize: 13, color: context.fg54),
                ),
              ],
            ),
          ),
          if (!isFav) ...[
            GlassIconButton(
              icon: Icons.create_new_folder_rounded,
              size: 46,
              iconSize: 22,
              onPressed: () => _createNewFolderDialog(context, ref, s),
            ),
            const SizedBox(width: 8),
          ],
          GlassIconButton(
            icon: Icons.more_horiz_rounded,
            size: 46,
            onPressed: () => _showMenu(context, s, sort, kind, onSelected),
          ),
        ],
      ),
    );
  }
}

class _MenuLabel extends StatelessWidget {
  const _MenuLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
        child: Text(text, style: _sectionLabel(context)),
      );
}

class _MenuItem extends StatelessWidget {
  const _MenuItem(
    this.label, {
    required this.icon,
    this.checked = false,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        child: Material(
          color:
              checked ? context.fgA(0.14) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: 46,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Icon(icon, size: 21, color: context.fg),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        label,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (checked)
                      Icon(Icons.check_rounded, size: 20, color: context.fg),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

class _MenuDivider extends StatelessWidget {
  const _MenuDivider();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 7),
        child: Container(height: 0.5, color: context.fgA(0.22)),
      );
}

/// قايمة Liquid Glass: لوح زجاج واحد، عناصر بأيقونات، والمختار بيتظلّل بكبسولة.
Future<void> _showMenu(
  BuildContext context,
  S s,
  SortMode sort,
  KindFilter kind,
  void Function(_Act) onSelected,
) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'menu',
    barrierColor: Colors.black26,
    transitionDuration: const Duration(milliseconds: 420),
    // من غير transform على الزجاج: الحجم نفسه بيتفتح من زرار ⋯ (الأنيميشن جوّه pageBuilder)
    transitionBuilder: (ctx, anim, _, child) => child,
    pageBuilder: (ctx, animation, __) {
      final t = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutBack,
        reverseCurve: Curves.easeInCubic,
      );
      final fade = CurvedAnimation(
        parent: animation,
        curve: const Interval(0.3, 1.0, curve: Curves.easeOut),
        reverseCurve: const Interval(0.0, 0.6),
      );
      void pick(_Act a) {
        Navigator.of(ctx).pop();
        onSelected(a);
      }

      return Rtl(
        child: SafeArea(
          child: Align(
            alignment: AlignmentDirectional.topEnd,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 66, 16, 0),
              child: AnimatedBuilder(
                  animation: animation,
                  builder: (context, child) {
                    // المنيو بيتفتح من الزرار: العرض والطول بيكبروا (مش scale) بحركة فيها ارتداد خفيف
                    final k = (0.16 + 0.84 * t.value).clamp(0.0, 1.08);
                    return Glass(
                      radius: 32,
                      padding: EdgeInsets.zero,
                      child: Align(
                        alignment: AlignmentDirectional.topEnd,
                        widthFactor: k,
                        heightFactor: k,
                        child: Opacity(
                          opacity: fade.value,
                          child: SizedBox(width: 264, child: child),
                        ),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 6, 0, 10),
                    child: Material(
                    type: MaterialType.transparency,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _MenuLabel(s.t('الفرز', 'Sort')),
                        _MenuItem(s.t('بالفولدرات', 'By folder'),
                            icon: Icons.folder_rounded,
                            checked: sort == SortMode.folder,
                            onTap: () => pick(_Act.sortFolder)),
                        _MenuItem(s.t('بالتاريخ', 'By date'),
                            icon: Icons.calendar_today_rounded,
                            checked: sort == SortMode.date,
                            onTap: () => pick(_Act.sortDate)),
                        _MenuItem(s.t('بالاسم', 'By name'),
                            icon: Icons.sort_by_alpha_rounded,
                            checked: sort == SortMode.name,
                            onTap: () => pick(_Act.sortName)),
                        const _MenuDivider(),
                        _MenuItem(s.t('فولدر جديد', 'New folder'),
                            icon: Icons.create_new_folder_rounded,
                            onTap: () => pick(_Act.newFolder)),
                        _MenuItem(s.t('تخصيص أيقونة فولدر', 'Customize folder icon'),
                            icon: Icons.palette_rounded,
                            onTap: () => pick(_Act.customizeFolder)),
                        _MenuItem(s.t('استيراد ملفات', 'Import files'),
                            icon: Icons.audio_file_rounded,
                            onTap: () => pick(_Act.importFiles)),
                        _MenuItem(s.t('استيراد فولدر', 'Import folder'),
                            icon: Icons.drive_folder_upload_rounded,
                            onTap: () => pick(_Act.importFolder)),
                        _MenuItem(s.t('نقل ملفات لفولدر', 'Move files'),
                            icon: Icons.drive_file_move_rounded,
                            onTap: () => pick(_Act.moveFiles)),
                        _MenuItem(s.t('ترتيب يدوي', 'Arrange manually'),
                            icon: Icons.swap_vert_rounded,
                            onTap: () => pick(_Act.reorder)),
                        _MenuItem(s.t('خلفية التطبيق', 'App background'),
                            icon: Icons.wallpaper_rounded,
                            onTap: () => pick(_Act.background)),
                        _MenuItem(s.t('تحديث', 'Refresh'),
                            icon: Icons.refresh_rounded,
                            onTap: () => pick(_Act.refresh)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

void _toast(ScaffoldMessengerState m, String text) {
  m.showSnackBar(SnackBar(
    behavior: SnackBarBehavior.floating,
    backgroundColor: Colors.transparent,
    elevation: 0,
    content: Glass(
      radius: 22,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Text(text, style: TextStyle(color: m.context.fg)),
    ),
  ));
}

/// بيوقّف حركة الخلفية وقت السكرول.
Widget _scrollWatch(WidgetRef ref, Widget child) {
  return NotificationListener<ScrollNotification>(
    onNotification: (n) {
      if (n is ScrollStartNotification) {
        ref.read(scrollingProvider.notifier).set(true);
      } else if (n is ScrollEndNotification) {
        ref.read(scrollingProvider.notifier).set(false);
      }
      return false;
    },
    child: child,
  );
}

Future<void> _import(
  BuildContext context,
  S s,
  Future<ImportResult> Function() action,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final r = await action();
    if (r.copied == 0 && r.skipped == 0) return; // اتلغى
    _toast(
      messenger,
      s.t('تم استيراد ${r.copied} ملف', 'Imported ${r.copied} files') +
          (r.skipped > 0
              ? s.t(' · اتخطّى ${r.skipped}', ' · skipped ${r.skipped}')
              : ''),
    );
  } catch (e) {
    _toast(messenger, '${s.t('فشل الاستيراد', 'Import failed')}: $e');
  }
}

Future<void> _createNewFolderDialog(
  BuildContext context,
  WidgetRef ref,
  S s, {
  String parent = '',
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final ctrl = TextEditingController();
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => Rtl(
      child: AlertDialog(
        title: Text(s.t('إنشاء فولدر جديد', 'New folder')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: s.t('مثلاً: عمرو دياب أو أفلام', 'e.g. Artist or Clips'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(s.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: Text(s.t('إنشاء', 'Create')),
          ),
        ],
      ),
    ),
  );
  ctrl.dispose();
  if (name == null || name.isEmpty) return;
  final created = await ref
      .read(libraryProvider.notifier)
      .createFolder(name, parent: parent);
  if (created != null) {
    _toast(
      messenger,
      s.t('تم إنشاء فولدر «$created»', 'Created folder "$created"'),
    );
  }
}

class _FolderEntry {
  const _FolderEntry(this.name, this.path, this.count);
  final String name;
  final String path;
  final int count;
}

Widget _emptyMessage(
  BuildContext context,
  S s, {
  bool insideFolder = false,
}) =>
    Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          insideFolder
              ? s.t(
                  'الفولدر ده فاضي لسه.\nدوس على + فوق عشان تضيف ملفات أو انقل إليه ملفات.',
                  'This folder is empty.\nTap + above to add files or move files here.',
                )
              : s.t(
                  'مفيش ملفات هنا.\nدوس على ⋯ فوق ← استيراد ملفات أو فولدر، أو أنشئ فولدر جديد.',
                  'No files here.\nTap ⋯ above → Import files or folder, or create a new folder.',
                ),
          textAlign: TextAlign.center,
          style: TextStyle(height: 1.7, color: context.fg70),
        ),
      ),
    );

/// محتوى فولدر: الفولدرات الفرعية الأول، وبعدها الأغاني اللي جواه مباشرة.
class _FolderBody extends ConsumerStatefulWidget {
  const _FolderBody({required this.path});
  final String path; // فاضي = الجذر

  @override
  ConsumerState<_FolderBody> createState() => _FolderBodyState();
}

class _FolderBodyState extends ConsumerState<_FolderBody> {
  final _ctrl = ScrollController();
  final _firstKey = GlobalKey();
  final _targetKey = GlobalKey();
  double _rowH = 72;
  bool _onScreen = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_checkVisible);
  }

  /// الصف الشغّال ظاهر بالكامل على الشاشة؟ (الزرار يختفي وقتها)
  void _checkVisible() {
    var vis = false;
    final ctx = _targetKey.currentContext;
    if (ctx != null && ctx.mounted) {
      final box = ctx.findRenderObject();
      final vp = Scrollable.maybeOf(ctx)?.context.findRenderObject();
      if (box is RenderBox &&
          box.hasSize &&
          vp is RenderBox &&
          vp.hasSize) {
        final top = box.localToGlobal(Offset.zero, ancestor: vp).dy;
        vis = top >= 0 && top + box.size.height <= vp.size.height;
      }
    }
    if (vis != _onScreen && mounted) setState(() => _onScreen = vis);
  }

  @override
  void dispose() {
    _ctrl.removeListener(_checkVisible);
    _ctrl.dispose();
    super.dispose();
  }

  void _measure() {
    final h = (_firstKey.currentContext ?? _targetKey.currentContext)
        ?.size
        ?.height;
    if (h != null && h > 20) _rowH = h;
  }

  /// يوصّل للصف الشغّال: يقفز بالتقدير لحد ما الصف يتبني، وبعدين يظبطه في النص.
  Future<void> _goTo(int index) async {
    for (var i = 0; i < 4; i++) {
      if (!mounted || !_ctrl.hasClients) return;
      if (_targetKey.currentContext != null) break;
      final est = (4 + _rowH * index)
          .clamp(0.0, _ctrl.position.maxScrollExtent)
          .toDouble();
      await _ctrl.animateTo(est,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeInOut);
      await WidgetsBinding.instance.endOfFrame;
    }
    final ctx = _targetKey.currentContext;
    if (ctx != null && ctx.mounted) {
      await Scrollable.ensureVisible(
        ctx,
        alignment: 0.4,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.path;
    final lib = ref.watch(libraryProvider);
    final diskFolders =
        ref.watch(libraryFoldersProvider).value ?? const <String>[];
    final folderIcons = ref.watch(folderIconsProvider);
    final order = ref.watch(manualOrderProvider);
    final kind = ref.watch(kindFilterProvider);
    final s = ref.watch(stringsProvider);
    final cur = ref.watch(currentItemProvider).value;

    return lib.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('${s.t('حصل خطأ', 'Error')}: $e')),
      data: (all) {
        final target = path.isEmpty ? const <String>[] : p.split(path);
        final folders = <String, _FolderEntry>{};
        final unsortedTracks = <MediaItem>[];
        final downloadTracks = <MediaItem>[];
        final allNonEmptyFolders = <String>{};

        for (final i in all) {
          if (i.folder.isNotEmpty) {
            allNonEmptyFolders.add(i.folder);
          }
          if (kind == KindFilter.audio && i.isVideo) continue;
          if (kind == KindFilter.video && !i.isVideo) continue;
          if (path.isEmpty && isDownloadsFolder(i.folder)) {
            downloadTracks.add(i);
            continue;
          }
          final parts = i.folder.isEmpty ? const <String>[] : p.split(i.folder);
          if (parts.length < target.length) continue;
          var inside = true;
          for (var k = 0; k < target.length; k++) {
            if (parts[k] != target[k]) {
              inside = false;
              break;
            }
          }
          if (!inside) continue;
          if (parts.length == target.length) {
            unsortedTracks.add(i);
          } else {
            final fp = p.joinAll(parts.sublist(0, target.length + 1));
            final old = folders[fp];
            folders[fp] =
                _FolderEntry(parts[target.length], fp, (old?.count ?? 0) + 1);
          }
        }

        // إظهار الفولدرات الفاضية (سواء اتعملت من تطبيق الملفات أو من جوه البرنامج)
        for (final df in diskFolders) {
          if (path.isEmpty && isDownloadsFolder(df)) continue;
          final parts = p.split(df);
          if (parts.length <= target.length) continue;
          var inside = true;
          for (var k = 0; k < target.length; k++) {
            if (parts[k] != target[k]) {
              inside = false;
              break;
            }
          }
          if (!inside) continue;
          final fp = p.joinAll(parts.sublist(0, target.length + 1));
          if (folders.containsKey(fp)) continue;
          final hasAnyMedia = allNonEmptyFolders.any(
            (nf) => nf == fp || nf.startsWith('$fp/') || nf.startsWith('$fp\\'),
          );
          if (!hasAnyMedia) {
            folders[fp] = _FolderEntry(parts[target.length], fp, 0);
          }
        }

        // الترتيب اليدوي (لو المستخدم رتّب الفولدر ده)، والباقي أبجدي
        final folderList =
            order.sortFolders(path, folders.values.toList(), (f) => f.name);
        downloadTracks.sort((a, b) => naturalCompare(a.name, b.name));
        final tracks =
            order.sortFiles(path, unsortedTracks, (t) => p.basename(t.path));

        if (folderList.isEmpty && downloadTracks.isEmpty && tracks.isEmpty) {
          return _emptyMessage(context, s, insideFolder: path.isNotEmpty);
        }

        final rows = <Object>[
          ...folderList,
          if (downloadTracks.isNotEmpty) ...[
            _HeaderRow(s.t('التحميلات', 'Downloads'), downloadTracks.length),
            for (var idx = 0; idx < downloadTracks.length; idx++)
              _TrackRow(downloadTracks[idx], idx),
          ],
          for (var idx = 0; idx < tracks.length; idx++) tracks[idx],
        ];

        // فهرس الصف اللي فيه الأغنية الشغّالة (الأغنية نفسها أو الفولدر اللي فيه)
        var targetIndex = -1;
        if (cur != null) {
          if (path.isEmpty && isDownloadsFolder(cur.folder)) {
            final di = downloadTracks.indexWhere((t) => t.path == cur.path);
            if (di >= 0) targetIndex = folderList.length + 1 + di;
          } else {
            final ti = tracks.indexWhere((t) => t.path == cur.path);
            if (ti >= 0) {
              final dlOffset =
                  downloadTracks.isEmpty ? 0 : 1 + downloadTracks.length;
              targetIndex = folderList.length + dlOffset + ti;
            } else {
              final cp = cur.folder.isEmpty
                  ? const <String>[]
                  : p.split(cur.folder);
              if (cp.length > target.length) {
                var inside = true;
                for (var k = 0; k < target.length; k++) {
                  if (cp[k] != target[k]) {
                    inside = false;
                    break;
                  }
                }
                if (inside) {
                  final fp = p.joinAll(cp.sublist(0, target.length + 1));
                  targetIndex = folderList.indexWhere((f) => f.path == fp);
                }
              }
            }
          }
        }

        WidgetsBinding.instance.addPostFrameCallback((_) {
          _measure();
          _checkVisible();
        });

        Widget keyed(int index, Widget child) {
          if (index == targetIndex) {
            return KeyedSubtree(key: _targetKey, child: child);
          }
          if (index == 0) return KeyedSubtree(key: _firstKey, child: child);
          return child;
        }

        final list = _scrollWatch(ref, ListView.builder(
          controller: _ctrl,
          padding: EdgeInsets.fromLTRB(
            0,
            4,
            0,
            200 + MediaQuery.paddingOf(context).bottom,
          ),
          itemCount: rows.length,
          itemBuilder: (context, index) {
            final row = rows[index];
            if (row is _FolderEntry) {
              return keyed(
                index,
                _FolderTile(
                  entry: row,
                  style: folderIcons.styleFor(row.path),
                  imagePath: folderIcons.imagePathFor(row.path),
                  subtitle: row.count == 0
                      ? s.t('فولدر فارغ', 'Empty folder')
                      : s.t('${row.count} ملف', '${row.count} files'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => FolderPage(path: row.path, title: row.name),
                    ),
                  ),
                  onLongPress: () =>
                      _showFolderActions(context, ref, s, row),
                ),
              );
            }
            if (row is _HeaderRow) {
              return keyed(
                index,
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
                  child: Row(
                    children: [
                      const Icon(Icons.download_rounded,
                          size: 18, color: Color(0xFF64B5FF)),
                      const SizedBox(width: 8),
                      Text(
                        '${row.title}  ·  ${row.count}',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: context.fg70,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }
            if (row is _TrackRow) {
              return keyed(
                index,
                _TrackTile(
                  key: ValueKey(row.item.path),
                  item: row.item,
                  onTap: () async {
                    await ref
                        .read(playerProvider)
                        .playQueue(downloadTracks, row.queueIndex);
                    if (row.item.isVideo && context.mounted) {
                      openFullPlayer(context);
                    }
                  },
                ),
              );
            }
            final item = row as MediaItem;
            final t = tracks.indexOf(item);
            return keyed(
              index,
              _TrackTile(
                key: ValueKey(item.path),
                item: item,
                onTap: () async {
                  await ref.read(playerProvider).playQueue(tracks, t);
                  if (item.isVideo && context.mounted) openFullPlayer(context);
                },
              ),
            );
          },
        ));

        if (targetIndex < 0) return list;

        return Stack(
          children: [
            list,
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.paddingOf(context).bottom + 96,
              child: Center(
                child: IgnorePointer(
                  ignoring: _onScreen,
                  child: AnimatedOpacity(
                    opacity: _onScreen ? 0 : 1,
                    duration: const Duration(milliseconds: 200),
                    child: GlassIconButton(
                  icon: Icons.near_me_rounded,
                  size: 46,
                  iconSize: 22,
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    _goTo(targetIndex);
                  },
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class FolderPage extends ConsumerWidget {
  const FolderPage({super.key, required this.path, required this.title});
  final String path;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasCurrent =
        ref.watch(currentItemProvider.select((v) => v.value != null));
    final s = ref.watch(stringsProvider);

    return Rtl(child: Scaffold(
      body: GlassBackground(
        child: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                    child: Row(
                      textDirection: TextDirection.ltr,
                      children: [
                        GlassIconButton(
                          icon: Icons.chevron_left_rounded,
                          size: 46,
                          iconSize: 30,
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                        const Spacer(),
                        GlassIconButton(
                          icon: Icons.swap_vert_rounded,
                          size: 46,
                          iconSize: 22,
                          onPressed: () =>
                              _openReorder(context, ref, path, title),
                        ),
                        const SizedBox(width: 8),
                        GlassIconButton(
                          icon: Icons.create_new_folder_rounded,
                          size: 46,
                          iconSize: 22,
                          onPressed: () =>
                              _createNewFolderDialog(context, ref, s, parent: path),
                        ),
                        const SizedBox(width: 8),
                        GlassIconButton(
                          icon: Icons.drive_file_move_rounded,
                          size: 46,
                          iconSize: 22,
                          onPressed: () => _openMultiMoveSheet(
                            context,
                            ref,
                            s,
                            folderFilter: path,
                          ),
                        ),
                        const SizedBox(width: 8),
                        // إضافة ملفات جوّه الفولدر ده بالذات
                        GlassIconButton(
                          icon: Icons.add_rounded,
                          size: 46,
                          iconSize: 26,
                          onPressed: () => _import(
                            context,
                            s,
                            () => ref
                                .read(libraryProvider.notifier)
                                .importFilesInto(path),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // العنوان الكبير تحت الزراير (زي iOS) عشان ياخد العرض كله
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                        ),
                      ),
                    ),
                  ),
                  Expanded(child: _FolderBody(path: path)),
                ],
              ),
              const _BottomFade(height: 150),
              if (hasCurrent)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: MediaQuery.paddingOf(context).bottom + 8,
                  child: const MiniPlayer(),
                ),
            ],
          ),
        ),
      ),
    ));
  }
}

/// صف مسطّح بأسلوب iOS: من غير كروت، فاصل رفيع، وتظليل خفيف للصف الشغّال.
class _FlatRow extends StatelessWidget {
  const _FlatRow({
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.active = false,
  });
  final Widget child;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Material(
            color: active
                ? context.fgA(0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              onLongPress: onLongPress,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: child,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 88, end: 20),
          child: Container(height: 0.5, color: context.fgA(0.08)),
        ),
      ],
    );
  }
}

const _kFolderColors = <int>[
  0xFF3A6BFF,
  0xFF5E5CE6,
  0xFFBF5AF2,
  0xFFFF375F,
  0xFFFF9F0A,
  0xFF30D158,
  0xFF32ADE6,
  0xFF636366,
];

const _kFolderIcons = <(String, IconData)>[
  ('folder', Icons.folder_rounded),
  ('music', Icons.music_note_rounded),
  ('album', Icons.album_rounded),
  ('headphones', Icons.headphones_rounded),
  ('mic', Icons.mic_rounded),
  ('piano', Icons.piano_rounded),
  ('eq', Icons.graphic_eq_rounded),
  ('podcasts', Icons.podcasts_rounded),
  ('star', Icons.star_rounded),
  ('heart', Icons.favorite_rounded),
  ('fire', Icons.local_fire_department_rounded),
  ('bolt', Icons.bolt_rounded),
  ('night', Icons.nightlight_round),
  ('sun', Icons.wb_sunny_rounded),
  ('sparkles', Icons.auto_awesome_rounded),
  ('video', Icons.videocam_rounded),
  ('movie', Icons.movie_rounded),
  ('car', Icons.directions_car_rounded),
  ('game', Icons.sports_esports_rounded),
  ('diamond', Icons.diamond_rounded),
];

IconData _folderIconData(String? id) {
  for (final e in _kFolderIcons) {
    if (e.$1 == id) return e.$2;
  }
  return Icons.folder_rounded;
}

class _FolderAvatar extends StatelessWidget {
  const _FolderAvatar({
    this.style,
    this.imagePath,
    this.size = 56,
    this.radius = 13,
  });

  final FolderIconStyle? style;
  final String? imagePath;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    if (imagePath != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Image.file(
          File(imagePath!),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _presetBox(),
        ),
      );
    }
    return _presetBox();
  }

  Widget _presetBox() {
    final baseColor = Color(style?.colorHex ?? _kFolderColors.first);
    final endColor = Color.lerp(baseColor, Colors.black, 0.52) ?? baseColor;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [baseColor, endColor],
        ),
      ),
      child: Icon(
        _folderIconData(style?.iconId),
        color: Colors.white,
        size: size * 0.5,
      ),
    );
  }
}

Future<void> _openFolderCustomizeChooser(
  BuildContext context,
  WidgetRef ref,
  S s,
) async {
  final allFolders = await listLibraryFolders();
  final folders = [
    for (final f in allFolders)
      if (!isDownloadsFolder(f)) f,
  ];
  if (!context.mounted) return;
  if (folders.isEmpty) {
    _toast(
      ScaffoldMessenger.of(context),
      s.t('لا توجد فولدرات حالياً', 'No folders yet'),
    );
    return;
  }
  final chosen = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    isScrollControlled: true,
    builder: (ctx) => Consumer(
      builder: (ctx, modalRef, _) {
        final iconsState = modalRef.watch(folderIconsProvider);
        return Rtl(
          child: GlassSheet(
            radius: 28,
            child: SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.65,
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 12),
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: ctx.fg38,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                        child: Text(
                          s.t('اختر فولدر لتخصيصه', 'Choose a folder'),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Flexible(
                        child: ListView.builder(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                          itemCount: folders.length,
                          itemBuilder: (_, i) {
                            final f = folders[i];
                            return ListTile(
                              leading: _FolderAvatar(
                                style: iconsState.styleFor(f),
                                imagePath: iconsState.imagePathFor(f),
                                size: 42,
                                radius: 10,
                              ),
                              title: Text(
                                f,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              onTap: () => Navigator.of(ctx).pop(f),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
  if (!context.mounted || chosen == null) return;
  await _openFolderIconPicker(
    context,
    ref,
    s,
    _FolderEntry(p.basename(chosen), chosen, 0),
  );
}

Future<void> _openFolderIconPicker(
  BuildContext context,
  WidgetRef ref,
  S s,
  _FolderEntry entry,
) async {
  Future<void> pickCustomImage(FileType type, {List<String>? exts}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: type,
        allowedExtensions: exts,
        allowMultiple: false,
      );
      final path = result?.files.singleOrNull?.path;
      if (path == null) return;
      final ok = await ref
          .read(folderIconsProvider.notifier)
          .setImage(entry.path, path);
      if (context.mounted && ok) {
        Navigator.of(context).pop();
        _toast(
          messenger,
          s.t('تم تعيين صورة الفولدر', 'Folder photo updated'),
        );
      }
    } catch (_) {
      _toast(messenger, s.t('تعذّر اختيار الصورة', 'Could not pick image'));
    }
  }

  Future<void> pickFromUrl(BuildContext sheetCtx) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await _downloadImageWithDialog(
      sheetCtx,
      s,
      title: s.t('صورة الفولدر من رابط', 'Folder photo from link'),
      run: (url) => ref
          .read(folderIconsProvider.notifier)
          .setImageFromUrl(entry.path, url),
    );
    if (ok && sheetCtx.mounted) {
      Navigator.of(sheetCtx).pop();
      _toast(messenger, s.t('تم تعيين صورة الفولدر', 'Folder photo updated'));
    }
  }

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    isScrollControlled: true,
    builder: (ctx) => Consumer(
      builder: (ctx, modalRef, _) {
        final iconsState = modalRef.watch(folderIconsProvider);
        final curStyle = iconsState.styleFor(entry.path);
        final curImage = iconsState.imagePathFor(entry.path);
        final selectedColor = curStyle?.colorHex ?? _kFolderColors.first;
        final selectedIcon = curStyle?.iconId ?? 'folder';
        final hasCustom = curStyle != null && !curStyle.isEmpty;

        return Rtl(
          child: GlassSheet(
            radius: 28,
            child: SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
                ),
                child: SingleChildScrollView(
                  child: Material(
                    type: MaterialType.transparency,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
                      child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: ctx.fg38,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          _FolderAvatar(
                            style: curStyle,
                            imagePath: curImage,
                            size: 56,
                            radius: 14,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  s.t(
                                    'اختر أيقونة ولون أو صورة مخصّصة',
                                    'Pick an icon & color or a custom photo',
                                  ),
                                  style:
                                      TextStyle(fontSize: 12, color: ctx.fg54),
                                ),
                              ],
                            ),
                          ),
                          if (hasCustom)
                            TextButton(
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                modalRef
                                    .read(folderIconsProvider.notifier)
                                    .removeFolder(entry.path);
                              },
                              child: Text(s.t('افتراضي', 'Reset')),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: () => pickCustomImage(FileType.image),
                              icon: const Icon(Icons.photo_library_rounded,
                                  size: 18),
                              label: Text(s.t('صورة من المعرض', 'From Photos')),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => pickCustomImage(
                                FileType.custom,
                                exts: const [
                                  'jpg',
                                  'jpeg',
                                  'png',
                                  'webp',
                                  'heic',
                                  'heif',
                                ],
                              ),
                              icon:
                                  const Icon(Icons.folder_open_rounded, size: 18),
                              label: Text(s.t('من الملفات', 'From Files')),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () => pickFromUrl(ctx),
                          icon: const Icon(Icons.link_rounded, size: 18),
                          label: Text(
                              s.t('صورة من رابط (أونلاين)', 'Photo from a link (online)')),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        s.t('لون الأيقونة', 'Color'),
                        style: _sectionLabel(ctx),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 36,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _kFolderColors.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 10),
                          itemBuilder: (_, i) {
                            final hex = _kFolderColors[i];
                            final active =
                                curImage == null && selectedColor == hex;
                            return GestureDetector(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                modalRef
                                    .read(folderIconsProvider.notifier)
                                    .setPreset(
                                      entry.path,
                                      iconId: selectedIcon,
                                      colorHex: hex,
                                    );
                              },
                              child: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Color(hex),
                                  border: Border.all(
                                    color: active
                                        ? Colors.white
                                        : Colors.transparent,
                                    width: 2.5,
                                  ),
                                ),
                                child: active
                                    ? const Icon(
                                        Icons.check_rounded,
                                        color: Colors.white,
                                        size: 18,
                                      )
                                    : null,
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        s.t('الأيقونة', 'Icon'),
                        style: _sectionLabel(ctx),
                      ),
                      const SizedBox(height: 10),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: _kFolderIcons.length,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 5,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 1,
                        ),
                        itemBuilder: (_, i) {
                          final (id, iconData) = _kFolderIcons[i];
                          final active = curImage == null && selectedIcon == id;
                          return GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              modalRef
                                  .read(folderIconsProvider.notifier)
                                  .setPreset(
                                    entry.path,
                                    iconId: id,
                                    colorHex: selectedColor,
                                  );
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                color: active
                                    ? Color(selectedColor)
                                        .withValues(alpha: 0.28)
                                    : ctx.fgA(0.07),
                                border: Border.all(
                                  color: active
                                      ? Color(selectedColor)
                                      : ctx.fgA(0.12),
                                  width: active ? 1.8 : 0.8,
                                ),
                              ),
                              child: Icon(
                                iconData,
                                size: 24,
                                color: active ? Colors.white : ctx.fg70,
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: Text(s.t('تم', 'Done')),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
      },
    ),
  );
}

Future<void> _showFolderActions(
  BuildContext context,
  WidgetRef ref,
  S s,
  _FolderEntry entry,
) async {
  final act = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (ctx) => Rtl(
      child: GlassSheet(
        radius: 28,
        child: SafeArea(
          top: false,
          child: Material(
            type: MaterialType.transparency,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: ctx.fg38,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ListTile(
                    leading: const Icon(Icons.palette_rounded),
                    title: Text(s.t(
                      'تغيير أيقونة أو صورة الفولدر',
                      'Change folder icon or photo',
                    )),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    onTap: () => Navigator.of(ctx).pop('icon'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.swap_vert_rounded),
                    title: Text(s.t('ترتيب المحتوى يدوياً', 'Arrange contents')),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    onTap: () => Navigator.of(ctx).pop('reorder'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.add_rounded),
                    title: Text(s.t('استيراد ملفات هنا', 'Import files here')),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    onTap: () => Navigator.of(ctx).pop('import'),
                  ),
                  if (entry.count == 0)
                    ListTile(
                      leading: const Icon(Icons.delete_rounded,
                          color: Color(0xFFFF453A)),
                      title: Text(
                        s.t('حذف الفولدر الفارغ', 'Delete empty folder'),
                        style: const TextStyle(color: Color(0xFFFF453A)),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      onTap: () => Navigator.of(ctx).pop('delete'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  if (!context.mounted || act == null) return;
  if (act == 'icon') {
    await _openFolderIconPicker(context, ref, s, entry);
  } else if (act == 'reorder') {
    _openReorder(context, ref, entry.path, entry.name);
  } else if (act == 'import') {
    await _import(
      context,
      s,
      () => ref.read(libraryProvider.notifier).importFilesInto(entry.path),
    );
  } else if (act == 'delete') {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await ref
        .read(libraryProvider.notifier)
        .deleteEmptyFolder(entry.path);
    if (ok) {
      _toast(
        messenger,
        s.t('تم حذف فولدر «${entry.name}»', 'Deleted folder "${entry.name}"'),
      );
    }
  }
}

class _FolderTile extends StatelessWidget {
  const _FolderTile({
    required this.entry,
    required this.subtitle,
    required this.onTap,
    this.onLongPress,
    this.style,
    this.imagePath,
  });
  final _FolderEntry entry;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final FolderIconStyle? style;
  final String? imagePath;

  @override
  Widget build(BuildContext context) {
    return _FlatRow(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Row(
        children: [
          _FolderAvatar(style: style, imagePath: imagePath),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 13, color: context.fg54),
                ),
              ],
            ),
          ),
          Icon(
            Directionality.of(context) == TextDirection.rtl
                ? Icons.chevron_left_rounded
                : Icons.chevron_right_rounded,
            color: context.fg38,
          ),
        ],
      ),
    );
  }
}

class _SectionList extends ConsumerWidget {
  const _SectionList({required this.sections});
  final List<MediaSection> sections;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    if (sections.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            s.t(
              'مفيش ملفات لسه.\nانقل ملفاتك من تطبيق «الملفات» ← على iPhone ← Shaghal '
                  'وبعدها اضغط تحديث. الفولدرات هتتحفظ زي ما هي.',
              'No files yet.\nMove your files from the Files app → On My iPhone → Shaghal, '
                  'then tap Refresh. Folders are kept as they are.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(height: 1.7, color: context.fg70),
          ),
        ),
      );
    }

    final rows = <_Row>[];
    final queue = <MediaItem>[];
    for (final s in sections) {
      rows.add(_HeaderRow(s.title, s.items.length));
      for (final i in s.items) {
        rows.add(_TrackRow(i, queue.length));
        queue.add(i);
      }
    }

    return _scrollWatch(ref, ListView.builder(
      padding: EdgeInsets.fromLTRB(
        0,
        4,
        0,
        200 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        return switch (row) {
          _HeaderRow() => Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
              child: Text(
                '${row.title}  ·  ${row.count}',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: context.fg70,
                ),
              ),
            ),
          _TrackRow() => _TrackTile(
              key: ValueKey(row.item.path),
              item: row.item,
              onTap: () async {
                final c = ref.read(playerProvider);
                await c.playQueue(queue, row.queueIndex);
                if (row.item.isVideo && context.mounted) {
                  openFullPlayer(context);
                }
              },
            ),
        };
      },
    ));
  }
}

Future<bool> _confirmDeleteDialog(BuildContext context, S s, MediaItem item) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (ctx) => Rtl(
      child: AlertDialog(
        title: Text(s.t('تأكيد الحذف', 'Confirm Delete')),
        content: Text(
          s.t(
            'هل أنت متأكد من حذف «${item.name}» نهائياً من الجهاز؟',
            'Are you sure you want to permanently delete "${item.name}" from your device?',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(s.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFFF453A),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(s.t('حذف', 'Delete')),
          ),
        ],
      ),
    ),
  );
  return res == true;
}

Future<void> _deleteItemConfirmed(
  BuildContext context,
  WidgetRef ref,
  S s,
  MediaItem item,
) async {
  final messenger = ScaffoldMessenger.of(context);
  await ref.read(libraryProvider.notifier).deleteItem(item);
  _toast(messenger, s.t('تم حذف ${item.name}', 'Deleted ${item.name}'));
}

Future<void> _moveItemsToFolder(
  BuildContext context,
  WidgetRef ref,
  S s,
  List<MediaItem> items,
) async {
  if (items.isEmpty) return;
  final currentFolders = {for (final i in items) i.folder};
  final singleCurrent = currentFolders.length == 1 ? currentFolders.first : null;
  final folders = await listLibraryFolders();
  if (!context.mounted) return;

  final dest = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (_) => _MoveFolderSheet(
      initialFolders: folders,
      currentFolder: singleCurrent,
      count: items.length,
    ),
  );
  if (dest == null || !context.mounted) return;

  final messenger = ScaffoldMessenger.of(context);
  final moved = await ref.read(libraryProvider.notifier).moveItems(items, dest);
  if (moved > 0) {
    final destLabel = dest.isEmpty
        ? s.t('المجلد الرئيسي', 'Main folder')
        : (dest == kDownloadsFolder ? s.t('التحميلات', 'Downloads') : dest);
    _toast(
      messenger,
      s.t('تم نقل $moved ملف إلى $destLabel', 'Moved $moved file(s) to $destLabel'),
    );
  }
}

Future<void> _openMultiMoveSheet(
  BuildContext context,
  WidgetRef ref,
  S s, {
  String? folderFilter,
}) async {
  final all = ref.read(libraryProvider).value ?? const <MediaItem>[];
  final kind = ref.read(kindFilterProvider);
  final candidates = all.where((i) {
    if (kind == KindFilter.audio && i.isVideo) return false;
    if (kind == KindFilter.video && !i.isVideo) return false;
    if (folderFilter != null && folderFilter.isNotEmpty) {
      return i.folder == folderFilter ||
          i.folder.startsWith('$folderFilter/') ||
          i.folder.startsWith('$folderFilter\\');
    }
    return true;
  }).toList()
    ..sort((a, b) => naturalCompare(a.name, b.name));

  if (candidates.isEmpty) {
    _toast(ScaffoldMessenger.of(context), s.t('مفيش ملفات متاحة للنقل', 'No files to move'));
    return;
  }

  final picked = await showModalBottomSheet<List<MediaItem>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (_) => _MultiSelectMoveSheet(items: candidates),
  );
  if (picked == null || picked.isEmpty || !context.mounted) return;
  await _moveItemsToFolder(context, ref, s, picked);
}

Future<void> _showTrackActions(
  BuildContext context,
  WidgetRef ref,
  S s,
  MediaItem item,
) async {
  final act = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (ctx) => Rtl(
      child: GlassSheet(
        radius: 28,
        child: SafeArea(
          top: false,
          child: Material(
            type: MaterialType.transparency,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: ctx.fg38,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  ListTile(
                    leading: const Icon(Icons.drive_file_move_rounded),
                    title: Text(s.t('نقل إلى فولدر آخر', 'Move to folder')),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    onTap: () => Navigator.of(ctx).pop('move'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.checklist_rounded),
                    title: Text(s.t('تحديد عدة ملفات ونقلها', 'Select multiple to move')),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    onTap: () => Navigator.of(ctx).pop('multi'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.delete_rounded, color: Color(0xFFFF453A)),
                    title: Text(
                      s.t('حذف الملف', 'Delete file'),
                      style: const TextStyle(color: Color(0xFFFF453A)),
                    ),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    onTap: () => Navigator.of(ctx).pop('delete'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  if (!context.mounted || act == null) return;
  if (act == 'move') {
    await _moveItemsToFolder(context, ref, s, [item]);
  } else if (act == 'multi') {
    await _openMultiMoveSheet(
      context,
      ref,
      s,
      folderFilter: item.folder.isEmpty ? null : item.folder,
    );
  } else if (act == 'delete') {
    final ok = await _confirmDeleteDialog(context, s, item);
    if (ok && context.mounted) {
      await _deleteItemConfirmed(context, ref, s, item);
    }
  }
}

class _MoveFolderSheet extends ConsumerStatefulWidget {
  const _MoveFolderSheet({
    required this.initialFolders,
    required this.currentFolder,
    required this.count,
  });

  final List<String> initialFolders;
  final String? currentFolder;
  final int count;

  @override
  ConsumerState<_MoveFolderSheet> createState() => _MoveFolderSheetState();
}

class _MoveFolderSheetState extends ConsumerState<_MoveFolderSheet> {
  late final List<String> _folders = [...widget.initialFolders];

  Future<void> _createFolder(S s) async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => Rtl(
        child: AlertDialog(
          title: Text(s.t('اسم الفولدر الجديد', 'New folder name')),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: InputDecoration(
              hintText: s.t('مثلاً: عمرو دياب أو أفلام', 'e.g. Artist or Clips'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.t('إلغاء', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: Text(s.t('إنشاء ونقل', 'Create & Move')),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    final clean = name.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '').trim();
    if (clean.isEmpty) return;
    final root = await libraryRootPath();
    await Directory(p.join(root, clean)).create(recursive: true);
    if (mounted) Navigator.of(context).pop(clean);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final options = <(String, String, IconData)>[
      ('', s.t('المجلد الرئيسي', 'Main folder'), Icons.home_rounded),
      (kDownloadsFolder, s.t('التحميلات', 'Downloads'), Icons.download_rounded),
      for (final f in _folders)
        if (f != kDownloadsFolder) (f, f, Icons.folder_rounded),
    ];

    return Rtl(
      child: DraggableScrollableSheet(
        initialChildSize: 0.65,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        builder: (ctx, scrollCtrl) => GlassSheet(
          radius: 30,
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: context.fg38,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          s.t(
                            'نقل ${widget.count} ملف إلى...',
                            'Move ${widget.count} file(s) to...',
                          ),
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => _createFolder(s),
                        icon: const Icon(Icons.create_new_folder_rounded, size: 18),
                        label: Text(s.t('فولدر جديد', 'New folder')),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    controller: scrollCtrl,
                    padding: EdgeInsets.fromLTRB(
                      12,
                      4,
                      12,
                      20 + MediaQuery.paddingOf(context).bottom,
                    ),
                    itemCount: options.length,
                    itemBuilder: (context, index) {
                      final opt = options[index];
                      final isCurrent = widget.currentFolder == opt.$1;
                      return ListTile(
                        leading: Icon(
                          opt.$3,
                          color: isCurrent ? context.fg38 : const Color(0xFF0A84FF),
                        ),
                        title: Text(
                          opt.$2,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: isCurrent ? context.fg54 : context.fg,
                          ),
                        ),
                        trailing: isCurrent
                            ? Text(
                                s.t('الحالي', 'Current'),
                                style: TextStyle(fontSize: 12, color: context.fg38),
                              )
                            : null,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        onTap: isCurrent
                            ? null
                            : () => Navigator.of(context).pop(opt.$1),
                      );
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
}

class _MultiSelectMoveSheet extends ConsumerStatefulWidget {
  const _MultiSelectMoveSheet({required this.items});
  final List<MediaItem> items;

  @override
  ConsumerState<_MultiSelectMoveSheet> createState() =>
      _MultiSelectMoveSheetState();
}

class _MultiSelectMoveSheetState extends ConsumerState<_MultiSelectMoveSheet> {
  final Set<String> _picked = {};
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final filtered = _query.trim().isEmpty
        ? widget.items
        : widget.items
            .where((i) =>
                i.name.toLowerCase().contains(_query.trim().toLowerCase()))
            .toList();

    return Rtl(
      child: DraggableScrollableSheet(
        initialChildSize: 0.8,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (ctx, scrollCtrl) => GlassSheet(
          radius: 30,
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: context.fg38,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          s.t(
                            'تحديد ملفات للنقل (${_picked.length})',
                            'Select files to move (${_picked.length})',
                          ),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            if (_picked.length == filtered.length) {
                              _picked.clear();
                            } else {
                              _picked.addAll(filtered.map((e) => e.path));
                            }
                          });
                        },
                        child: Text(_picked.length == filtered.length
                            ? s.t('إلغاء الكل', 'Clear')
                            : s.t('تحديد الكل', 'Select all')),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    onChanged: (v) => setState(() => _query = v),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: s.t('بحث...', 'Search...'),
                      prefixIcon: const Icon(Icons.search_rounded),
                      filled: true,
                      fillColor: context.fgA(0.06),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.builder(
                    controller: scrollCtrl,
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final item = filtered[index];
                      final checked = _picked.contains(item.path);
                      return CheckboxListTile(
                        value: checked,
                        onChanged: (_) => setState(() {
                          if (!checked) {
                            _picked.add(item.path);
                          } else {
                            _picked.remove(item.path);
                          }
                        }),
                        title: Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${item.ext} · ${item.folder.isEmpty ? s.t('الرئيسي', 'Main') : item.folder}',
                          style: TextStyle(fontSize: 12, color: context.fg54),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    8,
                    16,
                    14 + MediaQuery.paddingOf(context).bottom,
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _picked.isEmpty
                          ? null
                          : () {
                              final selected = widget.items
                                  .where((i) => _picked.contains(i.path))
                                  .toList();
                              Navigator.of(context).pop(selected);
                            },
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0A84FF),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      icon: const Icon(Icons.drive_file_move_rounded),
                      label: Text(
                        s.t('نقل (${_picked.length})', 'Move (${_picked.length})'),
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TrackTile extends ConsumerWidget {
  const _TrackTile({super.key, required this.item, required this.onTap});
  final MediaItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final active = ref.watch(
      currentItemProvider.select((v) => v.value?.path == item.path),
    );

    final fav = ref.watch(
      favoritesProvider.select((f) => f.contains(favKey(item))),
    );

    final deleteBg = Container(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 22),
      decoration: BoxDecoration(
        color: const Color(0xFFFF453A),
        borderRadius: BorderRadius.circular(16),
      ),
      alignment: Alignment.centerRight,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.delete_rounded, color: Colors.white),
          const SizedBox(width: 6),
          Text(
            s.t('حذف', 'Delete'),
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );

    return Dismissible(
      key: ValueKey('dismiss_${item.path}'),
      // السحب ناحية الشمال دايماً سواء التطبيق عربي أو إنجليزي
      direction: isRtl ? DismissDirection.startToEnd : DismissDirection.endToStart,
      background: deleteBg,
      secondaryBackground: deleteBg,
      confirmDismiss: (_) => _confirmDeleteDialog(context, s, item),
      onDismissed: (_) => _deleteItemConfirmed(context, ref, s, item),
      child: _FlatRow(
        active: active,
        onTap: onTap,
        onLongPress: () => _showTrackActions(context, ref, s, item),
        child: Row(
          children: [
            SizedBox(
              width: 56,
              height: 56,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Artwork(
                    path: item.path,
                    size: 56,
                    radius: 13,
                    isVideo: item.isVideo,
                  ),
                  if (active)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(13),
                        color: Colors.black54,
                      ),
                      child: const Icon(Icons.graphic_eq_rounded, color: Colors.white),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                      color: active ? const Color(0xFF64B5FF) : context.fg,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${item.ext.toUpperCase()} · ${formatSize(item.size)}',
                    style: TextStyle(fontSize: 13, color: context.fg54),
                  ),
                ],
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => ref.read(favoritesProvider.notifier).toggle(item),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(
                  fav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  size: 22,
                  color: fav ? const Color(0xFFFF2D55) : context.fg38,
                ),
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _showTrackActions(context, ref, s, item),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 2, 8),
                child: Icon(
                  Icons.more_vert_rounded,
                  size: 20,
                  color: context.fg38,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}


class _KindHeader {
  const _KindHeader(this.title, this.icon, this.count);
  final String title;
  final IconData icon;
  final int count;
}

/// تاب المفضلة: صوت ثم فيديو، وجوّه كل نوع الملفات متقسّمة بالفولدر (الفنان) ومترتبة بالاسم.
class _FavoritesBody extends ConsumerWidget {
  const _FavoritesBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fav = ref.watch(favoriteItemsProvider);
    final s = ref.watch(stringsProvider);

    return fav.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('${s.t('حصل خطأ', 'Error')}: $e')),
      data: (items) {
        if (items.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                s.t(
                  'لسه مفيش مفضّلات.\nدوس على القلب ♥ جنب أي أغنية أو فيديو، أو من شاشة التشغيل، وهتلاقيه هنا.',
                  'No favorites yet.\nTap the heart ♥ next to any track or video, or in the player, and it will show up here.',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(height: 1.7, color: context.fg70),
              ),
            ),
          );
        }

        final rows = <Object>[];
        final queue = <MediaItem>[];

        void addKind(String title, IconData icon, List<MediaItem> list) {
          if (list.isEmpty) return;
          rows.add(_KindHeader(title, icon, list.length));
          final groups = <String, List<MediaItem>>{};
          for (final i in list) {
            groups.putIfAbsent(i.folder, () => []).add(i);
          }
          final keys = groups.keys.toList()
            ..sort((a, b) => a.isEmpty
                ? (b.isEmpty ? 0 : -1)
                : (b.isEmpty ? 1 : naturalCompare(a, b)));
          for (final k in keys) {
            final g = groups[k]!
              ..sort((a, b) => naturalCompare(a.name, b.name));
            rows.add(_HeaderRow(
                k.isEmpty
                    ? s.t('المجلد الرئيسي', 'Main folder')
                    : (k == kDownloadsFolder
                        ? s.t('التحميلات', 'Downloads')
                        : k),
                g.length));
            for (final i in g) {
              rows.add(_TrackRow(i, queue.length));
              queue.add(i);
            }
          }
        }

        addKind(s.t('المزيكا', 'Music'), Icons.music_note_rounded,
            items.where((i) => !i.isVideo).toList());
        addKind(s.t('الفيديو', 'Videos'), Icons.videocam_rounded,
            items.where((i) => i.isVideo).toList());

        return ListView.builder(
          padding: EdgeInsets.fromLTRB(
            0,
            4,
            0,
            200 + MediaQuery.paddingOf(context).bottom,
          ),
          itemCount: rows.length,
          itemBuilder: (context, index) {
            final row = rows[index];
            if (row is _KindHeader) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 2),
                child: Row(
                  children: [
                    Icon(row.icon, size: 20, color: const Color(0xFF64B5FF)),
                    const SizedBox(width: 8),
                    Text(
                      '${row.title}  ·  ${row.count}',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              );
            }
            if (row is _HeaderRow) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                child: Text(
                  '${row.title}  ·  ${row.count}',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: context.fg70,
                  ),
                ),
              );
            }
            final t = row as _TrackRow;
            return _TrackTile(
              key: ValueKey(t.item.path),
              item: t.item,
              onTap: () async {
                await ref.read(playerProvider).playQueue(queue, t.queueIndex);
                if (t.item.isVideo && context.mounted) openFullPlayer(context);
              },
            );
          },
        );
      },
    );
  }
}


// ───────────────────────── الإعدادات ─────────────────────────

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Container(height: 0.5, color: context.fgA(0.10)),
        ));
      }
      rows.add(children[i]);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text(title, style: _sectionLabel(context)),
          ),
          Container(
            decoration: BoxDecoration(
              color: context.fgA(0.07),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: context.fgA(0.10), width: 0.5),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(children: rows),
          ),
        ],
      ),
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 52,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Icon(icon, size: 22, color: context.fg),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w500),
                  ),
                ),
                if (selected)
                  const Icon(Icons.check_rounded,
                      size: 22, color: Color(0xFF0A84FF)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 52,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Icon(icon, size: 22, color: context.fg),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w500),
                  ),
                ),
                Icon(Icons.chevron_right_rounded,
                    size: 22, color: context.fg54),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsBody extends ConsumerWidget {
  const _SettingsBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final lang = ref.watch(langProvider);
    final mode = ref.watch(themeModeProvider);
    final glass = ref.watch(glassStyleProvider);

    void setLang(AppLang l) {
      if (ref.read(langProvider) != l) ref.read(langProvider.notifier).toggle();
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        200 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        _SettingsGroup(
          title: s.t('اللغة', 'Language'),
          children: [
            _ChoiceRow(
              icon: Icons.translate_rounded,
              label: 'العربية',
              selected: lang == AppLang.ar,
              onTap: () => setLang(AppLang.ar),
            ),
            _ChoiceRow(
              icon: Icons.language_rounded,
              label: 'English',
              selected: lang == AppLang.en,
              onTap: () => setLang(AppLang.en),
            ),
          ],
        ),
        _SettingsGroup(
          title: s.t('المظهر', 'Appearance'),
          children: [
            _ChoiceRow(
              icon: Icons.dark_mode_rounded,
              label: s.t('داكن', 'Dark'),
              selected: mode == ThemeMode.dark,
              onTap: () =>
                  ref.read(themeModeProvider.notifier).set(ThemeMode.dark),
            ),
            _ChoiceRow(
              icon: Icons.light_mode_rounded,
              label: s.t('فاتح', 'Light'),
              selected: mode == ThemeMode.light,
              onTap: () =>
                  ref.read(themeModeProvider.notifier).set(ThemeMode.light),
            ),
            _ChoiceRow(
              icon: Icons.brightness_auto_rounded,
              label: s.t('زي النظام', 'System'),
              selected: mode == ThemeMode.system,
              onTap: () =>
                  ref.read(themeModeProvider.notifier).set(ThemeMode.system),
            ),
          ],
        ),
        _SettingsGroup(
          title: s.t('الخلفية', 'Background'),
          children: [
            _NavRow(
              icon: Icons.wallpaper_rounded,
              label: s.t('خلفية التطبيق و Wallpaper', 'App background & wallpaper'),
              onTap: () => _openBackgroundPicker(context, ref, s),
            ),
          ],
        ),
        _SettingsGroup(
          title: s.t('الزجاج', 'Glass'),
          children: [
            _ChoiceRow(
              icon: Icons.blur_on_rounded,
              label: s.t('شفاف', 'Clear'),
              selected: glass == LiquidGlassStyle.clear,
              onTap: () => ref
                  .read(glassStyleProvider.notifier)
                  .set(LiquidGlassStyle.clear),
            ),
            _ChoiceRow(
              icon: Icons.blur_linear_rounded,
              label: s.t('عادي', 'Regular'),
              selected: glass == LiquidGlassStyle.regular,
              onTap: () => ref
                  .read(glassStyleProvider.notifier)
                  .set(LiquidGlassStyle.regular),
            ),
          ],
        ),
        _SettingsGroup(
          title: s.t('التحميل', 'Downloader'),
          children: [
            _NavRow(
              icon: Icons.cloud_download_outlined,
              label: s.t('سيرفر استخراج خارجي (اختياري)', 'Extractor API (Optional)'),
              onTap: () async {
                final cur = ref.read(customApiUrlProvider);
                final ctrl = TextEditingController(text: cur);
                final saved = await showDialog<String>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text(s.t('رابط سيرفر الاستخراج', 'Extractor API URL')),
                    content: TextField(
                      controller: ctrl,
                      keyboardType: TextInputType.url,
                      decoration: InputDecoration(
                        hintText: 'https://your-cobalt-or-ytdlp-api.example',
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(s.t('إلغاء', 'Cancel')),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
                        child: Text(s.t('حفظ', 'Save')),
                      ),
                    ],
                  ),
                );
                if (saved != null) {
                  await ref.read(customApiUrlProvider.notifier).set(saved);
                }
                ctrl.dispose();
              },
            ),
          ],
        ),
        _SettingsGroup(
          title: s.t('حول', 'About'),
          children: [
            _NavRow(
              icon: Icons.description_outlined,
              label: s.t('شروط الخدمة', 'Terms of Service'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const TermsPage()),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ───────────────────────── الترتيب اليدوي ─────────────────────────

/// يفتح صفحة ترتيب محتوى فولدر ('' = المكتبة الرئيسية).
void _openReorder(BuildContext context, WidgetRef ref, String path, String title) {
  // الترتيب اليدوي بيظهر في عرض الفولدرات
  ref.read(sortModeProvider.notifier).set(SortMode.folder);
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => FolderReorderPage(path: path, title: title),
    ),
  );
}

/// صفحة بتسمح بسحب الفولدرات والملفات لترتيبهم يدوياً.
/// الترتيب بيتحفظ فوراً وبيتطبّق على عرض الفولدر وعلى ترتيب التشغيل.
class FolderReorderPage extends ConsumerWidget {
  const FolderReorderPage({super.key, required this.path, required this.title});
  final String path;
  final String title;

  bool _isUnder(List<String> parts, List<String> target) {
    if (parts.length < target.length) return false;
    for (var k = 0; k < target.length; k++) {
      if (parts[k] != target[k]) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final all = ref.watch(libraryProvider).value ?? const <MediaItem>[];
    final diskFolders =
        ref.watch(libraryFoldersProvider).value ?? const <String>[];
    final kind = ref.watch(kindFilterProvider);
    final order = ref.watch(manualOrderProvider);
    final icons = ref.watch(folderIconsProvider);

    final target = path.isEmpty ? const <String>[] : p.split(path);
    final folderPaths = <String>{};
    final tracks = <MediaItem>[];

    for (final i in all) {
      if (path.isEmpty && isDownloadsFolder(i.folder)) continue;
      final parts = i.folder.isEmpty ? const <String>[] : p.split(i.folder);
      if (!_isUnder(parts, target)) continue;
      if (parts.length == target.length) {
        if (kind == KindFilter.audio && i.isVideo) continue;
        if (kind == KindFilter.video && !i.isVideo) continue;
        tracks.add(i);
      } else {
        final matchesKind = kind == KindFilter.audio
            ? !i.isVideo
            : (kind == KindFilter.video ? i.isVideo : true);
        if (matchesKind) {
          folderPaths.add(p.joinAll(parts.sublist(0, target.length + 1)));
        }
      }
    }
    // الفولدرات الفاضية كمان
    for (final df in diskFolders) {
      if (path.isEmpty && isDownloadsFolder(df)) continue;
      final parts = p.split(df);
      if (parts.length <= target.length || !_isUnder(parts, target)) continue;
      final fp = p.joinAll(parts.sublist(0, target.length + 1));
      final hasMedia = all.any((i) =>
          i.folder == fp ||
          i.folder.startsWith('$fp/') ||
          i.folder.startsWith('$fp\\'));
      if (!hasMedia) folderPaths.add(fp);
    }

    final folders =
        order.sortFolders(path, folderPaths.toList(), (f) => p.basename(f));
    final files = order.sortFiles(path, tracks, (t) => p.basename(t.path));

    Future<void> saveFolders(List<String> list) => ref
        .read(manualOrderProvider.notifier)
        .setOrder(path, folderNames: [for (final f in list) p.basename(f)]);
    Future<void> saveFiles(List<MediaItem> list) => ref
        .read(manualOrderProvider.notifier)
        .setOrder(path, fileNames: [for (final t in list) p.basename(t.path)]);

    List<T> moved<T>(List<T> list, int oldIndex, int newIndex) {
      final next = [...list];
      if (newIndex > oldIndex) newIndex -= 1;
      final x = next.removeAt(oldIndex);
      next.insert(newIndex, x);
      return next;
    }

    Widget proxy(Widget child, int index, Animation<double> anim) =>
        AnimatedBuilder(
          animation: anim,
          builder: (ctx, c) => Material(
            color: Colors.transparent,
            elevation: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: ctx.fgA(0.10 * Curves.easeOut.transform(anim.value)),
                borderRadius: BorderRadius.circular(16),
              ),
              child: c,
            ),
          ),
          child: child,
        );

    Widget row({
      required Key key,
      required int index,
      required Widget leading,
      required String name,
      String? subtitle,
    }) {
      return ReorderableDelayedDragStartListener(
        key: key,
        index: index,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: SizedBox(
            height: 64,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  leading,
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                        if (subtitle != null)
                          Text(
                            subtitle,
                            style: TextStyle(fontSize: 12, color: context.fg54),
                          ),
                      ],
                    ),
                  ),
                  ReorderableDragStartListener(
                    index: index,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Icon(Icons.drag_handle_rounded,
                          color: context.fg54, size: 26),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget label(String text) => SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
            child: Text(text, style: _sectionLabel(context)),
          ),
        );

    final title2 = path.isEmpty ? s.t('المكتبة', 'Library') : title;

    return Rtl(
      child: Scaffold(
        body: GlassBackground(
          child: SafeArea(
            bottom: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                  child: Row(
                    textDirection: TextDirection.ltr,
                    children: [
                      GlassIconButton(
                        icon: Icons.chevron_left_rounded,
                        size: 46,
                        iconSize: 30,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const Spacer(),
                      if (order.hasOrder(path))
                        TextButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            ref.read(manualOrderProvider.notifier).reset(path);
                          },
                          child: Text(s.t('رجّع أبجدي', 'Reset to A–Z')),
                        ),
                      const SizedBox(width: 8),
                      GlassIconButton(
                        icon: Icons.check_rounded,
                        size: 46,
                        iconSize: 24,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.t('ترتيب «$title2»', 'Arrange "$title2"'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          s.t('اسحب من ≡ أو دوس مطوّل على الصف وحرّكه',
                              'Drag the ≡ handle, or long-press a row and move it'),
                          style: TextStyle(fontSize: 13, color: context.fg54),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: folders.isEmpty && files.isEmpty
                      ? _emptyMessage(context, s, insideFolder: path.isNotEmpty)
                      : CustomScrollView(
                          slivers: [
                            if (folders.length > 1 ||
                                (folders.isNotEmpty && files.isNotEmpty))
                              label(s.t('الفولدرات', 'Folders')),
                            SliverReorderableList(
                              itemCount: folders.length,
                              proxyDecorator: proxy,
                              onReorder: (o, n) {
                                HapticFeedback.selectionClick();
                                saveFolders(moved(folders, o, n));
                              },
                              itemBuilder: (ctx, i) {
                                final f = folders[i];
                                return row(
                                  key: ValueKey('d:$f'),
                                  index: i,
                                  leading: _FolderAvatar(
                                    style: icons.styleFor(f),
                                    imagePath: icons.imagePathFor(f),
                                    size: 44,
                                    radius: 11,
                                  ),
                                  name: p.basename(f),
                                );
                              },
                            ),
                            if (files.isNotEmpty)
                              label(kind == KindFilter.video
                                  ? s.t('الفيديوهات', 'Videos')
                                  : (kind == KindFilter.audio
                                      ? s.t('الأغاني', 'Songs')
                                      : s.t('الملفات', 'Files'))),
                            SliverReorderableList(
                              itemCount: files.length,
                              proxyDecorator: proxy,
                              onReorder: (o, n) {
                                HapticFeedback.selectionClick();
                                saveFiles(moved(files, o, n));
                              },
                              itemBuilder: (ctx, i) {
                                final t = files[i];
                                return row(
                                  key: ValueKey('f:${t.path}'),
                                  index: i,
                                  leading: Artwork(
                                    path: t.path,
                                    size: 44,
                                    radius: 10,
                                    isVideo: t.isVideo,
                                  ),
                                  name: t.name,
                                  subtitle: t.ext,
                                );
                              },
                            ),
                            SliverToBoxAdapter(
                              child: SizedBox(
                                  height: 40 + MediaQuery.paddingOf(context).bottom),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── صورة من رابط ─────────────────────────

String _imageUrlError(S s, Object e) {
  final m = e.toString();
  if (m.contains('bad_url')) {
    return s.t('الرابط مش صحيح، لازم يبدأ بـ http أو https',
        'Invalid link. It must start with http or https');
  }
  if (m.contains('not_image')) {
    return s.t('الرابط ده مش لصورة. انسخ رابط الصورة نفسها (Copy Image Address)',
        "That link isn't an image. Copy the image's own address");
  }
  if (m.contains('too_large')) {
    return s.t('الصورة كبيرة جداً (أكتر من 25 ميجا)', 'Image is too large (over 25 MB)');
  }
  if (m.contains('HTTP ')) {
    return s.t('السيرفر رفض التحميل (${m.split('HTTP ').last.split(',').first})',
        'Server refused (${m.split('HTTP ').last.split(',').first})');
  }
  return s.t('تعذّر تحميل الصورة، اتأكد من النت والرابط',
      'Could not download the image. Check your connection and the link');
}

/// بيطلب رابط صورة، يحمّلها وهو بيعرض تحميل، ويرجّع true لو نجح.
Future<bool> _downloadImageWithDialog(
  BuildContext context,
  S s, {
  required String title,
  required Future<void> Function(String url) run,
}) async {
  final ctrl = TextEditingController();
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      var busy = false;
      String? error;
      return StatefulBuilder(
        builder: (ctx, setState) {
          Future<void> submit() async {
            final url = ctrl.text.trim();
            if (url.isEmpty || busy) return;
            setState(() {
              busy = true;
              error = null;
            });
            try {
              await run(url);
              if (ctx.mounted) Navigator.of(ctx).pop(true);
            } catch (e) {
              setState(() {
                busy = false;
                error = _imageUrlError(s, e);
              });
            }
          }

          return Rtl(
            child: AlertDialog(
              title: Text(title),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    enabled: !busy,
                    keyboardType: TextInputType.url,
                    textDirection: TextDirection.ltr,
                    autocorrect: false,
                    onSubmitted: (_) => submit(),
                    decoration: InputDecoration(
                      hintText: 'https://…/image.jpg',
                      suffixIcon: IconButton(
                        tooltip: s.t('لصق', 'Paste'),
                        icon: const Icon(Icons.content_paste_rounded),
                        onPressed: busy
                            ? null
                            : () async {
                                final d = await Clipboard.getData('text/plain');
                                final t = d?.text?.trim();
                                if (t != null && t.isNotEmpty) {
                                  ctrl.text = t;
                                }
                              },
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    s.t('الصورة بتتحمّل جوّه التطبيق بس، مش بتتحفظ في الصور.',
                        "The image is stored inside the app only, not in your Photos."),
                    style: TextStyle(fontSize: 12, color: ctx.fg54),
                  ),
                  if (busy) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                  ],
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Text(error!,
                        style: const TextStyle(
                            fontSize: 13, color: Color(0xFFFF453A))),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: busy ? null : () => Navigator.of(ctx).pop(false),
                  child: Text(s.t('إلغاء', 'Cancel')),
                ),
                FilledButton(
                  onPressed: busy ? null : submit,
                  child: Text(s.t('تحميل', 'Download')),
                ),
              ],
            ),
          );
        },
      );
    },
  );
  // بعد ما أنيميشن قفل الـ dialog يخلص
  Future.delayed(const Duration(milliseconds: 500), ctrl.dispose);
  return result ?? false;
}

// ───────────────────────── خلفية التطبيق ─────────────────────────

Future<void> _openBackgroundPicker(
  BuildContext context,
  WidgetRef ref,
  S s,
) async {
  final messenger = ScaffoldMessenger.of(context);

  Future<void> pickFile(FileType type, {List<String>? exts}) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: type,
        allowedExtensions: exts,
        allowMultiple: false,
      );
      final path = result?.files.singleOrNull?.path;
      if (path == null) return;
      final ok =
          await ref.read(appBackgroundProvider.notifier).setWallpaperFile(path);
      if (ok) _toast(messenger, s.t('تم تعيين الخلفية', 'Wallpaper set'));
    } catch (_) {
      _toast(messenger, s.t('تعذّر اختيار الصورة', 'Could not pick image'));
    }
  }

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    isScrollControlled: true,
    builder: (ctx) => Consumer(
      builder: (ctx, modalRef, _) {
        final bg = modalRef.watch(appBackgroundProvider);
        final wall = bg.wallpaperPath;
        final notifier = modalRef.read(appBackgroundProvider.notifier);

        Widget tile({
          required bool active,
          required Widget preview,
          required String label,
          required VoidCallback onTap,
        }) {
          return GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            child: Column(
              children: [
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: active
                            ? const Color(0xFF0A84FF)
                            : ctx.fgA(0.14),
                        width: active ? 2.5 : 0.8,
                      ),
                    ),
                    padding: const EdgeInsets.all(2),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(13),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          preview,
                          if (active)
                            const Align(
                              alignment: Alignment.bottomRight,
                              child: Padding(
                                padding: EdgeInsets.all(6),
                                child: Icon(Icons.check_circle_rounded,
                                    color: Color(0xFF0A84FF), size: 22),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? ctx.fg : ctx.fg70,
                  ),
                ),
              ],
            ),
          );
        }

        return Rtl(
          child: GlassSheet(
            radius: 28,
            child: SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.88,
                ),
                child: SingleChildScrollView(
                  child: Material(
                    type: MaterialType.transparency,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                            child: Container(
                              width: 40,
                              height: 4,
                              decoration: BoxDecoration(
                                color: ctx.fg38,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            s.t('خلفية التطبيق', 'App background'),
                            style: const TextStyle(
                                fontSize: 20, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 16),
                          Text(s.t('خلفيات جاهزة', 'Presets'),
                              style: _sectionLabel(ctx)),
                          const SizedBox(height: 10),
                          GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: kBgPresets.length,
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 4,
                              mainAxisSpacing: 12,
                              crossAxisSpacing: 10,
                              childAspectRatio: 0.52,
                            ),
                            itemBuilder: (_, i) {
                              final pr = kBgPresets[i];
                              return tile(
                                active: wall == null && bg.preset == pr.id,
                                preview: BackgroundLayer(preset: pr, preview: true),
                                label: s.t(pr.ar, pr.en),
                                onTap: () => notifier.setPreset(pr.id),
                              );
                            },
                          ),
                          const SizedBox(height: 20),
                          Text(s.t('Wallpaper (صورة من عندك)', 'Wallpaper (your own photo)'),
                              style: _sectionLabel(ctx)),
                          const SizedBox(height: 10),
                          if (wall != null) ...[
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 92,
                                  height: 170,
                                  child: tile(
                                    active: true,
                                    preview: BackgroundLayer(
                                      preset: bgPresetById(bg.preset),
                                      wallpaperPath: wall,
                                      dim: bg.dim,
                                      blur: bg.blur,
                                      preview: true,
                                    ),
                                    label: 'Wallpaper',
                                    onTap: () {},
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        s.t('التعتيم', 'Dim'),
                                        style: TextStyle(
                                            fontSize: 13, color: ctx.fg70),
                                      ),
                                      Slider(
                                        value: bg.dim,
                                        max: 0.85,
                                        onChanged: (v) =>
                                            notifier.setDim(v, persist: false),
                                        onChangeEnd: (v) => notifier.setDim(v),
                                      ),
                                      Text(
                                        s.t('الطمس (Blur)', 'Blur'),
                                        style: TextStyle(
                                            fontSize: 13, color: ctx.fg70),
                                      ),
                                      Slider(
                                        value: bg.blur,
                                        max: 30,
                                        onChanged: (v) =>
                                            notifier.setBlur(v, persist: false),
                                        onChangeEnd: (v) => notifier.setBlur(v),
                                      ),
                                      TextButton.icon(
                                        onPressed: () {
                                          HapticFeedback.selectionClick();
                                          notifier.removeWallpaper();
                                        },
                                        icon: const Icon(Icons.delete_outline_rounded,
                                            size: 18, color: Color(0xFFFF453A)),
                                        label: Text(
                                          s.t('شيل الـ Wallpaper', 'Remove wallpaper'),
                                          style: const TextStyle(
                                              color: Color(0xFFFF453A)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                          ],
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: () => pickFile(FileType.image),
                                  icon: const Icon(Icons.photo_library_rounded,
                                      size: 18),
                                  label: Text(s.t('من الصور', 'From Photos')),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () => pickFile(
                                    FileType.custom,
                                    exts: const [
                                      'jpg',
                                      'jpeg',
                                      'png',
                                      'webp',
                                      'heic',
                                      'heif',
                                    ],
                                  ),
                                  icon: const Icon(Icons.folder_open_rounded,
                                      size: 18),
                                  label: Text(s.t('من الملفات', 'From Files')),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final ok = await _downloadImageWithDialog(
                                  ctx,
                                  s,
                                  title: s.t('Wallpaper من رابط', 'Wallpaper from link'),
                                  run: (url) => ref
                                      .read(appBackgroundProvider.notifier)
                                      .setWallpaperUrl(url),
                                );
                                if (ok) {
                                  _toast(messenger,
                                      s.t('تم تعيين الخلفية', 'Wallpaper set'));
                                }
                              },
                              icon: const Icon(Icons.link_rounded, size: 18),
                              label: Text(s.t('من رابط (أونلاين)', 'From a link (online)')),
                            ),
                          ),
                          const SizedBox(height: 14),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton(
                              onPressed: () => Navigator.of(ctx).pop(),
                              child: Text(s.t('تم', 'Done')),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}
