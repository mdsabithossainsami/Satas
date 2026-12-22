# Install, check, update and remove

## What you need

- Windows 10 or 11, 64-bit
- About 50 MB of space, and more for the optional tools and your own downloads
- No administrator account

## Install

1. Open [Releases](../../../releases/latest) and download `Satas-Setup-1.26.23.exe`.
2. Run it and follow the steps. Satas is installed for your own Windows account.
3. If Windows shows **"Windows protected your PC"**: the file is not signed with a paid certificate, so Windows does not know who made it. If you trust this page, press **More info → Run anyway**. If you are not sure, don't install it.

## Check that your download is the real one

Every file has a fingerprint (SHA-256). If yours is the same as the one on this page, you have exactly the file that I published.

Open PowerShell in the download folder and run:

```powershell
Get-FileHash .\Satas-Setup-1.26.23.exe -Algorithm SHA256
```

It must show this (capital letters do not matter):

```
3b77f446b16e549a45cba80268f9b858cd7faeea6bec650907b52e24ac0abf1e
```

The same line is in [checksums.txt](../checksums.txt).

## Update

Download the new installer and run it over the old version. Your settings, history and notes stay.

## Remove

1. If you want your data gone too, first open Satas and press **Settings → Delete all Satas data**.
2. Remove **Satas** in Windows **Settings → Apps**.

Without step 1 your data stays in `%LOCALAPPDATA%\Satas`, so a later install finds it again.
