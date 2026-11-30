--!strict
-- Parties and Quick Chat (04 §7, 07 §3). Revive rings live in Config/Combat.Respawn, AFK timers in
-- Config/AntiCheat, party scaling in Config/Enemies (Logic/PartyScaling). Zero requires.

local Social = {
	Party = {
		UnlockId = "party", -- Board + "Play with Friends" at L7
		MaxSize = 4,
		ReadyCountdownSeconds = 10, -- leader's countdown; everyone Ready starts at once
		InviteSeconds = 60, -- an invite expires after this
		BoardRows = 6, -- open parties shown on the Party Board (this hub server only)
		BoardPushSeconds = 2, -- at most one PartyBoard push per this many seconds
		LeaderIcon = "flag", -- crowns are only for Elites
		-- Leaving a run sends you to the hub with all loot and XP; the run goes on for the others.
	},

	QuickChat = {
		-- 6 pre-written lines with icons (07 §3.2). Index = Intent QuickChat arg.
		Lines = {
			{ text = "Help!", icon = "ChatHelp" },
			{ text = "Go!", icon = "ChatGo" },
			{ text = "Wait!", icon = "ChatWait" },
			{ text = "Nice!", icon = "ChatNice" },
			{ text = "Thanks!", icon = "ChatThanks" },
			{ text = "Boss time!", icon = "ChatBoss" },
		},
		CooldownSeconds = 2, -- server rate limit: 1 per 2 s per player (bubbles and pings together)
		BubbleSeconds = 3,
		PingSeconds = 4, -- cyan map marker lifetime
		PingMaxDistance = 120, -- studs from the sender's hero (room-bounds checked too)
	},

	-- [v3] Show-off Stage (07 §3.3): stand on the stage (Hub.Stage) and everyone in the hub sees a big
	-- floating card: name, hero, ⚡ Power, best Legendary, plus a spotlight and your emote.
	Showoff = {
		checkSeconds = 0.5, -- server position check (inside Hub.Stage.radius + margin)
		margin = 1,
		maxOnStage = 4, -- more than this: the longest-standing ones show (others wait)
		cardHeight = 9, -- studs above the hero
		emoteEverySeconds = 6, -- equipped emote replays while standing
		nameplateDistance = 1000, -- studs: a hero on stage is named hub-wide (the plaza is ~124 across)
	},
	-- [v3] Inspect (07 §3.3): tap any player in the hub to see their gear and looks (read-only).
	Inspect = {
		hubOnly = true,
		maxDistance = 60, -- studs between the two players (server check)
	},
}

return Social
