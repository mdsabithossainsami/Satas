import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../services/files.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'file_browser.dart';
import 'secure_folder_page.dart';

/// Storage: how full each drive is, what kind of files fill it, biggest folders/files, and a file manager.
class StoragePage extends StatefulWidget {
  const StoragePage({super.key});
  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> with WidgetsBindingObserver {
  bool? access;
  List<Json> volumes = [];
  ScanResult? scan;
  bool scanning = false;
  final ops = FileOps.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ops.addListener(_opsChanged);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ops.removeListener(_opsChanged);
    super.dispose();
  }

  bool _wasRunning = false;
  void _opsChanged() {
    if (_wasRunning && !ops.running) _load(rescan: true);
    _wasRunning = ops.running;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  String get internal => (volumes.firstWhere((v) => v['primary'] == true, orElse: () => {'path': '/storage/emulated/0'})['path'] as String?) ??
      '/storage/emulated/0';

  Future<void> _load({bool rescan = false}) async {
    final r = await Future.wait<Object>([PhoneApi.allFilesAccess(), PhoneApi.storageVolumes()]);
    if (!mounted) return;
    setState(() {
      access = r[0] as bool;
      volumes = r[1] as List<Json>;
    });
    if (access == true && (scan == null || rescan) && !scanning) {
      setState(() => scanning = true);
      final s = await scanStorage(internal);
      if (mounted) {
        setState(() {
          scan = s;
          scanning = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassPage(
      title: 'Storage',
      subtitle: 'Space, file types and a file manager',
      back: true,
      onRefresh: () => _load(rescan: true),
      children: [
        for (final v in volumes) _volumeCard(v),
        Glass(
          tint: AppColors.cyan,
          onTap: () => SubPage.open(context, const SecureFolderPage()),
          child: Row(children: [
            IconBadge(Icons.lock_rounded, AppColors.cyan, size: 46),
            const SizedBox(width: 14),
            const Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Secure Folder', style: T.title),
                Text('Encrypted photos, videos, audio, files and private apps', style: T.sub),
              ]),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.faint),
          ]),
        ),
        if (access == false)
          EmptyHint(
            Icons.folder_special_rounded,
            'Allow "All files access"',
            'To count your files, show folder sizes and copy, move or delete files, Android needs "All files access" for Satas. '
                'Turn it on, then come back.',
            action: GlassButton('Open settings', icon: Icons.settings_rounded, onPressed: PhoneApi.openAllFilesAccess),
          ),
        const OpsPanel(),
        if (access == true) ...[
          _browseCard(),
          if (scanning && scan == null) _scanningCard(),
          if (scan != null) ...[
            _typesCard(scan!),
            _foldersCard(scan!),
            _biggestCard(scan!),
          ],
        ],
      ],
    );
  }

  Widget _volumeCard(Json v) {
    final total = (v['total'] as num).toInt();
    final free = (v['free'] as num).toInt();
    final used = total - free;
    final mounted = v['state'] == 'mounted';
    final removable = v['removable'] == true;
    final c = total > 0 && used / total > 0.9 ? AppColors.red : AppColors.cyan;
    return Glass(
      onTap: !mounted || access != true || v['path'] == null
          ? null
          : () => SubPage.open(context, FileBrowser(root: v['path'] as String, rootName: v['primary'] == true ? 'Internal storage' : v['name'] as String)),
      child: Row(children: [
        RingGauge(
          value: total == 0 ? 0 : used / total,
          size: 96,
          stroke: 9,
          colors: [c, AppColors.violet],
          center: Text(total == 0 ? '—' : '${(used * 100 / total).toStringAsFixed(0)}%', style: T.num),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(removable ? (v['name'].toString().toLowerCase().contains('usb') ? Icons.usb_rounded : Icons.sd_card_rounded) : Icons.smartphone_rounded,
                  size: 18, color: AppColors.cyan),
              const SizedBox(width: 6),
              Expanded(
                  child: Text(v['primary'] == true ? 'Internal storage' : '${v['name']}', style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
            ]),
            const SizedBox(height: 6),
            if (!mounted)
              Text('Not ready (${v['state']})', style: T.small)
            else ...[
              Text('${fmtBytes(used)} used of ${fmtBytes(total)}', style: T.body.copyWith(fontWeight: FontWeight.w700)),
              Text('${fmtBytes(free)} free', style: T.small.copyWith(color: AppColors.green)),
              if (access == true) Text('Tap to open files  ›', style: T.small.copyWith(color: AppColors.cyan)),
            ],
          ]),
        ),
      ]),
    );
  }

  Widget _browseCard() => Glass(
        onTap: () => SubPage.open(context, FileBrowser(root: internal, rootName: 'Internal storage')),
        child: Row(children: [
          IconBadge(Icons.folder_open_rounded, AppColors.amber, size: 46),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Browse files', style: T.title),
              Text('Open, copy, move, rename and delete', style: T.small),
            ]),
          ),
          Icon(Icons.arrow_forward_ios_rounded, size: 16, color: AppColors.sub),
        ]),
      );

  Widget _scanningCard() => const Glass(
        child: Row(children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
          SizedBox(width: 14),
          Expanded(child: Text('Counting your files… this takes a few seconds the first time.', style: T.sub)),
        ]),
      );

  static const _order = ['Images', 'Videos', 'Audio', 'Documents', 'APKs', 'Archives', 'Other'];
  static const _icons = {
    'Images': Icons.image_rounded,
    'Videos': Icons.movie_rounded,
    'Audio': Icons.music_note_rounded,
    'Documents': Icons.description_rounded,
    'APKs': Icons.android_rounded,
    'Archives': Icons.folder_zip_rounded,
    'Other': Icons.insert_drive_file_rounded,
  };

  Color _catColor(String c) => switch (c) {
        'Images' => AppColors.pink,
        'Videos' => AppColors.violet,
        'Audio' => AppColors.cyan,
        'Documents' => AppColors.blue,
        'APKs' => AppColors.green,
        'Archives' => AppColors.orange,
        _ => AppColors.sub,
      };

  Widget _typesCard(ScanResult s) {
    final total = s.totalBytes == 0 ? 1 : s.totalBytes;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.pie_chart_rounded, AppColors.pink, 'File types',
            subtitle: '${s.files} files in ${s.folders} folders • ${fmtBytes(s.totalBytes)}'),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: 12,
            child: Row(children: [
              for (final c in _order)
                if ((s.bytes[c] ?? 0) > 0) Expanded(flex: ((s.bytes[c]! * 1000) ~/ total) + 1, child: Container(color: _catColor(c))),
            ]),
          ),
        ),
        const SizedBox(height: 14),
        for (final c in _order)
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: (s.count[c] ?? 0) == 0 ? null : () => SubPage.open(context, _FileListPage(title: c, files: s.biggest[c] ?? const [])),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(children: [
                IconBadge(_icons[c]!, _catColor(c), size: 36),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(c, style: T.body.copyWith(fontWeight: FontWeight.w700)),
                    Text('${s.count[c] ?? 0} files', style: T.small),
                  ]),
                ),
                Text(fmtBytes(s.bytes[c] ?? 0), style: T.num.copyWith(fontSize: 15)),
                Icon(Icons.chevron_right_rounded, color: AppColors.faint),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _foldersCard(ScanResult s) {
    final list = s.topFolders.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final top = list.isEmpty ? 1 : list.first.value;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.folder_rounded, AppColors.amber, 'Biggest folders', subtitle: 'Tap one to open it'),
        const SizedBox(height: 10),
        for (final e in list.take(12))
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: e.key.startsWith('(')
                ? null
                : () => SubPage.open(context, FileBrowser(root: internal, rootName: 'Internal storage', start: '$internal/${e.key}')),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.folder_rounded, size: 18, color: AppColors.amber),
                  const SizedBox(width: 8),
                  Expanded(child: Text(e.key, style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  Text(fmtBytes(e.value), style: T.sub.copyWith(color: AppColors.text, fontWeight: FontWeight.w700)),
                ]),
                const SizedBox(height: 5),
                GlassBar(e.value / top, height: 5, colors: [AppColors.amber, AppColors.orange]),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _biggestCard(ScanResult s) {
    final all = s.biggest.values.expand((l) => l).toList()..sort((a, b) => b.size.compareTo(a.size));
    return Glass(
      onTap: () => SubPage.open(context, _FileListPage(title: 'Biggest files', files: all.take(200).toList())),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.straighten_rounded, AppColors.violet, 'Biggest files', subtitle: 'Free space fast • tap to see and delete',
            trailing: Icon(Icons.chevron_right_rounded, color: AppColors.faint)),
        const SizedBox(height: 8),
        for (final f in all.take(5))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Icon(iconFor(f.path), size: 18, color: colorFor(f.path)),
              const SizedBox(width: 8),
              Expanded(child: Text(nameOf(f.path), style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
              Text(fmtBytes(f.size), style: T.sub),
            ]),
          ),
      ]),
    );
  }
}

/// A list of files (one type, or the biggest ones) where you can select and delete.
class _FileListPage extends StatefulWidget {
  final String title;
  final List<FileEntry> files;
  const _FileListPage({required this.title, required this.files});
  @override
  State<_FileListPage> createState() => _FileListPageState();
}

class _FileListPageState extends State<_FileListPage> {
  late List<FileEntry> files = List.of(widget.files);
  final selected = <String>{};

  Future<void> _delete() async {
    final paths = selected.toList();
    final bytes = files.where((f) => selected.contains(f.path)).fold<int>(0, (a, f) => a + f.size);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.delete_forever_rounded, color: AppColors.red, size: 32),
        title: Text('Delete ${paths.length} file${paths.length == 1 ? '' : 's'}?'),
        content: Text('This frees ${fmtBytes(bytes)}. The files are deleted for good and cannot be brought back.', style: T.sub),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.red, foregroundColor: Colors.white), onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await FileOps.instance.delete(paths);
    if (!mounted) return;
    setState(() {
      files.removeWhere((f) => selected.contains(f.path));
      selected.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      GlassPage(
        title: widget.title,
        subtitle: '${files.length} biggest • tap to open, hold to select',
        back: true,
        children: [
          const OpsPanel(),
          Glass(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: [
              for (final f in files)
                InkWell(
                  onTap: () => selected.isNotEmpty
                      ? setState(() => selected.contains(f.path) ? selected.remove(f.path) : selected.add(f.path))
                      : PhoneApi.openFile(f.path),
                  onLongPress: () => setState(() => selected.contains(f.path) ? selected.remove(f.path) : selected.add(f.path)),
                  child: Container(
                    color: selected.contains(f.path) ? AppColors.cyan.withValues(alpha: 0.12) : Colors.transparent,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    child: Row(children: [
                      selected.contains(f.path)
                          ? IconBadge(Icons.check_rounded, AppColors.cyan, size: 36)
                          : IconBadge(iconFor(f.path), colorFor(f.path), size: 36),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(nameOf(f.path), style: T.body.copyWith(fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
                          Text(f.path.replaceFirst('/storage/emulated/0/', ''), style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ]),
                      ),
                      const SizedBox(width: 8),
                      Text(fmtBytes(f.size), style: T.sub),
                    ]),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 60),
        ],
      ),
      if (selected.isNotEmpty)
        Positioned(
          left: 14,
          right: 14,
          bottom: MediaQuery.paddingOf(context).bottom + 12,
          child: Glass(
            blur: true,
            radius: 24,
            padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
            child: Row(children: [
              Expanded(child: Text('${selected.length} selected', style: T.title)),
              TextButton(onPressed: () => setState(selected.clear), child: const Text('Clear')),
              GlassButton('Delete', icon: Icons.delete_rounded, onPressed: _delete),
            ]),
          ),
        ),
    ]);
  }
}
