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
	-- Music tracks (06 §11): AudioController.playMusic(trackKey). Each entry names AssetIds.Music
	-- keys; fight = nil means one stem only. Ids are 0 until uploaded: the controller skips them.
	Tracks = {
		SunfallCove = { explore = "SunfallCoveExplore", fight = "SunfallCoveFight" },
		LumenSquare = { explore = "LumenSquareExplore" }, -- no Fight stem in the hub
		Glimmerwood = { explore = "GlimmerwoodExplore", fight = "GlimmerwoodFight" },
		Boss = { explore = "BossTheme" }, -- shared boss theme (bosses and mini-bosses)
		-- [v3] the 5th launch track (B3): steel drum + slide guitar, 124 BPM (06 §11)
		Coralcrest = { explore = "CoralcrestExplore", fight = "CoralcrestFight" },
	},
	-- [v3] Prism Climb plays the floor's biome track (Climb.Biomes), the boss theme on the Keeper.
	BarkCooldown = 8,
	PitchVariants = 3,
}

return Audio
