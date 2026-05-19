-- =========================================================================
--  Locale loader. Registered before the locale tables so the locale files
--  can simply assign into `Locales[code] = { ... }`.
-- =========================================================================

Locales = Locales or {}

---Look up a translation string by dotted key. Falls back to English then key.
---@param key string e.g. "ui.title"
---@param params table?  optional placeholder map for {name}-style tokens
---@return string
function L(key, params)
    local code = Config and Config.Locale or 'en'
    local pack = Locales[code] or Locales.en or {}

    -- dotted-key lookup so we can keep grouped tables in the locale files
    local node = pack
    for segment in tostring(key):gmatch('[^%.]+') do
        if type(node) ~= 'table' then node = nil; break end
        node = node[segment]
    end

    if node == nil and pack ~= Locales.en then
        node = Locales.en or {}
        for segment in tostring(key):gmatch('[^%.]+') do
            if type(node) ~= 'table' then node = nil; break end
            node = node[segment]
        end
    end

    if type(node) ~= 'string' then return key end
    if not params then return node end

    return (node:gsub('{(%w+)}', function(name)
        local value = params[name]
        if value == nil then return '{' .. name .. '}' end
        return tostring(value)
    end))
end

---Return the full table for the active locale (used to ship to the UI).
function GetActiveLocale()
    local code = Config and Config.Locale or 'en'
    return Locales[code] or Locales.en or {}
end
