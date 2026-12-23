import 'package:flutter/material.dart';

import '../../ui/glass.dart';
import '../../ui/theme.dart';
import '../../win/cyber/checks.dart';
import '../../win/cyber/lab.dart' show commonPorts;
import '../tools/common.dart' show glassInput;
import 'people_page.dart' show doorWords;

Widget verdictRow(Verdict v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(switch (v.$1) { 0 => Icons.check_circle_rounded, 1 => Icons.info_rounded, _ => Icons.dangerous_rounded }, size: 22, color: switch (v.$1) { 0 => AppColors.green, 1 => AppColors.amber, _ => AppColors.red }),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(v.$2, style: T.title), if (v.$3.isNotEmpty) Text(v.$3, style: T.sub)])),
      ]),
    );

/// Is this e-mail real?
class MailPage extends StatefulWidget {
  const MailPage({super.key});
  @override
  State<MailPage> createState() => _MailPageState();
}

class _MailPageState extends State<MailPage> {
  final c = TextEditingController();
  List<Verdict>? r;
  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bad = r?.any((v) => v.$1 == 2) == true;
    return GlassPage(title: 'Is this e-mail real?', subtitle: 'Reads the hidden lines at the top of a mail, on this Mac only', back: true, children: [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Gmail: open the mail, the three dots, "Show original", copy everything.\nOutlook: File, Properties, copy "Internet headers".', style: T.sub),
          const SizedBox(height: 12),
          TextField(enableIMEPersonalizedLearning: false, controller: c, minLines: 6, maxLines: 12, style: const TextStyle(fontFamily: 'monospace', fontSize: 12), decoration: glassInput('Paste it here')),
          const SizedBox(height: 12),
          GlassButton('Check it', icon: Icons.mark_email_read_rounded, onPressed: () => setState(() => r = readMail(c.text))),
        ]),
      ),
      if (r != null) Glass(tint: bad ? AppColors.red : (r!.any((v) => v.$1 == 1) ? AppColors.amber : AppColors.green), child: Column(children: [for (final v in r!) verdictRow(v)])),
    ]);
  }
}

/// Is my router set up well?
class RouterPage extends StatefulWidget {
  const RouterPage({super.key});
  @override
  State<RouterPage> createState() => _RouterPageState();
}

class _RouterPageState extends State<RouterPage> {
  List<Verdict>? r;
  double step = 0;
  @override
  void initState() {
    super.initState();
    _go();
  }

  Future<void> _go() async {
    setState(() => r = null);
    final x = await checkRouter((v) => mounted ? setState(() => step = v) : null);
    if (mounted) setState(() => r = x);
  }

  @override
  Widget build(BuildContext context) => GlassPage(title: 'Is my router safe?', subtitle: 'The lock of the Wi-Fi and the doors of the router', back: true, onRefresh: _go, children: [
        if (r == null) Glass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Knocking on the router\'s doors…', style: T.title), const SizedBox(height: 12), GlassBar(step)])) else Glass(child: Column(children: [for (final v in r!) verdictRow(v)])),
      ]);
}

/// What is this port? A look-up.
class PortsPage extends StatefulWidget {
  const PortsPage({super.key});
  @override
  State<PortsPage> createState() => _PortsPageState();
}

class _PortsPageState extends State<PortsPage> {
  String q = '';
  @override
  Widget build(BuildContext context) {
    final all = {...commonPorts.keys, ...doorWords.keys}.toList()..sort();
    final l = all.where((p) => q.isEmpty || '$p'.startsWith(q) || '${commonPorts[p] ?? ''} ${doorWords[p]?.$1 ?? ''}'.toLowerCase().contains(q)).toList();
    return GlassPage(title: 'What is this port?', subtitle: '${all.length} doors in plain words', back: true, children: [
      TextField(enableIMEPersonalizedLearning: false, autofocus: true, decoration: glassInput('A number or a word, like 445 or camera', icon: Icons.search_rounded), onChanged: (v) => setState(() => q = v.trim().toLowerCase())),
      Glass(
        child: Column(children: [
          for (final p in l)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 80, child: Text('$p', style: T.num.copyWith(fontSize: 16))),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(doorWords[p]?.$1 ?? commonPorts[p]!, style: T.title), if (doorWords[p] != null) Text(doorWords[p]!.$2, style: T.sub)])),
              ]),
            ),
          if (l.isEmpty) const Text('Not in the list. Ports above 49152 are used for a short time by any program.', style: T.sub),
        ]),
      ),
    ]);
  }
}
