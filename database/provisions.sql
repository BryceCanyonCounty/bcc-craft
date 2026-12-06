-- Optional RedM test catalog for the camp cooking recipe.
-- These keys match the existing Feather Inventory PNG filenames.
-- Existing definitions and owned items are preserved.
INSERT INTO items (name, display_name, description, max_quantity, max_stack_size, weight,
                   usable, category_id, type, instance_mode)
SELECT provisions.name, provisions.display_name, provisions.description, 20, 10, 0.10,
       0, categories.id, 'item_item', 'stack'
FROM categories
CROSS JOIN (
    SELECT 'provision_meat_prime_beef' AS name, 'Prime Beef' AS display_name,
           'Raw prime beef for camp cooking.' AS description
    UNION ALL SELECT 'consumable_herb_wild_mint', 'Wild Mint', 'A herb used to season meat.'
    UNION ALL SELECT 'consumable_prime_beef_wild_mint_cooked', 'Minty Prime Beef', 'Cooked prime beef seasoned with wild mint.'
) AS provisions
WHERE categories.name = 'provisions'
ON DUPLICATE KEY UPDATE name = items.name;
