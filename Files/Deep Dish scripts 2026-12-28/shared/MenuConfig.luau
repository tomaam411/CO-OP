--!strict
-- MenuConfig (2026-11-29, vault "Main Menu & Loading Screen"): every number the start of a session uses, in one place.
-- The loading screen (ReplicatedFirst.Loading) hands over to the cinematic main menu (MainMenu.client): your own
-- character stands on a FISH & DINE pier's deck facing its door, the camera watches from the side; PLAY walks you through
-- the door (RestaurantDoors.server's own E trip) into that pier's room. MainMenu.server parks the character while the
-- menu is up. Positions are in the pier's front door frame (MenuConfig.Point), so the scene follows the pier if it moves.
local CollectionService = game:GetService("CollectionService")

local M = {}

M.Pier = "Start1"   -- the menu's pier; PLAY enters its room (workspace.Interiors.Start1), where everyone spawns
-- 2026-12-13: every player now gets their own pier (player attribute Pier = "Start<k>", set by MainMenu.server at join);
-- M.Pier is only the fallback for a guest with no free pier, or a client that never saw the attribute

-- Door frame: Out = studs out from the front door (its LookVector), Side = studs to the right of someone facing the door,
-- Up = studs above the sill. Tuned in Studio 2026-11-29 for a 3/4 view of the character with the sign in frame.
M.Stand = { Out = 8, Side = -8, Yaw = -14 }              -- where the character waits, turned Yaw deg from facing the door
-- PLAY's walk: a cubic curve from Stand through these three controls, then straight in to the doorway (Out 0.6, the
-- door trip's own TripWalk). 2026-11-30 (the user: "you bump into the post"): the old straight line passed 1.15 studs
-- from the left porch post's centre (Out 4.35, Side -3.4). This curve swings out wide and is lined up with the door
-- before it passes between them: steered 1.0 ahead it keeps the root >= 3.2 from both posts (simulated, and measured
-- in Play: a tighter curve cut 0.5 inside and the arms and wings still brushed the post).
M.Path = { { Out = 8.6, Side = -3.0 }, { Out = 8.8, Side = 0 }, { Out = 3.2, Side = 0 } }
-- Keep the shoulder tip inside the narrowest porch as the torso turns.
M.BackRodScale = 0.65
M.BackRodPose = CFrame.new(0, 0, 0.62) * CFrame.Angles(0, 0, math.rad(29)) * CFrame.new(0, -1.2, 0)
	* CFrame.Angles(math.rad(90), 0, math.pi)
-- the camera's end of the walk: it dollies from the menu shot round to this high door shot (the menu shot's line to the
-- door ran behind the right post; a lower one from Side 3.8 still had the post in frame and the wings over the doors).
-- Its line to the doorway passes ~0.7 right of centre at the posts, and it looks down over the head into the leaves.
M.DoorShot = { Out = 8.6, Side = 1.6, Up = 6.2, Time = 1.8 }
M.Camera = { Out = 18.5, Side = 9.5, Up = 3.9, LookOut = 3.5, LookSide = -4.4, LookUp = 6.2, Fov = 46 }
M.Intro = { Out = 38, Side = 27, Up = 14, Fov = 56, Time = 4.6 }   -- the establishing shot the camera glides in from
M.Gaze = { Out = 1.2, Side = 0, Up = 8.6 }                -- what the character looks at while idle (the sign)

M.GameFov = 70          -- the gameplay camera's FOV, restored before the door trip (RestaurantTrip keeps what it finds)
-- the walk to the door (the Animate walk slows with WalkSpeed, no foot slide): a push-off from WalkStart up to
-- WalkSpeed, then it slows into the door: Base + PerStud x the studs left, so the hands meet the leaves on the last step
M.WalkSpeed = 8
M.WalkStart = 3
M.Approach = { Base = 2.6, PerStud = 1.8 }
M.EnterRadius = 4.4     -- server: the door trip starts once the root is this near the door (flat studs): as it passes the posts
M.EnterTimeout = 7      -- server: ...or this many seconds after PLAY, wherever the character is

-- Parallax: how far the camera follows the mouse at sensitivity 1 (the Camera sensitivity setting scales it)
M.Parallax = { Yaw = 2.4, Pitch = 1.4, Shift = 0.55, Lift = 0.28, Spring = 2.6 }

-- Sounds (Pro Sound Effects / APM through the Roblox library, licensed for Roblox experiences)
M.Playlist = {
	"rbxassetid://1840007434", -- Lucky 7 (d)
	"rbxassetid://1839993539", -- Happy Daze (b)
	"rbxassetid://9043853700", -- Holiday Guitar
}
local rng = Random.new()
function M.ShuffleMusic(previous: string?)
	rng:Shuffle(M.Playlist)
	if M.Playlist[1] == previous then
		M.Playlist[1], M.Playlist[2] = M.Playlist[2], M.Playlist[1]
	end
end
M.ShuffleMusic(nil) -- Loading and MainMenu share the same first track on this client.
M.MusicVolume = 0.32
M.Sounds = {
	Hover = "rbxassetid://9120510269",   -- Pro Sound Effects, single water drip
	Knock = "rbxassetid://9120885468",   -- Pro Sound Effects, wood beam
	Click = "rbxassetid://9119717523",   -- Switch Click On Or Off Toggle Button 2
	Swish = "rbxassetid://9113942267",   -- Cord Swishes Singles Fast 8 (the cast's swish)
	Bell = "rbxassetid://9119081659",    -- Shop Door Bell Small Ceramic Teapot 1: the restaurant door on PLAY
}
-- the R6 rig's own Animate clips (StarterPlayer.StarterCharacter.Animate), preloaded by the loading screen
M.Animations = { "rbxassetid://180435571", "rbxassetid://180435792", "rbxassetid://180426354" }

-- The menu follows the game's weather (2026-12-06, the user: "make this gui based on the current weather in game"):
-- the small line over the title and the tagline change with ReplicatedStorage.Weather's State (Over / Line: { day,
-- night }), and the gold of the title and the rule cools toward Storm as the blended Gloom / Rain / Thunder rise
-- (k = Gloom x 0.35 + Rain x 0.45 + Thunder x 0.2, so Sunny stays gold, Rain is mostly silver, a thunderstorm all).
-- Lightning strikes flash the title. Day = Lighting.ClockTime 6.5 .. 18.5 (HangoutLife's gulls use the same).
M.Weather = {
	Sunny = { Over = { "FAIR SKIES", "CLEAR NIGHT" },
		Line = { "Fair skies over the Dish. The fish are biting\u{2026}", "Every night they cook their catch by the fire\u{2026}" } },
	Cloudy = { Over = { "CLOUDY", "CLOUDY NIGHT" },
		Line = { "Grey skies and calm water. A good day for the line\u{2026}", "Clouds over the moon. The fires burn brighter for it\u{2026}" } },
	Windy = { Over = { "WINDY", "WINDY NIGHT" },
		Line = { "The wind is up. Mind your hat, and your line\u{2026}", "The wind is up. Hold on to your supper\u{2026}" } },
	Overcast = { Over = { "OVERCAST", "OVERCAST NIGHT" },
		Line = { "A heavy sky. The rare ones rise when it goes dark\u{2026}", "A heavy sky. The rare ones rise when it goes dark\u{2026}" } },
	Rain = { Over = { "RAIN", "RAIN AT NIGHT" },
		Line = { "Rain on the harbour. The deep fish come up to feed\u{2026}", "Rain on the harbour. The deep fish come up to feed\u{2026}" } },
	Thunder = { Over = { "THUNDERSTORM", "THUNDERSTORM" },
		Line = { "Thunder over the Dish. Only fools and legends fish today\u{2026}", "Thunder over the Dish. Only fools and legends fish tonight\u{2026}" } },
	Calm = { Over = { "CALM", "CALM NIGHT" },
		Line = { "Not a ripple out there. Take the oars today\u{2026}", "Not a ripple out there. You can hear the fires crackle\u{2026}" } },
	Mist = { Over = { "MIST", "MIST AT NIGHT" },
		Line = { "Mist on the water. Keep the lantern lit\u{2026}", "Mist on the water. Keep the lantern lit\u{2026}" } },
	Drizzle = { Over = { "DRIZZLE", "DRIZZLE AT NIGHT" },
		Line = { "A little rain never sent a fish home\u{2026}", "A little rain never sent a fish home\u{2026}" } },
	Gale = { Over = { "GALE", "GALE AT NIGHT" },
		Line = { "It is blowing hard. Good for sails, bad for hats\u{2026}", "It is blowing hard. Tie the boat twice\u{2026}" } },
	UltraStorm = { Over = { "ULTRA STORM", "ULTRA STORM" },
		Line = { "The storm wall has come in. Stay by the fire\u{2026}", "The storm wall has come in. Stay by the fire\u{2026}" } },
}
M.Storm = { L = Color3.fromRGB(226, 234, 240), M = Color3.fromRGB(156, 172, 188), D = Color3.fromRGB(58, 68, 82) }   -- the title's gold at k = 1

-- Gulls on the railing behind the character (2026-12-06, the user). Model: assets/blender/seagull_gen.py ->
-- Open Cloud model (group 57726701), loaded by MainMenu.server; joints in GullData; animated by Menu/Gulls.
-- The rail is Start1's far deck rail (house_kit.hk_rail, hgt 3.0): its line runs along Out at Side -23.7; the handrail
-- top is 2.61 over the sill (deck 0.4 under the sill + 3.01) and the post caps 2.80, posts at Out 22.856 - 3.208 k.
-- Spots, tuned on screen 2026-12-06: Out 6.815 (a post cap) and 5.0 sit between the menu column and the character,
-- -7.2 between the character and the porch post (desktop 2.2:1; phones and tablets turn the shot, they stay clear).
-- Yaw = degrees the gull is turned from looking straight across the deck (+Side), positive = to its left.
M.Gulls = {
	Asset = 137251534085187,
	Scale = 1.3,   -- the model is a 1.45-stud gull; at 33-43 studs from the menu camera it read as a speck, so a big one
	Rail = { Side = -23.7, Up = 2.61, CapUp = 2.80 },
	-- 2026-12-13: each pier's deck has its own width (start_isle_gen.py VAR), so the far rail's Side per pier; the rail
	-- colliders sit on these lines on all 8 (raycast in Edit). The Cap spot is a Start1 post cap: elsewhere it stands on the rail
	RailSide = { Start1 = -23.7, Start2 = -21.7, Start3 = -25.7, Start4 = -23.7, Start5 = -22.7, Start6 = -25.7, Start7 = -23.7, Start8 = -21.7 },
	Spots = { { Out = 6.815, Cap = true, Yaw = 75 }, { Out = 5.0, Yaw = -55 }, { Out = -7.2, Yaw = 40 } },
}

function M.Door(pier: string?): BasePart?   -- the front door of `pier` (default M.Pier)
	local want = pier or M.Pier
	for _, d in CollectionService:GetTagged("HouseDoor") do
		if d:IsA("BasePart") and d:GetAttribute("Island") == want and d:GetAttribute("Door") == 0 then return d end
	end
	return nil
end

-- the door frame: sill point (floor of the doorway), out (flat), right (of someone facing the door)
function M.Frame(door: BasePart): (Vector3, Vector3, Vector3)
	local lv = door.CFrame.LookVector
	local f = Vector3.new(lv.X, 0, lv.Z).Unit
	return door.Position - Vector3.new(0, door.Size.Y / 2, 0), f, Vector3.yAxis:Cross(f)
end

function M.Point(door: BasePart, out: number, side: number, up: number?): Vector3
	local sill, f, r = M.Frame(door)
	return sill + f * out + r * side + Vector3.yAxis * (up or 0)
end

-- The central rail blocks disembarkation. These side piers have clear planks from 10 to 34 out.
local berth = {18, -16, 20, -18, 17, -20, 18, -16}
function M.Landing(door: BasePart): Vector3
	local id = tonumber(string.match(door:GetAttribute("Island") or "", "%d+$")) or 1
	local p = M.Point(door, 34, berth[id] or berth[1])
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	local islands = workspace:FindFirstChild("World") and workspace.World:FindFirstChild("Islands")
	params.FilterDescendantsInstances = if islands then {islands} else {}
	local hit = workspace:Raycast(p + Vector3.yAxis * 6, -Vector3.yAxis * 12, params)
	return if hit then hit.Position else Vector3.new(p.X, 3.4, p.Z)
end

-- PLAY's walk as flat points (Y 0) with the distance walked at each: the curve, then the straight into the doorway
function M.Path3(door: BasePart): ({ Vector3 }, { number })
	local flat = Vector3.new(1, 0, 1)
	local c = { M.Point(door, M.Stand.Out, M.Stand.Side) * flat }
	for _, q in M.Path do table.insert(c, M.Point(door, q.Out, q.Side) * flat) end
	local pts = {}
	for i = 0, 40 do
		local t = i / 40
		local u = 1 - t
		table.insert(pts, c[1] * u * u * u + c[2] * 3 * u * u * t + c[3] * 3 * u * t * t + c[4] * t * t * t)
	end
	local fin = M.Point(door, 0.6, 0) * flat
	for i = 1, 8 do table.insert(pts, c[4]:Lerp(fin, i / 8)) end
	local acc = { 0 }
	for i = 2, #pts do acc[i] = acc[i - 1] + (pts[i] - pts[i - 1]).Magnitude end
	return pts, acc
end

-- self-check: the tuned numbers keep the character on the deck in front of the door and the camera behind the intro
-- path, and the walk stays outside the porch posts until it is lined up with the door (Side 0 by the post line)
assert(M.Stand.Out > M.Path[3].Out and M.Camera.Out > M.Stand.Out and M.Intro.Out > M.Camera.Out, "[MenuConfig] stage order")
assert(M.Path[2].Side == 0 and M.Path[3].Side == 0 and M.Path[3].Out < 4.35 and M.Path[2].Out > 4.35 + 2.4,
	"[MenuConfig] the walk must line up with the door before the porch posts")

return M
