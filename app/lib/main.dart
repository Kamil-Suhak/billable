import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'features/clock/clock_notifier.dart';
import 'features/clock/clock_screen.dart';
import 'features/history/shift_notes_storage.dart';
import 'services/platform/platform_services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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

class _BillableAppState extends ConsumerState<BillableApp> with WidgetsBindingObserver {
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
      // Re-fetch authoritative status upon returning to foreground
      ref.read(currentStatusProvider.notifier).refreshStatus();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Billable',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF10B981),
          brightness: Brightness.light,
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF0F172A),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF10B981),
          brightness: Brightness.dark,
          surface: const Color(0xFF1E293B),
        ),
      ),
      home: const ClockScreen(),
    );
  }
}
