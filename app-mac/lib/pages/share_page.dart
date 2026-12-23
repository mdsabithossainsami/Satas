import 'dart:ui';

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../services/localsend.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'system_widgets.dart' show fmtRate;

class SharePage extends StatefulWidget {
  /// Opened from the Home button (with a back arrow).
  final bool back;
  const SharePage({super.key, this.back = false});

  /// True while the Share page is open, so an incoming transfer does not open it twice.
  static bool visible = false;
  @override
  State<SharePage> createState() => _SharePageState();
}

class _SharePageState extends State<SharePage> {
  final ls = LocalSend.instance;

  @override
  void initState() {
    super.initState();
    SharePage.visible = true;
  }

  @override
  void dispose() {
    SharePage.visible = false;
    super.dispose();
  }

  IconData _typeIcon(String t) => switch (t) {
        'mobile' => Icons.smartphone_rounded,
        'desktop' => Icons.laptop_windows_rounded,
        'web' => Icons.language_rounded,
        'server' => Icons.dns_rounded,
        'headless' => Icons.terminal_rounded,
        _ => Icons.devices_rounded,
      };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ls,
      builder: (context, _) {
        final peers = ls.peerList;
        if (!ls.started) {
          return GlassPage(
            title: 'LocalSend',
            subtitle: 'Files over your own Wi-Fi, encrypted, without the internet',
            back: widget.back,
            children: [_powerCard(), _offHint()],
          );
        }
        return GlassPage(
          title: 'LocalSend',
          subtitle: 'Files over your own Wi-Fi, encrypted, without the internet',
          back: widget.back,
          onRefresh: ls.scan,
          children: [
            _powerCard(),
            _meCard(),
            if (ls.error != null)
              Glass(
                tint: AppColors.red,
                child: Row(children: [
                  const Icon(Icons.warning_amber_rounded, color: AppColors.red),
                  const SizedBox(width: 12),
                  Expanded(child: Text(ls.error!, style: T.sub)),
                ]),
              ),
            SectionLabel(
              'Nearby devices',
              trailing: GestureDetector(
                onTap: ls.scan,
                child: Row(children: [
                  if (ls.scanning)
                    const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6))
                  else
                    Icon(Icons.radar_rounded, size: 15, color: AppColors.cyan),
                  const SizedBox(width: 6),
                  Text(ls.scanning ? 'Searching…' : 'Search again', style: T.small.copyWith(color: AppColors.cyan)),
                ]),
              ),
            ),
            if (peers.isEmpty)
              const EmptyHint(
                Icons.wifi_tethering_rounded,
                'Looking for devices…',
                'Open LocalSend (or Satas) on the phone or other computer. Both must be on the same Wi-Fi. If nothing shows up, the firewall may be in the way: allow port 53317 (TCP and UDP) in it.',
              )
            else
              for (final p in peers) _peerTile(p),
            if (ls.transfers.isNotEmpty) const SectionLabel('Transfers'),
            for (final t in ls.transfers.take(20)) _transferTile(t),
          ],
        );
      },
    );
  }

  bool busy = false;

  Future<void> _power(bool on) async {
    setState(() => busy = true);
    await Store.setFlag('ls_on', on);
    on ? await ls.start() : await ls.stop();
    if (mounted) setState(() => busy = false);
  }

  /// LocalSend on/off. Off = nothing listening, nobody on the Wi-Fi can see this Mac.
  Widget _powerCard() => Glass(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Row(children: [
          IconBadge(ls.started ? Icons.wifi_tethering_rounded : Icons.wifi_tethering_off_rounded, ls.started ? AppColors.green : AppColors.faint,
              size: 42),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(ls.started ? 'LocalSend is on' : 'LocalSend is off', style: T.title),
              Text(ls.started ? 'Others on this Wi-Fi can see and send to you' : 'Hidden: nothing is listening on the network',
                  style: T.small),
            ]),
          ),
          if (busy)
            const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
          else
            Switch(value: ls.started, onChanged: _power),
        ]),
      );

  Widget _offHint() => const EmptyHint(
        Icons.lock_rounded,
        'Private by default',
        'Turn LocalSend on only when you want to send or receive files. It works with the LocalSend app on Windows, Mac, Linux, Android and iPhone. '
            'Transfers are encrypted (HTTPS) and stay inside your Wi-Fi.',
      );

  Widget _meCard() => Glass(
        tint: AppColors.violet,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            IconBadge(Icons.wifi_tethering_rounded, AppColors.violet, size: 46),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(ls.alias, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text('${ls.myIp ?? 'No Wi-Fi'} • port ${LocalSend.port}', style: T.small),
              ]),
            ),
            IconButton(onPressed: _rename, icon: const Icon(Icons.edit_rounded, size: 19, color: AppColors.sub)),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Pill(ls.error == null ? (ls.secure ? 'Encrypted (HTTPS)' : 'Visible') : 'Not receiving', ls.error == null ? AppColors.green : AppColors.red,
                icon: ls.error == null ? Icons.lock_rounded : Icons.block_rounded),
            const Spacer(),
            const Text('Auto-accept', style: T.sub),
            const SizedBox(width: 6),
            Switch(value: ls.autoAccept, onChanged: ls.setAutoAccept),
          ]),
          const SizedBox(height: 2),
          GestureDetector(
            onTap: PhoneApi.openDownloads,
            child: Text('Received files go to Downloads/Satas/LocalSend  ›', style: T.small.copyWith(color: AppColors.cyan)),
          ),
        ]),
      );

  Future<void> _rename() async {
    final c = TextEditingController(text: ls.alias);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Device name'),
        content: TextField(enableIMEPersonalizedLearning: false, controller: c, autofocus: true, decoration: const InputDecoration(hintText: 'Name others will see')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
        ],
      ),
    );
    if (v != null) ls.setAlias(v);
  }

  Widget _peerTile(Peer p) => Glass(
        onTap: () => _sendSheet(p),
        padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
        child: Row(children: [
          IconBadge(_typeIcon(p.deviceType), AppColors.cyan, size: 46),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.alias, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text('${p.deviceModel.isEmpty ? p.deviceType : p.deviceModel} • ${p.ip}', style: T.small),
            ]),
          ),
          Pill('Send', AppColors.cyan, icon: Icons.send_rounded),
        ]),
      );

  void _sendSheet(Peer p) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
            decoration: BoxDecoration(
              color: const Color(0xFF151A36).withValues(alpha: 0.85),
              border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.12))),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4)))),
              const SizedBox(height: 16),
              Text('Send to ${p.alias}', style: T.num),
              const SizedBox(height: 16),
              _sheetOption(ctx, Icons.photo_library_rounded, AppColors.pink, 'Photos & videos', () => _pick(p, FileType.media)),
              _sheetOption(ctx, Icons.folder_rounded, AppColors.amber, 'Files', () => _pick(p, FileType.any)),
              _sheetOption(ctx, Icons.create_new_folder_rounded, AppColors.cyan, 'A whole folder', () => _folder(p)),
              _sheetOption(ctx, Icons.chat_bubble_rounded, AppColors.green, 'Text message', () => _text(p)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _sheetOption(BuildContext ctx, IconData icon, Color c, String label, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Glass(
          radius: 18,
          padding: const EdgeInsets.all(14),
          onTap: () {
            Navigator.pop(ctx);
            onTap();
          },
          child: Row(children: [IconBadge(icon, c), const SizedBox(width: 14), Text(label, style: T.title)]),
        ),
      );

  Future<void> _pick(Peer p, FileType type) async {
    final groups = switch (type) {
      FileType.image => [const XTypeGroup(label: 'Pictures', extensions: ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'bmp'])],
      FileType.video => [const XTypeGroup(label: 'Videos', extensions: ['mp4', 'mkv', 'webm', 'mov', 'avi'])],
      _ => <XTypeGroup>[],
    };
    final picked = await openFiles(acceptedTypeGroups: groups);
    if (picked.isEmpty) return;
    final files = <(String, int, String)>[];
    for (final f in picked) {
      files.add((f.name, await f.length(), f.path));
    }
    await _send(p, files);
  }

  /// A whole folder, with the folders in it.
  Future<void> _folder(Peer p) async {
    final d = await getDirectoryPath();
    if (d == null) return;
    final up = Directory(d).parent.path, files = <(String, int, String)>[];
    await for (final f in Directory(d).list(recursive: true, followLinks: false).handleError((_) {})) {
      if (f is File) files.add((f.path.substring(up.length).replaceAll('\\', '/').replaceFirst(RegExp('^/'), ''), await f.length(), f.path));
    }
    if (files.isEmpty) return mounted ? toast(context, 'The folder is empty') : null;
    await _send(p, files);
  }

  Future<void> _send(Peer p, List<(String, int, String)> files) async {
    final t = await ls.sendFiles(p, files);
    if (mounted && t.state == TransferState.done) toast(context, 'Sent ${files.length} file${files.length == 1 ? '' : 's'} to ${p.alias}');
    if (mounted && t.state != TransferState.done && t.error != null) toast(context, t.error!);
  }

  Future<void> _text(Peer p) async {
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Message to ${p.alias}'),
        content: TextField(enableIMEPersonalizedLearning: false, controller: c, autofocus: true, minLines: 2, maxLines: 6, decoration: const InputDecoration(hintText: 'Type or paste text')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Send')),
        ],
      ),
    );
    if (v == null || v.trim().isEmpty) return;
    final t = await ls.sendText(p, v);
    if (mounted) toast(context, t.state == TransferState.done ? 'Message sent' : (t.error ?? 'Not delivered'));
  }

  Widget _transferTile(Transfer t) {
    final (label, color) = switch (t.state) {
      TransferState.waiting => ('Waiting for accept…', AppColors.amber),
      TransferState.running => ('${(t.progress * 100).toStringAsFixed(0)}% • ${fmtBytes(t.bytesDone)} of ${fmtBytes(t.total)} • ${fmtRate(t.speed)}${t.eta == null ? '' : ' • ${fmtDuration(Duration(seconds: t.eta!))} left'}', AppColors.cyan),
      TransferState.done => ('${t.incoming ? 'Received' : 'Sent'}${t.secs > 0.5 ? ' • ${fmtRate(t.total / t.secs)}' : ''}', AppColors.green),
      TransferState.declined => ('Declined', AppColors.red),
      TransferState.failed => (t.error ?? 'Failed', AppColors.red),
      TransferState.cancelled => ('Cancelled', AppColors.faint),
    };
    final names = t.files.map((f) => f.name).join(', ');
    return Glass(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconBadge(t.incoming ? Icons.call_received_rounded : Icons.call_made_rounded, t.incoming ? AppColors.green : AppColors.cyan, size: 34),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${t.incoming ? 'From' : 'To'} ${t.peerName}', style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(t.message != null && t.files.first.type.startsWith('text/') ? '“${t.message}”' : '${t.files.length} file${t.files.length == 1 ? '' : 's'} • ${fmtBytes(t.total)} • $names',
                  style: T.small, maxLines: 2, overflow: TextOverflow.ellipsis),
            ]),
          ),
          Text(fmtTime(t.started), style: T.small),
        ]),
        const SizedBox(height: 10),
        if (t.state == TransferState.running) ...[GlassBar(t.progress), const SizedBox(height: 8)],
        Row(children: [
          Text(label, style: T.small.copyWith(color: color, fontWeight: FontWeight.w800)),
          const Spacer(),
          if (t.state == TransferState.running)
            GestureDetector(onTap: () => ls.cancel(t), child: Text('Cancel', style: T.small.copyWith(color: AppColors.red))),
          if (t.state == TransferState.done && t.incoming && t.files.any((f) => f.savedUri != null))
            GestureDetector(
              onTap: () {
                final f = t.files.firstWhere((f) => f.savedUri != null);
                t.files.length == 1 ? PhoneApi.openUri(f.savedUri!) : PhoneApi.openDownloads();
              },
              child: Text(t.files.length == 1 ? 'Open' : 'Show files', style: T.small.copyWith(color: AppColors.cyan, fontWeight: FontWeight.w800)),
            ),
          if (t.state == TransferState.done && t.message != null && t.files.first.type.startsWith('text/'))
            GestureDetector(
              onTap: () => copyText(context, t.message!, 'Copied text'),
              child: Text('Copy', style: T.small.copyWith(color: AppColors.cyan, fontWeight: FontWeight.w800)),
            ),
        ]),
      ]),
    );
  }
}

enum FileType { any, image, video, media, audio, custom }
