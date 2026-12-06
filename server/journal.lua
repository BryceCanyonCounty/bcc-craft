CraftJournal = {}

function CraftJournal.Start()
    DB.exec([[CREATE TABLE IF NOT EXISTS bcc_craft_settlements (
        character_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
        operation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
        station_id VARCHAR(64) NOT NULL,
        request_json TEXT NOT NULL,
        state VARCHAR(16) NOT NULL,
        reason VARCHAR(64) NULL,
        PRIMARY KEY (character_id),
        KEY pending_crafts (state, character_id)
    ) ENGINE=InnoDB]])
    local tableInfo = DB.one([[SELECT ENGINE FROM information_schema.TABLES
        WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='bcc_craft_settlements']])
    assert(tableInfo and tableInfo.ENGINE == 'InnoDB', 'Craft settlement journal requires InnoDB')
    local key = DB.query('SHOW INDEX FROM bcc_craft_settlements WHERE Key_name=?', 'PRIMARY')
    assert(#key == 1 and key[1].Column_name == 'character_id' and not key[1].Sub_part,
        'Craft settlement journal requires one row per character')
    DB.query('SELECT character_id, operation_id, station_id, request_json, state, reason FROM bcc_craft_settlements LIMIT 0')
end

function CraftJournal.Read(character)
    return DB.one([[SELECT character_id, operation_id, station_id, request_json, state, reason
        FROM bcc_craft_settlements WHERE character_id=?]], character)
end

function CraftJournal.Stage(request, station)
    -- An unfinished intent may only be retired after Inventory resolves it.
    DB.exec([[INSERT INTO bcc_craft_settlements
        (character_id, operation_id, station_id, request_json, state, reason) VALUES (?, ?, ?, ?, 'pending', NULL)
        ON DUPLICATE KEY UPDATE
            operation_id=IF(state='pending',operation_id,VALUES(operation_id)),
            station_id=IF(state='pending',station_id,VALUES(station_id)),
            request_json=IF(state='pending',request_json,VALUES(request_json)),
            reason=IF(state='pending',reason,NULL), state='pending']],
        request.characterId, request.operationId, station, json.encode(request))
    local row = CraftJournal.Read(request.characterId)
    return row and row.operation_id == request.operationId and row.state == 'pending'
end

function CraftJournal.Finish(row, state, reason)
    DB.exec([[UPDATE bcc_craft_settlements SET state=?, reason=NULLIF(?, '')
        WHERE character_id=? AND operation_id=? AND state='pending']],
        state, reason or '', row.character_id, row.operation_id)
end

function CraftJournal.Pending(afterCharacter)
    return DB.query([[SELECT character_id, operation_id, station_id, request_json, state, reason
        FROM bcc_craft_settlements WHERE state='pending' AND character_id>?
        ORDER BY character_id LIMIT 16]], afterCharacter)
end
