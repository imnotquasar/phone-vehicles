fx_version 'cerulean'

games { 'gta5' }

lua54 'yes'

author 'Quasar Store'
description 'Futuristic vehicle marketplace app for qs-smartphone (ESX + QB)'
version '1.0.0'

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
    'locales/locales.lua',
    'locales/en.lua',
    'locales/es.lua',
    'locales/de.lua',
}

client_script 'client.lua'

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/framework/esx.lua',
    'server/framework/qb.lua',
    'server/main.lua',
}

files({
    'html/**',
})

dependencies {
    'qs-smartphone',
    'oxmysql',
}

escrow_ignore {
    'client.lua',
    'config.lua',
    'locales/*.lua',
    'server/**/*.lua',
    'html/**',
}
