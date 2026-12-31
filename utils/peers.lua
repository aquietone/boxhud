--[[
Where the list of characters, their observed values and the commands sent to them come from.

- MQ2DanNet: the default. Only the character with the window runs boxhud.
- actors: on Hailstone, with the setting UseActors or when MQ2DanNet is not loaded. Each client on this PC runs boxhud
  (or "boxhud agent", without a window) and answers the others, so only characters which run it are shown.

Messages, all with s = server name:
  hello { zone, group }     to everyone, every HELLO_INTERVAL and when either changes
  watch { run, q = {...} }  to one character: the properties this client wants from it
  values { v = {...} }      to a watcher: the values which changed
  cmd   { line }            to one character: run this command
--]]
--- @type Mq
local mq = require 'mq'
local client = require 'utils.client'
local state = require 'state'
local utils = require 'utils.utils'

-- generation changes when the list of peers does, so that windows need not wait for their next refresh
local peers = { generation = 0, usingActors = false }

------------------------------------ MQ2DanNet

local dannet = {}

function dannet.list(group)
    return utils.Split(mq.TLO.DanNet.Peers(group)() or '')
end
function dannet.observe(name, property)
    return mq.TLO.DanNet(name).Observe(property)()
end
function dannet.exists(name)
    return mq.TLO.DanNet(name)()
end
function dannet.isSet(name, property)
    return mq.TLO.DanNet(name).ObserveSet(property)()
end
function dannet.add(name, property)
    mq.cmdf('/dobserve %s -q "%s"', name, property)
end
function dannet.drop(name, property)
    mq.cmdf('/dobserve %s -q "%s" -drop', name, property)
end
function dannet.command(line)
    mq.cmd(line)
end
function dannet.start() return true end
function dannet.pulse() end

------------------------------------ actors

local HELLO_INTERVAL = 2000
local WATCH_INTERVAL = 5000
local PEER_TIMEOUT = 15000
local WATCH_TIMEOUT = 20000
-- A message sent before the clients are connected is lost, so everything is sent again now and then
local RESEND_INTERVAL = 10000

local actor = {}
local dropbox
local run = ('%s-%s'):format(os.time(), mq.gettime()) -- tells a restarted watcher from the one before
local known = {}    -- name -> { zone, group, seen }
local values = {}   -- name -> property -> value
local wanted = {}   -- name -> property -> true
local wantedChanged = {}
local watchers = {} -- name -> { run, q, sent, seen, resent }
local commands = {}
local lastHello, lastWatch, lastZone, lastGroup

local function send(name, message)
    message.s = state.Server
    dropbox:send(name and { character = name } or {}, message)
end

-- Handlers cannot wait, so commands are only stored here
local function receive(message)
    local content = message()
    local name = message.sender and message.sender.character
    if type(content) ~= 'table' or not name or name == '' or content.s ~= state.Server then return end
    name = name:lower()
    if content.t == 'hello' then
        local peer = known[name]
        if not peer then
            peer = {}
            known[name] = peer
            wantedChanged[name] = true
        end
        if peer.zone ~= content.zone or peer.group ~= content.group then
            peers.generation = peers.generation + 1
        end
        peer.zone, peer.group, peer.seen = content.zone, content.group, mq.gettime()
    elseif content.t == 'watch' and type(content.q) == 'table' then
        local watcher = watchers[name]
        if not watcher or watcher.run ~= content.run then
            watcher = { run = content.run, sent = {}, resent = mq.gettime() }
            watchers[name] = watcher
        end
        watcher.q, watcher.seen = content.q, mq.gettime()
    elseif content.t == 'values' and type(content.v) == 'table' then
        values[name] = values[name] or {}
        for property, value in pairs(content.v) do values[name][property] = value end
    elseif content.t == 'cmd' and type(content.line) == 'string' then
        table.insert(commands, content.line)
    end
end

local function sendHello(now)
    local zone, group
    if not client.isZoning() then
        zone, group = utils.GetZonePeerGroup(), utils.GetGroupPeerGroup()
    end
    if lastHello and now - lastHello < HELLO_INTERVAL and zone == lastZone and group == lastGroup then return end
    lastHello, lastZone, lastGroup = now, zone, group
    send(nil, { t = 'hello', zone = zone, group = group })
end

local function sendWatches(now)
    local all = not lastWatch or now - lastWatch >= WATCH_INTERVAL
    if all then lastWatch = now end
    for name, properties in pairs(wanted) do
        if known[name] and (all or wantedChanged[name]) then
            local list = {}
            for property in pairs(properties) do table.insert(list, property) end
            wantedChanged[name] = nil
            send(name, { t = 'watch', run = run, q = list })
        end
    end
end

local function sendValues(now)
    local current = {} -- each property is read once, however many watchers want it
    for name, watcher in pairs(watchers) do
        if now - watcher.seen > WATCH_TIMEOUT then
            watchers[name] = nil
        else
            if now - watcher.resent >= RESEND_INTERVAL then watcher.sent, watcher.resent = {}, now end
            local changed = {}
            for _, property in ipairs(watcher.q) do
                if current[property] == nil then current[property] = mq.parse('${' .. property .. '}') or 'NULL' end
                if watcher.sent[property] ~= current[property] then
                    changed[property] = current[property]
                    watcher.sent[property] = current[property]
                end
            end
            if next(changed) then send(name, { t = 'values', v = changed }) end
        end
    end
end

function actor.start()
    dropbox = require('actors').register('peers', receive)
    return dropbox ~= nil
end

-- Called from the main loop
function actor.pulse()
    local now = mq.gettime()
    sendHello(now)
    for name, peer in pairs(known) do
        if now - peer.seen > PEER_TIMEOUT then
            known[name], values[name] = nil, nil
            peers.generation = peers.generation + 1
        end
    end
    sendWatches(now)
    if client.isZoning() then return end
    sendValues(now)
    local received = commands
    commands = {}
    for _, line in ipairs(received) do mq.cmd(line) end
end

function actor.list(group)
    local names = {}
    for name, peer in pairs(known) do
        if group == nil or group == 'all' or peer.zone == group or peer.group == group then table.insert(names, name) end
    end
    table.sort(names)
    return names
end

function actor.observe(name, property)
    return values[name] and values[name][property]
end
function actor.exists() return true end
function actor.isSet(name, property)
    return wanted[name] ~= nil and wanted[name][property] == true
end
function actor.add(name, property)
    wanted[name] = wanted[name] or {}
    wanted[name][property] = true
    wantedChanged[name] = true
end
function actor.drop(name, property)
    if wanted[name] then wanted[name][property] = nil end
    if values[name] then values[name][property] = nil end
    wantedChanged[name] = true
end

-- Runs a line as if typed, with "/dex <name> <command>" sent over actors. As with MQ2DanNet, ${} is
-- expanded here, or on the other character after /noparse.
function actor.command(line)
    local rest, noparse = line, false
    while true do
        local prefix, after = rest:match('^%s*(/%a+)%s+(.*)$')
        prefix = prefix and prefix:lower()
        if prefix == '/squelch' then
            rest = after
        elseif prefix == '/noparse' then
            rest, noparse = after, true
        else
            break
        end
    end
    local verb, name, command = rest:match('^%s*(/%a+)%s+(%S+)%s+(.+)$')
    verb = verb and verb:lower()
    if verb ~= '/dex' and verb ~= '/dexecute' then return mq.cmd(line) end
    name = name:lower()
    if not known[name] then
        print_err('\ay%s\ar is not running boxhud, so it cannot be sent: \ay%s', name, command)
        return
    end
    send(name, { t = 'cmd', line = noparse and command or mq.parse(command) })
end

------------------------------------

local source = dannet

-- Called once, before start
function peers.select(useActors)
    if not client.isHailstone() then return end
    if not useActors and not mq.TLO.Plugin('MQ2DanNet').IsLoaded() then
        print_msg('\ayMQ2DanNet\ax is not loaded, using actors instead. Other characters have to run \ag/lua run boxhud agent\ax to be shown.')
        useActors = true
    end
    if useActors then
        source = actor
        peers.usingActors = true
    end
end

return setmetatable(peers, { __index = function(_, key) return source[key] end })
