local core = exports['feather-core']
local inventory = exports['feather-inventory']
local active, locks, quotes = {}, {}, {}
local recoveryProbe, heldRecovery
local nextQuote = 0
local accepting = false

local function Ok(value) return { ok=true, value=value } end
local function Err(code, details) return { ok=false, code=code, message='Craft request refused.', details=details } end
local function Enabled() return GetConvarInt('bcc_craft_settlement', 0) == 1 end
local function RecoveryProbeEnabled() return GetConvarInt('bcc_craft_recovery_probe', 0) == 1 end
local function SessionCurrent(context)
    return core:IsSessionCurrent(context.source, context.sessionId, context.characterId) == true
end

local function StationRefusal(context, station, work)
    if not station or not station.enabled then return 'station_disabled' end
    if not SessionCurrent(context) then return 'stale_session' end
    local bucket = GetPlayerRoutingBucket(context.source)
    if bucket ~= station.bucket then
        return 'station_wrong_bucket', { playerBucket=bucket, stationBucket=station.bucket }
    end
    local ped = GetPlayerPed(context.source)
    if not ped or ped == 0 then return 'station_ped_unavailable' end
    local radius = work and station.workRadius or station.interactRadius
    local coords = GetEntityCoords(ped)
    local distance = #(coords - station.coords)
    if distance > radius then
        return 'station_unavailable', { distance=distance, radius=radius,
            player={ x=coords.x, y=coords.y, z=coords.z },
            station={ x=station.coords.x, y=station.coords.y, z=station.coords.z } }
    end
end

local function InRange(context, station, work)
    return StationRefusal(context, station, work) == nil
end

local function StationError(context, station, stationId, route, work)
    local reason, details = StationRefusal(context, station, work)
    if not reason then return end
    if GetConvarInt('bcc_craft_station_debug', 0) == 1 then
        print(('[bcc-craft] station=%s route=%s refusal=%s details=%s'):format(
            stationId, route, reason, json.encode(details or {})))
    end
    return Err(reason)
end

local function LifeStateError(context)
    if GetResourceState('feather-medical') ~= 'started' then return Err('station_health_unavailable') end
    local called, result = pcall(function()
        return exports['feather-medical']:GetCharacterLifeState(tonumber(context.source),
            { characterId=context.characterId, sessionId=context.sessionId })
    end)
    if not called or type(result) ~= 'table' or not result.ok or type(result.value) ~= 'table'
        or result.value.characterId ~= context.characterId or result.value.sessionId ~= context.sessionId then
        return Err('station_health_unavailable')
    end
    if result.value.lifeState ~= 'alive' then return Err('station_character_unavailable') end
end

local function Exclusive(character, callback)
    if locks[character] then return Err('busy') end
    locks[character] = true
    local ok, result = pcall(callback)
    locks[character] = nil
    if ok then return result end
    print(('[bcc-craft] operation failed: %s'):format(tostring(result)))
    return Err('not_ready')
end

local function SettlementReady()
    if not inventory:AwaitReady(0).ok then return false end
    local contract = inventory:GetCharacterStackExchangeContract()
    return contract.ok and contract.value.ready and contract.value.contractVersion == 1
end

local function Snapshot(character)
    if not inventory:AwaitReady(0).ok then return end
    local inventoryApi = inventory:initiate()
    local header = inventory:GetCharacterInventory(character)
    if not header.ok then return end
    local definitions = inventoryApi.Items.GetDefinitions()
    local items = inventoryApi.Inventory.GetInventoryItems(header.value.id)
    if not definitions.ok or not items.ok then return end
    local byName, counts = {}, {}
    for _, definition in ipairs(definitions.value) do byName[definition.name] = definition end
    for _, item in ipairs(items.value) do
        if item.metadata == nil or (type(item.metadata) == 'table' and next(item.metadata) == nil) then
            counts[item.name] = (counts[item.name] or 0) + 1
        end
    end
    return byName, counts
end

local function RowView(row)
    if not row then return nil end
    return { id=row.operation_id, state=row.state == 'pending' and 'recovery' or row.state, reason=row.reason }
end

local function View(job)
    local remaining = math.max(0, job.duration - ((GetGameTimer() - job.started) & 0xffffffff))
    return { id=job.request.operationId, state=job.state, remainingMs=remaining }
end

local function Resolve(row)
    if row.operation_id == heldRecovery and RecoveryProbeEnabled() then return end
    local request = json.decode(row.request_json)
    if type(request) ~= 'table' or request.operationId ~= row.operation_id
        or request.characterId ~= row.character_id then
        error('Craft settlement journal has an invalid request binding')
    end
    if not SettlementReady() then return end
    local result = inventory:CloseCharacterStackExchange(request)
    if result.ok then
        local state = result.value.state == 'committed' and 'complete' or 'cancelled'
        CraftJournal.Finish(row, state)
        if RecoveryProbeEnabled() then
            print(('[BccCraftProbeLostReply] recovered operation=%s result=%s'):format(row.operation_id, result.value.state))
        end
    end
end

local definitive = {
    insufficient_inputs=true, missing_required_item=true, limit_exceeded=true,
    item_unavailable=true, stale_session=true, denied=true, not_found=true
}

local function Settle(job, character)
    local request = job.request
    local row = { character_id=character, operation_id=request.operationId }
    if not Enabled() or not SettlementReady() or not InRange(request, job.station, true) then return end
    if LifeStateError(request) then return 'cancelled' end
    if not Enabled() or not InRange(request, job.station, true) then return 'cancelled' end
    if not CraftJournal.Stage(request, job.stationId) then return end
    if not Enabled() or LifeStateError(request) or not InRange(request, job.station, true) then
        Resolve(CraftJournal.Read(character))
        return
    end
    local result = inventory:ExchangeCharacterStacksOnce(request)
    if result.ok then
        local probe = recoveryProbe
        if result.value.state == 'committed' and RecoveryProbeEnabled() and probe
            and probe.source == request.source and probe.sessionId == request.sessionId
            and probe.characterId == request.characterId and ((GetGameTimer() - probe.armedAt) & 0xffffffff) <= 120000 then
            recoveryProbe, heldRecovery = nil, request.operationId
            print(('[BccCraftProbeLostReply] committed operation=%s; journal pending; restart bcc-craft to recover'):format(heldRecovery))
            return 'recovery'
        end
        CraftJournal.Finish(row, result.value.state == 'committed' and 'complete' or 'cancelled')
    elseif result.error and definitive[result.error.code] then
        -- Fence the operation before exposing a terminal failure.
        local sealed = inventory:CloseCharacterStackExchange(request)
        if sealed.ok then
            if sealed.value.state == 'committed' then
                CraftJournal.Finish(row, 'complete')
            else
                CraftJournal.Finish(row, 'failed', result.error.code)
            end
        end
    end
end

local function Tick(job)
    local character = job.request.characterId
    if active[character] ~= job or job.state ~= 'running' then return end
    if not Enabled() or not InRange(job.request, job.station, true) then
        job.state = 'cancelled'
        return
    end
    local now = GetGameTimer()
    if View(job).remainingMs > 0 and not locks[character] and ((now - job.lastLifeCheck) & 0xffffffff) >= 1000 then
        job.lastLifeCheck = now
        local denied = Exclusive(character, function() return LifeStateError(job.request) or Ok() end)
        if active[character] ~= job or job.state ~= 'running' then return end
        if not denied.ok then
            job.state = 'cancelled'
            return
        end
    end
    if View(job).remainingMs > 0 or locks[character] then
        SetTimeout(250, function() Tick(job) end)
        return
    end
    job.state = 'settling'
    local result = Exclusive(character, function()
        return Ok(Settle(job, character))
    end)
    job.state = result.ok and (result.value or 'settled') or 'recovery'
    if not SessionCurrent(job.request) then active[character] = nil end
end

local function OwnedJob(context)
    local job = active[context.characterId]
    if job and job.request.sessionId == context.sessionId then return job end
end

local function Status(context, stationId)
    local job = OwnedJob(context)
    if job and job.stationId == stationId and (job.state == 'running' or job.state == 'settling') then return View(job) end
    local row = CraftJournal.Read(context.characterId)
    if row and row.state == 'pending' then
        Resolve(row)
        row = CraftJournal.Read(context.characterId)
    end
    if job and job.stationId == stationId and job.state == 'cancelled' then return View(job) end
    if row and row.station_id == stationId and (not job or job.request.operationId == row.operation_id) then
        return RowView(row)
    end
    if job and job.stationId == stationId then
        return { id=job.request.operationId, state='failed', reason='not_ready' }
    end
end

local function List(context, payload, station)
    local definitions, counts = Snapshot(context.characterId)
    if not definitions then return Err('not_ready') end
    local recipes = {}
    for id, recipe in pairs(CraftConfig.Recipes) do
        if recipe.stationTag == station.tag then
            local reason = CraftCatalog.Check(recipe, definitions, counts, 1)
            local max = 0
            if not reason then
                for batch = 1, recipe.maxBatch do
                    if CraftCatalog.Check(recipe, definitions, counts, batch) then break end
                    max = batch
                end
            end
            local names = {}
            for _, role in ipairs({ 'inputs', 'outputs', 'required' }) do
                for _, entry in ipairs(recipe[role] or {}) do
                    local definition = definitions[entry.itemName]
                    names[entry.itemName] = definition and definition.display_name or entry.itemName
                end
            end
            recipes[#recipes + 1] = { id=id, label=recipe.label, category=recipe.category,
                unitMs=recipe.unitMs, maxBatch=max, reason=reason, names=names, inputs=recipe.inputs,
                outputs=recipe.outputs, required=recipe.required, icon=recipe.icon }
        end
    end
    table.sort(recipes, function(a, b) return a.id < b.id end)
    local status = Status(context, payload.stationId)
    local denied = StationError(context, station, payload.stationId, 'list_recheck')
    if denied then return denied end
    nextQuote = nextQuote + 1
    quotes[context.characterId] = { id=nextQuote, sessionId=context.sessionId, stationId=payload.stationId, source=context.source }
    return Ok({ recipes=recipes, revision=CraftConfig.CatalogRevision, quote=nextQuote,
        enabled=Enabled() and SettlementReady(), status=status })
end

local function Start(context, payload, station)
    if payload.revision ~= CraftConfig.CatalogRevision then return Err('stale_catalog') end
    local character = context.characterId
    local job = OwnedJob(context)
    if job and job.quote == payload.quote then
        if job.recipeId ~= payload.recipeId or job.batch ~= payload.batch or job.stationId ~= payload.stationId then
            return Err('invalid_input')
        end
        return Ok(Status(context, job.stationId))
    end
    if not Enabled() then return Err('disabled') end
    if not SettlementReady() then return Err('not_ready') end
    local previous = active[character]
    if previous and (previous.state == 'running' or previous.state == 'settling') then return Err('busy') end
    local quote = quotes[character]
    if not quote or quote.id ~= payload.quote or quote.sessionId ~= context.sessionId
        or quote.stationId ~= payload.stationId then return Err('stale_catalog') end
    local recipe = CraftConfig.Recipes[payload.recipeId]
    if not recipe or recipe.stationTag ~= station.tag then return Err('recipe_unavailable') end
    if not CraftCatalog.Integer(payload.batch, 1, recipe.maxBatch) then return Err('invalid_input') end
    local pending = CraftJournal.Read(character)
    if pending and pending.state == 'pending' then
        Resolve(pending)
        local refreshed = CraftJournal.Read(character)
        if refreshed and refreshed.state == 'pending' then return Err('transaction_outcome_unknown') end
        if refreshed and refreshed.state == 'complete' then return Err('stale_catalog') end
    end
    local definitions, counts = Snapshot(character)
    if not definitions then return Err('not_ready') end
    local reason, item = CraftCatalog.Check(recipe, definitions, counts, payload.batch)
    if reason then return Err(reason, { itemName=item }) end
    local operationId = DB.value('SELECT UUID()')
    if type(operationId) ~= 'string' or #operationId ~= 36 then return Err('not_ready') end
    local denied = LifeStateError(context) or StationError(context, station, payload.stationId, 'start_recheck')
    if denied then return denied end
    quotes[character] = nil
    local request = { operationId=operationId, characterId=character, sessionId=context.sessionId, source=tonumber(context.source),
        inputs=CraftCatalog.Entries(recipe, 'inputs', payload.batch),
        outputs=CraftCatalog.Entries(recipe, 'outputs', payload.batch),
        required=CraftCatalog.Entries(recipe, 'required', 1) }
    local started = GetGameTimer()
    job = { request=request, station=station, stationId=payload.stationId, state='running',
        recipeId=payload.recipeId, batch=payload.batch, quote=payload.quote, started=started, lastLifeCheck=started,
        duration=recipe.unitMs * payload.batch }
    active[character] = job
    SetTimeout(250, function() Tick(job) end)
    return Ok(View(job))
end

local function Cancel(context, payload)
    local job = OwnedJob(context)
    if not job or job.stationId ~= payload.stationId or job.request.operationId ~= payload.operationId then
        return Err('not_found')
    end
    if job.state == 'running' then job.state = 'cancelled' end
    return Ok(Status(context, job.stationId) or View(job))
end

local routes = {
    list=List, start=Start, cancel=Cancel,
    status=function(context, payload) return Ok(Status(context, payload.stationId)) end
}

RegisterCommand('BccCraftProbeLostReply', function(source, args)
    if source ~= 0 then return end
    local target = tonumber(args[1])
    if not accepting or not Enabled() or not RecoveryProbeEnabled() or #args ~= 1
        or not CraftCatalog.Integer(target, 1, 2147483647) or heldRecovery then
        print('[BccCraftProbeLostReply] refused: enable settlement and the probe, then supply one connected server ID')
        return
    end
    local result = core:GetSessionContext(target)
    if not result.ok then
        print('[BccCraftProbeLostReply] refused: a current character session is required')
        return
    end
    recoveryProbe = { source=target, sessionId=result.value.sessionId, characterId=result.value.characterId,
        armedAt=GetGameTimer() }
    print(('[BccCraftProbeLostReply] armed for source=%d for 120 seconds'):format(target))
end, true)

local function RegisterRoutes()
    for name, handler in pairs(routes) do
        local route = name
        local callback = handler
        local result = core:RegisterContractRPC('bcc.craft.' .. route .. '.v1', function(payload, _, context)
            if not accepting then return Err('not_ready') end
            if type(payload) ~= 'table' or type(payload.stationId) ~= 'string' then return Err('invalid_input') end
            if route == 'start' and (type(payload.recipeId) ~= 'string' or type(payload.quote) ~= 'number') then
                return Err('invalid_input')
            end
            local station = CraftConfig.Stations[payload.stationId]
            local denied = StationError(context, station, payload.stationId, route, route == 'cancel' or route == 'status')
            if denied then return denied end
            return Exclusive(context.characterId, function() return callback(context, payload, station) end)
        end, { requireCharacter=true, maxCalls=5, windowMs=1000, maxPayloadBytes=512, maxDepth=2, maxNodes=16 })
        assert(result.ok, 'Failed to register Craft route ' .. route)
    end
end

AddEventHandler('playerDropped', function()
    local dropped = tonumber(source)
    for character, job in pairs(active) do
        if job.request.source == dropped and job.state ~= 'settling' then active[character] = nil end
    end
    for character, quote in pairs(quotes) do
        if tonumber(quote.source) == dropped then quotes[character] = nil end
    end
end)

AddEventHandler('core.session.leaving.v1', function(session)
    local job = active[session.characterId]
    if job and job.request.sessionId == session.sessionId and job.state ~= 'settling' then
        active[session.characterId] = nil
    end
    local quote = quotes[session.characterId]
    if quote and quote.sessionId == session.sessionId then quotes[session.characterId] = nil end
end)

CreateThread(function()
    CraftCatalog.Validate(CraftConfig)
    assert(core:AwaitReady(30000).ok, 'Feather Core is not ready')
    assert(inventory:AwaitReady(30000).ok, 'Feather Inventory is not ready')
    CraftJournal.Start()
    RegisterRoutes()
    accepting = true
    local cursor = ''
    while true do
        local ok, rows = pcall(CraftJournal.Pending, cursor)
        if ok then
            for _, row in ipairs(rows) do
                cursor = row.character_id
                Exclusive(row.character_id, function() Resolve(row) end)
            end
            if #rows < 16 then cursor = '' end
        else
            print(('[bcc-craft] journal recovery scan failed: %s'):format(tostring(rows)))
        end
        Wait(10000)
    end
end)
