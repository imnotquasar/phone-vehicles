Config = {}

-- =========================================================================
--  PHONE VEHICLES — Marketplace App for qs-smartphone
--  Buy / sell player-owned vehicles directly from the phone.
-- =========================================================================

-- Framework: 'esx', 'qb', or 'auto' (autodetect started resource)
Config.Framework = 'auto'

-- Locale: 'en', 'es', 'de'  (folder `locales/`)
Config.Locale = 'en'

-- Currency settings used in the UI
Config.Currency = {
    symbol = '$',
    -- account name used to pay/receive: 'bank' | 'money' (cash) | 'black_money'
    account = 'bank',
}

-- Pricing rules ----------------------------------------------------------
Config.Pricing = {
    minPrice = 100,      -- minimum sale price
    maxPrice = 10000000, -- maximum sale price
    listingFee = 0,      -- one-time fee (paid on publish), 0 to disable
    listingFeeAccount = 'bank',
    salesTaxPercent = 0, -- percent withheld from seller payout (0 = none)
}

-- Listing limits ---------------------------------------------------------
Config.Listings = {
    maxActivePerPlayer = 5,
    maxPhotosPerListing = 6,
    autoExpireDays = 30, -- listings auto-expire after N days, 0 to disable
}

-- Vehicle source ---------------------------------------------------------
-- The SQL table & columns used to read owned vehicles + the JSON metadata
-- column. The default values match base ESX (owned_vehicles) and base QB
-- (player_vehicles). Override below if you use a custom garage.
Config.VehicleSource = {
    esx = {
        table = 'owned_vehicles',
        ownerColumn = 'owner',
        plateColumn = 'plate',
        vehicleColumn = 'vehicle', -- JSON column with mods
        modelColumn = nil,         -- optional dedicated model column
        stateColumn = 'stored',    -- 1 = in garage. nil to ignore
        requireStored = false,     -- if true, only stored vehicles can be sold
    },
    qb = {
        table = 'player_vehicles',
        ownerColumn = 'citizenid',
        plateColumn = 'plate',
        vehicleColumn = 'mods',  -- JSON column with mods/properties
        modelColumn = 'vehicle', -- model name in `vehicle` column
        stateColumn = 'state',   -- 1 = in garage. nil to ignore
        requireStored = false,
    },
}

-- Screenshot capture -----------------------------------------------------
-- "Snap current vehicle" uses `screenshot-basic` from the player's camera.
-- By default we use the in-game data URI returned by `requestScreenshot`
-- (no external service required, photos are embedded into the listing).
-- If you want photos hosted externally, set `uploadUrl` to a multipart
-- endpoint (e.g. fivemanage / imgur proxy) and `uploadAuth` to its token.
Config.Screenshot = {
    enabled = true,
    encoding = 'jpg', -- 'jpg', 'png' or 'webp'
    quality = 0.7,    -- 0.0 – 1.0. Lower = smaller DB rows.
    -- Optional upload endpoint. Leave empty to embed the data URI directly.
    uploadUrl = '',
    uploadField = 'image',
    uploadAuth = '', -- e.g. 'Bearer xxxxx'
}

-- Phone notifications ----------------------------------------------------
Config.Notifications = {
    pushOnSale = true, -- push when your vehicle is sold
    pushOnListingExpired = true,
}

-- Default brand list (used to autocomplete the "brand" field) ------------
Config.Brands = {
    'Albany', 'Annis', 'Banshee', 'Benefactor', 'Bravado', 'Brute', 'Buckingham',
    'Canis', 'Chariot', 'Cheval', 'Coil', 'Declasse', 'Dewbauchee', 'Dinka',
    'Dundreary', 'Emperor', 'Enus', 'Fathom', 'Gallivanter', 'Grotti',
    'HVY', 'Hijak', 'Imponte', 'Invetero', 'Jacksheepe', 'JoBuilt', 'Karin',
    'Lampadati', 'Maibatsu', 'Mammoth', 'MTL', 'Nagasaki', 'Obey', 'Ocelot',
    'Overflod', 'Pegassi', 'Pfister', 'Principe', 'Progen', 'Schyster',
    'Shitzu', 'Speedophile', 'Stanley', 'Truffade', 'Ubermacht', 'Vapid',
    'Vulcar', 'Western', 'Westminster', 'Willard', 'Zirconium',
}

Config.FuelTypes = { 'gasoline', 'diesel', 'electric', 'hybrid' }
Config.Transmissions = { 'automatic', 'manual' }

-- App metadata (shown in the phone "store") ------------------------------
Config.App = {
    id = 'phone_vehicles',
    label = 'AutoMarket24',
    category = 'Shopping',
    creator = 'Quasar Store',
    description = 'Buy and sell vehicles right from your phone. Futuristic marketplace with photos, filters and instant transfers.',
    age = '16+',
    appStoreOnly = true,
    sizeMb = 215,
    version = '1.0.0',
    extraDescription = {
        {
            header = 'A neon-drenched dealership in your pocket',
            head   = 'Browse player listings with HD photos and filters',
            image  = 'https://i.ibb.co/C5zY0zGy/imagen-2026-05-19-013033823.png',
            footer = 'Find your next ride in seconds',
        },
        {
            header = 'Sell smarter, sell faster',
            head   = 'Snap photos, set a price, publish instantly',
            image  = 'https://i.ibb.co/bMGnD0B5/imagen-2026-05-19-013328568.png',
            footer = 'Ownership transfers automatically on purchase',
        },
        {
            header = 'Customize Your Profile',
            head   = 'Create your identity, personalize your profile and sell vehicles directly to other players',
            image  = 'https://i.ibb.co/ch2gbcn2/imagen-2026-05-19-013143936.png',
            footer = 'Build your reputation in the city.',
        },
    },
}
