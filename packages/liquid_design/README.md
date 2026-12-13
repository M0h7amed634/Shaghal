# liquid_design (vendored)

A copy of [liquid_design 0.4.3](https://pub.dev/packages/liquid_design) (MIT, see LICENSE),
patched for Shaghal:

- `LiquidGlassNavigationBar` takes an `action` item and `onAction` callback. On iOS 26 the
  native tab bar shows it as the separate round glass button beside the tab pill (a
  `UISearchTab` that never gets selected), so both share the system glass, height and
  bottom position. Elsewhere `actionFallback` is drawn beside the Flutter bar.
