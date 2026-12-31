[![Roc-Lang][roc_badge]][roc_link]

[roc_badge]: https://img.shields.io/endpoint?url=https%3A%2F%2Fpastebin.com%2Fraw%2FcFzuCCd7
[roc_link]: https://github.com/roc-lang/roc

# An Early Stage GBA emulator, in ROC

## Goal
BirbGBA can now run a fair number of offcial roms without crashing, and also passes some relatively strict test roms.

However, I am not very confident on its perf over all ROMs.

Hence, the next step will be removing Errs on UB opcodes, and more perf optimization.

## Controls

| GBA | Arrows (default) | WASD |
|---|---|---|
| D-pad | Arrow keys | WASD |
| A / B | X / Z | K / J |
| L / R | A / S | L / ; |
| Start / Select | Enter / Backspace | Enter / Backspace |

Alt: switch layouts · P: pause/resume · Esc: save and exit.

## Some Progress here
![Cult of GBA's BIOS running in birbGBA](docs/images/progress.png)

With the minimal RocRay frontend, birbGBA can run cult-of-GBA BIOS, EmiBIOS and the official BIOS without explicit crashing.

~~No sound rn though.~~ As of now, all sound channels were implemented, despite some assumptions were made for PSG3 due to lack of hardware testing evidence. Note that in WSL, due to WSLg bug, sound/video will have sync issue.

BirbGBA passed ArmWrestler test suites, and most of gba-tests' test roms.

## Behavior references:
- ARM DDI 0100I Architecture Reference Manual
- Nintendo Gba Manual V1.1
- [GBATEK](https://mgba-emu.github.io/gbatek/gba.html) by Martin Korth, author of NoCashGBA
- [mGBA](https://github.com/mgba-emu/mgba)
- [NanoBoyAdvance](https://codeberg.org/nba-emu/NanoBoyAdvance)
- [Cult-of-GBA BIOS](https://github.com/Cult-of-GBA/BIOS)
- [EmiBIOS](https://github.com/coolbho3k/emibios)
- [ArmWrestler](https://github.com/destoer/armwrestler-gba-fixed)
- [gba-tests](https://github.com/jsmolka/gba-tests)
- EmuDev & GBADev Discord
- Many more tech blogs, will write them in later

## Roc compiler support

| Channel | Version | Status |
|---|---|---|
| Latest stable | `0.1.0` | Supported |
| Recommended nightly | `nightly-2026-11-30-67e986d` | Supported, pinned |


Note: By 'Supported', it means this version was used to compile & run test roms without spotting major degrades/errors.

## Build

Make sure the recommended Roc compiler and GNU Make(how can one Linux distro not have it) are available in your PATH.

| Command | Description |
|---|---|
| `make frontend` | Build the graphical frontend (`window`) |
| `make headless` | Build the headless runner (`runner`) |
| `make check` | Types & Syntax check |
| `make clean` | Remove build bins |
| `make regression` | Run jsmolka test roms |

Or if you are using windows like me, well bud just run:

```powershell
roc build --opt=speed --output=window.exe frontend/main.roc
roc build --opt=speed --output=runner.exe headless/main.roc
```

## License

birbGBA is free software, licensed under the GNU General Public License,
version 3 or (at your option) any later version (**GPL-3.0-or-later**).
See [LICENSE](LICENSE) for the full terms.

Third-party dependencies and reference materials retain their respective licenses.
