---
name: check-game-update
description: Validate and update the All Tags Releasable mod after a Victoria 3 game update. Checks every entry in common/country_creation/00_releasable_countries.txt against the installed game for removed/renamed states, invalid provinces, new or removed country tags, missing cultures/homelands, and leftover restrictions, then fixes what it finds. Use when the user says the game has updated or asks to re-validate the mod.
---

# Check the mod after a game update

The mod replaces vanilla `game/common/country_creation/00_releasable_countries.txt` so that every
country tag can be released with no conditions. After a game patch, states, provinces, tags and
cultures can change. This skill finds and fixes the breakage.

## 1. Run the validator

```powershell
powershell -ExecutionPolicy Bypass -File ".claude\skills\check-game-update\validate.ps1"
```

It finds the Steam install automatically (pass `-GamePath "<...>\Victoria 3"` if not). Exit code 1
means problems were found. Read the whole report, then tell the user the game version and a short
summary of each non-empty section **before** changing anything big (new tags are fine to just add).

## 2. Fix rules

Keep the file's style exactly: LF line endings, UTF-8 with BOM, 4-space indents, entries sorted
alphabetically by tag, each preceded by `# TAG Name` and a blank line, and a blank line between entries:

```
# ABC Some Name

ABC = {
    states = {
        STATE_X
    }
    ai_will_do = { always = no }
}
```

Every entry contains only land (`states`, `provinces` or `use_culture_states = yes`) plus
`ai_will_do = { always = no }`. **No** `possible`, `required_num_states`, `potential` or other conditions,
and keys are lowercase (the game ignores `STATES`).

**Invalid state** – the state was renamed, merged or split. Search `game/map_data/state_regions/*.txt`
for the replacement (similar name, or the state that now holds the old provinces) and check how vanilla's
releasable file now refers to that tag. If it was merged into a state already in the entry, delete the line.
If merging would give the tag far more land than it should have (like CKC Chukotka going into Kamchatka),
use the game's province list for that area instead.

**Invalid province** – find which state now owns nearby provinces; if vanilla's entry for the tag uses
provinces, copy vanilla's new list. Ask the user if unclear.

**Tag no longer exists** – remove the entry (and tell the user).

**New tag with no entry** – the report's `source=` says where to get its land, in this order:
1. `vanilla-releasable`: copy the land from vanilla's releasable entry (drop its `possible`, `required_num_states` etc.).
2. `formable`: if `common/country_formation` gives a `states` list, use it; if it uses
   `use_culture_states` or a `geographic_region`, use `use_culture_states = yes`.
3. `start-history`: use the provinces it owns in `common/history/states/00_states.txt`
   (`create_state = { country = c:TAG owned_provinces = {...} }`). If it owns every province of each
   state, list the states instead. De-duplicate.
4. `no-land-defined`: search `game/common` and `game/events` for `tag = TAG`, `change_tag = TAG`,
   `c:TAG` to see how the game creates it and use that land. If nothing defines it, use
   `use_culture_states = yes` when its cultures map to a sensible area, otherwise its capital state.
   Tags whose culture is spread over a huge area (e.g. Aboriginal tags, `aborigine`) get their capital state.

Tell the user which rule each new tag used, and flag any judgement calls.

**use_culture_states problems** – a culture was removed/renamed or has no homeland. Switch the entry to
an explicit `states` list (the tag's capital state, or the states the old culture covered) and tell the user.

**Excluded tags** – `EDE` (Eden, a Halloween easter-egg tag) is excluded on purpose via the `-Excluded`
parameter default in `validate.ps1`. Only change that list if the user asks.

**Metadata** – if `.metadata/metadata.json` `supported_game_version` doesn't match, tell the user; update it
only if they agree.

## 3. Verify

Re-run the validator until `TOTAL PROBLEMS: 0` (apart from anything the user chose to leave). Don't commit
unless asked.
