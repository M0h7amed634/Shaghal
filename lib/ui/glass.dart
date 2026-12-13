import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_design/liquid_design.dart';

import '../state/providers.dart';

/// ألوان بتتبدّل تلقائياً بين الداكن والفاتح.
extension AppInk on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  Color get bg => isDark ? Colors.black : const Color(0xFFF2F2F7);
  Color get fg => isDark ? Colors.white : const Color(0xFF111114);
  Color fgA(double a) => fg.withValues(alpha: a);
  Color get fg70 => fgA(0.70);
  Color get fg54 => fgA(0.54);
  Color get fg38 => fgA(0.38);
  Color get fg24 => fgA(0.24);
}

/// إضاءة ملوّنة دايرية في مكان معيّن من الخلفية.
class BgGlow {
  const BgGlow(this.at, this.color, this.alpha, this.size);
  final Alignment at;
  final Color color;
  final double alpha;
  final double size;
}

/// خلفية جاهزة: لون أساسي + شوية إضاءات ملوّنة.
class BgPreset {
  const BgPreset({
    required this.id,
    required this.ar,
    required this.en,
    required this.glows,
    this.baseDark = Colors.black,
    this.baseLight = const Color(0xFFF2F2F7),
    this.showArt = true,
  });
  final String id;
  final String ar;
  final String en;
  final List<BgGlow> glows;
  final Color baseDark;
  final Color baseLight;

  /// غلاف الأغنية الشغّالة مطموس ورا كل حاجة.
  final bool showArt;
}

const kBgPresets = <BgPreset>[
  BgPreset(id: 'default', ar: 'الافتراضي', en: 'Default', glows: [
    BgGlow(Alignment(-0.9, -0.85), Color(0xFF6A4DFF), 0.42, 520),
    BgGlow(Alignment(1.0, -0.1), Color(0xFF0A84FF), 0.32, 480),
    BgGlow(Alignment(-0.6, 0.95), Color(0xFFFF3B8E), 0.26, 460),
  ]),
  BgPreset(id: 'aurora', ar: 'شفق', en: 'Aurora', baseDark: Color(0xFF02070A), glows: [
    BgGlow(Alignment(-1.0, -0.9), Color(0xFF00E5A0), 0.40, 560),
    BgGlow(Alignment(0.9, -0.4), Color(0xFF00B3FF), 0.30, 500),
    BgGlow(Alignment(0.2, 0.9), Color(0xFF8A4DFF), 0.30, 520),
  ]),
  BgPreset(id: 'sunset', ar: 'غروب', en: 'Sunset', baseDark: Color(0xFF0B0507), glows: [
    BgGlow(Alignment(0.9, -0.9), Color(0xFFFF8A00), 0.42, 540),
    BgGlow(Alignment(-0.9, -0.2), Color(0xFFFF2D6F), 0.34, 500),
    BgGlow(Alignment(0.3, 1.0), Color(0xFF7B2CFF), 0.30, 520),
  ]),
  BgPreset(id: 'ocean', ar: 'محيط', en: 'Ocean', baseDark: Color(0xFF01040C), glows: [
    BgGlow(Alignment(-0.8, -0.9), Color(0xFF0A84FF), 0.44, 560),
    BgGlow(Alignment(1.0, 0.2), Color(0xFF00D1FF), 0.28, 480),
    BgGlow(Alignment(-0.5, 1.0), Color(0xFF1B3DFF), 0.32, 520),
  ]),
  BgPreset(id: 'forest', ar: 'غابة', en: 'Forest', baseDark: Color(0xFF020804), glows: [
    BgGlow(Alignment(-0.9, -0.8), Color(0xFF30D158), 0.36, 520),
    BgGlow(Alignment(0.9, 0.1), Color(0xFF0E8F6E), 0.34, 500),
    BgGlow(Alignment(-0.3, 1.0), Color(0xFFB8E04A), 0.20, 460),
  ]),
  BgPreset(id: 'rose', ar: 'وردي', en: 'Rose', baseDark: Color(0xFF0A0306), glows: [
    BgGlow(Alignment(0.8, -0.9), Color(0xFFFF375F), 0.40, 540),
    BgGlow(Alignment(-1.0, 0.0), Color(0xFFFF6FD8), 0.30, 500),
    BgGlow(Alignment(0.4, 1.0), Color(0xFFFF9F7A), 0.24, 460),
  ]),
  BgPreset(id: 'gold', ar: 'ذهبي', en: 'Gold', baseDark: Color(0xFF080602), glows: [
    BgGlow(Alignment(-0.9, -0.9), Color(0xFFFFC23D), 0.36, 540),
    BgGlow(Alignment(1.0, 0.0), Color(0xFFFF8A1F), 0.26, 480),
    BgGlow(Alignment(-0.2, 1.0), Color(0xFF9C5B1A), 0.30, 500),
  ]),
  BgPreset(id: 'midnight', ar: 'منتصف الليل', en: 'Midnight', baseDark: Color(0xFF03030A), glows: [
    BgGlow(Alignment(0.0, -1.0), Color(0xFF3A3AFF), 0.30, 600),
    BgGlow(Alignment(0.0, 1.1), Color(0xFF14143C), 0.60, 640),
  ]),
  BgPreset(id: 'mono', ar: 'رمادي', en: 'Graphite', baseDark: Color(0xFF050505), glows: [
    BgGlow(Alignment(-0.9, -0.9), Color(0xFF8E8E93), 0.26, 540),
    BgGlow(Alignment(1.0, 0.6), Color(0xFF636366), 0.22, 500),
  ]),
  BgPreset(id: 'pure', ar: 'أسود صافي', en: 'Pure black', glows: [], showArt: false),
];

BgPreset bgPresetById(String id) =>
    kBgPresets.firstWhere((x) => x.id == id, orElse: () => kBgPresets.first);

/// رسم الخلفية لوحدها (من غير محتوى) — بيستخدمها التطبيق والمعاينة في الإعدادات.
class BackgroundLayer extends StatelessWidget {
  const BackgroundLayer({
    super.key,
    required this.preset,
    this.wallpaperPath,
    this.dim = 0.35,
    this.blur = 0,
    this.artPath,
    this.preview = false,
  });

  final BgPreset preset;
  final String? wallpaperPath;
  final double dim;
  final double blur;
  final String? artPath;

  /// معاينة صغيرة: بنقلّل الأحجام.
  final bool preview;

  @override
  Widget build(BuildContext context) {
    final dark = context.isDark;
    final k = dark ? 1.0 : 0.5; // الإضاءة أخف في الوضع الفاتح
    final scale = preview ? 0.32 : 1.0;

    if (wallpaperPath != null) {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final w = MediaQuery.sizeOf(context).width;
      Widget img = Image.file(
        File(wallpaperPath!),
        key: ValueKey(wallpaperPath),
        fit: BoxFit.cover,
        // بنفك الصورة بحجم الشاشة بس (مش بحجمها الأصلي) عشان الذاكرة
        cacheWidth: preview ? 300 : (w * dpr).round().clamp(400, 2400),
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => ColoredBox(color: context.bg),
      );
      if (blur > 0) {
        img = ImageFiltered(
          imageFilter: ImageFilter.blur(
            sigmaX: blur * scale,
            sigmaY: blur * scale,
            tileMode: TileMode.clamp,
          ),
          child: img,
        );
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: context.bg),
          img,
          if (dim > 0)
            ColoredBox(
              color: (dark ? Colors.black : Colors.white)
                  .withValues(alpha: dark ? dim : dim * 0.8),
            ),
        ],
      );
    }

    return ColoredBox(
      color: dark ? preset.baseDark : preset.baseLight,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // غلاف الأغنية الحالية: صورة صغيرة جداً متكبّرة = طمس رخيص من غير فلتر
          if (artPath != null && preset.showArt)
            Opacity(
              opacity: 0.38 * k,
              child: Image.file(
                File(artPath!),
                key: ValueKey(artPath),
                fit: BoxFit.cover,
                cacheWidth: 24,
                filterQuality: FilterQuality.high,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          for (final g in preset.glows)
            Align(
              alignment: g.at,
              child: Container(
                width: g.size * scale,
                height: g.size * scale,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      g.color.withValues(alpha: g.alpha * k),
                      g.color.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// خلفية التطبيق: preset جاهز أو wallpaper من اختيار المستخدم (من الإعدادات).
/// لو في أغنية شغالة وخلفية preset، غلافها بيظهر مطموس خلف كل حاجة.
/// عمداً مفيش حركة: الخلفية بتتـrasterize مرة واحدة (RepaintBoundary)
/// فالانتقال بين الصفحات والسكرول يفضلوا ناعمين، والزجاج لسه عنده حاجة يكسرها ويعكسها.
class GlassBackground extends ConsumerWidget {
  const GlassBackground({super.key, this.child});
  final Widget? child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bg = ref.watch(appBackgroundProvider);
    final wall = bg.wallpaperPath;
    final path = wall != null
        ? null
        : ref.watch(currentItemProvider.select((v) => v.value?.path));
    final art = path == null ? null : ref.watch(thumbProvider(path)).value;

    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: BackgroundLayer(
            preset: bgPresetById(bg.preset),
            wallpaperPath: wall,
            dim: bg.dim,
            blur: bg.blur,
            artPath: art,
          ),
        ),
        if (child != null) child!,
      ],
    );
  }
}

/// سطح Liquid Glass حقيقي: على iOS 26+ بيستخدم زجاج Apple النيتيف (UIGlassEffect)،
/// وعلى الأقدم/غيره بيرجع لـ blur عادي.
/// ملاحظة: متحطش Glass جوّه Glass تاني (زجاج على زجاج بيطلع وحش).
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = 28,
    this.padding = const EdgeInsets.all(12),
    this.blur = 28, // محفوظ للتوافق، النيتيف بيتحكم فيه النظام
    this.tint,
    this.interactive = false,
  });

  final Widget child;
  final bool interactive;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blur;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    return LiquidGlass(
      tintColor: tint,
      interactive: interactive,
      fallback: LiquidGlassFallback.frosted,
      fallbackBlurSigma: 22,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// زر دايري زجاجي (للاستخدام لوحده، مش جوّه Glass).
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.size = 48,
    this.iconSize = 24,
    this.tint,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    return LiquidGlass(
      tintColor: tint,
      interactive: true,
      fallback: LiquidGlassFallback.frosted,
      child: ClipOval(
        child: SizedBox(
          width: size,
          height: size,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onPressed == null
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    onPressed!();
                  },
            child: Center(child: Icon(icon,
                size: iconSize,
                color: tint != null ? Colors.white : context.fg)),
          ),
        ),
      ),
    );
  }
}


/// سطح زجاجي معتم للـ Bottom Sheets عشان المحتوى اللي ورا ما يظهرش ويشوش على القراءة.
class GlassSheet extends StatelessWidget {
  const GlassSheet({
    super.key,
    required this.child,
    this.radius = 30,
  });

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final bg = context.isDark
        ? const Color(0xEB141418)
        : const Color(0xF2F7F7FA);
    return ClipRRect(
      borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
            border: Border(
              top: BorderSide(color: context.fgA(0.16), width: 0.6),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// بيطبّق اتجاه اللغة الحالية على الصفحة (RTL للعربي، LTR للإنجليزي) من غير ما يقلب
/// اتجاه التنقل نفسه (عشان سحب الرجوع يفضل من حافة الشمال).
class Rtl extends ConsumerWidget {
  const Rtl({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ar = ref.watch(langProvider) == AppLang.ar;
    return Directionality(
      textDirection: ar ? TextDirection.rtl : TextDirection.ltr,
      child: child,
    );
  }
}
