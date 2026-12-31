--[[
Runs boxhud for several Hailstone characters at once, outside the game, with a simulated actors bus.
  <Lua 5.5> tests/multiclient.lua <boxhud folder>
Checks what the smoke test cannot: peers finding each other, observed values, commands, zoning and leaving.
--]]
local root = arg[1] or '.'
local clock, clients, bus = 1000, {}, {}
local checks = 0
local function check(what, ok)
    checks = checks + 1
    if not ok then error('FAILED: ' .. what, 2) end
end

local function newClient(name, class, args)
    local c = { name = name, sent = {}, texts = {}, press = nil, binds = {}, saved = {}, zone = 'poknowledge',
        parse = { ['Me.Class.ShortName'] = class, ['Me.PctHPs'] = '80', ['Me.Level'] = '60', ['Me.PctMana'] = '50' } }
    local function values()
        local v = { ['hailstone.nativenameplatemanager'] = true, ['macroquest.gamestate'] = 'INGAME', ['everquest.server'] = 'Test' }
        if not c.zoning then
            v['me'], v['me.name'], v['me.cleanname'], v['zone.shortname'] = name, name, name, c.zone
            v['group.leader'] = c.leader
        end
        return v
    end
    local function tlo(path)
        return setmetatable({}, {
            __index = function(_, k) return tlo((path == '' and '' or path .. '.') .. k:lower()) end,
            __call = function(self, search)
                if search ~= nil then
                    local who = path == 'spawn' and tostring(search):match('^pc =(.+)$')
                    if who then
                        for _, other in ipairs(clients) do
                            if other.name:lower() == who and other.zone == c.zone and not other.gone then return tlo('found') end
                        end
                        return tlo('nothing')
                    end
                    return self
                end
                if path == 'found' then return 'x' elseif path == 'found.id' then return 7 elseif path == 'found.distance3d' then return 12.5
                elseif path == 'found.type' then return 'PC' elseif path == 'found.invis' then return false end
                return values()[path]
            end,
        })
    end
    local env = {}
    local mq = { TLO = tlo(''), configDir = '/config', luaDir = '/lua', imgui = {} }
    mq.cmd = function(line) c.sent[#c.sent + 1] = line end
    mq.cmdf = function(f, ...) mq.cmd(f:format(...)) end
    mq.gettime = function() return clock end
    mq.delay = function(ms, cond)
        local stop = clock + ms
        repeat coroutine.yield() until clock >= stop or (cond and cond())
    end
    mq.parse = function(text) return (text:gsub('%${(.-)}', function(p) return c.parse[p] or 'NULL' end)) end
    mq.exit = function() error('mq.exit') end
    mq.bind = function(n, fn) c.binds[n] = fn end
    mq.imgui.init = function(_, fn) c.window = fn end
    mq.imgui.destroy = function() c.window = nil end
    mq.pickle = function(path, t) c.saved[path] = t end

    local ui = setmetatable({}, { __index = function(_, k)
        local known = { GetContentRegionAvail = 1, GetCursorPos = 1, GetWindowSize = 1, GetWindowPos = 1, GetMousePos = 1, CalcTextSize = 1 }
        if known[k] then return function() return 100, 100 end end
        if k == 'GetCursorPosX' or k == 'GetFrameCount' then return function() return 1 end end
        local gone = { Combo = 1, RadioButton = 1, GetFontSize = 1, GetWindowWidth = 1, GetWindowHeight = 1, GetWindowPosVec = 1, GetWindowSizeVec = 1, IsWindowDocked = 1,
            SetWindowSize = 1, SetItemAllowOverlap = 1, GetScrollX = 1, GetColumnWidth = 1, GetMouseDragDelta = 1, TabBarFlags = 1, ColorEditFlags = 1 }
        if gone[k] then return nil end
        if k:find('^Begin') and not k:find('Popup') and not k:find('DragDrop') then return function() return true end end
        return function() return false end
    end })
    ui.Begin = function(_, open) return open, true end
    -- what is pushed has to be popped, and to exist
    c.colors, c.styles, c.pushed = 0, 0, 0
    ui.PushStyleColor = function(id) assert(type(id) == 'number', 'no such color: ' .. tostring(id)) c.colors, c.pushed = c.colors + 1, c.pushed + 1 end
    ui.PopStyleColor = function(n) c.colors = c.colors - (n or 1) end
    ui.PushStyleVar = function(id) assert(type(id) == 'number', 'no such style: ' .. tostring(id)) c.styles = c.styles + 1 end
    ui.PopStyleVar = function(n) c.styles = c.styles - (n or 1) end
    ui.SetNextWindowSize = function(size) c.size = size end
    ui.Text = function(t) c.texts[#c.texts + 1] = tostring(t) end
    ui.SmallButton = function(label)
        c.texts[#c.texts + 1] = label
        return c.press ~= nil and label:find(c.press, 1, true) ~= nil
    end
    ui.TableGetSortSpecs = function()
        return { SpecsCount = 1, SpecsDirty = false, Specs = function() return { ColumnUserID = 1, SortDirection = 1 } end }
    end
    ui.InputText = function(_, t) return t, false end
    ui.InputTextWithHint = ui.InputText

    local flags = setmetatable({}, { __index = function() return 0 end })
    local function enum(names)
        local e, n = {}, 0
        for name in names:gmatch('%w+') do n = n + 1 e[name] = n end
        return e
    end
    -- the names which Hailstone has, of those that the themes use
    local col = enum('Text TextDisabled WindowBg ChildBg PopupBg Border BorderShadow FrameBg FrameBgHovered FrameBgActive TitleBg TitleBgActive '
        .. 'TitleBgCollapsed MenuBarBg ScrollbarBg ScrollbarGrab ScrollbarGrabHovered ScrollbarGrabActive CheckMark SliderGrab SliderGrabActive '
        .. 'Button ButtonHovered ButtonActive Header HeaderHovered HeaderActive Separator SeparatorHovered SeparatorActive ResizeGrip '
        .. 'ResizeGripHovered ResizeGripActive Tab TabHovered TabSelected TabDimmed TabDimmedSelected PlotHistogram PlotHistogramHovered '
        .. 'TableHeaderBg TableBorderStrong TableBorderLight TableRowBg TableRowBgAlt TextSelectedBg DragDropTarget NavCursor ModalWindowDimBg')
    local var = enum('WindowPadding FramePadding ItemSpacing FrameRounding WindowBorderSize WindowRounding ChildRounding ChildBorderSize '
        .. 'PopupRounding PopupBorderSize FrameBorderSize ItemInnerSpacing CellPadding ScrollbarSize ScrollbarRounding GrabMinSize GrabRounding '
        .. 'TabRounding TabBarBorderSize')
    local loaded = { mq = mq, ImGui = ui, lfs = { attributes = function(p) return c.saved[p] and 'file' or nil end },
        ['mq.icons'] = setmetatable({}, { __index = function() return '*' end }) }
    loaded['mq.PackageMan'] = { Require = function() return loaded.lfs end }
    loaded.actors = { register = function(box, handler)
        c.inbox, c.handler = {}, handler
        return { send = function(_, header, message)
            bus[#bus + 1] = { to = header.character, from = name, message = message }
        end }
    end }
    for k, v in pairs({ ImGui = ui, ImGuiWindowFlags = flags, ImGuiCond = flags, ImGuiCol = col, ImGuiTableFlags = flags,
        ImGuiTableColumnFlags = flags, ImGuiStyleVar = var, ImGuiInputTextFlags = flags, ImGuiTreeNodeFlags = flags, ImGuiSelectableFlags = flags, ImGuiSortDirection = { Ascending = 1 },
        ImVec2 = function(x, y) return { x = x, y = y } end, ImVec4 = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end, bit32 = { bor = function() return 0 end },
        print = function() end, printf = function(f, ...) c.texts[#c.texts + 1] = f:format(...) end,
        string = string, table = table, math = math, coroutine = coroutine, pairs = pairs, ipairs = ipairs, next = next, type = type,
        tostring = tostring, tonumber = tonumber, setmetatable = setmetatable, getmetatable = getmetatable, select = select,
        pcall = pcall, error = error, assert = assert, os = { time = function() return clock // 1000 end, difftime = os.difftime } }) do env[k] = v end
    env._G = env
    env.loadfile = function(path) return function() return c.saved[path] end end
    env.require = function(module)
        if loaded[module] == nil then
            loaded[module] = assert(loadfile(root .. '/' .. module:gsub('%.', '/') .. '.lua', 't', env))(module) or true
        end
        return loaded[module]
    end
    local main = assert(loadfile(root .. '/init.lua', 't', env))
    c.thread = coroutine.create(function() main(table.unpack(args or {})) end)
    c.require = env.require
    clients[#clients + 1] = c
    return c
end

local function copy(v)
    if type(v) ~= 'table' then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = copy(x) end
    return t
end

local function advance(ms)
    for _ = 1, ms // 50 do
        clock = clock + 50
        local messages = bus
        bus = {}
        for _, m in ipairs(messages) do
            for _, c in ipairs(clients) do
                if c.handler and not c.gone and (not m.to or m.to:lower() == c.name:lower()) then
                    c.handler(setmetatable({ sender = { character = m.from, server = 'Test' } }, { __call = function() return copy(m.message) end }))
                end
            end
        end
        for _, c in ipairs(clients) do
            if not c.gone and coroutine.status(c.thread) ~= 'dead' then
                local ok, why = coroutine.resume(c.thread)
                if not ok then error(c.name .. ': ' .. debug.traceback(c.thread, why)) end
            end
        end
    end
end
local function draw(c, press)
    c.texts, c.press = {}, press
    c.window()
    c.press = nil
    return table.concat(c.texts, '\n')
end
local function sentBy(c, line)
    for _, s in ipairs(c.sent) do if s == line then return true end end
    return false
end

local a = newClient('Alice', 'CLR')
local b = newClient('Bob', 'WAR')
local e = newClient('Eve', 'WIZ', { 'agent' })
advance(1500)
check('the agent has no window', not e.window)
local text = draw(a)
check('all three are listed', text:find('Alice##alice', 1, true) and text:find('Bob##bob', 1, true) and text:find('Eve##eve', 1, true))
check('observed values arrive', text:find('80%', 1, true))
local state = a.require('state')
check('class is known', state.Characters.bob.ClassName == 'war' and state.Characters.eve.ClassName == 'wiz')
check('zone members are in zone', state.Characters.bob.Properties.BotInZone)
check('no macros tab by default', not text:find('Pause##', 1, true) and #state.Settings.Tabs == 2)

b.parse['Me.PctHPs'] = '33'
advance(500)
check('a changed value arrives', state.Characters.bob.Properties['Me.PctHPs'] == '33')

draw(a, 'Bob##bob')
advance(500)
check('/dex reaches only its target', sentBy(b, '/foreground') and not sentBy(a, '/foreground') and not sentBy(e, '/foreground'))
a.parse['Me.ID'], b.parse['Me.ID'] = '11', '22'
local peers = a.require('utils.peers')
peers.command('/dex Bob /nav id ${Me.ID}')
peers.command('/noparse /dex bob /echo ${Me.ID}')
peers.command('/say hello')
peers.command('/dex nobody /sit')
advance(500)
check('${} is expanded by the sender', sentBy(b, '/nav id 11'))
check('/noparse leaves it to the receiver', sentBy(b, '/echo ${Me.ID}'))
check('other commands run here', sentBy(a, '/say hello') and not sentBy(b, '/say hello'))

b.zone = 'nektulos'
advance(3000)
check('another zone leaves the zone window', not draw(a):find('##bob', 1, true))
state.Settings.Windows.default.PeerGroup = 'all'
advance(6000)
text = draw(a)
check('"all" shows other zones', text:find('Bob##bob', 1, true))
check('and knows that it is another zone', not state.Characters.bob.Properties.BotInZone)

state.Settings.Windows.default.PeerGroup = 'group'
a.leader, e.leader = 'Alice', 'Alice'
advance(6000)
text = draw(a)
check('"group" shows the group only', text:find('##alice', 1, true) and text:find('##eve', 1, true) and not text:find('##bob', 1, true))
a.leader, e.leader = nil, nil
advance(6000)
text = draw(a)
check('ungrouped shows only yourself', text:find('##alice', 1, true) and not text:find('##eve', 1, true) and not text:find('##bob', 1, true))

state.Settings.Windows.default.PeerGroup = 'all'
a.zoning = true
advance(5000)
draw(a)
a.zoning = false
advance(6000)
check('zoning is survived', draw(a):find('Bob##bob', 1, true))

b.gone = true
advance(16000)
check('a closed client is removed', not draw(a):find('##bob', 1, true))
advance(40000)
check('and its data dropped', not state.Characters.bob)

clients[2] = newClient('Bob', 'WAR')
clients[4] = nil
advance(3000)
check('a restarted client returns with values', draw(a):find('Bob##bob', 1, true) and state.Characters.bob.Properties['Me.PctHPs'] == '80')

-- themes, rounded edges and the height
local window = state.Settings.Windows.default
a.pushed = 0
draw(a)
local plain = a.pushed
for _, theme in pairs(a.require('utils.utils').loadTheme().Theme) do
    window.Theme, window.RoundedEdges, a.pushed = theme.Name, true, 0
    draw(a)
    check('theme ' .. theme.Name .. ' is drawn', a.pushed - plain > 40)
    check('and everything of it popped', a.colors == 0 and a.styles == 0)
end
window.AutoScaleHeight, window.size = true, { w = 300, h = 100 }
draw(a)
check('the height fits, the width stays', a.size.x == 300 and a.size.y == 160)
for i = 1, 20 do a.require('state').WindowStates.default.Peers[i] = 'alice' end
draw(a)
check('more characters, more height', a.size.y == 540)

e.binds['/boxhudend']()
advance(500)
check('/boxhudend ends the agent', coroutine.status(e.thread) == 'dead')
print(checks .. ' checks passed')
