<p align="center"><img src="docs/icon.png" width="160" alt="Crystal Spectrum icon"></p>

# Crystal Spectrum: audio tuner for Mac

**Crystal clarity for your ears.**

Crystal Spectrum is a free audio tuner for your Mac. It tests your hearing in 5 to 10 minutes, then tunes your headphones and speakers to match it. Pitches you hear less well get a gentle lift, one ear at a time. Voices sound clearer, music sounds fuller, and you stop turning the volume up to catch the detail.

It lives in your menu bar and works with everything you play: Spotify, YouTube, Netflix, Zoom, games. It also switches your sound between headphones and laptop speakers in one click, without opening System Settings.

![Your EQ after the hearing test](docs/eq-graph.png)

**[Download Crystal Spectrum](https://github.com/jpardoe86/crystal-spectrum/releases/latest/download/Crystal-Spectrum.zip)** · Free · macOS 13 or later · Apple silicon and Intel

---

## Why your sound can be better

Headphones and speakers are tuned for an average listener. Your ears are not average. Everyone hears some pitches less well than others, and the two ears are often different. This is especially true after years of loud music, concerts or noisy places.

So the same headphones sound different to you than to the person who tuned them. Detail sits in the pitches you hear least, and you turn the volume up to find it. That makes everything louder, including the parts you already hear well.

Crystal Spectrum measures how *you* hear and fixes only what needs fixing:

- It lifts the pitches each ear hears less well, by just the right amount.
- It leaves the pitches you hear well alone.
- It tunes each ear separately.
- It keeps the overall volume the same, so you hear more detail without more noise.

## How easy it is

1. **Click the ear icon** in the menu bar and pick your headphones or speakers.
2. **Do the hearing test.** You hear short beeps and press **I heard it** or **Nothing**. Each beep gets quieter until you can't hear it. It takes 5 to 10 minutes.
3. **Listen.** Your tuning switches on straight away, for every app.

That's it. Each pair of headphones and your laptop speakers get their own test and tuning. When you switch output, the tuning follows.

## What you get

### Switch output in one click

Click the ear icon to see your headphones and speakers in a list. Pick one and your sound moves there straight away, with its own tuning. No more digging through **System Settings > Sound** to change where your sound plays.

<p align="center"><img src="docs/menu.png" width="320" alt="The Crystal Spectrum menu: tuning on, choose headphones or speakers"></p>

### A real hearing test, one ear at a time

Eight pitches from deep bass to high treble, in each ear. Silent rounds catch guesses, so the result stays honest. If you press the wrong button, **Back** undoes it. If you aren't sure the sound is working, **Sound check** plays one clear beep.

![The hearing test](docs/hearing-test.png)

### Hear the difference, fairly

Play the built-in test song, or any music, and switch between **Off**, **Hearing test** and **Microphone**. The test song covers everything from deep bass to the highest treble. Its volume is matched across all three, so the louder option never wins just for being louder.

### Laptop speakers too

Laptop speakers are small and uneven. Crystal Spectrum can play tones through each speaker and listen with your Mac's microphone. It then evens them out, in about 40 seconds.

![Speaker tuning from the microphone](docs/speakers-mic.png)

### Simple by default, Advanced when you want it

**Simple** shows just what you need: pick the tuning that sounds best and set how strong it is. Instructions sit behind the **How to** button.

**Advanced** lets you shape each pitch yourself. Drag any point on the curve, for both ears or just one, type exact values, set the left-right balance and re-check a single pitch. The **How to** guide explains what each point controls, such as "S and T sounds" or "bass body". If a reading looks wrong, Crystal Spectrum flags it so you can test that pitch again.

### Private

Everything happens on your Mac. Crystal Spectrum doesn't use the internet, doesn't need an account, and keeps your results in a folder on your Mac.

---

## Install

Pick whichever way suits you. All three install the same app.

### Option 1: Ask an AI assistant to do it

If you use an AI assistant that can run commands on your Mac, it can install Crystal Spectrum for you. Examples are Claude (the Claude desktop app or Claude Code) and ChatGPT's Codex. Copy this message and paste it in:

```
Please install Crystal Spectrum on my Mac from https://github.com/jpardoe86/crystal-spectrum
by running the install command in its README, then tell me what to do next.
```

If your assistant can only chat, paste the same link and ask it to walk you through Option 2 or Option 3, step by step.

### Option 2: One command in Terminal

1. Open **Terminal**. Press **Command + Space**, type `Terminal`, and press **Return**.
2. Copy this line, paste it into Terminal, and press **Return**:

   ```sh
   curl -fsSL https://raw.githubusercontent.com/jpardoe86/crystal-spectrum/main/install.sh | bash
   ```

3. Crystal Spectrum downloads, installs into **Applications** and opens. You don't need the security step in Option 3.

### Option 3: Download and drag

1. **[Download Crystal-Spectrum.zip](https://github.com/jpardoe86/crystal-spectrum/releases/latest/download/Crystal-Spectrum.zip)** and double-click it to unzip.
2. Drag **Crystal Spectrum** into your **Applications** folder.
3. Open it. The first time, macOS blocks it, because Crystal Spectrum is a free app from outside the App Store. To allow it:
   - **macOS 15 or later:** Click **Done** in the message. Open **System Settings > Privacy & Security**, scroll down, click **Open Anyway** next to Crystal Spectrum, and enter your password.
   - **macOS 13 or 14:** In **Applications**, hold **Control**, click **Crystal Spectrum**, choose **Open**, then click **Open** again.

   You only do this once.

### After installing

1. **Install the sound driver.** On first launch, Crystal Spectrum offers to install a free sound driver called BlackHole. It's included in the app. Click **Install the driver**, follow the installer, and enter your password when asked. Crystal Spectrum uses it to pass your sound through the tuning.
2. **Do the hearing test.** Crystal Spectrum opens the setup for your current headphones or speakers. Find a quiet room and follow the steps.
3. **Optional:** Click the ear icon and turn on **Open at login**, so the tuning is always on.

---

## Questions

**Is it free?**
Yes. It's free and open source, under the MIT licence.

**Is this a medical hearing test?**
No. Crystal Spectrum measures what you hear through your own headphones, to tune them. If you notice a change in your hearing, see a doctor or audiologist.

**Will it make things louder?**
No. Crystal Spectrum lowers the overall level by the same amount it lifts the quiet pitches, so it never clips or distorts. Your volume keys work as normal.

**Which headphones work?**
Any headphones or speakers your Mac can play through: wired, Bluetooth, AirPods, USB and built-in speakers. Turn off any EQ in the headphones' own app before the test.

**How do I turn it off?**
Click the ear icon and switch **Ear tuning** off. Sound goes straight to your headphones again.

**How do I remove it?**
Quit Crystal Spectrum from the menu bar and drag it from **Applications** to the Bin. To remove the sound driver too, see [BlackHole's uninstall steps](https://github.com/ExistentialAudio/BlackHole#uninstallation-instructions).

---

## How it works

Crystal Spectrum sets a virtual sound device, [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole), as the Mac's output. [CamillaDSP](https://github.com/HEnquist/camilladsp) reads from it, applies a peaking filter at each test pitch for each ear, and plays the result on your real headphones or speakers. When you switch the tuning off or quit, sound goes straight to the device again.

The EQ compares each ear's thresholds to the normal hearing curve (ISO 226), centres each ear on its speech range, and boosts the weaker pitches by a share you set with **Strength**. A matching preamp keeps the peak level below 0 dB.

- `index.html`: the hearing test, EQ graph, microphone auto-tune and test song. It also runs in a browser on its own, where it previews the EQ and exports a CamillaDSP config.
- `menubar/CrystalSpectrum.swift`: the menu bar app. It shows the page in a window, routes the audio, runs CamillaDSP and stores one profile per device in `~/Library/Application Support/Crystal Spectrum/`.
- `install.sh`: the one-line installer.

### Build from source

You need the Xcode command line tools (`xcode-select --install`).

```sh
menubar/build.sh            # builds and installs ~/Applications/Crystal Spectrum.app
menubar/package.sh          # builds the shareable Crystal-Spectrum.zip
```

The first build downloads CamillaDSP from its GitHub release. The BlackHole installer is in `pkg/`.

## Contributing

Issues and pull requests are welcome. Some ideas:

- Developer ID signing and notarisation, so the app opens without the security step.
- More test pitches, or a finer test around a dip.
- Per-app tuning, for example tuning calls differently from music.

## Licence

Crystal Spectrum is released under the [MIT licence](LICENSE). It bundles two programs under the GPL-3.0 licence, unchanged: CamillaDSP and the BlackHole 2ch installer. See [THIRD-PARTY.md](THIRD-PARTY.md).
