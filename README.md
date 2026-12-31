# Live Wallpaper 

A small macOS menu bar app that puts a moving wallpaper behind your desktop icons. Pick one of five animated scenes, or loop any video you have.

![Aurora](docs/aurora.jpg)

| Silk | Deep Space |
| --- | --- |
| ![Silk](docs/silk.jpg) | ![Deep Space](docs/deepSpace.jpg) |
| **Horizon** | **Snowfall** |
| ![Horizon](docs/horizon.jpg) | ![Snowfall](docs/snowfall.jpg) |

## Install

You need macOS 13 or later, on Apple silicon or Intel.

1. Download the zip from the [latest release](https://github.com/olv13rn/live-wallpaper/releases/latest) and unzip it.
2. Drag **Live Wallpaper** into your Applications folder and open it.
3. macOS blocks it the first time, because the app isn't signed with a paid Apple Developer account. Open **System Settings → Privacy & Security**, scroll down to the message about Live Wallpaper and click **Open Anyway**.

### Build it yourself

This needs Apple's Command Line Tools (`xcode-select --install`), but not Xcode. macOS doesn't block an app you built on your own Mac.

```bash
git clone https://github.com/olv13rn/live-wallpaper.git
cd live-wallpaper
./build.sh
open "build/Live Wallpaper.app"
```

`./build.sh release` makes the zip for sharing, with one app for both Apple silicon and Intel.

## Use

Click the TV icon in the menu bar.

- **Scenes:** choose Aurora, Silk, Deep Space, Horizon or Snowfall.
- **Choose Video…:** loop a video, muted unless you turn on **Play Video Sound**. MP4 and MOV work best. Your last five videos stay in the menu.
- **Scene Frame Rate:** 15, 30 (the default) or 60 frames per second. Lower uses less power.
- **Pause on Battery:** off by default.
- **Open at Login:** starts the app when you log in. Move it to Applications first.

Quit the app to get your normal wallpaper back. It never changes your wallpaper setting.

Every display shows the same wallpaper. It pauses by itself when windows cover the whole screen, when the display sleeps or the Mac is locked, and in Low Power Mode.

## Add a scene

Scenes are Metal fragment shaders in [`Sources/Shaders.metal`](Sources/Shaders.metal).

1. Write a fragment function there.
2. Add a case with the same name to `Scene` in [`Sources/Wallpaper.swift`](Sources/Wallpaper.swift).
3. Run `./build.sh`.

To see one frame without touching your desktop, and find out how long it takes to draw:

```bash
"build/Live Wallpaper.app/Contents/MacOS/LiveWallpaper" --snapshot aurora 40 1600x1000 aurora.png
```
