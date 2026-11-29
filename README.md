# SoundSticks 5 for macOS

A tiny, native menu-bar app to control **Harman Kardon SoundSticks 5 — Bluetooth edition** (the model
without Wi-Fi) from your Mac. It talks to the speakers over Bluetooth LE, so your audio can stay on the
3.5 mm cable (or anything else).

Unofficial. Not affiliated with HARMAN.

## Features

- **Lights** — on/off, the 6 official themes (Ocean, Aurora, Blossom, Sunrise, Fireplace, Static),
  per-theme colour picker, brightness, animation speed
- **Sound** — hardware volume, 7-band EQ (same ±6 dB scale as the official app)
- **Speaker settings** — auto-off timer, feedback tone, Bluetooth name
- **Lights only after sunset** — lights stay off during the day and turn on after sunset
  (sun times computed locally; your location is looked up once, or enter coordinates by hand;
  optional offsets)
- **Sleep & wake**
  - lights switch off when the Mac goes to sleep and come back when it wakes
  - when the Mac starts or wakes, the app asks the speakers whether they are in standby and, only if
    they are, plays a short low tone into the wired output — real audio on AUX is what wakes them up
- **Light on resources** — connects only when needed and disconnects after ~12 s idle;
  ~15 MB RAM, 0 % CPU when idle

## Requirements

- macOS 14 Sonoma or newer, Apple silicon
- Harman Kardon SoundSticks 5 (Bluetooth edition). The Wi-Fi edition uses a different protocol and is
  **not** supported.

## Install

1. Download `SoundSticks.zip` from [Releases](../../releases) and unzip it.
2. Move **SoundSticks.app** to Applications.
3. The app is not notarized, so the first time **right-click → Open → Open**
   (or System Settings → Privacy & Security → *Open Anyway*).
4. Allow **Bluetooth** access when asked. A speaker icon appears in the menu bar.
5. Optional: Settings… → General → **Launch at login**; Settings… → Automation → **Use my location**.

### Build from source

Requires Xcode 15.3+ (Swift 5.10+).

```bash
git clone https://github.com/n8dle/soundsticks5-mac.git
cd soundsticks5-mac
scripts/build-app.sh --install   # builds dist/SoundSticks.app and copies it to /Applications
```

## Tips & limitations

- **One controller at a time.** The speakers accept control from a single Bluetooth client. Close the
  HK One app on your phone while using this app (and vice versa).
- **Waking the speakers.** Bluetooth commands alone cannot wake SoundSticks 5 from standby; only real
  audio on the AUX input or a Bluetooth audio connection can. If the speakers don't wake up, open
  Settings… → Automation and raise the tone *Level* (or lower its frequency), then press
  *Run wake sequence* to test. Mac output volume must not be muted.
- With **Auto-off: 10 minutes** the speakers sleep shortly after the Mac stops playing; the wake tone
  brings them back when you return.
- Track info and play/pause buttons are omitted — they only work for Bluetooth audio.
- Troubleshooting log: `~/Library/Logs/SoundSticks.log` (Settings… → General → Show log file).

## How it works

The app speaks the speakers' private BLE GATT protocol (`AA CMD LEN DATA` frames) as documented by
[neqq3/soundsticks5-protocol](https://github.com/neqq3/soundsticks5-protocol). Only commands that the
research confirmed as safe are used — no firmware updates, factory reset or unpairing.

## Credits & license

- Protocol research: [neqq3/soundsticks5-protocol](https://github.com/neqq3/soundsticks5-protocol)
- Theme colours: [neqq3/soundsticks5-ha](https://github.com/neqq3/soundsticks5-ha)

Licensed under the [Apache License 2.0](LICENSE). See [NOTICE](NOTICE).
