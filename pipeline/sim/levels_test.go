package bgu

import (
	"fmt"

	"github.com/wowsims/forever/sim/core/spelldata"
	_ "github.com/wowsims/forever/sim/druid"
	_ "github.com/wowsims/forever/sim/mage"
	_ "github.com/wowsims/forever/sim/paladin"
	_ "github.com/wowsims/forever/sim/priest"
	_ "github.com/wowsims/forever/sim/shaman"
	_ "github.com/wowsims/forever/sim/warlock"
	"testing"
)

// Local, for Better Gear Upgrades: how strong a spec's main spell is at the level each rank is learned.
func TestBGULevels(t *testing.T) {
	spells := map[string][]int32{
		"Frostbolt":     {116, 205, 837, 7322, 8406, 8407, 8408, 10179, 10180, 10181, 25304},
		"Fireball":      {133, 143, 145, 3140, 8400, 8401, 8402, 10148, 10149, 10150, 10151, 25306},
		"ShadowBolt":    {686, 695, 705, 1088, 1106, 7641, 11659, 11660, 11661, 25307},
		"Wrath":         {5176, 5177, 5178, 5179, 5180, 6780, 8905, 9912},
		"Starfire":      {2912, 8949, 8950, 8951, 9875, 9876, 25298},
		"LightningBolt": {403, 529, 548, 915, 943, 6041, 10391, 10392, 15207, 15208},
		"MindBlast":     {8092, 8102, 8103, 8104, 8105, 8106, 10945, 10946, 10947},
		"Smite":         {585, 591, 598, 984, 1004, 6060, 10933, 10934},
		"HealingTouch":  {5185, 5186, 5187, 5188, 5189, 6778, 8903, 9758, 9888, 9889, 25297},
		"HealingWave":   {331, 332, 547, 913, 939, 959, 8005, 10395, 10396, 25357},
		"LesserHeal":    {2050, 2052, 2053},
		"Heal":          {2054, 2055, 6063, 6064},
		"GreaterHeal":   {2060, 10963, 10964, 10965, 25314},
		"FlashHeal":     {2061, 9472, 9473, 9474, 10915, 10916, 10917},
		"HolyLight":     {635, 639, 647, 1026, 1042, 3472, 10328, 10329, 25292},
		"FlashOfLight":  {19750, 19939, 19940, 19941, 19942, 19943},
	}
	for name, ids := range spells {
		for _, id := range ids {
			s := spelldata.Find(id)
			if s == spelldata.Nil || s == nil {
				continue
			}
			e := s.DamageEffect()
			if e == nil || e.Average() == 0 {
				e = s.HealEffect()
			}
			if e == nil {
				continue
			}
			fmt.Printf("BGU %s %d level=%d base=%.1f coeff=%.4f cast=%d\n", name, id, s.SpellLevel, e.AverageAt(int32(s.SpellLevel)), e.Coeff(), s.CastTimeMs)
		}
	}
}
