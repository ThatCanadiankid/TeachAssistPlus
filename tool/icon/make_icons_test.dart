// Renders the launcher icon PNGs for every Android density:
//
//   flutter test tool/icon/make_icons_test.dart --update-goldens
//   ./tool/icon/install_icons.sh
//
// Legacy icons are a coral rounded square; adaptive-icon foregrounds are the
// white "TA+" mark centred in the 66dp safe zone of a 108dp canvas.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const coral = Color(0xFFF0663A);

Widget _mark(double fontSize) => Text(
      'TA+',
      textDirection: TextDirection.ltr,
      style: TextStyle(
        fontFamily: 'Montserrat',
        fontWeight: FontWeight.w800,
        fontSize: fontSize,
        color: Colors.white,
        letterSpacing: -fontSize * 0.02,
      ),
    );

Future<void> _render(WidgetTester t, String name, double px, Widget child) async {
  t.view.physicalSize = Size(px, px);
  t.view.devicePixelRatio = 1;
  await t.pumpWidget(Directionality(
    textDirection: TextDirection.ltr,
    child: RepaintBoundary(child: SizedBox(width: px, height: px, child: child)),
  ));
  await expectLater(find.byType(RepaintBoundary).first, matchesGoldenFile('out/$name.png'));
}

void main() {
  setUpAll(() async {
    final f = FontLoader('Montserrat')..addFont(rootBundle.load('assets/fonts/Montserrat-800.ttf'));
    await f.load();
  });

  const densities = {'mdpi': 1.0, 'hdpi': 1.5, 'xhdpi': 2.0, 'xxhdpi': 3.0, 'xxxhdpi': 4.0};

  for (final e in densities.entries) {
    testWidgets('legacy ${e.key}', (t) async {
      final px = 48 * e.value;
      await _render(
        t,
        'legacy_${e.key}',
        px,
        Center(
          child: Container(
            width: px * 0.92,
            height: px * 0.92,
            decoration: BoxDecoration(color: coral, borderRadius: BorderRadius.circular(px * 0.26)),
            alignment: Alignment.center,
            child: _mark(px * 0.31),
          ),
        ),
      );
    });

    testWidgets('foreground ${e.key}', (t) async {
      final px = 108 * e.value;
      await _render(t, 'foreground_${e.key}', px, Center(child: _mark(px * 0.21)));
    });
  }
}
