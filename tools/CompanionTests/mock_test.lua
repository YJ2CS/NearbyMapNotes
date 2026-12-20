-- Mock-host test for NearbyMapNotes/Core.lua:  luajit tools/CompanionTests/mock_test.lua
-- Not loaded by the game. The host stubs live in support.lua; each case file is one group.

local script = (arg and arg[0]) or "tools/CompanionTests/mock_test.lua"
local dir = script:match("^(.*)[/\\][^/\\]+$") or "."

local function run(name)
    local path = dir .. "/" .. name
    local chunk, err = loadfile(path)
    if not chunk then error(err, 2) end
    chunk()
end

run("support.lua")
run("cases/01_passes.lua")
run("cases/02_demotion.lua")
run("cases/03_blizzard_pins.lua")
run("cases/04_reuse_redraw.lua")

print("Companion mock test OK: own passes, Region Icons passes, stitched placement, neighbourhood, "
    .. "a demoted city drawn on its zone, Region Icons' switches obeyed, a node without coordinates, "
    .. "the client's own area POIs, available quests and vignettes bridged once, "
    .. "pin reuse and redraw coalescing")
