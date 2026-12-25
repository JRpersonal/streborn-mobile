import 'package:flutter_test/flutter_test.dart';
import 'package:streborn_mobile/src/app_version.dart';
import 'package:streborn_mobile/src/ui/about_screen.dart';

void main() {
  test('the feedback mail names app version and system, with real spaces', () {
    final uri = AboutScreen.feedbackMail('ios Version 27.3 (Build 24D1)');
    expect(uri.scheme, 'mailto');
    expect(uri.path, AboutScreen.feedbackAddress);
    // Mail apps show a "+" as a plus sign, so spaces have to be %20.
    expect(uri.toString(), isNot(contains('+')));
    expect(uri.queryParameters['subject'], 'ST Reborn app feedback');
    expect(uri.queryParameters['body'],
        endsWith('ST Reborn $appVersion, ios Version 27.3 (Build 24D1)'));
  });
}
