# All features

Every tab has a **Choose what this tab shows** button at the top right. With it you can hide any part named here and bring it back later. Whole tabs can be moved or hidden with the arrows at the bottom of the side bar.

- [Home](#-home) · [Disks](#-disks) · [Battery and electricity](#-battery-and-electricity) · [Network](#-network) · [Activity and History](#️-activity-and-history)
- [Downloads](#️-downloads) · [Share](#-share) · [Life](#-life) · [Explore](#-explore)
- [Security](#️-security) · [Cyber Lab](#-cyber-lab) · [Updates](#-updates) · [Look and more](#-look-and-more)
- [What is different on a Mac](#-what-is-different-on-a-mac) · [What is different on Linux](#-what-is-different-on-linux) · [Satas on Android](#-satas-on-android)

## 🏠 Home

- One line that says if everything is fine, and what is worth a look
- Processor, memory and battery, live
- Power modes, and a button that frees memory
- Junk cleaner, uninstaller, programs that start with Windows, crash history
- Every running app with its memory and processor use
- Ads and trackers blocked right now, today and in total, if you use my free ad blocker Dhaal (Windows)
- All details about the PC: board, memory, graphics, Windows and more

## 💽 Disks

- Health in percent, with the reasons in plain words
- Temperature, hours of use, how much was written in all
- A history for every drive, also for the ones that are not plugged in now
- Speed test
- Which app read and wrote how much, by day and by hour
- What fills the space, and a finder for files that are saved twice

## 🔋 Battery and electricity

On a laptop:

- Real capacity compared with new, wear, full charges, how long it should still last
- Watts in and out, live; time until full or empty
- Every time you charged, and which apps use the battery most

On any PC, also a desktop without a battery:

- **What the electricity of the PC costs** today, this month, the whole month and a year
- You type your own price for one kWh, or the total and the units of one bill. The currency sign comes from your Windows and can be changed
- How much of your home's bill is this PC
- Room for a monitor or other things on the same socket
- A page about this PC: maker, model, processor, graphics, memory

No PC measures its own wall socket. On battery the numbers are measured; plugged in, or on a desktop, they are a careful estimate, and Satas says so.

## 📶 Network

- Live speed, data used per app, per day and per Wi-Fi
- Wi-Fi signal and safety, ping, speed test
- Devices on your network
- Who can see what about you online, encrypted DNS

## ⏱️ Activity and History

- Screen time per app and per hour, sittings, when the PC was on or asleep
- How often keys and mouse buttons were pressed (numbers only, never what you type)
- One page for every day, kept as long as you like
- Counting goes on when the window is closed. On Windows a small icon near the clock shows it; you can turn the icon off

## ⬇️ Downloads

- Paste one link or many: video, music, pictures, playlists, files, magnet links and torrent files
- Public posts on Facebook and Instagram, with whole albums, and many other websites. Several pictures come as a grid to choose from
- Choose the quality and press Download. Only the sound, subtitles, a part of a video and more are behind **More options**
- If a page needs a sign-in, you sign in yourself in the window of that page. Satas never sees the password, and you can make it forget the sign-in
- Pause, continue, start later
- Files from Telegram groups you are in, with your own account
- On Windows, Satas asks before it gets a tool for the first time, and an icon beside each tool looks for a newer version

Download only what you are allowed to download.

## 🔁 Share

- Send and receive on the same Wi-Fi, also with phones that have LocalSend
- Send to anyone with a short code (Wormhole)
- A list of free VPNs
- A history of what was sent, how much and how fast, USB drives too

## 📝 Life

Tasks with repeats, calendar and events, habits, notes, ZIP and 7z with or without a password, files locked with AES-256.

Up to version 1.26.23 this tab also had plans, budget, food and medicine, gym, weight, BMI and age. If you want them, take that [older version](../../../releases/tag/v1.26.23): what you wrote there is still on your PC.

## 🧭 Explore

- 22 links to begin with (Windows): films, live sports and animation, from official and free places. Delete what you don't want; it does not come back
- Bookmarks from your browsers, sorted into categories by themselves (you can turn that off)
- **Edit categories**: add, rename, give them an icon and a colour, move, delete and bring back. A category you delete stays deleted
- A check that shows which links work, moved or are dead
- A big list of free websites, without torrent, pirate and crack sites

## 🛡️ Security

- Password vault and login codes (2FA), encrypted on this PC
- Is this link safe? Was my password leaked?
- Antivirus, firewall and Windows Update at one look
- Who used the camera, microphone and location, and what starts with Windows

## 🧪 Cyber Lab

- About 30 safety checks (about 20 on a Mac or on Linux), each explained, many with a one-click fix that can be undone
- Wi-Fi guard: new devices, false routers and copies of your Wi-Fi
- What is running, what starts by itself, who talks to the internet
- Check a file, an e-mail, a website or your router
- Bait files that warn early about ransomware
- Short lessons with questions, cheat sheets, small helpers

Scan and record only your own devices and networks.

## 🔄 Updates

Programs, Windows, drivers and the tools Satas uses, in one list. Update one, or everything. Every tool has its own update icon. Satas keeps itself up to date too, if you want: **Settings → Update Satas**.

## 🎨 Look and more

- 20 colour themes (Satas for Windows starts in **Midnight**), glass style, moving background, text size
- **More free apps** (Windows): get [DockFinder](https://github.com/mdsabithossainsami/MyDockFinder), a menu bar and a Dock, and [Dhaal](https://github.com/mdsabithossainsami/Dhaal), an ad blocker, with one click. Satas fetches them from their GitHub pages and checks the file before it is used
- My mail address, at the end of Settings
- A backup of everything Satas saved, in one locked file
- Search with **Ctrl + K** (**⌘ K** on a Mac) opens any tab or tool

## 🍏 What is different on a Mac

Almost everything above works on a Mac too. These things do not, or not as well:

| | On a Mac |
|:--|:--|
| Number of blocked ads, More free apps | Not there: Dhaal and DockFinder are made for Windows |
| Keys and clicks | Only how many there were in all. Which key was pressed is not known, so there is no picture of the keyboard |
| Health of drives | macOS itself says only "healthy" or "failing". Temperature, wear and errors need the free smartmontools, which Satas can get from [Homebrew](https://brew.sh) |
| Heat and speed of the processor | macOS does not show them to other programs |
| Data used per app | Counted while the background recorder runs |
| Who used the camera and microphone | Only who uses the microphone right now, no history |
| Updates | macOS, and the programs from Homebrew. Apps from the App Store and most others update themselves |
| Encrypted DNS | macOS wants you to allow the new setting yourself in System Settings |
| Torrents, network scans | The helpers for them (aria2, Nmap, Wireshark) come from Homebrew |
| Changes to the system | macOS asks for your password in its own window. Satas never sees it |

Passwords and login codes are encrypted, and the key lies in the same folder, which only your account can open. Turn on **FileVault** in System Settings, so that nobody can read the drive if the Mac is stolen.

## 🐧 What is different on Linux

Almost everything above works on Linux too. These things do not, or not as well:

| | On Linux |
|:--|:--|
| Number of blocked ads, More free apps | Not there: Dhaal and DockFinder are made for Windows |
| How often keys and mouse buttons were pressed | Counted on desktops with X11. Wayland tells no app about keys in other windows, so nothing is counted there |
| Screen time per app | On GNOME and KDE with Wayland only the total can be counted, not each app |
| Data used per app | A rough number. Short connections are missing |
| Who used the camera and microphone | Only who uses them right now, no history |
| Updates | The programs and the system come from the store of your Linux (apt, dnf, pacman, zypper), Flatpak and Snap. Satas also updates itself |
| Clear RAM | Many desktops let no app hand back the memory of others. Then only the file cache can be cleared, with your password |
| Changes to the system | Your desktop asks for your password in its own window. Satas never sees it |

Passwords and login codes are encrypted on Linux as well, but the key lies in the same folder. Other accounts on the PC cannot read it; someone who takes the disk out can. If you are afraid of that, encrypt the whole disk.

## 📱 Satas on Android

An app of its own, made for a phone. **Find** opens every part by its name.

**Downloads and music**

- Downloader: share a link to Satas, or paste it. Video, music, pictures or a whole album from a grid, also from public posts on Facebook and Instagram; quality, language, subtitles, playlists; pause and continue
- YT Music: search, play, save on the phone, lyrics, sound mixer

**The phone**

- Screen time, unlocks, how often each app was opened
- Data for each app, a data pack with a warning, a history for every day
- Battery: charging, health, heat
- Storage: what fills the phone, files saved twice, big apps, ZIP

**Network**

- Speed test, devices on your Wi-Fi, a list of every Wi-Fi you joined, a warning about fake Wi-Fi
- Your hotspot live: who is connected, how fast, and how much each device used
- DNS that blocks ads, your own WireGuard VPN, a comparison of free VPNs
- Firewall: no internet for the apps you choose

**Private things and safety**

- Secure Folder for photos and files, password vault, login codes (2FA)
- A lock for Satas with PIN or fingerprint, and a photo of who typed a wrong PIN
- Is this link, QR code or APK safe? Take the place and camera details out of a photo
- Which apps used the camera and the microphone, and what each app is allowed to do
- Satas Space: a second space on the phone for apps
- Backup of all Satas data in one locked file

**Every day**

- Calendar, tasks with reminders, habits, notes, ZIP files

**Share**

- Send files to a PC or phone beside you, also to Satas on Windows, Mac or Linux

What the PC version has and the phone does not: torrents, Telegram downloads, sending with a code, disk health, electricity cost, Cyber Lab, Updates and the number of blocked ads.
