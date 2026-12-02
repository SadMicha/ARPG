--!strict
-- Golden-hour lighting baseline and per-place presets (06 §5). Colors are hex strings
-- (Util/Color.fromHex). Lighting.Technology = Future is set in default.project.json because
-- scripts cannot change it. Zero requires.

local Lighting = {
	Baseline = {
		ClockTime = 17.2,
		GeographicLatitude = 35,
		Brightness = 2.6,
		ExposureCompensation = 0.15,
		EnvironmentDiffuseScale = 0.35,
		EnvironmentSpecularScale = 0.15,
		ShadowSoftness = 0.35,
		GlobalShadows = true,
		AmbientStrength = 0.4, -- biome shadow tint at 40% for Ambient
		OutdoorAmbientStrength = 0.6, -- and 60% for OutdoorAmbient
		Atmosphere = { Density = 0.28, Offset = 0.1, Haze = 1.2, Glare = 0 },
		Bloom = { Intensity = 0.6, Size = 24, Threshold = 1.6 },
		ColorCorrection = { Saturation = 0.15, Contrast = 0.08, TintHex = "#FFF4E6" },
		SunRays = { Intensity = 0.04, Spread = 0.6 },
	},

	-- Tweened over TweenSeconds when the player changes place area. Optional per-preset overrides
	-- (fall back to Baseline): Brightness, Saturation, Contrast, Density (Atmosphere).
	Presets = {
		SunfallCove = { ClockTime = 16.8, TintHex = "#FFF1DD", Bloom = 0.5, ShadowHex = "#7A6A9E", FogHex = "#FFE7C2" },
		LumenSquare = { ClockTime = 17.4, TintHex = "#FFF0DA", Bloom = 0.6, ShadowHex = "#6B6292", FogHex = "#FFE9C9" },
		-- A deep, warm forest (2026-12-01 world pass): golden light through the canopy, richer greens,
		-- teal shadows and a green haze that gives the rim trees depth (never hides a 70-stud room).
		Glimmerwood = {
			ClockTime = 16.4,
			TintHex = "#FFF3DA",
			Bloom = 0.7,
			ShadowHex = "#2F5A5E",
			FogHex = "#BFE3C4",
			Brightness = 2.35,
			Saturation = 0.28,
			Contrast = 0.12,
			Density = 0.34,
		},
		-- [v3]
		Coralcrest = { ClockTime = 16.5, TintHex = "#FFF0F3", Bloom = 0.5, ShadowHex = "#6E6A9E", FogHex = "#FFE0E6" },
		-- Purple, but as bright as the biomes: a near-sunset clock and a dark shadow tint made the arena
		-- edges black on phones (playtest 2026-12-01).
		PrismClimb = { ClockTime = 16.8, TintHex = "#F3ECFF", Bloom = 0.7, ShadowHex = "#6A58B0", FogHex = "#C9B8F5" },
	},
	TweenSeconds = 1,

	-- StreamingEnabled values (06 §18). Workspace properties are set in default.project.json;
	-- WorldBuilder uses these for ModelStreamingMode decisions and RequestStreamAroundAsync.
	Streaming = { MinRadius = 64, TargetRadius = 160, HubTargetRadius = 192, PrefetchSeconds = 1 },
}

return Lighting
