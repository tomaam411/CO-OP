--!strict
-- Controls (2026-12-29): takes movement and jump away from the local player while a scripted walk or a cinematic runs.
-- The default controls run on the Input Action System now: PlayerModule sits in StarterPlayer and has no GetControls(),
-- so the old Disable() calls did nothing. Each holder has its own name; the controls return when nobody holds them.
local StarterPlayer = game:GetService("StarterPlayer")

local Controls = {}
local holds: { [string]: boolean } = {}
local watched: InputContext? = nil

local function apply()
	local ctx = watched
	if ctx then ctx.Enabled = next(holds) == nil end
end

function Controls.Hold(who: string, on: boolean)
	holds[who] = if on then true else nil
	if not watched then
		local pm = StarterPlayer:FindFirstChild("PlayerModule")
		local ctx = pm and pm:FindFirstChild("CharacterContext", true)
		if not (ctx and ctx:IsA("InputContext")) then warn("[Controls] CharacterContext not found") return end
		watched = ctx
		-- the player scripts switch it back on by themselves (a seat, a respawn): not while someone holds it
		ctx:GetPropertyChangedSignal("Enabled"):Connect(function()
			if next(holds) ~= nil and ctx.Enabled then ctx.Enabled = false end
		end)
	end
	apply()
end

return Controls
