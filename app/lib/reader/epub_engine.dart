import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_readium/flutter_readium.dart' hide Chapter;
import 'package:material_ui/material_ui.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/reading_defaults.g.dart';
import '../data/reading_settings.dart';
import '../data/sync_journal.dart';
import '../theme/paper_theme.dart';
import '../ui/highlight_style.dart';
import 'reader_engine.dart';

class EpubEngine implements ReaderEngine {
  EpubEngine({
    required this.book,
    required this.controls,
    required this.changed,
    required this.failed,
    required this.selected,
    required this.highlightTapped,
  });

  final Book book;
  final ValueNotifier<bool> controls;
  final ValueChanged<Json> changed;
  final ValueChanged<Object> failed;
  final void Function(String action, Json locator, String? text) selected;
  final ValueChanged<String> highlightTapped;
  List<SyncRecord> _highlights = [];
  PaperColors? _highlightColors;
  static const _highlightGroup = 'monterrey-highlights';
  static const _searchGroup = 'monterrey-search';
  final _readium = FlutterReadium();
  final _subscriptions = <StreamSubscription<Object?>>[];
  late Publication _publication;
  late List<Locator> _positions;
  Locator? _initial;
  bool _opened = false;
  bool _ready = false;
  late EPUBPreferences _preferences;
  String _applied = '';

  /// What the view needs to size the text column: the settings in effect and
  /// the system text scale (margins are a line length, backlog R2.3).
  final _layout = ValueNotifier<(ReadingSettings, double)>((
    const ReadingSettings(),
    1.0,
  ));

  /// The last position Readium reported while the layout was settled, with its
  /// text: where to return after a reflow (backlog R3.3).
  Locator? _anchor;
  bool _settling = false;
  Timer? _settle;
  double? _width;

  /// Holds the reader's place through a reflow (new settings, the settings
  /// sidebar, rotation): positions reported meanwhile don't move the anchor,
  /// and once the layout settles the reader goes back to it.
  ///
  /// "Settled" means Readium has gone quiet: it applies settings asynchronously
  /// and, on iOS, restores its own position after the reflow. Returning before
  /// that restore loses to it, and a few changes in a row drift a page or two.
  void _holdPlace() {
    _settling = true;
    _returned = false;
    _returnWhenQuiet();
  }

  bool _returned = false;
  static const _quiet = Duration(milliseconds: 400);

  /// (Re)starts the wait for Readium to stop moving, then returns to the anchor.
  void _returnWhenQuiet() {
    _settle?.cancel();
    _settle = Timer(_quiet, () async {
      _returned = true;
      final anchor = _anchor;
      if (_ready && anchor != null) {
        await _readium.goToLocator(anchor).catchError((Object _) => false);
      }
      // The jump's own position report lands before tracking resumes.
      _settle = Timer(_quiet, () {
        _settling = false;
      });
    });
  }

  // The reading fonts offered in the settings sheet, injected into the book.
  static final _fonts = [
    for (final (name, file) in const [
      ('Literata', 'Literata'),
      ('Newsreader', 'Newsreader'),
      ('Source Serif 4', 'SourceSerif4'),
      ('Atkinson Hyperlegible Next', 'AtkinsonHyperlegibleNext'),
    ])
      ReaderFontFamily(
        name: name,
        faces: [
          ReaderFontFace(asset: 'assets/fonts/$file.ttf'),
          ReaderFontFace(
            asset: 'assets/fonts/$file-Italic.ttf',
            style: ReaderFontStyle.italic,
          ),
        ],
      ),
  ];

  Future<void> open(
    File file,
    PaperColors colors,
    ReadingSettings settings,
    double textScale,
    Chapter? chapter,
    bool restart,
  ) async {
    _preferences = _paperPreferences(colors, settings, textScale);
    _applied = _key(colors, settings, textScale);
    _layout.value = (settings, textScale);
    _readium.setDefaultPreferences(_preferences);
    await _readium.setCssInjections(const [
      InjectionAsset(assetPath: 'assets/reader/paper.css'),
    ]);
    // A plain path, not a file:// URL: the iOS plugin reads any non-http
    // string as a path (a URL there fails with FileSystemError, because of the
    // %20 in "Application Support"); Android accepts either.
    _publication = await _readium.openPublication(file.path);
    _opened = true;
    _positions = book.positions.map(Locator.fromJson).nonNulls.toList();
    _initial = chapter != null
        ? _chapter(chapter)
        : restart || book.locator == null
        ? null
        : Locator.fromJson(book.locator!);
    _subscriptions.add(_readium.onErrorEvent.listen(failed));
    _subscriptions.add(
      _readium.onReaderStatusChanged.listen((status) {
        if (status == ReadiumReaderStatus.ready) {
          _ready = true;
          unawaited(
            _readium.setEPUBPreferences(_preferences).catchError(failed),
          );
          unawaited(_showHighlights());
        }
      }),
    );
    _subscriptions.add(
      _readium.onTextLocatorChanged.listen((locator) {
        if (!_ready) return;
        if (!_settling) {
          _anchor = locator;
        } else if (!_returned) {
          _returnWhenQuiet(); // Readium is still reflowing: wait for quiet
        }
        changed(locator.toJson());
      }),
    );
  }

  /// Maps the reading settings onto Readium preferences. With the book's own
  /// font, no family is set so the publisher's CSS applies.
  static EPUBPreferences _paperPreferences(
    PaperColors colors,
    ReadingSettings s,
    double textScale,
  ) => EPUBPreferences(
    backgroundColor: colors.bg,
    textColor: colors.ink,
    fontFamily: s.font.family,
    fontSize: s.fontScale(textScale),
    lineHeight: s.lineHeight,
    // The view's padding sets the line length (see _padding); Readium adds its
    // standard gutter inside it. Two-page spreads come with backlog R3.1.
    pageMargins: 1,
    columnCount: EpubColumnCount.one,
    textAlign: s.justify ? TextAlign.justify : TextAlign.start,
    hyphens: s.hyphens,
    publisherStyles: s.publisherStyles,
    scroll: s.layout == ReadingLayout.scroll,
  );

  static String _key(PaperColors colors, ReadingSettings s, double scale) =>
      '${colors.bg.toARGB32()}|${colors.ink.toARGB32()}|${s.toJson()}|$scale';

  /// Readium's own gutter at `pageMargins: 1`, inside the view's padding.
  static const _readiumGutter = 20.0;

  /// A typical line of prose, for the average character width of a font.
  static const _sample =
      'The evening light fell across the table, and she turned the page slowly; '
      'nothing in the letter was quite what anyone had expected of him.';
  static final _charWidths = <(String, double), double>{};

  /// Horizontal padding that gives lines of about the chosen margin's length
  /// (narrow ≈ 80, normal ≈ 66, wide ≈ 55 characters) in the font in effect.
  static double _padding(double width, ReadingSettings s, double textScale) {
    final family = s.font.family ?? 'Literata';
    final px = ReadingDefaults.basePx * s.fontScale(textScale);
    final perChar = _charWidths.putIfAbsent((family, px), () {
      final painter = TextPainter(
        text: TextSpan(
          text: _sample,
          style: TextStyle(fontFamily: family, fontSize: px),
        ),
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.noScaling,
      )..layout();
      final w = painter.width / _sample.length;
      painter.dispose();
      return w;
    });
    final edge = width >= 600 ? 24.0 : 4.0;
    final line = perChar * s.margins.chars;
    return max(edge, (width - line) / 2 - _readiumGutter);
  }

  @override
  int get pageCount => _positions.isEmpty ? book.pageCount : _positions.length;

  @override
  Widget view() => ValueListenableBuilder(
    valueListenable: _layout,
    builder: (context, layout, child) => LayoutBuilder(
      builder: (context, constraints) {
        // The page got wider or narrower: keep the reader's place.
        if (_width != constraints.maxWidth) {
          if (_width != null && _ready) _holdPlace();
          _width = constraints.maxWidth;
        }
        return AnimatedPadding(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          padding: EdgeInsets.symmetric(
            horizontal: _padding(constraints.maxWidth, layout.$1, layout.$2),
          ),
          child: child,
        );
      },
    ),
    child: ReadiumReaderWidget(
      publication: _publication,
      initialLocator: _initial,
      shouldShowControls: controls,
      loadingWidget: const Center(child: CircularProgressIndicator()),
      fontFamilyDeclarations: _fonts,
      allowedDefaultActions: const {DefaultSelectionAction.copy},
      selectionActions: [
        const SelectionAction(id: 'highlight', title: 'Highlight'),
        const SelectionAction(id: 'note', title: 'Note'),
        if (Platform.isAndroid)
          const SelectionAction(id: 'copy', title: 'Copy'),
      ],
      onSelectionAction: (event) =>
          selected(event.actionId, event.locator.toJson(), event.selectedText),
      onDecorationInteraction: (event) {
        if (event.group == _highlightGroup) {
          highlightTapped(event.decorationId);
        }
      },
    ),
  );

  Locator? _chapter(Chapter chapter) {
    String normalize(String href) =>
        Uri.tryParse(href)?.toString().replaceFirst(RegExp(r'^/+'), '') ?? href;
    for (final link in _publication.tocFlattened) {
      if (normalize(link.href) == normalize(chapter.href)) {
        return _publication.locatorFromLink(link);
      }
    }
    if (_positions.isNotEmpty && chapter.start > 0) {
      return _positions[(chapter.start - 1).clamp(0, _positions.length - 1)];
    }
    return null;
  }

  @override
  Future<void> jump(Chapter chapter) async {
    final target = _chapter(chapter);
    if (target == null || !await _readium.goToLocator(target)) {
      throw const AppError('This chapter could not be opened.');
    }
  }

  @override
  Future<void> goTo(Json locator) async {
    final target = Locator.fromJson(locator);
    if (target == null || !await _readium.goToLocator(target)) {
      throw const AppError('This reading position could not be opened.');
    }
  }

  /// Full-text search in the open book (Readium's search service; works offline).
  Future<List<TextSearchResult>> search(String query) =>
      _readium.searchInPublication(query);

  /// Jumps to a search result and marks the match until the next search.
  Future<void> showSearchResult(Locator locator, PaperColors colors) async {
    if (!await _readium.goToLocator(locator)) {
      throw const AppError('This match could not be opened.');
    }
    try {
      await _readium.applyDecorations(_searchGroup, [
        ReaderDecoration(
          id: 'search-hit',
          locator: locator,
          style: ReaderDecorationStyle(
            style: DecorationStyle.highlight,
            tint: colors.accent.withValues(alpha: 0.45),
          ),
        ),
      ]);
    } catch (_) {
      // The jump matters more than the mark.
    }
  }

  Future<void> setHighlights(
    List<SyncRecord> records,
    PaperColors colors,
  ) async {
    final unchanged =
        records.length == _highlights.length &&
        records.indexed.every((pair) {
          final old = _highlights[pair.$1];
          return pair.$2.id == old.id && pair.$2.updatedAt == old.updatedAt;
        });
    if (unchanged && _highlightColors == colors) return;
    _highlights = records;
    _highlightColors = colors;
    if (_ready) await _showHighlights();
  }

  Future<void> _showHighlights() async {
    final colors = _highlightColors;
    if (colors == null) return;
    final decorations = <ReaderDecoration>[];
    for (final record in _highlights) {
      final locator = Locator.fromJson(record.value['locator'] as Json);
      if (locator == null) continue;
      decorations.add(
        ReaderDecoration(
          id: record.id,
          locator: locator,
          style: ReaderDecorationStyle(
            style: DecorationStyle.highlight,
            tint: highlightTint(
              colors,
              record.value['color'] as String? ?? 'paper',
            ),
          ),
        ),
      );
    }
    try {
      await _readium.applyDecorations(_highlightGroup, decorations);
    } catch (_) {
      // A navigator being closed may discard a late decoration update.
    }
  }

  @override
  Future<void> seek(int page) async {
    if (_positions.isEmpty) return;
    if (!await _readium.goToLocator(
      _positions[(page - 1).clamp(0, _positions.length - 1)],
    )) {
      throw const AppError('This page could not be opened.');
    }
  }

  @override
  Future<void> preferences(
    PaperColors colors,
    ReadingSettings settings,
    double textScale,
  ) async {
    final key = _key(colors, settings, textScale);
    if (key == _applied) return;
    _applied = key;
    _preferences = _paperPreferences(colors, settings, textScale);
    _layout.value = (settings, textScale);
    if (!_ready) return;
    _holdPlace();
    await _readium.setEPUBPreferences(_preferences);
  }

  @override
  Future<void> close() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _settle?.cancel();
    _layout.dispose();
    if (_opened) await _readium.closePublication();
  }
}
