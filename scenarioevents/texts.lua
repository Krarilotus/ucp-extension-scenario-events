-- The editor texts of this module (`editor.` keys of locale/<language>.yml) in the game language.

local FOLDER = "ucp/modules/scenario-events/locale/"
local CODES = { english = "en", american = "en", german = "de", french = "fr", spanish = "es" }
local PREFIX = "editor."

local function read(code)
  local file = io.open(FOLDER .. code .. ".yml", "rb")
  if file == nil then return {} end
  local ok, parsed = pcall(yaml.eval, file:read("a"))
  file:close()
  local result = {}
  for key, text in pairs(ok and type(parsed) == "table" and parsed or {}) do
    if type(key) == "string" and key:sub(1, #PREFIX) == PREFIX then result[key:sub(#PREFIX + 1)] = tostring(text) end
  end
  return result
end

local texts = nil

---The texts by key; a text missing in the game language is the English one.
return function()
  if texts == nil then
    texts = read("en")
    local code = CODES[data.version.getGameLanguage() or ""]
    if code ~= nil and code ~= "en" then
      for key, text in pairs(read(code)) do texts[key] = text end
    end
  end
  return texts
end
