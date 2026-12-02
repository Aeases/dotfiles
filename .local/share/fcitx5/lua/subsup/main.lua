local fcitx = require("fcitx")

local function zip(keys, values, map)
    map = map or {}
    local i = 1
    for _, cp in utf8.codes(values) do
        map[keys:sub(i, i)] = utf8.char(cp)
        i = i + 1
    end
    return map
end

local sup = zip("0123456789+-=()", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾")
zip("abcdefghijklmnopqrstuvwxyz", "ᵃᵇᶜᵈᵉᶠᵍʰⁱʲᵏˡᵐⁿᵒᵖ𐞥ʳˢᵗᵘᵛʷˣʸᶻ", sup)
zip("ABCDEFGHIJKLMNOPQRTUVW", "ᴬᴮꟲᴰᴱꟳᴳᴴᴵᴶᴷᴸᴹᴺᴼᴾꟴᴿᵀᵁⱽᵂ", sup)
for name, char in pairs({
    alpha = "ᵅ", beta = "ᵝ", gamma = "ᵞ", delta = "ᵟ", epsilon = "ᵋ", varepsilon = "ᵋ",
    theta = "ᶿ", iota = "ᶥ", phi = "ᵠ", varphi = "ᵠ", chi = "ᵡ",
}) do sup["\\" .. name] = char end

local sub = zip("0123456789+-=()", "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎")
zip("aehijklmnoprstuvxy", "ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓᵧ", sub) -- y: subscript gamma lookalike
for name, char in pairs({
    beta = "ᵦ", gamma = "ᵧ", rho = "ᵨ", phi = "ᵩ", varphi = "ᵩ", chi = "ᵪ",
}) do sub["\\" .. name] = char end

local function convert(map, s)
    local out, i = {}, 1
    while i <= #s do
        local tok = s:match("^\\%a+", i) or s:match("^" .. utf8.charpattern, i) or s:sub(i, i)
        out[#out + 1] = map[tok] or map[tok:lower()] or tok
        i = i + #tok
    end
    return table.concat(out)
end

local OVERLINE = "\u{0305}"

-- ~x_1 -> x̅₁ : overline only the first character; `_` subscripts the digit
-- run straight after it; anything else is left as typed
local function overline(s)
    local base = s:match("^" .. utf8.charpattern)
    if not base then
        return ""
    end
    local rest = s:sub(#base + 1)
    local run = rest:match("^_([%d+%-=()]*)")
    if run then
        rest = convert(sub, run) .. rest:sub(#run + 2)
    end
    return base .. OVERLINE .. rest
end

local modes = {
    ["^"] = function(s) return convert(sup, s) end,
    ["_"] = function(s) return convert(sub, s) end,
    ["~"] = overline,
}

-- the quick phrase tables, read the way fcitx5 does: QuickPhrase.mb plus
-- quickphrase.d/*.mb, a user file shadowing the system file of the same name
-- and a user <name>.disable hiding it
local phrases, keys = {}, {}

local function load_table(path)
    local f = io.open(path)
    if not f then
        return
    end
    for line in f:lines() do
        local key, value = line:match("^%s*(%S+)%s+(.-)%s*$")
        if key and value ~= "" then
            local q = value:match('^"(.*)"$')
            if q then
                value = q:gsub("\\(.)", { n = "\n", ["\\"] = "\\", ['"'] = '"' })
            end
            if not phrases[key] then
                phrases[key] = {}
                keys[#keys + 1] = key
            end
            table.insert(phrases[key], value)
        end
    end
    f:close()
end

local function list_dir(dir)
    local names = {}
    local p = io.popen("ls -1 '" .. dir:gsub("'", "'\\''") .. "' 2>/dev/null")
    if p then
        for name in p:lines() do
            names[#names + 1] = name
        end
        p:close()
    end
    return names
end

do
    local home = os.getenv("HOME") or ""
    local user = (os.getenv("XDG_DATA_HOME") or home .. "/.local/share") .. "/fcitx5/data"
    local dirs = { user }
    for dir in (os.getenv("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"):gmatch("[^:]+") do
        dirs[#dirs + 1] = dir .. "/fcitx5/data"
    end

    local function first(rel)
        for _, dir in ipairs(dirs) do
            local f = io.open(dir .. "/" .. rel)
            if f then
                f:close()
                return dir .. "/" .. rel
            end
        end
    end

    local main = first("QuickPhrase.mb")
    if main then
        load_table(main)
    end

    local seen, names = {}, {}
    for _, dir in ipairs(dirs) do
        for _, name in ipairs(list_dir(dir .. "/quickphrase.d")) do
            if name:match("%.mb$") and not seen[name] then
                seen[name] = true
                names[#names + 1] = name
            end
        end
    end
    table.sort(names)
    for _, name in ipairs(names) do
        local disabled = io.open(user .. "/quickphrase.d/" .. name .. ".disable")
        if disabled then
            disabled:close()
        else
            load_table(first("quickphrase.d/" .. name))
        end
    end
end

-- true while the input is still the start of some phrase key (`~=`, `:arrow_down:`),
-- so the built-in lookup keeps those instead of them turning into sub/superscripts
local function is_key_prefix(input)
    for _, key in ipairs(keys) do
        if key:sub(1, #input) == input then
            return true
        end
    end
    return false
end

-- <=_p -> ≤ₚ : the longest phrase key before a mode character, then that mode
local function phrase_then_mode(input)
    for i = #input, 2, -1 do
        local fn = modes[input:sub(i, i)]
        local values = fn and phrases[input:sub(1, i - 1)]
        if values then
            local tail = fn(input:sub(i + 1))
            local out = {}
            for _, value in ipairs(values) do
                out[#out + 1] = value .. tail
            end
            return out
        end
    end
end

function subsup_handler(input)
    if is_key_prefix(input) then
        return nil
    end

    local results = phrase_then_mode(input)
    if not results then
        local fn = modes[input:sub(1, 1)]
        if not fn then
            return nil
        end
        local result = fn(input:sub(2))
        results = result ~= "" and { result } or {}
    end

    -- digits are part of the sequence, not candidate selectors
    local candidates = { { "", "", fcitx.QuickPhraseAction.NoneSelection } }
    if #results == 0 then
        return candidates
    end
    for _, result in ipairs(results) do
        candidates[#candidates + 1] = { result, result, fcitx.QuickPhraseAction.Commit }
    end
    candidates[#candidates + 1] = { "", "", fcitx.QuickPhraseAction.Break }
    return candidates
end

fcitx.addQuickPhraseHandler("subsup_handler")
