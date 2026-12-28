--!strict
-- RestaurantSign (2026-12-13, the user: every player gets their own FISH & DINE pier, the restaurant's name is saved and
-- follows them, and the owner can rename it on its sign). The owner of pier "Start<k>" = the player whose attribute Pier
-- == "Start<k>" (MainMenu.server sets it once at join). Each pier's outside lettering (IslandBuilder's Lettering<i> >
-- SurfaceGui > TextLabel, baked into World.Islands.Start<k>) shows:
--   an owner with a custom name -> the name, filtered for everyone each time it is shown (the profile keeps it raw)
--   an owner without one        -> "<DisplayName>'s / FISH & DINE"
--   no owner                    -> the original "FISH & DINE"
-- The shown name goes out as player attribute RestName (one line). The owner's Restaurant window (RestaurantRename.client,
-- its button in the top bar) asks for its contents through RS.RestaurantRenameOpen and sends the name to RS.RestaurantRename.
-- The fish on the sign's crest (2026-12-28, the user): the owner puts any catch from their bag there
-- (RS.RestaurantSignFish), drawn from a saved copy of its look; without one the baked Blue Tang hangs there.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")

-- the remotes first, so clients find them while the rest loads
local renameFn = Instance.new("RemoteFunction")
renameFn.Name = "RestaurantRename"
renameFn.Parent = RS
local openEv = Instance.new("RemoteEvent")
openEv.Name = "RestaurantRenameOpen"
openEv.Parent = RS

local fishFn = Instance.new("RemoteFunction")
fishFn.Name = "RestaurantSignFish"
fishFn.Parent = RS

local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
local MutationLook = require(RS:WaitForChild("MutationLook")) :: any
local Data = require(script.Parent:WaitForChild("FishingData")) :: any
local RestCfg = require(RS:WaitForChild("RestaurantConfig")) :: any

local labels: { [string]: { TextLabel } } = {}     -- pier -> its sign's labels
local original: { [TextLabel]: string } = {}       -- each label's baked text, put back when the pier is free
local gen: { [Player]: number } = {}               -- bumped by every sign write: a slower filter result never wins
local lastRename: { [Player]: number } = {}
local lastFish: { [Player]: number } = {}
local baked: { [string]: Model } = {}              -- pier -> the sign's own fish (IslandBuilder.SignTrim)
local custom: { [string]: Model } = {}             -- pier -> its owner's catch in that fish's place

-- the sign's labels: every TextLabel on the pier's island still reading FISH & DINE (Lettering<i> > SurfaceGui >
-- TextLabel by IslandBuilder, found by text so a renamed part or an extra board still counts). Found once, before any write.
local function labelsOf(pier: string): { TextLabel }
	if labels[pier] then return labels[pier] end
	local world = workspace:FindFirstChild("World")
	local islands = world and world:FindFirstChild("Islands")
	local isl = islands and islands:FindFirstChild(pier)
	local out = {}
	for _, d in isl and isl:GetDescendants() or {} do
		if d:IsA("TextLabel") and d.Text == RestCfg.Default then
			table.insert(out, d)
			original[d] = d.Text
		end
	end
	if #out > 0 then labels[pier] = out else warn("[RestaurantSign] no FISH & DINE sign on " .. pier) end
	return out
end

-- hang a catch on the pier's crest (fish = Restaurant.Fish), or its own fish again (nil)
local function showFish(pier: string, fish: any?)
	local world = workspace:FindFirstChild("World")
	local islands = world and world:FindFirstChild("Islands")
	local isl = islands and islands:FindFirstChild(pier)
	local sign = isl and isl:FindFirstChild("Lettering1")
	if not isl or not sign or not sign:IsA("BasePart") then return end
	baked[pier] = baked[pier] or isl:FindFirstChild("SignFish") :: any
	if custom[pier] then custom[pier]:Destroy() end
	local model: Model? = fish and FishBuilder.Get(fish.Sp)
	custom[pier] = model :: any
	if baked[pier] then baked[pier].Parent = if model then nil else isl end
	if not model then return end
	-- fitted to the crest: from the side, nose to the left; a wide flat one (rays, the turtle) from above, nose up
	local _, size = model:GetBoundingBox()
	local flat = size.X > size.Z * 0.9 and size.Y < size.X * 0.3
	model:ScaleTo(model:GetScale() * (if flat then math.min(4.4 / size.X, 3.3 / size.Z) else math.min(4.4 / size.Z, 3.3 / size.Y)))
	local cf, fit = model:GetBoundingBox()
	MutationLook.Apply(model, fish.Va, math.max(fit.X, fit.Y, fit.Z), nil, nil, fish.Sh == true)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then d.Anchored, d.CanCollide, d.CanQuery, d.CanTouch = true, false, false, false end
	end
	local deep = if flat then fit.Y else fit.X
	local turn = if flat then CFrame.fromMatrix(Vector3.zero, -Vector3.xAxis, -Vector3.zAxis, -Vector3.yAxis) else CFrame.Angles(0, -math.pi / 2, 0)
	-- its far side sinks into the wood, at most 0.7 (the crest is 0.8 thick)
	model:PivotTo(sign.CFrame * CFrame.new(0, 3.4, -0.6 - math.max(0.15, deep / 2 - 0.7)) * turn * cf:ToObjectSpace(model:GetPivot()))
	model.Name = "SignFish"
	model.Parent = isl
end

local function ownerOf(pier: string, except: Player?): Player?
	for _, p in Players:GetPlayers() do
		if p ~= except and p:GetAttribute("Pier") == pier then return p end
	end
	return nil
end

local function oneLine(s: string): string
	return (s:gsub("%s*\n%s*", " "))
end

-- the raw name filtered for everyone, or nil when the filter failed (never fall back to the raw text)
local function filtered(p: Player, raw: string): string?
	local ok, res = pcall(function()
		return TextService:FilterStringAsync(raw, p.UserId, Enum.TextFilterContext.PublicChat):GetNonChatStringForBroadcastAsync()
	end)
	return ok and type(res) == "string" and res or nil
end

local function show(p: Player, pier: string, text: string)
	gen[p] = (gen[p] or 0) + 1
	for _, l in labelsOf(pier) do l.Text = text end
	p:SetAttribute("RestName", oneLine(text))
end

-- the pier back to its baked FISH & DINE, and its room closed (no diners queue for a restaurant nobody runs). Left alone
-- when someone else already holds it: their own apply() wrote the sign.
local function free(pier: string, leaver: Player?)
	if ownerOf(pier, leaver) then return end
	for _, l in labelsOf(pier) do l.Text = original[l] or RestCfg.Default end
	local interiors = workspace:FindFirstChild("Interiors")
	local room = interiors and interiors:FindFirstChild(pier)
	if room then room:SetAttribute("Open", false) end
	showFish(pier, nil)
end

-- the owner's sign from their saved name; re-run on Pier / FishSaving (a locked session's profile swap) and after a rename
local function apply(p: Player)
	local pier = p:GetAttribute("Pier")
	if type(pier) ~= "string" then return end
	local r = Data.Restaurant(p)
	showFish(pier, r and r.Fish)
	local raw = r and r.Name or ""
	local text = RestCfg.DefaultFor(p.DisplayName)
	if raw ~= "" then
		gen[p] = (gen[p] or 0) + 1
		local mine = gen[p]
		local f = filtered(p, raw)
		if not p.Parent or p:GetAttribute("Pier") ~= pier or gen[p] ~= mine then return end
		if f and not f:match("^[#%s]*$") then text = f end
	end
	show(p, pier, text)
end

local function watch(p: Player)
	local had: string? = nil
	local function onPier()
		local pier = p:GetAttribute("Pier")
		if had and had ~= pier then free(had, p) end
		had = type(pier) == "string" and pier or nil
		task.spawn(apply, p)
	end
	p:GetAttributeChangedSignal("Pier"):Connect(onPier)
	p:GetAttributeChangedSignal("FishSaving"):Connect(function() task.spawn(apply, p) end)
	if p:GetAttribute("Pier") ~= nil then onPier() end
end
Players.PlayerAdded:Connect(watch)
for _, p in Players:GetPlayers() do task.spawn(watch, p) end

Players.PlayerRemoving:Connect(function(p: Player)
	local pier = p:GetAttribute("Pier")
	gen[p], lastRename[p], lastFish[p] = nil, nil, nil
	if type(pier) == "string" then free(pier, p) end
end)

-- the owner's window (RestaurantRename.client) opens with what is saved
openEv.OnServerEvent:Connect(function(p: Player)
	local pier = p:GetAttribute("Pier")
	if type(pier) ~= "string" then return end
	local r = Data.Restaurant(p)
	openEv:FireClient(p, pier, r and r.Name or "", r and r.Fish)
end)

-- RS.RestaurantSignFish:InvokeServer(FishId, or "" for the sign's own fish) -> (ok, reason)
fishFn.OnServerInvoke = function(p: Player, id: any): (boolean, string?)
	local pier = p:GetAttribute("Pier")
	if type(pier) ~= "string" then return false, "You don't have a restaurant on this server." end
	if not Data.Ready(p) then return false, "Your progress isn't saving right now, so the sign would be lost." end
	if os.clock() - (lastFish[p] or -math.huge) < 0.4 then return false, "One moment, then try again." end
	lastFish[p] = os.clock()
	local rec = Data.FishRec(p, id)
	if id ~= "" and not rec then return false, "That fish isn't in your bag any more." end
	Data.SetSignFish(p, rec)
	showFish(pier, rec)
	return true
end

-- RS.RestaurantRename:InvokeServer(name) -> (ok, shown name or the reason). The trust boundary: every rule again here.
renameFn.OnServerInvoke = function(p: Player, name: any): (boolean, string)
	local pier = p:GetAttribute("Pier")
	if type(pier) ~= "string" then return false, "You don't have a restaurant on this server." end
	if not Data.Ready(p) then return false, "Your progress isn't saving right now, so a new name would be lost." end
	local raw = RestCfg.CleanName(name)
	if raw == nil then return false, "Use 1 to " .. RestCfg.MaxName .. " letters on one line." end
	local left = RestCfg.Cooldown - (os.clock() - (lastRename[p] or -math.huge))
	if left > 0 then return false, ("Wait %d s before renaming again."):format(math.ceil(left)) end
	lastRename[p] = os.clock()   -- before the filter: it is rate-limited, and a double click must not run it twice
	local text = RestCfg.DefaultFor(p.DisplayName)
	if raw ~= "" then
		local f = filtered(p, raw)
		if not f then return false, "The name check didn't answer. Try again in a moment." end
		if f ~= raw or f:match("^[#%s]*$") then return false, "That name isn't allowed." end
		text = f
	end
	if not p.Parent or p:GetAttribute("Pier") ~= pier or not Data.Ready(p) then return false, "Your restaurant changed. Try again." end
	Data.SetRestaurantName(p, raw)
	show(p, pier, text)
	return true, oneLine(text)
end
