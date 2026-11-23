// Golden images of the design-system gallery in both themes, at the mockup's
// tablet frame (660×880, scrolled content shown at full height) and a phone size.
// Update with: flutter test --update-goldens test/gallery_golden_test.dart
@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monterrey/main.dart';

import 'test_fonts.dart';

void main() {
  setUpAll(loadAppFonts);

  for (final (name, mode) in [('paper', ThemeMode.light), ('night', ThemeMode.dark)]) {
    for (final (device, size) in [('tablet', const Size(660, 2200)), ('phone', const Size(390, 2600))]) {
      testWidgets('gallery $name $device', (tester) async {
        // flutter_test draws shadows as solid blocks by default; render real ones.
        debugDisableShadows = false;
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(MonterreyApp(themeMode: ValueNotifier(mode)));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/gallery_${name}_$device.png'));
        debugDisableShadows = true;
      });
    }
  }
}
