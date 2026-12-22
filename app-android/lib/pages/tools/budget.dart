import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api.dart';
import '../../core/store.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import 'common.dart';

const _spendCats = <(String, IconData)>[
  ('Food', Icons.restaurant_rounded),
  ('Transport', Icons.directions_bus_rounded),
  ('Bills', Icons.receipt_long_rounded),
  ('Rent', Icons.home_rounded),
  ('Shopping', Icons.shopping_bag_rounded),
  ('Mobile & internet', Icons.wifi_rounded),
  ('Health', Icons.medical_services_rounded),
  ('Education', Icons.school_rounded),
  ('Family', Icons.family_restroom_rounded),
  ('Fun', Icons.celebration_rounded),
  ('Other', Icons.more_horiz_rounded),
];
const _incomeCats = <(String, IconData)>[
  ('Salary', Icons.work_rounded),
  ('Business', Icons.storefront_rounded),
  ('Pocket money', Icons.wallet_rounded),
  ('Gift', Icons.card_giftcard_rounded),
  ('Other', Icons.more_horiz_rounded),
];

/// The currency sign for the country set on this phone.
String homeCurrency() {
  final c = Platform.localeName.split('.').first.split(RegExp('[_-]')).last.toUpperCase();
  const signs = {'BD': '৳', 'IN': '₹', 'PK': '₨', 'NP': '₨', 'LK': '₨', 'GB': '£', 'JP': '¥', 'CN': '¥', 'KR': '₩', 'TR': '₺', 'RU': '₽', 'UA': '₴', 'NG': '₦', 'PH': '₱', 'VN': '₫', 'BR': r'R$'};
  const euro = {'DE', 'FR', 'IT', 'ES', 'NL', 'BE', 'AT', 'IE', 'PT', 'FI', 'GR', 'SK', 'SI', 'EE', 'LV', 'LT', 'LU', 'MT', 'CY', 'HR'};
  return signs[c] ?? (euro.contains(c) ? '€' : r'$');
}

/// Only the currency sign: no digits, dots, commas or spaces. Empty → the sign of this phone's country.
String cleanCurrency(String s) {
  final t = s.replaceAll(RegExp(r'[0-9০-৯.,\s]'), '');
  return t.isEmpty ? homeCurrency() : (t.length > 4 ? t.substring(0, 4) : t);
}

IconData _catIcon(String c, bool income) =>
    (income ? _incomeCats : _spendCats).firstWhere((e) => e.$1 == c, orElse: () => ('', Icons.more_horiz_rounded)).$2;

/// Money in and out per month, with a spending limit and categories.
class BudgetPage extends StatefulWidget {
  const BudgetPage({super.key});
  @override
  State<BudgetPage> createState() => _BudgetPageState();
}

class _BudgetPageState extends State<BudgetPage> {
  final store = JsonList('budget');
  double? limit;
  String cur = homeCurrency();
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await store.load();
    final r = await Future.wait<Object?>([Store.json('budget_limit'), Store.json('currency')]);
    if (!mounted) return;
    setState(() {
      limit = (r[0] as num?)?.toDouble();
      if (r[1] is String && (r[1] as String).isNotEmpty) {
        // Old versions let numbers into the currency box (e.g. "৳5000"), which made every amount look wrong.
        // Keep only the sign, and if no limit was set, that number was meant to be the limit.
        final raw = r[1] as String;
        cur = cleanCurrency(raw);
        if (cur != raw) {
          final n = parseNum(raw);
          if (limit == null && n != null && n > 0) {
            limit = n;
            Store.setJson('budget_limit', n);
          }
          Store.setJson('currency', cur);
        }
      }
    });
  }

  /// Money is added up in paisa/cents (whole numbers), so 0.1 + 0.2 never turns into 0.30000000004.
  static int cents(Object? v) => v is num ? (v * 100).round() : 0;

  /// ৳ and ₹ use the South Asian grouping (1,00,000); other currencies use 100,000.
  String money(num v, {bool isCents = false}) {
    final c = isCents ? v.round() : cents(v);
    final neg = c < 0;
    final whole = (c.abs() ~/ 100).toString();
    final frac = c.abs() % 100;
    final lakh = cur.contains('৳') || cur.contains('₹') || cur.toLowerCase().contains('tk') || cur.toLowerCase().contains('rs');
    final b = StringBuffer();
    for (var i = 0; i < whole.length; i++) {
      final left = whole.length - i;
      if (i > 0 && (lakh ? (left == 3 || (left > 3 && (left - 3) % 2 == 0)) : left % 3 == 0)) b.write(',');
      b.write(whole[i]);
    }
    return '${neg ? '-' : ''}$cur$b${frac == 0 ? '' : '.${frac.toString().padLeft(2, '0')}'}';
  }

  Future<void> _edit([Json? t, bool startIncome = false]) async {
    var income = t == null ? startIncome : t['type'] == 'in';
    final amount = TextEditingController(text: t == null ? '' : plainNum(t['amount'] as num));
    final note = TextEditingController(text: '${t?['note'] ?? ''}');
    var cat = '${t?['cat'] ?? (income ? 'Salary' : 'Food')}';
    var date = DateTime.tryParse('${t?['date'] ?? ''}') ?? DateTime.now();
    final res = await glassSheet<String>(context, (ctx) => StatefulBuilder(builder: (ctx, setS) {
          final cats = income ? _incomeCats : _spendCats;
          if (!cats.any((c) => c.$1 == cat)) cat = cats.first.$1;
          return SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(t == null ? 'Add' : 'Edit', style: T.big.copyWith(fontSize: 22)),
              const SizedBox(height: 12),
              Segmented(options: const ['Spent', 'Received'], selected: income ? 1 : 0, onChanged: (i) => setS(() => income = i == 1)),
              const SizedBox(height: 10),
              TextField(enableIMEPersonalizedLearning: false, 
                controller: amount,
                autofocus: t == null,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: T.big.copyWith(fontSize: 26),
                decoration: glassInput('Amount', icon: income ? Icons.south_west_rounded : Icons.north_east_rounded),
              ),
              const SizedBox(height: 10),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final c in cats)
                  ChoiceChip(
                    selected: cat == c.$1,
                    onSelected: (_) => setS(() => cat = c.$1),
                    avatar: Icon(c.$2, size: 16, color: cat == c.$1 ? const Color(0xFF07101F) : AppColors.sub),
                    label: Text(c.$1),
                    showCheckmark: false,
                    selectedColor: income ? AppColors.green : AppColors.amber,
                    backgroundColor: Colors.white.withValues(alpha: 0.06),
                    labelStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: cat == c.$1 ? const Color(0xFF07101F) : AppColors.text),
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                  ),
              ]),
              const SizedBox(height: 10),
              TextField(enableIMEPersonalizedLearning: false, controller: note, style: T.body, textCapitalization: TextCapitalization.sentences, decoration: glassInput('Note (optional)')),
              const SizedBox(height: 10),
              GlassButton(niceDate(date, year: true), icon: Icons.event_rounded, primary: false, onPressed: () async {
                final d = await pickDate(ctx, date);
                if (d != null) setS(() => date = d);
              }),
              const SizedBox(height: 14),
              Row(children: [
                if (t != null) ...[
                  Expanded(child: GlassButton('Delete', primary: false, icon: Icons.delete_outline_rounded, onPressed: () => Navigator.pop(ctx, 'delete'))),
                  const SizedBox(width: 10),
                ],
                Expanded(child: GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, 'save'))),
              ]),
            ]),
          );
        }));
    final parsed = parseNum(amount.text);
    final v = parsed == null ? null : cents(parsed) / 100;
    if (res == 'save' && (v == null || v <= 0)) {
      if (mounted) toast(context, amount.text.trim().isEmpty ? 'Type an amount to save' : 'That amount is not a number');
      return;
    }
    if (res == 'delete' && t != null) {
      if (!mounted || !await confirmDelete(context, 'this entry')) return;
      setState(() => store.items.remove(t));
    } else if (res == 'save' && v != null && v > 0) {
      setState(() {
        if (t != null) store.items.remove(t);
        store.items.add({'id': t?['id'] ?? newId(), 'type': income ? 'in' : 'out', 'amount': v, 'cat': cat, 'note': note.text.trim(), 'date': dKey(date)});
        month = DateTime(date.year, date.month);
      });
    } else {
      return;
    }
    store.save();
  }

  /// Big amounts shrink to fit instead of breaking onto a second line.
  Widget _fit(Widget w) => FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: w);

  Future<void> _settings() async {
    final l = TextEditingController(text: limit == null ? '' : plainNum(limit!));
    final c = TextEditingController(text: cur);
    final ok = await glassSheet<bool>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Budget settings', style: T.big.copyWith(fontSize: 22)),
          const SizedBox(height: 14),
          const Text('Monthly spending limit', style: T.small),
          const SizedBox(height: 6),
          TextField(enableIMEPersonalizedLearning: false, controller: l, keyboardType: TextInputType.number, style: T.num, decoration: glassInput('Monthly spending limit (empty = none)', icon: Icons.savings_rounded)),
          const SizedBox(height: 12),
          const Text('Currency sign (only the sign, no numbers)', style: T.small),
          const SizedBox(height: 6),
          TextField(
              enableIMEPersonalizedLearning: false,
              controller: c,
              maxLength: 4,
              inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'[0-9০-৯.,\s]'))],
              style: T.num,
              decoration: glassInput('৳, \$, ₹, €…', icon: Icons.currency_exchange_rounded)),
          const SizedBox(height: 14),
          GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, true)),
        ]));
    if (ok != true) return;
    final typed = l.text.trim();
    final newLimit = typed.isEmpty ? null : parseNum(typed);
    if (typed.isNotEmpty && (newLimit == null || newLimit < 0)) {
      if (mounted) toast(context, 'The limit is not a number, so it was not changed');
      return;
    }
    setState(() {
      limit = newLimit == null || newLimit == 0 ? null : cents(newLimit) / 100;
      cur = cleanCurrency(c.text);
    });
    Store.setJson('budget_limit', limit);
    Store.setJson('currency', cur);
  }

  @override
  Widget build(BuildContext context) {
    final key = dKey(month).substring(0, 7);
    final list = store.items.where((t) => '${t['date']}'.startsWith(key)).toList()..sort((a, b) => '${b['date']}'.compareTo('${a['date']}'));
    // all sums in cents (whole numbers) so they are exact
    int sum(Iterable<Json> l, String type) => l.where((t) => t['type'] == type).fold(0, (a, t) => a + cents(t['amount']));
    final spentC = sum(list, 'out'), gotC = sum(list, 'in');
    final before = store.items.where((t) => '${t['date']}'.compareTo(key) < 0);
    final carriedC = sum(before, 'in') - sum(before, 'out'); // money left from earlier months
    final totalC = carriedC + gotC - spentC;
    final spent = spentC / 100, got = gotC / 100;
    final byCat = <String, double>{};
    final byCatC = <String, int>{};
    for (final t in list.where((t) => t['type'] == 'out')) {
      byCatC['${t['cat']}'] = (byCatC['${t['cat']}'] ?? 0) + cents(t['amount']);
    }
    byCatC.forEach((k, v) => byCat[k] = v / 100);
    final cats = byCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final now = DateTime.now();
    final isThisMonth = month.year == now.year && month.month == now.month;
    final daysIn = DateTime(month.year, month.month + 1, 0).day;
    final daysLeft = isThisMonth ? daysIn - now.day + 1 : 0;
    final byDay = <String, List<Json>>{};
    for (final t in list) {
      byDay.putIfAbsent('${t['date']}', () => []).add(t);
    }
    return GlassPage(
      title: 'Budget',
      subtitle: 'Track what comes in and goes out',
      back: true,
      actions: [IconButton(tooltip: 'Settings', onPressed: _settings, icon: Icon(Icons.tune_rounded, color: AppColors.text))],
      children: [
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              IconButton(onPressed: () => setState(() => month = DateTime(month.year, month.month - 1)), icon: Icon(Icons.chevron_left_rounded, color: AppColors.text)),
              Expanded(child: Text('${monthsLong[month.month - 1]} ${month.year}', style: T.title, textAlign: TextAlign.center)),
              IconButton(onPressed: () => setState(() => month = DateTime(month.year, month.month + 1)), icon: Icon(Icons.chevron_right_rounded, color: AppColors.text)),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: _fit(Stat('Received', money(got), color: AppColors.green))),
              const SizedBox(width: 8),
              Expanded(child: _fit(Stat('Spent', money(spent), color: AppColors.amber))),
              const SizedBox(width: 8),
              Expanded(child: _fit(Stat('This month', money(gotC - spentC, isCents: true), color: gotC - spentC < 0 ? AppColors.red : AppColors.cyan))),
            ]),
            if (carriedC != 0) ...[
              const SizedBox(height: 10),
              KV('Left from earlier months', money(carriedC, isCents: true), color: carriedC < 0 ? AppColors.red : null),
              KV('Total balance now', money(totalC, isCents: true), color: totalC < 0 ? AppColors.red : AppColors.green),
            ],
            if (limit != null && limit! > 0) ...[
              const SizedBox(height: 14),
              GlassBar((spent / limit!).clamp(0, 1), colors: spentC > cents(limit) ? [AppColors.orange, AppColors.red] : [AppColors.green, AppColors.amber]),
              const SizedBox(height: 6),
              Text(
                spentC > cents(limit)
                    ? 'Over your ${money(limit!)} limit by ${money(spentC - cents(limit), isCents: true)}'
                    : '${money(cents(limit) - spentC, isCents: true)} left of ${money(limit!)}'
                        '${daysLeft > 0 ? ' • about ${money(((cents(limit) - spentC) / daysLeft).floor(), isCents: true)} a day for $daysLeft day${daysLeft == 1 ? '' : 's'}' : ''}',
                style: T.small.copyWith(color: spentC > cents(limit) ? AppColors.red : AppColors.text),
              ),
            ] else ...[
              const SizedBox(height: 10),
              GestureDetector(onTap: _settings, child: Text('Set a monthly spending limit  ›', style: T.small.copyWith(color: AppColors.cyan))),
            ],
          ]),
        ),
        Row(children: [
          Expanded(child: GlassButton('Spent', icon: Icons.north_east_rounded, onPressed: _edit)),
          const SizedBox(width: 10),
          Expanded(
            child: GlassButton('Received', icon: Icons.south_west_rounded, primary: false, onPressed: () => _edit(null, true)),
          ),
        ]),
        if (cats.isNotEmpty)
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const CardHeader(Icons.pie_chart_rounded, AppColors.amber, 'Where it went'),
              const SizedBox(height: 10),
              for (final c in cats)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(children: [
                    Icon(_catIcon(c.key, false), size: 18, color: AppColors.amber),
                    const SizedBox(width: 10),
                    SizedBox(width: 110, child: Text(c.key, style: T.body, overflow: TextOverflow.ellipsis)),
                    Expanded(child: GlassBar(c.value / cats.first.value, height: 6, colors: [AppColors.amber, AppColors.orange])),
                    const SizedBox(width: 10),
                    SizedBox(width: 92, child: Text(money(c.value), style: T.sub, textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    SizedBox(width: 40, child: Text('${spentC == 0 ? 0 : (byCatC[c.key]! * 100 / spentC).round()}%', style: T.small, textAlign: TextAlign.right)),
                  ]),
                ),
            ]),
          ),
        if (list.isEmpty)
          const EmptyHint(Icons.account_balance_wallet_rounded, 'Nothing this month', 'Add what you spend and receive to see where your money goes.')
        else
          for (final d in byDay.keys)
            Glass(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(niceDate(DateTime.parse(d)), style: T.small),
                for (final t in byDay[d]!)
                  InkWell(
                    onTap: () => _edit(t),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(children: [
                        IconBadge(_catIcon('${t['cat']}', t['type'] == 'in'), t['type'] == 'in' ? AppColors.green : AppColors.amber, size: 34),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${t['cat']}', style: T.body.copyWith(fontWeight: FontWeight.w700)),
                            if ('${t['note']}'.isNotEmpty) Text('${t['note']}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                          ]),
                        ),
                        Text('${t['type'] == 'in' ? '+' : '-'}${money(t['amount'] as num)}',
                            style: T.num.copyWith(fontSize: 15, color: t['type'] == 'in' ? AppColors.green : AppColors.text)),
                      ]),
                    ),
                  ),
              ]),
            ),
      ],
    );
  }
}
