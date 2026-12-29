-- AdminService: every owner-only action. AdminServer wires Handle to the RemoteFunction.
-- Security: the caller is checked by numeric UserId on every call (never by name, never by anything the client sends);
-- every argument is type-checked; targets are looked up on the server. A non-owner always gets (false, "Not authorised.").
-- 2026-11-21 (the user's brief: Players / Fish / Weather / Money / Levels tabs): activity log, mute, notify, respawn,
-- give / remove / spawn fish, a server-wide luck boost, time of day, holding the clock and the weather, money for one
-- player or the whole server (add / remove / set), levels (add XP / set level / reset).
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local MessagingService = game:GetService("MessagingService")
local TextService = game:GetService("TextService")
local TextChatService = game:GetService("TextChatService")
local Lighting = game:GetService("Lighting")
local ServerStorage = game:GetService("ServerStorage")
local Stats = game:GetService("Stats")
local StarterPlayer = game:GetService("StarterPlayer")

local Currency = require(script.Parent.Currency)
local GlobalLuck = require(script.Parent.GlobalLuck)
local WeatherCFG = require(RS:WaitForChild("WeatherConfig"))
-- FishingData requires this module, so it (and Economy, which requires FishingData) is required inside the actions
local function Data(): any return require(script.Parent.FishingData) :: any end
local function Economy(): any return require(script.Parent.Economy) :: any end

local M = {}

-- Owners are also exempt from every anti-exploit check (BoatServer's boat seize), so they can fly / noclip freely.
M.Owners = {
	[3670798943] = true,   -- Zeevyakir
	[2260033699] = true,   -- Matejs_official
}
local TOPIC = "AbyssAnnouncement"
local FAST_SPEED = 60
local MAX_COINS = 1e9
local started = os.clock()
local lastCall = {}
local READ_ONLY = { Diagnostics = true, Log = true, Bag = true }   -- polled by the panel: never rate-limited

function M.IsOwner(player): boolean
	return player ~= nil and M.Owners[player.UserId] == true
end

local function target(id): Player?
	return typeof(id) == "number" and Players:GetPlayerByUserId(id) or nil
end

local function rootOf(player: Player): (BasePart?, Humanoid?)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum and hum.RootPart, hum
end

local function num(x, lo: number, hi: number): number?
	if typeof(x) ~= "number" or x ~= x then return nil end
	return math.clamp(math.floor(x), lo, hi)
end

-- ================================================================ activity log (per player, this server only)
local LOG_MAX = 40
local logs: { [number]: { { t: number, s: string } } } = {}
local function log(userId: number, text: string)
	local l = logs[userId] or {}
	logs[userId] = l
	table.insert(l, { t = os.time(), s = text })
	if #l > LOG_MAX then table.remove(l, 1) end
end
M.LogEvent = log

-- move `who` next to `to`; a seated player is unseated first (PivotTo on a seated character would drag the boat along)
local function moveTo(who: Player, to: Player): (boolean, string)
	local root, hum = rootOf(who)
	local dest = rootOf(to)
	if not root or not hum or not dest then return false, "No character to move." end
	if hum.SeatPart then
		hum.Sit = false
		task.wait(0.15)
	end
	root.Parent:PivotTo(dest.CFrame * CFrame.new(0, 2, 5))
	root.AssemblyLinearVelocity = Vector3.zero
	return true, who.Name .. " moved to " .. to.Name .. "."
end

-- ================================================================ mute (TextChatService: every TextSource of the user)
local muted: { [number]: boolean } = {}
local function applyMute(userId: number)
	local channels = TextChatService:FindFirstChild("TextChannels")
	for _, d in channels and channels:GetDescendants() or {} do
		if d:IsA("TextSource") and d.UserId == userId and d.Parent and d.Parent.Name ~= "RBXSystem" then
			d.CanSend = not muted[userId]
		end
	end
end

local actions = {}

-- ================================================================ players
-- banner on every active server: this one directly, the others through MessagingService
function actions.Announce(admin: Player, text)
	if typeof(text) ~= "string" then return false, "No text." end
	text = text:gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 200)
	if #text == 0 then return false, "No text." end
	local ok, filtered = pcall(function()
		return TextService:FilterStringAsync(text, admin.UserId):GetNonChatStringForBroadcastAsync()
	end)
	if not ok then return false, "Text filter failed, not sent." end
	M.Announcement:FireAllClients(filtered)
	local sent = pcall(function() MessagingService:PublishAsync(TOPIC, { t = filtered, j = game.JobId }) end)
	return true, sent and "Announcement sent to all servers." or "Shown here; other servers could not be reached."
end

-- a private banner for one player
function actions.Notify(admin: Player, id, text)
	local p = target(id)
	if not p then return false, "Player not found." end
	if typeof(text) ~= "string" then return false, "No text." end
	text = text:gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 200)
	if #text == 0 then return false, "Write the message first." end
	local ok, filtered = pcall(function()
		return TextService:FilterStringAsync(text, admin.UserId):GetNonChatStringForUserAsync(p.UserId)
	end)
	if not ok then return false, "Text filter failed, not sent." end
	M.Announcement:FireClient(p, filtered, "A WORD FROM THE HARBOURMASTER")
	log(p.UserId, "Notified by " .. admin.Name)
	return true, "Message sent to " .. p.Name .. "."
end

function actions.Teleport(admin: Player, id)
	local p = target(id)
	if not p or p == admin then return false, "Pick another player." end
	return moveTo(admin, p)
end

function actions.Bring(admin: Player, id)
	local p = target(id)
	if not p or p == admin then return false, "Pick another player." end
	return moveTo(p, admin)
end

function actions.Respawn(admin: Player, id)
	local p = target(id)
	if not p then return false, "Player not found." end
	p:LoadCharacter()
	log(p.UserId, "Respawned by " .. admin.Name)
	return true, p.Name .. " respawned."
end

function actions.Mute(admin: Player, id)
	local p = target(id)
	if not p then return false, "Player not found." end
	if M.IsOwner(p) then return false, "Owners cannot be muted." end
	muted[p.UserId] = not muted[p.UserId] or nil
	p:SetAttribute("AdminMuted", muted[p.UserId] == true)
	applyMute(p.UserId)
	log(p.UserId, (muted[p.UserId] and "Muted" or "Unmuted") .. " by " .. admin.Name)
	return true, p.Name .. (muted[p.UserId] and " muted on this server." or " can chat again.")
end

local function reasonOf(reason): string
	return typeof(reason) == "string" and #reason > 0 and reason:sub(1, 120) or "Removed by an administrator."
end

function actions.Kick(admin: Player, id, reason)
	local p = target(id)
	if not p then return false, "Player not found." end
	if M.IsOwner(p) then return false, "Owners cannot be kicked." end
	log(p.UserId, "Kicked by " .. admin.Name)
	p:Kick(reasonOf(reason))
	return true, p.Name .. " kicked."
end

-- permanent, all servers, survives rejoining (Roblox ban API). Lift a ban in Creator Hub > Moderation > Bans.
function actions.Ban(admin: Player, id, reason)
	local p = target(id)
	if not p then return false, "Player not found." end
	if M.IsOwner(p) then return false, "Owners cannot be banned." end
	local name, uid = p.Name, p.UserId
	local ok, err = pcall(function()
		Players:BanAsync({ UserIds = { uid }, Duration = -1, DisplayReason = reasonOf(reason),
			PrivateReason = "Admin panel, by " .. admin.UserId, ApplyToUniverse = true })
	end)
	if not ok then return false, "Ban failed: " .. tostring(err) end
	log(uid, "Banned by " .. admin.Name)
	return true, name .. " banned."
end

function actions.Log(_admin: Player, id)
	if typeof(id) ~= "number" then return false, "No player." end
	return true, logs[id] or {}
end

-- ================================================================ yourself
function actions.Speed(admin: Player, on)
	local _, hum = rootOf(admin)
	if not hum then return false, "No character." end
	hum.WalkSpeed = on == true and FAST_SPEED or StarterPlayer.CharacterWalkSpeed
	hum.Parent:SetAttribute("AdminSpeed", on == true)
	return true, on == true and "Speed on." or "Speed off."
end

function actions.Fly(admin: Player, on)
	local root = rootOf(admin)
	if not root then return false, "No character." end
	root.Parent:SetAttribute("AdminFly", on == true)   -- the admin's own client does the flying (it owns its character)
	return true, on == true and "Fly on." or "Fly off."
end

function actions.Noclip(admin: Player, on)
	local root = rootOf(admin)
	if not root then return false, "No character." end
	root.Parent:SetAttribute("AdminNoclip", on == true)   -- the admin's own client switches its collisions off
	return true, on == true and "Noclip on." or "Noclip off."
end

-- ================================================================ fish
local function speciesOf(name): any
	local CFG = require(RS:WaitForChild("FishConfig")) :: any
	return typeof(name) == "string" and CFG.Species[name] or nil, CFG
end

local function giftable(rodId)
	local F = require(RS:WaitForChild("FishingConfig"))
	local rod = typeof(rodId) == "string" and F.RodById[rodId]
	return rod and not rod.Admin and not rod.Trial and rodId ~= F.StarterRod and rod
end

function actions.GiveRod(admin: Player, id, rodId)
	local p = target(id)
	if not p then return false, "Player not found." end
	local rod = giftable(rodId)
	if not rod then return false, "That rod cannot be gifted." end
	local data = Data()
	if not data.Ready(p) then return false, "Wait for the player's save to load." end
	if data.Bought(p, rodId) then return false, p.Name .. " already owns that rod." end
	if not data.GrantRod(p, rodId) then return false, "Rod could not be granted." end
	log(p.UserId, admin.Name .. " granted " .. rod.Name)
	return true, "Gave " .. rod.Name .. " to " .. p.Name .. "."
end

local giftTopic = game:GetService("RunService"):IsStudio() and "DeepDishRodGiftStudio1" or "DeepDishRodGift1"
local joinedAt = {}
local lastGift = 0
local function deliverGift(event)
	if type(event) ~= "table" or not M.Owners[event.owner] or type(event.at) ~= "number"
		or event.at <= lastGift or event.at > workspace:GetServerTimeNow() + 2 then return end
	local rod = giftable(event.rod)
	if not rod then return end
	lastGift = event.at
	local data = Data()
	for p, joined in joinedAt do
		if joined > event.at then continue end
		task.spawn(function()
			while p.Parent and not data.Ready(p) and workspace:GetServerTimeNow() < event.at + 120 do task.wait(1) end
			if not p.Parent or not data.Ready(p) or data.Bought(p, rod.Id) then return end
			if data.GrantRod(p, rod.Id) then
				log(p.UserId, "Global gift from " .. event.owner .. ": " .. rod.Name)
				M.Announcement:FireClient(p, rod.Name .. " is in your rod rack.", "HARBOUR GIFT")
			end
		end)
	end
end

local function giftStore()
	return game:GetService("DataStoreService"):GetDataStore(giftTopic)
end

function actions.GlobalRod(admin: Player, rodId)
	local rod = giftable(rodId)
	if not rod then return false, "Pick a tradeable rod." end
	local stamp = workspace:GetServerTimeNow()
	local event = giftStore():UpdateAsync("recent", function(history)
		history = history or {}
		if #history > 0 and stamp - history[#history].at < 60 then return nil end
		table.insert(history, {owner = admin.UserId, at = stamp, rod = rodId, server = game.JobId})
		if #history > 100 then table.remove(history, 1) end
		return history
	end)
	if not event then return false, "Wait a minute between giveaways." end
	deliverGift(event[#event])
	local sent = pcall(function() MessagingService:PublishAsync(giftTopic, event[#event]) end)
	return true, rod.Name .. (sent and " giveaway sent to all servers." or " saved. Other servers will refresh.")
end

-- a fish straight into the player's bag, as if caught (the catch log and gear unlocks count it; no XP or contracts)
-- (2026-12-10) sizeName = a FishSizes class (old names are mapped), mutId = a Mutations id or nil. A given fish has no
-- odds, so it is never announced and sets no odds record.
function actions.GiveFish(admin: Player, id, name, sizeName, mutId)
	local p = target(id)
	if not p then return false, "Player not found." end
	local spec, CFG = speciesOf(name)
	if not spec then return false, "Unknown fish." end
	local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
	local F = require(RS:WaitForChild("FishingConfig")) :: any
	local ext = FishBuilder.Extent(name)
	if not ext then return false, "That fish has no model yet." end
	local FishSizes = require(RS:WaitForChild("FishSizes")) :: any
	local Mutations = require(RS:WaitForChild("Mutations")) :: any
	local cls = FishSizes.Norm(sizeName)
	local mut = typeof(mutId) == "string" and Mutations.ById[mutId] and mutId or nil
	local rnd = Random.new()
	local rarity = spec.Rarity or "Common"
	local kg, scale = FishSizes.RollKg(rnd, name, spec, cls)
	local info = { Species = name, Rarity = rarity, Size = cls, Scale = scale, Length = math.max(ext.X, ext.Y, ext.Z) * scale, Kg = kg,
		Variant = mut }
	local _, flags = Data().AddCatch(p, info, rnd)
	if flags.BagFull then return false, p.Name .. "'s bag is full: logged as caught, but no fish given." end
	local what = string.format("%s %s%s", cls, mut and (mut .. " ") or "", name)
	log(p.UserId, string.format("Given a %s by %s", what, admin.Name))
	return true, string.format("%s given to %s%s.", what, p.Name, flags.NewSpecies and " (a new species for them)" or "")
end

function actions.Bag(_admin: Player, id)
	local p = target(id)
	local prof = p and Data().Profile(p)
	if not prof then return false, "No bag loaded." end
	local out = {}
	for _, r in prof.Bag do table.insert(out, { Id = r.Id, Sp = r.Sp, Kg = r.Kg, Ra = r.Ra, Sz = r.Sz }) end
	return true, out
end

function actions.RemoveFish(admin: Player, id, fishId)
	local p = target(id)
	if not p or typeof(fishId) ~= "string" then return false, "Pick a fish." end
	local rec = Data().FishRec(p, fishId)
	if not rec then return false, "That fish is gone already." end
	Data().ConsumeFish(p, fishId)
	Data().LogChanged:Fire(p)
	log(p.UserId, "A " .. tostring(rec.Sp) .. " removed by " .. admin.Name)
	return true, tostring(rec.Sp) .. " removed from " .. p.Name .. "'s bag."
end

-- a school of that fish in the water in front of you (FishSpawner's server-only hook)
function actions.SpawnFish(admin: Player, name)
	local spec = speciesOf(name)
	if not spec then return false, "Unknown fish." end
	local root = rootOf(admin)
	local hook = ServerStorage:FindFirstChild("FishDebugSpawn")
	if not root or not hook then return false, "Can't spawn here." end
	local ahead = root.Position + root.CFrame.LookVector * 18
	local y = math.clamp(-12, spec.Depth[1], spec.Depth[2])
	hook:Invoke(name, Vector3.new(ahead.X, y, ahead.Z))
	return true, name .. " spawned in the water ahead of you."
end

-- the event fish (FishConfig Event, the Abyssal Leviathan) on your own line: it takes your sinking hook now, or your
-- next cast. Not as a wild fish: it lives 600-880 studs down and FishSpawner drops schools 420+ studs from every player.
-- Its rules stand: not in a weather it refuses (Ultra Storm), one catcher at a time, a rod that can hold it.
local EVENT_FISH = "AbyssalLeviathan"
function actions.SpawnEvent(admin: Player)
	local spec = speciesOf(EVENT_FISH)
	local hook = ServerStorage:FindFirstChild("FishingEventBite")
	if not spec or not hook then return false, "The event isn't available." end
	local state = RS.Weather:GetAttribute("State")
	if spec.Weather and spec.Weather[state] == 0 then return false, "The Leviathan won't come in " .. tostring(state) .. "." end
	return hook:Invoke(admin, EVENT_FISH)
end

-- server-wide luck: FishingServer multiplies every cast's luck by ReplicatedStorage.LuckBoost until LuckBoostEnds
function actions.StillWater(_admin: Player, on)
	if typeof(on) ~= "boolean" then return false, "Choose start or stop." end
	return require(script.Parent.Oddities).Still(on)
end

function actions.GlobalBoost(admin: Player, mult)
	return GlobalLuck.Set(admin, mult)
end

function actions.Boost(admin: Player, mult, minutes)
	local m, mins = num(mult, 1, 5), num(minutes, 0, 120)
	if not m or not mins then return false, "Bad boost." end
	if m <= 1 or mins == 0 then
		RS:SetAttribute("LuckBoost", nil)
		RS:SetAttribute("LuckBoostEnds", nil)
		return true, "Luck boost ended."
	end
	RS:SetAttribute("LuckBoost", m)
	RS:SetAttribute("LuckBoostEnds", os.time() + mins * 60)
	M.Announcement:FireAllClients(string.format("Fishing luck x%d for %d minutes!", m, mins), "FISHING EVENT")
	return true, string.format("Luck x%d for %d min (started by %s).", m, mins, admin.Name)
end

-- ================================================================ weather and time
function actions.Weather(_admin: Player, state)
	if typeof(state) ~= "string" or not WeatherCFG.States[state] then return false, "Unknown weather." end
	local weather = RS.Weather
	if weather:GetAttribute("State") == state then return false, "It is already " .. state .. "." end
	if (weather:GetAttribute("NextState") or "") ~= "" then return false, "The weather is already changing. Try again shortly." end
	weather:SetAttribute("ForceState", state)   -- WeatherSystem reads this
	return true, "Weather turning to " .. state .. "."
end

function actions.Storm(_admin: Player, kind)
	local weather = RS.Weather
	if kind == "Remove" then
		if (weather:GetAttribute("EventKind") or "") == "" then return false, "Nothing to remove." end
		weather:SetAttribute("ClearEvent", true)
		return true, "It is dying down."
	elseif typeof(kind) == "string" and WeatherCFG.Events.Kinds[kind] then
		if (weather:GetAttribute("EventKind") or "") ~= "" then return false, "Something is already out there. Remove it first." end
		weather:SetAttribute("ForceEvent", kind)   -- StormEvents reads this
		task.wait(0.8)
		if weather:GetAttribute("EventKind") ~= kind then return false, "No open deep water found for it." end
		local pos = weather:GetAttribute("EventA")
		return true, string.format("%s begins at %d, %d.", kind, math.floor(pos.X), math.floor(pos.Z))
	end
	return false, "Unknown event."
end

function actions.Time(_admin: Player, hour)
	if typeof(hour) ~= "number" or hour ~= hour then return false, "Bad time." end
	Lighting:SetAttribute("ForceClock", math.clamp(hour, 0, 23.99))   -- DayNightCycle reads this
	return true, string.format("Clock set to %02d:%02d.", math.floor(hour), math.floor(hour % 1 * 60))
end

function actions.HoldClock(_admin: Player, on)
	Lighting:SetAttribute("HoldClock", on == true or nil)   -- DayNightCycle stops the clock while set
	return true, on == true and "Day / night cycle paused." or "Day / night cycle running."
end

function actions.HoldWeather(_admin: Player, on)
	RS.Weather:SetAttribute("HoldWeather", on == true or nil)   -- WeatherSystem stops picking the next weather while set
	return true, on == true and "Weather cycle paused: it stays as it is." or "Weather cycle running."
end

-- ================================================================ money: one player (UserId) or everyone ("all")
function actions.Money(admin: Player, who, mode, amount)
	local n = num(amount, 0, MAX_COINS)
	if not n then return false, "Bad amount." end
	if mode ~= "add" and mode ~= "remove" and mode ~= "set" then return false, "Bad mode." end
	local list = who == "all" and Players:GetPlayers() or { target(who) }
	if #list == 0 then return false, "Player not found." end
	for _, p in list do
		local before = Currency.Get(p)
		local after = Currency.Set(p, mode == "set" and n or before + (mode == "add" and n or -n))
		log(p.UserId, string.format("Coins %d -> %d by %s", before, after, admin.Name))
	end
	local verb = mode == "set" and "set to" or (mode == "add" and "+" or "-")
	return true, who == "all" and string.format("Coins %s %d for all %d players.", verb, n, #list)
		or string.format("%s now has %d coins.", list[1].Name, Currency.Get(list[1]))
end

-- ================================================================ levels
-- set level: XP = the total that level needs; its rewards are marked paid (an admin set never pays a fortune out)
function actions.Levels(admin: Player, id, mode, amount)
	local p = target(id)
	local prof = p and Data().Profile(p)
	if not p or not prof then return false, "No profile loaded." end
	local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
	if mode == "addxp" then
		local n = num(amount, 1, 1e8)
		if not n then return false, "Bad amount." end
		Economy().AddXP(p, n, "Admin")
		log(p.UserId, string.format("+%d XP by %s", n, admin.Name))
	elseif mode == "set" or mode == "reset" then
		local lv = mode == "reset" and 1 or num(amount, 1, 1e6)   -- no level cap; 1e6 = a sane admin input
		if not lv then return false, "Bad level." end
		local xp = Econ.XPFor(lv)
		prof.XP, prof.LvPaid = xp, lv
		Data().Touch(p)
		Economy().Push(p)
		log(p.UserId, string.format("Level set to %d by %s", lv, admin.Name))
	else
		return false, "Bad mode."
	end
	return true, string.format("%s is level %d (%d XP).", p.Name, Economy().Level(p), prof.XP)
end

-- ================================================================ diagnostics
function actions.Diagnostics()
	local weather = RS.Weather
	local boats = workspace:FindFirstChild("Boats")
	return true, {
		{ "Players", string.format("%d / %d", #Players:GetPlayers(), Players.MaxPlayers) },
		{ "Uptime", string.format("%d min", math.floor((os.clock() - started) / 60)) },
		{ "Server FPS", string.format("%.0f", 1 / math.max(Stats.HeartbeatTime, 1 / 240)) },
		{ "Physics FPS", string.format("%.0f", workspace:GetRealPhysicsFPS()) },
		{ "Memory", string.format("%.0f MB", Stats:GetTotalMemoryUsageMb()) },
		{ "Instances", tostring(Stats.InstanceCount) },
		{ "Boats at sea", tostring(boats and #boats:GetChildren() or 0) },
		{ "Weather", tostring(weather:GetAttribute("State")) },
		{ "Sea event", (weather:GetAttribute("EventKind") or "") ~= "" and tostring(weather:GetAttribute("EventKind")) or "none" },
		{ "Place version", tostring(game.PlaceVersion) },
		{ "Server id", game.JobId ~= "" and game.JobId:sub(1, 8) or "studio" },
	}
end

function M.Handle(player, action, ...)
	if not M.IsOwner(player) then return false, "Not authorised." end
	local fn = typeof(action) == "string" and actions[action]
	if not fn then return false, "Unknown action." end
	if not READ_ONLY[action] then
		local now = os.clock()
		if lastCall[player.UserId] and now - lastCall[player.UserId] < 0.15 then return false, "Too fast." end
		lastCall[player.UserId] = now
	end
	local ok, res, msg = pcall(fn, player, ...)
	if not ok then
		warn("[Admin]", action, res)
		return false, "Server error."
	end
	return res, msg
end

-- self-check: a non-owner is refused every action, before any of them runs
for name in actions do
	assert(M.Handle({ UserId = 1 }, name) == false, "[Admin] action " .. name .. " ran for a non-owner")
end

function M.Start(announcement: RemoteEvent)
	M.Announcement = announcement
	GlobalLuck.Start(announcement)
	local function joined(p: Player)
		joinedAt[p] = workspace:GetServerTimeNow()
		p:SetAttribute("IsAdmin", M.IsOwner(p))   -- only tells the client to build the panel
		log(p.UserId, "Joined")
		p.Chatted:Connect(function(text)   -- fires with TextChatService too (checked 2026-11-21); filtered before an admin sees it
			local ok, clean = pcall(function()
				return TextService:FilterStringAsync(text:sub(1, 120), p.UserId):GetNonChatStringForBroadcastAsync()
			end)
			log(p.UserId, ok and ('Chatted "' .. clean .. '"') or "Chatted (could not filter)")
		end)
		p.CharacterAdded:Connect(function(char)
			local hum = char:WaitForChild("Humanoid", 10) :: Humanoid?
			if hum then hum.Died:Connect(function() log(p.UserId, "Character reset / died") end) end
		end)
	end
	Players.PlayerAdded:Connect(joined)
	for _, p in Players:GetPlayers() do task.spawn(joined, p) end
	Players.PlayerRemoving:Connect(function(p) joinedAt[p] = nil log(p.UserId, "Left") end)
	task.spawn(function()
		local subscribed = false
		while true do
			if not subscribed then
				subscribed = pcall(function()
					MessagingService:SubscribeAsync(giftTopic, function(msg) deliverGift(msg.Data) end)
				end)
			end
			local ok, history = pcall(function() return giftStore():GetAsync("recent") end)
			if ok and history then
				for _, event in history do deliverGift(event) end
			end
			task.wait(45)
		end
	end)
	-- a muted player who joins another channel stays muted
	TextChatService.DescendantAdded:Connect(function(d)
		if d:IsA("TextSource") and muted[d.UserId] then d.CanSend = false end
	end)
	-- announcements published by other servers
	task.spawn(function()
		pcall(function()
			MessagingService:SubscribeAsync(TOPIC, function(message)
				local d = message.Data
				if typeof(d) == "table" and typeof(d.t) == "string" and d.j ~= game.JobId then announcement:FireAllClients(d.t) end
			end)
		end)
	end)
end

return M
