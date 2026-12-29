-- The scroll owns opening, clipping and phone scaling. Only draw while it is in use.
local RS = game:GetService("ReplicatedStorage")
local player = game:GetService("Players").LocalPlayer
local Tween = game:GetService("TweenService")
local UI = require(RS:WaitForChild("UITheme"))
local chart = require(RS:WaitForChild("SeaChart"))
local prepareInk = require(script.Parent:WaitForChild("ChartInk"))
local waters = require(RS:WaitForChild("Waters"))
local econ = require(RS:WaitForChild("EconomyConfig"))
local rgb, offset = Color3.fromRGB, UDim2.fromOffset
local ink, bone, brass = rgb(53,42,30), rgb(247,225,172), rgb(191,139,62)
-- Studio surface raycasts, 40-stud north/south slices. Only public coastlines are charted.
local coasts = {
	PalmCay = {-1260,-305,-120, -80,-60, -100,140, -140,160, -120,220, -180,160, -80,200, -20,40},
	Greywacke = {950,-820,-120, -140,80, -220,180, -180,200, -240,140, -180,140, -160,120, -80,80},
	Frostholm = {-2310,-1045,-160, -60,280, -120,200, -120,180, -180,200, -120,260, -180,200, -160,260, -160,80, -160,40},
	Mosswood = {-1068,985,-120, 0,40, -140,80, -140,100, -140,180, -120,180, -60,100, 0,100, 40,80},
	Sporehold = {1648,1724,-200, 40,100, 20,120, 60,80, -120,160, -140,160, -260,80, -180,60, -260,60, -20,120, -20,60, -20,60, -20,40},
}
local function rect(parent,x,y,w,h,color,z)
	return UI.New("Frame",parent,{Position=offset(x,y),Size=offset(w,h),BackgroundColor3=color,ZIndex=z or 1})
end
local function label(parent,text,x,y,w,size,color)
	return UI.Label(parent,text,size,color,UI.Font.Title,{Position=offset(x,y),Size=offset(w,32),
		TextXAlignment=Enum.TextXAlignment.Center,ZIndex=6})
end
local function pos(x,z)
	local u,v=chart.project(x,z)
	return math.round(u*500),math.round(v*435)
end

return function(map)
	local paper=map.Overlay
	local sea=rect(paper,42,32,500,435,rgb(101,142,146))
	sea.ClipsDescendants=true
	UI.Stroke(sea,ink,0.12,2)
	-- Navigation lines and the compass are printed over the fog, clear of the lagoon.
	for i=1,9 do rect(sea,i*50,0,1,435,bone,5).BackgroundTransparency=.88 end
	for i=1,8 do rect(sea,0,i*50,500,1,bone,5).BackgroundTransparency=.88 end
	local rose = rect(sea,78,334,0,0,bone,5)
	local ring = rect(rose,-48,-48,96,96,bone)
	ring.BackgroundTransparency = 1
	UI.New("UICorner",ring,{CornerRadius=UDim.new(.5,0)})
	UI.Stroke(ring,bone,.68)
	for i=0,15 do
		local angle = math.rad(i*22.5)
		local x,y = math.sin(angle),-math.cos(angle)
		UI.Line(rose,44*x,44*y,48*x,48*y,bone,.55,1)
		if i%2 == 0 then
			local length = if i%4 == 0 then 62 else 34
			for _, sign in {-1,1} do
				UI.Line(rose,sign*6*y,-sign*6*x,length*x,length*y,bone,.6,1)
			end
		end
	end
	label(rose,"N",-15,-88,30,18,bone).TextTransparency = .28
	local names={}
	local function place(id,text,x,y)
		local l=label(sea,text,math.clamp(x,56,444)-100,y,200,17,bone)
		l.TextStrokeColor3,l.TextStrokeTransparency,l.Visible=ink,.12,false
		names[id]=l
		return l
	end
	-- waters in italics, as on old charts; round an island they go under its name
	local function water(w,x,y)
		local l=place(w.Id,w.Label,x,y)
		l.FontFace=Font.new("rbxasset://fonts/families/Merriweather.json",Enum.FontWeight.Regular,Enum.FontStyle.Italic)
		l.TextSize,l.TextColor3,l.TextStrokeTransparency=13,rgb(214,232,219),.35
	end
	for id,data in coasts do
		local x,y=pos(data[1],data[2])
		local under=y+math.max(21,data[3]/10+(#data-5)*2+3)
		place(id,econ.PlaceName[id],x,under)
		for _,w in waters.List do
			if w.R and w.X==data[1] and w.Z==data[2] then water(w,x,under+16) end
		end
	end
	for _,w in waters.List do
		if names[w.Id] then continue end
		local x,y=pos(w.X or 0,w.Z or ((w.FromZ or 2440)+(w.ToZ or 2440))/2)
		water(w,x,y-16)
	end
	local mx,my=pos(0,0)
	local function land(x,y,w,h)
		local f=rect(sea,x-w/2,y-h/2,w,h,brass,3)
		UI.Stroke(f,ink)
		return f
	end
	local function fallbackCoasts()
		for _,data in coasts do
			local x,y=pos(data[1],data[2])
			for layer=1,3 do
				local pad=({4,2,0})[layer]
				for i=4,#data,2 do
					local left,right=data[i]/10,data[i+1]/10
					local color=if layer==1 then rgb(195,207,177) elseif layer==2 then ink else rgb(206,179,114)
					rect(sea,x+left-pad,y+data[3]/10+(i-4)*2-pad,right-left+2+2*pad,5+2*pad,color,2)
				end
			end
		end
		land(mx,my,10,9)
	end
	land(mx+33,my-6,9,6)
	local piers={}
	for i=1,8 do
		local id="Start"..i
		local p=chart.pier(id)
		local x,y=pos(p.X,p.Z)
		piers[id]=land(x,y,10,5)
		piers[id].Rotation=(i-.5)*45
	end
	place("Market","Lagoon Market",mx,my+23)
	place("SuperUltraDeep","The Trench",250,381)
	local pin=rect(sea,0,0,11,11,rgb(154,49,32),7)
	local palm = coasts.PalmCay
	local px, py = pos(palm[1], palm[2])
	local course = label(sea, "Palm Cay", px-76, py-18, 152, 17, bone)
	course.TextStrokeColor3, course.TextStrokeTransparency, course.Visible = ink, 0, false
	for _, way in {-1,1} do   -- an inked cross marks where to sail
		UI.Line(course,19,16-5*way,29,16+5*way,rgb(154,49,32),0,3).ZIndex = 6
	end
	pin.AnchorPoint=Vector2.new(.5,.5)
	UI.New("UICorner",pin,{CornerRadius=UDim.new(.5,0)})
	UI.Stroke(pin,bone,0,2)
	local function side(text,y,size,color,font)
		local l=label(paper,text,549,y,207,size,color or ink)
		if font then l.Font=font end
		return l
	end
	side("Sea chart",56,25)
	local percent=side("",170,34)
	side("explored",204,18,nil,UI.Font.Body)
	local islands=side("",250,18,nil,UI.Font.Label)
	local seasLine=side("",274,18,nil,UI.Font.Label)
	local you=side("You are here",410,17,rgb(126,45,25),UI.Font.Label)
	local dot=rect(you,40,11,10,10,pin.BackgroundColor3)
	UI.New("UICorner",dot,{CornerRadius=UDim.new(.5,0)})

	local bits,found=chart.Empty,{}
	local fog,previous={},nil
	local function positionPin()
		local step = player:GetAttribute("StoryStep")
		local homeward = step == "Quest" and player:GetAttribute("StoryCatch") and not player:GetAttribute("StoryCook")
		local sailing = step == "Launch" or step == "Board" or step == "Sail" or step == "Island" or step == "Quest"
		course.Visible = player:GetAttribute("Set_FirstShift") == true and sailing
		if course.Visible then
			if homeward then
				local pier = chart.pier(player:GetAttribute("Pier"))
				local hx, hy = pos(pier.X, pier.Z)
				course.Text, course.Position = "Your pier", offset(hx-76,hy-34)
			else
				course.Text, course.Position = "Palm Cay", offset(px-76,py-18)
			end
		end
		if names.PalmCay then names.PalmCay.Visible = found.PalmCay == true and (not course.Visible or homeward == true) end
		local root=player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		local p=if player:GetAttribute("Interior") or not root then chart.pier(player:GetAttribute("Pier")) else root.Position
		local x,y=pos(p.X,p.Z)
		pin.Position=offset(math.clamp(x,6,494),math.clamp(y,6,429))
	end
	local drawInk,prepared
	local function draw()
		if not prepared then
			prepared=true
			drawInk=prepareInk(sea,coasts,pos)
			if not drawInk then fallbackCoasts() end
		end
		local pier=player:GetAttribute("Pier")
		local visible=chart.reveal(chart.reveal(bits,Vector3.zero,2),chart.pier(pier),2)
		local count=0
		for id,c in coasts do
			if found[id] then
				visible=chart.reveal(visible,Vector3.new(c[1],0,c[2]),3)
				count+=1
			end
		end
		for id,f in piers do f.BackgroundColor3=if id==pier then bone else brass end
		for id,l in names do l.Visible=id=="Market" or found[id]==true end
		positionPin()
		islands.Text=count.." of 5 islands"
		local seas=0
		for _,w in waters.List do if found[w.Id] then seas+=1 end end
		seasLine.Text=seas.." of "..#waters.List.." waters"
		if previous==visible then return end
		local visited=0
		for y=0,chart.Height-1 do
			for x=0,chart.Width-1 do if chart.seen(visible,x,y) then visited+=1 end end
		end
		local fraction=visited/(chart.Width*chart.Height)
		local full=fraction>=chart.Complete
		percent.Text=if full then "100%" else math.floor(fraction*100).."%"
		if drawInk then
			drawInk(visible,full)
			previous=visible
			return
		end
		-- One rectangle per continuous fog bank instead of one UI instance per cell.
		local nextFog={}
		if not full then
			for y=0,chart.Height-1 do
				local start=nil
				for x=0,chart.Width do
					if x<chart.Width and not chart.seen(visible,x,y) then
						start=start or x
					elseif start then
						local key=y.."/"..start.."/"..x
						local tint=math.floor(12*math.noise(y*.12,1.7))
						local f=fog[key]
						if not f then
							f=rect(sea,start*500/chart.Width,y*435/chart.Height,
								(x-start)*500/chart.Width+1,435/chart.Height+1,rgb(58+tint,81+tint,90+tint),4)
						end
						nextFog[key]=f
						start=nil
					end
				end
			end
		end
		for key,f in fog do
			if not nextFog[key] then
				if previous then
					Tween:Create(f,TweenInfo.new(.85),{BackgroundTransparency=1}):Play()
					game:GetService("Debris"):AddItem(f,1)
				else f:Destroy() end
			end
		end
		fog,previous=nextFog,visible
	end
	local function update(kind,data)
		if kind=="State" and data.Found then found,bits=data.Found,chart.clean(data.Chart)
		elseif kind=="Chart" then bits=chart.clean(data)
		else return end
		if map.IsOpen() then draw() end
	end
	RS:WaitForChild(econ.Push).OnClientEvent:Connect(update)
	task.spawn(function()
		local ok,success,_,state=pcall(function() return RS:WaitForChild(econ.Remote):InvokeServer("State") end)
		if ok and success then update("State",state) end
	end)
	map.Changed:Connect(function(open)
		if not open then return end
		draw()
		while map.IsOpen() do
			positionPin()
			task.wait(.2)
		end
	end)
	-- The scroll's Changed event fires only when the unroll finishes.
	-- Mask the coasts before the first frame of the animation.
	return draw
end
