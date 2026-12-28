--!strict
-- DinerIcon (2026-12-10, the user: "ke každé objednávce dej ikonku toho, kdo si to objednal"): a round portrait of the
-- diner an order ticket is for. A copy of their model, dressed and coloured as they sit now, in a ViewportFrame, seen
-- from the front. Used by the orders strip and the rail slips (OrderTickets) and by the kitchen's recipe sheet
-- (CookingClient). Drawn once: a static picture, it costs a ViewportFrame nothing after its first frame.
-- A ticket (CustomerServer addTicket) sits in <room>.Tickets with Cust = the diner's id; the diner is <room>.Customers.C<id>.
local M = {}

local DROP = { ProximityPrompt = true, BillboardGui = true, SurfaceGui = true, Sound = true, ParticleEmitter = true, Beam = true,
	Trail = true, PointLight = true, SpotLight = true, SurfaceLight = true, Script = true, LocalScript = true, ModuleScript = true }

local function diner(ticket: Instance): Model?
	local room = ticket.Parent and ticket.Parent.Parent
	local folder = room and room:FindFirstChild("Customers")
	local m = folder and folder:FindFirstChild("C" .. tostring(ticket:GetAttribute("Cust")))
	return if m and m:IsA("Model") then m else nil
end

-- an empty round portrait frame (`size` px), parchment behind
function M.Make(parent: Instance, size: number, props: { [string]: any }?): ViewportFrame
	local vf = Instance.new("ViewportFrame")
	vf.Name = "Diner"
	vf.Size = UDim2.fromOffset(size, size)
	vf.BackgroundColor3 = Color3.fromRGB(226, 214, 190)
	vf.BorderSizePixel = 0
	vf.Ambient = Color3.fromRGB(170, 166, 160)
	vf.LightColor = Color3.fromRGB(255, 248, 236)
	vf.LightDirection = Vector3.new(-0.4, -1, -0.6)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = vf
	for k, v in props or {} do (vf :: any)[k] = v end
	vf.Parent = parent
	return vf
end

-- puts the ticket's diner into `vf`; false when they aren't in the room (the frame keeps its plain backdrop)
function M.Fill(vf: ViewportFrame, ticket: Instance?): boolean
	for _, c in vf:GetChildren() do
		if c:IsA("Model") or c:IsA("Camera") then c:Destroy() end
	end
	local live = ticket and diner(ticket)
	if not live then return false end
	local m = live:Clone()
	if not m then return false end   -- (Archivable off)
	for _, d in m:GetDescendants() do
		if DROP[d.ClassName] then
			d:Destroy()
		elseif d:IsA("BasePart") then   -- (CustomerClient fades diners with LocalTransparencyModifier)
			d.Anchored, d.LocalTransparencyModifier = true, 0
		end
	end
	local cf, size = m:GetBoundingBox()
	local root = live.PrimaryPart
	local look = (root and root.CFrame.LookVector or cf.LookVector) * Vector3.new(1, 0, 1)
	look = if look.Magnitude > 0.1 then look.Unit else Vector3.new(0, 0, -1)
	-- a head-and-shoulders portrait: the top ~3/4 of the body fills the circle (a whole body read as a speck at 34 px)
	local cam = Instance.new("Camera")
	cam.FieldOfView = 28
	local target = cf.Position + Vector3.new(0, size.Y * 0.2, 0)
	local dist = math.max(size.Y * 0.36 / math.tan(math.rad(cam.FieldOfView / 2)), math.max(size.X, size.Z) * 0.6 + 1)
	cam.CFrame = CFrame.lookAt(target + (look + Vector3.new(0, 0.15, 0)).Unit * dist, target)
	m.Parent = vf
	cam.Parent = vf
	vf.CurrentCamera = cam
	return true
end

return M
