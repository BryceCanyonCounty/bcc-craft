local root = arg[1]
local context = { source=7, sessionId='session', characterId='character' }
local function Ok(value) return { ok=true, value=value } end
local handlers, events, timers, workers = {}, {}, {}, {}
local now, health, bucket, enabled, live, playerPed = 0, 100, 0, 0, true, 1
local exchangeCalls, closeCalls, acknowledge, changeAfterStage, row = 0, 0, true, false, nil
local probeEnabled, commands = 0, {}
local inventoryReady = true
local committed
local sequence = 0

local vector = {}
vector.__sub = function(a, b) return vector3(a.x-b.x, a.y-b.y, a.z-b.z) end
vector.__len = function(v) return math.sqrt(v.x*v.x + v.y*v.y + v.z*v.z) end
function vector3(x, y, z) return setmetatable({x=x,y=y,z=z}, vector) end
local primitiveType = type
function type(v) return getmetatable(v) == vector and 'vector3' or primitiveType(v) end
local position
function GetPlayerPed() return playerPed end
function GetResourceState(resource) assert(resource == 'feather-medical'); return 'started' end
function GetEntityCoords() return position end
function GetPlayerRoutingBucket() return bucket end
function GetGameTimer() return now end
function GetConvarInt(name, default)
    if name == 'bcc_craft_settlement' then return enabled end
    if name == 'bcc_craft_recovery_probe' then return probeEnabled end
    return default
end
function RegisterCommand(name, callback) commands[name] = callback end
function CreateThread(f) workers[#workers+1] = coroutine.create(f) end
function SetTimeout(_, f) timers[#timers+1] = f end
function Wait() coroutine.yield() end
function AddEventHandler(event, cb) events[event] = cb end

local catalog, items = {}, {}
local function Balance(name)
    local count = 0
    for _, item in ipairs(items) do if item.name == name then count = count + 1 end end
    return count
end

local function Balances()
    local counts = {}
    for _, definition in ipairs(catalog) do counts[#counts + 1] = Balance(definition.name) end
    return table.concat(counts, ',')
end
local function Item(name, kind, amount)
    catalog[#catalog+1] = { name=name, type=kind, instance_mode='stack', display_name=name }
    for _ = 1, amount do items[#items+1] = { name=name } end
end
Item('ammo_revolver_regular', 'item_ammo', 8)
Item('ammo_revolver_split_point', 'item_ammo', 0)
Item('provision_meat_prime_beef', 'item_item', 4)
Item('consumable_herb_wild_mint', 'item_item', 4)
Item('consumable_prime_beef_wild_mint_cooked', 'item_item', 0)

exports = {
    ['feather-medical']={
        GetCharacterLifeState=function(_, source, requested)
            assert(source == context.source)
            return Ok({ characterId=requested.characterId, sessionId=requested.sessionId,
                lifeState=health > 0 and 'alive' or 'dead' })
        end
    },
    ['feather-core']={
        AwaitReady=function() return Ok() end,
        GetSessionContext=function(_, source) assert(source == context.source); return Ok(context) end,
        IsSessionCurrent=function(_, src, sid, cid)
            return live and src == context.source and sid == context.sessionId and cid == context.characterId
        end,
        RegisterContractRPC=function(_, route, callback, options)
            assert(options.requireCharacter and options.maxPayloadBytes == 512)
            handlers[route] = callback
            return Ok()
        end
    },
    ['feather-inventory']={
        AwaitReady=function() return inventoryReady and Ok() or { ok=false } end,
        GetCharacterStackExchangeContract=function() return Ok({ ready=true, contractVersion=1 }) end,
        GetCharacterInventory=function() return Ok({ id=9 }) end,
        initiate=function() return {
            Items={ GetDefinitions=function() return Ok(catalog) end },
            Inventory={ GetInventoryItems=function(id) assert(id == 9); return Ok(items) end }
        } end,
        ExchangeCharacterStacksOnce=function(_, request)
            exchangeCalls = exchangeCalls + 1
            assert(row and row.request_json == request and row.state == 'pending')
            assert(not committed or committed.operationId ~= request.operationId)
            for _, input in ipairs(request.inputs) do
                for _ = 1, input.quantity do
                    local index = 1
                    while items[index] and items[index].name ~= input.itemName do index = index + 1 end
                    assert(items[index], 'Commit debited a missing ingredient')
                    table.remove(items, index)
                end
            end
            for _, output in ipairs(request.outputs) do
                for _ = 1, output.quantity do items[#items+1] = { name=output.itemName } end
            end
            committed = request
            if acknowledge then return Ok({ state='committed' }) end
            return { ok=false, error={ code='transaction_outcome_unknown' } }
        end,
        CloseCharacterStackExchange=function(_, request)
            closeCalls = closeCalls + 1
            assert(request == row.request_json)
            return Ok({ state=committed == request and 'committed' or 'closed' })
        end
    }
}
DB = { value=function(query)
    assert(query == 'SELECT UUID()')
    sequence = sequence + 1
    return ('00000000-0000-0000-0000-%012d'):format(sequence)
end }
json = { decode=function(value) return value end }
CraftJournal = {
    Start=function() end,
    Read=function() return row end,
    Pending=function() return row and row.state == 'pending' and { row } or {} end,
    Stage=function(request, station)
        assert(not row or row.state ~= 'pending')
        row = { character_id=request.characterId, operation_id=request.operationId, station_id=station,
            state='pending', request_json=request }
        if changeAfterStage then bucket = 1 end
        return true
    end,
    Finish=function(expected, state, reason)
        assert(row.character_id == expected.character_id and row.operation_id == expected.operation_id)
        row.state, row.reason = state, reason
    end
}

dofile(root .. '/config.lua')
position = CraftConfig.Stations.demo_bench.coords
dofile(root .. '/shared/locale.lua')
dofile(root .. '/translations/en_us.lua')
dofile(root .. '/translations/es.lua')
dofile(root .. '/server/catalog.lua')
dofile(root .. '/server/main.lua')
assert(coroutine.resume(workers[1]))
assert(CraftText('fr_fr', 'confirm') == 'Start crafting' and CraftText('es', 'confirm') ~= 'Start crafting')

local function Call(route, params)
    return handlers['bcc.craft.' .. route .. '.v1'](params, context.source, context)
end
local function List(station)
    local result = Call('list', { stationId=station })
    assert(result.ok, result.code)
    return result.value
end
local function Start(station, listed, recipe, batch)
    return Call('start', { stationId=station, revision=listed.revision, quote=listed.quote, recipeId=recipe, batch=batch })
end
local function Tick(elapsed)
    now = now + elapsed
    local queued = timers
    timers = {}
    for _, run in ipairs(queued) do run() end
end
local bench = 'demo_bench'
local beef = 'demo_campfire'
local ammo = 'revolver_split_point'
local initial = List(bench)
assert(#initial.recipes == 1 and initial.recipes[1].id == ammo and initial.recipes[1].maxBatch == 5)
bucket = 1
assert(Call('list', { stationId=bench }).code == 'station_wrong_bucket')
bucket, health = 0, 0
local zeroHealthList = List(bench)
assert(#zeroHealthList.recipes == 1)
enabled = 1
assert(Start(bench, zeroHealthList, ammo, 1).code == 'station_character_unavailable')
enabled = 0
health, playerPed = 100, 0
assert(Call('list', { stationId=bench }).code == 'station_ped_unavailable')
playerPed = 1
initial = List(bench)
assert(Start(bench, initial, ammo, 1).code == 'disabled')
enabled = 1
assert(Start(bench, initial, 'minty_prime_beef', 1).code == 'recipe_unavailable')
assert(Start(bench, initial, ammo, 6).code == 'invalid_input')
local first = Start(bench, initial, ammo, 2).value
assert(first.state == 'running' and first.remainingMs == 6000)
assert(Start(bench, initial, ammo, 2).value.id == first.id)
assert(Start(bench, initial, ammo, 3).code == 'invalid_input')
Tick(5999)
assert(exchangeCalls == 0)
Tick(1)
assert(exchangeCalls == 1 and row.state == 'complete')
assert(committed.inputs[1].quantity == 2 and committed.outputs[1].quantity == 2)
assert(Start(bench, initial, ammo, 2).value.state == 'complete' and exchangeCalls == 1)
assert(Balances() == '6,2,4,4,0')
assert(Call('cancel', { stationId=bench, operationId=first.id }).value.state == 'complete')
assert(Balances() == '6,2,4,4,0')

local cancel = Start(bench, List(bench), ammo, 1).value
Tick(2999)
assert(Call('cancel', { stationId=bench, operationId=cancel.id }).value.state == 'cancelled')
Tick(1)
assert(exchangeCalls == 1 and Balances() == '6,2,4,4,0')
assert(Start(bench, List(bench), ammo, 1).ok)
local benchPosition = position
position = vector3(position.x + 30, position.y, position.z)
Tick(3000)
position = benchPosition
assert(exchangeCalls == 1 and List(bench).status.state == 'cancelled' and Balances() == '6,2,4,4,0')
assert(Start(bench, List(bench), ammo, 1).ok)
health = 0
Tick(3000)
health = 100
assert(exchangeCalls == 1 and List(bench).status.state == 'cancelled')

local function AssertSessionCleanup(event, param)
    local job = Start(bench, List(bench), ammo, 1).value
    events[event](param)
    assert(Call('cancel', { stationId=bench, operationId=job.id }).code == 'not_found')
    Tick(3000)
    assert(exchangeCalls == 1 and Balances() == '6,2,4,4,0')
end
source = context.source
AssertSessionCleanup('playerDropped')
AssertSessionCleanup('core.session.leaving.v1', context)
assert(Start(bench, List(bench), ammo, 1).ok)
inventoryReady = false
Tick(3000)
inventoryReady = true
assert(List(bench).status.state == 'failed' and List(bench).status.reason == 'not_ready')
assert(exchangeCalls == 1 and Balances() == '6,2,4,4,0')
assert(Start(bench, List(bench), ammo, 1).ok)
live = false
Tick(3000)
live = true
assert(exchangeCalls == 1 and List(bench).status.state == 'cancelled')

changeAfterStage = true
assert(Start(bench, List(bench), ammo, 1).ok)
Tick(3000)
bucket, changeAfterStage = 0, false
assert(exchangeCalls == 1 and row.state == 'cancelled' and closeCalls == 1)

acknowledge = false
assert(Start(bench, List(bench), ammo, 1).ok)
Tick(3000)
assert(row.state == 'pending' and exchangeCalls == 2)
assert(List(bench).status.state == 'complete' and closeCalls == 2 and exchangeCalls == 2)

CraftConfig.Stations[beef].enabled = true
position = CraftConfig.Stations[beef].coords
local provisions = List(beef)
assert(#provisions.recipes == 1 and provisions.recipes[1].id == 'minty_prime_beef')
assert(Call('list', { stationId=bench }).code == 'station_unavailable')
assert(Start(beef, provisions, ammo, 1).code == 'recipe_unavailable')
acknowledge = true
assert(Start(beef, provisions, 'minty_prime_beef', 1).ok)
Tick(3000)
assert(row.state == 'complete' and committed.inputs[2].itemName == 'consumable_herb_wild_mint')
assert(committed.outputs[1].itemName == 'consumable_prime_beef_wild_mint_cooked')
probeEnabled = 1
commands.BccCraftProbeLostReply(0, {'7'})
assert(Start(beef, List(beef), 'minty_prime_beef', 1).ok)
Tick(3000)
local operation = row.operation_id
assert(row.state == 'pending' and List(beef).status.state == 'recovery' and exchangeCalls == 4 and closeCalls == 2)
assert(Balances() == '5,3,2,2,2')
dofile(root .. '/server/main.lua')
assert(coroutine.resume(workers[#workers]))
assert(row.state == 'complete' and row.operation_id == operation and exchangeCalls == 4 and closeCalls == 3)
assert(List(beef).status.state == 'complete' and closeCalls == 3)
assert(Balances() == '5,3,2,2,2')

local unsubmitted = Start(beef, List(beef), 'minty_prime_beef', 1).value
timers = {} -- RedM discards timers with the stopped resource runtime.
dofile(root .. '/server/main.lua')
assert(coroutine.resume(workers[#workers]))
Tick(3000)
assert(Call('cancel', { stationId=beef, operationId=unsubmitted.id }).code == 'not_found')
assert(List(beef).status.id == operation and exchangeCalls == 4 and Balances() == '5,3,2,2,2')
print('PASS Craft station scope, batch, cancel race, departure, death, disconnect, session exit, outage, restart, exact balances and localization')
