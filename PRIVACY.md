# Privacy

The short version: **your data stays on your PC.** There is no account, no Satas server, no ads and no tracking.

## What Satas saves, and where

Everything is in one folder on your PC: `%LOCALAPPDATA%\Satas` on Windows, `~/Library/Application Support/Satas` on a Mac, `~/.local/share/satas` on Linux.

| What | How it is kept |
|:--|:--|
| Settings, notes, bookmarks, saved passwords, login codes | Encrypted. On Windows with your Windows account; on a Mac and on Linux with a key in the same folder that only your account can read |
| Screen time, minutes the PC was on, drive and battery history, data used, names of Wi-Fi networks and devices | Normal files in the same folder |
| Keys and clicks (Windows, Mac, Linux with X11) | **Only how often** each was pressed, per day and hour. Never the order, never the text. On a Mac not even which key, only how many in all |
| Sign-ins for downloads, only if you make one | In a separate, empty browser profile inside the same folder. Your normal browser is not touched. **Downloads → Downloader settings → Forget them** deletes it |

## When Satas goes online

- **When you use something that needs it:** downloads, link and website checks, speed test, your public address, sharing, VPN list, website lists. The website you use sees your request, as it would in a browser.
- **When a page for a download shows nothing at first:** Satas on a PC opens it once more in your own browser program, with that separate profile. If you signed in there, your sign-in goes only to the website it belongs to. Satas never sees your password.
- **Use my browser sign-in** (Downloads, off from the start): only if you turn it on, Satas reads the sign-in of your own browser on this PC and sends it only to that website.
- **About once a day:** a look for new versions of the tools it has fetched, of Satas itself (GitHub; on Windows, Linux and Android), and of your programs (the update tool of Windows, of macOS and Homebrew, or of your Linux).
- **About once a week:** the website lists.
- **When you press "Install now"** for DockFinder or Dhaal: their pages on GitHub. Nothing is fetched before.

The number of blocked ads on Home comes from Dhaal on the same PC. Satas asks only for the sums, never which pages, and sends them nowhere.

You can turn off the look for a new Satas in **Settings → Update Satas**, the other automatic updates in **Updates**, and the weekly link check in **Explore**.

## What is on from the start

- **Screen time.** It starts when you sign in. Turn it off in **Activity**.
- **Wi-Fi guard.** It looks only at your own network and warns about new devices. Turn it off in **Cyber Lab**.
- **Bookmarks from your browsers** are read on this PC for the Explore tab. Turn it off in **Explore → All links**.

## Android

Everything stays inside the app on your phone. Notes, passwords, login codes and the Secure Folder are encrypted with a key that the phone keeps. Nothing goes into Google's cloud backup.

Satas on Android asks for a permission only for the part that needs it:

| Permission | Why |
|:--|:--|
| Usage access | Screen time, unlocks and data per app |
| All files | Storage, duplicates, ZIP and the file browser |
| Location and nearby devices | Android hides the name of your Wi-Fi without it. Satas does not save where you are |
| Camera | QR codes, and the break-in photo if you turn it on |
| Physical activity | Counting steps |
| Notifications | Downloads, reminders and the data warning |
| VPN | Your own WireGuard server, and the firewall, which stays on the phone |
| Device admin | Only for **Satas Space**, a second space for apps, if you set it up |

It does **not** ask for Accessibility, for reading your notifications, or for your SMS, contacts or calls.

It goes online for the part you use (downloads, music, lyrics, link check, speed test, website lists), for the music lists you told it to follow, at most once a day, before a download, to look for a new yt-dlp on GitHub, and once a day to look there for a new Satas (**Settings → Update Satas** turns that off).

## Delete everything

**Settings → Delete all Satas data**, or delete the folder: `%LOCALAPPDATA%\Satas` on Windows, `~/Library/Application Support/Satas` on a Mac, `~/.local/share/satas` on Linux.
