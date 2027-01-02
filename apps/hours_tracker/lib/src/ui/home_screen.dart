import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repository.dart';
import '../domain/time_format.dart';
import 'job_edit_screen.dart';
import 'jobs_tab.dart';
import 'pay_tab.dart';
import 'scenes.dart';
import 'shift_edit_screen.dart';
import 'week_tab.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    // A tapped reminder opens the week, where Clock out is.
    // The tour points at the first tab, wherever it was replayed from.
    ref.listen(tourControllerProvider.select((t) => t.active), (_, on) {
      if (on) setState(() => _tab = 0);
    });
    ref.listen(reminderTapProvider, (_, tap) {
      if (tap == null) return;
      if (backToHome(context)) setState(() => _tab = 0);
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(reminderTapProvider.notifier).done());
    });
    final jobsAsync = ref.watch(jobsProvider);
    final jobs = jobsAsync.value;
    final job = ref.watch(currentJobProvider);

    if (jobs == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (jobs.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(ref.watch(appConfigProvider).appName)),
        body: EmptyState(
          icon: Icons.work_outline,
          scene: jobScene,
          title: 'Add your job',
          body: 'Your hourly rate and overtime rules go here. You can change them later.',
          action: FilledButton(
            key: const Key('add-first-job'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const JobEditScreen())),
            child: const Text('Add job'),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: jobs.length > 1
            ? Semantics(
                // An AppBar title is announced as a heading; say it is a switcher.
                button: true,
                label: 'Switch job',
                child: DropdownButton<int>(
                  key: const Key('job-switcher'),
                  value: job!.id,
                  underline: const SizedBox.shrink(),
                  items: [for (final j in jobs) DropdownMenuItem(value: j.id, child: Text(j.name))],
                  onChanged: (id) => id == null ? null : ref.read(selectedJobIdProvider.notifier).select(id),
                ),
              )
            : Text(job!.name),
        actions: [
          IconButton(
            key: const Key('open-settings'),
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CoreSettingsScreen())),
          ),
        ],
      ),
      body: Column(
        children: [
          const ClockBanner(),
          Expanded(
            child: IndexedStack(index: _tab, children: const [WeekTab(), PayTab(), JobsTab()]),
          ),
        ],
      ),
      bottomNavigationBar: AdDock(
        add: DockedAdd(
          buttonKey: const Key('add-shift'),
          icon: Icons.add,
          label: 'Add shift',
          onPressed: _tab != 0
              ? null
              : () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => ShiftEditScreen(job: ref.read(currentJobProvider)!)),
                ),
        ),
        child: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: const [
            NavigationDestination(key: Key('tab-week'), icon: Icon(Icons.view_week_outlined), label: 'Week'),
            NavigationDestination(key: Key('tab-pay'), icon: Icon(Icons.payments_outlined), label: 'Pay'),
            NavigationDestination(key: Key('tab-jobs'), icon: Icon(Icons.work_outline), label: 'Jobs'),
          ],
        ),
      ),
    );
  }
}

class ClockBanner extends ConsumerWidget {
  const ClockBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(openShiftProvider).value;
    final job = ref.watch(currentJobProvider);
    final jobs = ref.watch(jobsProvider).value ?? const [];

    if (open != null) {
      final openJob = jobs.where((j) => j.id == open.jobId).firstOrNull;
      final brand = BrandColors.of(context);
      return BrandPanel(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: ListTile(
          key: const Key('clock-banner-open'),
          textColor: brand.onBrand,
          leading: const _LivePulse(),
          title: Text(
            'On the clock since ${clock(open.start)}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Row(
            children: [
              Flexible(
                child: Text(
                  openJob?.name ?? '',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: brand.onBrand.withValues(alpha: 0.8)),
                ),
              ),
              Text(' · ', style: TextStyle(color: brand.onBrand.withValues(alpha: 0.8))),
              _EarnedSoFar(start: open.start, rateCents: open.rateCents, color: brand.onBrand),
            ],
          ),
          onTap: openJob == null
              ? null
              : () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ShiftEditScreen(job: openJob, shift: open),
                  ),
                ),
          trailing: FilledButton(
            key: const Key('clock-out'),
            style: FilledButton.styleFrom(backgroundColor: brand.onBrand, foregroundColor: brand.gradient.first),
            onPressed: () async {
              final now = ref.read(clockProvider)();
              final r = await ref.read(repositoryProvider).clockOut(open, now);
              if (!context.mounted) return;
              if (r.ok) {
                showSnack(context, 'Shift saved. Tap it in the week to edit.');
                await ref.read(ratingPrompterProvider).recordCompletedTask();
              } else {
                showSnack(context, r.error!);
              }
            },
            child: const Text('Clock out'),
          ),
        ),
      );
    }
    if (job == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: SizedBox(
        width: double.infinity,
        child: FilledButton.tonalIcon(
          key: const Key('clock-in'),
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text('Clock in to ${job.name}'),
          onPressed: () async {
            final r = await ref.read(repositoryProvider).clockIn(job, ref.read(clockProvider)());
            if (!r.ok && context.mounted) showSnack(context, r.error!);
          },
        ),
      ),
    );
  }
}

/// Pay earned so far on the open shift, at the shift's own rate (overtime
/// is worked out once the shift ends). It ticks up every second while motion
/// is on, each new cent rolling in; with motion off it shows the figure as of
/// the last rebuild.
class _EarnedSoFar extends ConsumerStatefulWidget {
  const _EarnedSoFar({required this.start, required this.rateCents, required this.color});
  final DateTime start;
  final int rateCents;
  final Color color;

  @override
  ConsumerState<_EarnedSoFar> createState() => _EarnedSoFarState();
}

class _EarnedSoFarState extends ConsumerState<_EarnedSoFar> {
  Timer? _tick;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tick?.cancel();
    _tick = Motion.ambient && !Motion.reduced(context)
        ? Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}))
        : null;
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.read(clockProvider)();
    final secs = now.difference(widget.start).inSeconds.clamp(0, 1 << 31);
    final cents = (secs * widget.rateCents / 3600).floor();
    final text = Money.format(cents, currency: ref.watch(coreSettingsProvider).currency);
    return Semantics(
      label: '$text earned so far',
      excludeSemantics: true,
      child: AnimatedSwitcher(
        duration: Motion.of(context, 260),
        transitionBuilder: (child, a) => ClipRect(
          child: SlideTransition(
            position: Tween(
              begin: const Offset(0, 0.6),
              end: Offset.zero,
            ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
            child: FadeTransition(opacity: a, child: child),
          ),
        ),
        child: Text(
          '$text so far',
          key: ValueKey(text),
          style: TextStyle(
            color: widget.color,
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// A dot with a ring that ripples out while the clock runs.
class _LivePulse extends StatefulWidget {
  const _LivePulse();

  @override
  State<_LivePulse> createState() => _LivePulseState();
}

class _LivePulseState extends State<_LivePulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.ambient && !Motion.reduced(context)) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = BrandColors.of(context).accent;
    return SizedBox.square(
      dimension: 36,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) =>
            CustomPaint(painter: _PulsePainter(_c.value, color), child: const Icon(Icons.timer_outlined, size: 18)),
      ),
    );
  }
}

class _PulsePainter extends CustomPainter {
  _PulsePainter(this.t, this.color);
  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    canvas.drawCircle(c, 12 + 8 * t, Paint()..color = color.withValues(alpha: 0.45 * (1 - t)));
    canvas.drawCircle(c, 13, Paint()..color = color.withValues(alpha: 0.35));
  }

  @override
  bool shouldRepaint(_PulsePainter old) => old.t != t;
}
