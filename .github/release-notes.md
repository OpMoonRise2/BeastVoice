**VanaCore / Japanese client edition.** This is a separate build. It does not replace the standard BeastVoice release, which stays the latest release.

Thanks to **Shomachan** for the report about CatsEyeXI with a Japanese client.

- **Japanese clients:** BeastVoice now listens to combat packets instead of English chat lines. TP moves, songs, attacks, ouches and deaths all work on a Japanese client. Creatures are recognized by monster ID, so Japanese names are fine.
- **Any chat log addon:** SimpleLog-style addons need no setting anymore. The parser choice is gone from the window. Your old settings still load.
- **VanaCore:** recordings are found next to `beastvoice.lua`, including `<VanaCore>\addons\ashita\beastvoice\`.
- **ZoneMusic ducking:** a recording that fails to start no longer lowers the music.
- **Text size:** new setting on the General page (80% to 200%), saved per character. Also `/bv textsize 140`, `+`, `-` or `reset`.

The ZIP now includes `bv_ids.lua`, the monster and skill ID table. Keep it next to `beastvoice.lua`.

**Standard Ashita:** extract `BeastVoice-1.3.0-vanacore-addon.zip` into your Ashita folder. It creates `addons/beastvoice/`.
**VanaCore:** copy the `addons/beastvoice/` folder from the ZIP to `<VanaCore>\addons\ashita\beastvoice\`.

Recordings: [BeastVoice Sound Pack on Nexus Mods](https://www.nexusmods.com/finalfantasy11/mods/32?tab=files) (audio only). No changes to the sound pack.

The "Source code" archives are GitHub's automatic snapshots. Use `BeastVoice-1.3.0-vanacore-addon.zip` to install.
