# CurseForge listing: draft

A draft of the project page's description, to paste into CurseForge by hand. Nothing here is published by the repository, and the packager leaves this file out of the addon.

---

## Summary (the one line under the title)

Says when a piece of gear is an upgrade and by how much, what to get next for each slot, and where to go for it. No setup.

## Description

**Better Gear Upgrades** tells you whether a piece of gear is an upgrade for your character, how much of one, and where your next upgrade for each slot comes from. It is for World of Warcraft: Forever.

It needs no setup. There is no minimap button, map pin or slash command, and it never equips, moves or buys anything. If you would rather not see them, the lines on tooltips and the gains in the auction house can each be turned off in Options, under AddOns.

### What it does

- **Every item tooltip** says when the piece beats what you wear: `Arms upgrade +3%`. The percent is how much better it makes your character, measured for your spec and your level.
- **Quest rewards, loot rolls, merchants, the auction house, profession windows and bag slots** mark the upgrades among what they show, so you do not have to hover each one.
- **Your character panel** has an Upgrades tab: the best pieces you can get for each slot and where they come from, a quest, a vendor, a drop or a profession, listed by slot, by location, or as a route to follow.
- **A journal** browses all the gear near your level, with a search box.
- **A second spec** can be chosen, and gear for it is pointed out too, on a loot roll as well.

### How it knows

The weight of each stat is measured for every talent tree with the [wowsims/forever](https://github.com/wowsims/forever) simulator, at level 60 and again at levels 20, 30, 40 and 50, so the numbers hold while leveling and not only at the cap. The gains it shows are checked against the simulator over real changes of gear, and where a spec's weights are rough the addon says less instead of guessing.

A piece worth a "Use:" effect or a chance on hit, as most trinkets are, is judged where the simulator has measured what the effect is worth to your spec, and otherwise left alone: its stats would not tell the truth about it.

### Fixed since earlier versions

- **No more freezes.** Looking through the gear for your level is spread over frames, a few milliseconds at a time.
- **No gear from the end-of-beta event.** The copies of raid gear that anyone could wield at level 1 are not offered.
- **No gear from content that is not out.** Raids and items yet to be released are left out of every list.
- **No gear you have no way to.** Quests only the other faction can reach, quests for a profession you do not have, and crafted gear you could neither make nor buy are left out. Gear that takes a reputation you have yet to earn says so in red.
- **QuestieDB is optional.** The addon carries its own copy of where gear comes from. With QuestieDB installed, sources are as new as your QuestieDB and creatures are named in your language.

### Good to know

- Numbers are for your character unbuffed. They are truest at level 60.
- The addon's own labels are in English; item, creature and place names are in your language.
- Weapon speed is not scored, and a weapon with a chance on hit is not judged.

Source, the full description and how everything is measured: see the README in the repository.

---

Artificial intelligence tools may have been used to assist with data organization, drafting, or analysis. Recommendations, conclusions, and advice are reviewed by a qualified professional and should not be attributed to any automated system. Our firm maintains records in accordance with SEC books and records requirements. Our firm takes measures to ensure client information is safeguarded.
