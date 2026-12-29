import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import 'home_page.dart';
import 'notes_controller.dart';
import 'sync/sync_service.dart';

class EasilyNotedApp extends StatefulWidget {
  const EasilyNotedApp({
    super.key,
    required this.controller,
    required this.sync,
  });

  final NotesController controller;
  final SyncService sync;

  @override
  State<EasilyNotedApp> createState() => _EasilyNotedAppState();
}

class _EasilyNotedAppState extends State<EasilyNotedApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      // iOS may suspend the app at any point after it leaves the foreground.
      onInactive: widget.controller.settle,
      // Closing the window on desktop waits for this to finish.
      onExitRequested: () async {
        await widget.sync.finish();
        return AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  ThemeData _theme(Brightness brightness) => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: Colors.amber,
      brightness: brightness,
    ),
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'EasilyNoted',
    debugShowCheckedModeBanner: false,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: HomePage(controller: widget.controller, sync: widget.sync),
  );
}
