--!strict
-- Settings panel and the replay "Leave" button (05 §7).
--
--   * A gear button next to the Bag opens a small panel. Each row is one big button that cycles
--     through its choices (kid-friendly: no sliders). A change applies locally at once and is
--     sent as Intent SetSetting through ClientState.setSetting; the server validates and saves.
--   * [v2] In any Glimmerwood run (ClientState.zone() ~= nil) a "Leave" button invokes Request
--     ReturnToHub: you keep all loot and XP, the run goes on for the others (04 §7.1).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local Protocol = require(Shared.Net.Protocol)
local Remotes = require(Shared.Net.Remotes)
local ClientState = require(Shared.Net.ClientState)
local UI = require(Shared.Config.UI)
local Trove = require(Shared.Util.Trove)

local UIFolder = script.Parent.Parent:WaitForChild("UI")
local Theme = require(UIFolder.Theme)
local Widgets = require(UIFolder.Widgets)
local Scale = require(UIFolder.Scale)

-- Layout (phone points; UIScale adapts them).
local EDGE = 16
local GEAR = 56
local BAG_SIZE = 72 -- the HUD Bag button sits in the top-right corner; the gear goes left of it
local ROW_W = 300
local ROW_H = 56
local ROW_GAP = 8

type Row = {
	key: string,
	label: string,
	choices: { any },
	text: (any) -> string,
}

local function percent(v: any): string
	return string.format("%d%%", math.floor((tonumber(v) or 0) * 100 + 0.5))
end

local function onOff(v: any): string
	return if v then "On" else "Off"
end

local ROWS: { Row } = {
	{
		key = "shake",
		label = "Shake",
		choices = { "full", "low", "off" },
		text = function(v)
			return if v == "full" then "Full" elseif v == "low" then "Low" else "Off"
		end,
	},
	{
		key = "numbers",
		label = "Numbers",
		choices = { "mine", "all", "off" },
		text = function(v)
			return if v == "all" then "All" elseif v == "mine" then "Mine" else "Off"
		end,
	},
	{ key = "slowMotion", label = "Slow-mo", choices = { true, false }, text = onOff },
	{ key = "batterySaver", label = "Battery Saver", choices = { false, true }, text = onOff },
	{ key = "music", label = "Music", choices = UI.Settings.volumeSteps, text = percent },
	{ key = "sfx", label = "Sounds", choices = UI.Settings.volumeSteps, text = percent },
	{ key = "ui", label = "Menu sounds", choices = UI.Settings.volumeSteps, text = percent },
	{ key = "uiScale", label = "Text size", choices = UI.Settings.uiScaleSteps, text = percent },
}

local SettingsController = {}

local registry: Types.Registry
local trove = Trove.new()
local panel: Frame
local leaveToy: Widgets.ToyButton
local rowButtons: { [string]: Widgets.ToyButton } = {}
local leaving = false

local function controller(name: string): any
	return registry and registry.Controllers[name]
end

local function current(key: string): any
	local p = ClientState.get()
	local value = if p then (p.settings :: any)[key] else nil
	if value == nil and key == "uiScale" then
		return 1
	end
	return value
end

-- Pushes settings that need a call (others are read live by their controllers).
local function applyLocal(key: string, value: any)
	if key == "music" or key == "sfx" or key == "ui" then
		local Audio = controller("AudioController")
		local p = ClientState.get()
		if Audio and Audio.setVolumes and p then
			Audio.setVolumes(p.settings.music, p.settings.sfx, p.settings.ui)
		end
	elseif key == "batterySaver" then
		local VFX = controller("VFXController")
		if VFX and VFX.setBatterySaver then
			VFX.setBatterySaver(value == true)
		end
	elseif key == "uiScale" then
		Scale.setUserScale(tonumber(value) or 1)
	end
end

local function refreshRows()
	for _, row in ROWS do
		local toy = rowButtons[row.key]
		if toy then
			toy.setText(row.label .. ": " .. row.text(current(row.key)))
		end
	end
end

-- Next choice after the current value (numbers match the nearest step).
local function nextChoice(row: Row): any
	local value = current(row.key)
	local index = table.find(row.choices, value)
	if index == nil and type(value) == "number" then
		local best = math.huge
		for i, c in row.choices do
			local d = math.abs((c :: number) - value)
			if d < best then
				best, index = d, i
			end
		end
	end
	return row.choices[((index or 0) % #row.choices) + 1]
end

local function buildPanel(canvas: Frame)
	local height = #ROWS * (ROW_H + ROW_GAP) + 70
	panel = Widgets.panel(
		canvas,
		"Settings",
		UDim2.fromOffset(ROW_W + 32, height),
		UDim2.new(1, -EDGE - ROW_W - 32, 0, EDGE + GEAR + 12)
	)
	panel.Visible = false
	Widgets.label(panel, "Title", "Settings", 28, UDim2.new(1, 0, 0, 44), UDim2.fromOffset(0, 6))
	for i, row in ROWS do
		local toy = Widgets.toyButton(
			panel,
			"Row_" .. row.key,
			UDim2.fromOffset(ROW_W, ROW_H),
			UDim2.fromOffset(16, 54 + (i - 1) * (ROW_H + ROW_GAP)),
			Theme.Parchment,
			row.label,
			22
		)
		toy.label.TextColor3 = Theme.TextOnParchment
		rowButtons[row.key] = toy
		trove:Connect(toy.button.Activated, function()
			local value = nextChoice(row)
			ClientState.setSetting(row.key, value)
			applyLocal(row.key, value)
			refreshRows()
		end)
	end
end

local function buildGear(canvas: Frame)
	local gear = Widgets.toyButton(
		canvas,
		"SettingsGear",
		UDim2.fromOffset(GEAR, GEAR),
		UDim2.new(1, -EDGE - BAG_SIZE - 12 - GEAR, 0, EDGE + 8),
		Theme.Parchment,
		"⚙️",
		30,
		true
	)
	trove:Connect(gear.button.Activated, function()
		panel.Visible = not panel.Visible
		if panel.Visible then
			refreshRows()
			Widgets.pop(panel, 0.1)
		end
	end)
end

local function buildLeave(canvas: Frame)
	leaveToy = Widgets.toyButton(
		canvas,
		"Leave",
		UDim2.fromOffset(150, ROW_H),
		UDim2.new(0, EDGE, 1, -EDGE - ROW_H - 4),
		Theme.Parchment,
		"Leave",
		24
	)
	leaveToy.label.TextColor3 = Theme.TextOnParchment
	leaveToy.button.Visible = false
	local function leave()
		if leaving then
			return
		end
		leaving = true
		local HUD = controller("HUDController")
		if HUD and HUD.setTravelRetry then
			HUD.setTravelRetry(leave) -- TravelFailed "Try again" re-sends this
		end
		task.spawn(function()
			local ok, result = pcall(function()
				return Remotes.wait().Request:InvokeServer(Protocol.RequestKind.ReturnToHub, nil)
			end)
			leaving = false
			if not ok or type(result) ~= "table" or not result.ok then
				local err = if ok and type(result) == "table" then result.err else nil
				if HUD and HUD.toast then
					HUD.toast((UI.Errors :: any)[err] or UI.Toasts.teleportFail)
				end
			end
		end)
	end
	trove:Connect(leaveToy.button.Activated, leave)
end

-- The Leave button belongs to runs only (never the hub or the prologue).
local function refreshLeave()
	leaveToy.button.Visible = ClientState.zone() ~= nil and not ClientState.inHub()
end

local function syncFromProfile()
	Scale.setUserScale(tonumber(current("uiScale")) or 1)
	refreshRows()
end

function SettingsController.Init(reg: Types.Registry)
	registry = reg
	local gui, canvas, stopScale = Widgets.screenGui("Settings", 12)
	trove:Add(stopScale)
	trove:Add(gui)
	buildPanel(canvas)
	buildGear(canvas)
	buildLeave(canvas)
end

function SettingsController.Start()
	trove:Add(ClientState.onChanged(function(what: string)
		if what == "profile" then
			syncFromProfile()
		elseif what == "room" or what == "zone" then
			refreshLeave()
		end
	end))
	if ClientState.get() then
		syncFromProfile()
	end
	refreshLeave()
end

function SettingsController.Destroy()
	trove:Clean()
end

return SettingsController
