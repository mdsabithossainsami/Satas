// The list of certificate authorities Mozilla trusts (assets/certs/roots.pem), added to the ones Windows knows.
//
// A fresh Windows holds only a few and gets the others when a Microsoft program needs them. Satas does not go that
// way, so on a new PC (or in Windows Sandbox) every secure connection failed with CERTIFICATE_VERIFY_FAILED.
// Connections are still checked in full; only the list is longer.
import 'dart:io';

File get rootsFile => File('${File(Platform.resolvedExecutable).parent.path}\\data\\flutter_assets\\assets\\certs\\roots.pem');

/// For every connection of this isolate that brings no list of its own. Needs no Flutter binding.
void trustRoots([File? list]) {
  try {
    SecurityContext.defaultContext.setTrustedCertificatesBytes((list ?? rootsFile).readAsBytesSync());
  } catch (_) {} // then it is what Windows knows, as before
}
