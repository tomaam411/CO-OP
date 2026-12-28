-- A New Beginning. The menu owns the input lock and hands back the camera.
local RS = game:GetService("ReplicatedStorage")
local Run = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local Dawn = require(script.Parent.Dawn)
local player = game:GetService("Players").LocalPlayer
local Menu = require(RS.MenuConfig)
local Ocean = require(RS.OceanCore)
local Sfx = require(RS.Sfx)
local Splash = require(RS.Splash)
local UI = require(RS.UITheme)
local build = require(script.Parent.ArrivalRig)
local Stage = require(script.Parent.ArrivalStage)
local V, Y = Vector3.new, Vector3.yAxis
local Arrival = {}

local function smooth(u)
	u = math.clamp(u,0,1)
	return u*u*(3-2*u)
end
local function path(a,b,c,d,u)
	local v = 1-u
	return a*v^3 + b*3*u*v*v + c*3*u*u*v + d*u^3
end
local function surface(p)
	return V(p.X,Ocean.GetHeight(p.X,p.Z)+0.1,p.Z)
end

function Arrival.Hull(t,deck,side,heightAt)
	local phase = t*2*math.pi/2.1
	-- Integrate a pulse of speed through the drive, then coast into the berth.
	local drive = 1-smooth((t-13.4)/1.6)
	local u = math.clamp((t+0.092*(math.sin(phase-2.95)+math.sin(2.95))*drive)/15,0,1)
	local p = path(V(-side*14,0,119),V(-side*14,0,73),V(-side*5.7,0,-2.4),V(-side*5.7,0,-2.4),u)
	local water = heightAt(deck*p)
	local pitch = 0.016*math.sin(1.2*t)+0.029*drive*math.sin(phase-1.6)
	local roll = 0.021*math.sin(1.7*t)-side*0.085*math.sin(math.pi*smooth((t-19.8)/2.1))
	local yaw = -side*0.095*math.sin(u*math.pi)
	return CFrame.new(water+Y*(0.21+0.042*drive*math.cos(phase)))*deck.Rotation*CFrame.Angles(pitch,yaw,roll)
end

-- Keep the camera outboard. Cuts into the blade and the falling iron use
-- the rig's world positions, so they also work on the mirrored berths.
local shots = {
	{4, function(u,s)
		local p = path(V(-9,1.05,-5),V(-9.8,1.25,-3),V(-10,1.6,0),V(-9.4,1.8,1),u)
		return s.hull*V(p.X*s.side,p.Y,p.Z),s.hull*V(0,1.95,1.6),45
	end},
	{7, function(u,s,t)
		local blade = s.blades[if s.side==1 then 1 else 2]
		local rise = smooth((t-5.32)/1.32)
		local p = s.hull*V(-s.side*9.5,1.05,-3.5+u)
		local close = V(blade.X,math.max(blade.Y,0.22),blade.Z)
		return p:Lerp(s.hull*V(-s.side*6.8,3.2,-4.6),rise),
			close:Lerp(s.hull*V(0,2.38,1.8),rise),39+5*rise
	end},
	{11, function(u,s)
		local p = path(V(-8,3,-2),V(-9,3.3,4),V(-6,4.7,11),V(-2.2,5.3,12),u)
		local pos = s.hull*V(p.X*s.side,p.Y,p.Z)
		local near = s.hull*V(0,2.35,2.2)
		local aim = (near-pos).Unit:Lerp((s.door+Y*4-pos).Unit,0.54*u)
		return pos,pos+aim*10,44+5*u
	end},
	{15, function(u,s)
		local p = path(V(-11,3.7,-8),V(-11,3.4,-5),V(-12,3,0),V(-11,2.5,2),u)
		return s.hull*V(p.X*s.side,p.Y,p.Z),s.hull*V(0,1.88,1.1),48
	end},
	{19, function(u,s,t)
		if t>=17.78 and t<18.52 then
			local p = s.hull*V(-s.side*10.4,1.6,-1.7)
			local look = V(s.anchor.X,math.clamp(s.anchor.Y-0.55,0.28,1.5),s.anchor.Z)
			return p,look,43
		end
		local reach = smooth((t-15)/1.25)-smooth((t-17.5)/0.55)
		return s.hull*V(-s.side*(7.5-0.7*reach),3.7,-1.2+u*1.6),
			s.chest:Lerp(s.anchor,0.22*reach)+Y*0.28,47
	end},
	{23, function(u,s)
		local p = path(V(-6.3,1.1,-7.7),V(-5.4,1,-7.8),V(-3.3,0.68,-7.6),V(-2,0.85,-7.6),u)
		return s.deck*V(p.X*s.side,p.Y,p.Z),s.chest-Y*(0.55+0.94*u),49
	end},
	{27, function(u,s)
		local pos = s.deck*V(s.side*(0.75-1.55*u),5.25+1.3*u,8.1-0.8*u)
		local shoulder = s.deck*V(0,4,0)
		local aim = (shoulder-pos).Unit:Lerp((s.door+Y*(4+2*u)-pos).Unit,0.48+0.15*u)
		return pos,pos+aim*12,52
	end},
	{30, function(u,s)
		local p = path(V(-6.2,4.45,3.4),V(-6,5.2,6),V(-4,7.5,10),V(0,7.5,10),u)
		return s.deck*p,s.deck*V(-0.9*(1-u),3.55+0.95*u,-4.6+0.6*u),47+23*u
	end},
}
function Arrival.Frame(t,state)
	local start = 0
	for _,shot in shots do
		if t < shot[1] or shot[1]==30 then
			local u = smooth((t-start)/(shot[1]-start))
			local pos,focus,fov = shot[2](u,state,t)
			return CFrame.lookAt(pos,focus),fov,(pos-focus).Magnitude
		end
		start = shot[1]
	end
end

-- Broken patches of the boat system's foam texture drift outward at the
-- surface. Each patch stays at its birth position as the stern moves on.
local function wake(scene)
	local ids = RS.OceanAssets.TextureIds
	local tex = ids:GetAttribute("FoamClusters") or ids:GetAttribute("FoamScatter")
	local patches, cursor, last = {},0,-1
	return function(t,b,weight)
		if not tex then return end
		if t<last then last=-1 end
		if t-last>=0.15 and weight>0.05 then
			last=t
			for _,sign in {-1,1} do
				cursor = cursor%22+1
				local q = patches[cursor]
				if not q then
					local p = Instance.new("Part")
					p.Anchored,p.CanCollide,p.CanQuery,p.CanTouch,p.CastShadow = true,false,false,false,false
					p.Transparency,p.Parent = 1,scene
					local d = Instance.new("Decal")
					d.Face,d.Texture,d.Color3,d.Parent = Enum.NormalId.Top,tex,Color3.fromRGB(191,224,230),p
					q = {p=p,d=d}
					patches[cursor]=q
				end
				q.origin,q.vel,q.born,q.alpha = b*V(sign*1.75,0,2.8),b.RightVector*sign*1.55,t,weight
			end
		end
		for i,q in patches do
			local age = (t-q.born)/1.45
			if age<0 or age>=1 then
				q.d.Transparency=1
			else
				local p = surface(q.origin+q.vel*age)
				q.p.Size=V(1.25+3*age,0.05,2.6+2.2*age)
				q.p.CFrame=CFrame.new(p+Y*0.055)*CFrame.Angles(0,i*1.41,0)
				q.d.Transparency=1-0.49*q.alpha*(1-age)^1.45
			end
		end
	end
end

local cues = {{13.75,"HullSlap"},{14.45,"OarCreak"},{15.85,"Clack"},{16.1,"RopeCreak"},
	{17.55,"RopeCreak"},{19.55,"OarCreak"},{20.53,"WetStep"},{21.35,"StepWood"},{22.14,"StepWood"},
	{27.32,"StepWood"},{28.05,"StepWood"}}


function Arrival.Play(door,gui,guide)
	local char, cam = player.Character, workspace.CurrentCamera
	local template = RS:WaitForChild("ArrivalBoat",5)
	if not template or not char or not char:FindFirstChild("Torso") then return end
	local scene, hidden = Instance.new("Folder"), {}
	local shade = UI.New("Frame",gui,{Size=UDim2.fromScale(1,1),ZIndex=40,BackgroundColor3=Color3.new()})
	local stage
	local light, finishLight
	local bloom = Instance.new("BloomEffect")
	local lens = Instance.new("DepthOfFieldEffect")
	local skip, replay = false, false
	local key = UIS.InputBegan:Connect(function(input,used)
		if used then return end
		local k = input.KeyCode
		if k==Enum.KeyCode.Space or k==Enum.KeyCode.ButtonB then skip = true end
		if k==Enum.KeyCode.R or k==Enum.KeyCode.ButtonY then replay = true end
	end)
	local ok,err = xpcall(function()
		local _,out,right = Menu.Frame(door)
		local land = Menu.Landing(door)
		local deck = CFrame.lookAt(land,land-out)
		local side = math.sign((land-door.Position):Dot(right))
		local state = {side=side, deck=deck, door=door.Position}
		scene.Name, scene.Parent = "A New Beginning",workspace
		local boat = template:Clone()
		local pose = build(scene,char,boat,side,deck)
		stage = Stage.new(scene,door)
		local wings = {}
		for _,p in scene.NewArrival:GetDescendants() do
			if p:IsA("BasePart") and p:FindFirstAncestorOfClass("Accessory") and
				(p.Size.X>=4 or p:FindFirstChild("BodyBackAttachment") or p.Parent.Name:lower():find("wing")) then
				table.insert(wings,p)
			elseif p:IsA("ParticleEmitter") or p:IsA("Trail") then p.Enabled=false end
		end
		for _,p in char:GetDescendants() do
			if p:IsA("BasePart") or p:IsA("Decal") then
				hidden[p] = p.LocalTransparencyModifier
				p.LocalTransparencyModifier = 1
			elseif p:IsA("ParticleEmitter") or p:IsA("Trail") then
				hidden[p] = p.Enabled
				p.Enabled = false
			end
		end
		local function button(offset, text, callback)
			local b = UI.DarkButton(shade,text)
			b.AnchorPoint, b.Position = Vector2.one, UDim2.new(1,offset,1,-16)
			b.Size, b.ZIndex = UDim2.fromOffset(112,44), 41
			b.Activated:Connect(callback)
		end
		local pad = UIS.PreferredInput==Enum.PreferredInput.Gamepad
		button(-16,pad and "B  Skip" or "Skip",function() skip = true end)
		button(-140,pad and "Y  Replay" or "Replay",function() replay = true end)
		local wash = Sfx.Loop(Sfx.HULL_WASH,boat.Root)
		wash.Looped = true
		wash:Play()
		local foam = wake(scene)
		bloom.Size,bloom.Threshold,bloom.Intensity,bloom.Parent = 16,2.2,0.065,cam
		lens.NearIntensity,lens.FarIntensity,lens.InFocusRadius,lens.Parent = 0,0,4,cam
		light,finishLight = Dawn.begin(boat,door,side)
		cam.CameraType = Enum.CameraType.Scriptable
		local calm = player:GetAttribute("Set_ReduceMotion") == true
		repeat
			replay = false
			local began, last, hit = os.clock(),-1,false
			local wet, rings = {},{-1,-1}
			while gui.Parent and player.Character==char and char.Parent and char.Humanoid.Health>0 do
				local t = math.min(os.clock()-began,30)
				local fade = smooth((t-28)/2)
				stage:Step(t)
				shade.BackgroundTransparency = smooth(t/0.8)
				light(t)
				bloom.Intensity = 0.065*(1-fade)
				for _,p in wings do p.LocalTransparencyModifier = 1-smooth((t-29.55)/0.45) end
				local weight = 1-smooth((t-13.4)/1.95)
				local stroke = 2*math.pi*t/2.1
				local b = Arrival.Hull(t,deck,side,surface)
				state.hull = b
				state.chest,state.anchor,state.blades = pose(t,b,stroke,weight)
				foam(t,b,weight)
				wash.Volume = 0.34*weight
				if t<14.7 then
					for i,tip in state.blades do
						local at = surface(tip)
						local dipping = tip.Y<=at.Y
						if dipping and not wet[i] then
							if i==1 then Sfx.Play("OarDip",at) end
							Splash.Crown(at,0.46,true)
						elseif dipping and t-rings[i]>0.19 then
							Splash.Ring(at,0.3,1.9,0.69,0.34)
							rings[i]=t
						elseif wet[i] and not dipping then
							Splash.Crown(at,0.4,true)
						end
						wet[i]=dipping
					end
				end
				for _,cue in cues do
					if last<cue[1] and t>=cue[1] then Sfx.Play(cue[2],state.chest) end
				end
				if t>17.55 and not hit and state.anchor.Y-1 <= surface(state.anchor).Y then
					hit = true
					local at = surface(state.anchor)
					Splash.Slam(at,0.85,true)
					Splash.Ring(at,0.4,4,1.25,0.7)
					Sfx.Play("Slap",at)
				end
				local cf,fov,focus = Arrival.Frame(t,state)
				lens.FocusDistance = focus
				lens.FarIntensity = if (t<7 or (t>=15 and t<23)) and not calm then 0.1 else 0
				if not calm then cf *= CFrame.Angles(0,0,0.004*math.sin(t*1.6)*(1-fade)) end
				cam.CFrame, cam.FieldOfView = cf, fov
				if t>=27 then guide.Greet(t-27,land) end
				if replay then guide.Stop() end
				if skip or replay or t>=30 then break end
				last = t
				Run.PreSimulation:Wait()
			end
		until not replay or skip
	end,debug.traceback)
	key:Disconnect()
	if finishLight then finishLight(not ok) end
	if stage then stage:Destroy(not ok) end
	for part,alpha in hidden do
		if not part.Parent then continue end
		if type(alpha)=="boolean" then part.Enabled=alpha else part.LocalTransparencyModifier=alpha end
	end
	lens:Destroy()
	bloom:Destroy()
	scene:Destroy()
	shade:Destroy()
	if not ok then error(err) end
end

return Arrival
