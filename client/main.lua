local core = exports['feather-core']
local menu = exports['feather-menu-v2']
local toolkit = exports['feather-toolkit']
local locale = 'en_us'
local group, prompt, promptEnabled
local open, opening, menuId, rpcBusy
local Draw

local function Text(key, ...)
    return CraftText(locale, key, ...)
end

local function Require(result)
    if not result or not result.ok then error(result and result.code or 'not_ready') end
    return result.value
end

local function DestroyMenu()
    local old = menuId
    menuId = nil
    if old then pcall(function() menu:DestroyMenu(old) end) end
end

local function Close()
    open, opening = nil, nil
    DestroyMenu()
end

local function SetPrompt(enabled)
    if prompt and promptEnabled ~= enabled then
        if toolkit:SetPromptEnabled(prompt, enabled).ok then promptEnabled = enabled end
    end
end

local function RebuildPrompt()
    if prompt then toolkit:RemovePrompt(prompt) end
    local result = toolkit:CreatePrompt({ control=GetHashKey('INPUT_CONTEXT_X'), groupId=group,
        label=Text('interact'), enabled=false, visible=false, pulsing=false })
    prompt = result.ok and result.value.id or nil
    promptEnabled = false
end

local function Call(route, payload)
    local result, transport = core:CallRPCAsync('bcc.craft.' .. route .. '.v1', payload, nil, 12000)
    if type(result) == 'table' then return result end
    return { ok=false, code=type(transport) == 'table' and transport.code or 'not_ready' }
end

local function StatusText(status)
    if not status then return nil end
    if status.state == 'running' then return Text('running', (status.remainingMs or 0) / 1000) end
    return Text(status.reason or status.state) or Text('failed')
end

local function Busy(status)
    return status and (status.state == 'running' or status.state == 'settling' or status.state == 'recovery')
end

local function ApplyCatalog(view, catalog)
    view.catalog, view.selected = catalog, nil
    -- A completed journal entry is history when browsing the station.
    local status = catalog.status
    view.status = status and status.state ~= 'complete' and status or nil
end

local function Refresh(view)
    local result = Call('list', { stationId=view.stationId })
    if open ~= view then return end
    if result.ok then
        ApplyCatalog(view, result.value)
    else
        view.error = result.code
    end
end

local function Action(view, callback)
    if rpcBusy or open ~= view then return end
    rpcBusy = true
    CreateThread(function()
        local ok, failure = pcall(callback)
        rpcBusy = false
        if open ~= view then return end
        if not ok then
            print(('[bcc-craft] menu action failed: %s'):format(tostring(failure)))
            view.error = 'not_ready'
        end
        Draw(view)
    end)
end

local function Entries(add, recipe, role, batch)
    local entries = recipe[role]
    if not entries or #entries == 0 then return end
    add('subheader', { value=Text(role) })
    for _, item in ipairs(entries) do
        local label = Text('item_' .. item.itemName) or recipe.names[item.itemName]
        add('textdisplay', { value=Text('quantity', item.quantity * batch, label) })
    end
end

local function Build(view)
    DestroyMenu()
    local station = CraftConfig.Stations[view.stationId]
    menuId = Require(menu:CreateMenu({ key='craft', size={ width='25rem', maxWidth='90vw', maxHeight='85vh' },
        theme={ preset='redemption' } })).menuId
    local id = menuId
    local page = Require(menu:CreatePage(id, { key='craft' })).pageId
    local index = 0
    local function Add(kind, spec, callback)
        index = index + 1
        spec.key = 'craft-' .. index
        return Require(menu:AddElement(id, page, kind, spec, callback)).elementId
    end
    local function Button(label, callback, disabled)
        Add('button', { label=label, disabled=disabled == true }, callback)
    end
    Add('header', { slot='header', value=Text(station.label) })
    view.statusElement, view.page = nil, page
    if view.error then Add('textdisplay', { value=Text(view.error) or Text('failed') }) end

    local catalog = view.catalog
    local status = StatusText(view.status)
    if status then view.statusElement = Add('textdisplay', { value=status }) end
    if Busy(view.status) then
        if view.status.state == 'running' then
            Button(Text('cancel'), function()
                Action(view, function()
                    local result = Call('cancel', { stationId=view.stationId, operationId=view.status.id })
                    if result.ok then
                        view.status, view.error = result.value, nil
                        if not Busy(view.status) then Refresh(view) end
                    else view.error = result.code end
                end)
            end)
        end
    elseif catalog and view.selected then
        local recipe = view.selected
        Add('subheader', { value=Text(recipe.label) })
        if recipe.icon then
            Add('imagebox', { image='https://cfx-nui-feather-inventory/ui/images/items/' .. recipe.icon .. '.png',
                alt=Text(recipe.label), width='5rem', height='5rem', objectFit='contain', disabled=true })
        end
        local batch = view.batch
        Entries(Add, recipe, 'inputs', batch)
        Entries(Add, recipe, 'required', 1)
        Entries(Add, recipe, 'outputs', batch)
        Add('textdisplay', { value=Text('batch', batch, recipe.unitMs * batch / 1000) })
        if recipe.reason then Add('textdisplay', { value=Text(recipe.reason) or Text('failed') }) end
        if recipe.maxBatch > 1 then
            Button('-', function() view.batch = math.max(1, view.batch - 1); Draw(view) end, batch == 1)
            Button('+', function() view.batch = math.min(recipe.maxBatch, view.batch + 1); Draw(view) end,
                batch == recipe.maxBatch)
        end
        Button(Text('confirm'), function()
            Action(view, function()
                local result = Call('start', { stationId=view.stationId, recipeId=recipe.id, batch=batch,
                    revision=catalog.revision, quote=catalog.quote })
                if result.ok then view.status, view.selected, view.error = result.value, nil, nil
                else view.error = result.code end
            end)
        end, not catalog.enabled or recipe.maxBatch < batch)
        Button(Text('back'), function() view.selected, view.error = nil, nil; Draw(view) end)
    elseif catalog then
        if not catalog.enabled then Add('textdisplay', { value=Text('disabled') }) end
        if #catalog.recipes == 0 then Add('textdisplay', { value=Text('empty') }) end
        for _, recipe in ipairs(catalog.recipes) do
            local label = ('%s · %s'):format(Text(recipe.category), Text(recipe.label))
            Button(label, function()
                view.selected, view.batch, view.error = recipe, 1, nil
                Draw(view)
            end)
        end
        Button(Text('refresh'), function()
            Action(view, function() view.error = nil; Refresh(view) end)
        end)
    end
    Button(Text('exit'), Close)
    Require(menu:RegisterMenuLifecycle(id, function(event)
        if event.event == 'closed' and id == menuId then Close() end
    end))
    Require(menu:OpenMenu(id, { pageId=page, replace=false }))
end

Draw = function(view)
    if view ~= open then return end
    local ok, failure = pcall(Build, view)
    if not ok then
        print(('[bcc-craft] menu failed: %s'):format(tostring(failure)))
        Close()
    end
end

local function Poll(view)
    if open ~= view then return end
    if Busy(view.status) and not rpcBusy then
        rpcBusy = true
        local ok, result = pcall(Call, 'status', { stationId=view.stationId })
        rpcBusy = false
        if open ~= view then return end
        if ok and result.ok then
            local previous = view.status.state
            view.status = result.value
            if not Busy(view.status) then
                local terminal = view.status
                Action(view, function()
                    Refresh(view)
                    if terminal then view.status = terminal end
                end)
            elseif previous ~= view.status.state then
                Draw(view)
            elseif menuId and view.statusElement then
                menu:UpdateElement(menuId, view.page, view.statusElement, { value=StatusText(view.status) })
            end
        elseif ok and (result.code == 'station_unavailable' or result.code == 'character_required'
            or result.code == 'character_session_expired' or result.code == 'stale_session') then
            Close()
        end
    end
    SetTimeout(500, function() Poll(view) end)
end

local function Open(stationId)
    if opening or open or rpcBusy then return end
    local view = { stationId=stationId }
    opening = view
    CreateThread(function()
        local ok, result = pcall(Call, 'list', { stationId=stationId })
        if opening ~= view then return end
        opening = nil
        if not ok then return end
        if result.ok then ApplyCatalog(view, result.value)
        else view.error = result.code end
        open = view
        Draw(view)
        if open == view then SetTimeout(500, function() Poll(view) end) end
    end)
end

AddEventHandler('feather-core:locale:changed', function(selected)
    if type(selected) ~= 'string' then return end
    locale = selected
    if group then RebuildPrompt() end
    if open then Draw(open) end
end)

AddEventHandler('Feather:Character:Logout', Close)

AddEventHandler('onClientResourceStop', function(resource)
    if resource == GetCurrentResourceName() or resource == 'feather-menu-v2' or resource == 'feather-core' then Close() end
    if resource == GetCurrentResourceName() and prompt then pcall(function() toolkit:RemovePrompt(prompt) end) end
    if resource == 'feather-toolkit' then prompt, promptEnabled = nil, nil end
end)

CreateThread(function()
    if not core:AwaitReady(30000).ok or not menu:AwaitReady(30000).ok then return end
    local settings = core:CallRPCAsync('core.account.settings.get.v1', {})
    if settings and settings.ok then locale = settings.value.locale end
    group = GetRandomIntInRange(1, 2147483647)
    RebuildPrompt()
    while true do
        local ped = PlayerPedId()
        local coords = GetEntityCoords(ped)
        local nearby, distance
        if open and (IsEntityDead(ped) or #(coords - CraftConfig.Stations[open.stationId].coords)
            > CraftConfig.Stations[open.stationId].workRadius) then Close() end
        if not open and not opening and not IsEntityDead(ped) then
            for id, station in pairs(CraftConfig.Stations) do
                local candidate = #(coords - station.coords)
                if station.enabled and candidate <= station.interactRadius and (not distance or candidate < distance) then
                    nearby, distance = id, candidate
                end
            end
        end
        if not prompt and GetResourceState('feather-toolkit') == 'started' then RebuildPrompt() end
        SetPrompt(nearby ~= nil)
        if nearby and prompt then
            local label = CreateVarString(10, 'LITERAL_STRING', Text(CraftConfig.Stations[nearby].label))
            UiPromptSetActiveGroupThisFrame(group, label, 1, 0, 0, 0)
            local completion = toolkit:IsPromptCompleted(prompt)
            if completion.ok and completion.value.completed then Open(nearby) end
        end
        Wait(nearby and 0 or 250)
    end
end)
