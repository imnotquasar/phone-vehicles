-- =========================================================================
--  phone-vehicles · client
--  Registers the AutoMarket app inside qs-smartphone and exposes NUI
--  callbacks the UI calls (bootstrap, listings, publish, buy, take photo).
-- =========================================================================

local PHONE_RESOURCE = 'qs-smartphone'
local RES = GetCurrentResourceName()
local UI = ('https://cfx-nui-%s/html/'):format(RES)

-- ---------- helpers ----------
local function fetchBootstrap()
    return lib.callback.await('phone-vehicles:bootstrap', false)
end

local function safeCallback(name, ...)
    local ok, res = pcall(lib.callback.await, name, false, ...)
    if not ok then return nil, tostring(res) end
    return res
end

local function getVehicleModelName(model)
    if not model or model == 'Unknown' then return 'Unknown' end
    local hash = type(model) == 'number' and model or GetHashKey(model)
    local label = GetDisplayNameFromVehicleModel(hash)
    if not label or label == 'CARNOTFOUND' or label == 'NULL' then return tostring(model) end
    local resolved = GetLabelText(label)
    if not resolved or resolved == 'NULL' then return tostring(label) end
    return resolved
end

local function getVehicleMakeName(model)
    if not model then return nil end
    local hash = type(model) == 'number' and model or GetHashKey(model)
    if not IsModelInCdimage(hash) then return nil end
    local makeLabel = GetMakeNameFromVehicleModel and GetMakeNameFromVehicleModel(hash) or nil
    if not makeLabel or makeLabel == '' then return nil end
    local resolved = GetLabelText(makeLabel)
    if not resolved or resolved == 'NULL' then return makeLabel end
    return resolved
end

-- Decorate vehicle list with friendly names client-side.
local function enrichVehicles(list)
    if type(list) ~= 'table' then return {} end
    for _, v in ipairs(list) do
        v.modelLabel = getVehicleModelName(v.model)
        v.brandLabel = getVehicleMakeName(v.model)
    end
    return list
end

-- ---------- screenshot (current vehicle) ----------
local function takeVehicleScreenshot(cb)
    if not Config.Screenshot.enabled then cb(nil, 'DISABLED') return end
    if GetResourceState('screenshot-basic') ~= 'started' then cb(nil, 'NO_SCREENSHOT_BASIC') return end

    local opts = {
        encoding = Config.Screenshot.encoding or 'jpg',
        quality = Config.Screenshot.quality or 0.7,
    }

    local uploadUrl = Config.Screenshot.uploadUrl
    if not uploadUrl or uploadUrl == '' then
        -- Default path: ask screenshot-basic for a base64 data URI we can
        -- embed directly. Works without any external service.
        exports['screenshot-basic']:requestScreenshot(opts, function(data)
            if type(data) == 'string' and data ~= '' then cb(data, nil) else cb(nil, 'NO_DATA') end
        end)
        return
    end

    -- Optional: multipart upload to a configured host (fivemanage / imgur-like)
    local uploadOpts = {
        encoding = opts.encoding,
        quality = opts.quality,
        headers = {},
    }
    if Config.Screenshot.uploadAuth and Config.Screenshot.uploadAuth ~= '' then
        uploadOpts.headers['Authorization'] = Config.Screenshot.uploadAuth
    end

    local field = Config.Screenshot.uploadField or 'image'
    exports['screenshot-basic']:requestScreenshotUpload(uploadUrl, field, uploadOpts, function(payload)
        if not payload then cb(nil, 'NO_RESPONSE') return end
        local ok, decoded = pcall(json.decode, payload)
        if not ok or type(decoded) ~= 'table' then cb(nil, 'BAD_RESPONSE') return end
        local link = decoded.url or decoded.attachment or decoded.link
        if not link and type(decoded.data) == 'table' then
            link = decoded.data.url or decoded.data.attachment or decoded.data.link
        end
        if not link and type(decoded.files) == 'table' and decoded.files[1] then
            link = decoded.files[1].url
        end
        if link then cb(link, nil) else cb(nil, 'NO_URL') end
    end)
end

-- ---------- NUI callbacks ----------
RegisterNUICallback('phone-vehicles:bootstrap', function(_, cb)
    cb(fetchBootstrap() or { ok = false, error = 'NO_RESPONSE' })
end)

RegisterNUICallback('phone-vehicles:myVehicles', function(_, cb)
    local list = safeCallback('phone-vehicles:myVehicles') or {}
    cb(enrichVehicles(list))
end)

RegisterNUICallback('phone-vehicles:listings', function(data, cb)
    cb(safeCallback('phone-vehicles:listings', data) or {})
end)

RegisterNUICallback('phone-vehicles:listing', function(data, cb)
    cb(safeCallback('phone-vehicles:listing', tonumber(data and data.id)))
end)

RegisterNUICallback('phone-vehicles:myListings', function(_, cb)
    cb(safeCallback('phone-vehicles:myListings') or {})
end)

RegisterNUICallback('phone-vehicles:publish', function(data, cb)
    cb(safeCallback('phone-vehicles:publish', data) or { ok = false, error = 'NO_RESPONSE' })
end)

RegisterNUICallback('phone-vehicles:unlist', function(data, cb)
    cb(safeCallback('phone-vehicles:unlist', tonumber(data and data.id)) or { ok = false })
end)

RegisterNUICallback('phone-vehicles:updatePrice', function(data, cb)
    cb(safeCallback('phone-vehicles:updatePrice', data) or { ok = false })
end)

RegisterNUICallback('phone-vehicles:buy', function(data, cb)
    cb(safeCallback('phone-vehicles:buy', tonumber(data and data.id)) or { ok = false, error = 'NO_RESPONSE' })
end)

RegisterNUICallback('phone-vehicles:updateProfile', function(data, cb)
    cb(safeCallback('phone-vehicles:updateProfile', data) or { ok = false, error = 'NO_RESPONSE' })
end)

RegisterNUICallback('phone-vehicles:capturePhoto', function(_, cb)
    takeVehicleScreenshot(function(url, err)
        if not url then cb({ ok = false, error = err or 'UNKNOWN' }) return end
        cb({ ok = true, url = url })
    end)
end)

RegisterNUICallback('phone-vehicles:callSeller', function(data, cb)
    local number = data and data.number
    if type(number) ~= 'string' or number == '' then
        cb({ ok = false, error = 'INVALID_NUMBER' })
        return
    end

    local ok, result = pcall(function()
        return exports[PHONE_RESOURCE]:call(number, 'audio', {})
    end)

    if not ok then
        print(('^1[phone-vehicles]^7 call export threw: %s'):format(tostring(result)))
        cb({ ok = false, error = 'EXPORT_ERROR', message = tostring(result) })
        return
    end

    if type(result) ~= 'table' then
        cb({ ok = false, error = 'NO_RESPONSE' })
        return
    end

    cb({
        ok = result.success == true,
        error = result.error,
        message = result.message,
        data = result.data,
    })
end)

-- ---------- app registration ----------
local function registerApp()
    local payload = {
        id = Config.App.id,
        label = Config.App.label,
        icon = UI .. 'icon.webp',
        category = Config.App.category,
        creator = Config.App.creator,
        description = Config.App.description,
        age = Config.App.age,
        appStoreOnly = Config.App.appStoreOnly,
        sizeMb = Config.App.sizeMb,
        version = Config.App.version,
        extraDescription = Config.App.extraDescription,
        iframe = { url = UI .. 'index.html' },
        custom = {
            bridge = {
                allowedOrigins = { 'https://cfx-nui-' .. RES },
            },
        },
    }

    local added, reason = exports[PHONE_RESOURCE]:addCustomApp(payload)
    if not added then
        print(('^1[phone-vehicles]^7 addCustomApp failed: %s'):format(reason or 'unknown'))
        return
    end
    print('^2[phone-vehicles]^7 AutoMarket app registered')
end

CreateThread(function()
    while GetResourceState(PHONE_RESOURCE) ~= 'started' do
        Wait(500)
    end
    registerApp()
end)

AddEventHandler('onResourceStart', function(resourceName)
    if resourceName == PHONE_RESOURCE then
        registerApp()
    end
end)
