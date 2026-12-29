import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether the app is public in Google Play. Until then a review from a
/// tester goes nowhere, and the one question would be used up on it. Switch
/// it on in the build that goes to production (docs/RELEASING.md).
///
/// The iPhone needs no such switch: iOS tells a TestFlight copy from one out
/// of the App Store.
const publicInPlay = false;

/// The app's id in the App Store (App Store Connect > App Information).
const appStoreId = '6851684276';

/// The store's own review dialog and review page.
abstract class StoreReviews {
  /// Whether this copy of the app came from a store that takes its review.
  Future<bool> possible();

  /// Shows the store's review dialog inside the app. The store decides
  /// whether it really appears, and never says so.
  Future<void> ask();

  /// Opens the app's page in the store, on the iPhone right at the review.
  Future<void> openStore();
}

class SystemStoreReviews implements StoreReviews {
  const SystemStoreReviews();

  static const _channel = MethodChannel('de.streborn.app/platform');

  @override
  Future<bool> possible() async {
    if (!Platform.isIOS && !publicInPlay) return false;
    try {
      return await _channel.invokeMethod<bool>('fromStore') == true &&
          await InAppReview.instance.isAvailable();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> ask() => InAppReview.instance.requestReview();

  @override
  Future<void> openStore() =>
      InAppReview.instance.openStoreListing(appStoreId: appStoreId);
}

/// Asks for a review once, ever, and only somebody who uses the app: on the
/// [daysBefore]th day a speaker's page was open, after it has been open for
/// [quiet]. There is no question of our own in front of it, both stores
/// forbid that.
class ReviewAsker {
  ReviewAsker(this.reviews, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final StoreReviews reviews;
  final DateTime Function() _now;

  static const daysBefore = 5;
  static const quiet = Duration(seconds: 20);

  static const _askedKey = 'review.asked.v1';
  static const _daysKey = 'review.days.v1';
  static const _lastDayKey = 'review.lastDay.v1';

  Timer? _timer;

  /// A speaker's page is on screen.
  void pageShown() {
    _timer?.cancel();
    _timer = Timer(quiet, () => unawaited(_used()));
  }

  /// The page or the app was left.
  void pageGone() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _used() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_askedKey) ?? false) return;
    final now = _now();
    final today = '${now.year}-${now.month}-${now.day}';
    var days = prefs.getInt(_daysKey) ?? 0;
    if (prefs.getString(_lastDayKey) != today) {
      days++;
      await prefs.setString(_lastDayKey, today);
      await prefs.setInt(_daysKey, days);
    }
    if (days < daysBefore || !await reviews.possible()) return;
    // Left while the store was being asked: another day.
    if (_timer == null) return;
    // Before the dialog: whatever happens in it, it was the one time.
    await prefs.setBool(_askedKey, true);
    try {
      await reviews.ask();
    } catch (_) {}
  }
}
