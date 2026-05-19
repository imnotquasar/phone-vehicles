-- =========================================================================
--  ESX framework adapter for phone-vehicles. Loaded for ALL frameworks; the
--  module decides at boot if it should activate based on Config.Framework
--  and whether es_extended is started.
-- =========================================================================

local function isEsx()
    local desired = Config.Framework
    if desired == 'qb' then return false end
    if desired == 'esx' then return true end
    -- auto
    return GetResourceState('es_extended') == 'started'
end

if not isEsx() then return end

local ESX = exports['es_extended']:getSharedObject()
local cfg = Config.VehicleSource.esx

local adapter = {
    name = 'esx',
}

---@param source number
function adapter:getIdentifier(source)
    local xPlayer = ESX.GetPlayerFromId(source)
    return xPlayer and xPlayer.identifier or nil
end

---@param source number
function adapter:getName(source)
    local xPlayer = ESX.GetPlayerFromId(source)
    if not xPlayer then return 'Unknown' end
    local firstName, lastName
    if xPlayer.get and xPlayer.get('firstName') then
        firstName = xPlayer.get('firstName')
        lastName = xPlayer.get('lastName')
    else
        local row = MySQL.single.await('SELECT firstname, lastname FROM users WHERE identifier = ?', { xPlayer.identifier })
        firstName = row and row.firstname or ''
        lastName = row and row.lastname or ''
    end
    return (firstName or '') .. ' ' .. (lastName or '')
end

---@param source number
---@param account string
---@return number
function adapter:getMoney(source, account)
    local xPlayer = ESX.GetPlayerFromId(source)
    if not xPlayer then return 0 end
    local a = xPlayer.getAccount(account)
    return a and a.money or 0
end

---@param source number
---@param account string
---@param amount number
---@return boolean
function adapter:removeMoney(source, account, amount)
    if amount <= 0 then return true end
    local xPlayer = ESX.GetPlayerFromId(source)
    if not xPlayer then return false end
    if self:getMoney(source, account) < amount then return false end
    xPlayer.removeAccountMoney(account, amount)
    return true
end

---@param source number
---@param account string
---@param amount number
---@return boolean
function adapter:addMoney(source, account, amount)
    if amount <= 0 then return true end
    local xPlayer = ESX.GetPlayerFromId(source)
    if not xPlayer then return false end
    xPlayer.addAccountMoney(account, amount)
    return true
end

---@param identifier string
---@return number? source
function adapter:sourceFromIdentifier(identifier)
    local players = ESX.GetExtendedPlayers and ESX.GetExtendedPlayers() or ESX.GetPlayers()
    for _, src in ipairs(players) do
        local xPlayer = ESX.GetPlayerFromId(src)
        if xPlayer and xPlayer.identifier == identifier then
            return xPlayer.source
        end
    end
end

---Read a player's vehicles eligible to be sold.
---@param source number
---@return table[]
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

---Check if the player owns this plate (and optionally that the vehicle is stored).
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

---Transfer ownership of a vehicle row to another identifier.
---@param fromIdentifier string
---@param toIdentifier string
---@param plate string
---@return boolean
function adapter:transferVehicle(fromIdentifier, toIdentifier, plate)
    local sql = ('UPDATE `%s` SET `%s` = ? WHERE `%s` = ? AND `%s` = ?'):format(cfg.table, cfg.ownerColumn, cfg.ownerColumn, cfg.plateColumn)
    local affected = MySQL.update.await(sql, { toIdentifier, fromIdentifier, plate })
    return (affected or 0) > 0
end

_G.PhoneVehiclesFramework = adapter
print(('^2[phone-vehicles]^7 framework adapter loaded: %s'):format(adapter.name))
