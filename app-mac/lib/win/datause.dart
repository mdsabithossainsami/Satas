/// Data use from Satas' own diary (see datalog.dart).
class DataUse {
  final List<Map<String, dynamic>> apps, nets, days;
  DataUse(this.apps, this.nets, this.days);

  /// The recorder already saves readable names.
  static String niceName(String raw) => raw.isEmpty ? 'macOS itself' : raw;
}
