// Homebrew: the free store many people use on a Mac for small programs. Satas never installs it by itself. Pure Dart.
import '../core/paths.dart';
import 'ps.dart';

bool get brew => has('brew');

/// What a person would type.
String installHint(List<String> names) => 'brew install ${names.join(' ')}';

/// Installs programs with Homebrew, for this account. Null when it worked.
Future<String?> installPackages(List<String> names) async {
  if (!brew) return 'Satas gets ${names.join(', ')} from Homebrew, a free store for such programs. Install Homebrew first (brew.sh explains how), then try again.';
  final (code, out, err) = await run(which('brew')!, ['install', ...names], timeout: const Duration(minutes: 30));
  for (final n in names) {
    forgetWhich(n);
  }
  if (code == 0) return null;
  final t = '$out\n$err'.trim();
  return t.length > 400 ? t.substring(t.length - 400) : t;
}
