# BCC Craft for Feather

BCC Craft provides configurable fixed stations for RedM. A station exposes
recipes by tag, while Feather Inventory owns the transaction that consumes
inputs and delivers the whole batch. This branch uses Feather Core, Inventory,
Settings, Menu v2, Toolkit and Feather MySQL.

## Configuration

- `config.lua` defines station coordinates, routing bucket, interaction and
  work radius, and recipe tags. Recipe IDs are stable. Increment
  `CatalogRevision` when editing recipe rules.
- A recipe has inputs, outputs and optional presence-only tools in
  `required`. Use existing Inventory item keys and ordinary stack definitions.
  Keep labels in `translations/<locale>.lua`. The player's Feather Settings selection
  controls the UI, with English fallback.
- `demo_bench` offers Regular Revolver → Split Point Revolver, one for one.
  `demo_campfire` is off by default. Its Minty Prime Beef recipe takes Prime
  Beef and Wild Mint. All three keys match icons already in Feather Inventory.
- `database/provisions.sql` is an optional catalog installation for the
  campfire check. Run it against the Feather database and confirm the three
  active stack definitions before enabling `demo_campfire`. It keeps
  existing rows. The new provisions are registered as inventory stacks.
  A food provider must define any eating behavior and effects.

## Testing controls

The server convar `bcc_craft_settlement` defaults to `0`, which allows recipe
browsing but disables craft starts. Use `set bcc_craft_settlement 1` on an
isolated test server for inventory-changing checks. Use
`set bcc_craft_settlement 0` to return to preview. Both recipes are configured
for three seconds per batch unit and at most five units.

On startup, Craft creates `bcc_craft_settlements` and Inventory creates the
exchange receipt table. The tables track settlement separately. Restarting
Craft discards unsubmitted timers and resolves submitted operations using
their saved request. An admitted Inventory transaction can finish during
disconnect or shutdown. Check the receipt to determine what committed.

The offline fixtures use Lua 5.4. From the resource root, supply the Craft
root to `tests/server_spec.lua` and both the Craft and Menu v2 roots to
`tests/client_spec.lua`. Live asset rendering, placement, inventory
transactions and Gunsmith/Ammunition behavior require a RedM session.

For the isolated development server, enable `bcc_craft_recovery_probe`
alongside settlement and run `BccCraftProbeLostReply <serverId>` in the
server console. It arms one successful craft for the player's current
session for two minutes. Inventory commits real items and Craft leaves
its submission pending. Restart Craft after the probe reports the commit.
Expect the same operation ID to recover as committed without a second
exchange. This simulates Craft losing its reply after an acknowledged
Inventory commit. Disable the probe and settlement afterwards.
