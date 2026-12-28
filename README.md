# Wavesnap

A small macOS app that turns plain screenshots into good-looking ones. Press ⇧⌘S, drag over part of your screen, and Wavesnap puts it on a backdrop, ready to copy or save.

https://github.com/user-attachments/assets/65c685b5-52ec-40fa-93ac-f2fc1d3da06c

![Finished screenshots on different Wavesnap backdrops](docs/wall.jpg)

## Download

**[Download Wavesnap for Mac](https://github.com/Ben-J-Orr/wavesnap/releases/latest/download/Wavesnap.dmg)** (free, macOS 14 or later, Apple Silicon and Intel)

1. Open the file you downloaded and drag Wavesnap into Applications.
2. Open Wavesnap. When your Mac says it can't check it, close the message.
3. Go to System Settings > Privacy & Security, scroll down and click **Open Anyway**. You only do this once.

Your Mac shows that message because Wavesnap isn't registered with Apple, which costs $99 a year. If you'd rather not skip Apple's check, you can [build it yourself](#build-it).

The first time you take a screenshot, your Mac asks you to allow Screen Recording. Wavesnap shows you where to turn it on.

## What it does

- **Captures from anywhere.** ⇧⌘S works from any app, and you can change the shortcut. You can also paste, drop or open an image.
- **Seven backdrop styles in eight colours.** Waves, Aurora, Bloom, Silk, Bars, Rays and Dots, all drawn live with Metal. Shuffle gives you a new one.
- **Your own backdrops.** Pick any colour, use one flat colour, or put your own picture behind the screenshot and blur it.
- **Tidies the edges.** Uneven margins are evened out, and text cut off at the edge fades away.
- **Frames and shapes.** Set the padding, corners and shadow, and pick a shape such as 16:9, 4:3 or square.
- **Sizes for social media.** Pick Instagram, Story, LinkedIn or X and the picture is made in that exact size.
- **Watermark.** Put your name or logo in the margin.
- **Saved looks.** Keep a backdrop, frame, shape and watermark together and use them again in one click.
- **Crops again, wider too.** The rest of your screen is kept with each capture, so you can pull the edges outwards later. You can turn that off in Settings.
- **Marks up.** Arrows, boxes, circles, text, blur and solid covers, with undo.
- **Hides private details.** One click finds and blurs email addresses, card numbers, IP addresses, passwords and keys. It isn't perfect, so look before you share.
- **Copies text.** Get the words out of a screenshot, read on your Mac.
- **Zooms in.** Look closer, up to 800%, without changing what you copy or save.
- **Shares.** Copy a link that anyone can open, from your own Dropbox or Google Drive, or send the picture with AirDrop, Messages or Mail. You can stop sharing a link at any time.
- **Saves how you like.** Choose PNG, JPEG or HEIC, full or half size, and what files are called.
- **Opens from anywhere.** Drop a picture on the menu bar icon, or use Open With or Services > Open in Wavesnap in other apps.
- **Keeps a history.** Your last 30 screenshots are there to reopen, copy, share or delete.

![The backdrop controls](docs/backdrops.jpg)

Your screenshots stay on your Mac. A picture is only sent anywhere when you share it.

## Build it

You need macOS 14 or later and Apple's command line tools (`xcode-select --install`).

```sh
./build.sh
```

This builds Wavesnap and installs it in `/Applications`, replacing any copy already there. To put it somewhere else, name a folder: `./build.sh ~/Applications`.

The first time you capture, macOS asks you to allow Screen Recording. Unless you have a code signing certificate named "Wavesnap Local Signing" in your keychain, the app is signed ad hoc, and macOS asks again after each rebuild.

To make the disk image for the download, run `./package.sh`. It puts `Wavesnap.dmg` on your Desktop.

## Share links

Links go through your own Dropbox account, or Google Drive if you build Wavesnap with a Google key. You connect it in Settings. Wavesnap can only see the pictures it puts there, and your sign-in is kept in the Mac's keychain.

The download is ready to use with Dropbox. If you build Wavesnap yourself, your build needs a key that tells Dropbox or Google which app is asking. Without one, everything else still works. Put the keys in a file called `.env.sharing` next to `build.sh`, then build again. Git ignores that file.

```sh
DROPBOX_APP_KEY=your key
GOOGLE_CLIENT_ID=your client ID
GOOGLE_CLIENT_SECRET=your client secret
```

**Dropbox:** create an app in the [App Console](https://www.dropbox.com/developers/apps) with scoped access and the "App folder" type. Under Permissions, turn on `files.content.write` and `sharing.write`. Under Settings, add `http://localhost:47823/` as a redirect URI and allow public clients (PKCE). The key to copy is the "App key"; the app secret isn't needed.

**Google Drive:** in the [Google Cloud console](https://console.cloud.google.com), turn on the Google Drive API and create an OAuth client of the type "Desktop app". The only permission Wavesnap asks for is `drive.file`.

## Run the checks

```sh
./Tests/run.sh
```
