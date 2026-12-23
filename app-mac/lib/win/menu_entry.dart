// On a Mac an app is in Launchpad and in Spotlight as soon as it lies in the Applications folder: nothing to switch.
class MenuEntry {
  static bool get byPackage => true;
  static bool get on => true;
  static Future<String?> set(bool want) async => null;
  static Future<void> follow() async {}
}
