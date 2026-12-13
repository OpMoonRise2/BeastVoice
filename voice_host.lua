-- Explicit Windower4 boundary used by the retained voice policy engines.
-- API evidence: installed config.lua/actions.lua/resources.lua and Windower's
-- FFXI-Functions / Events wiki. No process-global framework emulation.
local config = require('config');
local M = { root = windower.windower_path, path = windower.addon_path };
local current, frames, packets, exits, logouts = nil, {}, {}, {}, {};
local mob_cache, party_cache, targets, timers = {}, nil, {}, {};
local alive = true;
local function mob(index)
    if not index or index <= 0 then return nil; end
    if mob_cache[index] == nil then mob_cache[index] = windower.ffxi.get_mob_by_index(index) or false; end
    return mob_cache[index] or nil;
end
local function member(slot)
    party_cache = party_cache or windower.ffxi.get_party() or {};
    local key = slot < 6 and ('p' .. slot) or (slot < 12 and ('a1' .. (slot - 6)) or ('a2' .. (slot - 12)));
    return party_cache[key];
end
-- Windower config serializes table keys as XML element names. Keep display
-- labels in the policy engine and encode unsafe keys only at this boundary.
local storage, key_names;
local function xml_key(key)
    if type(key) ~= 'string' or key:match('^[%a_][%w_%-%.]*$') then return key; end
    return 'key_' .. (key:gsub('.', function(c) return string.format('%02x', c:byte()); end));
end
local function transform(value, encode)
    if type(value) ~= 'table' then return value; end
    local out = {};
    for key, item in pairs(value) do
        local safe = xml_key(key);
        if encode and safe ~= key then key_names[safe] = key; end
        out[encode and safe or (key_names[key] or key)] = transform(item, encode);
    end
    return out;
end
function M.load_settings(defaults)
    key_names = {};
    storage = config.load(transform(defaults, true));
    current = transform(storage, false);
    return current;
end
function M.on_settings(fn)
    return config.register(storage, function(value)
        current = transform(value, false);fn(current);
    end);
end
function M.save_settings()
    if not current then return; end
    local encoded = transform(current, true);
    for key in pairs(storage) do storage[key] = nil; end
    for key,value in pairs(encoded) do storage[key] = value; end
    config.save(storage);
end
function M.on_frame(fn) frames[#frames + 1] = fn; end
function M.on_packet(fn) packets[#packets + 1] = fn; end
function M.on_unload(fn) exits[#exits + 1] = fn; end
function M.on_logout(fn) logouts[#logouts + 1] = fn; end
function M.on_command(fn) windower.register_event('addon command', fn); end
function M.defer(delay, fn)
    assert(type(delay) == 'number' and delay >= 0 and delay < math.huge);
    timers[#timers + 1] = { due = os.clock() + delay, fn = fn };
end
function M.party_active(slot) local p = member(slot); return p and p.mob and 1 or 0; end
function M.party_id(slot) local p = member(slot); return p and p.mob and p.mob.id or 0; end
function M.party_index(slot) local p = member(slot); return p and p.mob and p.mob.index or 0; end
function M.party_zone(slot) local p = member(slot); return p and p.zone or 0; end
function M.entity_id(index) local m = mob(index); return m and m.id or 0; end
function M.entity_name(index) local m = mob(index); return m and m.name or ''; end
function M.entity_status(index) local m = mob(index); return m and m.status or 0; end
function M.entity_x(index) local m = mob(index); return m and m.x; end
function M.entity_z(index) local m = mob(index); return m and m.y; end
function M.entity_claim(index) local m = mob(index); return m and m.claim_id or 0; end
function M.entity_spawn(index) local m = mob(index); return m and m.spawn_type or 0; end
function M.entity_pet(index) local m = mob(index); return m and m.pet_index or 0; end
function M.entity_target(index)
    local m = mob(index); if not m then return 0; end
    if not m.is_npc then return m.target_index or 0; end
    -- Windower documents target_index only for PCs. NPC targets are observed
    -- from action facts; never trust an unsupported NPC memory field.
    local observation = targets[m.id];
    if not observation or os.clock() - observation.time > 3 then return 0; end
    local target = windower.ffxi.get_mob_by_id(observation.id);
    return target and target.index or 0;
end
function M.player_engaged()
    local p = windower.ffxi.get_player(); return p ~= nil and p.status == 1;
end
function M.spell_name(id)
    local spells = require('resources').spells;
    return spells[id] and spells[id].en;
end
function M.bits(data, offset, count)
    assert(type(data) == 'string' and offset >= 0 and count > 0 and count <= 32
        and offset + count <= #data * 8, 'truncated action field');
    local value = 0;
    for i = 0, count - 1 do
        local bit = offset + i;
        local b = data:byte(math.floor(bit / 8) + 1);
        value = value + (math.floor(b / 2 ^ (bit % 8)) % 2) * 2 ^ i;
    end
    return value;
end
function M.uint(data, offset, count)
    assert(type(data) == 'string' and #data >= offset + count, 'truncated integer field');
    local value = 0;
    for i = count - 1, 0, -1 do value = value * 256 + data:byte(offset + i + 1); end
    return value;
end
function M.parse_action(data)
    assert(type(data) == 'string' and #data >= 20, 'truncated action packet');
    local action = windower.packets.parse_action(data);
    assert(type(action) == 'table' and type(action.actor_id) == 'number'
        and type(action.category) == 'number' and type(action.targets) == 'table', 'invalid action packet');
    return { actor = action.actor_id, category = action.category, param = action.param or 0, targets = action.targets };
end
local function reset_cache() mob_cache, party_cache = {}, nil; end
windower.register_event('prerender', function()
    if not alive then return; end
    reset_cache();
    local now, ready = os.clock(), {};
    for i = #timers, 1, -1 do
        if timers[i].due <= now then ready[#ready + 1] = table.remove(timers, i).fn; end
    end
    for i = #ready, 1, -1 do ready[i](); end
    for _, fn in ipairs(frames) do fn(); end
end);
windower.register_event('incoming chunk', function(id, original, modified, injected, blocked)
    if not alive or injected or blocked then return; end
    reset_cache();
    if id == 0x00A or id == 0x00B then targets, timers = {}, {}; end
    if id == 0x028 then
        local ok, action = pcall(M.parse_action, original);
        if ok and action.targets[1] then targets[action.actor] = { id = action.targets[1].id, time = os.clock() }; end
    end
    local event = { id = id, data = original, data_raw = original, injected = false, blocked = false };
    for _, fn in ipairs(packets) do fn(event); end
end);
windower.register_event('logout', function()
    targets, timers = {}, {}; reset_cache();
    for _, fn in ipairs(logouts) do fn(); end
end);
windower.register_event('unload', function()
    if not alive then return; end
    alive, timers, targets = false, {}, {};
    for _, fn in ipairs(exits) do fn(); end
end);
-- The policy engines only use these for formatting their existing diagnostics.
M.chat = {};
function M.chat.header(name)
    local t = { value = '[' .. name .. '] ' };
    function t:append(value) self.value = self.value .. tostring(value); return self; end
    return setmetatable(t, { __tostring = function(v) return v.value; end });
end
for _, kind in ipairs({ 'message', 'error', 'success' }) do M.chat[kind] = tostring; end
return M;
