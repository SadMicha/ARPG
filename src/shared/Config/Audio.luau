--!strict
-- Mix and music rules (06 §11-§13). Sound ids live in Assets/AssetIds (0 = not uploaded yet;
-- AudioController skips those). Zero requires.

local Audio = {
	Groups = {
		Music = 0.5,
		SFX = 0.8,
		Danger = 0.9,
		UI = 0.6,
		Ambience = 0.3,
	},
	DangerDucksMusic = 0.3, -- Music −30% during boss wind-ups
	Rolloff = { maxDistance = 80 }, -- InverseTapered
	Priority = { "Danger", "LootRare", "OwnSkill", "Hit", "AllySkill", "Ambience" },

	Music = {
		fightStemEnemies = 5, -- Fight stem fades in when >= 5 enemies are aggroed
		fadeIn = 0.8,
		fadeOutAfterClear = 4,
	},
	BarkCooldown = 8,
	PitchVariants = 3,
}

return Audio
