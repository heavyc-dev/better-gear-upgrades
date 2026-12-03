package druid

import (
	"github.com/wowsims/forever/sim/core"
	"github.com/wowsims/forever/sim/core/spelldata"
)

// Not the simulator's own: Better Gear Upgrades adds this to wowsims/forever (MIT, its notice is in
// Weights.lua) to measure a Restoration druid, see pipeline/measure_worth.py --patch. Healing Touch,
// Rejuvenation and Regrowth, every rank, from the game's own spell data, written the way the
// simulator's priest heals are. A heal over time's ticks crit where the game's row for the spell
// says a periodic effect of it can, as the simulator's damage over time does.

func (druid *Druid) RegisterHealingSpells() {
	spellData.HealingTouch.Each(druid.registerHealingTouch)
	spellData.Rejuvenation.Each(druid.registerRejuvenation)
	spellData.Regrowth.Each(druid.registerRegrowth)
}

// How a tick of a heal over time lands: with a roll to crit only where the spell's row allows one.
func tickOutcome(rank *spelldata.Spell, dot *core.Dot) core.OutcomeApplier {
	if rank.PeriodicCanCrit() {
		return dot.Spell.OutcomeTickHealingCrit
	}
	return dot.OutcomeTick
}

func (druid *Druid) healTarget(target *core.Unit) *core.Unit {
	if target == nil || target.Type == core.EnemyUnit {
		return &druid.Unit
	}
	return target
}

// The share of its +healing coefficient a heal rank keeps, as the priest's.
func (druid *Druid) downrankMultiplier(rank *spelldata.Spell) float64 {
	if rank.MaxLevel == 0 {
		return 1
	}
	return min(max(float64(32+int32(rank.MaxLevel)-druid.Level)/20, 0.1), 1)
}

func (druid *Druid) registerHealingTouch(_ int32, rank *spelldata.Spell) {
	heal := rank.HealEffect()
	config := spelldata.SpellConfig(&druid.Unit, rank, spelldata.Magic(core.ProcMaskSpellHealing))
	config.BonusCoefficient *= druid.downrankMultiplier(rank)
	config.ApplyEffects = func(sim *core.Simulation, target *core.Unit, spell *core.Spell) {
		spell.CalcAndDealHealing(sim, druid.healTarget(target), heal.Average(), spell.OutcomeHealingCrit)
	}
	druid.RegisterSpell(config)
}

func (druid *Druid) registerRejuvenation(_ int32, rank *spelldata.Spell) {
	tick := rank.PeriodicEffect()
	config := spelldata.SpellConfig(&druid.Unit, rank, spelldata.Magic(core.ProcMaskSpellHealing))
	config.Hot = spelldata.DotConfig(rank, tick, spelldata.RankLabel(rank, &druid.Unit))
	config.Hot.BonusCoefficient *= druid.downrankMultiplier(rank)
	config.Hot.OnTick = func(sim *core.Simulation, target *core.Unit, dot *core.Dot) {
		dot.Spell.CalcAndDealPeriodicHealing(sim, target, tick.Average(), tickOutcome(rank, dot))
	}
	config.ApplyEffects = func(sim *core.Simulation, target *core.Unit, spell *core.Spell) {
		spell.Hot(druid.healTarget(target)).Apply(sim)
	}
	druid.RegisterSpell(config)
}

func (druid *Druid) registerRegrowth(_ int32, rank *spelldata.Spell) {
	heal, tick := rank.HealEffect(), rank.PeriodicEffect()
	config := spelldata.SpellConfig(&druid.Unit, rank, spelldata.Magic(core.ProcMaskSpellHealing))
	config.BonusCoefficient = heal.Coeff() * druid.downrankMultiplier(rank)
	config.Hot = spelldata.DotConfig(rank, tick, spelldata.RankLabel(rank, &druid.Unit))
	config.Hot.BonusCoefficient *= druid.downrankMultiplier(rank)
	config.Hot.OnTick = func(sim *core.Simulation, target *core.Unit, dot *core.Dot) {
		dot.Spell.CalcAndDealPeriodicHealing(sim, target, tick.Average(), tickOutcome(rank, dot))
	}
	config.ApplyEffects = func(sim *core.Simulation, target *core.Unit, spell *core.Spell) {
		target = druid.healTarget(target)
		spell.CalcAndDealHealing(sim, target, heal.Average(), spell.OutcomeHealingCrit)
		spell.Hot(target).Apply(sim)
	}
	druid.RegisterSpell(config)
}
