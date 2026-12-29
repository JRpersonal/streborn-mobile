import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:streborn_mobile/l10n/app_localizations.dart';
import 'package:streborn_mobile/src/platform/app_review.dart';
import 'package:streborn_mobile/src/ui/about_screen.dart';

class _Store implements StoreReviews {
  _Store({this.can = true});
  bool can;
  int asked = 0;
  int opened = 0;

  @override
  Future<bool> possible() async => can;

  @override
  Future<void> ask() async => asked++;

  @override
  Future<void> openStore() async => opened++;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// One visit of a speaker's page on [day].
  Future<void> visit(WidgetTester tester, StoreReviews store, int day,
      {Duration stay = const Duration(seconds: 21)}) async {
    final asker = ReviewAsker(store, now: () => DateTime(2027, 1, day));
    asker.pageShown();
    await tester.pump(stay);
    asker.pageGone();
    await tester.pump();
  }

  testWidgets('asks on the fifth day, and never again', (tester) async {
    final store = _Store();
    for (var day = 1; day <= 4; day++) {
      await visit(tester, store, day);
      await visit(tester, store, day); // twice a day counts once
    }
    expect(store.asked, 0);
    await visit(tester, store, 5);
    expect(store.asked, 1);
    for (var day = 6; day <= 20; day++) {
      await visit(tester, store, day);
    }
    expect(store.asked, 1);
  });

  testWidgets('a short look does not count', (tester) async {
    final store = _Store();
    for (var day = 1; day <= 9; day++) {
      await visit(tester, store, day, stay: const Duration(seconds: 5));
    }
    expect(store.asked, 0);
  });

  testWidgets('a beta copy keeps the question for the store version',
      (tester) async {
    final store = _Store(can: false);
    for (var day = 1; day <= 9; day++) {
      await visit(tester, store, day);
    }
    expect(store.asked, 0);
    store.can = true;
    await visit(tester, store, 10);
    expect(store.asked, 1);
  });

  Future<void> pumpAbout(WidgetTester tester, StoreReviews? store) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: AboutScreen(reviews: store),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('About leads to the store, once the store has the app',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 3600);
    addTearDown(tester.view.reset);
    final rate = find.text('Rate ST Reborn');
    await pumpAbout(tester, null);
    expect(rate, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await pumpAbout(tester, _Store(can: false));
    expect(rate, findsNothing);
    await tester.pumpWidget(const SizedBox());
    final store = _Store();
    await pumpAbout(tester, store);
    await tester.tap(rate);
    expect(store.opened, 1);
  });
}
