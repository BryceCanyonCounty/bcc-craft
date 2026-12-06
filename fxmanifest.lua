fx_version 'cerulean'
game 'rdr3'
rdr3_warning 'I acknowledge that this is a prerelease build of RedM, and I am aware my resources *will* become incompatible once RedM ships.'
lua54 'yes'

author 'BCC Team @iseeyoucopy'
description 'Fixed-station crafting for Feather Framework'
version '2.0.0'

shared_scripts {
    'config.lua',
    'shared/locale.lua',
    'translations/*.lua'
}

server_scripts {
    '@feather-mysql/lib/DB.lua',
    'server/catalog.lua',
    'server/journal.lua',
    'server/main.lua'
}

client_script 'client/main.lua'

dependencies {
    'feather-core',
    'feather-inventory',
    'feather-mysql',
    'feather-settings',
    'feather-menu-v2',
    'feather-toolkit'
}
