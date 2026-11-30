--!strict
-- Fixed isometric-style camera (06 §6). No rotation anywhere. Zero requires.

local Camera = {
	PitchDeg = 55,
	YawDeg = 45, -- fixed; the minimap is north-up to match
	FieldOfView = 38,
	Zoom = {
		near = 42, -- studs from the focus point
		far = 56, -- boss arenas switch here automatically
	},
	FollowSmoothing = 0.12, -- seconds
	LeadStuds = 3, -- leads toward movement
	OccluderTransparency = 0.7, -- walls between camera and hero (tag Occluder)
	Shake = {
		maxStuds = 0.4,
		duration = 0.25,
		small = 0.15,
		medium = 0.3,
		low = 0.5, -- multiplier for the "low" setting
	},
}

return Camera
