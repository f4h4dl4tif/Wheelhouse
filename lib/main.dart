import 'dart:async';
import 'dart:ui';

import 'package:flutter/widgets.dart';

import 'app/bootstrap.dart';
import 'core/logging.dart';
import 'ui/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLog.configure();
  final log = AppLog.get('app');
  FlutterError.onError = (details) {
    log.severe('Flutter error: ${details.exceptionAsString()}', details.exception, details.stack);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    log.severe('Uncaught error', error, stack);
    return true;
  };

  final services = await bootstrap();
  runApp(WheelhouseApp(services: services));
  unawaited(startBackgroundWork(services));
}
