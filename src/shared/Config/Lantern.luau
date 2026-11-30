--!strict
-- Lumi's Lantern (GDD 3.1) [v3]: "Lose to a story boss twice and Lumi lends you a lantern for the
-- next try." After WipesNeeded party wipes in a row on the same story boss or mini-boss (records
-- with `lantern = true` in Config/Enemies), the next attempt gives every party member more max
-- Health and Damage, shown as a lantern icon on the HUD and one Lumi bubble. Resets on a win.
-- Never in Prism Climb (leaderboard fairness). Tracked per player in world.lanternWipes.
-- Logic/Lantern holds the rules. Zero requires.

local Lantern = {
	WipesNeeded = 2,
	HealthMult = 1.25, -- +25% max Health
	DamageMult = 1.15, -- +15% Damage
	NeverInClimb = true,
	Icon = "IconLantern", -- Assets/AssetIds.Images key
	LumiLine = "Take my lantern. You can do it!", -- <= 12 words (Config/Lumi.MaxWords)
	-- The prologue boss keeps its own invisible assist (Enemies.crackshell.Assist), not the Lantern.
	Excluded = { crackshell = true },
}

return Lantern
