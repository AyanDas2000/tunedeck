<p align="center">
  <img src="docs/icon.png" width="128" alt="Tunedeck icon">
</p>

<h1 align="center">Tunedeck</h1>

<p align="center">
  Your headphones, your speaker and your Mac's sound, controlled from the menu bar.<br>
  Noise cancellation, equalizers, wide stereo and per-app volume, without opening a phone app.
</p>

<p align="center">
  <a href="../../releases/latest"><b>Download for Mac</b></a> · free and open source · macOS 14.4 or later · Apple Silicon
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/realme-dark.png">
    <img src="docs/realme-light.png" width="270" alt="The realme tab: noise control and sound profiles">
  </picture>
  &nbsp;
  <img src="docs/tribit.png" width="270" alt="The Tribit tab: a nine-band curve and sound profiles">
  &nbsp;
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/mac-dark.png">
    <img src="docs/mac-light.png" width="270" alt="The Mac tab: output, equalizer, bass and treble">
  </picture>
</p>

Headphones and Bluetooth speakers keep their best settings inside a phone app. Tunedeck brings them to the Mac, next to the sound controls macOS leaves out.

## Watch the film

https://github.com/user-attachments/assets/6ae4ad35-3f0f-4688-9b1b-a6a2afaa7bac

---

## What it does

### Controls the device itself

| Device | What you can change |
|---|---|
| **realme Buds Wireless 5 ANC** | Noise cancellation (smart, deep, medium, light), passthrough, a six-band equalizer with eight profiles, built-in presets, and switches such as 3D audio and game mode |
| **Tribit XSound Go** | A nine-band equalizer, profiles built on a microphone measurement of the speaker, built-in presets, sleep timer, auto-off, voice prompts |

These settings are stored on the device, so they stay when you play from your phone.

### Works with other headphones and speakers too

Any Bluetooth headphones or speaker you connect gets its own tab. If Tunedeck doesn't know the model, the Mac does the work: equalizer, bass, treble and wide stereo, remembered separately for each device. Noise control needs support for the specific brand.

### Shapes the Mac's own speakers

Eight profiles, a curve you can drag, bass, treble and wide stereo. A boost never makes the sound distort; the rest is turned down instead.

### Puts sound controls in one place

- Pick the output and the microphone.
- Give each app its own volume, and its own output.
- Each Bluetooth device gets back the volume it had last time, as soon as it reconnects.

### Looks alive

A live view of whatever is playing, in five styles. The colours can follow the album cover, your wallpaper, or stay teal.

<p align="center">
  <img src="docs/settings.png" width="300" alt="Settings: theme and sound visualization">
</p>

---

## Install

1. **Download** `Tunedeck.dmg` from the [latest release](../../releases/latest).
2. **Open it** and drag **Tunedeck** onto **Applications**.
3. **Open Tunedeck.** The first time, macOS stops it (see below). After that it lives in the menu bar, as a small wave with a dot.

A welcome window shows where it lives and explains each permission before macOS asks. To start Tunedeck with your Mac, switch on **Open at login** there, or later in its **Settings**.

### The first launch warning

Tunedeck is not signed by Apple, because that needs a paid developer account. macOS will say it could not check the app. Close that message without moving the app to the Trash, then open **System Settings › Privacy & Security**, scroll down to the message about Tunedeck and click **Open Anyway**. You do this once.

If you prefer Terminal, this does the same:

```bash
xattr -dr com.apple.quarantine /Applications/Tunedeck.app
```

## Permissions

| Permission | What it is for |
|---|---|
| **Bluetooth** | Reading and changing your headphones' and speaker's settings |
| **Audio recording** (system audio) | The live view, the Mac equalizer, wide stereo and app volumes. The sound is handled in memory and never saved |
| **Automation**, for Spotify or Kaset | Only for the Music theme: finding the current album cover |

## Privacy

No account and no analytics. The only thing Tunedeck fetches from the internet is the current album cover, from your music service's picture server, and only when the Music theme is on.

## Good to know

- This is an early version, tested on one Mac with one of each device. The equalizers have been checked on the real devices. Changing the noise mode, and switches such as 3D audio, game mode and the sleep timer, read correctly but have not been formally checked yet; the [developer notes](docs/DEVELOPMENT.md) list them.
- The Tribit accepts one connection at a time. Tunedeck lets go of it a few seconds after you close the panel, so the phone app can still connect.
- Wide stereo and the Mac equalizer affect sound from this Mac only. Sound drops out for just under a second when they start.
- FineTune also captures app sound. If you use both, tell FineTune to ignore Tunedeck, or the two mute each other.
- Passthrough on the realme buds is on or off; no strength setting is known for this model.

## Uninstall

Quit Tunedeck from its panel and move it from Applications to the Trash. To forget its settings too, run `defaults delete io.github.ayandas2000.tunedeck` in Terminal. The buds keep one extra equalizer preset named "Tunedeck", which you can delete in realme Link.

## Build it yourself

You need Rust and Xcode's Command Line Tools. `./build.sh install` builds the app and puts it in Applications. How it works, and how to add a device: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

---

<sub>Vibe coded: the idea, design decisions and testing are Ayan Das's, and the code was written with Claude Code (Anthropic).</sub>

<sub>Free under the [MIT licence](LICENSE). Protocol facts for the Tribit come from [ritiek/tribit-xsound-go-control](https://github.com/ritiek/tribit-xsound-go-control) (MIT), and for the realme buds from QuickBuds' protocol notes; no code was copied from either. Not affiliated with realme or Tribit. Every change is in the [changelog](CHANGELOG.md).</sub>
