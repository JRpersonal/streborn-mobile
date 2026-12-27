import 'package:shared_preferences/shared_preferences.dart';

/// The layout the user picked on a speaker's page, new or classic. Each
/// speaker's page has a storage of its own, so the app carries the choice to
/// the next speaker, the way the page's own speaker list does.
enum PageLayout {
  classic('0', 'classic'),
  ui2('1', 'ui2');

  const PageLayout(this.stored, this.fragment);

  /// What the page keeps as `str.ui2Preview`.
  final String stored;

  /// What the page reads from the end of its address.
  final String fragment;

  static PageLayout? of(Object? stored) =>
      values.where((v) => v.stored == stored).firstOrNull;
}

/// Keeps the choice across app starts. Null: none was made yet.
class PageLayoutStore {
  const PageLayoutStore();

  static const _key = 'pageLayout.v1';

  Future<PageLayout?> load() async =>
      PageLayout.of((await SharedPreferences.getInstance()).getString(_key));

  Future<void> save(PageLayout layout) async =>
      (await SharedPreferences.getInstance()).setString(_key, layout.stored);
}
