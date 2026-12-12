import 'package:material_ui/material_ui.dart';

import 'src/app.dart';
import 'src/platform/device_platform.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // iPhone, iPhone app on a Mac, or Android: decides the wording of the
  // network hints. One quick channel call, bounded to a second.
  final platform = await ChannelDevicePlatform.detect();
  runApp(StRebornApp(services: AppServices(platform: platform)));
}
