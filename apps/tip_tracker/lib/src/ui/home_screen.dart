import 'package:app_core/app_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repository.dart';
import '../domain/periods.dart';
import 'job_edit_screen.dart';
import 'jobs_tab.dart';
import 'settings_tab.dart';
import 'shifts_tab.dart';
import 'stats_tab.dart';

/// Four tabs. Back on any tab but Shifts goes to Shifts; Back on Shifts
/// leaves the app. With no job yet, the first-run job setup is shown.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _tab = 0;
  static const _titles = ['Shifts', 'Stats', 'Jobs', 'Settings'];

  @override
  void initState() {
    super.initState();
    // The tap that launched the app came before this screen did.
    final tap = ref.read(reminderTapProvider);
    if (tap != null) _openFrom(tap);
  }

  /// A tapped "How was your shift?" opens a new shift on that day.
  void _openFrom(String tap) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(reminderTapProvider.notifier).done();
      if (!backToHome(context)) return;
      setState(() => _tab = 0);
      final day = tap.startsWith('log:') ? tap.substring(4) : null;
      final logged = ref.read(allShiftsProvider).value?.any((s) => s.day == day) ?? false;
      if (day != null && !logged) openShiftEditor(context, ref, day: parseDay(day));
    });
  }

  @override
  Widget build(BuildContext context) {
    // The tour points at the first tab, wherever it was replayed from.
    ref.listen(tourControllerProvider.select((t) => t.active), (_, on) {
      if (on) setState(() => _tab = 0);
    });
    ref.listen(reminderTapProvider, (_, tap) {
      if (tap != null) _openFrom(tap);
    });
    final jobs = ref.watch(allJobsProvider).value;
    final hasShifts = ref.watch(allShiftsProvider).value?.isNotEmpty ?? false;
    if (jobs == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (jobs.isEmpty) return const JobEditScreen(firstRun: true);

    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _tab = 0);
      },
      child: Scaffold(
        appBar: _tab == 3 ? null : AppBar(title: Text(_tab == 0 ? ref.watch(appConfigProvider).appName : _titles[_tab])),
        body: IndexedStack(index: _tab, children: const [ShiftsTab(), StatsTab(), JobsTab(), SettingsTab()]),
        bottomNavigationBar: AdDock(
          // An empty list has its own, bigger button for the same thing.
          add: DockedAdd(
            buttonKey: const Key('add-shift'),
            icon: Icons.add,
            label: 'Log shift',
            onPressed: _tab == 0 && hasShifts ? () => openShiftEditor(context, ref) : null,
          ),
          child: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: const [
              NavigationDestination(key: Key('tab-shifts'), icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Shifts'),
              NavigationDestination(key: Key('tab-stats'), icon: Icon(Icons.insights_outlined), selectedIcon: Icon(Icons.insights), label: 'Stats'),
              NavigationDestination(key: Key('tab-jobs'), icon: Icon(Icons.work_outline), selectedIcon: Icon(Icons.work), label: 'Jobs'),
              NavigationDestination(key: Key('tab-settings'), icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Settings'),
            ],
          ),
        ),
      ),
    );
  }
}
