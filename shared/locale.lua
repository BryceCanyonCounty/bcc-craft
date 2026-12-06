CraftLocales = {}

function CraftText(locale, key, ...)
    local english = CraftLocales.en_us
    local dictionary = CraftLocales[locale] or english
    local value = dictionary[key] or english[key]
    if not value then return nil end
    return value:format(...)
end
