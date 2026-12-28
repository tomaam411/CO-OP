--!strict
-- BoatCamera: vlastní kamera pro řidiče lodi (nahrazuje výchozí Roblox kameru jen když sedíš na lodi).
-- Proč: výchozí kamera sleduje postavu na houpající se fyzikální lodi a její kolize (Popper) se u ostrovů/skal
-- neustále přibližuje a oddaluje -> škubání. Tady je ohnisko vyhlazené, vlny se odfiltrují, kolize s krajinou
-- se řeší s hysterezí (rychlé přiblížení, pomalé vrácení) a nástup / výstup z lodi se plynule prolíná.
-- Ovládání: pravé tlačítko myši = rozhlížení, kolečko = přiblížení, pravá páčka / dotykové tažení.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Ocean = require(ReplicatedStorage:WaitForChild("OceanCore")) :: any
local Configs = require(ReplicatedStorage:WaitForChild("Boats"):WaitForChild("BoatConfig")) :: any

local player = Players.LocalPlayer
local cam = workspace.CurrentCamera :: Camera

-- ladění
local MIN_DIST = 7
local MAX_DIST = 45
local DEFAULT_DIST = 22
local PITCH_MIN = math.rad(-6)
local PITCH_MAX = math.rad(70)
local DEFAULT_PITCH = math.rad(20)
local FOCUS_UP = 3.5          -- ohnisko nad středem lodi
local REF_LENGTH = 22         -- délka lodi, pro kterou platí vzdálenosti výše; větší lodě je násobí (size)
local FOCUS_RATE_XZ = 14      -- jak rychle ohnisko sleduje loď (vodorovně)
local FOCUS_RATE_Y = 3.2      -- svisle pomaleji -> vlny kameru nehoupou
local HEADING_RATE = 2.5      -- jak rychle se kamera natáčí za kurzem lodi
local PULL_IN_RATE = 9        -- přiblížení při překážce (rychle, ale plynule)
local RELEASE_RATE = 1.6      -- vrácení po uvolnění překážky (pomalu, žádné "pumpování")
local CAM_RADIUS = 0.7
local MIN_ABOVE_WATER = 2.2   -- kamera nikdy pod hladinu (žádné blikání podvodních efektů)
local MOUSE_SENS = 0.0035
local PAD_SENS = 2.4
local BLEND_IN = 0.7
local BLEND_OUT = 0.45
local LOST_GRACE = 0.3            -- jak dlouho smí SeatPart chybět, než kameru vrátíme výchozí
local MIN_OBSTACLE_SIZE = 4       -- menší překážky (lana, úlomky) kameru nepřibližují
local LIFT_MAX = math.rad(35)     -- kolik navíc smí kamera stoupnout nad překážku
local LIFT_UP_RATE = 3.5
local LIFT_DOWN_RATE = 0.8

type Mode = "off" | "in" | "settle"

local mode: Mode = "off"
local blend = 0
local startCF = CFrame.identity
local focus = Vector3.zero
local heading = Vector3.new(0, 0, -1)
local yawOff = 0
local pitch = DEFAULT_PITCH
local size = 1                -- Length / REF_LENGTH řízené lodi (nikdy pod 1: malé lodě beze změny)
local wantDist = DEFAULT_DIST
local curDist = DEFAULT_DIST
local lastCF = CFrame.identity
local prevCF = CFrame.identity   -- finální kamera z minulého snímku (začátek plynulého nástupu)
local settleT = 0
local settleFrom = CFrame.identity
local lostT = 0
local lastRoot: BasePart? = nil
local lift = 0   -- o kolik kamera sama zvedá úhel, když ji překáží terén (ostrov, skála)

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true
rayParams.RespectCanCollide = true

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

local function rate(dt: number, r: number): number
	return 1 - math.exp(-dt * r)
end

-- vrátí loď, kterou právě řídím (jinak nil)
local function getBoat(): (BasePart?, Humanoid?)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum then return nil, nil end
	local seat = hum.SeatPart
	if not seat or not (seat:IsA("VehicleSeat") or seat:IsA("Seat")) then return nil, hum end   -- řidič i spolucestující
	local boats = workspace:FindFirstChild("Boats")
	local boat = seat:FindFirstAncestorOfClass("Model")
	if not boats or not boat or boat.Parent ~= boats then return nil, hum end
	local root = boat:FindFirstChild("Root", true)
	if root and root:IsA("BasePart") then return root, hum end
	return seat, hum
end

local function updateIgnore()
	local list: {Instance} = {}
	for _, p in Players:GetPlayers() do
		if p.Character then table.insert(list, p.Character) end
	end
	local boats = workspace:FindFirstChild("Boats")
	if boats then table.insert(list, boats) end
	local ocean = workspace:FindFirstChild("Ocean3D")
	if ocean then table.insert(list, ocean) end
	rayParams.FilterDescendantsInstances = list
end

-- jak daleko od ohniska je volno ve směru kamery (kolize jen s pevnou krajinou: ostrovy, skály, mola)
local function clearDistance(from: Vector3, dir: Vector3, dist: number): number
	updateIgnore()
	local ignore = rayParams.FilterDescendantsInstances
	-- drobné překážky (lana, úlomky, pláště) přeskočíme, kameru přibližuje jen skutečný terén
	for _ = 1, 4 do
		local ok, hit = pcall(function()
			return workspace:Spherecast(from, CAM_RADIUS, dir * dist, rayParams)
		end)
		local res: RaycastResult?
		if ok then
			res = hit :: RaycastResult?
		else
			res = workspace:Raycast(from, dir * dist, rayParams)
		end
		if not res then
			rayParams.FilterDescendantsInstances = ignore
			return dist
		end
		local inst = res.Instance
		if not inst:IsA("BasePart") or inst:IsA("Terrain") or inst.Size.Magnitude >= MIN_OBSTACLE_SIZE then
			rayParams.FilterDescendantsInstances = ignore
			return math.clamp(res.Distance, 2.2, dist)
		end
		local more = table.clone(ignore)
		table.insert(more, inst)
		ignore = more
		rayParams.FilterDescendantsInstances = ignore
	end
	return dist
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function enter(root: BasePart)
	mode = "in"
	blend = 0
	-- začínáme od kamery z minulého snímku: výchozí kamera se při usednutí už stihla poskočit za postavou
	startCF = prevCF
	cam.CameraType = Enum.CameraType.Scriptable
	focus = prevCF.Position + prevCF.LookVector * DEFAULT_DIST
	local fwd = flat(root.CFrame.LookVector)
	if fwd.Magnitude > 0.1 then heading = fwd.Unit end
	yawOff = 0
	pitch = DEFAULT_PITCH
	local cfg = root.Parent and Configs[root.Parent:GetAttribute("BoatType")]
	size = math.max(1, (cfg and cfg.Length or REF_LENGTH) / REF_LENGTH)
	wantDist = DEFAULT_DIST * size
	curDist = wantDist
	lift = 0
	lostT = 0
end

-- výstup: hned předáme řízení výchozí kameře, ale její první snímky prolnáme z mé poslední pozice,
-- takže se kamera nepřeskočí (výchozí kamera si bere vlastní vzdálenost/výšku)
local function leave(hum: Humanoid?)
	mode = "settle"
	settleT = 0
	settleFrom = cam.CFrame
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	if hum then cam.CameraSubject = hum end
	cam.CameraType = Enum.CameraType.Custom
end

local function step(dt: number)
	dt = math.min(dt, 0.1)
	local root, hum = getBoat()

	-- při nasedání / vysedání se SeatPart na chvilku ztratí; bez prodlevy by se kamera přepínala sem a tam (cukání)
	if root then lostT = 0 elseif mode == "in" then lostT += dt end
	if root and mode ~= "in" then enter(root) end
	if not root and mode == "in" and lostT >= LOST_GRACE then leave(hum) end
	if not root and mode == "in" then root = lastRoot end
	if root then lastRoot = root end

	if mode == "off" then
		prevCF = cam.CFrame
		return
	end

	if mode == "settle" then
		-- cam.CFrame je teď výchozí kamera (běží před námi); prolneme ji z mé poslední pozice
		settleT += dt / BLEND_OUT
		cam.CFrame = settleFrom:Lerp(cam.CFrame, smooth(settleT))
		prevCF = cam.CFrame
		if settleT >= 1 then mode = "off" end
		return
	end

	-- mode == "in"
	local r = root :: BasePart

	-- ohnisko: vodorovně rychle, svisle pomalu (odfiltruje houpání na vlnách)
	local target = r.Position + Vector3.new(0, FOCUS_UP * size, 0)
	-- 2026-12-28: the edge fog took the boat across the map (VoidServer): go with it in the same frame, no flight over
	local jump = flat(target - focus)
	if blend > 0 and jump.Magnitude > 400 then
		focus += jump
		startCF += jump
	end
	local ax, ay = rate(dt, FOCUS_RATE_XZ), rate(dt, FOCUS_RATE_Y)
	focus = Vector3.new(
		focus.X + (target.X - focus.X) * ax,
		focus.Y + (target.Y - focus.Y) * ay,
		focus.Z + (target.Z - focus.Z) * ax
	)

	-- kurz lodi (bez náklonu), kamera se za ním natáčí s mírným zpožděním
	local fwd = flat(r.CFrame.LookVector)
	if fwd.Magnitude > 0.25 then
		local goal = fwd.Unit
		local mixed = heading:Lerp(goal, rate(dt, HEADING_RATE))
		if mixed.Magnitude > 0.05 then heading = mixed.Unit else heading = goal end
	end

	-- vstup: pravá páčka gamepadu
	for _, st in UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1) do
		if st.KeyCode == Enum.KeyCode.Thumbstick2 then
			local p = st.Position
			if p.Magnitude > 0.15 then
				yawOff -= p.X * PAD_SENS * dt
				pitch = math.clamp(pitch + p.Y * PAD_SENS * dt, PITCH_MIN, PITCH_MAX)
			end
		end
	end
	if UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition
	else
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	end

	-- směr od ohniska ke kameře (lift = kamera sama stoupá nad překážku, místo aby se tiskla dovnitř terénu)
	local fwdDir = (CFrame.lookAt(Vector3.zero, heading) * CFrame.Angles(0, yawOff, 0)).LookVector
	local p = math.min(pitch + lift, math.rad(82))
	local offDir = -fwdDir * math.cos(p) + Vector3.yAxis * math.sin(p)

	-- kolize s krajinou: blíž rychle (ale ne skokově), zpět pomalu
	local clear = clearDistance(focus, offDir, wantDist)
	if clear < curDist then
		curDist += (clear - curDist) * rate(dt, PULL_IN_RATE)
	else
		curDist += (clear - curDist) * rate(dt, RELEASE_RATE)
	end
	local squeeze = clear < wantDist * 0.7 and (1 - clear / (wantDist * 0.7)) * LIFT_MAX or 0
	lift += (squeeze - lift) * rate(dt, squeeze > lift and LIFT_UP_RATE or LIFT_DOWN_RATE)

	local pos = focus + offDir * curDist
	local minY = (Ocean.WATER_LEVEL :: number) + MIN_ABOVE_WATER
	if pos.Y < minY then pos = Vector3.new(pos.X, minY, pos.Z) end

	local cf = CFrame.lookAt(pos, focus)
	if blend < 1 then
		blend = math.min(blend + dt / BLEND_IN, 1)
		cf = startCF:Lerp(cf, smooth(blend))
	end
	cam.CFrame = cf
	cam.Focus = CFrame.new(focus)
	lastCF = cf
end

UserInputService.InputChanged:Connect(function(input: InputObject, processed: boolean)
	if mode ~= "in" then return end
	if input.UserInputType == Enum.UserInputType.MouseMovement then
		if UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
			yawOff -= input.Delta.X * MOUSE_SENS
			pitch = math.clamp(pitch + input.Delta.Y * MOUSE_SENS, PITCH_MIN, PITCH_MAX)
		end
	elseif input.UserInputType == Enum.UserInputType.MouseWheel and not processed then
		wantDist = math.clamp(wantDist - input.Position.Z * 2.5 * size, MIN_DIST, MAX_DIST * size)
	end
end)

-- 2026-12-14 (phone bug: camera spun while accelerating): TouchPan counted the thumbstick (throttle) finger too, so
-- pushing the stick turned the camera. Now only a touch that BEGAN unprocessed (not on the thumbstick, jump button
-- or any GUI) turns the camera, and only by its own delta - same rule as Roblox's own camera module.
local camTouch: InputObject? = nil
UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if input.UserInputType == Enum.UserInputType.Touch and not processed and not camTouch then camTouch = input end
end)
UserInputService.InputChanged:Connect(function(input: InputObject)
	if input ~= camTouch or mode ~= "in" then return end
	yawOff -= input.Delta.X * MOUSE_SENS * 1.2
	pitch = math.clamp(pitch + input.Delta.Y * MOUSE_SENS * 1.2, PITCH_MIN, PITCH_MAX)
end)
UserInputService.InputEnded:Connect(function(input: InputObject)
	if input == camTouch then camTouch = nil end
end)

RunService:BindToRenderStep("BoatCamera", Enum.RenderPriority.Camera.Value + 1, step)

-- po respawnu nebo když se kamera objekt vymění
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	cam = workspace.CurrentCamera :: Camera
end)
