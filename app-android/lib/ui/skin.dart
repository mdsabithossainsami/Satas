import 'package:flutter/material.dart';

/// One look for the whole app. All are dark or semi-dark glass.
class Skin {
  final String id;
  final String name;
  final String mood;
  final List<Color> bg; // top-left, middle, bottom-right
  final List<Color> glows; // 4 soft colour blobs (with alpha)
  final Color a1; // main accent (buttons, rings)
  final Color a2; // second accent (gradients)
  final Color a3; // Wi-Fi / info
  final Color a4; // upload / highlights
  final double glass; // card brightness
  final double border; // card edge brightness

  const Skin({
    required this.id,
    required this.name,
    required this.mood,
    required this.bg,
    required this.glows,
    required this.a1,
    required this.a2,
    required this.a3,
    required this.a4,
    this.glass = 0.11,
    this.border = 0.13,
  });

  static const all = <Skin>[
    Skin(
      id: 'aurora', name: 'Aurora', mood: 'Violet night with cyan light',
      bg: [Color(0xFF121238), Color(0xFF060914), Color(0xFF07182A)],
      glows: [Color(0x809B7BFF), Color(0x4D4DE1FF), Color(0x38FF6FB5), Color(0x293EE6A8)],
      a1: Color(0xFF4DE1FF), a2: Color(0xFF9B7BFF), a3: Color(0xFF5B8CFF), a4: Color(0xFFFF6FB5),
    ),
    Skin(
      id: 'ocean', name: 'Deep Ocean', mood: 'Calm blue water',
      bg: [Color(0xFF0B2A44), Color(0xFF030B16), Color(0xFF032128)],
      glows: [Color(0x702F8BFF), Color(0x503EF0D8), Color(0x302FB6FF), Color(0x283EF0A0)],
      a1: Color(0xFF3EF0D8), a2: Color(0xFF3D8BFF), a3: Color(0xFF2FB6FF), a4: Color(0xFF8AF5FF),
    ),
    Skin(
      id: 'nebula', name: 'Nebula', mood: 'Pink and purple space',
      bg: [Color(0xFF2E0F44), Color(0xFF0B0613), Color(0xFF210A26)],
      glows: [Color(0x80A66BFF), Color(0x55FF7AD9), Color(0x40FF8FA3), Color(0x307D7BFF)],
      a1: Color(0xFFFF7AD9), a2: Color(0xFFA66BFF), a3: Color(0xFF8C8AFF), a4: Color(0xFFFF9EB0),
    ),
    Skin(
      id: 'emerald', name: 'Emerald', mood: 'Deep green glass',
      bg: [Color(0xFF07302A), Color(0xFF030D0B), Color(0xFF0C2216)],
      glows: [Color(0x6A2EC4B6), Color(0x504DFFB8), Color(0x30C6FF6B), Color(0x2849D3FF)],
      a1: Color(0xFF4DFFB8), a2: Color(0xFF2EC4B6), a3: Color(0xFF49D3FF), a4: Color(0xFFC6FF6B),
    ),
    Skin(
      id: 'ember', name: 'Ember', mood: 'Warm sunset glow',
      bg: [Color(0xFF3D1318), Color(0xFF0D0607), Color(0xFF26120A)],
      glows: [Color(0x70FF5E7E), Color(0x50FFB15C), Color(0x38FF8A4C), Color(0x28FFD36E)],
      a1: Color(0xFFFFB15C), a2: Color(0xFFFF5E7E), a3: Color(0xFFFF8A4C), a4: Color(0xFFFFD36E),
    ),
    Skin(
      id: 'graphite', name: 'Graphite', mood: 'Semi-dark, soft grey',
      bg: [Color(0xFF30343F), Color(0xFF1B1E25), Color(0xFF262A33)],
      glows: [Color(0x408FD3FF), Color(0x38B8A9FF), Color(0x25FF9EC4), Color(0x207FFFD4)],
      a1: Color(0xFF8FD3FF), a2: Color(0xFFB8A9FF), a3: Color(0xFF7FA7FF), a4: Color(0xFFFF9EC4),
      glass: 0.13, border: 0.16,
    ),
    Skin(
      id: 'frost', name: 'Frost', mood: 'Semi-dark icy blue',
      bg: [Color(0xFF2C3A58), Color(0xFF162036), Color(0xFF1E3042)],
      glows: [Color(0x559DB8FF), Color(0x48A5F3FF), Color(0x30E2B6FF), Color(0x287CC4FF)],
      a1: Color(0xFFA5F3FF), a2: Color(0xFF9DB8FF), a3: Color(0xFF7CC4FF), a4: Color(0xFFE2B6FF),
      glass: 0.14, border: 0.18,
    ),
    Skin(
      id: 'rose', name: 'Rose Gold', mood: 'Plum with rose and gold',
      bg: [Color(0xFF331729), Color(0xFF0F080D), Color(0xFF261611)],
      glows: [Color(0x60E58BB5), Color(0x48FFB8A0), Color(0x38FFCB8E), Color(0x28FF8FB0)],
      a1: Color(0xFFFFB8A0), a2: Color(0xFFE58BB5), a3: Color(0xFFFFCB8E), a4: Color(0xFFFF8FB0),
    ),
    Skin(
      id: 'cyber', name: 'Cyber Lime', mood: 'Black with neon lime',
      bg: [Color(0xFF0A1E17), Color(0xFF020403), Color(0xFF0C0C1C)],
      glows: [Color(0x5500E5FF), Color(0x48B6FF3B), Color(0x35FF3BD4), Color(0x283BFFA0)],
      a1: Color(0xFFB6FF3B), a2: Color(0xFF00E5FF), a3: Color(0xFF3BFFA0), a4: Color(0xFFFF3BD4),
    ),
    Skin(
      id: 'mono', name: 'Midnight', mood: 'Pure black (saves battery)',
      bg: [Color(0xFF141418), Color(0xFF000000), Color(0xFF0B0B0F)],
      glows: [Color(0x30C9D3E6), Color(0x229AA4B8), Color(0x18F2B8C6), Color(0x14FFFFFF)],
      a1: Color(0xFFE8ECF5), a2: Color(0xFF9AA4B8), a3: Color(0xFFC9D3E6), a4: Color(0xFFF2B8C6),
      glass: 0.09, border: 0.12,
    ),
  ];

  static Skin current = all.first;

  /// Changes when the colour theme or the style changes, so the whole app rebuilds.
  static final changes = ValueNotifier<String>('${all.first.id}/${Look.all.first.id}');

  static void use(String? id) {
    current = all.firstWhere((s) => s.id == id, orElse: () => all.first);
    changes.value = '${current.id}/${Look.current.id}';
  }
}

/// Card style for the whole app. Works with every colour theme.
enum CardKind { glass, solid, outline, neon }

class Look {
  final String id;
  final String name;
  final String mood;
  final CardKind card;
  final double round; // corner size, 1 = normal
  final bool glows; // soft colour light behind the cards
  final bool gradient; // background fades between the theme colours

  const Look(this.id, this.name, this.mood, this.card, {this.round = 1, this.glows = true, this.gradient = true});

  static const all = <Look>[
    Look('glass', 'Glass', 'See-through frosted cards', CardKind.glass),
    Look('solid', 'Solid', 'Calm solid cards, easy to read', CardKind.solid, round: 0.8, glows: false),
    Look('minimal', 'Minimal', 'Thin lines, no fill, flat', CardKind.outline, round: 0.6, glows: false, gradient: false),
    Look('neon', 'Neon', 'Glowing coloured edges', CardKind.neon, round: 0.9),
    Look('sharp', 'Sharp', 'Square corners, solid blocks', CardKind.solid, round: 0.25, glows: false, gradient: false),
  ];

  static Look current = all.first;

  static void use(String? id) {
    current = all.firstWhere((l) => l.id == id, orElse: () => all.first);
    Skin.changes.value = '${Skin.current.id}/${current.id}';
  }
}

/// Corner radius scaled by the chosen style.
double rad(double r) => r * Look.current.round;
