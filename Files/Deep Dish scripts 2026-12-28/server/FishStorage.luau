--!strict
-- FishStorage: moving fish records between the bag and a boat's hold (FishingData.MoveFish). A move takes the record
-- itself out of one list and puts it in the other with no yield between, so a fish is never in both or in neither.
local M = {}

-- moves the records with these ids, in that order, until `to` holds `cap`; may(rec) can refuse one. Returns those moved.
function M.Move(from: { any }, to: { any }, cap: number, ids: { string }, may: ((any) -> boolean)?): { any }
	local moved = {}
	for _, id in ids do
		if #to >= cap then break end
		for i, r in from do
			if r.Id == id then
				if not may or may(r) then
					table.remove(from, i)
					table.insert(to, r)
					table.insert(moved, r)
				end
				break
			end
		end
	end
	return moved
end

do   -- self-check
	local a, b, c = { Id = "a", Kg = 1, Va = "Toxic" }, { Id = "b", Lock = true }, { Id = "c", Cooking = true }
	local bag, hold = { a, b, c }, {}
	local function free(r: any): boolean return not r.Cooking end
	assert(#M.Move(bag, hold, 2, { "x", "c" }, free) == 0 and #bag == 3, "[FishStorage] unknown or cooking fish moved")
	assert(#M.Move(bag, hold, 2, { "a", "a", "b" }, free) == 2 and #bag == 1 and #hold == 2, "[FishStorage] a fish moved twice")
	assert(hold[1] == a and hold[2] == b and hold[1].Va == "Toxic" and hold[2].Lock, "[FishStorage] a record changed on the way")
	assert(#M.Move(bag, hold, 2, { "c" }) == 0 and #bag == 1, "[FishStorage] moved into a full hold")
	assert(#M.Move(hold, bag, 2, { "a", "b" }) == 1 and #bag == 2 and #hold == 1 and hold[1] == b, "[FishStorage] take all past the bag limit")
	assert(#M.Move(bag, hold, 0, { "a" }) == 0 and #bag == 2, "[FishStorage] an overfull hold took more")
end

return M
