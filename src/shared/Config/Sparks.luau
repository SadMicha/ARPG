--!strict
-- Spark cards (02 §3, §7): pick 1 of 2 upgrades per skill and one for the Special. Picks are free to
-- change in the hub (Intent Respec). Logic/Sparks.apply turns a pick into a changed SkillDef (or
-- Special table): `set` replaces fields, `mul` multiplies numbers, `add` adds to numbers.
-- Card text: <= 12 words, no digits, no "%", and only the glossary words "uses", "freeze in place",
-- "goes through" (never "charges", "root", "pierce"). Checked by tests/specs/ConfigIntegrity.
-- Zero requires.

local Sparks = {
	-- Level per Spark slot. Each level also appears as the "spark:<slot>" id in Progression.UnlockLadder.
	Schedule = { attack = 8, skill1 = 13, special = 16, skill2 = 19, super = 22 },
	-- The Alpha ends at L16: attack, skill1 and special are reachable; skill2/super exist as data.
	CardPrompt = "Pick one upgrade!", -- L8 (05 §3)
	SpecialPrompt = "Make your Special stronger!", -- L16
	Footer = "Change anytime in the hub.",
	BannedWords = { "charges", "charge", "root", "rooted", "pierce", "pierces" },
	MaxWords = 12,

	brann = {
		attack = {
			slot = "attack",
			level = 8,
			A = {
				id = "FullSpin",
				name = "Full Spin",
				text = "Swing all the way around, a bit weaker.",
				icon = "SparkFullSpin",
				set = { halfAngleDeg = 180 },
				mul = { coef = 0.8 },
			},
			B = {
				id = "HeavyThird",
				name = "Heavy Third",
				text = "Every third swing slams twice as hard.",
				icon = "SparkHeavyThird",
				set = { everyNth = 3, nthMult = 2 },
			},
		},
		skill1 = {
			slot = "skill1",
			level = 13,
			A = {
				id = "DoubleLeap",
				name = "Double Leap",
				text = "Two uses before it recharges.",
				icon = "SparkDoubleLeap",
				set = { charges = 2 },
			},
			B = {
				id = "BigCrater",
				name = "Big Crater",
				text = "A much bigger landing area.",
				icon = "SparkBigCrater",
				mul = { radius = 1.6 },
			},
		},
		skill2 = {
			slot = "skill2",
			level = 19,
			A = {
				id = "TripleDrop",
				name = "Triple Drop",
				text = "Three smaller anvils fall in a line.",
				icon = "SparkTripleDrop",
				set = { count = 3, pattern = "line" },
				mul = { radius = 0.6, coef = 0.5 },
			},
			B = {
				id = "AnvilWall",
				name = "Anvil Wall",
				text = "The anvil stays and enemies attack it.",
				icon = "SparkAnvilWall",
				set = { summon = "anvilWall", maxActive = 1, tags = { "summon" } },
			},
		},
		super = {
			slot = "super",
			level = 22,
			A = {
				id = "LongSpin",
				name = "Long Spin",
				text = "Spin for longer.",
				icon = "SparkLongSpin",
				mul = { duration = 1.5 },
			},
			B = {
				id = "BigFinish",
				name = "Big Finish",
				text = "End with a big shockwave.",
				icon = "SparkBigFinish",
				set = { finisherCoef = 2.5, finisherRadius = 10 },
			},
		},
		special = {
			slot = "special",
			level = 16,
			A = {
				id = "Thorny",
				name = "Thorny",
				text = "Enemies that hit you get hurt too.",
				icon = "SparkThorny",
				set = { thornsMult = 0.5 }, -- reflects 50% of the hit before Crowd Brace
			},
			B = {
				id = "SecondWind",
				name = "Second Wind",
				text = "Once a minute, low Health heals you a lot.",
				icon = "SparkSecondWind",
				set = { secondWindBelow = 0.3, secondWindHeal = 0.5, secondWindCooldown = 60 },
			},
		},
	},

	mox = {
		attack = {
			slot = "attack",
			level = 8,
			A = {
				id = "SuperBounce",
				name = "Super Bounce",
				text = "The wrench bounces five times.",
				icon = "SparkSuperBounce",
				set = { bounces = 5 },
			},
			B = {
				id = "Boomerang",
				name = "Boomerang",
				text = "The wrench flies back and hits again.",
				icon = "SparkBoomerang",
				set = { returns = true },
			},
		},
		skill1 = {
			slot = "skill1",
			level = 13,
			A = {
				id = "TurretParty",
				name = "Turret Party",
				text = "Up to three turrets at once.",
				icon = "SparkTurretParty",
				set = { maxActive = 3 },
			},
			B = {
				id = "ZapTurret",
				name = "Zap Turret",
				text = "Turret shots jump to two nearby enemies.",
				icon = "SparkZapTurret",
				set = { chain = 2 },
			},
		},
		skill2 = {
			slot = "skill2",
			level = 19,
			A = {
				id = "TwoMines",
				name = "Two Mines",
				text = "Two uses before it recharges.",
				icon = "SparkTwoMines",
				set = { charges = 2 },
			},
			B = {
				id = "SuperMagnet",
				name = "Super Magnet",
				text = "Pulls from much farther away.",
				icon = "SparkSuperMagnet",
				mul = { pullRadius = 1.8 },
			},
		},
		super = {
			slot = "super",
			level = 22,
			A = {
				id = "LongMega",
				name = "Long Mega",
				text = "Gizmo stays giant for longer.",
				icon = "SparkLongMega",
				mul = { duration = 1.5 },
			},
			B = {
				id = "StunStomp",
				name = "Stun Stomp",
				text = "Stomps stun enemies for a moment.",
				icon = "SparkStunStomp",
				set = { stun = 1.0 },
			},
		},
		special = {
			slot = "special",
			level = 16,
			A = {
				id = "Bodyguard",
				name = "Bodyguard",
				text = "Enemies attack Gizmo instead of you.",
				icon = "SparkBodyguard",
				set = { taunt = true, tauntRadius = 14 },
			},
			B = {
				id = "FixItBeam",
				name = "Fix-It Beam",
				text = "Gizmo's hits heal you a little.",
				icon = "SparkFixItBeam",
				set = { healOnHitOfMax = 0.01 }, -- 1% of the owner's max Health per Gizmo hit
			},
		},
	},
}

return Sparks
