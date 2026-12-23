import 'package:flutter/material.dart';

import '../../core/store.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import '../tools/safety.dart';
import 'lab_pages.dart';
import 'people_page.dart';
import 'toolkit_page.dart';
import 'watch_page.dart';
import 'wifi_page.dart';

/// A short lesson: a picture in words, what to remember, something to try in Satas, and one question.
class Lesson {
  final String id, title, like;
  final IconData icon;
  final List<String> points;
  final String tryIt;
  final Widget Function() page;
  final String question;
  final List<String> answers; // the first one is right; they are shown in another order
  final String why;
  const Lesson(this.id, this.icon, this.title, this.like, this.points, this.tryIt, this.page, this.question, this.answers, this.why);
}

final lessons = <Lesson>[
  Lesson('ip', Icons.home_rounded, 'IP address', 'An IP address is the house number of a device. Letters (data) need it to arrive.', [
    'Inside your home the numbers start with 192.168 or 10. Your router gives them out.',
    'The whole home shares one number on the internet. Websites see that one.',
    'A number can change; the hardware address (MAC) of a device mostly stays.',
  ], 'See the house numbers in your home', () => const PeoplePage(), 'Which of these is inside a home?', ['192.168.0.12', '142.250.193.78', 'youtube.com'], '192.168… is kept for homes and offices. It cannot be reached from the internet directly.'),
  Lesson('port', Icons.meeting_room_rounded, 'Port', 'If the IP address is the house, a port is a door. Each program waits behind its own door.', [
    '443 is for encrypted websites, 80 for unencrypted ones, 22 for remote control of Linux, 445 for Windows file sharing.',
    'An open door is not bad by itself. A forgotten one is.',
    'Checking doors is called a port scan. Only do it on your own devices.',
  ], 'Look at the open doors of this PC', () => const WatchPage(start: 1), 'What does an open port mean?', ['A program is waiting there for others', 'The device has a virus', 'The Wi-Fi password is weak'], 'Something is listening. Whether that is good depends on what it is.'),
  Lesson('dns', Icons.contact_phone_rounded, 'DNS', 'DNS is the phone book of the internet: it turns youtube.com into a number.', [
    'Whoever runs your phone book sees every website name you open. Normally that is your internet company.',
    'A false phone book can send you to a fake site.',
    'Encrypted DNS keeps the names private on the way.',
  ], 'Ask the phone book yourself', () => const WebLabPage(), 'What does DNS do?', ['Turns a website name into an IP address', 'Encrypts your files', 'Makes the Wi-Fi stronger'], 'Without it you would have to type numbers.'),
  Lesson('https', Icons.lock_rounded, 'HTTPS and the padlock', 'HTTP is a postcard, HTTPS is a closed envelope.', [
    'With HTTPS nobody on the way can read or change what you send. They still see which website you open.',
    'The padlock says the way is safe, not that the owner is honest. Fake shops have a padlock too.',
    'If the browser warns about a certificate, do not go on.',
  ], 'Look at the certificate of a website', () => const WebLabPage(), 'A site has a padlock. What is certain?', ['The connection is encrypted', 'The shop is honest', 'The site has no virus'], 'Anybody can get a certificate for free, also a cheat.'),
  Lesson('phish', Icons.phishing_rounded, 'Phishing', 'Someone in a postman\'s uniform asks for your key. The uniform is false.', [
    'Signs: hurry ("today or your account is closed"), a strange sender address, a link that does not match the name.',
    'Read a web address from the right: in paypal.com.pay-now.xyz the owner is pay-now.xyz.',
    'No bank or payment app ever asks for your PIN or a code from an SMS.',
  ], 'Check a link', () => const LinkPage(), 'Who owns "facebook.com.login-help.top"?', ['login-help.top', 'facebook.com', 'login.com'], 'The last two parts before the first / decide.'),
  Lesson('pass', Icons.password_rounded, 'Passwords and 2FA', 'One key for every door is a disaster when you lose it.', [
    'Length beats odd signs: four random words are better than P@ss1.',
    'A different one for every site. A password store remembers them for you.',
    '2FA is a second lock: even with your password a thief stays outside.',
  ], 'Make a strong one', () => const PasswordsPage(), 'Which is the strongest?', ['river-lamp-mango-seventeen', 'P@ssw0rd!', 'your name and birth year'], 'It is long and not in any list of known passwords.'),
  Lesson('hash', Icons.fingerprint_rounded, 'Hash', 'A hash is the fingerprint of a file. Change one letter and it is completely different.', [
    'From the fingerprint you cannot build the file again. That is not encryption, which can be undone with a key.',
    'Compare a download\'s SHA-256 with the one on the maker\'s site: equal means nobody changed it.',
    'VirusTotal finds known viruses by their hash.',
  ], 'Take a fingerprint', () => const ToolkitPage(start: 1), 'Two files have the same SHA-256. So…', ['They are the same file', 'Both are safe', 'Both have the same name'], 'Safe or not is another question.'),
  Lesson('arp', Icons.theater_comedy_rounded, 'ARP spoofing', 'Someone in your street says "I am the postman, give me your letters", and passes them on after reading.', [
    'On a Wi-Fi, a device can claim to be the router. Then your traffic goes through it.',
    'HTTPS keeps the content closed even then; names of sites can leak.',
    'Satas looks every 2 minutes whether the router\'s hardware address is still the same.',
  ], 'Open the Wi-Fi guard', () => const WifiWatchPage(), 'What protects you best on a café Wi-Fi?', ['HTTPS or a VPN', 'A long computer name', 'Turning the screen darker'], 'Both keep what you send in a closed envelope.'),
  Lesson('nmap', Icons.radar_rounded, 'Nmap', 'Nmap walks through the street, rings every bell and writes down which doors are open.', [
    '-sn: only who is at home. -F: the 100 most common doors. -sV: which program is behind the door. -O: which system it is.',
    'Start with "Who is online", then look at one device.',
    'Scanning strangers can be against the law. scanme.nmap.org is there to practise on.',
  ], 'Try your first scan', () => const WifiWatchPage(start: 1), 'Which option shows only who is online?', ['-sn', '-sV', '-O'], 'It skips the doors, so it is quick.'),
  Lesson('shark', Icons.graphic_eq_rounded, 'Wireshark', 'Wireshark opens a window on the wire: every small packet that passes, with sender and receiver.', [
    'Read a line like a letter: from (source), to (destination), language (protocol), content.',
    'Filters keep it readable: "dns" for names, "tls.handshake.extensions_server_name" for sites, "ip.addr == 192.168.0.5" for one device.',
    'On Wi-Fi you see your own traffic. Encrypted content stays closed.',
  ], 'Watch your own traffic', () => const WifiWatchPage(start: 2), 'You open a bank site and record it. What can you read?', ['The site\'s name, not the content', 'Your password', 'Nothing at all'], 'The name is sent openly at the start; the rest is encrypted.'),
  Lesson('ransom', Icons.lock_person_rounded, 'Ransomware', 'A thief who does not take your things but puts a lock on every cupboard and sells you the key.', [
    'It comes by mail attachments, cracked programs and open Remote Desktop.',
    'A backup that is not always plugged in is the only sure help.',
    'Bait files warn you early: nobody should touch them.',
  ], 'Set out bait files', () => const WatchPage(start: 6), 'What helps most after an attack?', ['A backup on a drive that was not connected', 'Paying quickly', 'Restarting the PC'], 'Paying often brings nothing back. A drive that was connected may be locked too.'),
];

Set<String> lessonsDone() => {...((Store.jsonOf('lessons') as List?) ?? const []).cast<String>()};

class LearnPage extends StatefulWidget {
  const LearnPage({super.key});
  @override
  State<LearnPage> createState() => _LearnPageState();
}

class _LearnPageState extends State<LearnPage> {
  String? open;
  final picked = <String, String>{};

  @override
  void initState() {
    super.initState();
    final d = lessonsDone();
    open = lessons.where((l) => !d.contains(l.id)).firstOrNull?.id;
  }

  @override
  Widget build(BuildContext context) {
    final done = lessonsDone();
    return GlassPage(title: 'Learn step by step', subtitle: '${lessons.length} short lessons, 2 minutes each', back: true, children: [
      Glass(
        tint: done.length == lessons.length ? AppColors.green : null,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(done.length == lessons.length ? 'You know the basics now. Next stop: Practice sites.' : '${done.length} of ${lessons.length} done', style: T.title),
          const SizedBox(height: 10),
          GlassBar(done.length / lessons.length),
        ]),
      ),
      for (final (i, l) in lessons.indexed) _lesson(i, l, done.contains(l.id)),
    ]);
  }

  Widget _lesson(int i, Lesson l, bool done) {
    final on = open == l.id, got = picked[l.id];
    final order = [...l.answers]..sort((a, b) => a.length != b.length ? a.length.compareTo(b.length) : a.compareTo(b));
    return Glass(
      onTap: () => setState(() => open = on ? null : l.id),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(l.icon, done ? AppColors.green : AppColors.cyan, '${i + 1}. ${l.title}', subtitle: on ? null : l.like, trailing: Icon(done ? Icons.check_circle_rounded : (on ? Icons.expand_less_rounded : Icons.expand_more_rounded), color: done ? AppColors.green : AppColors.sub)),
        if (on) ...[
          const SizedBox(height: 12),
          Text(l.like, style: T.title.copyWith(height: 1.4)),
          const SizedBox(height: 10),
          for (final p in l.points)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Padding(padding: const EdgeInsets.only(top: 7, right: 10), child: Icon(Icons.circle, size: 6, color: AppColors.cyan)), Expanded(child: Text(p, style: T.body.copyWith(height: 1.4)))]),
            ),
          const SizedBox(height: 8),
          GlassButton(l.tryIt, icon: Icons.play_arrow_rounded, primary: false, onPressed: () => SubPage.open(context, l.page())),
          const SizedBox(height: 16),
          Text(l.question, style: T.title),
          const SizedBox(height: 8),
          for (final a in order)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() {
                  picked[l.id] = a;
                  if (a == l.answers.first) Store.setJson('lessons', {...lessonsDone(), l.id}.toList());
                }),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(children: [
                    Icon(got == a ? (a == l.answers.first ? Icons.check_circle_rounded : Icons.cancel_rounded) : Icons.circle_outlined, size: 20, color: got == a ? (a == l.answers.first ? AppColors.green : AppColors.red) : AppColors.sub),
                    const SizedBox(width: 10),
                    Expanded(child: Text(a, style: T.body)),
                  ]),
                ),
              ),
            ),
          if (got != null) Text(got == l.answers.first ? 'Right. ${l.why}' : 'Not that one. Try again.', style: T.sub.copyWith(color: got == l.answers.first ? AppColors.green : AppColors.amber)),
        ],
      ]),
    );
  }
}
