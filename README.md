# Ear Tuner

Ear Tuner tunes your Mac's sound to your hearing. It runs a short hearing test for each ear, then builds an EQ for your headphones or laptop speakers that lifts the pitches you hear less well. It lives in the menu bar and works with any app: music, video calls, films.

![The EQ curve after a hearing test](docs/eq-graph.png)

## Download

Get `Ear-Tuner.zip` from the [latest release](../../releases/latest), unzip it, and follow `How to install.txt`. It works on any Mac with macOS 13 (Ventura) or later, Apple silicon or Intel.

The app is not signed with an Apple Developer ID, so macOS blocks it the first time. Open **System Settings > Privacy & Security** and click **Open Anyway** once.

## What it does

- **Hearing test.** Short beeps at eight pitches from 250 Hz to 8 kHz, one ear at a time, getting quieter until you stop hearing them. Silent rounds catch guesses. **Back** undoes a wrong answer.
- **EQ per device.** Each pair of headphones and the laptop speakers get their own test and tuning. Pick the output from the menu bar and the tuning follows.
- **Fine tuning.** Drag the points on the EQ curve, for both ears or one, with a step-by-step guide to what each pitch controls.
- **Microphone auto-tune for speakers.** Plays tones through each speaker and listens with the built-in microphone, then evens out the speakers.
- **Compare.** Switch between **Off**, **Hearing test** and **Microphone** while a built-in test song plays. Its volume is matched across the three, so the louder option does not win by being louder.
- **Re-check.** Readings that look much weaker than the pitches beside them are flagged so you can measure them again.

Ear Tuner is not a medical hearing test. If you notice a change in your hearing, see a doctor or audiologist.

## How it works

The app sets a virtual sound device, [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole), as the Mac's output. [CamillaDSP](https://github.com/HEnquist/camilladsp) reads from it, applies a peaking filter per pitch per ear, and plays the result on your real headphones or speakers. When you turn the tuning off or quit, sound goes straight to the device again.

- `index.html`: the hearing test, EQ graph, microphone auto-tune and test song. It also runs in a browser on its own, where it previews the EQ and exports a CamillaDSP config.
- `menubar/EarTuner.swift`: the menu bar app. It shows the page in a window, routes the audio, runs CamillaDSP and stores one profile per device in `~/Library/Application Support/Ear Tuner/`.

## Build from source

You need the Xcode command line tools (`xcode-select --install`).

```sh
menubar/build.sh            # builds and installs ~/Applications/Ear Tuner.app
menubar/package.sh          # builds the shareable Ear-Tuner.zip
```

The first build downloads CamillaDSP from its GitHub release. The BlackHole installer is in `pkg/`.

## Contributing

Issues and pull requests are welcome. Some ideas:

- Developer ID signing and notarisation, so the app opens without the security step.
- More test pitches, or a finer test around a dip.
- Per-app tuning, for example tuning calls differently from music.

## Licence

Ear Tuner is released under the [MIT licence](LICENSE). It bundles two programs under the GPL-3.0 licence, unchanged: CamillaDSP and the BlackHole 2ch installer. See [THIRD-PARTY.md](THIRD-PARTY.md).
