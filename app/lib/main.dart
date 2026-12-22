import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'features/clock/clock_notifier.dart';
import 'features/history/shift_notes_storage.dart';
import 'features/shell/app_shell.dart';
import 'services/platform/platform_services.dart';
import 'theme/cobalt_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  await registerLiveUpdateBackgroundHandler();
  runApp(
    const ProviderScope(
      child: BillableApp(),
    ),
  );
}

class BillableApp extends ConsumerStatefulWidget {
  const BillableApp({super.key});

  @override
  ConsumerState<BillableApp> createState() => _BillableAppState();
}

class _BillableAppState extends ConsumerState<BillableApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ShiftNotesStorage.purgeLegacyCache();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(currentStatusProvider.notifier).refreshStatus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = buildCobaltTheme();
    return MaterialApp(
      title: 'Billable',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      theme: theme,
      darkTheme: theme,
      home: const AppShell(),
    );
  }
}
