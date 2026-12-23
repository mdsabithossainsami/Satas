import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'system_widgets.dart' show fmtRate;
import '../win/ps.dart' show openThing, showInFolder;
import '../win/unzip.dart' show makeRunnable;
import '../win/wormhole.dart';
import '../win/ytdlp.dart';
import 'tools/common.dart' show glassInput;

/// Magic Wormhole: send a file to anyone, anywhere, with a short code. End-to-end encrypted.
/// Uses wormhole-william (open source, works with the official `wormhole` app and wormhole.app).
class WormholePage extends StatefulWidget {
  const WormholePage({super.key});
  @override
  State<WormholePage> createState() => _WormholePageState();
}

class _WormholePageState extends State<WormholePage> {
  final w = Wormhole.i, codeIn = TextEditingController(), textIn = TextEditingController();
  bool installing = false;
  String? setup;

  @override
  void dispose() {
    codeIn.dispose();
    textIn.dispose();
    super.dispose();
  }

  Future<void> _install() async {
    setState(() => installing = true);
    try {
      binDir.createSync(recursive: true);
      await Engine.fetchTo('https://github.com/psanford/wormhole-william/releases/latest/download/wormhole-william-darwin-${arm ? 'arm64' : 'amd64'}', Wormhole.exe, (s) => mounted ? setState(() => setup = s) : null);
      makeRunnable(Wormhole.exe.path);
    } catch (e) {
      setup = 'Could not download: ${errText(e)}';
    }
    if (mounted) setState(() => installing = false);
  }

  void _openFolder() {
    Directory(Wormhole.folder).createSync(recursive: true);
    w.got.length == 1 ? showInFolder(w.got.first) : openThing(Wormhole.folder);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: w,
        builder: (context, _) => GlassPage(title: 'Wormhole', subtitle: 'To anyone, anywhere, with a short code • encrypted from end to end', back: true, children: [
          if (!Wormhole.exe.existsSync())
            Glass(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                CardHeader(Icons.download_rounded, AppColors.cyan, 'One-time setup', subtitle: setup ?? 'Satas needs wormhole-william (free, open source, about 9 MB) from its official GitHub page.'),
                const SizedBox(height: 12),
                GlassButton('Install', icon: Icons.download_rounded, busy: installing, onPressed: _install),
              ]),
            )
          else ...[
            if (w.state != HoleState.idle) _now(),
            LayoutBuilder(builder: (context, box) {
              final both = [_send(), _receive()];
              return box.maxWidth < 760
                  ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [both[0], const SizedBox(height: 14), both[1]])
                  : IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: both[0]), const SizedBox(width: 14), Expanded(child: both[1])]));
            }),
          ],
          Glass(
            child: Text('Both sides must stay online until it is done. On the same Wi-Fi it goes straight from one to the other; over the internet it often passes a relay, which sees only scrambled data. '
                'For very big files the slower of the two internet lines sets the speed.', style: T.sub.copyWith(height: 1.5)),
          ),
          Glass(
            onTap: () => PhoneApi.openLink('https://wormhole.app'),
            child: CardHeader(Icons.public_rounded, AppColors.violet, 'The other person is not online now?', subtitle: 'wormhole.app keeps a file for 24 hours and gives you a link. Opens your browser.'),
          ),
        ]),
      );

  Widget _now() {
    final bad = w.state == HoleState.failed, ok = w.state == HoleState.done;
    return Glass(
      tint: bad ? AppColors.red : (ok ? AppColors.green : AppColors.cyan),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(bad ? Icons.error_outline_rounded : (ok ? Icons.check_circle_rounded : Icons.cyclone_rounded), bad ? AppColors.red : (ok ? AppColors.green : AppColors.cyan), bad ? 'It did not work' : w.status,
            subtitle: bad ? w.error : w.what,
            trailing: w.busy ? GlassButton('Cancel', primary: false, onPressed: w.cancel) : IconButton(onPressed: w.clear, icon: const Icon(Icons.close_rounded))),
        if (w.code != null && w.state == HoleState.waiting) ...[
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: SelectableText(w.code!, style: T.big)),
            GlassButton('Copy code', icon: Icons.copy_rounded, onPressed: () => copyText(context, w.code!, 'Code copied')),
          ]),
          const SizedBox(height: 6),
          const Text('Tell the other person this code. It works once.', style: T.sub),
        ],
        if (w.state == HoleState.running) ...[
          const SizedBox(height: 14),
          GlassBar(w.progress),
          const SizedBox(height: 8),
          Text(
              '${(w.progress * 100).round()}% • ${fmtBytes(w.done)} of ${fmtBytes(w.total)}${w.speed > 0 ? ' • ${fmtRate(w.speed)}' : ''}${w.eta == null ? '' : ' • ${fmtDuration(Duration(seconds: w.eta!))} left'}',
              style: T.sub),
        ],
        if (w.text != null) ...[
          const SizedBox(height: 12),
          Row(children: [Expanded(child: SelectableText(w.text!, style: T.body)), GlassButton('Copy', icon: Icons.copy_rounded, primary: false, onPressed: () => copyText(context, w.text!, 'Copied'))]),
        ],
        if (ok && w.got.isNotEmpty) ...[const SizedBox(height: 12), GlassButton('Show it', icon: Icons.folder_open_rounded, onPressed: _openFolder)],
      ]),
    );
  }

  Widget _send() => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.upload_rounded, AppColors.cyan, 'Send', subtitle: 'The other person can use Satas or any Wormhole app'),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 10, children: [
            GlassButton('A file', icon: Icons.insert_drive_file_rounded, onPressed: w.busy
                ? null
                : () async {
                    final f = await openFile();
                    if (f != null) w.send(path: f.path);
                  }),
            GlassButton('A folder', icon: Icons.folder_rounded, primary: false, onPressed: w.busy
                ? null
                : () async {
                    final d = await getDirectoryPath();
                    if (d != null) w.send(path: d);
                  }),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: TextField(enableIMEPersonalizedLearning: false, controller: textIn, decoration: glassInput('Or type a message'))),
            const SizedBox(width: 10),
            GlassButton('Send', icon: Icons.send_rounded, primary: false, onPressed: w.busy ? null : () => textIn.text.trim().isEmpty ? null : w.send(message: textIn.text.trim())),
          ]),
        ]),
      );

  Widget _receive() => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const CardHeader(Icons.download_rounded, AppColors.green, 'Receive', subtitle: r'Goes to Downloads\Satas\Wormhole'),
          const SizedBox(height: 14),
          TextField(enableIMEPersonalizedLearning: false, controller: codeIn, decoration: glassInput('The code, like 7-guitar-revenge'), onSubmitted: (_) => w.receive(codeIn.text)),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 10, children: [
            GlassButton('Receive', icon: Icons.download_rounded, onPressed: w.busy ? null : () => w.receive(codeIn.text)),
            GlassButton('Open folder', icon: Icons.folder_open_rounded, primary: false, onPressed: _openFolder),
          ]),
        ]),
      );
}
