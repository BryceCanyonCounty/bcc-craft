CraftConfig = {
    CatalogRevision = 1,
    Stations = {
        demo_bench = {
            enabled = true, label = 'station_bench', tag = 'bench', bucket = 0,
            coords = vector3(-380.332, 728.298, 116.038), interactRadius = 2.0, workRadius = 3.0
        },
        demo_campfire = {
            -- Controlled fixture. Confirm placement and install the optional catalog row first.
            enabled = true, label = 'station_provisions', tag = 'provisions', bucket = 0,
            coords = vector3(-360.935, 747.945, 116.456), interactRadius = 2.0, workRadius = 3.0
        }
    },
    Recipes = {
        revolver_split_point = {
            label = 'recipe_split_point', category = 'category_ammo', stationTag = 'bench',
            icon = 'ammo_revolver_split_point',
            unitMs = 3000, maxBatch = 5,
            inputs = { { itemName = 'ammo_revolver_regular', quantity = 1 } },
            outputs = { { itemName = 'ammo_revolver_split_point', quantity = 1 } }
        },
        minty_prime_beef = {
            label = 'recipe_minty_prime_beef', category = 'category_provisions', stationTag = 'provisions',
            icon = 'consumable_prime_beef_wild_mint_cooked',
            unitMs = 3000, maxBatch = 5,
            inputs = { { itemName = 'provision_meat_prime_beef', quantity = 1 },
                { itemName = 'consumable_herb_wild_mint', quantity = 1 } },
            outputs = { { itemName = 'consumable_prime_beef_wild_mint_cooked', quantity = 1 } }
        }
    }
}
