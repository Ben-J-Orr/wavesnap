# Wavesnap

A small macOS app that turns plain screenshots into good-looking ones. Press ⇧⌘S, drag over part of your screen, and Wavesnap puts it on a backdrop, ready to copy or save.

https://github.com/user-attachments/assets/d210605b-b1e6-488b-acc1-fc8d7be83728

![Finished screenshots on different Wavesnap backdrops](docs/wall.jpg)

## What it does

- **Captures from anywhere.** ⇧⌘S works from any app, and you can change the shortcut. You can also paste, drop or open an image.
- **Seven backdrop styles in eight colours.** Waves, Aurora, Bloom, Silk, Bars, Rays and Dots, all drawn live with Metal. Shuffle gives you a new one.
- **Tidies the edges.** Uneven margins are evened out, and text cut off at the edge fades away.
- **Frames and shapes.** Set the padding, corners and shadow, and pick a shape such as 16:9, 4:3 or square.
- **Zooms in.** Look closer, up to 800%, without changing what you copy or save.
- **Keeps a history.** Your last 30 screenshots are there to reopen, copy or delete.

![The backdrop controls](docs/backdrops.jpg)

Everything stays on your Mac: the app has no network code.

## Build it

You need macOS 14 or later and Apple's command line tools (`xcode-select --install`).

```sh
./build.sh
```

This builds Wavesnap and installs it in `/Applications`, replacing any copy already there. To put it somewhere else, name a folder: `./build.sh ~/Applications`.

The first time you capture, macOS asks you to allow Screen Recording. Unless you have a code signing certificate named "Wavesnap Local Signing" in your keychain, the app is signed ad hoc, and macOS asks again after each rebuild.

## Run the checks

```sh
./Tests/run.sh
```
