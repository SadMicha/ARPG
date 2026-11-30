--!strict
-- Lumen Square, the hub (04 §2, 05 §4.5, 07 §3.3). One round plaza, 6 stations around the edge like
-- a clock face, the broken Prism over the Show-off Stage in the middle, Lumi at the Map. Same
-- coordinates in the Hub place and the Dev place (it replaces the MVP Zones.HubStub there).
-- Zero requires; points are { x, z } on the Y = 0 floor.
--
-- Station interaction range is AntiCheat.StationRange (server check, 06 §20.2). A station is "lit"
-- when ClientState/ProgressionService.isUnlocked(station.unlock) is true; otherwise it is dim with a
-- padlock and "Lv N". At first arrival exactly Board, Forge and Shop are dim (04 §2.2).

local Hub = {
	id = "hub", -- ZoneService.getPlayerRoom value in the hub (combat off)
	name = "Lumen Square",
	center = { 400, 0 },
	plazaRadius = 52, -- <= 15 s walk from spawn to any station (04 §2.1)
	bounds = { 400, 0, 124, 124 }, -- RoomBounds box { cx, cz, sizeX, sizeZ }
	spawn = { 400, -26 }, -- next to the Map (04 §2.3: you come back next to the Map)
	spawnFacing = { 0, -1 }, -- face the Map
	music = "LumenSquare",
	lighting = "LumenSquare",

	Prism = { pos = { 400, 0 }, height = 26, glowPerBiome = 0.35 }, -- brightens per biome boss beaten
	-- Show-off Stage (07 §3.3) [v3]: standing on it shows your card to everyone (StateEvent ShowoffCard);
	-- behaviour numbers in Config/Social.Showoff.
	Stage = { pos = { 400, 0 }, radius = 9, height = 1.2 },
	Lumi = { pos = { 391, -42 }, talkRadius = 12 },

	StationOrder = { "map", "hero", "stash", "board", "forge", "shop" }, -- Protocol.StationId values
	Stations = {
		map = {
			id = "map",
			name = "Map",
			pos = { 400, -42 }, -- 12 o'clock
			unlock = "map", -- Progression ladder id
			keeper = "Lumi",
			color = "#2A9D8F",
		},
		hero = {
			id = "hero",
			name = "Hero",
			pos = { 437, -21 }, -- 2 o'clock
			unlock = "heroStation",
			keeper = "a friendly tailor",
			color = "#3DF2FF",
		},
		stash = {
			id = "stash",
			name = "Stash",
			pos = { 437, 21 }, -- 4 o'clock
			unlock = "stash",
			keeper = "a sleepy treasure cat",
			color = "#E8B84A",
		},
		board = {
			id = "board",
			name = "Board",
			pos = { 400, 42 }, -- 6 o'clock
			unlock = "party", -- L7; the Daily Goals tab appears with "dailyGoals" (L10)
			keeper = "a busy postman bird",
			color = "#F2A28A",
		},
		forge = {
			id = "forge",
			name = "Forge",
			pos = { 363, 21 }, -- 8 o'clock
			unlock = "forge",
			keeper = "a smith",
			color = "#FF9A1F",
		},
		shop = {
			id = "shop",
			name = "Shop",
			pos = { 363, -21 }, -- 10 o'clock
			unlock = "shop",
			keeper = "a tailor",
			color = "#B69CFF",
			placeholder = false, -- [v3] the Shop is live (Config/Shop)
		},
	},
	FirstArrivalDim = { "board", "forge", "shop" },

	-- HUD "Adventure!" button (05 §4.5): runs to the Map; a second press (or arrival) opens it.
	Adventure = { arriveRadius = 8 },
	BeamSeconds = 6, -- sky beam + bouncing arrow on a station unlock (one per level)
}

return Hub
