# Developer notes

- `core/`: Rust. One driver per device: bytes in, bytes out, state as JSON. No Bluetooth here, so it is fully testable.
- `mac/`: Swift. Opens the Bluetooth channel and draws whatever controls the driver lists.
- `./build.sh` builds `build.noindex/Tunedeck.app`. `cd core && cargo test` runs the tests. Full Xcode is not needed.

## Add a device
Write `core/src/<device>.rs` with the `Driver` trait and add one entry to `KINDS` in `core/src/lib.rs`. No UI work.

## Checks on real devices
`open -n build.noindex/Tunedeck.app --args --report /path/file.txt` reads everything and changes nothing.
Add `--steps "Tribit/preset/1000 realme/tone/1,0,-1"` to make changes and check each one. `--snapshot /folder` saves pictures of the panel.
Quit the running copy first: the Tribit accepts one connection.

## Verified 2026-12-29
- realme Buds Wireless 5 ANC (firmware 1.1.0.63): every shown setting reads; wind noise write changed and restored.
- Tribit XSound Go (1.3.6): every shown setting reads; all six profiles and a hand-made curve were written and read back.
- Not yet tried on the device: noise mode, 3D audio, game mode, enhance voices, sleep timer, auto-off, voice prompts.

## Tribit sound profiles
In `core/src/tribit.rs` (`PROFILES`), built on a microphone measurement of this speaker: `measure/RESULTS.md`.
9 kHz and 13 kHz are still set by judgement.

## Wide stereo
`core/src/wide.rs` is the effect (tested), `mac/Effects.swift` and `mac/Route.swift` route the sound (process tap, private aggregate device, back to the Tribit).
It runs only while something plays to the Tribit, and only for sound from this Mac.
- Measured 2026-12-29: sides up to +10 dB at strength 10 and about +5 dB at 6 (500 Hz to 2 kHz); centred sound within about 1.5 dB.
- Starting it drops the sound once for about 0.8 s. It then stays on through pauses under 15 s. No loss while running.
- **FineTune** must ignore Tunedeck (`ignoredApps` in its settings), or the two mute each other. If it does not, widening pauses itself.

## Mac tab: output, microphone, apps
`mac/Sound.swift` switches the Mac's output and microphone and their levels. `mac/Mixer.swift` gives each app a volume and an output;
only apps that were changed are captured (`mac/Route.swift`), the rest play untouched. Width is applied on the same route.
- Checked 2026-12-29 with an inaudible signal: slider 50% passes 0.25, 80% passes 0.64, 0% passes nothing, on both speakers, wide on or off.
- `--switch-check FILE` tries every device. Outputs and microphones passed.
- App volumes wait while FineTune runs, because it captures every app all the time.
- Test sounds: never audible ones without asking first. `--wide-log` meters a signal too quiet to hear.

## Tabs and the microphone
Tabs follow Bluetooth's connect and disconnect notices (checked 2026-12-29: gone about 2 s after a disconnect, back at once). Each has its own volume.
Another app can undo a microphone choice (Vorssaint does while its `preferredInputDevice` is set); the Mac tab says so.

## realme sound profiles
The buds hold up to three custom 6-band presets (50, 250, 1k, 4k, 8k, 16k Hz, -6 to +6). Tunedeck keeps one, named "Tunedeck", and rewrites only that; "Custom1" is never changed.
Checked 2026-12-29: all eight profiles, a hand-drawn curve and "My sound" were written and read back from the buds. The curves were set by judgement, not measured.
Wide stereo on headphones runs at 45% of the speaker strength.

## Live view
`Live.swift` listens to what the Mac plays while the panel is open, and `view.rs` turns it into bars. Nothing is stored. Test with `--live-check FILE` (add `--with-effects` to run widening as well).

## Themes and settings
Settings holds the theme (Teal, Wallpaper, Music) and the sound visualization (Bars, Wave, Dots, Columns, Strings, Off). `palette.rs` takes only the hue from a picture and sets lightness itself; its tests check that text stays readable for 512 colours, alone and in pairs.
Music asks Spotify or Kaset for the cover (macOS Automation permission) and downloads it from their picture servers. A Kaset cover has not been tried yet.
Wallpaper cannot read pictures kept in another app's private folder (Irvue does this) until the folder is allowed in Settings. Not yet confirmed to work after allowing.

## Install
`./build.sh install` puts it in /Applications. `./build.sh release` makes the DMG and zip in `dist/`. Opening it from the app drawer shows the panel in its own window (`Floating.swift`), since macOS cannot open a menu bar panel from code.
The menu bar icon is still, by choice.

## Mac equalizer
The Mac tab always shows the equalizer and Wide stereo for the Mac's own (or wired) speakers, with eight profiles (`Shaping.profiles`). The same card serves unknown devices. Curves were set by judgement; all were checked offline against the sound engine on 2026-12-29.

## New devices
Any Bluetooth headphones or speaker gets a tab. `Link.recognise` tries the exact model name, then the control service it offers.
- Same control service as a driver: connects, sends the driver's read requests only, and shows the settings it answered for. Changes are sent only when tapped.
  Preset names and our own profiles stay hidden, because they belong to the tested models.
- No known service: curve, bass, treble and wide stereo run on the Mac (`core/src/tone.rs`, `mac/Effects.swift`), saved per output.
  Boosts turn the rest down instead of distorting. Outputs that are not Bluetooth get the same card in the Mac tab.
- Noise control on an unknown brand needs a driver of its own.
- Checked 2026-12-29 with `--report FILE --pretend-unknown` and `--pretend-plain` on both devices. Not yet tried on a third device.

## First launch
`mac/Welcome.swift` shows once, for people with no earlier settings; `--welcome` shows it again. `mac/Access.swift` holds Bluetooth permission and Open at login (`SMAppService`).
Nothing touches Bluetooth until it is allowed, so macOS never asks before the window has said why. If it is refused, the panel says so.
- Checked 2026-12-31 with a copy under another bundle identifier: no question for the first seconds, then Bluetooth and sound one at a time, each allowed.
- Checks: `--login-check FILE` switches Open at login on and off; `--snapshot FOLDER --pretend-refused` draws the panel without Bluetooth.
- macOS offers no way to read the sound permission, so the window can only say "Asked".

## Volume memory
`mac/Volumes.swift` remembers each Bluetooth output's volume and sets it again on reconnect. Tunedeck must be running.
For 2 s after a reconnect it holds that level, because devices may announce their own. Check: `--volume-log FILE --reconnect NAME`.

## Opening speed
The panel draws the last known settings at once and the device confirms them within about a second. Bluetooth is looked up at launch.
Measured 2026-12-29 with `--time-open FILE`: first open went from 3.5 s to under 0.1 s until controls show.

## Known limits
- Passthrough is on/off on the realme buds; no strength setting is known for this model.
- The Tribit does not report the curve of its built-in presets, so the panel shows a flat grey line for them.
- Each rebuild can make macOS ask for Bluetooth and audio access again, unless your keychain has a signing certificate (see `build.sh`).
- The app connects only while its panel is open (plus 5 s), so the phone apps can still connect.

## Look
Tokens and the signature are in `.stitch/DESIGN.md`. The icon is drawn by `mac/icon/make.swift`. Layout idea from MacMelody (MIT), no copied code.

## Sources
Protocol facts only, no copied code: QuickBuds `docs/OPPO-PROTOCOL.md` (GPL-3.0, do not copy code from it) and
ritiek/tribit-xsound-go-control (MIT).
