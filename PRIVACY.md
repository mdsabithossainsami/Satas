# Privacy

The short version: **your data stays on your PC.** There is no account, no Satas server, no ads and no tracking.

## What Satas saves, and where

Everything is in one folder on your PC: `%LOCALAPPDATA%\Satas` on Windows, `~/.local/share/satas` on Linux.

| What | How it is kept |
|:--|:--|
| Settings, notes, budget, bookmarks, saved passwords, login codes | Encrypted. On Windows with your Windows account; on Linux with a key in the same folder that only your account can read |
| Screen time, minutes the PC was on, drive and battery history, data used, names of Wi-Fi networks and devices | Normal files in the same folder |
| Keys and clicks (Windows only) | **Only how often** each was pressed, per day and hour. Never the order, never the text |

## When Satas goes online

- **When you use something that needs it:** downloads, link and website checks, speed test, your public address, sharing, VPN list, website lists. The website you use sees your request, as it would in a browser.
- **About once a day:** a look for new versions of the tools it has fetched (GitHub) and of your programs (the update tool of Windows or of your Linux).
- **About once a week:** the website lists.

You can turn off the automatic updates in **Updates**, and the weekly link check in **Explore**.

## What is on from the start

- **Screen time.** It starts when you sign in. Turn it off in **Activity**.
- **Wi-Fi guard.** It looks only at your own network and warns about new devices. Turn it off in **Cyber Lab**.
- **Bookmarks from your browsers** are read on this PC for the Explore tab. Turn it off in **Explore → All links**.

## Delete everything

**Settings → Delete all Satas data**, or delete the folder: `%LOCALAPPDATA%\Satas` on Windows, `~/.local/share/satas` on Linux.
