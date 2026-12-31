--[[
What differs between MacroQuest and Hailstone, apart from where peer data comes from (utils/peers.lua).
On MacroQuest nothing here changes anything. Must stay valid for LuaJIT and Lua 5.5.
--]]
--- @type Mq
local mq = require 'mq'
--- @type ImGui
require 'ImGui'

local client = {}

local isHailstone
function client.isHailstone()
    if isHailstone == nil then
        local ok, value = pcall(function() return mq.TLO.Hailstone.NativeNameplateManager() end)
        isHailstone = ok and type(value) == 'boolean'
    end
    return isHailstone
end

function client.inGame()
    return mq.TLO.MacroQuest.GameState() == 'INGAME'
end

-- Me is nil on Hailstone while zoning, although GameState stays INGAME.
function client.isZoning()
    return client.isHailstone() and client.inGame() and not mq.TLO.Me()
end

function client.fileExists(path)
    if client.isHailstone() then return require('lfs').attributes(path, 'mode') == 'file' end
    local file = io.open(path, 'r')
    if file then file:close() end
    return file ~= nil
end

-- Hailstone has no /mqtarget, its /target takes the same searches.
function client.target(search)
    mq.cmdf('%s %s', client.isHailstone() and '/target' or '/mqt', search)
end

-- The peers of a window, for its height
local state = require 'state'
local function autoHeight(window)
    local windowState = state.WindowStates[window.Name]
    return math.max(160, 25 * (windowState and windowState.Peers and #windowState.Peers or 0) + 40)
end

-- Hailstone cannot size a window once it is begun, so this does it before
function client.setWindowSize(window)
    if not client.isHailstone() then return end
    if window.AutoScaleHeight then
        ImGui.SetNextWindowSize(ImVec2(window.size and window.size.w or 460, autoHeight(window)), ImGuiCond.Always)
    elseif not window.size then
        ImGui.SetNextWindowSize(ImVec2(460, 177), ImGuiCond.Once)
    end
end

-- Themes number their colors and styles as MacroQuest's ImGui does. Hailstone's has other numbers, so there the name
-- decides, and what it does not have is left out (nil).
function client.themeColor(id) return id end
function client.themeStyle(id) return id end
function client.loadThemeFile(path) return dofile(path) end

if not client.isHailstone() then return client end

local newNames = { TabActive = 'TabSelected', TabUnfocused = 'TabDimmed', TabUnfocusedActive = 'TabDimmedSelected', NavHighlight = 'NavCursor' }
local colors, styles = ImGuiCol, ImGuiStyleVar
function client.themeColor(_, name)
    return name and (colors[name] or colors[newNames[name] or name])
end

-- settings/themes.lua uses these as keys, and a missing one would be an error there: it gets its name instead
ImGuiCol = setmetatable({}, { __index = function(_, name) return colors[name] or name end })
ImGuiStyleVar = setmetatable({}, { __index = function(_, name) return styles[name] or name end })
function client.themeStyle(_, name) return name and styles[name] end

-- Hailstone runs files of the config folder without any globals, so only plain data can be loaded
function client.loadThemeFile(path)
    local ok, theme = pcall(dofile, path)
    if ok and type(theme) == 'table' and type(theme.Theme) == 'table' then return theme end
    printf('\at[\ayBOXHUD\at] \arCould not load %s, using the default themes', path)
end

------------------------------------ ImGui on Hailstone
-- The script uses the global ImGui, so that is replaced by a table which adds what is missing or takes other arguments.

local real = ImGui
local ui = {}

-- Only for functions which this Hailstone does not have
local missing = {}

function missing.GetFontSize() return 14 end
function missing.GetWindowWidth() return (real.GetWindowSize()) end
function missing.GetWindowHeight() return (select(2, real.GetWindowSize())) end
function missing.GetWindowSizeVec() return ImVec2(real.GetWindowSize()) end
function missing.GetWindowPosVec() return ImVec2(real.GetWindowPos()) end
function missing.IsWindowDocked() return false end
function missing.SetWindowSize() end -- client.setWindowSize does it before Begin instead
function missing.SetItemAllowOverlap() end
function missing.GetScrollX() return 0 end
-- Only used at the start of a table cell, where the space left is the column's width
function missing.GetColumnWidth() return (real.GetContentRegionAvail()) end

function missing.RadioButton(label, active, own)
    local pressed = real.Button((active == own and '(x) ' or '( ) ') .. label)
    return pressed and own or active, pressed
end

-- Index is 1-based, as in MacroQuest
function missing.Combo(label, current, items)
    local changed = false
    if real.BeginCombo(label, tostring(items[current] or '')) then
        for i, name in ipairs(items) do
            local _, pressed = real.Selectable(tostring(name) .. '##' .. i, i == current)
            if pressed then current, changed = i, true end
        end
        real.EndCombo()
    end
    return current, changed
end

-- Asked for in every frame of a drag, so a gap in the frames is the start of a new one
local drag = { frame = -10, x = 0, y = 0 }
function missing.GetMouseDragDelta()
    local x, y = real.GetMousePos()
    local frame = real.GetFrameCount()
    if frame > drag.frame + 1 then drag.x, drag.y = x, y end
    drag.frame = frame
    return x - drag.x, y - drag.y
end

for name, fn in pairs(missing) do
    if real[name] == nil then ui[name] = fn end
end

-- Hailstone's fourth argument is whether to draw a border, not child flags
function ui.BeginChild(id, width, height, border)
    return real.BeginChild(id, width or 0, height or 0, border == true or (type(border) == 'number' and border ~= 0))
end

-- Hailstone takes and returns separate numbers, not a table
function ui.ColorEdit3(label, color, flags)
    local r, g, b, changed = real.ColorEdit3(label, color[1], color[2], color[3], flags or 0)
    return { r, g, b }, changed
end

-- Hailstone's payload is text
function ui.SetDragDropPayload(kind, data)
    return real.SetDragDropPayload(kind, tostring(data))
end
function ui.AcceptDragDropPayload(kind)
    local data = real.AcceptDragDropPayload(kind)
    if data == nil then return nil end
    return { Data = tonumber(data) or data }
end

ImGui = setmetatable(ui, { __index = real })

-- Enums which Hailstone does not define globally, or not completely. An unknown member is 0: no flag.
local function flags(enum, extra)
    if type(enum) ~= 'table' then enum = nil end
    return setmetatable(extra or {}, { __index = function(_, name) return enum and enum[name] or 0 end })
end
ImGuiChildFlags = ImGuiChildFlags or flags(nil, { Border = 1 })
ImGuiTabBarFlags = flags(ImGuiTabBarFlags or real.TabBarFlags)
ImGuiColorEditFlags = flags(ImGuiColorEditFlags or real.ColorEditFlags)
ImGuiTableFlags = flags(ImGuiTableFlags)

-- No clipping: every row is drawn, which is fine for a list of characters
if not ImGuiListClipper then
    ImGuiListClipper = {
        new = function()
            local clipper = { DisplayStart = 0, DisplayEnd = 0 }
            function clipper:Begin(count) self.DisplayEnd, self.stepped = count, false end
            function clipper:Step()
                if self.stepped then return false end
                self.stepped = true
                return self.DisplayEnd > 0
            end
            function clipper:End() end
            return clipper
        end
    }
end

return client
