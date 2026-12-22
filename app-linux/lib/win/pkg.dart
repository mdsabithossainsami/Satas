// The program store of this Linux: which one it is, and the commands that install or update things with it. Pure Dart.
import '../core/paths.dart';
import 'elevate.dart';
import 'system.dart';

enum Pm { apt, dnf, pacman, zypper, xbps, eopkg, apk, emerge, none }

/// The package manager of this distribution.
final Pm pm = () {
  final like = '${osRelease['ID'] ?? ''} ${osRelease['ID_LIKE'] ?? ''}';
  if (like.contains('arch') && has('pacman')) return Pm.pacman;
  if (like.contains('suse') && has('zypper')) return Pm.zypper;
  if (has('apt-get')) return Pm.apt;
  if (has('dnf') || has('dnf5') || has('yum')) return Pm.dnf;
  if (has('pacman')) return Pm.pacman;
  if (has('zypper')) return Pm.zypper;
  if (has('xbps-install')) return Pm.xbps;
  if (has('eopkg')) return Pm.eopkg;
  if (has('apk')) return Pm.apk;
  if (has('emerge')) return Pm.emerge;
  return Pm.none;
}();

String get _dnf => has('dnf') ? 'dnf' : (has('dnf5') ? 'dnf5' : 'yum');

/// Systems whose own files cannot be changed while they run (Silverblue, Bazzite, SteamOS, NixOS).
final bool sealedSystem = readText('/run/ostree-booted').isNotEmpty || has('rpm-ostree') || has('steamos-readonly') || osRelease['ID'] == 'nixos';

/// The command that installs [names], for an administrator script. Null when this Linux has no store Satas knows.
String? installCommand(List<String> names) {
  final n = names.join(' ');
  return switch (pm) {
    Pm.apt => 'export DEBIAN_FRONTEND=noninteractive; apt-get install -y $n || { apt-get update && apt-get install -y $n; }',
    Pm.dnf => '$_dnf install -y $n',
    Pm.pacman => 'pacman -S --needed --noconfirm $n',
    Pm.zypper => 'zypper --non-interactive install $n',
    Pm.xbps => 'xbps-install -Sy $n',
    Pm.eopkg => 'eopkg install -y $n',
    Pm.apk => 'apk add $n',
    Pm.emerge => 'emerge --noreplace $n',
    Pm.none => null,
  };
}

/// What a person would type for the same.
String installHint(List<String> names) {
  final n = names.join(' ');
  return switch (pm) {
    Pm.apt => 'sudo apt install $n',
    Pm.dnf => 'sudo $_dnf install $n',
    Pm.pacman => 'sudo pacman -S $n',
    Pm.zypper => 'sudo zypper install $n',
    Pm.xbps => 'sudo xbps-install $n',
    Pm.eopkg => 'sudo eopkg install $n',
    Pm.apk => 'sudo apk add $n',
    Pm.emerge => 'sudo emerge $n',
    Pm.none => 'Install $n with the program store of your Linux',
  };
}

/// Installs packages from the distribution's own store. The desktop asks for the password. Null when it worked.
Future<String?> installPackages(List<String> names) async {
  if (sealedSystem) return 'This Linux keeps its own files closed. Install ${names.join(', ')} the way it wants (for example with rpm-ostree, distrobox or nix).';
  final c = installCommand(names);
  if (c == null) return 'Satas does not know the program store of this Linux. Install ${names.join(', ')} by hand.';
  final (ok, text) = await runAdmin(c, timeout: const Duration(minutes: 20));
  for (final n in names) {
    forgetWhich(n);
  }
  return ok ? null : (text.length > 400 ? text.substring(text.length - 400) : text);
}
