# Better Gear Upgrades

A World of Warcraft: Forever addon that tells you whether a piece of gear is an upgrade, what to get next for each slot, and where to go for it.

It needs no setup. There is no minimap button, map pin, or slash command, and it never equips, moves, or buys anything. Two switches in the game's Options, under AddOns, Better Gear Upgrades, turn off the lines on tooltips or the gains in the auction house, for every character; both are on until you turn them off.

## What you see

### On item tooltips

Any item's tooltip gains a green line at its foot when the piece beats what you are wearing. The addon's lines are set apart from the item's own by a blank line, with what is said on the left and the numbers in a column on the right:

```
Arms upgrade                            +3%
  In place of Band of the Fox
  2 more of the set                   +1.4%
Protection upgrade                      +2%
```

The line names the spec it is scored for, and the percent is how much better the piece makes your character: see The percent below.

Only the first line is there for most pieces. The grey lines under it explain it, and the last is for a second spec; each is described below.

A piece in your bags or bank that is worth less than what you wear gains a red line instead, `Arms downgrade  -3%`. Gear seen anywhere else that is worse gets no line, because most gear you come across is worse and saying so each time would be noise.

A ring, a trinket, or a weapon that can go in either hand is compared with one of the two you wear, and a second line says which: `In place of Band of the Fox`. That is the one to take off.

A weapon that does best in your main hand with the weapon there now moved to your off hand says so on a third line: `In place of Main Sword`, then `Main Sword to the off hand`. What was in your off hand is the one to take off.

Another of a piece you wear, in your bags or anywhere else, is compared with the other ring, trinket or hand: a second sword like the one in your main hand may be a big upgrade over the dagger in your off hand. The piece you wear says nothing of itself, and neither does another of a piece that is Unique-Equipped.

Two weapons worn the wrong way round, the better one in the off hand, are told to change hands: the main hand's slot says `In your off hand: Main Sword  +14%`. That takes no new piece, so another of a weapon you wear is called an upgrade only for what it gains past changing hands.

If you have chosen a second spec, see Your spec below, a piece that is an upgrade for it gains a line as well, named for that spec: `Protection upgrade  +2%`. That one is measured against the best gear you hold for the second spec, worn, in your bags, or in your bank, not against what you have on. A piece you already hold says where it stands for the second spec: `Restoration: best you hold` for the one in your bags or bank that the others are measured against, and `Restoration downgrade  -3%` for one that is worse than it. A piece you are wearing that is the best you hold says nothing, since for gear shared between specs that would be every slot.

A piece that takes a level you have not reached is judged against what you wear now, and says the level: `Arms upgrade at level 21  +3%`. So is a piece that takes a standing with a faction you have not earned: the game's own red line on the tooltip says which.

A weapon of a kind your class can use but you have not yet been taught is judged the same way, and says what to learn: `Arms upgrade once Polearm is trained  +6%`. It is said only when the weapon is an upgrade, and the weapon is not marked in your bags or at a merchant until you can wield it.

A recipe speaks for the gear it makes, when you have the profession: a pattern, plans or a schematic in your bags or at a merchant gains the lines that piece of gear would have, whatever skill the recipe still asks for, and says so when making it would be a downgrade: `Balance downgrade  -2%`. So does a crafting spell at a profession trainer.

No line at all means the piece is the one you are wearing, is worth the same or so nearly the same that changing is not worth it, is not gear you can use, or cannot be judged.

### On quest rewards, loot rolls, merchants, the auction house and recipes

Where gear is offered and you have to choose, the gain is written on it, so you do not have to hover each piece:

- **Quest rewards**, at the quest giver and in the quest log, show the gain, `+3%`, in green in the corner of each reward that is an upgrade for the spec you play.
- **A group loot roll** shows the gain, `+3%`, under the item's name. With a second spec chosen, a piece that is an upgrade for it says so as well, `+3%  Protection +5%`, or `Protection +5%` alone: a roll is where gear for a second spec is won.
- **A merchant** shows the gain, `+3%`, in the corner of the icon of each item for sale that is an upgrade, page by page. What you sold and can buy back shows nothing.
- **The auction house** shows the gain, `+3%`, at the end of the name of each item in the browse list that is an upgrade, as you scroll and turn pages. A piece with a random suffix, such as `of the Bear`, is written on once the auction house links one on sale, since what it is worth depends on the suffix.

A piece offered that takes a level you have not reached is judged as its tooltip judges it, against what you wear now, and marked when it will be an upgrade at that level.
- **A profession's window** shows the gain, `+3%`, at the right of each recipe whose piece would be an upgrade, the piece as the addon's data has it for the recipe or as the game says the recipe makes.

A piece the game has not loaded yet is written on as soon as it arrives. A piece that is no upgrade, or that you cannot use, shows nothing on the window. Hovering a quest reward shows its full lines, a downgrade included, since you are choosing between the rewards. The addon never picks a reward, rolls, bids, buys or crafts for you.

### In your bags

A bag slot that holds an upgrade shows a small green arrow in its corner, the one the game's own bags have for this, so a piece looted and then forgotten is not left there. Only a piece whose tooltip says it is an upgrade is marked, a piece for a later level included: never a downgrade, nor gear that cannot be judged or that you cannot use. The arrows follow what you wear, your level and your spec, and are only on the game's own bags: an addon that draws bags of its own, such as Bagnon or AdiBags, shows none.

### On character panel slots

Hovering a slot adds the best piece you can get for it at your level, and where it comes from, set out as on an item's tooltip:

```
Next upgrade: Cruel Barb               +14%
  Drop: Edwin VanCleef, The Deadmines
```

If a better piece is already in your bags or your bank, that comes first, since it only has to be put on. The best one you hold is named, with where it is, `In your bags` or `In your bank`:

```
In your bags: Lavishly Jeweled Ring     +6%
```

The next upgrade is then named only if it beats that one too. If nothing known beats what you wear, the slot's tooltip stays as the game drew it.

### The Upgrades panel

The **Upgrades** button in the character panel's title bar opens a list docked beside it. Its title says which spec the numbers are scored for, such as `Upgrades: Arms`. Tabs down its right edge, as in the Gear Journal, choose what the list shows:

- **By slot**: the best three upgrades for every slot, best first. The two rings share one group, compared with the weaker ring worn, and so do the two trinkets.
- **By location**: the same upgrades grouped by where they come from, the location worth the most to you first, each with its best piece for every slot. `The Deadmines (4)` means four slots improve there.
- **Best location**: the one location worth the most right now, with every upgrade to be had there: its best piece for each slot, as in By location, and also its lesser ones, and pieces for a slot that another location does better. They are in slot order, best first within a slot. Its total is what By location counts for it, the best piece there for each slot, since only one piece is worn in a slot.
- **Route**: every slot that can be improved now or within the next three levels, in as few locations as it takes, in the order to go. Gear to be had now comes first, then stops marked with the level they take, such as `Wailing Caverns - Level 21`. A location already on the route keeps a slot when its piece gains at least 80% of the best there is for that slot, so the route does not add a stop for a small difference.

- **Weakest**: what you wear, weakest first. Each piece is shown as a share of the bar for its slot at your level: the average of the best three pieces you can get for that slot now, your own among them. So a wrist is held to the best wrists and a chest to the best chests: `Frayed Bracers  45% of best`, under it `Wrist - best upgrade +2.1%`. The share is in white, since it is not a gain or a loss as a green or red percent is elsewhere. Below 100% the piece is short of the best gear around; over 100% it beats most of it. Gear made for another spec does not lower the bar, since it never ranks among the best. An empty slot that gear is known for comes first, at 0%. A main hand is held to its own kind, a two-hander to two-handers. A piece with nothing else known for its slot, as with most trinkets, comes last with no percent.

Best location and Route end with a total, such as `Total: +18% in 3 locations`. **In your bags**, **In your bank** and the two quest headings described under Quests count as locations.

A piece that takes a standing with a faction you have not earned, to wear it or for the quest that gives it, says so in red before where it comes from: `Requires Argent Dawn - Honored - Quest: ...`. Hover the row to read it in full. By slot lists such pieces beside the best three you can get, not in place of them. By location and Best location list them too, but they add nothing to what a location is worth, and Route and the lines on the character panel's slots leave them out until you have the standing. The journal marks them the same way, and its search box finds them by the faction's name.

A better piece you are already carrying is listed with the rest, with **In your bags** as its source, and is where a route starts. This covers any gear in your bags, including pieces the addon has no source for, such as world drops. A better piece in your bank is listed the same way, with **In your bank** as its source, and is the route's next stop after your bags. The addon can only see the bank while it is open, so this is the bank as it was when you last opened it, and nothing of it before you first do. A piece you have since taken out and are wearing or carrying is counted where it is now, not twice.

The dropdown beside the Browse button, **Specs**, has **Score as** and **Also show for**, described under Your spec.

Hover a row for the item's tooltip. Shift-click links it in chat, and Ctrl-click previews it. Right-click it, or a slot on the character panel, for **Show upgrades for this slot**: the panel turns to By slot with that slot's ten best upgrades alone, its name in the title, until you choose a tab. A slot holding something with a use, such as a trinket, keeps right-click for using it. The list goes back to By slot each time you log in; the spec choices are kept.

### The Gear Journal

The **Browse** button on the panel opens the Gear Journal, a window of its own for looking through gear rather than being told what is best. It turns pages as the spellbook does: sixteen pieces to a page, arrows at the foot, and the mouse wheel turns pages too.

- **Tabs** down the right edge choose which gear to show: **Upgrades**, which it opens on, and which unlike the panel's By slot includes upgrades up to three levels ahead, each marked with the level it takes; and **All gear**, upgrade or not.
- **A dropdown** picks one slot, or all of them.
- **A search box** looks through item names and sources: `deadmines` lists everything from there.

Each piece shows its gain in green or its loss in red, the slot it goes in, and where it comes from. A piece for a later level says which level after its slot, `Chest - Level 21`, as a stop on a route does, and one that cannot be compared, as most trinkets cannot, shows no number. Hover a piece for its tooltip and its source in full; Shift-click and Ctrl-click work as in the panel. The window opens beside the panel, can be dragged, and Escape closes it.

### Quests

- **A quest you already have** says so after its name: `(in your log)` or `(ready to turn in)`. When a piece has several sources, that quest is the one named.
- **A route starts with those rewards**, under **Ready to turn in** and **In your quest log**, whatever else it has for the slot: they cost a turn-in, or the rest of a quest under way. Where that leaves a route with two pieces for one slot, its total counts the better. By location and Best location group them the same way.
- **A quest with others to do first** says how long the chain is: `(chain of 7, 4 left)` is a reward at the end of seven quests, four of them still to do, counting the last. Where the Alliance and the Horde come to a quest by different ones, yours are counted.

## How it decides

### Your spec

Your spec is the talent tree with the most points. Until you spend a point, the addon assumes the usual leveling tree for your class. Once it has scored you as a tree it keeps to it until another tree has three more points, so a point or two spent across, or two trees level with each other, do not turn every number into another spec's. The Upgrades panel's title says which spec is in use.

The panel's dropdown can change it. **Score as** lists your class's specs, with **Auto** first, which follows your talents. Choose another and everything is scored for that spec until you choose Auto again, through respecs and between sessions. A druid's list has **Feral (Bear)**, since talents do not tell a bear from a cat.

**Also show for** chooses a second spec, or None. A piece that is an upgrade for the second spec gains a line on its tooltip saying so. The dropdown also gains two entries at its top, one for each spec, as `For Arms` and `For Protection`: choose the second and the panel's lists and the journal turn to that spec's upgrades, with its name in their titles, until you choose the first again. The slots on your character keep speaking for the spec you play. Because you are not wearing your second spec's gear, the piece is compared with the best you hold for that spec in each slot: what you have on, what is in your bags, and what was in your bank when you last opened it. The addon can only see the bank while it is open, so it remembers the gear there, per character.

### What a piece is worth

A piece's score is each of its stats multiplied by a fixed weight for your spec, plus its weapon damage multiplied by a weight for the hand it goes in. Stats are read from the game client, so the numbers are always the client's own.

An "Equip:" effect that is a stat said in words is counted as that stat: a chance to hit, to crit, to dodge, to parry or to block, haste, attack power, spell damage and healing, damage to one school of magic, spell penetration, mana every 5 seconds. A chance is counted as the rating that gives it at level 60, 10 for 1% to hit and 14 for 1% to crit. What a random suffix adds that the client does not list is counted the same way, from its line: "+11 Spell Damage", "+8 Spell Healing", damage to one school, attack power, defense, mana every 5 seconds.

Hit and expertise are worth less the more you have. A caster's hit is worth nothing past the rating at which spells stop missing; a melee's is worth less once its special attacks cannot miss and nothing once its swings cannot; expertise ends at 65 rating, or for a tank is worth about half from there and ends at 140, when attacks can no longer be parried. The addon counts what you are wearing, so a piece with hit you no longer need is scored without it, and one that takes hit off you is charged only for what you would miss.

An enchant that adds stats is counted with the piece it is on. A piece offered in place of an enchanted one is taken as it comes, without the enchant, and the tooltip says how much of the gain is the enchant going: put the same enchant on the new piece and you have that back.

A set's bonuses are counted the same way. A piece that would bring the next bonus of its set is worth that bonus more, a piece that takes the place of a set piece is worth less by each bonus that set gives you that would no longer have the pieces it takes, and the bonuses you have are part of the score of everything you wear. Under a set piece's line, the tooltip says what the set's bonuses would add on top as more of its pieces follow: `1 more of the set  +0.8%`. That counts the bonuses alone, since what the other pieces add themselves depends on what they replace.

The weights are in `Weights.lua`:

- **Damage weights** are measured with the [wowsims/forever](https://github.com/wowsims/forever) simulator, on its default build for each spec at level 60, in one situation: no buffs from anyone else, no consumables, against a boss, in fights of three to five minutes. A weight is the slope over several amounts of the stat, measured on the same dice with it and without, over as many fights as it takes to be sure of it. That is nearer to how most of the game is played than the raid the simulator's own published weights are for, where hit and haste are worth more. Damage to one school of magic is worth the share of your spec's damage that is of that school.
- **Mana** decides a fight that long: it outlasts a caster's mana, and a caster who never ran out would have no use for mana. So whoever has mana is worth the mean of the two, as a healer is: the damage of the fight as it is, mana running out when it does, and the damage with mana that never runs out. A hunter's too.
- **Below level 60** every spec is measured again, at levels 20, 30, 40 and 50, with the simulator set to the level: the spec's build as far as the level's talent points reach, its spells at the ranks the level has learned, typical green and blue gear of the level, and an enemy of the level, in every other way as at 60. A fight is as long as the level makes it: twenty seconds at 20, forty at 30, seventy at 40, two minutes at 50 and four at 60. Agility and intellect give a low level more crit a point, a crit adds less, and mana matters less in a short fight, so the weights are not level 60's. Your level's weights are those of the two measured levels it lies between, in proportion; below 20 they are level 20's. A tank and a healer are measured as at 60, the tank against the simulator's boss brought down to the level.
- **Healers** are measured with the simulator too, over a fight of three minutes. A healer casting without pause runs out of mana well inside it, and one who never ran out would have no use for mana, so a healer is worth the mean of the two: the healing done with mana that never runs out, and the healing the mana you have pays for. Haste adds to the first only, mana to the second only, healing and crit to both. The priests are the simulator's own builds. It has no rotation for a Holy paladin or a Restoration shaman, and no heals at all for a Restoration druid: those three cast a rotation written for this addon, and the druid's heals are written here as well, in `pipeline/sim/druid_heals.go`, the way the simulator's priest heals are.
- **Tanks** are measured with the simulator as well. A tank is worth how long they last and how much threat they make, half each: how long is their health over the damage the simulator's boss does them a second, with no healer. So a piece shown as 2% better makes you last 4% longer, or make 4% more threat, or 2% of each. A Feral druid is scored as a cat unless you choose the bear, see Your spec.
- **Stamina and armor** on a damage spec or a healer are set by hand, because a simulation of damage or healing cannot value staying alive.
- **Each talent tree is weighed on the simulator's build for it.** Where a tree's builds are too unlike for one set of weights, the addon reads your talents to tell which you are: an Affliction warlock with or without Wrack; a Demonology warlock by which demon has its talent, fire with the imp and shadow with the succubus; a Fire mage with the Frost talents for Frostfire Bolt. A Fury warrior is told by the weapon instead: one build with a two-hander in the main hand, another with two weapons. A weapon that would turn one into the other is judged as the build it makes: the whole character is scored as it is, with the weights of the build it is, and as it would be, with the other build's, and the percent is how much better the second is. All three hunter builds are ranged. A wand's damage is given a weight by hand.
- **Intellect is worth what this game's talents make of it**, which for some is more than it was in original Classic. An Enhancement shaman's Mental Dexterity turns it into attack power, a Retribution paladin's Champion of the Light into spell damage, and a hunter's Careful Aim into attack power, so with mana that never runs out a point of it is still worth 1.9 attack power to the shaman, 1.6 to the paladin and 0.4 agility to a Marksmanship hunter. The rest of its weight is mana, by the rule above. The weights are those of a build that has the talent, at the levels its build has it by: without it intellect is worth less to you than the addon says.

### The percent

`+3%` is the gain as a share of everything your character is worth: the score of what you wear, and what the character is worth with nothing on, which is its own stats, its talents, and the damage its spells and swings do with no gear behind them.

For a damage spec that is close to the share of your damage the piece adds, and for a healer of your healing, but not exactly: stamina, and armor on a damage spec, count for a little as well, because staying alive is worth something. For a tank it is half how long you last and half the threat you make. A tank's is worked out from the health you have as you stand, less what buffs of stamina add, such as Power Word: Fortitude, so it holds at any level, in any gear, and buffed or not; a druid's is right while in bear form, and reads high out of it, and since a form adds stamina as a buff does, a druid's buffs are counted in it. So read `+3%` as the piece making your character about 3% better at its job.

The score behind the percent is counted in one stat of the spec's own, attack power for melee and so on, and a piece's other stats are weighed against that one. The addon does not show it: "+22 attack power" reads as what the piece has on it, which it is not.

What a character is worth with nothing on is measured with the simulator, for each spec it has a build for: the damage of that build, unbuffed, over the damage one more point adds, less the score of the build's gear. It is measured at level 60, and at 20, 30, 40 and 50 as well, see Below level 60 above. Where it is not measured, below 20, a melee's or a hunter's is taken to grow evenly with level, as their own strength and agility do. A caster's or a healer's follows their spells, which grow faster the higher the level: by the game's own numbers for each rank of the main spells, a spell with no gear behind it is at level 30 under a third of what it is at 60, not half. A tank's does not use this at all: it is told by their health.

A difference of less than half a percent of everything the character is worth is treated as none: the piece is neither an upgrade nor a downgrade.

Where two pieces for the two hands gain more together than the best change to either hand does alone, they are offered as one: a one-hander and an off-hand piece that beat your two-hander, which neither does by itself, or two weapons of a set whose bonus takes both. The pieces tried are the best few for each hand among what is in your hands, in your bags, and to be had now. The pair is listed by slot and in the journal; by location and on a route it is listed where one trip gets it, which is when one of the two is already worn or carried.

Rings and trinkets are compared with the weaker of the two worn. A two-hander is compared with both hands together. A one-hander that can go in either hand is compared with the hand it does best in; in the lists it is offered for both hands, except that the main hand's best is not offered for the off hand too. When you can dual wield, a weapon for the main hand is also tried there with the one-hander you hold there now moved to the off hand, in place of what is in it: a better sword than the one in your main hand often does most good so, rather than in place of the dagger in your off hand.

### What gear is considered

A piece is listed only if all of these hold:

1. **It is in the data.** The data keeps weapons and armor that have somewhere to send you: a quest reward, a vendor, a drop from at most three creatures or objects, a drop that many creatures of one place share, where the place is named instead, `Drop: Scarlet Monastery`, or a profession that makes it. A drop from creatures in more places than one is a world drop and is left out, because there is no one place to go for it. A piece keeps at most three sources, quests first, and one vendor for each faction.
2. **It is near your level.** It first becomes obtainable between five levels below yours and your own level. The route and the journal also look three levels ahead.
3. **Your class can equip it.**
4. **A source is open to you**: a quest for your faction and class that you have not done and are high enough level to take, that is not behind a quest only the other faction can do, and whose profession you have if it asks for one, a vendor for your faction, a creature no more than three levels above you, or an object such as a chest, which is always open.
5. **You do not already have it**, worn or in your bags or bank. A better piece in your bags or bank is advised in its own right, as above; the journal leaves it out. Another of a piece you wear is listed when the other ring, trinket or hand gains from it.
6. **It has no requirement you do not meet** other than level or a standing with a faction, which is listed and marked as above: a PvP rank, or a weapon skill you have not trained. A weapon you could train for is not listed, but its tooltip says what it would gain: see On item tooltips.

## Limits

- **Below 60 the weights are measured on the simulator set to a lower level**, which is this addon's change to it: the simulator itself plays level 60 only. A character's own stats at each level are original Classic's, and nothing below 60 has been checked against the game. Changes of gear on the simulated character came out within about 0.2% of what the weights said, against 0.6% with level 60's weights: a healer's nearest, a tank's and a Retribution paladin's furthest. A warlock's demons below 60 are a guess.
- **Hit and expertise are capped by what your gear carries**, at the rating the simulator finds they stop helping its build for your spec against a boss. Hit or expertise from talents the build does not have, or lacks, moves your own cap from that. Crit is worth the same to the last point for most: a Retribution paladin's is worth less the more there is, and a dual wielder's falls off far past what gear before raids carries. Haste and armor are worth the same to the last point.
- **The numbers are truest at level 60, unbuffed, against a boss, in a fight of about four minutes**, which is what was measured. With raid buffs and consumables a character is worth about a third more, so the same piece adds a smaller share than shown, and hit and haste are worth more than scored. For a healer it is the share of their healing in a fight of three minutes, mana counted as above. For a tank it is the share of how long they last and the threat they make, half each.
- **Scores do not count** weapon speed, a weapon's own proc, or an enchant that is a proc, as Crusader is. Where a spec's damage hangs on the speed of its weapon, as an Arms warrior's does while leveling, a slower or faster weapon can be worth more or less than its damage and stats say.
- **An effect that is no stat is scored only where it was measured.** A "Use:" effect, a chance on hit, or an "Equip:" effect that is not a stat is not in a piece's stats. For armor, rings, necks and trinkets the simulator plays, the addon has what the effect was measured to add for each damage spec at level 60, and counts it. A piece whose effect was not measured, or measured as nothing for your spec, is never called an upgrade or a downgrade, and nothing is called an upgrade over one you wear: by its stats alone the answer would be wrong as often as right. That is so of every weapon with such an effect, of every such piece for a tank or a healer, and of effects the simulator does not play. Below 60 an effect is taken to be worth as many points of your spec's stat as at 60. A resistance, a profession's skill, or attack power against one kind of creature counts for nothing and hides nothing. The effects are known by their English wording: in another language they count for nothing.
- **Some weights are rougher than others.** Each spec's weights were checked against the simulator over real changes of gear at each level measured. Where they were found to lie more than a quarter of a percent of your character from it, the addon says nothing of a piece that gains less than twice that, and writes its percents whole: an Arms warrior under level 25 hears of nothing under about 1.7%.
- **A rogue's main hand is weighed as the kind of weapon the spec uses**: a dagger for Assassination, anything else for Combat. With the other kind there the spec does less than the weapon's stats show (Combat a seventh less with a dagger of the same damage, and Assassination has no Mutilate without one), so a weapon that would leave the spec's kind is never called an upgrade for the main hand, though it may be called a downgrade. Subtlety does as well with either. The off hand is not looked at this way, though Mutilate asks for a dagger there too.
- **A set bonus you have is known to be kept only once a tooltip has shown how many pieces it takes.** A bonus you have is shown without that number, so it is learned when the bonus is shown gray: on a piece of the set seen with too few of it on. Until then, replacing a set piece costs the set's last bonus even when the set has a piece to spare.
- **A Feral druid is scored as a cat** unless you choose **Feral (Bear)** under Score as.
- **Your bank is known as it was when you last opened it**, and nothing of it before you first do, for the upgrades in it and for the second spec's line. A set's bonuses are counted on the second spec's gear, which is exact when none of that set is on you, as when it waits in the bank; with some of it on, the bonuses you already have are kept or lost together.
- **Quest rewards may be a choice.** The data does not say whether a reward is given or is one of several to pick from, so "ready to turn in" means the piece is on offer, not that it is yours.
- **Quest chains are counted, not checked.** The count comes from QuestieDB's prerequisites. A quest for the other faction is never counted, and a quest that can only be reached through one is not offered, but the quests in a chain are not checked one by one for level, and where any one of several quests opens the next, the shortest way is the one counted even if you took another.
- **Gear of unreleased content is left out** by the simulator's list of what is in the game, as of the addon's last release. A raid that opens after that is offered from the next release.
- **Crafted gear is offered by profession, not by recipe.** A piece made with a profession is offered when you have that profession, whether or not you know the recipe or have the skill for it, and to anyone else only when it binds on equip, as something to buy or have made. A quest that asks for a profession is offered in the same way to those who have it, whatever skill it asks. Where it is sold or what it costs is not known.
- **A route does not know distance.** It orders stops by level and by what they gain, not by how far apart they are.
- **Some text is English only.** The addon's own labels (the tabs and dropdowns of the panel and the journal, the names of talent trees, the notes after a quest) are English, and so are creature and object names unless QuestieDB has them in your language. Item, zone, slot, and quest names come from the client in its own language.

## Install

Download the zip from the [releases page](https://github.com/heavyc-dev/better-gear-upgrades/releases) and extract it into `World of Warcraft\_forever_\Interface\AddOns`, so that the folder there is named `BetterGearUpgrades`.

[QuestieDB](https://github.com/Questie/QuestieDB) is not required, and worth installing as well. Without it the addon uses its own copy of where gear comes from, in English and as new as the addon's last release. With it, when it is not older than the one that copy was made from, the addon reads where gear comes from out of it, so the sources are as new as your QuestieDB and creatures are named in your language. When the two differ it reads QuestieDB's items through in the background in the first moments after the game starts.

## Development

`Data.lua` is the copy of the item data that ships with the addon, read when the installed QuestieDB is older than it or does not know an item. It is built from [QuestieDB](https://github.com/Questie/QuestieDB). With QuestieDB installed in the game, rebuild it after QuestieDB updates:

```
python pipeline/build_data.py [path\to\QuestieDB_Forever.toc [path\to\db.json]]
```

`pipeline/measure_worth.py` measures what a character is worth with no gear, for `BASE` in `Weights.lua`, by running the wowsims/forever simulator; how is at the top of the file. Run it again when the simulator or the weights change.

`pipeline/measure_levels.py` measures the weights below 60 and checks each level's against real changes of gear; `pipeline/level_weights.py` writes them into `Weights.lua`, and with `--verdicts` writes every one of those changes and what the simulator found it to be to `tests/fixtures/verdicts.json`, which the tests hold the addon's verdicts to. `pipeline/effect_worth.py` measures what a "Use:" effect or a chance on hit is worth to each damage spec, for `EFFECTS` in `Weights.lua`.

`Live.lua` reads the same data from an installed QuestieDB in the game, by the same rules as the script: a change to one belongs in the other.

The tests run the addon's Lua in Lua 5.1 against a stand-in for the client, and the pipeline's scripts as far as they run without the simulator (`pip install -r tests/requirements.txt`). The Lua is linted with [luacheck](https://github.com/lunarmodules/luacheck), by `.luacheckrc`:

```
python -m unittest discover tests
```

The addon's files, in load order:

| File | What it holds |
| --- | --- |
| `Data.lua` | Generated. Items by level with their sources, the quests, creatures, and objects those name, and the gear made with a profession. |
| `Weights.lua` | What each class can equip, and the stat weights for each talent tree. |
| `Effects.lua` | Reads the "Equip:" effects and set bonuses on a tooltip that are worth a stat. |
| `Held.lua` | What is kept between sessions, and the gear you hold: worn, in bags, and in the bank as last seen. |
| `Score.lua` | Scores a piece and compares it with what is worn, or for a second spec with the best you hold. |
| `Upgrades.lua` | Finds the upgrades for each slot, groups them by location, and plans the route. |
| `Bags.lua` | The arrow on a bag slot that holds an upgrade. |
| `Tooltip.lua` | The lines on item and slot tooltips, and the events that make answers stale. |
| `Panel.lua` | The Upgrades panel. |
| `Journal.lua` | The Gear Journal. |
| `Offers.lua` | The gain written on quest rewards, loot rolls and what a merchant sells. |
| `Market.lua` | The gain written on the auction house's browse list and a profession's recipes. |

## License

GPL-3.0-or-later, see `LICENSE`.

- `Data.lua` is derived from QuestieDB, which the Questie team offers under GPLv3 terms; see QuestieDB's `LICENSE.md` for the status of its historic contributions. Its list of gear made with a profession is from the item database of wowsims/forever, under the MIT license.
- The stat weights in `Weights.lua` are measured with wowsims/forever under the MIT license; its notice is in that file.
