--!strict
-- Keepers: the people standing in the world, built at server start. The merchants (EconomyServer) and the townsfolk
-- (NpcServer, NpcConfig) are the same thing: a real R6 avatar with only its root anchored, so every client can move its
-- joints (MerchantLife: breathing, glances, the head following whoever walks up, the talk turn). Tag "Keeper".
--   Keepers.Build(parent, feet, name, label, look, wear?) -> rig?   feet = the CFrame under its feet, front = -Z;
--                                                                    dressed from NpcConfig.Outfits[name] when it has one
--   Keepers.Dress(rig, pieces)                                       Blender wear by mesh id (NpcWearData), welded to body parts
--   Keepers.Part(parent, cf, size, color, props?) -> Part            a flat-colour piece (Hemi's old cap and apron)
local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local AssetService = game:GetService("AssetService")
local Npc = require(game:GetService("ReplicatedStorage"):WaitForChild("NpcConfig")) :: any

local M = {}

function M.Part(parent: Instance, cf: CFrame, size: Vector3, color: Color3, props: { [string]: any }?): BasePart
	local shape = props and props.Shape
	local p = Instance.new("Part")
	if shape then p.Shape = shape end
	p.Anchored, p.CanCollide, p.CastShadow = true, true, true
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	p.Size, p.CFrame, p.Color = size, cf, color
	for k, v in props or {} do
		if k ~= "Shape" then (p :: any)[k] = v end
	end
	p.Parent = parent
	return p
end

-- welds a loose piece to a body part of the rig (no physics of its own)
local function attach(rig: Model, p: BasePart, to: string)
	local body = rig:FindFirstChild(to)
	if not body or not body:IsA("BasePart") then return end
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.Massless = false, false, false, false, true
	local w = Instance.new("WeldConstraint")
	w.Part0, w.Part1 = body, p
	w.Parent = p
	p.Parent = rig
end
M.Attach = attach

-- look = body colours (Skin, Shirt, Pants); wear = a folder of Blender pieces modelled in place on the figure
-- (World.Islands.<Id>.Wear.W_<name>_<BodyPart>), welded to the body part they were modelled on.
-- With an outfit (NpcConfig.Outfits[name]: catalog face, clothes, accessories) the body is Skin, the island wear is
-- removed (at runtime only) and Dress keeps only the outfit's Props; rig attribute Outfit = true. If that figure fails to build, the
-- plain coloured one is built instead, so a shop or a job never goes missing over one asset.
function M.Build(parent: Instance, feet: CFrame, name: string, label: string, look: { [string]: Color3 }, wear: Instance?): Model?
	local fit = Npc.Outfits[name]
	local function make(dressed: boolean): Model
		local d = Instance.new("HumanoidDescription")
		if dressed then
			local skin = look.Skin
			d.HeadColor, d.TorsoColor = skin, fit.Torso or skin
			d.LeftArmColor, d.RightArmColor, d.LeftLegColor, d.RightLegColor = skin, skin, skin, skin
			d.Face, d.Shirt, d.Pants = fit.Face, fit.Shirt, fit.Pants
			d.HatAccessory, d.HairAccessory = fit.Hat or "", fit.Hair or ""
			d.FaceAccessory, d.NeckAccessory = fit.FaceAcc or "", fit.Neck or ""
		else
			d.HeadColor, d.TorsoColor = look.Skin, look.Shirt
			d.LeftArmColor, d.RightArmColor = look.Arms or look.Shirt, look.Arms or look.Shirt
			d.LeftLegColor, d.RightLegColor = look.Pants, look.Pants
		end
		return Players:CreateHumanoidModelFromDescription(d, Enum.HumanoidRigType.R6)
	end
	local ok, rig = pcall(make, fit ~= nil)
	if fit and not ok then
		warn("[Keepers] " .. name .. "'s outfit failed, plain look instead: " .. tostring(rig))
		fit = nil
		ok, rig = pcall(make, false)
	end
	if not ok or not rig then
		warn("[Keepers] figure not built: " .. tostring(rig))
		return nil
	end
	rig.Name = name
	if fit then rig:SetAttribute("Outfit", true) end
	-- streams in whole: MerchantLife waits for the torso and joints only briefly, and a figure that arrived part by part
	-- (every island one, after a boat trip) stood frozen
	rig.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	local hum = rig:FindFirstChildOfClass("Humanoid")
	if hum then
		hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		hum.EvaluateStateMachine = false
		local animator = hum:FindFirstChildOfClass("Animator")
		if animator then animator:Destroy() end   -- it would reset the joints MerchantLife moves
	end
	for _, d in rig:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored, d.CanCollide = d.Name == "HumanoidRootPart", false
			if d.Parent and d.Parent:IsA("Accessory") then   -- hats and hair: like the Blender wear, no rays or touches
				d.CanQuery, d.CanTouch, d.Massless = false, false, true
			end
		elseif d:IsA("LuaSourceContainer") then
			d:Destroy()
		end
	end
	-- feet on the floor: the root part 3 studs above the spot (the rig's own pivot is not its root part)
	local hrp = rig:FindFirstChild("HumanoidRootPart") :: BasePart?   -- lihfolk-ignore: findfirstchild-chain (nil-checked)
	local target = feet * CFrame.new(0, 3, 0)
	rig:PivotTo(hrp and target * rig:GetPivot():ToObjectSpace(hrp.CFrame):Inverse() or target)
	if wear then
		for _, p in wear:GetChildren() do
			local who, to = p.Name:match("^W_(.-)_(%a+)$")
			if who == name and to and p:IsA("BasePart") then
				if fit then p:Destroy() else attach(rig, p, to) end   -- anchored at the spot: left there it would float in the figure
			end
		end
	end
	local head = rig:FindFirstChild("Head") :: BasePart?   -- lihfolk-ignore: findfirstchild-chain (nil-checked)
	local tag = Instance.new("BillboardGui")
	tag.Name = "NameTag"
	tag.Size, tag.StudsOffset, tag.MaxDistance, tag.LightInfluence = UDim2.fromOffset(240, 44), Vector3.new(0, 2.9, 0), 45, 0
	local function line(text: string, y: number, size: number, color: Color3, font: Font)
		local l = Instance.new("TextLabel")
		l.BackgroundTransparency, l.Text, l.TextSize, l.TextColor3, l.FontFace = 1, text, size, color, font
		l.TextStrokeTransparency, l.TextStrokeColor3 = 0.4, Color3.fromRGB(14, 12, 10)
		l.Position, l.Size = UDim2.fromOffset(0, y), UDim2.new(1, 0, 0, size + 2)
		l.Parent = tag
	end
	line(name, 0, 18, Color3.fromRGB(243, 230, 200), Font.new("rbxasset://fonts/families/Merriweather.json", Enum.FontWeight.Bold))
	line(label:match("^(.-)%s+·") or label, 22, 16, Color3.fromRGB(195, 205, 200), Font.fromEnum(Enum.Font.SourceSansSemibold))
	tag.Parent = head or rig
	rig:SetAttribute("Phase", math.random() * 10)
	rig.Parent = parent
	CollectionService:AddTag(rig, "Keeper")
	return rig
end

-- Blender wear and props by mesh id: pieces = { { Part = "Head" | "Torso" | "Right Arm" | ..., Mesh, Size, CF (in that
-- body part's frame), Color, Material? } }. Loads yield (CreateMeshPartAsync): call it in a task.
function M.Dress(rig: Model, pieces: { any })
	local fit = rig:GetAttribute("Outfit") and Npc.Outfits[rig.Name]
	for _, pc in pieces do
		if fit and not table.find(fit.Props, pc.Name) then continue end   -- the catalog outfit replaced it
		local body = rig:FindFirstChild(pc.Part)
		if not body or not body:IsA("BasePart") then continue end
		local ok, p = pcall(AssetService.CreateMeshPartAsync, AssetService, Content.fromUri(pc.Mesh), { CollisionFidelity = Enum.CollisionFidelity.Box })
		if not ok or not p then
			warn("[Keepers] " .. rig.Name .. ": wear piece not loaded: " .. tostring(p))
			continue
		end
		p.Name = pc.Name or "Wear"
		p.Size, p.Color = pc.Size, pc.Color
		p.Material = pc.Material or Enum.Material.SmoothPlastic
		p.CFrame = body.CFrame * pc.CF
		attach(rig, p, pc.Part)
	end
end

return M
