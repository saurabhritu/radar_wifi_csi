import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaka_radar/main.dart';
import 'package:vaka_radar/screens/home_shell.dart';
import 'package:vaka_radar/models/radar_schema.dart';
import 'package:vaka_radar/state/radar_controller.dart';
import 'package:vaka_radar/theme/vaka_theme.dart';
import 'package:vaka_radar/widgets/charts.dart';
import 'package:vaka_radar/widgets/vaka_glyphs.dart';
import 'package:vaka_radar/widgets/vaka_ui.dart';

void main() {
  testWidgets('connect screen shows Vaka introduction and scan action', (
    tester,
  ) async {
    final controller = RadarController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(VakaApp(controller: controller));
    await tester.pump();

    expect(find.text('Vaka'), findsOneWidget);
    expect(find.textContaining('without a camera'), findsOneWidget);
    expect(find.text('Scan for radar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('visual components render across presence states', (
    tester,
  ) async {
    for (final state in PresenceState.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: VakaTheme.light(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  PresenceGlyph(state: state),
                  const VakaMark(),
                  const ScoreMeter(
                    label: 'Motion',
                    value: 1.2,
                    max: 2.5,
                    color: VakaPalette.falu,
                    threshold: 1.05,
                  ),
                  MotionHistoryChart(
                    values: const <double>[0.1, 0.4, 1.3, 0.8],
                    threshold: 1.05,
                  ),
                  AmplitudeSpectrumChart(
                    values: const <double>[1, 2, 1.5, 3, 2.2],
                  ),
                  AmplitudeWaterfallChart(
                    frames: <AmplitudeFrame>[
                      const AmplitudeFrame(
                        version: 1,
                        seq: 1,
                        count: 3,
                        validSubcarriers: 3,
                        amplitudes: <double>[1, 2, 1.5],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('home shell tabs lay out on a phone viewport', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = RadarController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: VakaTheme.light(),
        home: HomeShell(controller: controller),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Waiting for radar'), findsOneWidget);
    expect(tester.takeException(), isNull);

    for (final tab in <String>['Tune', 'Guided', 'Device', 'Live']) {
      await tester.tap(find.text(tab).last);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    }
  });
}
