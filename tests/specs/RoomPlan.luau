--!strict
local RoomPlan = require("../../src/shared/Logic/RoomPlan")
local Rng = require("../../src/shared/Logic/Rng")
local Glimmerwood = require("../../src/shared/Config/Glimmerwood")
local Enemies = require("../../src/shared/Config/Enemies")
local Places = require("../../src/shared/Config/Places")
local SnapshotCodec = require("../../src/shared/Logic/SnapshotCodec")

local function makePlan(seed: number, zoneId: string, partySize: number?, originX: number?): RoomPlan.Plan
	return RoomPlan.plan(Rng.new(seed), Glimmerwood, Enemies, zoneId, {
		seed = seed,
		level = 10,
		partySize = partySize or 1,
		originX = originX or Places.RunOrigin[1],
		originZ = Places.RunOrigin[2],
		enemiesPerExtra = Enemies.PartyEnemiesPerExtra,
	})
end

local function total(room: RoomPlan.Room): number
	local n = 0
	for _, p in room.packs do
		n += p.count
	end
	return n
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local run = Glimmerwood.Run

	describe("RoomPlan", function()
		it("emits trail dots every `spacing` studs, ends included", function()
			local pts = RoomPlan.trail({ { 0, 0 }, { 0, -10 } }, 4)
			expect(pts).toEqual({ 0, 0, 0, -4, 0, -8, 0, -10 })
			local corner = RoomPlan.trail({ { 0, 0 }, { 3, 0 }, { 3, -3 } }, 4)
			expect(corner[3]).toBeCloseTo(3)
			expect(corner[4]).toBeCloseTo(-1)
		end)

		it("is deterministic for a seed", function()
			local a, b = makePlan(77, "gw2"), makePlan(77, "gw2")
			expect(a).toEqual(b)
			local differs = false
			for seed = 1, 20 do
				local c = makePlan(seed, "gw2")
				if
					#c.rooms ~= #a.rooms
					or c.rooms[1].layoutId ~= a.rooms[1].layoutId
					or c.rooms[1].mirror ~= a.rooms[1].mirror
				then
					differs = true
				end
			end
			expect(differs).toBe(true)
		end)

		it("follows Fight, Fight, [Bonus], Elite, Arena with linked, non-overlapping rooms", function()
			local sawBonus, sawNoBonus, sawMirror = false, false, false
			for seed = 1, 60 do
				for _, zoneId in Glimmerwood.ZoneOrder do
					local plan = makePlan(seed, zoneId)
					local kinds: { string } = {}
					for i, room in plan.rooms do
						table.insert(kinds, room.kind)
						expect(room.index).toBe(i)
						expect(room.id).toBe(run.roomIds[i])
						sawMirror = sawMirror or room.mirror
						-- the trail starts at the entrance; fight/bonus trails end at the exit
						expect(room.trail[1]).toBeCloseTo(room.entranceX)
						expect(room.trail[2]).toBeCloseTo(room.entranceZ)
						if room.kind ~= "arena" then
							expect(room.trail[#room.trail - 1]).toBeCloseTo(room.exitX)
							expect(room.trail[#room.trail]).toBeCloseTo(room.exitZ)
						end
						for k = 3, #room.trail, 2 do
							local d = math.sqrt(
								(room.trail[k] - room.trail[k - 2]) ^ 2 + (room.trail[k + 1] - room.trail[k - 1]) ^ 2
							)
							expect(d).toBeLessThanOrEqual(run.trailSpacing + 1e-6)
						end
						-- packs stand on the floor
						for _, p in room.packs do
							expect(math.abs(p.x - room.cx)).toBeLessThanOrEqual(room.sizeX / 2)
							expect(math.abs(p.z - room.cz)).toBeLessThanOrEqual(room.sizeZ / 2)
							expect((Enemies :: any)[p.enemy] ~= nil).toBe(true)
						end
						expect(math.abs(room.cx) + room.sizeX / 2).toBeLessThan(SnapshotCodec.MAX_COORD)
						expect(math.abs(room.cz) + room.sizeZ / 2).toBeLessThan(SnapshotCodec.MAX_COORD)
						local nextRoom = plan.rooms[i + 1]
						if nextRoom then
							expect(nextRoom.entranceX).toBeCloseTo(room.exitX)
							local gap = (room.cz - room.sizeZ / 2) - (nextRoom.cz + nextRoom.sizeZ / 2)
							expect(gap).toBeCloseTo(run.corridorLength)
						end
					end
					local joined = table.concat(kinds, ",")
					if joined == "fight,fight,bonus,elite,arena" then
						sawBonus = true
					elseif joined == "fight,fight,elite,arena" then
						sawNoBonus = true
					else
						error("unexpected room order " .. joined)
					end
					local arena = plan.rooms[#plan.rooms]
					expect(arena.packs[1].enemy).toBe((Glimmerwood.Zones :: any)[zoneId].boss)
				end
			end
			expect(sawBonus and sawNoBonus and sawMirror).toBe(true)
		end)

		it("puts 15-25 enemies in a solo fight room and more for a party", function()
			for seed = 1, 80 do
				for _, zoneId in Glimmerwood.ZoneOrder do
					local solo = makePlan(seed, zoneId, 1)
					local party = makePlan(seed, zoneId, 4)
					for i, room in solo.rooms do
						if room.kind == "fight" then
							local n = total(room)
							expect(n).toBeGreaterThanOrEqual(run.fightRoomEnemies[1])
							expect(n).toBeLessThanOrEqual(run.fightRoomEnemies[2])
							expect(total(party.rooms[i]) > n).toBe(true)
							expect(room.waves >= run.wavesPerFightRoom[1] and room.waves <= run.wavesPerFightRoom[2]).toBe(
								true
							)
						end
					end
				end
			end
		end)

		it("mirrors a layout around the room centre", function()
			for seed = 1, 40 do
				local plan = makePlan(seed, "gw1")
				for _, room in plan.rooms do
					if room.kind == "fight" or room.kind == "elite" then
						local layout
						for _, l in Glimmerwood.Layouts do
							if l.id == room.layoutId then
								layout = l
							end
						end
						local expected = if room.mirror then -layout.entrance[1] else layout.entrance[1]
						expect(room.entranceX - room.cx).toBeCloseTo(expected)
					end
				end
			end
		end)

		it("gives the Elite room 1-2 Elites with a modifier their archetype allows", function()
			for seed = 1, 60 do
				local plan = makePlan(seed, "gw3")
				for _, room in plan.rooms do
					if room.kind == "elite" then
						local elites = 0
						for _, p in room.packs do
							if p.elite then
								elites += 1
								local mod = Enemies.Elite.Modifiers[p.modifier :: number] :: any
								expect(mod ~= nil).toBe(true)
								if mod.archetypes then
									expect(table.find(mod.archetypes, (Enemies :: any)[p.enemy].archetype) ~= nil).toBe(
										true
									)
								end
							end
						end
						expect(elites >= run.eliteCount[1] and elites <= run.eliteCount[2]).toBe(true)
					end
				end
			end
		end)

		it("fits every Dev run slot inside the world", function()
			local lastSlot = Places.Dev.RunSlotOriginX + (Places.Dev.RunSlots - 1) * Places.Dev.RunSlotSpacing
			for seed = 1, 20 do
				local plan = makePlan(seed, "gw3", 4, lastSlot)
				for _, room in plan.rooms do
					expect(math.abs(room.cx) + room.sizeX / 2).toBeLessThan(SnapshotCodec.MAX_COORD)
				end
			end
		end)
	end)
end
