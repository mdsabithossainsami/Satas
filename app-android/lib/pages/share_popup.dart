import 'package:flutter/material.dart';

import '../core/api.dart';
import '../ui/theme.dart';
import 'downloader_page.dart';

/// The "Share › Download with Satas" popup. It runs in its own see-through window (ShareActivity)
/// over the app you shared from, shows the download choices, and closes when you're done.
class SharePopupApp extends StatelessWidget {
  const SharePopupApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Satas',
        debugShowCheckedModeBanner: false,
        theme: buildTheme().copyWith(scaffoldBackgroundColor: Colors.transparent),
        color: Colors.transparent,
        home: const _SharePopup(),
      );
}

class _SharePopup extends StatefulWidget {
  const _SharePopup();
  @override
  State<_SharePopup> createState() => _SharePopupState();
}

class _SharePopupState extends State<_SharePopup> {
  bool busy = false;

  @override
  void initState() {
    super.initState();
    dlPopupMode = true;
    PhoneApi.listen((method, arg) {
      // shared again while the popup is still open
      if (method == 'shared' && arg != null && !busy) _run('$arg');
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final t = await PhoneApi.takeShared();
      if (!mounted) return;
      if (t == null || findUrl(t) == null) {
        PhoneApi.nativeToast('No link found in what you shared');
        PhoneApi.closePopup();
        return;
      }
      _run(t);
    });
  }

  Future<void> _run(String text) async {
    busy = true;
    await analyzeLink(context, text);
    busy = false;
    PhoneApi.closePopup();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        // a light shade so the sheet stands out from the app behind it
        body: Container(color: Colors.black.withValues(alpha: 0.25)),
      );
}
