--!strict
-- Daily Goals (04 §6): 3 small goals a day for bonus loot, unlocked at L10 on the Board.
-- Refresh at 00:00 UTC. Unfinished goals wait up to BankDays days (max MaxWaiting goals), shown as
-- "3 new", never with a timer. No rerolls, no friend goals, nothing sold. Logic/DailyGoals does the
-- day math and banking; the pick for a day is seeded by (userId, day) so it is stable on rejoin.
-- Goal text is the counter shown on the Board. Zero requires.

local Daily = {
	UnlockId = "dailyGoals", -- Progression ladder id (L10)
	GoalsPerDay = 3,
	BankDays = 3,
	MaxWaiting = 9,
	SecondsPerDay = 86400, -- UTC days: day number = floor(os.time() / SecondsPerDay)

	-- key = Protocol.DailyKey counter reported by gameplay services.
	Goals = {
		bosses = { id = "bosses", text = "Beat 2 bosses or mini-bosses", key = "bossKill", target = 2 },
		swarmers = { id = "swarmers", text = "Defeat 60 Swarmers", key = "swarmerKill", target = 60 },
		chests = { id = "chests", text = "Open 3 chests", key = "chestOpened", target = 3 },
		bonus = { id = "bonus", text = "Clear a Bonus room", key = "bonusCleared", target = 1 },
		forge = { id = "forge", text = "Upgrade an item at the Forge", key = "forgeUpgrade", target = 1 },
		elites = { id = "elites", text = "Defeat 5 Elites", key = "eliteKill", target = 5 },
	},
	-- Pick order pool (a day never repeats a goal). All fit one 30-minute session.
	Pool = { "bosses", "swarmers", "chests", "bonus", "forge", "elites" },

	-- Each goal: Gold + a guaranteed Magic item at the hero's zone level. All 3 of one day: a bonus
	-- chest with a guaranteed Rare.
	Reward = { goldBase = 40, goldPerLevel = 8, itemRarity = 2 },
	BonusChest = { itemRarity = 3, items = 2, gold = "big" }, -- Config/Loot.Gold key
}

return Daily
