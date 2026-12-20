-- ---------------------------------------------------------------------------------------------
-- 8. the client's other pins of the player's map: area POIs and vignettes, bridged
-- ---------------------------------------------------------------------------------------------

worldMap.mapID = 37
bestMap = 88
pinned = {}
provider:RefreshAllData()

local byCoord = {}
for _, pin in ipairs(pinned) do if pin.coord then byCoord[pin.coord] = pin end end
assert(byCoord.O7003, "the city's important offer is bridged")
assert(byCoord.O7003 and byCoord.O7003.texture.atlas == "UI-QuestPoiImportant-QuestBang",
    "an important offer wears the client's blue \"!\": " .. tostring(byCoord.O7003.texture.atlas))
assert(questLineAsked[88], "the zone's quest lines were asked for")
assert(byCoord.O7007 and byCoord.O7007.texture.atlas == "QuestNormal",
    "an ordinary offer wears the client's yellow \"!\": "
        .. tostring(byCoord.O7007 and byCoord.O7007.texture.atlas))

-- an atlas the client itself drew for a quest is learned and reused, not guessed
worldMap.pinTemplates = { QuestOfferPinTemplate = { { questID = 7007, questIcon = "LearnedBang" } } }
pinned = {}
provider:RefreshAllData()
local learnedPin
for _, pin in ipairs(pinned) do if pin.coord == "O7007" then learnedPin = pin end end
assert(NearbyMapNotesDB.offerAtlas and NearbyMapNotesDB.offerAtlas[7007] == "LearnedBang",
    "the atlas the client drew is remembered")
assert(learnedPin and learnedPin.texture.atlas == "LearnedBang",
    "a remembered atlas is used as-is: " .. tostring(learnedPin and learnedPin.texture.atlas))
worldMap.pinTemplates = nil
NearbyMapNotesDB.offerAtlas = nil
assert(byCoord.O7012 and byCoord.O7012.texture.atlas == "UI-QuestPoiRecurring-QuestBang",
    "a weekly offer wears the client's blue \"!\": " .. tostring(byCoord.O7012 and byCoord.O7012.texture.atlas))
assert(not byCoord.O7013, "two offers of one quest giver give one marker")
for _, id in ipairs({ "O7004", "O7005", "O7006", "O7008", "O7009" }) do
    assert(not byCoord[id], "an offer the client would not draw is skipped: " .. id)
end
assert(byCoord["vignette-1"], "the city's vignette is bridged")
assert(byCoord["vignette-1"].mapFile == "Chest", "the vignette keeps its own name")

-- the quest log: the demoted map's quests come from the log, with the ring the client drew for them
C_QuestLog.GetNumQuestLogEntries = function() return 3 end
C_QuestLog.GetInfo = function(i) return ({ { questID = 7009 }, { questID = 7010 }, { questID = 7011 } })[i] end
C_QuestLog.GetNextWaypointForMap = function(questID, mapID)
    if mapID ~= 88 then return nil end
    if questID == 7009 or questID == 7011 then return 0.5, 0.3 end
end
worldMap.pinTemplates = { QuestPinTemplate = { { questID = 7009, NormalTexture = {
    GetAtlas = function() return "UI-QuestPoiImportant-QuestNumber" end } } } }
pinned = {}
provider:RefreshAllData()
local logged
for _, pin in ipairs(pinned) do if pin.coord == "Q7009" then logged = pin end end
assert(logged, "a quest of the log is placed on the demoted map")
assert(logged.texture.atlas == "UI-QuestPoiImportant-QuestNumber",
    "the log's quest wears the ring the client drew for it: " .. tostring(logged.texture.atlas))
local atPoint = 0
for _, pin in ipairs(pinned) do
    if pin.coord == "Q7010" then fail("a quest with no waypoint on that map is skipped") end
    if pin.coord == "Q7009" or pin.coord == "Q7011" then atPoint = atPoint + 1 end
end
assert(atPoint == 1, "one quest giver gives one pin, not a pile: got " .. atPoint)
worldMap.pinTemplates = nil
NearbyMapNotesDB.questAtlas = nil
pinned = {}

-- something the client already draws at that point of the shown map: ours must not sit on top of it
local qx, qy = ns._Place(88, 0.5, 0.3, 37)
worldMap.EnumerateAllPins = function()
    local listed = { { GetPosition = function() return 0.300, 0.300 end },
        { GetPosition = function() return qx, qy end } }
    local i = 0
    return function() i = i + 1; return listed[i] end
end
print("place", qx, qy)
pinned = {}
provider:RefreshAllData()
for _, pin in ipairs(pinned) do io.write(tostring(pin.coord), " ") end print()
for _, pin in ipairs(pinned) do
    assert(pin.coord ~= "501", "an icon the client already shows is not drawn over (area POI)")
    assert(pin.coord ~= "Q7009", "an icon the client already shows is not drawn over (quest)")
end
-- a pin MapNotes keeps but hides is no reason to drop ours (nothing of the game shows there)
worldMap.EnumerateAllPins = function()
    local listed = { { GetPosition = function() return 0.300, 0.300 end,
        IsShown = function() return false end } }
    local i = 0
    return function() i = i + 1; return listed[i] end
end
pinned = {}
provider:RefreshAllData()
local shownPOI
for _, pin in ipairs(pinned) do if pin.coord == "501" then shownPOI = pin end end
assert(shownPOI, "a hidden pin of the client does not block ours")
worldMap.EnumerateAllPins = nil
pinned = {}

-- the probe writes nothing unless it is switched on for a local test
pinned = {}
provider:RefreshAllData()
assert(NearbyMapNotesDB.probe == nil and (NearbyMapNotesDB.trace or {})[1] == nil,
    "probe off by default: nothing recorded")
NearbyMapNotesDB.probeOn = true
pinned = {}
provider:RefreshAllData()
assert((NearbyMapNotesDB.trace or {})[1] ~= nil, "probe on: a trace entry is written")
NearbyMapNotesDB.probeOn = nil
NearbyMapNotesDB.trace = nil
pinned = {}

-- /nmn blizzard off: none of them
NearbyMapNotesDB.blizzardOff = true
pinned = {}
provider:RefreshAllData()
for _, pin in ipairs(pinned) do
    assert(pin.pluginName ~= "Blizzard", "blizzard pins off: " .. tostring(pin.coord))
end
NearbyMapNotesDB.blizzardOff = nil
