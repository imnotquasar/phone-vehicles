-- =========================================================================
--  phone-vehicles · server
--  Handles persistence (listings) and orchestrates transactions on top of
--  whichever framework adapter (ESX or QB) loaded itself in /framework/.
-- =========================================================================

local PHONE = 'qs-smartphone'

local function FW()
    return _G.PhoneVehiclesFramework
end

-- ---------- bootstrap schema ----------
local function columnExists(tableName, columnName)
    local row = MySQL.single.await(
        "SELECT 1 AS ok FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND COLUMN_NAME = ? LIMIT 1",
        { tableName, columnName }
    )
    return row and row.ok == 1
end

CreateThread(function()
    MySQL.query.await([[
        CREATE TABLE IF NOT EXISTS `phone_vehicles_listings` (
            `id` INT NOT NULL AUTO_INCREMENT,
            `seller_identifier` VARCHAR(64) NOT NULL,
            `seller_name` VARCHAR(128) DEFAULT NULL,
            `seller_phone` VARCHAR(32) DEFAULT NULL,
            `seller_avatar` LONGTEXT,
            `plate` VARCHAR(16) NOT NULL,
            `model` VARCHAR(64) DEFAULT NULL,
            `brand` VARCHAR(64) DEFAULT NULL,
            `title` VARCHAR(160) DEFAULT NULL,
            `description` TEXT,
            `price` BIGINT NOT NULL,
            `mileage` INT DEFAULT 0,
            `year` INT DEFAULT NULL,
            `color` VARCHAR(48) DEFAULT NULL,
            `fuel_type` VARCHAR(24) DEFAULT NULL,
            `transmission` VARCHAR(24) DEFAULT NULL,
            `location` VARCHAR(96) DEFAULT NULL,
            `photos` LONGTEXT,
            `vehicle_data` LONGTEXT,
            `status` ENUM('active','sold','removed','expired') NOT NULL DEFAULT 'active',
            `views` INT NOT NULL DEFAULT 0,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            `sold_at` TIMESTAMP NULL DEFAULT NULL,
            PRIMARY KEY (`id`),
            KEY `idx_seller` (`seller_identifier`),
            KEY `idx_status` (`status`),
            UNIQUE KEY `uniq_active_plate` (`plate`, `status`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
    ]])

    -- migrate older installs that pre-date the seller_avatar column
    if not columnExists('phone_vehicles_listings', 'seller_avatar') then
        pcall(MySQL.query.await, 'ALTER TABLE `phone_vehicles_listings` ADD COLUMN `seller_avatar` LONGTEXT AFTER `seller_phone`')
    end

    MySQL.query.await([[
        CREATE TABLE IF NOT EXISTS `phone_vehicles_profiles` (
            `identifier` VARCHAR(64) NOT NULL,
            `display_name` VARCHAR(80) DEFAULT NULL,
            `avatar_url` LONGTEXT,
            `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (`identifier`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
    ]])

    if Config.Listings.autoExpireDays and Config.Listings.autoExpireDays > 0 then
        MySQL.update.await(
            "UPDATE `phone_vehicles_listings` SET `status` = 'expired' WHERE `status` = 'active' AND `created_at` < (NOW() - INTERVAL ? DAY)",
            { Config.Listings.autoExpireDays }
        )
    end
end)

-- ---------- helpers ----------
local function sellerPhone(source)
    local ok, num = pcall(function() return exports[PHONE]:GetCurrentPhoneNumber(source) end)
    return ok and num or nil
end

local function pushTo(source, payload)
    if not source or source == 0 then return end
    local ok, scope = pcall(function() return exports[PHONE]:getPhoneScopeIdentifier(source) end)
    if ok and scope then
        pcall(function() exports[PHONE]:sendPhoneNotificationToScope(scope, payload) end)
    else
        TriggerClientEvent('phone:pushNotification', source, payload)
    end
end

local function decodePhotos(raw)
    if not raw or raw == '' then return {} end
    local ok, decoded = pcall(json.decode, raw)
    if not ok or type(decoded) ~= 'table' then return {} end
    return decoded
end

local function rowToListing(row)
    -- Prefer joined profile values so avatar/name stay fresh; fall back to
    -- the snapshot we keep on the listing for back-compat.
    local profileName = row.profile_display_name
    local profileAvatar = row.profile_avatar
    return {
        id = row.id,
        sellerIdentifier = row.seller_identifier,
        sellerName = (profileName and profileName ~= '' and profileName) or row.seller_name,
        sellerPhone = row.seller_phone,
        sellerAvatar = (profileAvatar and profileAvatar ~= '' and profileAvatar) or row.seller_avatar,
        plate = row.plate,
        model = row.model,
        brand = row.brand,
        title = row.title,
        description = row.description,
        price = tonumber(row.price) or 0,
        mileage = tonumber(row.mileage) or 0,
        year = tonumber(row.year),
        color = row.color,
        fuel = row.fuel_type,
        transmission = row.transmission,
        location = row.location,
        photos = decodePhotos(row.photos),
        status = row.status,
        views = tonumber(row.views) or 0,
        createdAt = row.created_at,
        soldAt = row.sold_at,
    }
end

local function sanitiseString(value, maxLen)
    if type(value) ~= 'string' then return nil end
    value = value:gsub('\r', ''):gsub('^%s+', ''):gsub('%s+$', '')
    if value == '' then return nil end
    if maxLen and #value > maxLen then value = value:sub(1, maxLen) end
    return value
end

local function clampInt(value, min, max)
    value = tonumber(value)
    if not value then return nil end
    value = math.floor(value)
    if min and value < min then value = min end
    if max and value > max then value = max end
    return value
end

local function sanitisePhotos(list)
    if type(list) ~= 'table' then return {} end
    local max = Config.Listings.maxPhotosPerListing or 6
    local out = {}
    for _, item in ipairs(list) do
        if type(item) == 'string' and item ~= '' then
            -- allow https/data URLs only
            if item:sub(1, 8) == 'https://' or item:sub(1, 7) == 'http://' or item:sub(1, 5) == 'data:' then
                out[#out + 1] = item
                if #out >= max then break end
            end
        end
    end
    return out
end

-- ---------- queries ----------
local function listActive(filters)
    filters = filters or {}
    local where = { "l.status = 'active'" }
    local params = {}

    if filters.q and filters.q ~= '' then
        local q = '%' .. tostring(filters.q):lower() .. '%'
        where[#where + 1] = '(LOWER(l.title) LIKE ? OR LOWER(l.model) LIKE ? OR LOWER(l.brand) LIKE ? OR LOWER(l.plate) LIKE ?)'
        params[#params + 1] = q
        params[#params + 1] = q
        params[#params + 1] = q
        params[#params + 1] = q
    end
    if filters.brand and filters.brand ~= '' then
        where[#where + 1] = 'l.brand = ?'
        params[#params + 1] = filters.brand
    end
    if filters.minPrice then
        where[#where + 1] = 'l.price >= ?'
        params[#params + 1] = filters.minPrice
    end
    if filters.maxPrice then
        where[#where + 1] = 'l.price <= ?'
        params[#params + 1] = filters.maxPrice
    end

    local order = 'l.created_at DESC'
    if filters.sort == 'price_asc' then order = 'l.price ASC, l.created_at DESC'
    elseif filters.sort == 'price_desc' then order = 'l.price DESC, l.created_at DESC'
    elseif filters.sort == 'year_desc' then order = 'l.`year` DESC, l.created_at DESC' end

    local sql = ([[
        SELECT l.*, p.display_name AS profile_display_name, p.avatar_url AS profile_avatar
          FROM `phone_vehicles_listings` l
          LEFT JOIN `phone_vehicles_profiles` p ON p.identifier = l.seller_identifier
         WHERE %s
         ORDER BY %s
         LIMIT 80
    ]]):format(table.concat(where, ' AND '), order)
    local rows = MySQL.query.await(sql, params) or {}
    local out = {}
    for i = 1, #rows do out[i] = rowToListing(rows[i]) end
    return out
end

local function getListing(id)
    local row = MySQL.single.await([[
        SELECT l.*, p.display_name AS profile_display_name, p.avatar_url AS profile_avatar
          FROM `phone_vehicles_listings` l
          LEFT JOIN `phone_vehicles_profiles` p ON p.identifier = l.seller_identifier
         WHERE l.id = ? LIMIT 1
    ]], { id })
    if not row then return nil end
    return rowToListing(row)
end

local function myListings(identifier)
    local rows = MySQL.query.await([[
        SELECT l.*, p.display_name AS profile_display_name, p.avatar_url AS profile_avatar
          FROM `phone_vehicles_listings` l
          LEFT JOIN `phone_vehicles_profiles` p ON p.identifier = l.seller_identifier
         WHERE l.seller_identifier = ? AND l.status IN ('active','sold','expired')
         ORDER BY l.created_at DESC
         LIMIT 60
    ]], { identifier }) or {}
    local out = {}
    for i = 1, #rows do out[i] = rowToListing(rows[i]) end
    return out
end

local function countActiveFor(identifier)
    local row = MySQL.single.await("SELECT COUNT(*) AS c FROM `phone_vehicles_listings` WHERE seller_identifier = ? AND status = 'active'", { identifier })
    return row and tonumber(row.c) or 0
end

-- ---------- profile ----------
local function readProfile(identifier)
    return MySQL.single.await('SELECT display_name, avatar_url FROM `phone_vehicles_profiles` WHERE identifier = ? LIMIT 1', { identifier })
end

local function resolveSeller(source, identifier)
    local fw = FW()
    local row = readProfile(identifier)
    local fallbackName = fw and fw:getName(source) or 'Unknown'
    return {
        name = (row and row.display_name and row.display_name ~= '') and row.display_name or fallbackName,
        avatar = row and row.avatar_url or nil,
    }
end

local function sanitiseAvatar(value)
    if type(value) ~= 'string' then return nil end
    if value == '' then return '' end -- caller wants to clear it
    if value:sub(1, 8) == 'https://' or value:sub(1, 7) == 'http://' or value:sub(1, 5) == 'data:' then
        return value
    end
    return nil
end

-- ---------- callbacks (ox_lib) ----------
lib.callback.register('phone-vehicles:bootstrap', function(source)
    local fw = FW()
    if not fw then return { ok = false, error = 'NO_FRAMEWORK' } end
    local identifier = fw:getIdentifier(source)
    if not identifier then return { ok = false, error = 'NOT_LOADED' } end

    local seller = resolveSeller(source, identifier)

    return {
        ok = true,
        framework = fw.name,
        locale = Config.Locale,
        locales = GetActiveLocale(),
        currency = Config.Currency,
        pricing = Config.Pricing,
        listings = Config.Listings,
        brands = Config.Brands,
        fuelTypes = Config.FuelTypes,
        transmissions = Config.Transmissions,
        screenshotEnabled = Config.Screenshot.enabled,
        me = {
            identifier = identifier,
            characterName = fw:getName(source),
            name = seller.name,
            avatar = seller.avatar,
            phone = sellerPhone(source),
            balance = fw:getMoney(source, Config.Currency.account),
            account = Config.Currency.account,
        },
    }
end)

lib.callback.register('phone-vehicles:updateProfile', function(source, payload)
    local fw = FW()
    if not fw or type(payload) ~= 'table' then return { ok = false, error = 'INVALID_PAYLOAD' } end
    local identifier = fw:getIdentifier(source)
    if not identifier then return { ok = false, error = 'NOT_LOADED' } end

    local current = readProfile(identifier) or {}
    local displayName = current.display_name
    local avatarUrl = current.avatar_url

    if payload.displayName ~= nil then
        local trimmed = sanitiseString(payload.displayName, 80)
        displayName = trimmed -- nil clears it (falls back to character name)
    end
    if payload.avatarUrl ~= nil then
        local clean = sanitiseAvatar(payload.avatarUrl)
        if clean == nil and payload.avatarUrl ~= '' then
            return { ok = false, error = 'INVALID_AVATAR' }
        end
        avatarUrl = clean == '' and nil or clean
    end

    MySQL.query.await([[
        INSERT INTO `phone_vehicles_profiles` (identifier, display_name, avatar_url)
        VALUES (?, ?, ?)
        ON DUPLICATE KEY UPDATE display_name = VALUES(display_name), avatar_url = VALUES(avatar_url)
    ]], { identifier, displayName, avatarUrl })

    -- Existing listings pick up the new name/avatar via the LEFT JOIN on
    -- phone_vehicles_profiles, so no back-fill is needed.
    local effectiveName = (displayName and displayName ~= '') and displayName or fw:getName(source)
    return { ok = true, name = effectiveName, avatar = avatarUrl }
end)

lib.callback.register('phone-vehicles:myVehicles', function(source)
    local fw = FW()
    if not fw then return {} end
    local identifier = fw:getIdentifier(source)
    if not identifier then return {} end

    local vehicles = fw:getOwnedVehicles(source) or {}

    local rows = MySQL.query.await(
        "SELECT plate FROM `phone_vehicles_listings` WHERE seller_identifier = ? AND status = 'active'",
        { identifier }
    ) or {}
    local listed = {}
    for i = 1, #rows do listed[rows[i].plate] = true end

    for i = 1, #vehicles do
        vehicles[i].listed = listed[vehicles[i].plate] == true
    end

    return vehicles
end)

lib.callback.register('phone-vehicles:listings', function(_, filters)
    return listActive(filters or {})
end)

lib.callback.register('phone-vehicles:listing', function(_, id)
    local listing = getListing(tonumber(id) or 0)
    if listing then
        MySQL.update('UPDATE `phone_vehicles_listings` SET views = views + 1 WHERE id = ?', { listing.id })
    end
    return listing
end)

lib.callback.register('phone-vehicles:myListings', function(source)
    local fw = FW()
    if not fw then return {} end
    local identifier = fw:getIdentifier(source)
    if not identifier then return {} end
    return myListings(identifier)
end)

lib.callback.register('phone-vehicles:publish', function(source, payload)
    local fw = FW()
    if not fw then return { ok = false, error = 'NO_FRAMEWORK' } end
    if type(payload) ~= 'table' then return { ok = false, error = 'INVALID_PAYLOAD' } end

    local identifier = fw:getIdentifier(source)
    if not identifier then return { ok = false, error = 'NOT_LOADED' } end

    local plate = sanitiseString(payload.plate, 16)
    if not plate then return { ok = false, error = 'INVALID_VEHICLE' } end
    plate = plate:upper()

    local ok, reason = fw:playerOwnsVehicle(source, plate)
    if not ok then return { ok = false, error = reason or 'NOT_OWNER' } end

    -- already listed?
    local dup = MySQL.single.await("SELECT id FROM `phone_vehicles_listings` WHERE plate = ? AND status = 'active' LIMIT 1", { plate })
    if dup then return { ok = false, error = 'ALREADY_LISTED' } end

    if countActiveFor(identifier) >= (Config.Listings.maxActivePerPlayer or 5) then
        return { ok = false, error = 'TOO_MANY_LISTINGS' }
    end

    local price = clampInt(payload.price, Config.Pricing.minPrice, Config.Pricing.maxPrice)
    if not price then return { ok = false, error = 'INVALID_PRICE' } end

    -- listing fee
    local fee = tonumber(Config.Pricing.listingFee) or 0
    if fee > 0 then
        if fw:getMoney(source, Config.Pricing.listingFeeAccount) < fee then
            return { ok = false, error = 'NOT_ENOUGH_MONEY' }
        end
        if not fw:removeMoney(source, Config.Pricing.listingFeeAccount, fee) then
            return { ok = false, error = 'CANNOT_PAY' }
        end
    end

    local photos = sanitisePhotos(payload.photos)
    local seller = resolveSeller(source, identifier)

    -- Note: `seller_avatar` is intentionally NULL here. The listing SELECTs
    -- LEFT JOIN `phone_vehicles_profiles` to read a fresh avatar, so we
    -- avoid duplicating (potentially huge) data URIs across every row.
    local id = MySQL.insert.await([[
        INSERT INTO `phone_vehicles_listings`
            (seller_identifier, seller_name, seller_phone, seller_avatar, plate, model, brand, title, description,
             price, mileage, `year`, color, fuel_type, transmission, location, photos, vehicle_data)
        VALUES (?,?,?,NULL,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
    ]], {
        identifier,
        seller.name,
        sellerPhone(source),
        plate,
        sanitiseString(payload.model, 64),
        sanitiseString(payload.brand, 64),
        sanitiseString(payload.title, 160),
        sanitiseString(payload.description, 1200),
        price,
        clampInt(payload.mileage, 0, 9999999) or 0,
        clampInt(payload.year, 1900, 2200),
        sanitiseString(payload.color, 48),
        sanitiseString(payload.fuel, 24),
        sanitiseString(payload.transmission, 24),
        sanitiseString(payload.location, 96),
        json.encode(photos),
        type(payload.vehicleData) == 'table' and json.encode(payload.vehicleData) or nil,
    })

    if not id then return { ok = false, error = 'DB_ERROR' } end
    return { ok = true, id = id }
end)

lib.callback.register('phone-vehicles:unlist', function(source, id)
    local fw = FW()
    if not fw then return { ok = false, error = 'NO_FRAMEWORK' } end
    local identifier = fw:getIdentifier(source)
    if not identifier then return { ok = false, error = 'NOT_LOADED' } end

    local affected = MySQL.update.await(
        "UPDATE `phone_vehicles_listings` SET status = 'removed' WHERE id = ? AND seller_identifier = ? AND status = 'active'",
        { tonumber(id) or 0, identifier }
    )
    if (affected or 0) == 0 then return { ok = false, error = 'LISTING_NOT_FOUND' } end
    return { ok = true }
end)

lib.callback.register('phone-vehicles:updatePrice', function(source, payload)
    local fw = FW()
    if not fw or type(payload) ~= 'table' then return { ok = false, error = 'INVALID_PAYLOAD' } end
    local identifier = fw:getIdentifier(source)
    if not identifier then return { ok = false, error = 'NOT_LOADED' } end

    local price = clampInt(payload.price, Config.Pricing.minPrice, Config.Pricing.maxPrice)
    if not price then return { ok = false, error = 'INVALID_PRICE' } end

    local affected = MySQL.update.await(
        "UPDATE `phone_vehicles_listings` SET price = ? WHERE id = ? AND seller_identifier = ? AND status = 'active'",
        { price, tonumber(payload.id) or 0, identifier }
    )
    if (affected or 0) == 0 then return { ok = false, error = 'LISTING_NOT_FOUND' } end
    return { ok = true }
end)

lib.callback.register('phone-vehicles:buy', function(source, id)
    local fw = FW()
    if not fw then return { ok = false, error = 'NO_FRAMEWORK' } end
    local identifier = fw:getIdentifier(source)
    if not identifier then return { ok = false, error = 'NOT_LOADED' } end

    local listing = getListing(tonumber(id) or 0)
    if not listing or listing.status ~= 'active' then return { ok = false, error = 'LISTING_NOT_FOUND' } end
    if listing.sellerIdentifier == identifier then return { ok = false, error = 'CANNOT_BUY_OWN' } end

    if fw:getMoney(source, Config.Currency.account) < listing.price then
        return { ok = false, error = 'NOT_ENOUGH_MONEY' }
    end

    -- atomic-ish flip: mark sold first, then handle money & ownership.
    local locked = MySQL.update.await(
        "UPDATE `phone_vehicles_listings` SET status = 'sold', sold_at = NOW() WHERE id = ? AND status = 'active'",
        { listing.id }
    )
    if (locked or 0) == 0 then return { ok = false, error = 'LISTING_NOT_FOUND' } end

    if not fw:removeMoney(source, Config.Currency.account, listing.price) then
        MySQL.update("UPDATE `phone_vehicles_listings` SET status = 'active', sold_at = NULL WHERE id = ?", { listing.id })
        return { ok = false, error = 'CANNOT_PAY' }
    end

    local tax = math.floor(listing.price * ((tonumber(Config.Pricing.salesTaxPercent) or 0) / 100))
    local payout = math.max(0, listing.price - tax)

    local transferred = fw:transferVehicle(listing.sellerIdentifier, identifier, listing.plate)
    if not transferred then
        -- refund + revert
        fw:addMoney(source, Config.Currency.account, listing.price)
        MySQL.update("UPDATE `phone_vehicles_listings` SET status = 'active', sold_at = NULL WHERE id = ?", { listing.id })
        return { ok = false, error = 'TRANSFER_FAILED' }
    end

    -- pay the seller (offline-safe via direct DB if available)
    local sellerSource = fw:sourceFromIdentifier(listing.sellerIdentifier)
    if sellerSource then
        fw:addMoney(sellerSource, Config.Currency.account, payout)
        if Config.Notifications.pushOnSale then
            pushTo(sellerSource, {
                appId = Config.App.id,
                appName = Config.App.label,
                title = L('mine.soldNotifTitle'),
                text = L('mine.soldNotifBody', { model = listing.model or '', price = (Config.Currency.symbol or '$') .. payout }),
                closeTimeout = 6000,
            })
        end
    else
        -- offline payout: try direct SQL update for ESX & QB common columns
        local accountColumn = Config.Currency.account == 'cash' and 'money' or Config.Currency.account
        if fw.name == 'esx' then
            MySQL.update.await(
                "UPDATE `users` SET `accounts` = JSON_SET(`accounts`, CONCAT('$.', ?), JSON_EXTRACT(`accounts`, CONCAT('$.', ?)) + ?) WHERE `identifier` = ?",
                { Config.Currency.account, Config.Currency.account, payout, listing.sellerIdentifier }
            )
        elseif fw.name == 'qb' then
            MySQL.update.await(
                "UPDATE `players` SET `money` = JSON_SET(`money`, CONCAT('$.', ?), JSON_EXTRACT(`money`, CONCAT('$.', ?)) + ?) WHERE `citizenid` = ?",
                { accountColumn, accountColumn, payout, listing.sellerIdentifier }
            )
        end
    end

    return { ok = true, listing = listing, payout = payout }
end)

-- ---------- screenshot helper (server side) ----------
RegisterNetEvent('phone-vehicles:server:relayScreenshot', function() end) -- placeholder for future moderation hooks
