# BeastVoice 1.3.0-vanacore (VanaCore / Japanese client edition)

Creature combat voices for Ashita v4. Runtime version: 1.3.0-vanacore.

This is a separate edition for VanaCore and Japanese clients, kept on the `vanacore` branch. It does not replace the standard BeastVoice release. For the standard version, use the [latest release](https://github.com/OpMoonRise2/BeastVoice/releases/latest) and the `main` branch.

## New in this edition (1.3.0-vanacore)

Thanks to Shomachan for the report that led to this release.

- **Japanese clients.** BeastVoice now reads combat packets instead of English chat lines. Creatures and moves are recognized by their IDs, which are the same in every client language. A Japanese client hears the same voices as an English one.
- **Any chat log addon.** Because chat text is no longer read, SimpleLog-style addons need no setting. The old parser choice is gone from the window; `/bv mode` now just says so. Your saved settings still load.
- **VanaCore.** Recordings are found next to `beastvoice.lua`, wherever it is installed, including `<VanaCore>\addons\ashita\beastvoice\`.
- **Text size** setting on the General page (80% to 200%), saved per character. Also `/bv textsize`.
- A recording that fails to start no longer ducks ZoneMusic.

## Download and install the addon

Download **BeastVoice-1.3.0-vanacore-addon.zip** from the [1.3.0-vanacore release](https://github.com/OpMoonRise2/BeastVoice/releases/tag/v1.3.0-vanacore). GitHub is the addon download and source-review location. The ZIP contains `beastvoice.lua`, `bv_ids.lua` and documentation, without recordings or DAT overlays.

### Standard Ashita

1. Unload the addon before updating. Keep your existing `sounds\` folder.
2. Extract the ZIP into your Ashita folder. Confirm `addons\beastvoice\beastvoice.lua` and `addons\beastvoice\bv_ids.lua` exist. The ZIP already has an `addons\` folder.
3. Supply permitted recordings in `addons\beastvoice\sounds\`, or install the optional audio pack below.
4. Load `/addon load beastvoice`; open settings with `/bv`. After updating code, use `/addon reload beastvoice`.

### VanaCore

VanaCore keeps Ashita addons in `<VanaCore>\addons\ashita\`.

1. Open the ZIP and copy its `addons\beastvoice\` folder to `<VanaCore>\addons\ashita\beastvoice\`.
2. Put the recordings in `<VanaCore>\addons\ashita\beastvoice\sounds\`.
3. Run `/addon load beastvoice`, then `/bv`.

`bv_ids.lua` must sit next to `beastvoice.lua`. Without it, only English monster names are recognized and BeastVoice says so in chat when it loads.

No additional helper binary is shipped or required. BeastVoice uses Ashita's bundled Lua libraries and Windows' built-in `winmm.dll`; do not download replacement system DLLs. Use the named addon ZIP for direct installation. Automatic GitHub source archives use the repository layout and are intended for source review.

## Optional audio and native sound overlays

The [optional BeastVoice recordings on Nexus Mods](https://www.nexusmods.com/finalfantasy11/mods/32?tab=files) are separate from the addon. Download the addon itself from GitHub. Copy only the pack's `sounds/` content beside `beastvoice.lua`, or supply your own permitted audio using the recording names below. Missing recordings are skipped. Do not overwrite newer GitHub addon code with files from an older audio archive.

The optional Goblin bomb native sound overlay is a separate component outside this GitHub release. If using a permitted copy, place it at `polplugins/DATs/beastvoice-bombtoss/` and add `beastvoice-bombtoss` to your existing Pivot overlay list. Preserve other overlays. This repository grants no recording or DAT rights.

## Screenshots

Screenshots supplied by the author for this publication; recordings shown are installed separately.

![General playback (1.2 screenshot)](docs/screenshots/general.webp)
![Voice setup](docs/screenshots/voice-setup.webp)
![Custom rates](docs/screenshots/rates.webp)
![Audition recordings](docs/screenshots/audition.webp)

## Controls

- Voice mode selects the categories that can play.
- Named voice presets use their own fixed rates. Custom uses the saved category rates.
- Creatures enables each supported family independently. Tonberry TP Songs controls Tonberry TP vocals separately from aggro, attack, ouch and death. Save Settings persists choices.
- Audition previews installed recordings. Reload with `/addon reload beastvoice` after updating code.
- Text size on the General page scales the whole window, 80% to 200%, saved per character.

Commands: `/bv` opens the window. `/bv enable`, `/bv disable`, `/bv volume 0-100`, `/bv textsize 80-200` (also `+`, `-`, `reset`), `/bv info`, `/bv aggro` (debug lines, including every recognized packet) and `/bv help`.

Ordinary TP vocals trigger when the monster readies the move; the finished move does not play again. Shadow Lord Implosion intentionally triggers when the move finishes and plays its numbered recordings in order: 1, 2, 3, 4, then repeats from 1. Reloading the addon resets the sequence. Tonberry TP vocals use one exclusive BeastVoice channel; concurrent addon voice events are discarded until playback finishes. Bonze Marberry maps to Tonberry voices.

## How it works

BeastVoice only plays recordings. It does not change anything the server sees, and it does not play the game for you.

- **Combat lines.** It reads incoming action packets (`0x028`) for things the game already reports: a monster readying a TP move (category 7), starting a spell (category 8), finishing a move (category 11), hitting a party member, or taking damage from the party. It reads `0x029` battle messages 6 and 20 for defeats. It plays a matching voice for that creature family. Chat text is not read, so the client language and chat log addons don't matter.
- **IDs.** `bv_ids.lua` maps monster IDs to a creature family and monster skill IDs to a name key. It is generated by `tools/gen_bv_ids.py` from LandSandBoat's monster and skill data, using the same English-name rule BeastVoice always used. Spell names come from Ashita's resources in English (language id 2). Monsters without an entry are still matched by their English name.
- **Aggro line.** A throttled scan of Ashita's entity table looks for monsters that are already engaged (status 1) and within 50 yalms. It counts only those targeting you or a party member, claimed by your party, or unclaimed and within 10 yalms. When it finds one, it plays that family's aggro voice once. A monster that hasn't engaged never triggers a voice. Distance is used only as a filter; nothing is drawn or displayed, and no positions, names or targets are shown.
- **Packets.** It also reads `0x00A`/`0x00B` (zone in/out) to reset its state. It sends no packets, injects none and modifies none.
- **Audio and files.** Playback uses the Windows MCI player (`winmm.dll`). It writes its settings and `<Ashita install path>\addons\voice_duck_signal.txt` (the path ZoneMusic reads, so it can lower music under a voice), only after a recording has started. It reads recordings from the `sounds\` folder next to `beastvoice.lua`.
- **Commands.** `/bv` and `/beastvoice` open the GUI and change settings; the handler blocks only the addon's own slash commands.

It queues no game commands, creates no macros and automates nothing.

## Shadow Lord encounter aggro

The opening aggro line is eligible only on the first engagement of the encounter. Phase-two re-engagement and mob-index changes do not replay it. The flag survives phase-one defeat and transient player-memory recovery; a fresh zone entry or player/zone identity change resets it. Existing aggro preset and rate settings still apply to the first opportunity. Audition remains independent.

## Shadow Lord Stonega

Stonega and tiered casts such as Stonega II use `Shadowlord/shadow_stonega.wav`. Supply that recording in the voice folder to enable it; a missing recording is skipped. This corrects the old Stonea spelling.

## Additional Shadow Lord spells

The following recordings have distinct mappings in `sounds/Shadowlord/`:

| Cast name | Recording |
| --- | --- |
| Burn | `shadow_burn.wav` |
| Rasp | `shadow_rasp.wav` |
| Choke | `shadow_choke.wav` |
| Frost | `shadow_frost.wav` |
| Freeze | `shadow_freeze.wav` |
| Shock | `shadow_shock.wav` |
| Drown | `shadow_drown.wav` |

Frost and Freeze are separate mappings. Use Frost for the elemental debuff recording; Freeze is supported separately if you record that spell too. Missing recordings are skipped. Add the WAVs before expecting their callouts to play.

## Recording names

Use the exact case and stems configured in `beastvoice.lua`. The resolver checks `.wav` before `.mp3`. Tonberry examples: `tonberry_ritual_bind.wav`, `tonberry_everyones_grudge.wav`, and `tonberry_everyones_rancor.wav`. Numbered category recordings must also be listed in the relevant category table; placing an extra numbered file in the folder does not automatically register it.

Audio and DAT payloads are distributed separately from the source bundle. Personal settings, runtime signals, backups and recordings marked unused are excluded.

## Normalized audio refresh (2026-10-19)

The complete Nexus package now contains 408 WAV recordings. Of these, 373 were attenuated for more consistent playback; 35 quieter recordings were preserved. Normalization targets active RMS of -20 dBFS and a sample-peak ceiling of -3 dBFS, without boosting quiet recordings. The largest reduction is 10.02 dB.

Four Shadow Lord recordings contained consecutive samples at the digital limit: attack 7, attack 9, ouch 3 and Thundaga. Their playback levels were reduced; pre-existing clipping distortion is not restored. The optional bomb overlay is unchanged.

`AUDIO-MANIFEST.json` records every packaged WAV hash, format, applied gain and measured sample peak. All WAV payloads were fully read and the normalized files verified against the installed addon. This refresh does not change runtime version 1.2.0. No new listening, live combat, LUFS or true-peak tests were performed.

## Rebuilding the ID table

`bv_ids.lua` is generated. To rebuild it from a fresh LandSandBoat checkout:

```
git clone --depth 1 --filter=blob:none --sparse https://github.com/LandSandBoat/server lsb
git -C lsb sparse-checkout set data/zones sql
python3 tools/gen_bv_ids.py lsb
```

It needs Python 3 with PyYAML.
