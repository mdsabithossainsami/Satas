<p align="center">
  <img src="images/banner.svg" alt="Satas for Windows" width="100%">
</p>

<p align="center">
  <b>Version 1.26.22</b> &nbsp;·&nbsp; Windows 10 / 11, 64-bit &nbsp;·&nbsp; no account &nbsp;·&nbsp; no ads &nbsp;·&nbsp; no Satas server
</p>

<p align="center">
  <a href="../../releases/latest"><b>⬇️ Download Satas-Setup-1.26.22.exe</b></a>
</p>

---

Satas is a desktop app that shows how your PC is doing and puts everyday tools in one place: drive health, battery, network, screen time, downloads, file sharing, notes and safety checks. The text in the app is simple English.

This page holds only the installer. The source code is not published here.

## ✨ What is inside

| Area | What it does |
|---|---|
| 🏠 **Home** | Processor, memory, drive and network at a glance. Running apps, power modes, crash history, junk cleaner, uninstaller |
| 💽 **Disks** | Health and temperature of SSDs and hard disks, with the reasons in plain words. History per drive, speed test, what fills the space, duplicate files |
| 🔋 **Battery** | Real capacity, wear, charge history, which apps use it, and what the laptop's electricity costs in taka |
| 📶 **Network** | Live speed, Wi-Fi details, ping, speed test, devices on your network, data used per app and per Wi-Fi, encrypted DNS |
| ⏱️ **Activity & History** | Screen time per app, on / sleep times, a page for every day, number of clicks and key presses |
| ⬇️ **Downloads** | Video, music and files through yt-dlp, big files and torrents through aria2, Telegram through tdl |
| 🔁 **Share** | Send files nearby (works with LocalSend) or far away with a code (Magic Wormhole), VPN page |
| 📝 **Life** | Tasks, calendar, notes, plans, budget, food and health, gym, weight, BMI, age, ZIP / 7z, DESCO and WZPDCL electricity bills |
| 🧭 **Explore** | Your browser bookmarks and a big list of free, useful websites |
| 🛡️ **Security & Cyber Lab** | Password vault, 2FA codes, link check, about 30 safety checks for Windows, Wi-Fi guard, who is on your Wi-Fi, short lessons |
| 🔄 **Updates** | New versions of your programs, Windows and drivers in one list |
| 🍎 **Satas Bar** | A slim menu bar at the top of the screen, if you want one (off at first) |

## 📥 How to install

1. Open [**Releases**](../../releases/latest) and download `Satas-Setup-1.26.22.exe`.
2. Run it. It installs for your own Windows account and needs no administrator.
3. Windows will probably show a blue **"Windows protected your PC"** box. That is because the file is **not signed** with a paid certificate, so Windows does not know who made it. If you trust this page, press **More info → Run anyway**. If you are not sure, don't install it.

### Check that your download is the real one

Open PowerShell in the download folder and run:

```powershell
Get-FileHash .\Satas-Setup-1.26.22.exe -Algorithm SHA256
```

It must show exactly this:

```
de36a6800f40bf100bc9448cb22735591e03e80f976aa873536c9d941ed2cd41
```

## 🔒 What stays on your PC

- Everything Satas saves is in `%LOCALAPPDATA%\Satas` on your PC. There is no account and no Satas server.
- Settings, notes, saved passwords and 2FA keys are encrypted with your Windows account (Windows DPAPI). History, such as screen time and Wi-Fi names, is in normal files in the same folder.
- **Clicks and keys are counted as numbers only**: how many times each key or button was pressed, per day and hour. What you type, and in which order, is never saved.

**Satas goes online for:**

- what you open or press: downloads, link and website checks, speed test, public IP, bills, sharing, VPN list, link lists;
- a check about once a day for new versions of the tools it has fetched (GitHub) and of your programs (Windows' own `winget`), and once a week for the link lists. The tools and link lists then update by themselves; you can turn that off in **Updates**.

Those websites see your request, as they would in a browser.

**Good to know before you start:**

- Screen time recording starts with Windows and is **on** after the first start. Turn it off in **Activity**.
- The Wi-Fi guard is on too. It only looks at your own network and warns you about new devices. Turn it off in **Cyber Lab**.

## 🧰 Free tools Satas can fetch

The installer does **not** contain these. Satas gets each one from its makers' official GitHub page when you set up the part that needs it. Thank you to everyone who makes them!

| Tool | Used for | Licence |
|---|---|---|
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | Video and music downloads | Unlicense |
| [FFmpeg](https://ffmpeg.org) ([yt-dlp's builds](https://github.com/yt-dlp/FFmpeg-Builds)) | Joining and converting video and sound | GPL |
| [Deno](https://github.com/denoland/deno) | Needed by yt-dlp for YouTube | MIT |
| [aria2](https://github.com/aria2/aria2) | Torrents and big files | GPL-2.0 |
| [tdl](https://github.com/iyear/tdl) | Telegram downloads with your own account | AGPL-3.0 |
| [wormhole-william](https://github.com/psanford/wormhole-william) | Sending files with a code | MIT |
| [7-Zip](https://github.com/ip7z/7zip) | ZIP / 7z with a password | LGPL-2.1 and others |
| [smartmontools](https://github.com/smartmontools/smartmontools) | Health of drives behind USB | GPL-2.0 |

Satas also works with [Nmap](https://nmap.org), [Wireshark](https://www.wireshark.org) and [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) if you have them. The website lists in Explore come from [FMHY](https://fmhy.net); torrent, pirate and crack sites are left out. Satas is made with [Flutter](https://flutter.dev). It is not connected to any of these projects.

## 🧪 What has not been tested yet

Satas is a one-person project and has been tried on **one Windows 11 laptop**. Windows 10 has not been tried. These parts are built but not tested for real:

- Telegram sign-in
- connecting to a free VPN
- LocalSend with a real phone
- counting files copied to USB
- some USB and older drives
- brightness keys in the click counter
- installing updates from the Updates tab
- the duplicate finder on screen
- changing the DNS server, and the one-click fixes in the safety check
- WZPDCL with a real bill

Satas is given as it is, without any guarantee. Keep a backup of important files, as you should with any program.

## 🙏 Please use it fairly

Download only what you are allowed to download. Scan only your own network and devices.

## 🗑️ How to remove it

1. In Satas, open **Settings** and turn off *Keep disk history when Satas is closed* and *Satas Bar*.
2. To delete your data too, press **Settings → Delete all Satas data**.
3. Remove **Satas** in Windows Settings → Apps.

Without step 2, your data stays in `%LOCALAPPDATA%\Satas`, so a later install finds it again.

---

## 🇧🇩 বাংলায় সংক্ষেপে

**Satas** একটা Windows অ্যাপ। এক জায়গায় দেখা যায় ডিস্কের স্বাস্থ্য, ব্যাটারি, নেটওয়ার্ক, স্ক্রিন টাইম; সাথে আছে ডাউনলোড, ফাইল শেয়ার, নোট, পাসওয়ার্ড আর নিরাপত্তা পরীক্ষা।

- **ইনস্টল:** [Releases](../../releases/latest) থেকে `Satas-Setup-1.26.22.exe` নামিয়ে চালান। ফাইলটা সাইন করা নয়, তাই Windows নীল সতর্কবার্তা দেখাতে পারে। বিশ্বাস করলে **More info → Run anyway** চাপুন।
- **আপনার তথ্য:** সব আপনার PC-তেই থাকে। কোনো অ্যাকাউন্ট বা Satas সার্ভার নেই। কী-বোর্ডের শুধু সংখ্যা গোনা হয়, কী লিখছেন তা কখনো সেভ হয় না।
- **মনে রাখবেন:** স্ক্রিন টাইম রেকর্ড শুরু থেকেই চালু থাকে; **Activity** থেকে বন্ধ করা যায়।
