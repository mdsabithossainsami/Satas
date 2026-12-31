# Questions and answers

**Is it free?**
Yes, for yourself, for study and for everything else that is not about making money. No ads, no account, nothing to pay.

**Can I sell it, or use it in my business?**
No. You may use, change and share Satas for free, but not sell it or make money with it. The [short version](../README.md#-licence-free-to-use-not-for-sale) is in the README, the exact rules are in the [licence](../LICENSE.md).

**Did you use AI?**
Yes, and I am not hiding it. The idea, the choices and the testing are mine. The code was written with the help of AI, on top of open-source projects that are listed in [CREDITS](../CREDITS.md).

**Why does Windows warn me about the installer?**
Signing a program needs a certificate that costs money every year, and I don't have one. Windows then says that it does not know the maker. You can [check the fingerprint](INSTALL.md#check-that-your-download-is-the-real-one) to be sure that you have the file I published. If you are still not sure, don't install it.

**Is there a version for my phone?**
Yes, for Android 7 or newer: [how to install it](INSTALL.md#android). It is an app of its own, made for a phone, so it does not have everything that the PC version has, and the other way round. There is none for iPhone, but the free [LocalSend](https://localsend.org) app on an iPhone can send files to Satas and back.

**Why does Play Protect want to scan the Android app?**
Because it does not come from the Play Store. Let it scan, and keep Play Protect on.

**Where are the gym, budget and study tools?**
They were taken out in 1.27, because few people need them. The [older version](../../../releases/tag/v1.26.23) still has them and stays online. What you wrote there is not deleted: install the older one over the new one on Windows or Linux and it is back. On Android an older version cannot be installed over a newer one, and removing Satas deletes its data. So if you still use those parts on your phone, stay on the older version and don't update.

**Does it work on a Mac?**
Yes, since 1.27, on Apple chips and on Intel: [how to install it](INSTALL.md#mac). I have no Mac myself, so it was only tried on GitHub's Macs. Please [tell me](../../../issues/new/choose) if something is wrong. A few things are [different on a Mac](FEATURES.md#-what-is-different-on-a-mac).

**Why does my Mac not want to open Satas?**
Apple gives a name to a program only for a yearly fee, and I don't pay it. Open **System Settings → Privacy & Security** and press **Open Anyway**.

**Does it work on Linux?**
Yes, since 1.26.23. One file works on the usual kinds of Linux: [how to start it](INSTALL.md#linux). It is new, and I could only try it inside a virtual machine, so please [tell me](../../../issues/new/choose) if something is wrong. A few things are [different on Linux](FEATURES.md#-what-is-different-on-linux).

**Can you see my data?**
No. Everything is saved on your PC, and there is no Satas server it could be sent to. See [PRIVACY](../PRIVACY.md).

**Does Satas save what I type?**
No. On Windows and on Linux with X11 it counts how often each key was pressed, as numbers per hour. The order, and the text, are never saved. On a Mac it knows only how many keys there were in all.

**Can it save every picture and video?**
No. It saves what is public, or what you can see yourself after you sign in. Some websites protect their videos, and Satas does not break such a protection. Save only what you are allowed to save.

**I don't need half of these things. Can I hide them?**
Yes. Use **Choose what this tab shows** at the top right of a tab, or hide whole tabs with the arrows at the bottom of the side bar. You can bring everything back.

**How does Satas know my electricity price?**
It doesn't, until you tell it. In **Battery → Electricity cost** press **Set my price** and type the price of one kWh, or the numbers of one bill. Before that Satas shows kWh.

**My PC has no battery. Does that part work?**
Yes. A desktop shows the cost and the details of the PC. Because nothing in a desktop measures the socket, the watts are an estimate; you can type your own numbers from a plug-in power meter.

**I deleted a category in Explore. How do I get it back?**
Explore → **Add, edit or delete** → *Bring one back*. Its links wait in the bin for 30 days.

**Where is the source code?**
In the [app](../app) folder for Windows, in [app-mac](../app-mac) for Mac, in [app-linux](../app-linux) for Linux and in [app-android](../app-android) for Android, with the steps to build it yourself.

**So is Satas open source?**
Almost. Everyone can read the code, change it and share it. But the usual meaning of "open source" also allows selling, and I don't allow that. The exact words are "source available, free for noncommercial use".

**Something does not work. What now?**
[Open an issue](../../../issues/new/choose) and say what you did, what happened and which Windows, macOS, Linux or Android you have. Please leave out passwords and anything private.
