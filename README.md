# LarpingLauncher

A simple Windows launcher for **LarpCity**. It replaces the command prompt, the `.cmd` files and the manual PowerShell steps with one window: pick your settings, press **Play**.

> **Unofficial community tool.** It is not affiliated with or endorsed by the LarpCity maintainers, or by the developer or publisher of the game. It contains no game files, code or assets. You need your own copy of the game.

## What it does

LarpCity has a lot of setup steps: choosing a console profile, setting the NVIDIA shader heap from an admin terminal, editing `options.ini`, tuning VRAM, and so on. LarpingLauncher puts all of that in one place and saves your choices automatically.

### Play tab
- **Console profile:** switch between Series S (lighter on the GPU) and Series X.
- **Frame rate target:** 30, 40 or 60.
- **VRAM budget (MB):** default, 2000, 3000, 4000 or 5000. **Leave it on default unless you have a reason to change it.** Lowering it can cause crashes on 6-8 GB cards (see [Known issues](#known-issues)).
- **Quick presets:** one click sets the profile, frame rate, VRAM budget and the "while you play" options:

  | Preset | Profile | FPS | VRAM | Power plan | CPU priority | Game Mode |
  |---|---|---|---|---|---|---|
  | Max FPS | Series S | 60 | 3000 | on | on | on |
  | Balanced | Series S | 60 | default | on | on | off |
  | Quality | Series X | 30 | default | off | off | off |

  No preset closes background apps, and presets don't change the shader heap. Max FPS sets a VRAM budget of 3000, so on a 6-8 GB card set it back to default if you get crashes or stutter.
- **Status checks:** shows whether `larp.exe` was found, whether the game folder is set, and how far the shader cache has compiled, so you know when it is safe to play. The Play button stays disabled until `larp.exe` and the game folder are found.
- **Your GPU:** shows your GPU name and VRAM and suggests a shader heap size (NVIDIA only, read through `nvidia-smi`).
- **Reset settings:** puts everything back to defaults.

### PC Setup tab
- **Shader heap fix (NVIDIA):** choose 1024 (8-10 GB cards) or 2048 (12 GB and up), then press **Apply fix**. **Check** shows the current setting. Apply fix needs admin rights.
- **While you play** (applied when you press Play):
  - High Performance power plan, restored afterwards
  - High CPU priority for the game
  - Windows Game Mode on
  - Optionally close background apps (Chrome, Edge, Firefox, Discord, Spotify). Off by default, and it asks for confirmation. Save your work first.

### Tools tab
- **Game folder:** pick the folder that contains your game files (runs LarpCity's own configure step).
- **Defender exclusion:** optional, speeds up the first shader build. Uses the Defender exclusion `.bat` that ships with LarpCity.
- **GPU scheduling:** turn Windows hardware-accelerated GPU scheduling on or off (reboot required).
- **Controls:** opens `controls.ini`, created from the example if missing.
- **Update from old folder:** brings your saves, settings and cache into a new version.
- **Logs:** creates a ZIP of logs for a bug report.
- **Shader cache:** opens the cache folder. Do not delete it or `data\` (your saves).
- **Shortcut:** adds LarpingLauncher to your Desktop and Start menu.

## Requirements
- Windows 10/11 x64
- The LarpCity FULL release package (the launcher uses the scripts and `larp.exe` in its `bin\` folder). Tested with LarpCity v1.2.4 (Windows NVIDIA FULL). Newer LarpCity releases may change files the launcher relies on, so if something doesn't work, please open an issue here.
- Your own legally obtained copy of the game
- An NVIDIA GPU for the GPU info and the shader heap fix (the rest of the launcher is not NVIDIA-specific)

## Installation
1. Download the latest LarpingLauncher archive from the **Releases** page and extract it.
2. Move `LarpingLauncher.exe` into your LarpCity `Larp\` folder (the one that contains `options.ini` and `bin\`).
3. Run `LarpingLauncher.exe`.
4. Go to **Tools > Pick folder** and select your game folder.
5. (NVIDIA) Go to **PC Setup**, choose a shader heap size and press **Apply fix**.
6. Go to **Play**, press **Play**, and wait for the shader cache to reach 100%. Input is held until compilation finishes, which is normal.

The launcher closes itself after it starts the game. If Windows says "Windows protected your PC", click **More info**, then **Run anyway** (the exe is not code-signed).

## Is it a virus? (antivirus warnings)

**No.** But a few antivirus engines flag the exe, so here is what that means. This is also why the full source code is included in this repo: you don't have to take my word for it, you can read exactly what the exe does.

**VirusTotal scan of this exact build:** [5 of 69 engines flag it](https://www.virustotal.com/gui/file/97757b08b0d3aca820c6cb62260924e6fbea479e4b80d2d15b978885c5c2be2c/detection). The other 64, including Microsoft Defender, do not.

**SHA-256 of the exe in the current release:** `97757b08b0d3aca820c6cb62260924e6fbea479e4b80d2d15b978885c5c2be2c`

### Why it gets flagged
- **The exe is a wrapper.** `LarpingLauncher.exe` is a small .NET program that contains `LarpingLauncher.ps1` (included in this repo) and runs it through PowerShell. It was made with PS2EXE, a free PowerShell-to-exe converter. Malware authors use the same technique, so detection models trained on malware have seen many files that look like this one.
- **The script contains words scanners associate with malware.** It runs PowerShell with `-ExecutionPolicy Bypass`, asks for admin rights (for the shader heap fix and GPU scheduling), changes your power plan while you play, can close browsers, Discord and Spotify if you turn that option on, edits a few Windows registry settings, and uses a small temporary helper script in `%TEMP%` to set CPU priority and restore your power plan afterwards. All of this is intended, but an automated scanner can't tell intent.
- **It's a new, tiny, unsigned file.** Reputation-based engines are quick to call unknown, unsigned files suspicious. Flags usually drop as a file gets more downloads over time.

### What the flags actually say
The five detections are generic or machine-learning verdicts (names like "Trojan/Win.Generic", "Static AI - Suspicious PE" and "MALICIOUS" with no named threat behind them), plus one engine (Tamiza) that labels it "Darkkomet". DarkComet is a real remote-access trojan, but that label is one engine's guess. It is also the reason the "darkkomet" tag shows up as VirusTotal's headline. This launcher is a window with buttons that runs scripts from your own LarpCity folder. It has no remote control, no hidden persistence, and nothing that downloads or sends data.

### How you can check for yourself
- **Read the source.** `LarpingLauncher.ps1` is the exact script inside the exe, in plain text. The launcher itself does not download anything and makes no network connections. (The LarpCity tools it starts are separate programs.)
- **Run the script instead of the exe** (see below), so there is no wrapper at all.
- **Build the exe yourself** (see below) from the source in this repo.
- Check the **Behavior** tab on the VirusTotal page to see what a sandbox saw when it ran the file.

If your antivirus blocks the exe, running the `.ps1` or building it yourself are the easiest ways around it. If you'd rather not run it at all, that's fine too: everything the launcher does can be done by hand with the LarpCity files.

## Build the exe yourself
You need Windows 10 or 11 and an internet connection.

1. Download this repo (**Code > Download ZIP**), right-click the ZIP and choose **Extract All**. Don't run anything from inside the ZIP.
2. In the extracted folder you should see `Build-Exe.cmd`, `LarpingLauncher.ps1` and `LarpingLauncher.ico`.
3. Double-click `Build-Exe.cmd`. A black window works for about a minute. If it asks to install something, type `Y` and press Enter. Wait for **DONE!**
4. `LarpingLauncher.exe` appears in the same folder. Move it into your `Larp\` folder.

What `Build-Exe.cmd` does: it unblocks the files in its folder, installs the free `ps2exe` module from the PowerShell Gallery if you don't have it, and runs:

```
Invoke-ps2exe -inputFile .\LarpingLauncher.ps1 -outputFile .\LarpingLauncher.exe -noConsole -STA -x64 -iconFile .\LarpingLauncher.ico -title 'LarpingLauncher' -product 'LarpingLauncher' -version '1.0.0.0'
```

An exe you build yourself may not match the SHA-256 above byte for byte, even though it comes from the same script.

## Run from the script instead of the exe
Put `LarpingLauncher.ps1` in your `Larp\` folder (next to `bin\`) and run:

```
powershell -ExecutionPolicy Bypass -File .\LarpingLauncher.ps1
```

## Known issues

### VRAM budget and the `+0x2279daa` crash (6-8 GB cards)
Some 6-8 GB cards crash with exit code -2147483645 at `+0x2279daa` during scripted streaming waits early in the game, when the streaming pool is full. LarpCity's [troubleshooting guide](https://github.com/larpcity/larp/blob/main/docs/troubleshooting-and-crashes.md) says to leave the VRAM budget (`stream_budget`) at default, never set it below the automatic value, and lower Texture Detail in the in-game F10 menu instead. So leave the launcher's VRAM budget on **default**. Reports are mixed on whether default alone is enough on every card, and a fix is in progress on the LarpCity side. If you hit this crash, use **Tools > Zip logs** and report it to LarpCity.

## Notes
- Power plan, CPU priority and Game Mode are only changed when you press Play, and the power plan is restored after the game closes.
- Anything that needs admin rights (the shader heap fix, GPU scheduling) will ask for it.
- Never delete the `data\` folder. It holds your saves.

## Troubleshooting
Use **Tools > Zip logs** to create a log archive, then ask in the LarpCity GitHub Discussions or Fluxer community. For problems with this launcher itself, open an issue here and attach the ZIP.

## Credits
- **LarpCity**, which this launcher controls. See its repository for its own credits and license.
- Thanks to everyone testing and sending feedback.

## License
[MIT](LICENSE)
