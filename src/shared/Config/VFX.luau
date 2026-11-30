--!strict
-- VFX language and timings (06 §7; 01 §7). Colors come from Config/Palette. Zero requires.

local VFX = {
	HitFlashSeconds = 0.08, -- color/material swap on the pooled model, never a Highlight
	HitStopSeconds = 0.04, -- crits and Super hits, local only
	DeathBurst = { shardsMin = 6, shardsMax = 12, seconds = 0.6 },
	AllyOpacity = 0.4,
	Telegraph = {
		fillAlpha = 0.35,
		edgeAlpha = 1,
		heightAboveFloor = 0.05,
		minSize = 4,
	},
	LootBeamHeight = { 0, 6, 12, 200 }, -- per rarity; Legendary reaches the screen top
	LegendarySlowMo = 0.3,
	Pop = { seconds = 0.4, bounce = 1 },
	BatterySaver = {
		particleMult = 0.5,
		bloom = false,
		sunRays = false,
		-- Auto-detect (06 §5.3): average FPS below fpsLow over sampleSeconds turns it on.
		sampleSeconds = 60,
		fpsLow = 28,
	},
	-- Drop order when over the particle budget; telegraphs are never dropped.
	DropOrder = { "allySkills", "enemyDeaths", "lootBeams", "ownSkills" },
	PerfectDodgeFlash = 0.15,
	DoorSlideSeconds = 0.6, -- client-side door slab slide (the server snaps to the end state)
}

return VFX
