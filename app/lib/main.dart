import 'package:material_ui/material_ui.dart';

import 'gallery/widget_gallery.dart';
import 'theme/paper_theme.dart';

void main() {
  runApp(MonterreyApp(themeMode: ValueNotifier(ThemeMode.system)));
}

class MonterreyApp extends StatelessWidget {
  const MonterreyApp({super.key, required this.themeMode});

  /// System by default (follows the OS appearance), with a manual override.
  final ValueNotifier<ThemeMode> themeMode;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: themeMode,
      builder: (context, mode, _) => MaterialApp(
        title: 'Monterrey',
        debugShowCheckedModeBanner: false,
        theme: buildPaperTheme(PaperTheme.day),
        darkTheme: buildPaperTheme(PaperTheme.night),
        themeMode: mode,
        themeAnimationDuration: PaperMotion.themeCrossfade,
        // Library/Reader screens arrive in M2; until then the app opens on the
        // design-system gallery.
        home: WidgetGallery(themeMode: themeMode),
      ),
    );
  }
}
