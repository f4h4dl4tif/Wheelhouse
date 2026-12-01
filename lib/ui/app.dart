import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../app/services.dart';
import '../library/scanner/scan_models.dart';
import 'debug_snapshot.dart';
import 'shell/device_shell.dart';

class WheelhouseApp extends StatefulWidget {
  const WheelhouseApp({super.key, required this.services});
  final AppServices services;

  @override
  State<WheelhouseApp> createState() => _WheelhouseAppState();
}

class _WheelhouseAppState extends State<WheelhouseApp> {
  final _boundary = GlobalKey();
  final _shell = GlobalKey<DeviceShellState>();
  late final AppLifecycleListener _lifecycle;
  DateTime _pausedAt = DateTime.now();

  AppServices get s => widget.services;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: _persist,
      onPause: _persist,
      onDetach: _persist,
      onResume: _onResume,
    );
    if (DebugSnapshot.enabled) {
      unawaited(DebugSnapshot.run(boundaryKey: _boundary, shellKey: _shell, services: s));
    }
  }

  void _persist() {
    _pausedAt = DateTime.now();
    unawaited(s.playback.persist());
    unawaited(s.settings.flush());
  }

  /// Mobile platforms cannot watch folders; pick up new music on return.
  void _onResume() {
    s.backlight.poke();
    final away = DateTime.now().difference(_pausedAt);
    if ((Platform.isAndroid || Platform.isIOS) && s.settings.value.scanOnLaunch && away > const Duration(minutes: 2)) {
      unawaited(s.scanner.scan(trigger: ScanTrigger.launch));
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Services(
      services: s,
      child: WidgetsApp(
        title: 'Wheelhouse',
        color: const Color(0xFF1B1D22),
        debugShowCheckedModeBanner: false,
        textStyle: const TextStyle(fontFamily: 'WheelHumanist', color: Color(0xFF111111)),
        builder: (context, _) => RepaintBoundary(
          key: _boundary,
          child: DeviceShell(key: _shell, services: s),
        ),
      ),
    );
  }
}
