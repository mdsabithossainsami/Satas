// "Electricity cost" on the Battery tab: what this Mac takes from the socket, in kWh and in the user's own money.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/glass.dart';
import '../ui/motion.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../ui/time_chart.dart';
import '../win/daylog.dart';
import '../win/electric.dart';
import '../win/live.dart';
import 'system_widgets.dart';
import 'tools/common.dart' show glassInput, parseNum;

/// Watts now: what the laptop uses, and what it takes from the socket.
(double, double) wattsNow() {
  final b = Live.i.battery, rate = b.rate / 1000;
  if (b.present && !b.ac) return (math.max(0, -rate).toDouble(), 0);
  if (!b.present) {
    final w = PcWatts.wall(Live.i.cpu);
    return (w, w);
  }
  final use = WattModel.i.guess(Live.i.cpu, Temps.cpuWatts);
  return (use, math.max(0, use + rate) / chargerEfficiency + PcWatts.extra);
}

/// Units and cost so far and to come, from the minute log.
class CostSum {
  final List<DaySum> days;
  CostSum(this.days);
  factory CostSum.read() => CostSum(DayLog.all());
  DaySum? get today => days.isNotEmpty && days.last.day == _key(DateTime.now()) ? days.last : null;
  double get todayWh => today?.v('wallWh') ?? 0;
  double get allWh => days.fold(0, (a, d) => a + d.v('wallWh'));
  double get monthWh => days.where((d) => d.day.startsWith(_key(DateTime.now()).substring(0, 7))).fold(0, (a, d) => a + d.v('wallWh'));

  /// Average of the last 30 finished days that were recorded.
  double? get perDay {
    final l = days.where((d) => d != today).toList();
    if (l.isEmpty) return todayWh > 0 ? todayWh : null;
    final x = l.length > 30 ? l.sublist(l.length - 30) : l;
    return x.fold<double>(0, (a, d) => a + d.v('wallWh')) / x.length;
  }

  /// Days of this month before today that nothing was recorded on (Satas was not there yet, or the Mac was off).
  int get missing {
    final n = DateTime.now(), have = days.map((d) => d.day).toSet();
    return [for (var i = 1; i < n.day; i++) if (!have.contains(_key(DateTime(n.year, n.month, i)))) i].length;
  }

  int get recorded => days.where((d) => d.day.startsWith(_key(DateTime.now()).substring(0, 7))).length;

  /// The whole month until now: what was recorded, and an average day for each day that was not.
  double get soFarWh => monthWh + missing * (perDay ?? 0);

  /// The whole month: until now + an average day for every day to come.
  double? get monthEnd {
    final n = DateTime.now(), p = perDay;
    if (p == null) return null;
    final left = DateTime(n.year, n.month + 1, 0).day - n.day;
    return soFarWh - todayWh + math.max(todayWh, p) + left * p;
  }

  static String _key(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
}

class CostView extends StatefulWidget {
  const CostView({super.key});
  @override
  State<CostView> createState() => _CostViewState();
}

class _CostViewState extends State<CostView> with LiveState {
  int range = 1, rows = 10;

  Widget _field(String label, TextEditingController c, String suffix, {String? hint, bool focus = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: T.small),
          const SizedBox(height: 5),
          TextField(controller: c, autofocus: focus, inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')), LengthLimitingTextInputFormatter(9)], decoration: glassInput(hint ?? label, suffix: suffix)),
        ]),
      );

  static String _num(double? v) => v == null ? '' : (v == v.roundToDouble() ? '${v.round()}' : '$v');

  /// The price of one kWh: typed, or worked out from a bill.
  Future<void> _setPrice() async {
    final cur = TextEditingController(text: Currency.sign), price = TextEditingController(text: _num(Price.own));
    final paid = TextEditingController(), kwh = TextEditingController(text: _num(HomeUse.kwh));
    final ok = await glassSheet<bool>(context, (ctx) => SingleChildScrollView(
          child: StatefulBuilder(builder: (ctx, setS) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('What do you pay?', style: T.big.copyWith(fontSize: 24)),
              const SizedBox(height: 4),
              const Text('Look at your electricity bill. The price is different in every country and home, so Satas uses only what you type here. It stays on this Mac.', style: T.sub),
              const SizedBox(height: 16),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 150,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Currency sign', style: T.small),
                    const SizedBox(height: 5),
                    TextField(controller: cur, inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'[0-9]')), LengthLimitingTextInputFormatter(4)], decoration: glassInput(Currency.region)),
                  ]),
                ),
                const SizedBox(width: 12),
                Expanded(child: _field('Price of one kWh (one unit)', price, 'per kWh', focus: true)),
              ]),
              const SizedBox(height: 8),
              Text('OR LET SATAS WORK IT OUT FROM A BILL', style: T.label),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: _field('Total of the bill', paid, 'for one month')),
                const SizedBox(width: 12),
                Expanded(child: _field('Units on the bill', kwh, 'kWh')),
              ]),
              Align(
                alignment: Alignment.centerLeft,
                child: GlassButton('Work it out', icon: Icons.calculate_rounded, primary: false, onPressed: () {
                  final p = Price.fromBill(parseNum(paid.text), parseNum(kwh.text));
                  if (p == null) return toast(ctx, 'Type the total and the units of one bill first');
                  setS(() => price.text = p.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), ''));
                }),
              ),
              const SizedBox(height: 16),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                const SizedBox(width: 10),
                GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, true)),
              ]),
            ]);
          }),
        ));
    if (ok != true) return;
    Currency.set(cur.text);
    Price.set(parseNum(price.text));
    HomeUse.set(parseNum(kwh.text));
    if (mounted) setState(() {});
  }

  /// Watts of a PC that cannot measure itself, and what else hangs on the same socket.
  Future<void> _setWatts() async {
    final desktop = !live.battery.present;
    final idle = TextEditingController(text: PcWatts.set ? _num(PcWatts.idle) : ''), busy = TextEditingController(text: PcWatts.set ? _num(PcWatts.busy) : '');
    final extra = TextEditingController(text: PcWatts.extra == 0 ? '' : _num(PcWatts.extra));
    final ok = await glassSheet<bool>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(desktop ? 'How much does this Mac take?' : 'More on this socket', style: T.big.copyWith(fontSize: 24)),
          const SizedBox(height: 4),
          Text(
              desktop
                  ? 'A Mac without a battery cannot measure itself, so Satas counts between two numbers. A cheap plug-in power meter shows them exactly. Leave a box empty for a usual desktop.'
                  : 'The battery measures this Mac. Add here what else runs with it, such as a monitor, so that the bill has that in it too.',
              style: T.sub),
          const SizedBox(height: 16),
          if (desktop) _field('Doing nothing', idle, 'watts', hint: '${PcWatts.usualIdle.round()}', focus: true),
          if (desktop) _field('Working hard (a game, a video export)', busy, 'watts', hint: '${PcWatts.usualBusy.round()}'),
          _field('Monitor and other things, together', extra, 'watts', hint: '0'),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            const SizedBox(width: 10),
            GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, true)),
          ]),
        ]));
    if (ok != true) return;
    double? w(TextEditingController c) {
      final v = parseNum(c.text);
      return v == null || v <= 0 || v > 3000 ? null : v;
    }

    PcWatts.save(idle: desktop ? w(idle) : null, busy: desktop ? w(busy) : null, extra: w(extra));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = CostSum.read(), b = live.battery;
    final (use, wall) = wattsNow();
    final price = Price.own;
    final shown = DayLog.last(rangeDays[range]);
    final wh = shown.fold<double>(0, (a, d) => a + d.v('wallWh'));
    final end = s.monthEnd;
    const gap = SizedBox(height: 14);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (price == null) ...[
        Glass(
          tint: AppColors.cyan,
          child: Row(children: [
            Expanded(child: CardHeader(Icons.payments_rounded, AppColors.cyan, 'See it in money', subtitle: 'Type what you pay for one kWh, or the numbers of one bill. Until then Satas shows kWh.')),
            const SizedBox(width: 12),
            GlassButton('Set my price', icon: Icons.edit_rounded, onPressed: _setPrice),
          ]),
        ),
        gap,
      ],
      Glass(
        tint: AppColors.amber,
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('From the socket now', style: T.sub),
              const SizedBox(height: 4),
              RollingText('${b.present ? wall.toStringAsFixed(1) : '≈ ${wall.round()}'} W', style: T.hero),
              const SizedBox(height: 6),
              Text(
                  !b.present
                      ? 'An estimate from how busy the processor is${PcWatts.set ? ', between your own two numbers' : ', for a usual desktop. Your own numbers make it better'}.'
                      : !b.ac
                          ? 'On battery: this Mac uses ${use.toStringAsFixed(1)} W (measured). It costs when you charge again.'
                          : '≈ ${use.toStringAsFixed(1)} W for the Mac${b.rate > 500 ? ' + ${(b.rate / 1000).toStringAsFixed(1)} W into the battery' : ''} + loss in the charger${PcWatts.extra > 0 ? ' + ${PcWatts.extra.round()} W for your other things' : ''}',
                  style: T.sub),
            ]),
          ),
          const SizedBox(width: 16),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(price == null ? 'In an hour' : 'Costs an hour', style: T.sub),
            const SizedBox(height: 4),
            RollingText(costText(wall), style: T.hero.copyWith(fontSize: 34, color: AppColors.amber)),
          ]),
        ]),
      ),
      gap,
      BigStats([
        ('Today', costText(s.todayWh), AppColors.amber),
        ('This month until today', costText(s.soFarWh), AppColors.cyan),
        ('Whole month, estimated', end == null ? '—' : costText(end), AppColors.violet),
        ('A whole year like this', s.perDay == null ? '—' : costText(s.perDay! * 365), AppColors.green),
      ]),
      gap,
      _home(s),
      gap,
      Section(Icons.bar_chart_rounded, AppColors.amber, 'Every day', subtitle: '${price == null ? '' : '${costText(wh)} • '}${units(wh)} • kept for ever', children: [
        RangePicker(range, (i) => setState(() => range = i)),
        const SizedBox(height: 12),
        DayBars(values: fillDays({for (final d in shown) d.day: d.v('wallWh')}, rangeDays[range]), color: AppColors.amber, label: costText),
        const SizedBox(height: 12),
        _row('Day', 'Mac was on', 'On battery', 'kWh', price == null ? '' : 'Cost', true),
        for (final d in shown.reversed.take(rows))
          _row(dayName(d.date), spanText(d.v('on')), b.present ? spanText(d.v('onBat')) : '—', (d.v('wallWh') / 1000).toStringAsFixed(3), price == null ? '' : costText(d.v('wallWh')), false),
        if (shown.isEmpty) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Nothing recorded yet. Satas adds one line a minute while the Mac is on, so the first numbers come soon.', style: T.sub)),
        if (shown.length > rows) TextButton(onPressed: () => setState(() => rows += 60), child: Text('Show more (${shown.length - rows} days)')),
      ]),
      gap,
      _how(),
    ]);
  }

  /// This Mac's part of the electricity of the whole home.
  Widget _home(CostSum s) {
    final home = HomeUse.kwh, mine = (s.monthEnd ?? 0) / 1000, now = DateTime.now();
    final part = home == null ? 0.0 : mine / home;
    return Section(Icons.home_rounded, AppColors.green, 'This Mac in your home bill',
        subtitle: home == null ? 'Type the units of one bill and Satas shows how much of it is this Mac' : 'Your home uses about ${_num(home)} kWh a month',
        trailing: GlassButton(home == null ? 'Add my bill' : 'Change', icon: Icons.edit_rounded, primary: false, onPressed: _setPrice),
        children: [
          if (home != null) ...[
            Row(children: [
              Expanded(child: GlassBar(part.clamp(0, 1).toDouble(), colors: const [AppColors.amber, AppColors.amber], height: 10)),
              const SizedBox(width: 14),
              Text('${(part * 100).toStringAsFixed(part < 0.1 ? 1 : 0)}%', style: T.title),
            ]),
            const SizedBox(height: 12),
          ],
          InfoGrid([
            if (home != null) ('Whole home in a month', '${Price.own == null ? '' : '${costText(home * 1000)} • '}${_num(home)} kWh'),
            ('This Mac in a month', '${Price.own == null ? '' : '${costText(mine * 1000)} • '}${mine.toStringAsFixed(1)} kWh'),
            ('Recorded this month', '${costText(s.monthWh)} on ${s.recorded} of ${now.day} days'),
            ('Recorded in all', costText(s.allWh)),
          ]),
          const SizedBox(height: 10),
          Text(
              'This is only the Mac, not the fridge, lights or heating.'
              '${s.missing > 0 && s.perDay != null ? ' ${s.missing} day${s.missing == 1 ? '' : 's'} of this month ${s.missing == 1 ? 'was' : 'were'} not recorded; for those Satas takes your average day.' : ''}',
              style: T.small),
        ]);
  }

  Widget _row(String a, String b, String c, String d, String e, bool head) {
    final st = head ? T.small : T.sub;
    Widget cell(String t, [TextStyle? x]) => Expanded(child: Text(t, textAlign: TextAlign.right, style: x ?? st));
    return Padding(
      padding: EdgeInsets.symmetric(vertical: head ? 2 : 7),
      child: Row(children: [
        SizedBox(width: 130, child: Text(a, style: head ? T.small : T.body)),
        cell(b),
        cell(c),
        cell(d),
        cell(e, head ? null : T.body.copyWith(fontWeight: FontWeight.w700)),
      ]),
    );
  }

  Widget _how() {
    final p = Price.own, bat = live.battery.present;
    return Section(Icons.receipt_long_rounded, AppColors.cyan, p == null ? 'No price yet' : 'Price: ${money(p)} a kWh', subtitle: 'Your own price and numbers. Change them whenever you like.', children: [
      Wrap(spacing: 10, runSpacing: 10, children: [
        GlassButton(p == null ? 'Set my price' : 'Change my price', icon: Icons.payments_rounded, primary: false, onPressed: _setPrice),
        GlassButton(bat ? 'Add a monitor or other things' : 'Watts of this Mac', icon: Icons.electrical_services_rounded, primary: false, onPressed: _setWatts),
      ]),
      const SizedBox(height: 12),
      Text(
          bat
              ? 'How exact is it? On battery the watts are measured by the battery itself. On the charger no Mac measures the socket, so Satas adds up what goes into the battery (measured), '
                  'what the Mac uses (${WattModel.i.learned || Temps.cpuWatts != null ? 'learned from this Mac' : 'a usual laptop, until it has learned from about 30 minutes on battery'}) and 12% loss in the charger. '
                  'It is an estimate, good enough to see what a day or a month costs. Days are priced at today\'s price; fixed monthly fees are not in it.'
              : 'How exact is it? A desktop Mac has nothing inside that measures the socket. Satas counts between ${PcWatts.idle.round()} W (doing nothing) and ${PcWatts.busy.round()} W (working hard)'
                  '${PcWatts.extra > 0 ? ', plus ${PcWatts.extra.round()} W for your other things' : ''}, by how busy the processor is. A strong graphics card in a game takes more than that. '
                  'Days are priced at today\'s price; fixed monthly fees are not in it.',
          style: T.small.copyWith(height: 1.5)),
    ]);
  }
}
