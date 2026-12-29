--!strict
-- Vlastní plavání (bez terénní vody – moře kreslí Ocean3DClient, terénní voda je pryč).
-- Voda = všechno pod hladinou (WATER_LEVEL), pokud nestojíš na zemi v mělčině.
--  * U hladiny: plaveš po hladině, hlava venku, lehce se houpeš. Mezerník = výskok (na molo / břeh).
--  * Ctrl nebo C = potopit se. Pod vodou neutrální vztlak: visíš, kde jsi.
--    WASD / kamera = pohyb, mezerník = nahoru, Ctrl/C = dolů. Když vyplaveš k hladině, zase plaveš po ní.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local CaveWater = require(game:GetService("ReplicatedStorage"):WaitForChild("CaveWater")) :: any   -- the Gloamfen swamp: swim at its surface
local SwimmerGroup = require(game:GetService("ReplicatedStorage"):WaitForChild("Boats"):WaitForChild("SwimmerGroup"))
local SwimMath = require(game:GetService("ReplicatedStorage"):WaitForChild("SwimMath"))
local Disasters = require(game:GetService("ReplicatedStorage"):WaitForChild("Disasters"))

local FLOAT_DEPTH = 1.7       -- jak hluboko je HumanoidRootPart při plavání na hladině
local SPEED_FACTOR = 0.85     -- rychlost pod vodou (x WalkSpeed)
local SURFACE_SPEED = 0.75    -- rychlost na hladině (x WalkSpeed)
local VERTICAL_SPEED = SwimMath.VERTICAL_SPEED
local START_RATE, GLIDE_RATE = 6, 3   -- 1/s: how fast a stroke takes hold, and how slowly the glide after it dies
local FORCE_ACCEL = 1500      -- studs/s^2 the swim force can give your own mass: a hull, rock or pier always wins against it
local BOB = 0.1               -- the float's own slow rise and fall (studs)
local JUMP_OUT_SPEED = 42     -- výskok z vody
local WADE_SLOW = 0.45        -- brodění: o kolik se zpomalíš, když jsi ve vodě po pás (0..1)
local WADE_DEPTH = 3.5        -- hloubka vody u nohou, kdy je zpomalení naplno (studs)
local STAND_DEPTH = 4.2       -- když plaveš a dno je mělčeji než tohle, postavíš se
local WADE_OUT = 2            -- on foot until the root is this far under (seabed ~5 deep), so a wave does not flip swim / stand

local player = Players.LocalPlayer
local conn

-- ================================================================ touch screens (2026-12-01, the user: "when in water your jump
-- button disappears"). Swimming turns the Jumping state off (SWIM_BLOCK below), and Roblox hides its jump button with
-- it, so a phone player could neither surface, jump out nor dive. In the water a touch screen gets the same button in
-- the same place instead (UP: swim up, at the surface jump out: the Space key's job) and a smaller one above it (DIVE:
-- the C / Ctrl key's job). Both hide while a menu is open (UITheme.MenuShown turns the touch controls off).
local GuiService = game:GetService("GuiService")
local SPRITE = "rbxasset://textures/ui/Input/TouchControlsSheetV2.png"   -- Roblox's own jump button art (up arrow in a ring)
local UP_RECT, UP_PRESSED = Vector2.new(1, 146), Vector2.new(146, 146)
local touchUp, touchDown = false, false
local swimGui: ScreenGui? = nil
local upB: ImageButton, downB: ImageButton
local function holdButton(b: ImageButton, set: (boolean) -> ())
	b.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
			set(true)
			b.ImageRectOffset = UP_PRESSED
			local c
			c = i.Changed:Connect(function()
				if i.UserInputState == Enum.UserInputState.End or i.UserInputState == Enum.UserInputState.Cancel then
					c:Disconnect()
					set(false)
					b.ImageRectOffset = UP_RECT
				end
			end)
		end
	end)
end
local function makeSwimGui()
	local g = Instance.new("ScreenGui")
	g.Name, g.ResetOnSpawn, g.DisplayOrder, g.Enabled = "SwimControls", false, 1, false
	upB = Instance.new("ImageButton")
	upB.Name, upB.Image, upB.ImageRectOffset, upB.ImageRectSize = "Up", SPRITE, UP_RECT, Vector2.new(144, 144)
	upB.BackgroundTransparency, upB.AutoButtonColor = 1, false
	upB.Parent = g
	downB = upB:Clone()
	downB.Name, downB.Rotation = "Dive", 180   -- the same arrow, pointing down
	downB.Parent = g
	holdButton(upB, function(v) touchUp = v end)
	holdButton(downB, function(v) touchDown = v end)
	g.Parent = player:WaitForChild("PlayerGui")
	return g
end
-- shown while swimming on a touch screen; the UP button takes the hidden jump button's exact place and size
local function showSwimButtons(on: boolean)
	if not UIS.TouchEnabled then return end
	local tg = player.PlayerGui:FindFirstChild("TouchGui")
	on = on and tg ~= nil and GuiService.TouchControlsEnabled and player:GetAttribute("OpenMenu") == nil
	if on and not swimGui then swimGui = makeSwimGui() end
	if not swimGui then return end
	if on and not swimGui.Enabled then
		local tgui = tg :: ScreenGui
		swimGui.ScreenInsets, swimGui.IgnoreGuiInset = tgui.ScreenInsets, tgui.IgnoreGuiInset   -- the same coordinates as the jump button
		local jb = tgui:FindFirstChild("JumpButton", true)
		local pos, size = Vector2.new(0, 0), 70
		if jb and jb:IsA("GuiObject") and jb.AbsoluteSize.X > 0 then
			pos, size = jb.AbsolutePosition, jb.AbsoluteSize.X
		else
			local v = workspace.CurrentCamera.ViewportSize
			pos = Vector2.new(v.X - size - 25, v.Y - size - 80)
		end
		upB.Position, upB.Size = UDim2.fromOffset(pos.X, pos.Y), UDim2.fromOffset(size, size)
		local d = math.floor(size * 0.74)
		downB.Position, downB.Size = UDim2.fromOffset(pos.X + (size - d) / 2 - size * 0.2, pos.Y - d - 10), UDim2.fromOffset(d, d)
	end
	if swimGui.Enabled ~= on then
		swimGui.Enabled = on
		if not on then touchUp, touchDown = false, false end
	end
end

local SWIM_BLOCK = {
	Enum.HumanoidStateType.Jumping, Enum.HumanoidStateType.Freefall,
	Enum.HumanoidStateType.FallingDown, Enum.HumanoidStateType.Running,
	Enum.HumanoidStateType.Landed, Enum.HumanoidStateType.Climbing,
	Enum.HumanoidStateType.GettingUp, Enum.HumanoidStateType.Ragdoll,
}
local function setSwimStates(hum, swimming)
	for _, s in ipairs(SWIM_BLOCK) do hum:SetStateEnabled(s, not swimming) end
end

-- the hitbox of the fish that holds you, if any
local function grabbedBy(): BasePart?
	local till = player:GetAttribute("Grabbed")
	if typeof(till) ~= "number" or till <= workspace:GetServerTimeNow() then return nil end
	local folder = workspace:FindFirstChild("Fish")
	for _, m in folder and folder:GetChildren() or {} do
		if m:GetAttribute("Grabbing") == player.UserId then
			local box = m:FindFirstChild("Hitbox")
			if box and box:IsA("BasePart") then return box end
		end
	end
	return nil
end

local function bind(char)
	if conn then conn:Disconnect() end
	showSwimButtons(false)   -- a new life starts on land
	local hum = char:WaitForChild("Humanoid")
	local root = char:WaitForChild("HumanoidRootPart")
	local att = Instance.new("Attachment")
	att.Name = "SwimAttachment"
	att.Parent = root
	local lv = Instance.new("LinearVelocity")
	lv.Name = "SwimVelocity"
	lv.Attachment0 = att
	lv.RelativeTo = Enum.ActuatorRelativeTo.World
	lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	lv.MaxForce = 0   -- set from the body's mass while swimming: an unlimited force squeezed you into hulls and rocks, which then threw you out
	lv.Enabled = false
	lv.Parent = root

	local inWater = false
	local diving = false        -- pod hladinou (ne na hladině)
	local cur = Vector3.zero
	local jumpCooldown = 0
	local waveVy, lastSurf, lastPos = 0, nil :: number?, Vector3.zero   -- how fast the sea rises under you
	local deckPush, deckPushT = Vector3.zero, 0   -- inboard push of a jump onto a boat, held for its airtime
	local deckAfter: Vector3? = nil               -- DeckJumpLift boats: the push from the apex down (up first)
	local wadeMod = 1
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = {char, workspace:WaitForChild("Boats", 5)}   -- swimmers pass through hulls: no floor, no ceiling
	rayParams.IgnoreWater = true
	rayParams.RespectCanCollide = true
	-- is there ground shallow enough to stand on, within reach of the feet (R6 has HipHeight 0: its legs are 2 studs)
	local function footing(surf: number): boolean
		local legs = hum.RigType == Enum.HumanoidRigType.R6 and 2 or hum.HipHeight
		local hit = workspace:Raycast(root.Position, Vector3.new(0, -(legs + root.Size.Y / 2 + 0.8), 0), rayParams)
		if not hit or hit.Position.Y <= surf - STAND_DEPTH then return false end
		local m = hit.Instance:FindFirstAncestorOfClass("Model")
		return not (m and m:FindFirstChildOfClass("Humanoid"))   -- not on another swimmer
	end
	char:SetAttribute("Wading", 0)
	local function setWade(m)
		if math.abs(m - wadeMod) > 0.005 then
			hum.WalkSpeed = hum.WalkSpeed / wadeMod * m
			wadeMod = m
		end
	end
	char:SetAttribute("InWater", false)
	char:SetAttribute("Underwater", false)

	local function leave(jumping: boolean?)
		showSwimButtons(false)
		inWater, diving = false, false
		lv.Enabled = false
		setSwimStates(hum, false)
		if hum.Health > 0 and not hum.SeatPart and not jumping then
			root.AssemblyAngularVelocity = Vector3.zero
			hum:ChangeState(Enum.HumanoidStateType.Running)   -- upright at once (with no floor it turns into Freefall by itself)
		end
		char:SetAttribute("InWater", false)
		char:SetAttribute("Underwater", false)
	end

	conn = RunService.Heartbeat:Connect(function(dt)
		if hum.Health <= 0 then if inWater then leave() end return end
		-- sedí v lodi (nebo na sedadle): plavání nepřebírat, i když loď spadne do vlny
		if hum.SeatPart then if inWater then leave() end return end
		jumpCooldown -= dt
		if deckPushT > 0 then
			deckPushT -= dt
			-- Humanoid air control brakes horizontal speed without input; keep the push unless the player steers
			if hum.MoveDirection.Magnitude < 0.1 and hum.FloorMaterial == Enum.Material.Air then
				local v = root.AssemblyLinearVelocity
				local p = (deckAfter and v.Y <= 0) and deckAfter or deckPush
				root.AssemblyLinearVelocity = Vector3.new(p.X, v.Y, p.Z)
			end
		end
		local y = root.Position.Y
		local surf = CaveWater.SwimSurface(root.Position)   -- skutečná hladina (i obří vlny; v jeskyni Gloamfen její voda)
		local standing = hum.FloorMaterial ~= Enum.Material.Air and y > surf - (inWater and FLOAT_DEPTH - 0.3 or WADE_OUT)

		if not inWater then
			-- brodění v mělčině: podle toho, jak hluboko jsou nohy ve vodě
			local surfaceH = surf
			local feet = y - (hum.HipHeight + root.Size.Y / 2)
			local sub = math.clamp((surfaceH - feet) / WADE_DEPTH, 0, 1)
			if char:GetAttribute("Wading") ~= sub then char:SetAttribute("Wading", sub) end
			setWade(1 - WADE_SLOW * sub)
			-- jumpCooldown only holds while you still rise: a jump blocked from above must not drop you through the water
			local v = root.AssemblyLinearVelocity
			if SwimMath.InWater(false, y - surf, standing) and (jumpCooldown <= 0 or v.Y < 2)
				and not footing(surf)
				and (SwimmerGroup.IsOn(char) or not SwimmerGroup.OnDeck(root, hum, surf)) then   -- a deck a swell washes over is still a deck
				setWade(1)
				char:SetAttribute("Wading", 0)
				inWater = true
				-- pád/skok do vody = vždycky vyplaveš na hladinu; pod vodou zůstaneš jen když se tam objevíš (spawn, teleport)
				diving = y < surf - 8 and math.abs(v.Y) < 5
				cur = SwimMath.Cap(v, SwimMath.ENTRY_SPEED)
				if not root.Anchored then root.AssemblyLinearVelocity = cur end
				waveVy, lastSurf, deckPushT = 0, nil, 0
				char:SetAttribute("Knockback", nil)
				lv.VectorVelocity = cur
				lv.Enabled = true
				setSwimStates(hum, true)
				char:SetAttribute("InWater", true)
			else
				return
			end
		end

		lv.MaxForce = root.AssemblyMass * FORCE_ACCEL
		if root.Anchored then   -- a menu or a scene holds the body: do not save up speed for when it lets go
			cur, lastSurf = Vector3.zero, nil
			lv.VectorVelocity = cur
			char:SetAttribute("Underwater", diving)
			return
		end
		-- pushed out of something solid (a hull, a pier): the push may move you, never throw you
		local v = root.AssemblyLinearVelocity
		if v.Magnitude > SwimMath.MAX_SPEED or v ~= v then root.AssemblyLinearVelocity = SwimMath.Cap(v, SwimMath.MAX_SPEED) end
		local spin = root.AssemblyAngularVelocity
		if spin.Magnitude > 30 or spin ~= spin then root.AssemblyAngularVelocity = SwimMath.Cap(spin, 30) end

		-- held by a big fish (FishSpawner: Player attribute Grabbed, the fish model's Grabbing = your UserId): you go
		-- where its mouth goes until GrabMinigame gets you loose
		local held = grabbedBy()
		if held then
			diving = true
			local mouth = held.CFrame * Vector3.new(0, 0, -held.Size.Z * 0.5 - 1.5)
			local pull = (mouth - root.Position) * 6
			if pull.Magnitude > 45 then pull = pull.Unit * 45 end
			cur = pull
			lastSurf = nil
			lv.VectorVelocity = cur
			char:SetAttribute("Underwater", true)
			return
		end

		-- vylezení: stojíš na zemi v mělčině nebo jsi nad hladinou
		if not SwimMath.InWater(true, y - surf, standing) then leave() return end
		-- doplaval jsi do mělčiny: postav se (ne plavat po dně)
		if not diving and footing(surf) then leave() return end

		if hum:GetState() ~= Enum.HumanoidStateType.Swimming then
			hum:ChangeState(Enum.HumanoidStateType.Swimming)
		end

		showSwimButtons(true)
		local typing = UIS:GetFocusedTextBox() ~= nil   -- a "c" in the chat must not dive you
		local upKey = (not typing and UIS:IsKeyDown(Enum.KeyCode.Space)) or touchUp or char:GetAttribute("LiftOut") == true   -- LiftOut: a friend hauls you aboard (Social)
		local downKey = (not typing and (UIS:IsKeyDown(Enum.KeyCode.LeftControl) or UIS:IsKeyDown(Enum.KeyCode.C))) or touchDown
		-- houpe se na vlnách: the float moves with the sea instead of chasing it (a teleport is not a wave)
		if lastSurf and (root.Position - lastPos).Magnitude < SwimMath.MAX_SPEED * dt + 3 then
			local rise = math.clamp((surf - lastSurf) / math.max(dt, 1 / 240), -SwimMath.WAVE_MAX, SwimMath.WAVE_MAX)
			waveVy = SwimMath.Ease(waveVy, rise, 12, dt)
		end
		lastSurf, lastPos = surf, root.Position
		local surfaceY = surf - FLOAT_DEPTH + BOB * math.sin(os.clock() * 1.7)
		local hRate = hum.MoveDirection.Magnitude > 0.05 and START_RATE or GLIDE_RATE
		-- the cave swamp is surface swimming only: its film is one face (unseen from below) and the camera stays above it
		local cave = CaveWater.At(root.Position) ~= nil
		if cave then diving = false end

		if diving then
			-- pod vodou: neutrální vztlak
			local target = hum.MoveDirection * hum.WalkSpeed * SPEED_FACTOR
			-- the keys, or swimming forward while looking steeply up / down
			local look = workspace.CurrentCamera.CFrame.LookVector
			local flat = Vector3.new(look.X, 0, look.Z)
			local forward = flat.Magnitude > 0.01 and hum.MoveDirection:Dot(flat.Unit) or 0
			local up = math.clamp((upKey and 1 or 0) - (downKey and 1 or 0) + SwimMath.LookRise(look.Y, forward), -1, 1)
			if y > surfaceY - 0.3 and up >= 0 then diving = false end
			local h = SwimMath.Ease(cur, target, hRate, dt)
			cur = Vector3.new(h.X, SwimMath.Ease(cur.Y, up * VERTICAL_SPEED, up ~= 0 and START_RATE or GLIDE_RATE, dt), h.Z)
		else
			-- na hladině
			if downKey and not cave then
				diving = true
			elseif upKey and jumpCooldown <= 0 and math.abs(y - surfaceY) < 0.8
				and not workspace:Raycast(root.Position, Vector3.new(0, 3.5, 0), rayParams) then   -- not up into a pier's underside
				-- výskok z vody
				leave(true)
				char:SetAttribute("LiftOut", nil)
				jumpCooldown = 0.3
				-- next to / under a boat the jump is just high enough to land on its deck
				local v = root.AssemblyLinearVelocity
				local deck, air, after = SwimmerGroup.DeckJump(root, hum, JUMP_OUT_SPEED)
				if deck then deckPush, deckPushT, deckAfter = deck, air, after end
				root.AssemblyLinearVelocity = deck
					or Vector3.new(v.X, JUMP_OUT_SPEED, v.Z)
				hum:ChangeState(Enum.HumanoidStateType.Jumping)
				return
			end
			local target = hum.MoveDirection * hum.WalkSpeed * SURFACE_SPEED
			local h = SwimMath.Ease(cur, target, hRate, dt)
			cur = Vector3.new(h.X, SwimMath.Ease(cur.Y, SwimMath.FloatVy(y, surfaceY, waveVy), SwimMath.SURFACE_RATE, dt), h.Z)
		end
		-- one-shot shove from a fish bite (BiteFeedback sets it; the swim steering eases it back out)
		local kick = char:GetAttribute("Knockback")
		if typeof(kick) == "Vector3" then
			cur = SwimMath.Cap(cur + kick, SwimMath.MAX_SPEED)
			char:SetAttribute("Knockback", nil)
		end
		lv.VectorVelocity = cur + Disasters.Current(root.Position)   -- a maelstrom or tornado carries you along
		char:SetAttribute("Underwater", diving)
	end)
end
if player.Character then task.spawn(bind, player.Character) end
player.CharacterAdded:Connect(bind)
