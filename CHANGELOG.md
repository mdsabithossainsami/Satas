# What changed

## 1.33.0 for Windows and Linux, 1.3.0 for Android

**Satas keeps itself up to date**
- **Settings → Update Satas**: which version you have, whether there is a newer one, and one button that brings it
- **Look for a new Satas**: asks this GitHub page once a day and tells you. On from the start, and you can turn it off
- Windows and Linux: **Update by itself** gets the new one in the background. Windows puts it in place when you close Satas, Linux at once, for the next start. Off from the start. The .deb package you built yourself still asks for your password
- Android: **Get it by itself** on Wi-Fi. Android always asks you before it installs
- Every file is compared with the checksum GitHub shows before it is used

**DNS**
- Every provider has its own small mark, so you find it faster
- New on a PC: Gcore, AliDNS, Yandex (three kinds), Comodo Secure DNS, Verisign Public DNS and Alternate DNS. Satas says clearly which of them are **not encrypted**
- New on Android: Gcore, OpenDNS (two kinds), AliDNS and Yandex (two more kinds)
- Linux: several servers of the Safety list could not be switched on. They can now

**Small things**
- Messages at the bottom with a button go away by themselves again

## 1.32.0 for Windows and Linux, 1.2.0 for Android

**Downloads**
- Public posts on Facebook and Instagram: pictures, whole albums, videos and reels
- Many more websites. When a page shows nothing at first, Satas on a PC opens it in your own browser program, with an empty profile of its own, and looks for pictures and videos there
- A page needs a sign-in? You can sign in yourself, in the window of that page. Satas never sees your password, and **Forget them** removes the sign-ins again
- The page is simple now: paste a link, choose the quality, Download. Everything else is behind **More options**
- Several pictures come as a grid. Take all of them, or only some

**In the background (Windows)**
- Satas keeps counting after you close its window, and a small icon near the clock shows it. Turn the icon on or off in **Activity**
- If the recorder stops for any reason, it starts again by itself
- What was counted is saved before Windows turns off

**Keys and clicks**
- Windows: strange "keys" that no keyboard has are no longer counted
- Linux: counted now too, on desktops with X11. Only how often, never what you type. Wayland does not allow it

**Disks**
- Which app read and wrote how much, by day and by hour

**Android**
- The hotspot, live: who is connected, the speed, and how much each device used. With several devices at once Android gives only one total, so Satas says "about"
- Listening time in the music report, without asking to read your notifications

**New in Windows since 1.28.0**
- Satas opens at once, in front and in full size. Clicking the icon again brings the same window back
- **Ads blocked** on Home: right now, today and in total. The numbers come from my free ad blocker Dhaal; without it, Satas offers to install it
- **More free apps** in Settings: DockFinder and Dhaal, with **Install now** or from GitHub. The file is checked before it is used
- Explore starts with 22 links for films, live sports and animation, all from official or free places
- My mail address at the end of Settings, for problems, ideas and anything else
- **Midnight** is now the colour from the start. If you chose another one, it stays
- The Satas Bar is gone. DockFinder does this better, as an app of its own
- Repaired: links could get lost when two pages opened the list at the same moment

There was no 1.29.0 or 1.31.0 to download; what was made for them is in this version. The Mac stays at 1.27.0 and is in the same release.

## 1.30.0 for Linux

**Updates itself**
- Satas now finds its own new versions here on GitHub and puts them in place: **Updates**, the first card. It looks once a day and only tells you; you decide
- The file is compared with its checksum and tried before it takes the place of the old one. If something is wrong, the old one stays
- No internet on that PC? **Update from a file** takes a file from Downloads or a USB drive

**Memory**
- New tab **RAM**: what uses the memory now and over the days, what was read and written, a history, and a boost that can work by itself
- **Clear CPU** on Home lets busy apps in the background wait their turn. Nothing is closed

**Looks**
- New card style **Liquid glass**: clear, bent light at the edges, and a soft light that follows the mouse
- Hard lines in soft colours are gone

**Safer data**
- Everything Satas records is written to a new file first. A power cut in the middle no longer loses the day
- A damaged file is kept beside the new one instead of being written over

To get this version, download it once by hand. From then on it updates from inside the app. Windows, Mac and Android stay at their versions: they are in the same release.

## 1.28.0 for Windows

**Easy on every PC, new or old**
- Satas now starts on a PC where nothing else was ever installed. Before, it could say that `MSVCP140.dll` was not found
- Secure downloads work on a brand-new Windows too, where many certificates are still missing
- The window fits small screens

**Tools only when you need them**
- The first time you paste a video link, Satas tells you what it needs and how big it is, and gets it when you say yes. Then it goes on with your link by itself
- About 100 MB instead of 200 or more
- You can put the window away and go on; when the connection drops, it continues where it stopped
- Every tool is checked against its makers' checksum before it is used

**An update icon beside every tool**
- In Downloads, Wormhole and Updates: one press looks for a newer version, asks, and gets it
- **Newest Satas** in Updates opens the page with the newest setup file

**Repaired**
- Updates no longer says that everything is up to date when a part could not be checked
- The scroll bar no longer covers the tab icons in a small window
- Virus definitions that were never downloaded are no longer shown as 65535 days old
- A virtual drive no longer asks for the disk helper

Mac, Linux and Android stay at their versions: they are in the same release.

## 1.27.0 (Windows, Mac, Linux) and 1.1.0 (Android)

**Now also for Mac**
- One file for Apple chips and Intel, macOS 12 or newer
- What is different there is listed in [All features](docs/FEATURES.md#-what-is-different-on-a-mac)

**Lighter**
- Taken out, because few people need them: gym, weight, BMI, age, food and medicine, budget, plans. On the phone also class routine, exams, CGPA and the paper scanner
- What you wrote there is not deleted. The [older version](../../releases/tag/v1.26.23) still has these parts and stays online
- The Android app is smaller

**Built in the open**
- The files for Mac and Linux are built on GitHub's own computers: [how](.github/workflows)

## 1.0.0 for Android

- First public version for phones, an app of its own: downloader, music, screen time, data, battery, files, Wi-Fi tools, Secure Folder, notes, study and more
- It does not ask for Accessibility or for reading your notifications

## 1.26.23 for Linux

- Satas now runs on Linux: one file (AppImage) for the usual kinds, and a `.tar.gz`
- The same tabs as on Windows, with everything that reads the PC written again for Linux
- What works only on Windows is listed in [All features](docs/FEATURES.md#-what-is-different-on-linux)

## 1.26.23

**Made for everyone**
- Electricity cost now works anywhere: your own currency, your own price for a kWh, or the numbers of one bill
- Works on PCs without a battery too, and shows what this PC is
- Parts that were only useful in one country are gone

**Make it yours**
- Every tab has a button to hide parts you don't use and to bring them back
- Whole tabs can be hidden, not only moved
- Explore has a page to add, rename, move, delete and bring back categories
- Fewer starting categories in Explore; a deleted category stays deleted

**Small things**
- Removing Satas also removes its scheduled task and the start of the Satas Bar

## 1.26.22

- First public version
