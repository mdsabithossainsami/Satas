import 'package:flutter/material.dart';

import '../core/api.dart';
import '../services/live.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'tools/common.dart' show glassInput;

/// Everything about the phone: live processor, then every part of the hardware and Android.
class PhoneDetailsPage extends StatefulWidget {
  final LiveController live;
  const PhoneDetailsPage({super.key, required this.live});
  @override
  State<PhoneDetailsPage> createState() => _PhoneDetailsPageState();
}

class _PhoneDetailsPageState extends State<PhoneDetailsPage> {
  List<Json>? secs;
  String q = '';

  static final _look = <String, (IconData, Color)>{
    'phone': (Icons.smartphone_rounded, AppColors.cyan),
    'cpu': (Icons.memory_rounded, AppColors.green),
    'gpu': (Icons.videogame_asset_rounded, AppColors.violet),
    'mem': (Icons.sd_storage_rounded, AppColors.amber),
    'display': (Icons.stay_current_portrait_rounded, AppColors.pink),
    'battery': (Icons.battery_charging_full_rounded, AppColors.green),
    'camera': (Icons.photo_camera_rounded, AppColors.orange),
    'android': (Icons.android_rounded, AppColors.green),
    'security': (Icons.shield_rounded, AppColors.cyan),
    'radio': (Icons.cell_tower_rounded, AppColors.blue),
    'sensors': (Icons.sensors_rounded, AppColors.violet),
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = asJsonList(await PhoneApi.call('phoneInfo'));
      if (mounted) setState(() => secs = l);
    } catch (e) {
      if (mounted) {
        setState(() => secs = []);
        toast(context, 'Could not read the details: $e');
      }
    }
  }

  List<(String, String)> _rows(Json s) => [for (final r in (s['rows'] as List)) ('${r[0]}', '${r[1]}')];

  @override
  Widget build(BuildContext context) {
    final l = secs;
    final ql = q.toLowerCase();
    return GlassPage(
      title: 'Phone details',
      subtitle: 'Everything this phone says about itself',
      back: true,
      onRefresh: _load,
      actions: [
        IconButton(
          tooltip: 'Copy all',
          icon: const Icon(Icons.copy_rounded, color: AppColors.text),
          onPressed: l == null
              ? null
              : () => copyText(context, [for (final s in l) '${s['title']}\n${_rows(s).map((r) => '  ${r.$1}: ${r.$2}').join('\n')}'].join('\n\n')),
        ),
      ],
      children: [
        _liveCpu(),
        TextField(
          onChanged: (v) => setState(() => q = v),
          style: T.body,
          decoration: glassInput('Find a detail', icon: Icons.search_rounded),
        ),
        if (l == null) const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator())),
        for (final s in l ?? const <Json>[])
          if (_rows(s).where((r) => ql.isEmpty || '${r.$1} ${r.$2} ${s['title']}'.toLowerCase().contains(ql)).toList() case final rows when rows.isNotEmpty)
            _Section(
              key: ValueKey(s['id']),
              icon: _look[s['id']]?.$1 ?? Icons.info_rounded,
              color: _look[s['id']]?.$2 ?? AppColors.cyan,
              title: '${s['title']}',
              rows: rows,
              long: s['id'] == 'sensors' && ql.isEmpty,
            ),
      ],
    );
  }

  Widget _liveCpu() => ListenableBuilder(
        listenable: widget.live,
        builder: (_, _) {
          final m = widget.live.data ?? const <String, dynamic>{};
          final f = ((m['cpuFreqs'] as List?) ?? const []).map((e) => ((asJson(e)['cur'] ?? 0) as num) / 1000.0).toList(); // kHz
          final load = (m['cpuLoad'] as num?)?.toDouble() ?? -1;
          if (f.isEmpty) return const SizedBox.shrink();
          final max = ((m['cpuFreqs'] as List?) ?? const []).map((e) => ((asJson(e)['max'] ?? 0) as num) / 1000.0).toList();
          return Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.speed_rounded, AppColors.green, 'Processor now', trailing: load < 0 ? null : Pill('${load.toStringAsFixed(0)}% load', AppColors.green)),
              const SizedBox(height: 14),
              for (var i = 0; i < f.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    SizedBox(width: 52, child: Text('Core ${i + 1}', style: T.small)),
                    Expanded(child: GlassBar(max[i] <= 0 ? 0 : (f[i] / max[i]).clamp(0.0, 1.0), colors: i < 4 ? [AppColors.cyan, AppColors.blue] : [AppColors.violet, AppColors.pink])),
                    SizedBox(width: 74, child: Text('${f[i].round()} MHz', style: T.small, textAlign: TextAlign.end)),
                  ]),
                ),
            ]),
          );
        },
      );
}

class _Section extends StatefulWidget {
  final IconData icon;
  final Color color;
  final String title;
  final List<(String, String)> rows;
  final bool long;
  const _Section({super.key, required this.icon, required this.color, required this.title, required this.rows, required this.long});
  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  bool open = false;
  @override
  Widget build(BuildContext context) {
    final r = widget.long && !open ? widget.rows.take(6).toList() : widget.rows;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(widget.icon, widget.color, widget.title),
        const SizedBox(height: 10),
        for (final (k, v) in r) GestureDetector(behavior: HitTestBehavior.opaque, onLongPress: () => copyText(context, v), child: KV(k, v)),
        if (widget.long) TextButton(onPressed: () => setState(() => open = !open), child: Text(open ? 'Show less' : 'Show all ${widget.rows.length}')),
      ]),
    );
  }
}
