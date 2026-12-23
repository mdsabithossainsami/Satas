import 'package:flutter/foundation.dart';

import 'store.dart';

/// Your name, photo and bio. All optional: with nothing set, Home looks the same as before.
class Profile {
  final String name, bio, photo;
  // from the health tools of version 1.0.0; kept, so nothing you typed is lost
  final double? heightCm;
  final String? sex; // 'm' / 'f'
  final String? birthday; // yyyy-MM-dd

  const Profile({this.name = '', this.bio = '', this.photo = '', this.heightCm, this.sex, this.birthday});

  bool get isEmpty => name.trim().isEmpty && bio.trim().isEmpty && photo.isEmpty;

  int? get age {
    final b = birthday == null ? null : DateTime.tryParse(birthday!);
    if (b == null) return null;
    final now = DateTime.now();
    var a = now.year - b.year;
    if (now.month < b.month || (now.month == b.month && now.day < b.day)) a--;
    return a;
  }

  Profile copy({String? name, String? bio, String? photo, double? heightCm, String? sex, String? birthday, bool clearPhoto = false}) => Profile(
        name: name ?? this.name,
        bio: bio ?? this.bio,
        photo: clearPhoto ? '' : (photo ?? this.photo),
        heightCm: heightCm ?? this.heightCm,
        sex: sex ?? this.sex,
        birthday: birthday ?? this.birthday,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'bio': bio,
        'photo': photo,
        if (heightCm != null) 'heightCm': heightCm,
        if (sex != null) 'sex': sex,
        if (birthday != null) 'birthday': birthday,
      };

  static Profile from(Object? j) {
    if (j is! Map) return const Profile();
    return Profile(
      name: '${j['name'] ?? ''}',
      bio: '${j['bio'] ?? ''}',
      photo: '${j['photo'] ?? ''}',
      heightCm: (j['heightCm'] as num?)?.toDouble(),
      sex: j['sex'] as String?,
      birthday: j['birthday'] as String?,
    );
  }

  static final current = ValueNotifier<Profile>(const Profile());
  static bool _loaded = false;

  static Future<Profile> load() async {
    if (!_loaded) {
      _loaded = true;
      current.value = from(await Store.json('profile'));
    }
    return current.value;
  }

  static Future<void> save(Profile p) async {
    current.value = p;
    await Store.setJson('profile', p.toJson());
  }
}
