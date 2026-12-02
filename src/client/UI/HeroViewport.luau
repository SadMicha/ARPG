--!strict
-- A slowly turning hero in a ViewportFrame (Hero screen, 05 §5.2). Clones
-- ReplicatedStorage.HeroModels.<Name> (HeroRigService) and renders only while shown: the clone is
-- parented to the viewport on show() and removed on hide() (05 §9). Reduced Motion stops the turn.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Heroes = require(Shared.Config.Heroes)
local Shop = require(Shared.Config.Shop)
local Color = require(Shared.Util.Color)

local Widgets = require(script.Parent.Widgets)

local SPIN_SPEED = 0.4 -- rad/s
-- Placeholder skins recolor the outfit parts of the rig (no skin meshes exist yet).
local SKIN_PARTS = { Torso = true, HumanoidRootPart = true }

local HeroViewport = {}

export type View = {
	frame: ViewportFrame,
	show: (heroId: string, skinId: string?) -> boolean, -- false when the template is not there (yet)
	hide: () -> (),
	step: (dt: number) -> (),
	destroy: () -> (),
}

local function templateFor(heroId: string): Model?
	local folder = ReplicatedStorage:FindFirstChild("HeroModels")
	if folder == nil then
		return nil
	end
	local def = (Heroes :: any)[heroId]
	local found = folder:FindFirstChild(heroId) or (def and folder:FindFirstChild(def.name))
	return if found and found:IsA("Model") then found else nil
end

-- [v3] The equipped skin for a hero (cosmetics.equipped["skin:<hero>"]), or nil.
function HeroViewport.skinFor(cosmetics: any, heroId: string): string?
	local equipped = type(cosmetics) == "table" and cosmetics.equipped
	local id = type(equipped) == "table" and equipped["skin:" .. heroId]
	return if type(id) == "string" and id ~= "" then id else nil
end

local function recolor(model: Model, originals: { [BasePart]: Color3 }, skinId: string?)
	local def = skinId and (Shop.Cosmetics :: any)[skinId]
	local hex = def and def.colorHex
	local tint = if type(hex) == "string" then Color.fromHex(hex) else nil
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and SKIN_PARTS[d.Name] then
			local original = originals[d] or d.Color
			originals[d] = original
			d.Color = tint or original
		end
	end
end

function HeroViewport.new(parent: Instance, size: UDim2, position: UDim2): View
	local frame = Instance.new("ViewportFrame")
	frame.Name = "HeroViewport"
	frame.BackgroundTransparency = 1
	frame.Size = size
	frame.Position = position
	frame.Ambient = Color3.fromRGB(200, 200, 210)
	frame.LightColor = Color3.fromRGB(255, 244, 230)
	frame.Parent = parent
	local camera = Instance.new("Camera")
	camera.FieldOfView = 40
	camera.Parent = frame
	frame.CurrentCamera = camera

	local models: { [string]: Model } = {} -- one clone per hero, kept while the screen exists
	local originals: { [BasePart]: Color3 } = {}
	local current: Model? = nil
	local height = 0
	local angle = 0

	local function hide()
		if current then
			current.Parent = nil
			current = nil
		end
	end

	local function show(heroId: string, skinId: string?): boolean
		local model: Model? = models[heroId]
		if model == nil then
			local template = templateFor(heroId)
			if template == nil then
				hide()
				return false
			end
			local clone = template:Clone()
			for _, d in clone:GetDescendants() do
				if d:IsA("Script") or d:IsA("LocalScript") then
					d:Destroy()
				end
			end
			models[heroId] = clone
			model = clone
		end
		if current ~= model then
			hide()
		end
		local m = model :: Model
		recolor(m, originals, skinId)
		local _, box = m:GetBoundingBox()
		height = box.Y
		m:PivotTo(CFrame.new(0, height / 2, 0) * CFrame.Angles(0, angle, 0))
		m.Parent = frame
		current = m
		local dist = math.max(box.Y, box.X) * 1.6 + 2
		camera.CFrame = CFrame.lookAt(Vector3.new(0, box.Y * 0.55, -dist), Vector3.new(0, box.Y * 0.5, 0))
		return true
	end

	local function step(dt: number)
		local m = current
		if m == nil or Widgets.isReducedMotion() then
			return
		end
		angle = (angle + dt * SPIN_SPEED) % (2 * math.pi)
		m:PivotTo(CFrame.new(0, height / 2, 0) * CFrame.Angles(0, angle, 0))
	end

	local function destroy()
		hide()
		for _, m in models do
			m:Destroy()
		end
		table.clear(models)
		table.clear(originals)
		frame:Destroy()
	end

	return { frame = frame, show = show, hide = hide, step = step, destroy = destroy }
end

return HeroViewport
