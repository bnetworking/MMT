-- MMT next, Summon Me: the places of the Wuber network, in the order its drivers' lists count them
-- (a list names a place by its number, so this order is fixed: new ones only at the end), with their
-- zone, map and the short names people search for.
-- From Wuber 4.2.0 by Anita Lift (Core/Places.lua, github.com/WuberAddon/wuber), GPL-3.0-only.
local _, ns = ...
local P = {}
ns.SummonPlaces = P   -- { { name, zone, map, search words }, ... }
for line in ([[
Undercity|Tirisfal Glades|1458|uc u c under city the undercity ucity undercit
Orgrimmar|Durotar|1454|org og orgri orgrim orgrimar orgimmar
Thunder Bluff|Mulgore|1456|tb thunderbluff thunder bluf
Stormwind|Elwynn Forest|1453|sw storm wind stormwind city
Ironforge|Dun Morogh|1455|if iron forge
Darnassus|Teldrassil|1457|darn
Ratchet|The Barrens|1413|rachet ratchett rachett ratchit ratch ratchet docks
Crossroads|The Barrens|1413|the crossroads xroads xr cross roads
Gadgetzan|Tanaris|1446|gadgetzen gadgetsan gadget gz
Everlook|Winterspring|1452|ever look
Cenarion Hold|Silithus|1451|cenarion ch
Camp Mojache|Feralas|1444|mojache
Feathermoon Stronghold|Feralas|1444|feathermoon
Brackenwall Village|Dustwallow Marsh|1445|brackenwall bracken wall
Theramore|Dustwallow Marsh|1445|theramore isle
Splintertree Post|Ashenvale|1440|splintertree splinter tree
Sun Rock Retreat|Stonetalon Mountains|1442|sun rock sunrock
Shadowprey Village|Desolace|1443|shadowprey
Freewind Post|Thousand Needles|1441|freewind
Marshal's Refuge|Un'Goro Crater|1449|marshals marshal refuge
Nighthaven|Moonglade|1450|moonglade
Valormok|Azshara|1447|
Auberdine|Darkshore|1439|
Booty Bay|Stranglethorn Vale|1434|bootybay booty bb
Grom'gol|Stranglethorn Vale|1434|grom gol grom gromgol base camp
Tarren Mill|Hillsbrad Foothills|1424|tarrenmill tm
Southshore|Hillsbrad Foothills|1424|south shore
Light's Hope Chapel|Eastern Plaguelands|1423|lights hope light hope lhc
Kargath|Badlands|1418|
Stonard|Swamp of Sorrows|1435|
Hammerfall|Arathi Highlands|1417|
Revantusk Village|The Hinterlands|1425|revantusk
Thorium Point|Searing Gorge|1427|thorium
Menethil Harbor|Wetlands|1437|menethil menethil harbour
Blackrock Mountain|Burning Steppes|1428|blackrock black rock brm brd lbrs ubrs
Zul'Farrak|Tanaris|1446|zf zul farrak zulfarrak entrance
Dire Maul|Feralas|1444|dm diremaul dmn dme dmw dm north
Maraudon|Desolace|1443|mara
Scarlet Monastery|Tirisfal Glades|1420|sm scarlet sm cath sm arm sm lib sm gy
Razorfen Kraul|The Barrens|1413|rfk
Razorfen Downs|The Barrens|1413|rfd
Wailing Caverns|The Barrens|1413|wc
Stratholme|Eastern Plaguelands|1423|strat strath
Scholomance|Western Plaguelands|1422|scholo
Uldaman|Badlands|1418|ulda uld
Sunken Temple|Swamp of Sorrows|1435|st temple of atalhakkar
Shadowfang Keep|Silverpine Forest|1421|sfk shadowfang
Gnomeregan|Dun Morogh|1426|gnomer
Blackfathom Deeps|Ashenvale|1440|bfd blackfathom
Zul'Gurub|Stranglethorn Vale|1434|zg zul gurub
Onyxia's Lair|Dustwallow Marsh|1445|ony onyxia
Ahn'Qiraj|Silithus|1451|aq aq20 aq40 ahn qiraj ruins of ahnqiraj temple of ahnqiraj
The Barrens||1413|barrens
Tanaris||1446|
Winterspring||1452|ws
Silithus||1451|
Feralas||1444|
Desolace||1443|
Dustwallow Marsh||1445|dustwallow dwm
Thousand Needles||1441|needles 1k needles
Stonetalon Mountains||1442|stonetalon
Ashenvale||1440|
Un'Goro Crater||1449|ungoro un goro
Felwood||1448|
Azshara||1447|
Stranglethorn Vale||1434|stranglethorn stv
Hillsbrad Foothills||1424|hillsbrad
Eastern Plaguelands||1423|epl eastern plague
Western Plaguelands||1422|wpl western plague
Burning Steppes||1428|steppes
Searing Gorge||1427|
Badlands||1418|
Swamp of Sorrows||1435|sos
Blasted Lands||1419|
Arathi Highlands||1417|arathi
The Hinterlands||1425|hinterlands
Tirisfal Glades||1420|tirisfal
Silverpine Forest||1421|silverpine
Mount Hyjal||2482|hyjal mt hyjal
]]):gmatch("[^\n]+") do
    local name, zone, map, words = line:match("^(.-)|(.-)|(%d+)|(.*)$")
    P[#P + 1] = { name = name, zone = zone ~= "" and zone or nil, map = tonumber(map), words = words }
end
