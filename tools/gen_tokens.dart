// Generates design-token code for the Flutter app and the web reader from
// design/tokens.json.
//
//   dart run tools/gen_tokens.dart          # write outputs
//   dart run tools/gen_tokens.dart --check  # exit 1 if outputs are stale (CI)
//
// No package dependencies, so it runs with a bare Dart SDK.
import 'dart:convert';
import 'dart:io';

final _root = File.fromUri(Platform.script).parent.parent.path;
const _tokensPath = 'design/tokens.json';
const _dartOut = 'app/lib/theme/tokens.g.dart';
const _cssOut = 'web/src/styles/tokens.css';
const _tsOut = 'web/src/styles/tokens.ts';

void main(List<String> args) {
  final check = args.contains('--check');
  final tokens = jsonDecode(File('$_root/$_tokensPath').readAsStringSync())
      as Map<String, dynamic>;

  final outputs = {
    _dartOut: _genDart(tokens),
    _cssOut: _genCss(tokens),
    _tsOut: _genTs(tokens),
  };

  var stale = false;
  for (final MapEntry(key: path, value: content) in outputs.entries) {
    final file = File('$_root/$path');
    final current = file.existsSync() ? file.readAsStringSync() : null;
    if (current == content) continue;
    if (check) {
      stderr.writeln('stale: $path (run `make tokens`)');
      stale = true;
    } else {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(content);
      stdout.writeln('wrote $path');
    }
  }
  if (stale) exit(1);
}

// ---------------------------------------------------------------------------
// Helpers

Map<String, dynamic> _obj(dynamic v) => Map<String, dynamic>.from(
    (v as Map)..removeWhere((k, _) => (k as String).startsWith(r'$')));

/// Parses "#RRGGBB", "#RRGGBBAA" or "rgba(r,g,b,a)" into (r, g, b, a 0..1).
(int, int, int, double) _parseColor(String s) {
  s = s.trim();
  if (s.startsWith('#')) {
    final hex = s.substring(1);
    final r = int.parse(hex.substring(0, 2), radix: 16);
    final g = int.parse(hex.substring(2, 4), radix: 16);
    final b = int.parse(hex.substring(4, 6), radix: 16);
    final a = hex.length == 8 ? int.parse(hex.substring(6, 8), radix: 16) / 255 : 1.0;
    return (r, g, b, a);
  }
  final m = RegExp(r'rgba?\(([^)]+)\)').firstMatch(s);
  if (m == null) throw FormatException('bad color: $s');
  final parts = m.group(1)!.split(',').map((p) => p.trim()).toList();
  return (
    int.parse(parts[0]),
    int.parse(parts[1]),
    int.parse(parts[2]),
    parts.length > 3 ? double.parse(parts[3]) : 1.0,
  );
}

String _dartColor(String s) {
  final (r, g, b, a) = _parseColor(s);
  final argb = ((a * 255).round() << 24) | (r << 16) | (g << 8) | b;
  return 'Color(0x${argb.toRadixString(16).padLeft(8, '0').toUpperCase()})';
}

String _cssColor(String s) {
  final (r, g, b, a) = _parseColor(s);
  if (a == 1.0) {
    String h(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();
    return '#${h(r)}${h(g)}${h(b)}';
  }
  return 'rgba($r, $g, $b, ${_num(a)})';
}

String _num(num v) {
  if (v == v.roundToDouble()) return v.toInt().toString();
  var s = v.toStringAsFixed(4);
  s = s.replaceFirst(RegExp(r'0+$'), '');
  return s;
}

String _dartDouble(num v) =>
    v == v.roundToDouble() ? '${v.toInt()}.0' : _num(v);

String _kebab(String camel) => camel
    .replaceAllMapped(RegExp(r'([a-z0-9])([A-Z])'), (m) => '${m[1]}-${m[2]}')
    .toLowerCase();

String _pascal(String camel) => camel[0].toUpperCase() + camel.substring(1);

const _header = 'GENERATED from design/tokens.json by tools/gen_tokens.dart. Do not edit.';

// ---------------------------------------------------------------------------
// Dart

String _genDart(Map<String, dynamic> t) {
  final b = StringBuffer()
    ..writeln('// $_header')
    ..writeln('// ignore_for_file: public_member_api_docs')
    ..writeln()
    ..writeln()
    ..writeln("import 'package:flutter/painting.dart';")
    ..writeln();

  // Colors -----------------------------------------------------------------
  final themes = _obj(t['color']);
  final colorKeys = _obj(themes.values.first).keys.toList();
  b
    ..writeln('/// Colour tokens for one app theme.')
    ..writeln('class PaperColors {')
    ..writeln('  const PaperColors({')
    ..writeln(colorKeys.map((k) => '    required this.$k,').join('\n'))
    ..writeln('  });')
    ..writeln();
  for (final k in colorKeys) {
    b.writeln('  final Color $k;');
  }
  b.writeln();
  for (final MapEntry(key: name, value: colors) in themes.entries) {
    final c = _obj(colors);
    final missing = colorKeys.where((k) => !c.containsKey(k));
    if (missing.isNotEmpty) {
      throw StateError('theme $name is missing ${missing.join(', ')}');
    }
    b.writeln('  static const $name = PaperColors(');
    for (final k in colorKeys) {
      b.writeln('    $k: ${_dartColor(c[k] as String)},');
    }
    b.writeln('  );');
  }
  b
    ..writeln()
    ..writeln('  static PaperColors lerp(PaperColors a, PaperColors b, double t) => PaperColors(')
    ..writeln(colorKeys.map((k) => '        $k: Color.lerp(a.$k, b.$k, t)!,').join('\n'))
    ..writeln('      );')
    ..writeln('}')
    ..writeln();

  // Reader page themes ------------------------------------------------------
  final readerThemes = _obj(t['readerTheme']);
  b
    ..writeln('/// Page palettes offered in the reading settings sheet.')
    ..writeln('enum ReaderPageTheme {');
  final rtEntries = readerThemes.entries.toList();
  for (var i = 0; i < rtEntries.length; i++) {
    final v = _obj(rtEntries[i].value);
    final sep = i == rtEntries.length - 1 ? ';' : ',';
    b.writeln("  ${rtEntries[i].key}('${v['label']}', ${_dartColor(v['bg'] as String)}, "
        "${_dartColor(v['ink'] as String)}, isDark: ${v['appTheme'] == 'paperNight'})$sep");
  }
  b
    ..writeln()
    ..writeln('  const ReaderPageTheme(this.label, this.bg, this.ink, {required this.isDark});')
    ..writeln('  final String label;')
    ..writeln('  final Color bg;')
    ..writeln('  final Color ink;')
    ..writeln('  final bool isDark;')
    ..writeln('}')
    ..writeln();

  // Warmth + cover palette ----------------------------------------------------
  final warmth = _obj(t['warmth']);
  b
    ..writeln('abstract final class PaperWarmth {')
    ..writeln('  static const int minKelvin = ${warmth['minKelvin']};')
    ..writeln('  static const int maxKelvin = ${warmth['maxKelvin']};')
    ..writeln('  static const List<Color> gradient = [')
    ..writeln((warmth['gradient'] as List).map((c) => '    ${_dartColor(c as String)},').join('\n'))
    ..writeln('  ];')
    ..writeln('}')
    ..writeln()
    ..writeln('/// Placeholder cover colours (background, foreground), picked by hashing the title.')
    ..writeln('const List<(Color, Color)> coverPalette = [');
  for (final p in t['coverPalette'] as List) {
    final m = p as Map;
    b.writeln('  (${_dartColor(m['bg'] as String)}, ${_dartColor(m['fg'] as String)}),');
  }
  b
    ..writeln('];')
    ..writeln();

  // Typography ----------------------------------------------------------------
  final fonts = _obj(t['font']);
  b.writeln('abstract final class PaperFonts {');
  for (final MapEntry(key: k, value: v) in fonts.entries) {
    b.writeln("  static const $k = '${(v as Map)['family']}';");
  }
  b
    ..writeln('}')
    ..writeln()
    ..writeln('/// Text styles without colour; apply colours from [PaperColors].')
    ..writeln('/// Styles marked "uppercase" must have their text upper-cased by the caller.')
    ..writeln('abstract final class PaperText {');
  final text = _obj(t['text']);
  final uppercase = <String>[];
  for (final MapEntry(key: name, value: raw) in text.entries) {
    final s = raw as Map;
    final size = s['size'] as num;
    final weight = s['weight'] as int;
    final fontKey = s['font'] as String;
    final family = (fonts[fontKey] as Map)['family'];
    final props = <String>[
      "fontFamily: '$family'",
      'fontSize: ${_dartDouble(size)}',
      'fontWeight: FontWeight.w$weight',
      // Variable fonts: drive the axes explicitly so weight and optical size render correctly.
      "fontVariations: [FontVariation('wght', ${_dartDouble(weight)}), FontVariation('opsz', ${_dartDouble(size.clamp(fontKey == 'serif' ? 7 : 9, fontKey == 'serif' ? 72 : 40))})]",
      if (s['lineHeight'] != null) 'height: ${_dartDouble(s['lineHeight'] as num)}',
      if (s['tracking'] != null) 'letterSpacing: ${_dartDouble((s['tracking'] as num) * size)}',
      if (s['italic'] == true) 'fontStyle: FontStyle.italic',
    ];
    if (s['uppercase'] == true) uppercase.add(name);
    b.writeln('  static const $name = TextStyle(${props.join(', ')});${s['uppercase'] == true ? ' // uppercase' : ''}');
  }
  b
    ..writeln()
    ..writeln('  static const Set<String> uppercaseStyles = {${uppercase.map((n) => "'$n'").join(', ')}};')
    ..writeln('}')
    ..writeln();

  // Spacing --------------------------------------------------------------------
  b.writeln('abstract final class PaperSpace {');
  for (final MapEntry(key: k, value: v) in _obj(t['space']).entries) {
    b.writeln('  static const double $k = ${_dartDouble(v as num)};');
  }
  b
    ..writeln('}')
    ..writeln();

  // Radii ----------------------------------------------------------------------
  b.writeln('abstract final class PaperRadius {');
  for (final MapEntry(key: k, value: v) in _obj(t['radius']).entries) {
    if (v is List) {
      final spine = _dartDouble(v[0] as num), edge = _dartDouble(v[1] as num);
      b.writeln('  /// Cover radius: tighter on the spine (left) side.');
      b.writeln('  static const BorderRadius $k = BorderRadius.only('
          'topLeft: Radius.circular($spine), bottomLeft: Radius.circular($spine), '
          'topRight: Radius.circular($edge), bottomRight: Radius.circular($edge));');
    } else {
      b.writeln('  static const double $k = ${_dartDouble(v as num)};');
    }
  }
  b
    ..writeln('}')
    ..writeln();

  // Shadows --------------------------------------------------------------------
  // Flutter BoxShadow has no inset; inset layers are emitted separately as
  // spine shades (painted by the cover widget as a left-edge band).
  final shadows = _obj(t['shadow']);
  final shadowNames = _obj(shadows.values.first).keys.toList();
  b
    ..writeln('/// A cover/sheet shadow: outer [BoxShadow]s plus an optional inset spine band.')
    ..writeln('class PaperShadow {')
    ..writeln('  const PaperShadow(this.outer, {this.spineWidth = 0, this.spineColor = const Color(0x00000000)});')
    ..writeln('  final List<BoxShadow> outer;')
    ..writeln('  final double spineWidth;')
    ..writeln('  final Color spineColor;')
    ..writeln('}')
    ..writeln()
    ..writeln('class PaperShadows {')
    ..writeln('  const PaperShadows({${shadowNames.map((n) => 'required this.$n').join(', ')}});')
    ..writeln(shadowNames.map((n) => '  final PaperShadow $n;').join('\n'))
    ..writeln();
  for (final MapEntry(key: theme, value: set) in shadows.entries) {
    b.writeln('  static const $theme = PaperShadows(');
    for (final MapEntry(key: name, value: layers) in _obj(set).entries) {
      final outer = <String>[];
      String? spine;
      for (final l in layers as List) {
        final m = l as Map;
        if (m['inset'] == true) {
          spine = 'spineWidth: ${_dartDouble(m['x'] as num)}, spineColor: ${_dartColor(m['color'] as String)}';
        } else {
          outer.add('BoxShadow(color: ${_dartColor(m['color'] as String)}, '
              'offset: Offset(${_dartDouble(m['x'] as num)}, ${_dartDouble(m['y'] as num)}), '
              'blurRadius: ${_dartDouble(m['blur'] as num)}'
              '${m['spread'] != null ? ', spreadRadius: ${_dartDouble(m['spread'] as num)}' : ''})');
        }
      }
      b.writeln('    $name: PaperShadow([${outer.join(', ')}]${spine != null ? ', $spine' : ''}),');
    }
    b.writeln('  );');
  }
  b
    ..writeln('}')
    ..writeln();

  // Motion & layout ------------------------------------------------------------
  final motion = _obj(t['motion']);
  b
    ..writeln('abstract final class PaperMotion {')
    ..writeln('  static const pageTurn = Duration(milliseconds: ${motion['pageTurnMs']});')
    ..writeln('  static const chromeFade = Duration(milliseconds: ${motion['chromeFadeMs']});')
    ..writeln('  static const themeCrossfade = Duration(milliseconds: ${motion['themeCrossfadeMs']});')
    ..writeln('  static const double pressedShift = ${_dartDouble(motion['pressedShift'] as num)};')
    ..writeln('}')
    ..writeln();
  final layout = _obj(t['layout']);
  b
    ..writeln('abstract final class PaperLayout {')
    ..writeln('  static const double compactBreakpoint = ${_dartDouble(layout['compactBreakpoint'] as num)};')
    ..writeln('  static const int shelfColumnsTablet = ${layout['shelfColumnsTablet']};')
    ..writeln('  static const int shelfColumnsPhone = ${layout['shelfColumnsPhone']};')
    ..writeln('}');

  return b.toString();
}

// ---------------------------------------------------------------------------
// CSS

String _genCss(Map<String, dynamic> t) {
  final b = StringBuffer()..writeln('/* $_header */')..writeln();
  final fonts = _obj(t['font']);
  final themes = _obj(t['color']);
  final shadows = _obj(t['shadow']);

  String cssShadow(List layers) => layers.map((l) {
        final m = l as Map;
        return '${m['inset'] == true ? 'inset ' : ''}${_num(m['x'] as num)}px ${_num(m['y'] as num)}px '
            '${_num(m['blur'] as num)}px${m['spread'] != null ? ' ${_num(m['spread'] as num)}px' : ''} '
            '${_cssColor(m['color'] as String)}';
      }).join(', ');

  void themeVars(String theme, String indent) {
    for (final MapEntry(key: k, value: v) in _obj(themes[theme]).entries) {
      b.writeln('$indent--color-${_kebab(k)}: ${_cssColor(v as String)};');
    }
    for (final MapEntry(key: k, value: v) in _obj(shadows[theme]).entries) {
      b.writeln('$indent--shadow-${_kebab(k)}: ${cssShadow(v as List)};');
    }
  }

  // Static (theme-independent) variables.
  b.writeln(':root {');
  for (final MapEntry(key: k, value: v) in fonts.entries) {
    final f = v as Map;
    final stack = ["'${f['family']}'", ...(f['fallback'] as List)].join(', ');
    b.writeln('  --font-$k: $stack;');
  }
  for (final MapEntry(key: k, value: v) in _obj(t['space']).entries) {
    b.writeln('  --space-${_kebab(k)}: ${_num(v as num)}px;');
  }
  for (final MapEntry(key: k, value: v) in _obj(t['radius']).entries) {
    if (v is List) {
      final s = _num(v[0] as num), e = _num(v[1] as num);
      b.writeln('  --radius-${_kebab(k)}: ${s}px ${e}px ${e}px ${s}px;');
    } else {
      b.writeln('  --radius-${_kebab(k)}: ${_num(v as num)}px;');
    }
  }
  final motion = _obj(t['motion']);
  b
    ..writeln('  --motion-page-turn: ${motion['pageTurnMs']}ms;')
    ..writeln('  --motion-chrome-fade: ${motion['chromeFadeMs']}ms;')
    ..writeln('  --motion-theme-crossfade: ${motion['themeCrossfadeMs']}ms;');
  final warmth = _obj(t['warmth']);
  b.writeln('  --warmth-gradient: linear-gradient(90deg, '
      '${(warmth['gradient'] as List).map((c) => _cssColor(c as String)).join(', ')});');
  final rt = _obj(t['readerTheme']);
  for (final MapEntry(key: k, value: v) in rt.entries) {
    final m = v as Map;
    b
      ..writeln('  --reader-${_kebab(k)}-bg: ${_cssColor(m['bg'] as String)};')
      ..writeln('  --reader-${_kebab(k)}-ink: ${_cssColor(m['ink'] as String)};');
  }
  b
    ..writeln('}')
    ..writeln();

  // Themes: explicit data-theme wins; otherwise follow the OS.
  b.writeln(':root,\n[data-theme="paper"] {');
  themeVars('paper', '  ');
  b
    ..writeln('  color-scheme: light;')
    ..writeln('}')
    ..writeln()
    ..writeln('[data-theme="paper-night"] {');
  themeVars('paperNight', '  ');
  b
    ..writeln('  color-scheme: dark;')
    ..writeln('}')
    ..writeln()
    ..writeln('@media (prefers-color-scheme: dark) {')
    ..writeln('  :root:not([data-theme]) {');
  themeVars('paperNight', '    ');
  b
    ..writeln('    color-scheme: dark;')
    ..writeln('  }')
    ..writeln('}')
    ..writeln();

  // Text utility classes.
  for (final MapEntry(key: name, value: raw) in _obj(t['text']).entries) {
    final s = raw as Map;
    final lh = s['lineHeight'] != null ? '/${_num(s['lineHeight'] as num)}' : '';
    b
      ..writeln('.t-${_kebab(name)} {')
      ..writeln('  font: ${s['italic'] == true ? 'italic ' : ''}${s['weight']} ${_num(s['size'] as num)}px$lh var(--font-${s['font']});');
    if (s['tracking'] != null) b.writeln('  letter-spacing: ${_num(s['tracking'] as num)}em;');
    if (s['uppercase'] == true) b.writeln('  text-transform: uppercase;');
    b.writeln('}');
  }
  return b.toString();
}

// ---------------------------------------------------------------------------
// TypeScript (values JS needs at runtime: placeholder covers, reader page themes)

String _genTs(Map<String, dynamic> t) {
  final b = StringBuffer()
    ..writeln('// $_header')
    ..writeln()
    ..writeln('/** Placeholder cover colours [background, foreground], picked by hashing the title. */')
    ..writeln('export const coverPalette: readonly (readonly [string, string])[] = [');
  for (final p in t['coverPalette'] as List) {
    final m = p as Map;
    b.writeln("  ['${_cssColor(m['bg'] as String)}', '${_cssColor(m['fg'] as String)}'],");
  }
  b
    ..writeln(']')
    ..writeln()
    ..writeln('/** Page palettes offered in the reading settings sheet. */')
    ..writeln('export const readerThemes = {');
  for (final MapEntry(key: k, value: v) in _obj(t['readerTheme']).entries) {
    final m = v as Map;
    b.writeln("  $k: { label: '${m['label']}', bg: '${_cssColor(m['bg'] as String)}', "
        "ink: '${_cssColor(m['ink'] as String)}', isDark: ${m['appTheme'] == 'paperNight'} },");
  }
  b
    ..writeln('} as const')
    ..writeln()
    ..writeln('export type ReaderThemeName = keyof typeof readerThemes');
  return b.toString();
}
