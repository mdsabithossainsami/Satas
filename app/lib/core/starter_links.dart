// A few links to begin with in Explore: films, live sports and animation, all from the owners or official channels, free or
// free to look around. They are ordinary links: rename, move or delete them as you like. A deleted one never comes back.
import 'bookmarks.dart';

const starterLinks = <String, List<(String, String)>>{
  'movies': [
    ('Plex: free films and series', 'https://watch.plex.tv/'),
    ('WikiFlix: films that belong to everyone', 'https://wikiflix.toolforge.org/'),
    ('Open Culture: list of free films', 'https://www.openculture.com/freemoviesonline'),
    ('Internet Archive: classic films', 'https://archive.org/details/feature_films'),
    ('Kanopy: films with a library card', 'https://www.kanopy.com/'),
    ('JustWatch: where can I watch it?', 'https://www.justwatch.com/'),
  ],
  'tv': [
    ('YouTube Live', 'https://www.youtube.com/live'),
    ('ICC: official cricket channel', 'https://www.youtube.com/@icc'),
    ('ESPNcricinfo: live cricket scores', 'https://www.espncricinfo.com/'),
    ('Red Bull TV: live sports', 'https://www.redbull.com/int-en/tv'),
    ('Live Soccer TV: who shows the match?', 'https://www.livesoccertv.com/'),
    ('Sofascore: live scores of every sport', 'https://www.sofascore.com/'),
    ('Al Jazeera English: live news', 'https://www.aljazeera.com/video/live'),
    ('NASA+: live from space', 'https://plus.nasa.gov/'),
  ],
  'anime': [
    ('Bilibili: anime and series', 'https://www.bilibili.tv/en'),
    ('Muse Asia: official anime on YouTube', 'https://www.youtube.com/@MuseAsia'),
    ('Ani-One Asia: official anime on YouTube', 'https://www.youtube.com/@AniOneAsia'),
    ('Crunchyroll', 'https://www.crunchyroll.com/'),
    ('RetroCrush: classic anime', 'https://www.retrocrush.tv/'),
    ('Blender Studio: open films', 'https://studio.blender.org/films/'),
    ('National Film Board of Canada: animation', 'https://www.nfb.ca/animation/'),
    ('Internet Archive: classic cartoons', 'https://archive.org/details/classic_cartoons'),
  ],
};

/// Puts them into the categories that are there. What the user deleted, or has already, is left alone. Returns how many came.
int addStarterLinks(BmData d) {
  final have = {...d.gone, for (final l in d.links) normUrl(l.url)};
  var n = 0;
  for (final e in starterLinks.entries) {
    final cat = d.cats.where((c) => c.key == e.key).firstOrNull;
    if (cat == null) continue;
    for (final (title, url) in e.value) {
      if (!have.add(normUrl(url))) continue;
      d.links.add(Bm(bmId(), cat.id, title, url, nowSec()));
      n++;
    }
  }
  return n;
}
