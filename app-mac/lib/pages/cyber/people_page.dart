import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../ui/glass.dart';
import '../../ui/summary.dart';
import '../../ui/theme.dart';
import '../../win/cyber/lab.dart' show commonPorts, tcpScan;
import '../../win/cyber/people.dart';
import '../../win/cyber/tools.dart';
import 'wifi_page.dart';

(IconData, Color) kindLook(Kind k) => switch (k) {
      Kind.router => (Icons.router_rounded, AppColors.violet),
      Kind.thisPc => (Icons.laptop_windows_rounded, AppColors.cyan),
      Kind.phone => (Icons.smartphone_rounded, AppColors.blue),
      Kind.computer => (Icons.computer_rounded, AppColors.blue),
      Kind.tv => (Icons.tv_rounded, AppColors.pink),
      Kind.printer => (Icons.print_rounded, AppColors.sub),
      Kind.camera => (Icons.videocam_rounded, AppColors.orange),
      Kind.console => (Icons.sports_esports_rounded, AppColors.pink),
      Kind.speaker => (Icons.speaker_rounded, AppColors.pink),
      Kind.smart => (Icons.lightbulb_rounded, AppColors.amber),
      Kind.unknown => (Icons.help_outline_rounded, AppColors.amber),
    };

String _ago(DateTime? t) {
  if (t == null) return '';
  final d = DateTime.now().difference(t);
  return d.inMinutes < 2 ? 'just now' : (d.inMinutes < 60 ? '${d.inMinutes} min ago' : (d.inHours < 24 ? '${d.inHours} h ago' : dayName(t)));
}

/// "Who is on my Wi-Fi", as one bar. Opens the full page.
class PeopleBar extends StatelessWidget {
  final VoidCallback? back; // the page was closed again
  const PeopleBar({super.key, this.back});

  @override
  Widget build(BuildContext context) {
    final l = peopleNow(), now = l.where((p) => p.now).toList(), odd = now.where((p) => !p.known).length;
    return Glass(
      onTap: () async {
        await SubPage.open(context, const PeoplePage());
        back?.call();
      },
      child: Row(children: [
        IconBadge(Icons.wifi_rounded, odd > 0 ? AppColors.amber : AppColors.green, size: 44),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Who is on my Wi-Fi', style: T.title),
            Text(now.isEmpty ? 'Open to look around' : '${now.length} device${now.length == 1 ? '' : 's'} now${odd == 0 ? ', all known to you' : ' • $odd you have not named yet'}', style: T.sub),
          ]),
        ),
        for (final p in now.take(7))
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Tooltip(message: '${p.title} • ${p.ip}', child: IconBadge(kindLook(p.kind).$1, p.known ? kindLook(p.kind).$2 : AppColors.amber, size: 32)),
          ),
        if (now.length > 7) Padding(padding: const EdgeInsets.only(left: 8), child: Text('+${now.length - 7}', style: T.sub)),
        const SizedBox(width: 6),
        const Icon(Icons.chevron_right_rounded, color: AppColors.sub),
      ]),
    );
  }
}

/// Everybody on the Wi-Fi, what each device is, and who talks to which website. All on one page.
class PeoplePage extends StatefulWidget {
  const PeoplePage({super.key});
  @override
  State<PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends State<PeoplePage> {
  List<Person> people = peopleNow();
  double step = -1;
  final watch = TalkWatch();
  String who = '';
  int rows = 25;
  bool old = false;

  @override
  void initState() {
    super.initState();
    readOwnAddresses();
    _look();
    _start();
  }

  @override
  void dispose() {
    watch.stop();
    super.dispose();
  }

  void _start() => watch.start(() => mounted ? setState(() {}) : null);

  Future<void> _look() async {
    setState(() => step = 0);
    try {
      await lookAround((v) => mounted ? setState(() => step = v) : null);
    } catch (_) {}
    if (mounted) {
      setState(() {
        people = peopleNow();
        step = -1;
      });
    }
  }

  Future<void> _open(Person p) async {
    await SubPage.open(context, PersonPage(p));
    if (mounted) setState(() => people = peopleNow());
  }

  @override
  Widget build(BuildContext context) {
    final now = people.where((p) => p.now).toList(), gone = people.where((p) => !p.now).toList(), odd = now.where((p) => !p.known).length;
    final all = watch.talks(people), talks = all.where((t) => who.isEmpty || t.from == who).toList(), from = {for (final t in all) t.from};
    return GlassPage(
      title: 'Who is on my Wi-Fi',
      subtitle: 'Every device, what it is, and which websites are being talked to',
      back: true,
      loading: step >= 0,
      onRefresh: _look,
      children: [
        BigStats([
          ('On the Wi-Fi now', '${now.length}', AppColors.cyan),
          ('Not named yet', '$odd', odd == 0 ? AppColors.green : AppColors.amber),
          ('Websites right now', '${{for (final t in all) t.site.isEmpty ? t.ip : t.site}.length}', AppColors.violet),
        ]),
        if (step >= 0) GlassBar(step),
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.devices_rounded, AppColors.cyan, 'Here now', subtitle: 'Press one to give it a name or to check it. Amber: you have not said whose it is.',
                trailing: GlassButton('Look again', icon: Icons.radar_rounded, primary: false, busy: step >= 0, onPressed: step >= 0 ? null : _look)),
            const SizedBox(height: 6),
            for (final p in now) _person(p),
            if (now.length <= 2) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Only a few? A sleeping phone can be missed, and public Wi-Fi hides its guests from each other.', style: T.small)),
            if (gone.isNotEmpty) TextButton(onPressed: () => setState(() => old = !old), child: Text(old ? 'Hide those who left' : 'Show ${gone.length} seen before')),
            if (old) for (final p in gone) _person(p),
          ]),
        ),
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.swap_horiz_rounded, watch.on ? AppColors.green : AppColors.sub, 'Who talks to which website',
                subtitle: watch.on ? (watch.deep ? 'Live, with the amount of data' : 'Live. Install Wireshark (Cyber Lab, Packet view) to see the amount of data too') : 'Paused',
                trailing: GlassButton(watch.on ? 'Pause' : 'Go on', icon: watch.on ? Icons.pause_rounded : Icons.play_arrow_rounded, primary: false, onPressed: () => setState(() => watch.on ? watch.stop() : _start()))),
            const SizedBox(height: 10),
            if (from.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final f in ['', ...from]) ChoiceChip(label: Text(f.isEmpty ? 'Everybody' : f), selected: who == f, showCheckmark: false, onSelected: (_) => setState(() => who = f)),
                ]),
              ),
            const _TalkHead(),
            for (final t in talks.take(rows)) _talk(t),
            if (talks.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Listening…', style: T.sub)),
            if (talks.length > rows) TextButton(onPressed: () => setState(() => rows += 50), child: Text('Show more (${talks.length - rows})')),
          ]),
        ),
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
            CardHeader(Icons.lightbulb_outline_rounded, AppColors.amber, 'How to read this'),
            SizedBox(height: 10),
            Text(
                'IP address: the house number of a device. 192.168… and 10.… are inside your home, everything else is out on the internet.\n'
                'Website: Satas turns the number into a name, or says whose number it is. "Not named" means no name was heard; it is not a sign of danger.\n'
                'Other devices: Wi-Fi is encrypted for each device, so this Mac sees only its own traffic. To see the websites of a phone of yours, connect that phone to this Mac\'s hotspot; it then shows up here. '
                'Satas does not trick other devices into sending their traffic here.',
                style: T.sub),
          ]),
        ),
      ],
    );
  }

  Widget _person(Person p) {
    final (i, c) = kindLook(p.kind);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => _open(p),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(children: [
          IconBadge(i, !p.now ? AppColors.faint : (p.known ? c : AppColors.amber)),
          const SizedBox(width: 12),
          Expanded(
            flex: 4,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.title, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text([kindName[p.kind]!, if (p.vendor.isNotEmpty) 'made by ${p.vendor}'].join(' • '), style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
          Expanded(flex: 2, child: Text(p.ip, style: T.sub)),
          SizedBox(width: 110, child: Text(p.now ? 'Here now' : _ago(p.last), style: T.small.copyWith(color: p.now ? AppColors.green : null), textAlign: TextAlign.right)),
          const Icon(Icons.chevron_right_rounded, color: AppColors.faint),
        ]),
      ),
    );
  }

  Widget _talk(Talk t) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Expanded(flex: 3, child: Text(t.app.isEmpty ? t.from : '${t.from} • ${t.app}', style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
          const Icon(Icons.arrow_forward_rounded, size: 16, color: AppColors.faint),
          const SizedBox(width: 10),
          Expanded(flex: 3, child: Text(t.site.isEmpty ? 'Not named' : t.site, style: t.site.isEmpty ? T.sub : T.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
          Expanded(flex: 3, child: SelectableText(t.ip, style: T.small, maxLines: 1)),
          SizedBox(width: 90, child: Text(t.bytes == 0 ? '—' : fmtBytes(t.bytes), style: T.sub, textAlign: TextAlign.right)),
        ]),
      );
}

class _TalkHead extends StatelessWidget {
  const _TalkHead();
  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.only(bottom: 4),
        child: Row(children: [
          Expanded(flex: 3, child: Text('From', style: T.small)),
          SizedBox(width: 26),
          Expanded(flex: 3, child: Text('To website', style: T.small)),
          Expanded(flex: 3, child: Text('Its IP address', style: T.small)),
          SizedBox(width: 90, child: Text('Data', style: T.small, textAlign: TextAlign.right)),
        ]),
      );
}

/// Plain words for doors that matter at home.
const doorWords = {
  21: ('File transfer (FTP)', 'Old and not encrypted. Turn it off if nobody uses it.', 2), 22: ('Remote control (SSH)', 'Safe with a strong password. Common on Linux and routers.', 1), //
  23: ('Old remote control (Telnet)', 'Not encrypted and often attacked. Turn it off.', 2), 53: ('Name service (DNS)', 'Normal for a router.', 0), 80: ('Settings page', 'Not encrypted. Normal for routers, printers and cameras at home.', 1), //
  443: ('Settings page (encrypted)', 'Normal.', 0), 445: ('Windows file sharing', 'Normal on a home PC that shares files. Must never be open to the internet.', 1), 135: ('Windows services', 'Normal on every Windows PC. The firewall keeps strangers out.', 0), 139: ('Old Windows file sharing', 'Usually together with 445.', 1), //
  554: ('Camera video', 'Live video of a camera. Make sure it has its own password.', 1), 1900: ('Finding devices (UPnP)', 'Lets apps open doors in the router. Better off if you do not play online games.', 1), 3389: ('Remote Desktop', 'Lets others work on that PC. Turn it off if you do not use it.', 2), //
  5555: ('Android debugging', 'Anyone on the Wi-Fi may control this phone or TV box. Turn off "wireless debugging".', 2), 5900: ('Screen sharing (VNC)', 'Turn it off if you do not use it.', 2), 7547: ('Remote care by your internet company', 'Was attacked before. Keep the router updated.', 1), //
  8080: ('Second settings page', 'Common on cameras and routers.', 1), 8443: ('Second settings page (encrypted)', 'Common.', 0), 9100: ('Printing', 'Normal for a printer.', 0), 8008: ('Chromecast', 'Normal for a TV.', 0), 8009: ('Chromecast', 'Normal for a TV.', 0), 53317: ('LocalSend', 'File sharing is on.', 0), 62078: ('iPhone sync', 'Normal for an iPhone.', 0),
};

/// One device: name it, and see which doors it has open.
class PersonPage extends StatefulWidget {
  final Person p;
  const PersonPage(this.p, {super.key});
  @override
  State<PersonPage> createState() => _PersonPageState();
}

class _PersonPageState extends State<PersonPage> {
  late final label = TextEditingController(text: widget.p.label);
  late bool known = widget.p.known;
  List<int>? open;
  double step = -1;

  @override
  void dispose() {
    label.dispose();
    super.dispose();
  }

  Future<void> _doors() async {
    setState(() => step = 0);
    final r = await tcpScan(widget.p.ip, {...doorWords.keys, ...commonPorts.keys}.toList(), progress: (d, t) => mounted ? setState(() => step = d / t) : null, keepGoing: () => mounted);
    if (mounted) {
      setState(() {
        open = [for (final x in r) x.$1]..sort();
        step = -1;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final (i, c) = kindLook(p.kind);
    return GlassPage(title: p.title, subtitle: '${kindName[p.kind]} • ${p.ip}', back: true, children: [
      InfoGrid([
        ('What it probably is', kindName[p.kind]!),
        ('Made by', p.vendor.isEmpty ? (p.mac.isEmpty ? '' : 'Hidden (phones do this for privacy)') : p.vendor),
        ('Name it gives itself', p.name),
        ('IP address', p.ip),
        ('Hardware address', p.mac),
        ('First seen', p.first == null ? '' : '${dayName(p.first!)}, ${fmtTime(p.first!)}'),
        ('Last seen', p.now ? 'Here now' : _ago(p.last)),
      ]),
      if (p.mac.isNotEmpty)
        Glass(
          tint: known ? AppColors.green : AppColors.amber,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(i, known ? c : AppColors.amber, known ? 'You know this one' : 'Whose is it?', subtitle: 'A name makes strangers stand out'),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: TextField(enableIMEPersonalizedLearning: false, controller: label, decoration: const InputDecoration(hintText: 'My phone, TV, guest…', isDense: true))),
              const SizedBox(width: 10),
              GlassButton('Save', icon: Icons.check_rounded, onPressed: () {
                setPerson(p.mac, label: label.text, mine: true);
                setState(() => known = true);
                toast(context, 'Saved');
              }),
              if (!known) ...[
                const SizedBox(width: 10),
                GlassButton('It is mine', primary: false, onPressed: () {
                  setPerson(p.mac, mine: true);
                  setState(() => known = true);
                }),
              ],
            ]),
          ]),
        ),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.meeting_room_rounded, AppColors.cyan, 'Open doors', subtitle: 'A door ("port") is where others can knock. Few open doors is good.',
              trailing: GlassButton(open == null ? 'Check' : 'Check again', icon: Icons.search_rounded, busy: step >= 0, onPressed: step >= 0 ? null : _doors)),
          if (step >= 0) Padding(padding: const EdgeInsets.only(top: 12), child: GlassBar(step)),
          if (open != null && open!.isEmpty) const Padding(padding: EdgeInsets.only(top: 12), child: Text('No open door was found. That is how it should be.', style: T.body)),
          for (final o in open ?? const <int>[])
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.circle, size: 12, color: switch (doorWords[o]?.$3 ?? 1) { 0 => AppColors.green, 1 => AppColors.amber, _ => AppColors.red }),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${doorWords[o]?.$1 ?? commonPorts[o] ?? 'Not a common one'}  •  $o', style: T.title),
                    Text(doorWords[o]?.$2 ?? 'A program on that device waits here. Search its number on the web to see which ones use it.', style: T.sub),
                  ]),
                ),
              ]),
            ),
          if (open != null && nmapExe() != null) ...[
            const SizedBox(height: 14),
            GlassButton('Look deeper with Nmap', icon: Icons.radar_rounded, primary: false, onPressed: () => SubPage.open(context, WifiWatchPage(start: 1, ip: p.ip))),
          ],
        ]),
      ),
    ]);
  }
}
