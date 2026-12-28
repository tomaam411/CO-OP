--!strict
-- SpecialCatch: the discovery moment of a Secret or Divine fish (2026-11-18; config in shared/SpecialFish).
-- On the fishing remote's "Caught" for a tier of rank 8+ (it replaces the normal catch toast for those):
--   * a banner under the top bar: "Secret fish" / "Divine fish" in the tier colour ("first catch" for a new one), the name,
--     its weight and odds, the fish turning in a viewport with its own floating parts and particles (SpecialFX)
--   * a screen flash in the tier colour, a short camera shake (Divine: stronger, two flashes, a longer hold)
--   * a sound: the splash and a deep rumble (Divine: the thunder roll), from the game's existing sound set
-- Non-blocking: no input is taken, the banner never covers the reel controls, and everything is gone after ~5 s.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local F = require(RS:WaitForChild("FishingConfig")) :: any
local UI = require(RS:WaitForChild("UITheme")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
local SpecialFX = require(RS:WaitForChild("SpecialFX")) :: any
local RigClips = require(RS:WaitForChild("FishRigClips")) :: any   -- the fish idles in the banner (its own Blender clip)
local Mutations = require(RS:WaitForChild("Mutations")) :: any   -- (2026-12-10) a 1 in 100,000+ catch of any tier gets this banner too
local FishSizes = require(RS:WaitForChild("FishSizes")) :: any
local CatchOdds = require(RS:WaitForChild("CatchOdds")) :: any
local MutationLook = require(RS:WaitForChild("MutationLook")) :: any
local remote = RS:WaitForChild(F.Remote) :: RemoteEvent
local sounds = RS:WaitForChild("OceanAssets"):WaitForChild("WeatherSounds")
local player = Players.LocalPlayer
local C, new = UI.Color, UI.New
local CENTER = Enum.TextXAlignment.Center

local TIER = {   -- per tier: how loud the moment is
	Secret = { Title = "Secret fish", Flashes = { 0.35 }, Shake = 0.35, ShakeTime = 0.45, Hold = 4.2, Rumble = "ThunderFar", Pitch = 1.5, Vol = 0.5 },
	Divine = { Title = "Divine fish", Flashes = { 0.55, 0.3 }, Shake = 0.7, ShakeTime = 0.9, Hold = 5.2, Rumble = "Thunder", Pitch = 0.85, Vol = 0.7 },
	-- (2026-12-10) by the catch's odds (CatchOdds tier 4 / 5), whatever the species' tier
	Ultra = { Title = "Ultra rare catch", Flashes = { 0.25 }, Shake = 0.25, ShakeTime = 0.4, Hold = 4.5, Rumble = "ThunderFar", Pitch = 1.7, Vol = 0.4 },
	Exceptional = { Title = "Exceptional catch", Flashes = { 0.4, 0.25 }, Shake = 0.5, ShakeTime = 0.7, Hold = 5.5, Rumble = "Thunder", Pitch = 1.1, Vol = 0.55 },
}

local gui = new("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "SpecialCatch", ResetOnSpawn = false, DisplayOrder = 20,
	IgnoreGuiInset = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
local banner = new("Frame", gui, { Name = "Banner", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, -220),
	Size = UDim2.fromOffset(520, 150), BackgroundColor3 = C.deck, BackgroundTransparency = UI.GLASS, Visible = false, Active = false })
if UI.IsPhone() then new("UIScale", banner, { Scale = UI.PhoneScale }) end   -- a phone (2026-12-01): the same scale as the menus
local REST_Y = UI.IsPhone() and 8 or 170   -- (a phone: at the top, under the top bar; at 170 it sat on the hotbar)
new("UICorner", banner, { CornerRadius = UDim.new(0, 8) })
UI.Edge(banner)
local vp = new("ViewportFrame", banner, { Position = UDim2.fromOffset(12, 10), Size = UDim2.fromOffset(170, 130), BackgroundTransparency = 1,
	Ambient = Color3.fromRGB(170, 170, 170), LightColor = Color3.new(1, 1, 1), LightDirection = Vector3.new(-0.4, -1, -0.3) })
local wm = new("WorldModel", vp)
local vcam = Instance.new("Camera")
vcam.FieldOfView = 30
vcam.Parent = vp
vp.CurrentCamera = vcam
local words = new("Frame", banner, { Name = "Words", BackgroundTransparency = 1, Position = UDim2.fromOffset(200, 0), Size = UDim2.new(1, -216, 1, 0) })
new("UIListLayout", words, { SortOrder = Enum.SortOrder.LayoutOrder, VerticalAlignment = Enum.VerticalAlignment.Center, Padding = UDim.new(0, 2) })
local tierL = UI.Label(words, "", 18, C.cream, UI.Font.Label, { LayoutOrder = 1 })
local nameL = UI.Label(words, "", 28, C.cream, UI.Font.Title, { LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 38), TextTruncate = Enum.TextTruncate.AtEnd })
local subL = UI.Label(words, "", 17, C.soft, UI.Font.Body, { LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 18), AutomaticSize = Enum.AutomaticSize.Y,
	TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top })

local flash = Instance.new("ColorCorrectionEffect")
flash.Name = "SpecialCatchFlash"
flash.Parent = Lighting

local function sound(name: string, vol: number, pitch: number)
	local s = sounds:FindFirstChild(name)
	if not (s and s:IsA("Sound")) then return end
	local c = s:Clone()
	local variants = {}
	for id in (s:GetAttribute("Variants") or ""):gmatch("%d+") do table.insert(variants, id) end
	if #variants > 0 then c.SoundId = "rbxassetid://" .. variants[1] end
	c.Volume, c.PlaybackSpeed = vol, pitch
	c.Parent = SoundService
	SoundService:PlayLocalSound(c)
	Debris:AddItem(c, 10)
end

-- the camera shake runs after the camera scripts each frame and only adds a small, fading wobble
local shakeUntil, shakeAmp, shakeLen = 0, 0, 1
RunService:BindToRenderStep("SpecialCatchShake", Enum.RenderPriority.Camera.Value + 2, function()
	local left = shakeUntil - os.clock()
	if left <= 0 then return end
	local k = shakeAmp * (left / shakeLen)
	local cam = workspace.CurrentCamera
	local t = os.clock() * 40
	cam.CFrame *= CFrame.Angles(math.rad(math.noise(t, 1) * k), math.rad(math.noise(t, 2) * k), math.rad(math.noise(t, 3) * k * 0.5))
end)

local token = 0
local shown: Model? = nil
local fx: any = nil
local spin = 0
local rig: { bones: { any }, clip: any, len: number }? = nil
RunService.RenderStepped:Connect(function(dt: number)
	local m = shown
	if not m or not banner.Visible then return end
	spin += dt * 0.6
	local cf, size = m:GetBoundingBox()
	local reach = math.max(size.X, size.Y, size.Z)
	vcam.CFrame = CFrame.new(cf.Position) * CFrame.Angles(0, math.rad(90) + math.sin(spin) * 0.5, 0) * CFrame.Angles(math.rad(-8), 0, 0)
		* CFrame.new(0, 0, reach * 1.7)
	if rig then RigClips.Play(rig.bones, rig.clip, spin / 0.6, rig.len) end
	if fx and m.PrimaryPart then SpecialFX.Step(fx, m.PrimaryPart.CFrame, dt, 0, nil, false) end
end)

local function hide(my: number)
	if my ~= token then return end
	local tw = TweenService:Create(banner, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Position = UDim2.new(0.5, 0, 0, -220) })
	tw.Completed:Connect(function()
		if my ~= token then return end
		banner.Visible = false
		SpecialFX.Detach(fx)
		fx = nil
		if shown then shown:Destroy() end
		shown = nil
	end)
	tw:Play()
end

local function show(data: { [string]: any })
	local tierName = tostring(data.Rarity)
	local ot = CatchOdds.TierOf(tonumber(data.Odds))
	local mu = Mutations.Get(data.Variant)
	local byOdds = Rarity.Get(tierName).Rank < 8   -- (a Secret / Divine keeps its own banner)
	local cfg = byOdds and TIER[ot >= 5 and "Exceptional" or "Ultra"] or TIER[tierName]
	local r = Rarity.Get(tierName)
	local col = byOdds and (mu and Mutations.Tiers[mu.Tier].Color or C.cream) or r.Color
	if not cfg then return end
	token += 1
	local my = token
	SpecialFX.Detach(fx)
	fx = nil
	if shown then shown:Destroy() end
	shown = nil
	local species = tostring(data.Species)
	tierL.Text, tierL.TextColor3 = cfg.Title .. (data.NewSpecies and ", first catch" or ""), col
	nameL.Text = CatchOdds.Title(F.DisplayName(species), data.Size, data.Variant)
	local notes = { FishSizes.FormatKg(tonumber(data.Weight)) .. (data.Odds and ", " .. string.lower(CatchOdds.Format(tonumber(data.Odds))) or "") }
	if data.NewRecord then table.insert(notes, "New record") end
	if data.BagFull then table.insert(notes, "Bag full: logged, then released") end
	if data.Saving == false then table.insert(notes, "Not saved this session") end
	subL.Text = table.concat(notes, "\n")
	local m = FishBuilder.Get(species)
	if m then
		for _, d in m:GetDescendants() do
			if d:IsA("BasePart") then d.Anchored = true end
		end
		m:PivotTo(CFrame.identity)
		m.Parent = wm
		shown = m
		rig = nil
		if m.PrimaryPart and m:GetAttribute("Rig") then
			rig = { bones = RigClips.Bones(species, m.PrimaryPart), clip = RigClips.For(species, m:GetAttribute("Plan") :: string?).Idle,
				len = (m:GetAttribute("BaseLength") or 2.5) :: number }
		end
		local _, size = m:GetBoundingBox()
		fx = SpecialFX.Attach(m, species, math.max(size.X, size.Y, size.Z), true)
		MutationLook.Apply(m, data.Variant, math.max(size.X, size.Y, size.Z), true)
	end
	banner.Visible = true
	banner.Position = UDim2.new(0.5, 0, 0, -220)
	TweenService:Create(banner, TweenInfo.new(0.5, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Position = UDim2.new(0.5, 0, 0, REST_Y) }):Play()
	-- flash(es) in the tier colour, the shake, the sound
	task.spawn(function()
		for _, b in cfg.Flashes do
			flash.TintColor = Color3.new(1, 1, 1):Lerp(col, 0.5)
			flash.Brightness = b
			TweenService:Create(flash, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 }):Play()
			task.wait(0.5)
		end
		flash.TintColor = Color3.new(1, 1, 1)
	end)
	shakeUntil, shakeAmp, shakeLen = os.clock() + cfg.ShakeTime, cfg.Shake, cfg.ShakeTime
	sound("Splash", 0.6, 1.2)
	sound(cfg.Rumble, cfg.Vol, cfg.Pitch)
	task.delay(cfg.Hold, hide, my)
end

remote.OnClientEvent:Connect(function(kind: any, data: any)
	if kind ~= "Caught" or typeof(data) ~= "table" then return end
	if Rarity.Get(data.Rarity).Rank < 8 and CatchOdds.TierOf(tonumber(data.Odds)) < 4 then return end
	task.delay(Rarity.Get(data.Rarity).Rank < 8 and (F.LandLift + 0.4) or 0.6, show, data)   -- (an odds banner after the catch line pops)   -- the same beat the normal toast waits for the fish to lift out of the water
end)
