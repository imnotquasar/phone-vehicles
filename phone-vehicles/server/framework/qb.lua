-- =========================================================================
--  QBCore framework adapter for phone-vehicles.
-- =========================================================================

local function isQb()
    local desired = Config.Framework
    if desired == 'esx' then return false end
    if desired == 'qb' then return true end
    -- auto: prefer ESX if both started; activate QB only if ESX is not
    if GetResourceState('es_extended') == 'started' then return false end
    return GetResourceState('qb-core') == 'started'
end

if not isQb() then return end

local QBCore = exports['qb-core']:GetCoreObject()
local cfg = Config.VehicleSource.qb

local adapter = {
    name = 'qb',
}

---@param source number
function adapter:getIdentifier(source)
    local player = QBCore.Functions.GetPlayer(source)
    return player and player.PlayerData.citizenid or nil
end

---@param source number
function adapter:getName(source)
    local player = QBCore.Functions.GetPlayer(source)
    if not player then return 'Unknown' end
    local ci = player.PlayerData.charinfo or {}
    return ((ci.firstname or '') .. ' ' .. (ci.lastname or '')):gsub('^%s+', '')
end

---@param source number
---@param account string
function adapter:getMoney(source, account)
    local player = QBCore.Functions.GetPlayer(source)
    if not player then return 0 end
    if account == 'money' then account = 'cash' end
    return player.PlayerData.money[account] or 0
end

---@param source number
function adapter:removeMoney(source, account, amount)
    if amount <= 0 then return true end
    local player = QBCore.Functions.GetPlayer(source)
    if not player then return false end
    if account == 'money' then account = 'cash' end
    if self:getMoney(source, account) < amount then return false end
    return player.Functions.RemoveMoney(account, amount, 'phone-vehicles')
end

---@param source number
function adapter:addMoney(source, account, amount)
    if amount <= 0 then return true end
    local player = QBCore.Functions.GetPlayer(source)
    if not player then return false end
    if account == 'money' then account = 'cash' end
    return player.Functions.AddMoney(account, amount, 'phone-vehicles')
end

---@param identifier string
function adapter:sourceFromIdentifier(identifier)
    local player = QBCore.Functions.GetPlayerByCitizenId(identifier)
    return player and player.PlayerData.source or nil
end

---@param source number
function adapter:getOwnedVehicles(source)
    local identifier = self:getIdentifier(source)
    if not identifier then return {} end

    local cols = { ('`%s` AS owner_col'):format(cfg.ownerColumn), ('`%s` AS plate_col'):format(cfg.plateColumn), ('`%s` AS vehicle_col'):format(cfg.vehicleColumn) }
    if cfg.modelColumn then cols[#cols + 1] = ('`%s` AS model_col'):format(cfg.modelColumn) end
    if cfg.stateColumn then cols[#cols + 1] = ('`%s` AS state_col'):format(cfg.stateColumn) end

    local sql = ('SELECT %s FROM `%s` WHERE `%s` = ?'):format(table.concat(cols, ', '), cfg.table, cfg.ownerColumn)
    local rows = MySQL.query.await(sql, { identifier }) or {}

    local out = {}
    for _, row in ipairs(rows) do
        local mods = {}
        if row.vehicle_col then
            local ok, decoded = pcall(json.decode, row.vehicle_col)
            if ok and type(decoded) == 'table' then mods = decoded end
        end
        local model = row.model_col or mods.model or mods.modelName or 'Unknown'
        out[#out + 1] = {
            plate = (row.plate_col or ''):gsub('%s+$', ''),
            model = model,
            stored = row.state_col == nil and true or row.state_col == 1,
            vehicle = mods,
        }
    end
    return out
end

---@param source number
---@param plate string
function adapter:playerOwnsVehicle(source, plate)
    local identifier = self:getIdentifier(source)
    if not identifier then return false, 'NOT_LOADED' end
    local stateSelect = cfg.stateColumn and (', `' .. cfg.stateColumn .. '` AS state_col') or ''
    local sql = ('SELECT `%s` AS owner_col%s FROM `%s` WHERE `%s` = ? LIMIT 1'):format(cfg.ownerColumn, stateSelect, cfg.table, cfg.plateColumn)
    local row = MySQL.single.await(sql, { plate })
    if not row then return false, 'INVALID_VEHICLE' end
    if row.owner_col ~= identifier then return false, 'NOT_OWNER' end
    if cfg.requireStored and cfg.stateColumn and row.state_col ~= 1 then return false, 'NOT_STORED' end
    return true
end

---@param fromIdentifier string
---@param toIdentifier string
---@param plate string
function adapter:transferVehicle(fromIdentifier, toIdentifier, plate)
    local sql = ('UPDATE `%s` SET `%s` = ? WHERE `%s` = ? AND `%s` = ?'):format(cfg.table, cfg.ownerColumn, cfg.ownerColumn, cfg.plateColumn)
    local affected = MySQL.update.await(sql, { toIdentifier, fromIdentifier, plate })
    return (affected or 0) > 0
end

_G.PhoneVehiclesFramework = adapter
print(('^2[phone-vehicles]^7 framework adapter loaded: %s'):format(adapter.name))
