-- a redraw with the same nodes reuses the pins already on the canvas instead of re-acquiring them
worldMap.mapID = 84
bestMap = nil
pinned = {}
worldMap.pinTemplates = { NearbyMapNotesPinTemplate = pinned }
local acquiredCount = 0
local origAcquire = worldMap.AcquirePin
worldMap.AcquirePin = function(...) acquiredCount = acquiredCount + 1 return origAcquire(...) end
provider:RefreshAllData()
local firstCount = #pinned
assert(firstCount == 6, "fresh canvas: draws everything, got " .. firstCount)
acquiredCount = 0
provider:RefreshAllData()
assert(acquiredCount == 0, "same nodes: reuses every pin, acquired " .. acquiredCount)
assert(#pinned == firstCount, "no duplicate pins: got " .. #pinned)
-- a pin whose node is no longer asked for is removed, the rest stay
local stale = worldMap:AcquirePin("NearbyMapNotesPinTemplate", "MapNotes", 0.2, 0.2, "icon", 1, 1, 9999, 84, nil)
assert(#pinned == firstCount + 1, "the stale pin is on the canvas")
local removed = 0
worldMap.RemovePin = function(_, pin)
    removed = removed + 1
    for i = #pinned, 1, -1 do if pinned[i] == pin then table.remove(pinned, i) end end
end
provider:RefreshAllData()
assert(removed == 1, "one stale pin removed, got " .. tostring(removed))
assert(#pinned == firstCount, "count back to the drawn set, got " .. #pinned)
worldMap.RemovePin = nil
worldMap.pinTemplates = nil
worldMap.AcquirePin = origAcquire
pinned = {}

-- an unchanged reused pin that is still shown is not shown again
worldMap.mapID = 84
bestMap = nil
pinned = {}
worldMap.pinTemplates = { NearbyMapNotesPinTemplate = pinned }
worldMap.RemovePin = function(_, pin)
    for i = #pinned, 1, -1 do if pinned[i] == pin then table.remove(pinned, i) end end
end
provider:RefreshAllData()
local shownPin
for _, p in ipairs(pinned) do if p:IsShown() then shownPin = p break end end
assert(shownPin, "a shown pin exists after the first refresh")
local showCalls = 0
local origShow = shownPin.Show
shownPin.Show = function(self) showCalls = showCalls + 1 return origShow(self) end
provider:RefreshAllData()
assert(showCalls == 0, "an unchanged reused pin is not shown again, got " .. showCalls)
assert(shownPin:IsShown(), "the reused pin is still shown")
worldMap.RemovePin = nil
worldMap.pinTemplates = nil
pinned = {}

-- one plugin changed: only that plugin's nodes are redrawn, other plugins' pins are left alone
worldMap.mapID = 84
bestMap = nil
pinned = {}
worldMap.pinTemplates = { NearbyMapNotesPinTemplate = pinned }
worldMap.RemovePin = function(_, pin)
    for i = #pinned, 1, -1 do if pinned[i] == pin then table.remove(pinned, i) end end
end
provider:RefreshAllData()
local basePins = #pinned
local otherPin = worldMap:AcquirePin("NearbyMapNotesPinTemplate", "OtherPlugin", 0.11, 0.11, "icon", 1, 1, 77, 84, nil)
local staleMN = worldMap:AcquirePin("NearbyMapNotesPinTemplate", "MapNotes", 0.12, 0.12, "icon", 1, 1, 8888, 84, nil)
local acqCount = 0
local origAcq2 = worldMap.AcquirePin
worldMap.AcquirePin = function(...) acqCount = acqCount + 1 return origAcq2(...) end
local queuedP = {}
local savedAfter2 = _G.C_Timer.After
_G.C_Timer.After = function(_, fn) queuedP[#queuedP + 1] = fn end
ns._RequestRedraw(0.1, "MapNotes")
ns._RequestRedraw(0.1, "MapNotes")
assert(#queuedP == 1, "two plugin requests coalesce, got " .. #queuedP)
queuedP[1]()
_G.C_Timer.After = savedAfter2
worldMap.AcquirePin = origAcq2
assert(acqCount == 0, "the plugin refresh reuses its pins, acquired " .. acqCount)
local hasOther, hasStale = false, false
for _, p in ipairs(pinned) do
    if p == otherPin then hasOther = true end
    if p == staleMN then hasStale = true end
end
assert(hasOther, "another plugin's pin is left alone")
assert(not hasStale, "the changed plugin's stale pin is removed")
assert(#pinned == basePins + 1, "only the other plugin's pin remains extra, got " .. #pinned)
-- a plugin request followed by a full request upgrades to a full redraw
queuedP = {}
_G.C_Timer.After = function(_, fn) queuedP[#queuedP + 1] = fn end
ns._RequestRedraw(0.1, "MapNotes")
ns._RequestRedraw(0.1)
assert(#queuedP == 1, "the upgrade coalesces into the pending callback")
queuedP[1]()
_G.C_Timer.After = savedAfter2
worldMap.RemovePin = nil
worldMap.pinTemplates = nil
pinned = {}

-- the icon scale/alpha are read once per refresh: no LibStub lookup per pin
worldMap.mapID = 84
bestMap = nil
pinned = {}
local libCount = 0
local origLibStub = _G.LibStub
_G.LibStub = function(...) libCount = libCount + 1 return origLibStub(...) end
provider:RefreshAllData()
local firstLib = libCount
libCount = 0
provider:RefreshAllData()
local secondLib = libCount
_G.LibStub = origLibStub
assert(secondLib < firstLib * 2 + 20, "LibStub calls stay flat across a reuse redraw")
assert(secondLib <= 20, "no LibStub lookup per pin: " .. secondLib .. " for " .. #pinned .. " pins")
pinned = {}

-- RequestRedraw: one redraw per burst, and none while the map is closed
worldMap.shown = true
local queued = {}
local savedAfter = _G.C_Timer.After
_G.C_Timer.After = function(_, fn) queued[#queued + 1] = fn end
ns._RequestRedraw(0.1) ns._RequestRedraw(0.1) ns._RequestRedraw(0)
assert(#queued == 1, "three requests coalesce into one, got " .. #queued)
pinned = {}
provider:RefreshAllData()
local baseline = #pinned
assert(baseline > 0, "baseline refresh draws something")
pinned = {}
queued[1]()
assert(#pinned == baseline, "the coalesced redraw drew once: got " .. #pinned .. " of " .. baseline)
queued = {}
worldMap.shown = false
ns._RequestRedraw(0)
assert(#queued == 1, "a request while the map is closed is still scheduled")
queued[1]()
assert(#pinned == baseline, "but it draws nothing while the map is closed")
worldMap.shown = true
_G.C_Timer.After = savedAfter
pinned = {}
