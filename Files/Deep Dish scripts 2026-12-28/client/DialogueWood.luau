-- One static illustration per client. Coordinates are in the 960 x 380 design space.
local V = Vector2.new
local color = Color3.fromHex
local replace = Enum.ImageCombineType.Overwrite
local function paint(img)
	local rng = Random.new(313)
	local function polygon(path,top,bottom,dx,dy)
		dx,dy = dx or 0,dy or 0
		local low,high = 400,0
		for i=2,#path,2 do low,high = math.min(low,path[i]), math.max(high,path[i]) end
		local a,b = color(top),color(bottom)
		local cuts = {}
		for y=low,high-1 do
			table.clear(cuts)
			local j = #path-1
			for i=1,#path,2 do
				local y1,y2 = path[j+1],path[i+1]
				if (y1>y) ~= (y2>y) then
					table.insert(cuts,path[j]+(path[i]-path[j])*(y+0.5-y1)/(y2-y1))
				end
				j=i
			end
			table.sort(cuts)
			local shade = a:Lerp(b,(y-low)/(high-low))
			for i=1,#cuts,2 do
				local x = math.round(cuts[i])
				img:DrawRectangle(V(x+dx,y+dy),V(math.max(1,math.round(cuts[i+1])-x),1),shade,0,replace)
			end
		end
	end
	local function line(x,y,u,v,hex,alpha)
		img:DrawLine(V(x,y),V(u,v),color(hex),alpha or 0,Enum.ImageCombineType.BlendSourceOver)
	end
	local function bevel(path,light,dark,weight)
		local j = #path-1
		for i=1,#path,2 do
			local x,y,u,v = path[j],path[j+1],path[i],path[i+1]
			local length = math.max(1,Vector2.new(u-x,v-y).Magnitude)
			local nx,ny = (y-v)/length,(u-x)/length
			for k=0,weight-1 do
				line(x+nx*k,y+ny*k,u+nx*k,v+ny*k,if nx+ny>0 then light else dark,k/weight*0.52)
			end
			j=i
		end
	end
	local function timber(path,top,bottom,edge,depth)
		polygon(path,"33190f","170c09",0,depth)
		polygon(path,top,bottom)
		bevel(path,edge,"2b150d",3)
	end
	local function grain(x,y,w,h,n)
		for i=1,n do
			local l=rng:NextInteger(4,math.min(w,65))
			local a,b=x+rng:NextInteger(0,w-l),y+rng:NextInteger(0,h)
			line(a,b,a+l,b+rng:NextInteger(-1,1),if i%3==0 then "efaa68" else "0e0805",rng:NextNumber(0.92,0.986))
		end
	end
	local function pin(x,y)
		img:DrawCircle(V(x,y+1),7,color("24130c"),0,replace)
		img:DrawCircle(V(x,y),5,color("8a6b45"),0,replace)
	end

	local back={16,129,29,81,44,79,59,43,117,43,133,56,258,56,276,77,311,85,322,98,
		548,98,574,75,728,75,828,57,879,79,926,199,894,281,875,284,858,345,280,349,
		257,362,160,362,147,371,66,371,52,360,46,333,26,314}
	timber(back,"633a24","422419","955c35",7)
	local rim={5,137,42,100,64,100,74,56,259,56,275,78,307,86,318,100,553,100,575,78,
		766,78,862,103,920,198,888,278,872,278,848,339,277,339,250,352,64,352,55,318,
		11,277,11,189,5,179}
	timber(rim,"73432a","492718","9a6038",6)
	grain(327,101,224,9,38)
	grain(284,332,355,5,42)
	local well={35,155,68,124,220,124,251,112,555,112,577,94,733,94,724,305,703,326,81,326,56,289,35,275}
	polygon(well,"160b09","30180f")
	bevel(well,"28130c","8e5430",4)
	local field={42,159,73,131,222,131,254,118,558,118,581,100,719,100,711,308,698,321,89,321,61,286,42,272}
	polygon(field,"28130e","381d13")
	grain(48,162,560,107,570)
	grain(80,134,520,27,130)
	grain(90,270,500,31,145)

	local badge={23,150,23,176,9,175,6,137,43,98,65,98,79,65,250,65,262,82,275,92,
		292,99,287,104,260,105,237,114,218,130,67,130,29,164}
	timber(badge,"955830","60351f","c1824c",5)
	grain(83,70,165,49,185)
	grain(55,103,164,22,72)
	pin(87,92)
	pin(25,210)
	local button={55,312,69,302,223,302,256,328,243,344,105,344,98,349,65,349}
	timber(button,"814b2b","58301b","bf814b",5)
	grain(70,306,150,33,115)
	pin(77,327)

	local frame={614,164,687,82,709,77,828,58,873,89,905,195,830,309,667,309}
	timber(frame,"965831","734022","be8050",5)
	local inset={627,165,692,91,827,69,864,94,894,194,825,302,674,302}
	polygon(inset,"180c08","512913")
	bevel(inset,"34190d","c58249",4)
	grain(666,131,204,88,105)
	pin(881,258)
end

return function(label)
	local img
	local ok,err = pcall(function()
		img=game.AssetService:CreateEditableImage({Size=V(960,380)})
		assert(img,"image budget exhausted")
		paint(img)
		label.ImageContent=Content.fromObject(img)
	end)
	if ok then
		label.Destroying:Once(function() img:Destroy() end)
	else
		if img then img:Destroy() end
		warn("Dialogue using wood atlas",err)
		local board=require(script.Parent.Cooking.Board)
		board.Apply(label,"Tab",0.9)
		label.ImageColor3=Color3.fromRGB(145,111,94)
		board.Image(label,"TabOn",{Position=UDim2.fromScale(0.055,-0.035),Size=UDim2.fromScale(0.25,0.22)})
		board.Image(label,"TabOn",{Position=UDim2.fromScale(0.055,0.8),Size=UDim2.fromScale(0.2,0.18)})
		board.Image(label,"Slot",{Position=UDim2.fromScale(0.67,0.18),Size=UDim2.fromScale(0.26,0.62),ImageColor3=Color3.fromRGB(67,40,28)})
	end
end
