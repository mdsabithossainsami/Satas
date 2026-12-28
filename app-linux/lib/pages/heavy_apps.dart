import 'package:flutter/material.dart';

import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import '../win/calm.dart';
import '../win/live.dart';
import '../win/mem_log.dart';
import '../win/sysinfo.dart';
import '../win/windows.dart' show Windows;
import 'system_widgets.dart';

/// "Clear CPU": busy background programs wait their turn. Says what it did, with a way back.
Future<void> calmCpu(BuildContext context) async {
  final m = ScaffoldMessenger.of(context), live = Live.i;
  void say(String s, [SnackBarAction? a]) => m
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(s), duration: Duration(seconds: a == null ? 4 : 7), action: a));
  final before = live.cpu.round();
  final names = await Calm.run(live.apps);
  if (names.isEmpty) {
    final top = [...live.apps.where((a) => !a.critical && !isSatas(a))]..sort((a, b) => b.busy.compareTo(a.busy));
    if (!Windows.canSeeFront) return say('This desktop does not tell Satas which app you are using, so it slows nothing down by itself. Tap an app to change its priority');
    return say(top.isEmpty || top.first.busy < 5
        ? 'The processor is already calm: $before% in use'
        : 'Nothing more to slow down. ${top.first.name} uses ${top.first.busy.round()}%. Turn it off if you do not need it');
  }
  await Future<void>.delayed(const Duration(milliseconds: 2500)); // give the processor time to settle
  final rest = names.length > 2 ? ' and ${names.length - 2} more' : '';
  say('${names.take(2).join(', ')}$rest now wait${names.length == 1 ? 's' : ''} for the app you use. Processor $before% → ${live.cpu.round()}%', SnackBarAction(label: 'Undo', onPressed: () => Calm.undo().then((r) => r.$2 == null ? null : say(r.$2!))));
}

/// The apps that take too much right now, in red, each with a way to stop it.
class HeavyApps extends StatelessWidget {
  final bool cpu, ram;
  const HeavyApps({super.key, this.cpu = false, this.ram = false});

  static List<AppUse> find({required bool cpu, required bool ram}) {
    final total = Live.i.mem?.total ?? 0;
    final l = [
      for (final a in Live.i.apps)
        if (!isSatas(a) && !a.critical && ((cpu && heavyCpu(a.busy)) || (ram && heavyRam(a.memory, total)))) a,
    ];
    double load(AppUse a) => (cpu ? a.busy / 100 : 0) + (ram && total > 0 ? a.memory / total : 0);
    return l..sort((a, b) => load(b).compareTo(load(a)));
  }

  @override
  Widget build(BuildContext context) {
    final l = find(cpu: cpu, ram: ram), total = Live.i.mem?.total ?? 0;
    final what = cpu && ram ? 'the processor or memory' : (cpu ? 'the processor' : 'memory');
    if (l.isEmpty) {
      return Glass(
        child: CardHeader(Icons.check_circle_rounded, AppColors.green, 'No heavy app', subtitle: 'Nothing takes too much of $what right now'),
      );
    }
    return Section(
      Icons.local_fire_department_rounded,
      AppColors.red,
      l.length == 1 ? '1 heavy app' : '${l.length} heavy apps',
      subtitle: 'They take a lot of $what. Tap one for more, or turn it off.',
      children: [
        for (final a in l.take(5))
          AppRow(
            a,
            key: ValueKey(a.key),
            value: cpu && (!ram || heavyCpu(a.busy)) ? '${a.busy.round()}%' : fmtBytes(a.memory),
            sub: [
              if (cpu) '${a.busy.round()}% processor',
              '${fmtBytes(a.memory)} memory',
              if (ram && !cpu && total > 0) '${(a.memory / total * 100).round()}% of all',
            ].join(' • '),
            part: cpu && (!ram || heavyCpu(a.busy)) ? a.busy / 100 : (total == 0 ? 0 : a.memory / total),
            color: AppColors.red,
            onTap: () => AppSheet.open(context, a),
          ),
      ],
    );
  }
}

/// How many processes are being held back, with "Put back".
class CalmNote extends StatefulWidget {
  const CalmNote({super.key});
  @override
  State<CalmNote> createState() => _CalmNoteState();
}

class _CalmNoteState extends State<CalmNote> with LiveState {
  int n = 0, _i = 0;

  @override
  Widget build(BuildContext context) {
    if (_i++ % 4 == 0) n = Calm.count;
    if (n == 0) return const SizedBox();
    return Row(children: [
      Icon(Icons.pause_circle_outline_rounded, size: 16, color: AppColors.sub),
      const SizedBox(width: 8),
      Expanded(child: Text('$n background process${n == 1 ? '' : 'es'} wait for the app you use', style: T.small)),
      TextButton(
        onPressed: () async {
          final (back, err) = await Calm.undo(); // Linux asks for the password here
          _i = 0;
          if (context.mounted) toast(context, err ?? '$back put back to normal');
        },
        child: const Text('Put back'),
      ),
    ]);
  }
}

/// How full the memory is as a colour.
Color ramColor(MemInfo? m) {
  final p = m == null || m.total == 0 ? 0.0 : m.used / m.total;
  return p > 0.9 ? AppColors.red : (p > 0.75 ? AppColors.amber : AppColors.violet);
}
