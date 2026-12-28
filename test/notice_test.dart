import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:single_scene/widgets/notice.dart';
import 'package:single_scene/widgets/scene_icons.dart';

void main() {
  late BuildContext page;
  Future<void> open(WidgetTester t, {MediaQueryData? media}) async {
    await t.pumpWidget(
      MaterialApp(
        builder: media == null
            ? null
            : (_, child) => MediaQuery(data: media, child: child!),
        home: Builder(
          builder: (context) {
            page = context;
            return const SizedBox.expand();
          },
        ),
      ),
    );
  }

  Future<void> show(WidgetTester t, String text, [NoticeKind? kind]) async {
    kind == null ? showNotice(page, text) : showNotice(page, text, kind);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('a message is at the top and goes away by itself', (t) async {
    await open(t);
    await show(t, 'Could not save', NoticeKind.error);
    expect(
      t.getCenter(find.text('Could not save')).dy,
      inInclusiveRange(kToolbarHeight, 130),
    );
    expect(find.byIcon(SceneIcons.error), findsOneWidget);
    double left() => t
        .widget<CircularProgressIndicator>(
          find.byType(CircularProgressIndicator),
        )
        .value!;
    final before = left();
    await t.pump(const Duration(seconds: 2));
    expect(left(), lessThan(before - 0.3));
    expect(find.text('Could not save'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect(find.text('Could not save'), findsNothing);
  });

  testWidgets('a message can be closed, by its button or upwards', (t) async {
    await open(t);
    await show(t, 'First');
    await t.tap(find.byIcon(SceneIcons.close));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    expect(find.text('First'), findsNothing);
    await show(t, 'Second');
    await t.fling(find.text('Second'), const Offset(0, -100), 1000);
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Second'), findsNothing);
  });

  testWidgets('a new message takes the place of the old one', (t) async {
    await open(t);
    await show(t, 'First');
    await show(t, 'Second', NoticeKind.success);
    expect(find.text('First'), findsNothing);
    expect(find.byIcon(SceneIcons.checkCircle), findsOneWidget);
    await t.pumpAndSettle();
  });

  testWidgets('it stays long enough without animations', (t) async {
    await open(t, media: const MediaQueryData(disableAnimations: true));
    await show(t, 'Read me');
    await t.pump(const Duration(seconds: 3));
    expect(find.text('Read me'), findsOneWidget);
    await t.pumpAndSettle();
  });

  testWidgets('with a screen reader it stays until it is closed', (t) async {
    await open(t, media: const MediaQueryData(accessibleNavigation: true));
    await show(t, 'Read me');
    await t.pump(const Duration(minutes: 1));
    expect(find.text('Read me'), findsOneWidget);
    await t.tap(find.byIcon(SceneIcons.close));
    await t.pumpAndSettle();
    expect(find.text('Read me'), findsNothing);
  });
}
