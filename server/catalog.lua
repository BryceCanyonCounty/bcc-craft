CraftCatalog = {}

function CraftCatalog.Integer(value, min, max)
    return type(value) == 'number' and value % 1 == 0 and value >= min and value <= max
end

local Integer = CraftCatalog.Integer
local roles = { 'inputs', 'outputs', 'required' }
local supportedAmmo = { ammo_revolver_regular=true, ammo_revolver_split_point=true }

local function Key(value)
    return type(value) == 'string' and #value <= 64 and value:match('^[%w_.-]+$')
end

local function ValidateRecipe(path, recipe, tags)
    assert(Key(recipe.label) and CraftText('en_us', recipe.label)
        and Key(recipe.category) and CraftText('en_us', recipe.category)
        and tags[recipe.stationTag] and (recipe.icon == nil or Key(recipe.icon))
        and Integer(recipe.unitMs, 250, 15000)
        and Integer(recipe.maxBatch, 1, 10) and recipe.unitMs * recipe.maxBatch <= 60000, path)
    local seen = {}
    for _, role in ipairs(roles) do
        local entries = recipe[role] or (role == 'required' and {})
        local multiplier = role == 'required' and 1 or recipe.maxBatch
        assert(type(entries) == 'table' and #entries <= 8 and (#entries > 0 or role == 'required'), path .. '.' .. role)
        local total = 0
        for index, entry in pairs(entries) do
            local label = ('%s.%s[%s]'):format(path, role, tostring(index))
            assert(Integer(index, 1, #entries) and type(entry) == 'table' and Key(entry.itemName)
                and not seen[entry.itemName:lower()] and Integer(entry.quantity, 1, 100)
                and entry.quantity * multiplier <= 100, label)
            seen[entry.itemName:lower()] = true
            total = total + entry.quantity * multiplier
        end
        for index = 1, #entries do assert(entries[index], path .. '.' .. role) end
        assert(total <= 200, path .. '.' .. role)
    end
end

function CraftCatalog.Validate(config)
    assert(Integer(config.CatalogRevision, 1, 2147483647), 'CraftConfig.CatalogRevision')
    local tags = {}
    for id, station in pairs(config.Stations) do
        local path = 'CraftConfig.Stations.' .. tostring(id)
        assert(Key(id) and Key(station.tag) and Key(station.label) and CraftText('en_us', station.label)
            and type(station.enabled) == 'boolean' and Integer(station.bucket, 0, 2147483647)
            and type(station.coords) == 'vector3'
            and type(station.interactRadius) == 'number' and station.interactRadius > 0
            and type(station.workRadius) == 'number' and station.workRadius >= station.interactRadius
            and station.workRadius <= 20, path)
        tags[station.tag] = true
    end
    for id, recipe in pairs(config.Recipes) do
        local path = 'CraftConfig.Recipes.' .. tostring(id)
        assert(Key(id), path)
        ValidateRecipe(path, recipe, tags)
    end
end

function CraftCatalog.Entries(recipe, role, batch)
    local entries = {}
    for _, entry in ipairs(recipe[role] or {}) do
        entries[#entries + 1] = { itemName=entry.itemName, quantity=entry.quantity * batch }
    end
    return entries
end

function CraftCatalog.Check(recipe, definitions, counts, batch)
    local missing
    for _, role in ipairs(roles) do
        for _, entry in ipairs(recipe[role] or {}) do
            local definition = definitions[entry.itemName]
            if not definition or definition.instance_mode ~= 'stack'
                or (definition.type ~= 'item_item'
                    and not (definition.type == 'item_ammo' and supportedAmmo[entry.itemName])) then
                return 'item_unavailable', entry.itemName
            end
            local need = entry.quantity * (role == 'required' and 1 or batch)
            if not missing and role ~= 'outputs' and (counts[entry.itemName] or 0) < need then
                missing = role == 'required' and 'missing_required_item' or 'insufficient_inputs'
            end
        end
    end
    return missing
end
