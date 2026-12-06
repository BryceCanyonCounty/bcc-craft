local root, menuRoot = arg[1], arg[2]
dofile(menuRoot .. '/client/results.lua')
dofile(menuRoot .. '/client/validation.lua')
local function Ok(value) return { ok=true, value=value } end
local events, workers, buttons, timers = {}, {}, {}, {}
local shown, icon, promptLabel, used
local status = { state='complete', id='previous-operation' }
local messages = {}
local vector = {}
function vector3(x,y,z) return setmetatable({ x=x,y=y,z=z },vector) end
vector.__sub = function(a,b) return vector3(a.x-b.x,a.y-b.y,a.z-b.z) end
vector.__len = function(v) return math.sqrt(v.x*v.x + v.y*v.y + v.z*v.z) end
function AddEventHandler(event, callback) events[event] = callback end
function CreateThread(callback) workers[#workers+1] = coroutine.create(callback) end
function SetTimeout(_, callback) timers[#timers+1] = callback end
function Wait() coroutine.yield() end
function GetRandomIntInRange() return 12 end
function GetHashKey() return 13 end
function PlayerPedId() return 1 end
function GetEntityCoords() return CraftConfig.Stations.demo_bench.coords end
function IsEntityDead() return false end
function CreateVarString(_, _, value) return value end
function UiPromptSetActiveGroupThisFrame() end
function GetResourceState() return 'started' end
function GetCurrentResourceName() return 'bcc-craft' end
local function AssertValid(result) assert(result == nil, result and result.message) end

local recipe = { id='revolver_split_point', label='recipe_split_point', category='category_ammo',
    icon='ammo_revolver_split_point', unitMs=3000, maxBatch=2,
    inputs={ { itemName='ammo_revolver_regular', quantity=1 } },
    outputs={ { itemName='ammo_revolver_split_point', quantity=1 } }, names={} }

exports = {
    ['feather-core']={
        AwaitReady=function() return Ok() end,
        CallRPCAsync=function(_, route, payload)
            if route == 'core.account.settings.get.v1' then return Ok({ locale='es' }) end
            if route == 'bcc.craft.list.v1' then
                assert(payload.stationId == 'demo_bench')
                return Ok({ recipes={recipe}, enabled=true, revision=1, quote=1, status=status })
            end
            if route == 'bcc.craft.start.v1' then
                assert(payload.quote == 1 and payload.batch == 2 and payload.recipeId == recipe.id)
                return Ok({ state='running', remainingMs=6000, id='operation' })
            end
            assert(route == 'bcc.craft.status.v1')
            if status.id == 'operation' then return Ok(status) end
            return nil, { code='character_session_expired' }
        end
    },
    ['feather-toolkit']={
        CreatePrompt=function(_, spec) promptLabel=spec.label; return Ok({ id='prompt' }) end,
        RemovePrompt=function() return Ok() end,
        SetPromptEnabled=function() return Ok() end,
        IsPromptCompleted=function()
            local completed = not used
            used = true
            return Ok({ completed=completed })
        end
    },
    ['feather-menu-v2']={
        AwaitReady=function() return Ok() end,
        CreateMenu=function(_, spec)
            AssertValid(MenuValidation.Menu(spec, 'spec', true))
            buttons, icon, messages = {}, nil, {}
            return Ok({ menuId='bcc-craft:craft' })
        end,
        CreatePage=function() return Ok({ pageId='craft' }) end,
        AddElement=function(_, _, _, kind, spec, callback)
            AssertValid(MenuValidation.Element(kind, spec, 'spec'))
            if kind == 'button' then buttons[spec.label] = callback end
            if kind == 'imagebox' then icon = spec.image end
            if kind == 'textdisplay' then messages[spec.value] = true end
            return Ok({ elementId=spec.key })
        end,
        RegisterMenuLifecycle=function() return Ok() end,
        OpenMenu=function() shown = true; return Ok() end,
        DestroyMenu=function() shown = false; return Ok() end
    }
}

dofile(root .. '/config.lua')
dofile(root .. '/shared/locale.lua')
dofile(root .. '/translations/en_us.lua')
dofile(root .. '/translations/es.lua')
dofile(root .. '/client/main.lua')
assert(coroutine.resume(workers[1]))
assert(promptLabel == 'Fabricar')
assert(coroutine.resume(workers[2]))
assert(shown)
buttons['Munición · Cartuchos de punta partida para revólver']()
assert(icon == 'https://cfx-nui-feather-inventory/ui/images/items/ammo_revolver_split_point.png')
events['feather-core:locale:changed']('fr_fr')
assert(promptLabel == 'Craft')
local complete = CraftText('en_us', 'complete')
assert(not messages[complete])
buttons['+']()
buttons['Start crafting']()
assert(coroutine.resume(workers[3]))
assert(shown and buttons['Cancel craft'])
status = { state='complete', id='operation' }
timers[1]()
assert(coroutine.resume(workers[4]))
assert(shown and messages[complete])
buttons['Close']()
used = false
assert(coroutine.resume(workers[1]))
assert(coroutine.resume(workers[5]))
assert(shown and not messages[complete])
buttons['Refresh']()
assert(coroutine.resume(workers[6]))
assert(shown and not messages[complete])
buttons['Ammunition · Split Point revolver cartridges']()
buttons['+']()
buttons['Start crafting']()
assert(coroutine.resume(workers[7]))
status = { state='complete', id='previous-operation' }
timers[3]()
assert(not shown)
print('PASS Craft menu validation, Inventory icon, locale fallback, batch, fresh completion, reopen, refresh and session-expired close')
