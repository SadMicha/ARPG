--!strict
-- Place ids. 0 = "lives in this place" (the MVP is one place: the hub stub sits next to the
-- prologue). Set HubPlaceId when the hub becomes its own place; teleports then go there, except
-- in Studio, where TeleportService does not work. Zero requires.
--
-- The prologue place must run with Max Players = 1 (Game Settings > Places): its doors, portal,
-- lighting and slow motion are shared world state driven by one player. ZoneService warns at boot
-- when Players.MaxPlayers is higher.

local Places = {
	HubPlaceId = 0,
	PrologueMaxPlayers = 1,
}

return Places
