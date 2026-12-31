// What a web page shows: the script that looks, and how the finds are named and put in order.
// The same file is in Satas for Windows, Linux and Android.

/// A file name for something found on a page.
String pageItemName(Uri u, String kind, String title, int n) {
  String safe(String s) => s.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
  var f = '';
  try {
    f = Uri.decodeComponent(u.pathSegments.where((x) => x.isNotEmpty).lastOrNull ?? '');
  } catch (_) {}
  final e = RegExp(r'\.([A-Za-z0-9]{2,5})$').firstMatch(f)?[1]?.toLowerCase();
  if (kind == 'Video stream' || kind == 'Page') return safe(title.isEmpty ? u.host : title);
  final ext = switch (kind) { 'Picture' => const {'jpg', 'jpeg', 'png', 'webp', 'gif', 'avif', 'bmp'}.contains(e) ? e! : 'jpg', 'Music' => e ?? 'mp3', 'Video' => const {'mp4', 'webm', 'mov', 'mkv', 'm4v', 'ogg', 'ogv'}.contains(e) ? e! : 'mp4', _ => e ?? 'bin' };
  var stem = e == null ? f : f.substring(0, f.length - e.length - 1);
  if (stem.length < 4 || kind == 'Video') stem = '${title.isEmpty ? u.host : title} ${n + 1}';
  stem = safe(stem);
  return '${stem.length > 90 ? stem.substring(0, 90) : stem}.$ext';
}

/// Puts what was found in order: videos, music, big pictures, the rest.
Map<String, dynamic> pageResult(List<Map<String, dynamic>> l, Uri base, String title, String thumb) {
  int rank(Map e) => (e['main'] == true ? 0 : 10) + switch (e['kind']) { 'Video' || 'Video stream' || 'Page' => 0, 'Music' => 1, 'Picture' => 2, _ => 3 };
  final s = l.indexed.toList()..sort((a, b) => rank(a.$2) != rank(b.$2) ? rank(a.$2).compareTo(rank(b.$2)) : a.$1.compareTo(b.$1));
  return {
    '_type': 'media', 'title': title.trim().isEmpty ? base.host : title.trim(), 'extractor_key': base.host.replaceFirst('www.', ''), 'page': '$base', //
    'thumbnail': thumb.startsWith('http') ? thumb : l.where((e) => e['kind'] == 'Picture' && e['main'] == true).firstOrNull?['url'],
    'entries': [for (final x in s.take(300)) x.$2],
  };
}

/// Runs inside the page: the big pictures (the largest copy the page offers), videos, players of other sites and files.
/// The phone app uses the same text in its own browser.
const pageLook = r'''
(function(){
 var out=[],had={};
 function abs(u){try{return new URL(u,location.href).href}catch(e){return ''}}
 function add(u,k,w,h,t){u=abs(u);if(!/^https?:/.test(u))return;
  u=u.replace(/(i\.pinimg\.com)\/\d+x\d*(_RS)?\//,'$1/originals/').replace(/(pbs\.twimg\.com\/media\/[^?]+\?.*name=)\w+/,'$1orig');
  var id=k+u.split('#')[0];if(had[id])return;had[id]=1;
  var o={url:u,kind:k,main:k!='Picture'?k!='File':(w>=480&&h>=320||h>=480&&w>=320)&&!/logo|avatar|profile_images|sprite|accolade|favicon|\/cms\/|desktop-assets/i.test(path(u))};if(w)o.w=w;if(h)o.h=h;if(t)o.thumb=t;out.push(o);}
 var wide=0;function big(set){var b='',m=0;wide=0;(set||'').split(/,\s+/).forEach(function(p){var x=p.trim().split(/\s+/),n=parseFloat(x[1]||'1');if(x[0]&&n>=m){m=n;b=x[0];wide=/w$/.test(x[1]||'')?n:0}});return b}
 var pic=/\.(jpe?g|png|webp|gif|avif|bmp)$/i,vid=/\.(mp4|webm|mov|m4v|mkv)$/i,snd=/\.(mp3|m4a|flac|wav|ogg|opus)$/i,fil=/\.(zip|rar|7z|apk|exe|msi|pdf|epub|iso|dmg|docx?|xlsx?|pptx?|srt)$/i;
 function path(u){try{return new URL(u,location.href).pathname}catch(e){return ''}}
 document.querySelectorAll('video,audio').forEach(function(v){
  var k=v.tagName=='AUDIO'?'Music':'Video';[v.currentSrc,v.src].concat([].map.call(v.querySelectorAll('source'),function(s){return s.src})).forEach(function(u){
   if(u)add(u,/\.(m3u8|mpd)$/i.test(path(u))?'Video stream':k,v.videoWidth,v.videoHeight,v.poster?abs(v.poster):'')})});
 document.querySelectorAll('iframe').forEach(function(f){var u=f.src||'';
  if(/youtube(-nocookie)?\.com\/embed\/|player\.vimeo|dailymotion\.com\/embed|facebook\.com\/plugins\/video|streamable\.com\/|ok\.ru\/videoembed|rumble\.com\/embed|player\.twitch|soundcloud\.com\/player/i.test(u))add(u,'Page')});
 document.querySelectorAll('img').forEach(function(i){
  var w=i.naturalWidth,h=i.naturalHeight;if(w<200||h<150)return;
  if(i.closest('header,nav,footer')&&w<900)return;
  var a=i.closest('a[href]'),l=a&&pic.test(path(a.href))?a.href:'',s=i.closest('picture')?big([].map.call(i.closest('picture').querySelectorAll('source'),function(x){return x.srcset}).join(', ')):'';
  var b=big(i.srcset);if(b&&wide>w){h=Math.round(h*wide/w);w=wide}
  add(l||b||s||i.getAttribute('data-original')||i.getAttribute('data-full')||i.currentSrc||i.src,'Picture',w,h,i.currentSrc||i.src)});
 var n=0;document.querySelectorAll('div,section,figure,a,li,span').forEach(function(e){if(n++>4000||e.offsetWidth<300||e.offsetHeight<200)return;
  var m=/url\(["']?(https?:[^"')]+)/.exec(getComputedStyle(e).backgroundImage||'');if(m)add(m[1],'Picture',e.offsetWidth,e.offsetHeight,m[1])});
 document.querySelectorAll('a[href]').forEach(function(a){var p=path(a.href);if(vid.test(p))add(a.href,'Video');else if(snd.test(p))add(a.href,'Music');else if(fil.test(p))add(a.href,'File');else if(pic.test(p))add(a.href,'Picture',0,0,'')});
 var q=function(p){var e=document.querySelector('meta[property="'+p+'"],meta[name="'+p+'"]');return e?e.content:''};
 var ov=q('og:video:secure_url')||q('og:video')||q('twitter:player:stream');if(ov&&vid.test(path(ov)))add(ov,'Video');
 var oi=q('og:image')||q('twitter:image');if(oi&&!out.length)add(oi,'Picture',600,600,oi);
 return JSON.stringify({url:location.href,title:q('og:title')||document.title,thumb:oi?abs(oi):'',items:out.slice(0,400)});
})()
''';
