addon.name      = 'BeastVoice';
addon.author    = 'MoonRise (Eldorin)';
addon.version   = '1.3.0';
addon.desc      = 'Full Active Voice Mod for Beastmen and other Monsters /bv for gui';
addon.link      = '';

require('common');
local chat = require('chat');
local ffi = require('ffi');
local imgui = require('imgui');
local settings = require('settings');

-- 0. Initialize Random Seed
math.randomseed(os.time());

-- 1. Setup Advanced Sound Player (MCI)
ffi.cdef[[
    uint32_t mciSendStringA(const char* lpstrCommand, char* lpstrReturnString, uint32_t uReturnLength, void* hwndCallback);
]]
local winmm = ffi.load('winmm');

-- ============================================
-- PARSER SETTING (kept for saved settings only)
-- ============================================
-- BeastVoice 1.3 reads action packets instead of chat text, so it works the
-- same in every client language and with any chat log addon. The old parser
-- choice (0 = Auto, 1 = SimpleLog, 2 = Traditional) is still loaded and saved
-- so existing settings files keep their shape, but nothing reads it.
local PARSER_AUTO        = 0;
local PARSER_SIMPLELOG   = 1;
local PARSER_TRADITIONAL = 2;

-- Coerce any stored parser value into the 0/1/2 enum. Legacy 1.1.x booleans
-- migrate: true (SimpleLog forced) -> 1, false (Traditional forced) -> 0 Auto,
-- so nobody is left in a mismatched parser while a SimpleLog-style chat addon
-- is loaded.
local function normalize_parser_setting(v)
    if type(v) == 'boolean' then
        return v and PARSER_SIMPLELOG or PARSER_AUTO;
    end
    if type(v) ~= 'number' or v ~= v or v == math.huge or v == -math.huge
       or v < PARSER_AUTO or v > PARSER_TRADITIONAL then return PARSER_AUTO; end
    v = math.floor(v);
    return v;
end

-- Publish only after playback succeeds; caller gates remain unchanged.
local voice_duck = require('voice_duck').new(AshitaCore:GetInstallPath(), 'beastvoice');
local function signal_duck(duration)
    return voice_duck.publish(duration);
end

-- The script owns its audio root even when its sound pack is empty or partial.
-- Only absent path metadata uses the legacy folder; never mix duplicate packs.
local function bv_sounds_dir()
    if addon ~= nil and type(addon.path) == 'string' and addon.path ~= '' then
        local base = addon.path:gsub('/', '\\'):gsub('[^\\]+%.[lL][uU][aA]$', ''):gsub('\\+$', '');
        if base ~= '' then return base .. '\\sounds\\'; end
    end
    return AshitaCore:GetInstallPath() .. 'addons\\beastvoice\\sounds\\';
end

-- Monster ID -> race and monster skill ID -> name key (bv_ids.lua, generated
-- by tools/gen_bv_ids.py). IDs are the same in every client language, so this
-- is how creatures and moves are recognized on a Japanese client.
local bv_ids = { mob_ranges = {}, skills = {} };
do
    local ok, ids = pcall(require, 'bv_ids');
    if ok and type(ids) == 'table' then
        bv_ids.mob_ranges = ids.mob_ranges or {};
        bv_ids.skills = ids.skills or {};
    else
        print(chat.header('BeastVoice'):append(chat.error('bv_ids.lua not found; only English monster names will be recognized.')));
    end
end

-- Race for a monster server ID, by binary search over the sorted ranges.
local function race_by_id(id)
    local ranges = bv_ids.mob_ranges;
    local lo, hi = 1, #ranges;
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2);
        local r = ranges[mid];
        if id < r[1] then hi = mid - 1;
        elseif id > r[2] then lo = mid + 1;
        else return r[3]; end
    end
    return nil;
end

-- Lowercase letters and digits only: the form skill names take in bv_ids.lua.
local function name_key(name)
    if type(name) ~= 'string' then return nil; end
    return (name:lower():gsub('[^%w]', ''));
end

-- Duck durations for beastman sounds
local DUCK_AGGRO = 2.0;   -- Aggro sounds
local DUCK_COMBAT = 1.5;  -- Attack, ouch
local DUCK_SKILL = 2.5;   -- TP moves
local DUCK_DEATH = 2.5;   -- Death sounds

-- Settings System
local voice_race_names = { 'Orc', 'Quadav', 'Yagudo', 'Goblin', 'Antican', 'Sahagin', 'Demon', 'Shadow Lord', 'Tonberry', 'Monster' };
local function normalize_race_settings(values)
    if type(values) ~= 'table' then values = {}; end
    for _, race in ipairs(voice_race_names) do
        if type(values[race]) ~= 'boolean' then values[race] = true; end
    end
    return values;
end

local default_settings = T{
    display_names = 'auto',
    enabled = true,
    -- Old chat parser choice (0=Auto, 1=SimpleLog, 2=Traditional). Unused since 1.3.0; kept so settings files load.
    simplelog_mode = 0,
    volume = 500,
    monster_tp_enabled = true,
    tonberry_tp_enabled = true,
    -- Voice Mode: 0=Silent, 1=Ambient(death; generic Monster TP exception), 2=Combat(aggro+death+skills), 3=Full
    voice_mode = 3,
    -- Voice Preset: 0=Muted, 1=Occasional, 2=Balanced, 3=Spammy, 4=Custom
    voice_preset = 2,
    race_enabled = normalize_race_settings({}),
    combat_rates = {
        aggro  = 4,
        attack = 1,
        ouch   = 2,
        death  = 4,
        skills = 3,  -- High (60%). Keep at High/Medium during boss fights to avoid TP-chain audio spam.
    },
    -- Window text size in percent. General page or /bv textsize.
    ui_scale = 100,
};

local UI_SCALE_MIN, UI_SCALE_MAX, UI_SCALE_STEP = 80, 200, 10;
local function clamp_ui_scale(v)
    v = tonumber(v);
    if not v or v ~= v then return 100; end
    return math.floor(math.max(UI_SCALE_MIN, math.min(UI_SCALE_MAX, v)) + 0.5);
end

-- Load settings (returns live settings object)
-- Normalize known fields in place, preserving valid choices and unknown fields.
local function bounded_number(value, lo, hi, fallback)
    if type(value) ~= 'number' or value ~= value or value == math.huge or value == -math.huge then return fallback; end
    return math.floor(math.max(lo, math.min(hi, value)));
end
local function normalize_settings(values)
    if type(values) ~= 'table' then values = {}; end
    for _, key in ipairs({ 'enabled', 'monster_tp_enabled', 'tonberry_tp_enabled' }) do
        if type(values[key]) ~= 'boolean' then values[key] = default_settings[key]; end
    end
    values.volume = bounded_number(values.volume, 0, 1000, default_settings.volume);
    values.voice_mode = bounded_number(values.voice_mode, 0, 3, default_settings.voice_mode);
    values.voice_preset = bounded_number(values.voice_preset, 0, 4, default_settings.voice_preset);
    values.simplelog_mode = normalize_parser_setting(values.simplelog_mode);
    if default_settings.ui_scale ~= nil then values.ui_scale = bounded_number(values.ui_scale, 80, 200, default_settings.ui_scale); end
    values.race_enabled = normalize_race_settings(values.race_enabled);
    if type(values.combat_rates) ~= 'table' then values.combat_rates = {}; end
    for key, fallback in pairs(default_settings.combat_rates) do
        values.combat_rates[key] = bounded_number(values.combat_rates[key], 0, 4, fallback);
    end
    return values;
end
local bt_settings = normalize_settings(settings.load(default_settings));
bt_settings.race_enabled = normalize_race_settings(bt_settings.race_enabled);
bt_settings.tonberry_tp_enabled = bt_settings.tonberry_tp_enabled ~= false;

-- Ensure combat_rates exists with dropdown defaults
if (not bt_settings.combat_rates) then
    bt_settings.combat_rates = {
        aggro = 4,   -- Max (100%)
        attack = 1,  -- Low (10%)
        ouch = 2,    -- Medium (30%)
        death = 4,   -- Max (100%)
        skills = 3,  -- High (60%)
    };
end

-- Ensure enabled exists in loaded settings (fixes nil check bug)
if (bt_settings.enabled == nil) then
    bt_settings.enabled = true;
end

-- Migrate legacy boolean simplelog_mode (1.1.x) -> 0/1/2 parser enum
bt_settings.simplelog_mode = normalize_parser_setting(bt_settings.simplelog_mode);
bt_settings.ui_scale = clamp_ui_scale(bt_settings.ui_scale);


-- 2. GUI Configuration
local beast_config = {
    is_open = { false },
    race_index = { 0 },
    race_enabled = {},
    enabled = { bt_settings.enabled ~= false },
    simplelog_mode = { tonumber(bt_settings.simplelog_mode) or PARSER_AUTO },
    monster_tp_enabled = { bt_settings.monster_tp_enabled ~= false },
    tonberry_tp_enabled = { bt_settings.tonberry_tp_enabled ~= false },
    volume = { math.floor((bt_settings.volume or 500) / 10) },
    voice_mode   = { bt_settings.voice_mode   or 3 },
    voice_preset = { bt_settings.voice_preset or 2 },
    combat_rates = {
        aggro  = { bt_settings.combat_rates.aggro or 4 },
        attack = { bt_settings.combat_rates.attack or 1 },
        ouch   = { bt_settings.combat_rates.ouch or 2 },
        death  = { bt_settings.combat_rates.death or 4 },
        skills = { bt_settings.combat_rates.skills or 3 },
    },
};

for _, race in ipairs(voice_race_names) do
    beast_config.race_enabled[race] = { bt_settings.race_enabled[race] };
end

local StopDisabledRaceVoices;
local function bv_race_allowed(race)
    if not race then return true; end
    local setting = beast_config.race_enabled[race];
    return not setting or setting[1] ~= false;
end

-- Register for settings updates (character change, etc.). Deliberately placed
-- AFTER beast_config is declared: a callback defined earlier in the chunk would
-- resolve 'beast_config' as a nil global (Lua lexical scoping) and this sync
-- would silently never run.
settings.register('settings', 'beastvoice_settings_update', function(new_settings)
    if type(new_settings) ~= 'table' then return; end
    bt_settings = normalize_settings(new_settings);
    bt_settings.tonberry_tp_enabled = bt_settings.tonberry_tp_enabled ~= false;
    beast_config.tonberry_tp_enabled[1] = bt_settings.tonberry_tp_enabled;
    bt_settings.race_enabled = normalize_race_settings(bt_settings.race_enabled);
    for _, race in ipairs(voice_race_names) do beast_config.race_enabled[race][1] = bt_settings.race_enabled[race]; end
    if StopDisabledRaceVoices then StopDisabledRaceVoices(); end

    -- Normalize any legacy/stray parser value (older booleans, out-of-range)
    bt_settings.simplelog_mode = normalize_parser_setting(bt_settings.simplelog_mode);
    bt_settings.ui_scale = clamp_ui_scale(bt_settings.ui_scale);

    -- Ensure combat_rates exists on freshly loaded settings
    if (not bt_settings.combat_rates) then
        bt_settings.combat_rates = { aggro = 4, attack = 1, ouch = 2, death = 4, skills = 3 };
    end

    -- Update GUI state from loaded settings
    beast_config.enabled[1] = bt_settings.enabled ~= false;
    beast_config.simplelog_mode[1] = bt_settings.simplelog_mode;
    beast_config.monster_tp_enabled[1] = bt_settings.monster_tp_enabled ~= false;
    beast_config.volume[1] = math.floor((bt_settings.volume or 500) / 10);
    beast_config.voice_mode[1]   = bt_settings.voice_mode   or 3;
    beast_config.voice_preset[1] = bt_settings.voice_preset or 2;
    beast_config.combat_rates.aggro[1]  = bt_settings.combat_rates.aggro  or 4;
    beast_config.combat_rates.attack[1] = bt_settings.combat_rates.attack or 1;
    beast_config.combat_rates.ouch[1]   = bt_settings.combat_rates.ouch   or 2;
    beast_config.combat_rates.death[1]  = bt_settings.combat_rates.death  or 4;
    beast_config.combat_rates.skills[1] = bt_settings.combat_rates.skills or 3;
end);



-- Save settings function (defined after beast_config so it can access it)
local function save_settings()
    bt_settings.enabled = beast_config.enabled[1];
    bt_settings.simplelog_mode = beast_config.simplelog_mode[1];
    bt_settings.monster_tp_enabled = beast_config.monster_tp_enabled[1];    bt_settings.volume = beast_config.volume[1] * 10;
    bt_settings.voice_mode   = beast_config.voice_mode[1];
    bt_settings.voice_preset = beast_config.voice_preset[1];
    bt_settings.tonberry_tp_enabled = beast_config.tonberry_tp_enabled[1];

    bt_settings.combat_rates.aggro = beast_config.combat_rates.aggro[1];
    bt_settings.combat_rates.attack = beast_config.combat_rates.attack[1];
    bt_settings.combat_rates.ouch = beast_config.combat_rates.ouch[1];
    bt_settings.combat_rates.death = beast_config.combat_rates.death[1];
    bt_settings.combat_rates.skills = beast_config.combat_rates.skills[1];

    for _, race in ipairs(voice_race_names) do bt_settings.race_enabled[race] = beast_config.race_enabled[race][1]; end
    settings.save();
    print(chat.header('BeastVoice'):append(chat.message('Settings saved!')));
end

-- Set the window text size (percent), clamp it, and save it for this
-- character right away, like ZoneMusic does.
local function set_ui_scale(percent)
    local v = clamp_ui_scale(percent);
    bt_settings.ui_scale = v;
    pcall(settings.save);
    return v;
end

-- === VOICE MODE: category gate ===
-- 0=Silent, 1=Ambient(death; generic Monster TP exception), 2=Combat(death+aggro+skills), 3=Full(everything)
local BV_AMBIENT  = { death=true };
local BV_COMBAT   = { death=true, aggro=true, skills=true };

local function bv_category_allowed(category)
    if beast_config.voice_preset[1] == 0 then return false; end
    local mode = beast_config.voice_mode[1];
    if mode == 0 then return false; end
    if mode == 1 then return BV_AMBIENT[category] == true; end
    if mode == 2 then return BV_COMBAT[category] == true; end
    return true;  -- Full
end

-- Named presets use fixed profiles; saved custom dropdowns are independent.
local BV_CUSTOM_PRESET = 4;
local BV_PRESET_RATES = {
    [0] = { aggro=0, attack=0, ouch=0, death=0, skills=0 },
    [1] = { aggro=10, attack=1, ouch=3, death=10, skills=6 },
    [2] = { aggro=20, attack=2, ouch=6, death=20, skills=12 },
    [3] = { aggro=100, attack=10, ouch=30, death=100, skills=60 },
};

-- === COMBAT RATE SYSTEM ===
local sound_type_cooldown = {};
local RAPID_FIRE_THRESHOLD = 0.35;  -- 350ms minimum between same sound type

-- Per-race aggro cooldown (prevents audio soup when rooms full of same race aggro at once)
local last_aggro_by_race = {};
local AGGRO_RACE_COOLDOWN = 3.0;  -- seconds before same race can fire an aggro bark again

-- Monster ability spam blocker: one line per monster and move within a few
-- seconds. Format: [actor_id .. "_" .. skill key] = last_time
local monster_ability_blocker = {};

-- Global TP/skill category cooldown. Prevents audio soup during boss TP chains where
-- the boss fires multiple DIFFERENT TPs in quick succession (per-ability blocker
-- above doesn't catch this since each key is unique).
-- Applies regardless of combat_rate setting — even Max respects this floor.
local last_skill_sound_time = 0;
local SKILL_GLOBAL_COOLDOWN = 2.5;  -- seconds between ANY two TP/skill sounds


local function get_combat_rate(category)
    local preset = beast_config.voice_preset[1];
    if preset ~= BV_CUSTOM_PRESET then
        local profile = BV_PRESET_RATES[preset] or BV_PRESET_RATES[2];
        return profile[category] or 0;
    end
    -- Convert dropdown index to percentage
    -- 0=Off(0%), 1=Low(10%), 2=Medium(30%), 3=High(60%), 4=Max(100%)
    local function index_to_percent(idx)
        if idx == 0 then return 0 end
        if idx == 1 then return 10 end
        if idx == 2 then return 30 end
        if idx == 3 then return 60 end
        if idx == 4 then return 100 end
        return 100;  -- Default to max
    end

    local index = 4;  -- Default to Max
    if (category == 'aggro') then index = beast_config.combat_rates.aggro[1];
    elseif (category == 'attack') then index = beast_config.combat_rates.attack[1];
    elseif (category == 'ouch') then index = beast_config.combat_rates.ouch[1];
    elseif (category == 'death') then index = beast_config.combat_rates.death[1];
    elseif (category == 'skills') then index = beast_config.combat_rates.skills[1]; end

    return index_to_percent(index);
end

local function should_play_combat(category, race)
    if not bv_race_allowed(race) then return false; end
    if not bv_category_allowed(category) then return false; end
    local rate = get_combat_rate(category);
    local roll = math.random(1, 100);
    if (roll > rate) then
        return false;  -- Failed rate check
    end

    -- Global TP/skill spam floor — applies even at Max.
    -- A boss firing 4 different TPs in 3 seconds will pass the per-ability blocker
    -- (different keys) and the per-category rapid-fire (bypassed at Max), so this
    -- is the only thing standing between the player and the audio brown-note.
    if (category == 'skills') then
        local now_skill = os.clock();
        if (now_skill - last_skill_sound_time) < SKILL_GLOBAL_COOLDOWN then
            return false;
        end
        last_skill_sound_time = now_skill;
    end

    -- Second check: rapid-fire protection (prevent echo effect)
    -- SKIP cooldown if rate is Max (100%) - user wants EVERY instance
    -- EXCEPTION: skills always honor rapid-fire; TP-chain spam is never desirable.
    if (rate < 100 or category == 'skills') then
        local sound_key = "beast_" .. category;
        if (os.clock() - (sound_type_cooldown[sound_key] or 0) < RAPID_FIRE_THRESHOLD) then
            return false;  -- Too soon since last sound of this type
        end
        sound_type_cooldown[sound_key] = os.clock();
    end

    return true;
end

local race_list = { 'Orc', 'Quadav', 'Yagudo', 'Goblin', 'Antican', 'Sahagin', 'Demon', 'Shadow Lord', 'Tonberry' };
local sound_pool_index = 1;
local sound_pool_races = {};
local MAX_POLYPHONY = 15;

-- Aggro tracking: remember which mobs have already aggro'd
local engaged_mobs = {};  -- Track by entity index
-- Both Shadow Lord phases belong to one encounter, even when the mob index changes.
local shadow_encounter = { identity=nil, aggro_seen=false };
-- Departure leaves old entities in memory after their tracking is cleared.
local aggro_transition = { phase='active', identity=nil, stable_since=nil };
local AGGRO_ARRIVAL_STABLE_TIME = 1.0;

local last_check = 0;
local CHECK_INTERVAL = 0.1;  -- Check every 100ms
local DEBUG_AGGRO = false;  -- Set to true to see debug output
local last_debug_heartbeat = 0;  -- For periodic debug messages

-- Beastman name patterns for entity scanning
local beastman_patterns = {
    { pattern = 'Orc', race = 'Orc' },
    { pattern = 'Quadav', race = 'Quadav' },
    { pattern = 'Yagudo', race = 'Yagudo' },
    { pattern = 'Goblin', race = 'Goblin' },
    { pattern = 'Antican', race = 'Antican' },
    { pattern = 'Sahagin', race = 'Sahagin' },
    { pattern = 'Shadow Lord', race = 'Shadow Lord' },
    { pattern = 'Demon', race = 'Demon' },
    { pattern = 'Tonberry', race = 'Tonberry' },
};

-- Named creatures without their family in the displayed name need an explicit alias.
local beast_name_aliases = { ['Bonze Marberry'] = 'Tonberry' };

-- Check if entity name matches a beastman
local function get_beastman_race(name)
    if (not name or name == '') then return nil; end

    -- Exclude pet names (contain "'s" like "Goblin's Bee")
    if (string.find(name, "'s") or string.find(name, " s")) then
        return nil;
    end

    local actor = name:gsub('^[Tt]he%s+', ''):gsub('%s+$', '');
    if beast_name_aliases[actor] then return beast_name_aliases[actor]; end

    for _, bm in ipairs(beastman_patterns) do
        if (string.find(name, bm.pattern)) then
            return bm.race;
        end
    end
    return nil;
end

-- Entity index for a server ID. Monsters and NPCs keep their index in the low
-- 12 bits of the ID; the entity list confirms it. nil when not in range.
local function index_of(id)
    if not id or id <= 0 then return nil; end
    local entity = AshitaCore:GetMemoryManager():GetEntity();
    local index = bit.band(id, 0x0FFF);
    if index > 0 and entity:GetServerId(index) == id then return index; end
    return nil;
end

-- Race of the actor or target in a packet: by ID, then by English name.
local function race_of(id)
    local race = race_by_id(id or 0);
    if race then return race; end
    local index = index_of(id);
    if index then return get_beastman_race(AshitaCore:GetMemoryManager():GetEntity():GetName(index)); end
    return nil;
end

-- Check if player/party is engaged with any beastman of a specific race
local function is_engaged_with_race(race_name)
    for entity_idx, stored_race in pairs(engaged_mobs) do
        if (stored_race == race_name) then
            return true;
        end
    end
    return false;
end

-- 3. Define Sound Data (Pre-filled to 10 slots)
local beast_data = {
    ['Orc'] = {
        ['skills'] = {
            ['Battle Dance']    = 'orc_battledance.wav',
            ['Shoulder Attack'] = 'orc_shoulder.wav',
            ['Howl']            = 'orc_howl.wav',
            ['Slam Dunk']       = 'orc_slamdunk.wav',
            ['Arm Block']        = 'orc_armblock.wav',
            ['Aerial Wheel']    = 'orc_aerialwheel.wav',
        },
        ['aggro']  = { 'orc_aggro1.wav', 'orc_aggro2.wav', 'orc_aggro3.wav', 'orc_aggro4.wav', 'orc_aggro5.wav', 'orc_aggro6.wav', 'orc_aggro7.wav', 'orc_aggro8.wav', 'orc_aggro9.wav' },
        ['attack'] = { 'orc_attack1.wav', 'orc_attack2.wav', 'orc_attack3.wav', 'orc_attack4.wav', 'orc_attack5.wav', 'orc_attack6.wav', 'orc_attack7.wav', 'orc_attack8.wav', 'orc_attack9.wav', 'orc_attack10.wav' },
        ['ouch']   = { 'orc_ouch1.wav', 'orc_ouch2.wav', 'orc_ouch3.wav', 'orc_ouch4.wav', 'orc_ouch5.wav', 'orc_ouch6.wav', 'orc_ouch7.wav', 'orc_ouch8.wav', 'orc_ouch9.wav', 'orc_ouch10.wav' },
        ['death']  = { 'orc_death1.wav', 'orc_death2.wav', 'orc_death3.wav', 'orc_death4.wav', 'orc_death5.wav', 'orc_death6.wav', 'orc_death7.wav', 'orc_death8.wav', 'orc_death9.wav', 'orc_death10.wav' },
    },
    ['Quadav'] = {
        ['skills'] = {
            ['Shell Bash']       = 'quadav_shellbash.wav',
            ['Head Butt']        = 'quadav_headbutt.wav',
            ['Howl']             = 'quadav_howl.wav',
            ['Shell Guard']      = 'quadav_shellguard.wav',
            ['Ore Toss']         = 'quadav_oretoss.wav',
        },
        ['aggro']  = { 'quadav_aggro1.wav', 'quadav_aggro2.wav', 'quadav_aggro3.wav', 'quadav_aggro4.wav', 'quadav_aggro5.wav', 'quadav_aggro6.wav', 'quadav_aggro7.wav', 'quadav_aggro8.wav', 'quadav_aggro9.wav' },
        ['attack'] = { 'quadav_attack1.wav', 'quadav_attack2.wav', 'quadav_attack3.wav', 'quadav_attack4.wav', 'quadav_attack5.wav', 'quadav_attack6.wav', 'quadav_attack7.wav', 'quadav_attack8.wav', 'quadav_attack9.wav', 'quadav_attack10.wav' },
        ['ouch']   = { 'quadav_ouch1.wav', 'quadav_ouch2.wav', 'quadav_ouch3.wav', 'quadav_ouch4.wav', 'quadav_ouch5.wav', 'quadav_ouch6.wav', 'quadav_ouch7.wav', 'quadav_ouch8.wav', 'quadav_ouch9.wav', 'quadav_ouch10.wav' },
        ['death']  = { 'quadav_death1.wav', 'quadav_death2.wav', 'quadav_death3.wav', 'quadav_death4.wav', 'quadav_death5.wav', 'quadav_death6.wav', 'quadav_death7.wav', 'quadav_death8.wav', 'quadav_death9.wav', 'quadav_death10.wav' },
    },
['Yagudo'] = {
        ['skills'] = {
            -- TP Moves
            ['Sweep']           = 'yagudo_sweep.wav',
            ['Feather Storm']   = 'yagudo_storm.wav',
            ['Double Kick']     = 'yagudo_doublekick.wav',
            ['Parry']           = 'yagudo_parry.wav',
            ['Howl']            = 'yagudo_howl.wav',

            -- Existing Songs
            ['Foe Requiem']       = 'yagudo_foerequiem.wav',
            ['Foe Requiem II']    = 'yagudo_foerequiem.wav',
            ['Foe Requiem III']   = 'yagudo_foerequiem.wav',
            ['Horde Lullaby']     = 'yagudo_lullaby.wav',
            ['Foe Lullaby']       = 'yagudo_lullaby.wav',
            ['Battlefield Elegy'] = 'yagudo_elegy.wav',
            ['Carnage Elegy']     = 'yagudo_elegy.wav',
            ['Magic Finale']      = 'yagudo_finale.wav',

            -- NEW SPELLS ADDED
            ['Advancing March']   = 'yagudo_foerequiem.wav',
            ['Army\'s Paeon II']  = 'yagudo_foerequiem.wav',
            ['Army\'s Paeon III'] = 'yagudo_foerequiem.wav',
            ['Knight\'s Minne II']= 'yagudo_foerequiem.wav',
            ['Sheepfoe Mambo']    = 'yagudo_foerequiem.wav',
            ['Sword Madrigal']    = 'yagudo_elegy.wav',
            ['Valor Minuet II']   = 'yagudo_elegy.wav',
        },
        ['aggro']  = { 'yagudo_aggro1.wav', 'yagudo_aggro2.wav', 'yagudo_aggro3.wav', 'yagudo_aggro4.wav', 'yagudo_aggro5.wav', 'yagudo_aggro6.wav', 'yagudo_aggro7.wav', 'yagudo_aggro8.wav', 'yagudo_aggro9.wav' },
        ['attack'] = { 'yagudo_attack1.wav', 'yagudo_attack2.wav', 'yagudo_attack3.wav', 'yagudo_attack4.wav', 'yagudo_attack5.wav', 'yagudo_attack6.wav', 'yagudo_attack7.wav', 'yagudo_attack8.wav', 'yagudo_attack9.wav', 'yagudo_attack10.wav' },
        ['ouch']   = { 'yagudo_ouch1.wav', 'yagudo_ouch2.wav', 'yagudo_ouch3.wav', 'yagudo_ouch4.wav', 'yagudo_ouch5.wav', 'yagudo_ouch6.wav', 'yagudo_ouch7.wav', 'yagudo_ouch8.wav', 'yagudo_ouch9.wav', 'yagudo_ouch10.wav' },
        ['death']  = { 'yagudo_death1.wav', 'yagudo_death2.wav', 'yagudo_death3.wav', 'yagudo_death4.wav', 'yagudo_death5.wav', 'yagudo_death6.wav', 'yagudo_death7.wav', 'yagudo_death8.wav', 'yagudo_death9.wav', 'yagudo_death10.wav' },
    },
    ['Goblin'] = {
        ['skills'] = {
            ['Bomb Toss']   = 'goblin_bombtoss.wav',
            ['Goblin Rush'] = 'goblin_rush.wav',
        },
        ['aggro']  = { 'goblin_aggro1.wav', 'goblin_aggro2.wav', 'goblin_aggro3.wav', 'goblin_aggro4.wav', 'goblin_aggro5.wav', 'goblin_aggro6.wav', 'goblin_aggro7.wav', 'goblin_aggro8.wav', 'goblin_aggro9.wav' },
        ['attack'] = { 'goblin_attack1.wav', 'goblin_attack2.wav', 'goblin_attack3.wav', 'goblin_attack4.wav', 'goblin_attack5.wav', 'goblin_attack6.wav', 'goblin_attack7.wav', 'goblin_attack8.wav', 'goblin_attack9.wav', 'goblin_attack10.wav' },
        ['ouch']   = { 'goblin_ouch1.wav', 'goblin_ouch2.wav', 'goblin_ouch3.wav', 'goblin_ouch4.wav', 'goblin_ouch5.wav', 'goblin_ouch6.wav', 'goblin_ouch7.wav', 'goblin_ouch8.wav', 'goblin_ouch9.wav', 'goblin_ouch10.wav' },
        ['death']  = { 'goblin_death1.wav', 'goblin_death2.wav', 'goblin_death3.wav', 'goblin_death4.wav', 'goblin_death5.wav', 'goblin_death6.wav', 'goblin_death7.wav', 'goblin_death8.wav', 'goblin_death9.wav', 'goblin_death10.wav' },
    },
    ['Antican'] = {
        ['skills'] = {
            ['Magnetite Cloud'] = 'antican_magnetitecloud.wav',
            ['Jamming Wave']    = 'antican_jammingwave.wav',
            ['Sand Veil']       = 'antican_sandveil.wav',
            ['Sand Shield']     = 'antican_sandshield.wav',
            ['Shoulder Slam']   =  'antican_shoulderslam.wav',
            ['Sand Trap']       = 'antican_sandtrap.wav',
            ['Spike Ball']      = 'antican_spikeball.wav',
        },
        ['aggro']  = { 'antican_aggro1.wav', 'antican_aggro2.wav', 'antican_aggro3.wav', 'antican_aggro4.wav', 'antican_aggro5.wav', 'antican_aggro6.wav', 'antican_aggro7.wav', 'antican_aggro8.wav', 'antican_aggro9.wav' },
        ['attack'] = { 'antican_attack1.wav', 'antican_attack2.wav', 'antican_attack3.wav', 'antican_attack4.wav', 'antican_attack5.wav', 'antican_attack6.wav', 'antican_attack7.wav', 'antican_attack8.wav', 'antican_attack9.wav', 'antican_attack10.wav' },
        ['ouch']   = { 'antican_ouch1.wav', 'antican_ouch2.wav', 'antican_ouch3.wav', 'antican_ouch4.wav', 'antican_ouch5.wav', 'antican_ouch6.wav', 'antican_ouch7.wav', 'antican_ouch8.wav', 'antican_ouch9.wav', 'antican_ouch10.wav' },
        ['death']  = { 'antican_death1.wav', 'antican_death2.wav', 'antican_death3.wav', 'antican_death4.wav', 'antican_death5.wav', 'antican_death6.wav', 'antican_death7.wav', 'antican_death8.wav', 'antican_death9.wav', 'antican_death10.wav' },
    },
    ['Sahagin'] = {
        ['skills'] = {
            ['Spinning Fin']     = 'sahagin_spinningfin.wav',
            ['Hydro Shot']       = 'sahagin_hydroshot.wav',
            ['Bubble Armor']     = 'sahagin_bubblearmor.wav',
            ['Hydro Ball']       = 'sahagin_hydroball.wav',
            ['Hydroball']        = 'sahagin_hydroball.wav',
            ['Jumping Thrust']   = 'sahagin_jumpingthrust.wav',
                        -- Songs (starts casting)
            ['Foe Requiem']     = 'sahagin_foerequiem.wav',
            ['Foe Requiem II']  = 'sahagin_foerequiem.wav',
            ['Foe Requiem III'] = 'sahagin_foerequiem.wav',
            ['Horde Lullaby']   = 'sahagin_lullaby.wav',
            ['Foe Lullaby']     = 'sahagin_lullaby.wav',
            ['Battlefield Elegy'] = 'sahagin_elegy.wav',
            ['Carnage Elegy']   = 'sahagin_elegy.wav',
            ['Magic Finale']    = 'sahagin_finale.wav',
            ['Advancing March']   = 'sahagin_foerequiem.wav',
            ['Victory March']     = 'sahagin_foerequiem.wav',

            ['Knight\'s Minne']   = 'sahagin_elegy.wav',
            ['Knight\'s Minne II']= 'sahagin_elegy.wav',
            ['Knight\'s Minne III']='sahagin_elegy.wav',
            ['Knight\'s Minne IV']= 'sahagin_elegy.wav',

            ['Valor Minuet']      = 'sahagin_foerequiem.wav',
            ['Valor Minuet II']   = 'sahagin_foerequiem.wav',
            ['Valor Minuet III']  = 'sahagin_foerequiem.wav',
            ['Valor Minuet IV']   = 'sahagin_foerequiem.wav',

            ['Sword Madrigal']    = 'sahagin_foerequiem.wav',
            ['Blade Madrigal']    = 'sahagin_foerequiem.wav',

            ['Sheepfoe Mambo']    = 'sahagin_elegy.wav',
            ['Dragonfoe Mambo']   = 'sahagin_elegy.wav',

            ['Army\'s Paeon']     = 'sahagin_elegy.wav',
            ['Army\'s Paeon II']  = 'sahagin_elegy.wav',
            ['Army\'s Paeon III'] = 'sahagin_elegy.wav',
            ['Army\'s Paeon IV']  = 'sahagin_elegy.wav',
            ['Army\'s Paeon V']   = 'sahagin_elegy.wav',

            ['Mage\'s Ballad']    = 'sahagin_elegy.wav',
            ['Mage\'s Ballad II'] = 'sahagin_elegy.wav',
            ['Mage\'s Ballad III']= 'sahagin_elegy.wav',
        },
        ['aggro']  = { 'sahagin_aggro1.wav', 'sahagin_aggro2.wav', 'sahagin_aggro3.wav', 'sahagin_aggro4.wav', 'sahagin_aggro5.wav', 'sahagin_aggro6.wav', 'sahagin_aggro7.wav', 'sahagin_aggro8.wav', 'sahagin_aggro9.wav' },
        ['attack'] = { 'sahagin_attack1.wav', 'sahagin_attack2.wav', 'sahagin_attack3.wav', 'sahagin_attack4.wav', 'sahagin_attack5.wav', 'sahagin_attack6.wav', 'sahagin_attack7.wav', 'sahagin_attack8.wav', 'sahagin_attack9.wav', 'sahagin_attack10.wav' },
        ['ouch']   = { 'sahagin_ouch1.wav', 'sahagin_ouch2.wav', 'sahagin_ouch3.wav', 'sahagin_ouch4.wav', 'sahagin_ouch5.wav', 'sahagin_ouch6.wav', 'sahagin_ouch7.wav', 'sahagin_ouch8.wav', 'sahagin_ouch9.wav', 'sahagin_ouch10.wav' },
        ['death']  = { 'sahagin_death1.wav', 'sahagin_death2.wav', 'sahagin_death3.wav', 'sahagin_death4.wav', 'sahagin_death5.wav', 'sahagin_death6.wav', 'sahagin_death7.wav', 'sahagin_death8.wav', 'sahagin_death9.wav', 'sahagin_death10.wav' },
    },
    ['Demon'] = {
        ['skills'] = {
            ['Demonic Howl']    = 'demon_demonichowl.wav',
            ['Hecatomb Wave']   = 'demon_hecatombwave.wav',
            ['Soul Drain']      = 'demon_souldrain.wav',
            ['Condemnation']    = 'demon_condemnation.wav',
            ['Hellborn Yawp']   = 'demon_hellbornyawp.wav',
            ['Quadrastrike']    = 'demon_quadrastrike.wav',
        },
        ['aggro']  = { 'demon_aggro1.wav', 'demon_aggro2.wav', 'demon_aggro3.wav', 'demon_aggro4.wav', 'demon_aggro5.wav', 'demon_aggro6.wav', 'demon_aggro7.wav', 'demon_aggro8.wav', 'demon_aggro9.wav' },
        ['attack'] = { 'demon_attack1.wav', 'demon_attack2.wav', 'demon_attack3.wav', 'demon_attack4.wav', 'demon_attack5.wav', 'demon_attack6.wav', 'demon_attack7.wav', 'demon_attack8.wav', 'demon_attack9.wav', 'demon_attack10.wav' },
        ['ouch']   = { 'demon_ouch1.wav', 'demon_ouch2.wav', 'demon_ouch3.wav', 'demon_ouch4.wav', 'demon_ouch5.wav', 'demon_ouch6.wav', 'demon_ouch7.wav', 'demon_ouch8.wav', 'demon_ouch9.wav', 'demon_ouch10.wav' },
        ['death']  = { 'demon_death1.wav', 'demon_death2.wav', 'demon_death3.wav', 'demon_death4.wav', 'demon_death5.wav', 'demon_death6.wav', 'demon_death7.wav', 'demon_death8.wav', 'demon_death9.wav', 'demon_death10.wav' },
    },
    ['Tonberry'] = {
        ['skills'] = {
            ['Words of Bane'] = 'tonberry_words_of_bane.mp3',
            ['Ritual Bind'] = 'tonberry_ritual_bind.mp3',
            ['Sigh'] = 'tonberry_sigh.wav',
            ['Light of Penance'] = 'tonberry_light_of_penance.mp3',
            ['Lateral Slash'] = 'tonberry_lateralslash.wav',
            ['Vertical Slash'] = 'tonberry_verticalslash.wav',
            ['Throat Stab'] = 'tonberry_throatstab.wav',
            ['Everyone\'s Grudge'] = 'tonberry_everyones_grudge.mp3',
            ['Everyone\'s Rancor'] = 'tonberry_everyones_rancor.wav',
        },
        ['aggro'] = { 'tonberry_aggro1.wav', 'tonberry_aggro2.wav', 'tonberry_aggro3.wav', 'tonberry_aggro4.wav', 'tonberry_aggro5.wav', 'tonberry_aggro6.wav', 'tonberry_aggro7.wav', 'tonberry_aggro8.wav', 'tonberry_aggro9.wav', 'tonberry_aggro10.wav' },
        ['attack'] = { 'tonberry_attack1.wav', 'tonberry_attack2.wav', 'tonberry_attack3.wav', 'tonberry_attack4.wav', 'tonberry_attack5.wav', 'tonberry_attack6.wav', 'tonberry_attack7.wav', 'tonberry_attack8.wav', 'tonberry_attack9.wav', 'tonberry_attack10.wav' },
        ['ouch'] = { 'tonberry_ouch1.wav', 'tonberry_ouch2.wav', 'tonberry_ouch3.wav', 'tonberry_ouch4.wav', 'tonberry_ouch5.wav', 'tonberry_ouch6.wav', 'tonberry_ouch7.wav', 'tonberry_ouch8.wav', 'tonberry_ouch9.wav', 'tonberry_ouch10.wav' },
        ['death'] = { 'tonberry_death1.wav', 'tonberry_death2.wav', 'tonberry_death3.wav', 'tonberry_death4.wav', 'tonberry_death5.wav', 'tonberry_death6.wav', 'tonberry_death7.wav', 'tonberry_death8.wav', 'tonberry_death9.wav', 'tonberry_death10.wav' },
    },
    ['Shadow Lord'] = {
        ['skills'] = {
            ['Giga Slash']      = 'shadow_gigaslash.wav',
            ['Kick Back']       = 'shadow_kickback.wav',
            ['Umbra Smash']     = 'shadow_umbrasmash.wav',
            ['Dark Nova']       = 'shadow_darknova.wav',
            ['Implosion']       = { 'shadow_implosion1.wav', 'shadow_implosion2.wav', 'shadow_implosion3.wav', 'shadow_implosion4.wav' },
            -- Spells
            ['Drain']           = 'shadow_drain.wav',
            ['Aspir']           = 'shadow_aspir.wav',
            ['Blind']           = 'shadow_blind.wav',
            ['Blizzaga']        = 'shadow_blizzaga.wav',
            ['Thundaga']      = 'shadow_thundaga.wav',
            ['Firaga']          = 'shadow_firaga.wav',
            ['Waterga']         = 'shadow_waterga.wav',
            ['Aeroga']          = 'shadow_aeroga.wav',
            ['Stonega']         = 'shadow_stonega.wav',
            ['Ice Spikes']      = 'shadow_icespikes.wav',
            ['Burn']               = 'shadow_burn.wav',
            ['Rasp']               = 'shadow_rasp.wav',
            ['Choke']              = 'shadow_choke.wav',
            ['Frost']              = 'shadow_frost.wav',
            ['Freeze']             = 'shadow_freeze.wav',
            ['Shock']              = 'shadow_shock.wav',
            ['Drown']              = 'shadow_drown.wav',
        },
        ['aggro']  = { 'shadow_aggro1.wav', 'shadow_aggro2.wav', 'shadow_aggro3.wav', 'shadow_aggro4.wav', 'shadow_aggro5.wav', 'shadow_aggro6.wav', 'shadow_aggro7.wav', 'shadow_aggro8.wav', 'shadow_aggro9.wav' },
        ['attack'] = { 'shadow_attack1.wav', 'shadow_attack2.wav', 'shadow_attack3.wav', 'shadow_attack4.wav', 'shadow_attack5.wav', 'shadow_attack6.wav', 'shadow_attack7.wav', 'shadow_attack8.wav', 'shadow_attack9.wav', 'shadow_attack10.wav' },
        ['ouch']   = { 'shadow_ouch1.wav', 'shadow_ouch2.wav', 'shadow_ouch3.wav', 'shadow_ouch4.wav', 'shadow_ouch5.wav', 'shadow_ouch6.wav', 'shadow_ouch7.wav', 'shadow_ouch8.wav', 'shadow_ouch9.wav', 'shadow_ouch10.wav' },
        ['death']  = { 'shadow_death1.wav', 'shadow_death2.wav', 'shadow_death3.wav', 'shadow_death4.wav', 'shadow_death5.wav', 'shadow_death6.wav', 'shadow_death7.wav', 'shadow_death8.wav', 'shadow_death9.wav', 'shadow_death10.wav' },
    },
};

-- Folder mapping: race key -> subfolder name inside sounds/
local race_sound_folders = {
    ['Orc']         = 'Orc',
    ['Quadav']      = 'Quadav',
    ['Yagudo']      = 'Yagudo',
    ['Goblin']      = 'Goblin',
    ['Antican']     = 'Antican',
    ['Sahagin']     = 'Sahagin',
    ['Demon']       = 'Demon',
    ['Shadow Lord'] = 'Shadowlord',
    ['Tonberry']    = 'Tonberry',
};

-- Folder classification keeps every playback path, including auditions, gated.
local function GetVoiceRace(filename)
    local folder = filename:lower():gsub('\\', '/'):match('^([^/]+)/');
    if folder == 'monster' then return 'Monster'; end
    for race, sound_folder in pairs(race_sound_folders) do
        if sound_folder:lower() == folder then return race; end
    end
    return nil;
end

local function IsVoiceRaceAllowed(filename, actor_race)
    local race = GetVoiceRace(filename);
    if race == 'Monster' and actor_race == 'Tonberry' and not beast_config.tonberry_tp_enabled[1] then return false; end
    return bv_race_allowed(race) and bv_race_allowed(actor_race);
end

-- Reuse a recorded spell family across tiers, while retaining exact overrides.
local shadow_spell_families = {
    ['Drain'] = true, ['Aspir'] = true, ['Blind'] = true,
    ['Blizzaga'] = true, ['Thundaga'] = true, ['Firaga'] = true,
    ['Waterga'] = true, ['Aeroga'] = true, ['Stonega'] = true, ['Ice Spikes'] = true,
    ['Burn'] = true, ['Rasp'] = true, ['Choke'] = true, ['Frost'] = true,
    ['Freeze'] = true, ['Shock'] = true, ['Drown'] = true,
};
local spell_tiers = { I=true, II=true, III=true, IV=true, V=true, VI=true, VII=true, VIII=true, IX=true, X=true };

local function lookup_beast_skill(race_key, action_name)
    local data = beast_data[race_key];
    local skills = data and data.skills;
    if not skills or not action_name then return nil; end
    if skills[action_name] then return skills[action_name]; end
    if race_key ~= 'Shadow Lord' then return nil; end
    local base, tier = action_name:match('^(.-)%s+([IVX]+)$');
    if base and spell_tiers[tier] and shadow_spell_families[base] then
        return skills[base];
    end
    return nil;
end

-- === SMART RANDOMIZER v2 (History Buffer - Blocks last N sounds, not just last 1) ===
local HISTORY_SIZE = 6;  -- Won't repeat any of the last 6 sounds played per category
local sound_history = {}; -- { ["Orc_aggro"] = {2, 1, 3}, ["Goblin_attack"] = {5, 2, 8, 1}, ... }

-- Check if index is in recent history
local function is_in_history(key, idx)
    local history = sound_history[key];
    if not history then return false; end
    for _, v in ipairs(history) do
        if v == idx then return true; end
    end
    return false;
end

-- Add to history (circular buffer - oldest gets pushed out)
local function add_to_history(key, idx)
    if not sound_history[key] then sound_history[key] = {}; end
    table.insert(sound_history[key], idx);
    while #sound_history[key] > HISTORY_SIZE do
        table.remove(sound_history[key], 1);
    end
end

-- === CONTAINER FORMAT (extension-agnostic, PartyVoice protocol) ===
-- BeastVoice packs may ship as .wav OR .mp3. The data tables name files with a
-- .wav suffix for historical reasons, so these helpers treat every declared
-- name as a STEM and probe SOUND_EXTS. A fully .mp3-converted pack plays with
-- no data-table changes. .wav is probed first so a mixed pack keeps .wav
-- authoritative. Both formats are opened through the same MCI 'mpegvideo'
-- device in play_sound(), so this list is the ONLY extension policy here.
local SOUND_EXTS = { '.wav', '.mp3' };

-- Strip a trailing audio extension to get the file stem.
local function bv_stem(name)
    return (name:gsub('%.%w+$', ''));
end

-- Resolve a folder + declared name (may carry an extension) to the first
-- existing container path relative to the sounds dir ("Folder\\stem.ext"), or
-- nil when no supported container exists on disk.
local function bv_probe(folder, name)
    local stem = bv_stem(name);
    local root = bv_sounds_dir();
    for _, ext in ipairs(SOUND_EXTS) do
        local path = string.format('%s%s\\%s%s', root, folder, stem, ext);
        local f = io.open(path, "r");
        if f then
            io.close(f);
            return folder .. '\\' .. stem .. ext;
        end
    end
    return nil;
end

local function get_next_sound(race, action)
    local list = beast_data[race][action];
    if (not list) then return nil; end

    local folder = race_sound_folders[race] or race;

    -- Map each DECLARED entry index to an actually-existing container path.
    -- Missing variants are skipped silently (nil), never played.
    local existing = {};          -- [declared_index] = "Folder\\stem.ext"
    for i = 1, #list do
        local resolved = bv_probe(folder, list[i]);
        if resolved then existing[i] = resolved; end
    end

    -- Auto-discover extra numbered variants on disk beyond the declared list
    -- (e.g. goblin_attack11.wav when the list stops at attack10). Treats the
    -- declared names as one numbered family and probes <prefix><k> up to 20.
    local last_decl = list[#list];
    if (type(last_decl) == 'string') then
        local prefix = last_decl:match('^(.-)%d+%.%w+$');
        if (prefix and #list < 20) then
            for k = #list + 1, 20 do
                if (not existing[k]) then
                    local resolved = bv_probe(folder, prefix .. k .. '.wav');
                    if resolved then existing[k] = resolved; end
                end
            end
        end
    end

    -- Existing indices as an array (random-pick pool)
    local existing_indices = {};
    for i in pairs(existing) do table.insert(existing_indices, i); end

    -- If no files exist, return nil
    if #existing_indices == 0 then return nil; end

    -- If there's only 1 option, we have to play it
    if #existing_indices == 1 then return existing[existing_indices[1]]; end

    -- History key for this race + action combo
    local key = race .. "_" .. action;

    -- Build list of available picks (exist AND not in recent history)
    local valid_indices = {};
    for _, idx in ipairs(existing_indices) do
        if not is_in_history(key, idx) then
            table.insert(valid_indices, idx);
        end
    end

    -- If history blocked everything, partial reset: keep most recent entry
    -- so the just-played file can't immediately repeat after reset
    if #valid_indices == 0 then
        local last_played = sound_history[key] and sound_history[key][#sound_history[key]];
        sound_history[key] = last_played and { last_played } or {};
        valid_indices = {};
        for _, idx in ipairs(existing_indices) do
            if not is_in_history(key, idx) then
                table.insert(valid_indices, idx);
            end
        end
        -- Only 1 file total — no choice
        if #valid_indices == 0 then
            valid_indices = existing_indices;
        end
    end

    -- Pick randomly from available (existing, non-recent) indices
    local pick_idx = valid_indices[math.random(1, #valid_indices)];

    -- Add to history
    add_to_history(key, pick_idx);

    return existing[pick_idx];
end

-- Implosion follows its numbered recordings in order, then repeats from 1.
local implosion_cycle = {};

local function resolve_implosion_sound(skill_entry, race_key)
    local folder = race_sound_folders[race_key] or race_key;
    if #implosion_cycle == 0 then
        for _, filename in ipairs(skill_entry) do
            local resolved = bv_probe(folder, filename);
            if resolved then table.insert(implosion_cycle, resolved); end
        end
    end
    return table.remove(implosion_cycle, 1);
end

-- Resolve skill sound: handles both single file (string) and variant arrays (table)
-- For arrays, uses history-based no-repeat selection from existing files only.
-- Files declared in the data table that don't exist on disk are skipped, so a
-- table claiming 4 variants when only 3 exist plays correctly instead of
-- silently picking the missing index ~25% of the time. .wav/.mp3 agnostic.
local function resolve_skill_sound(skill_entry, race_key, action_name)
    if race_key == 'Shadow Lord' and action_name == 'Implosion' and type(skill_entry) == 'table' then
        return resolve_implosion_sound(skill_entry, race_key);
    end
    local folder = race_sound_folders[race_key] or race_key;

    if type(skill_entry) == 'string' then
        return bv_probe(folder, skill_entry);
    end
    if type(skill_entry) == 'table' then
        -- Filter to indices whose file actually exists on disk
        local existing = {};
        for i = 1, #skill_entry do
            if bv_probe(folder, skill_entry[i]) then
                table.insert(existing, i);
            end
        end
        if #existing == 0 then return nil; end
        if #existing == 1 then return bv_probe(folder, skill_entry[existing[1]]); end

        local key = race_key .. "_skill_" .. action_name;
        local valid = {};
        for _, idx in ipairs(existing) do
            if not is_in_history(key, idx) then
                table.insert(valid, idx);
            end
        end
        if #valid == 0 then
            -- History blocked everything; partial reset, keep most recent
            local last_played = sound_history[key] and sound_history[key][#sound_history[key]];
            sound_history[key] = last_played and { last_played } or {};
            valid = {};
            for _, idx in ipairs(existing) do
                if not is_in_history(key, idx) then
                    table.insert(valid, idx);
                end
            end
            if #valid == 0 then
                valid = existing;
            end
        end
        local pick = valid[math.random(1, #valid)];
        add_to_history(key, pick);
        return bv_probe(folder, skill_entry[pick]);
    end
    return nil;
end



-- Resolve a generic Monster\monster_<ability>[N] variant by scanning for numbered
-- files on disk (1..20). Falls back to legacy un-numbered monster_<ability>.wav if
-- no numbered variants are present. Uses the same history-buffer no-repeat logic as
-- get_next_sound so the same line doesn't fire twice in a row. .wav/.mp3 agnostic.
-- Returns the path-relative filename (e.g. "Monster\\monster_impalement1.wav") or nil.
local function resolve_monster_variant(clean_ability)
    if (not clean_ability or clean_ability == "") then return nil; end

    local folder = "Monster";
    local max_count = 20;

    -- Scan for numbered variants: monster_<ability>1..monster_<ability>20 (.wav/.mp3)
    local existing = {};
    for i = 1, max_count do
        local resolved = bv_probe(folder, string.format('monster_%s%d', clean_ability, i));
        if resolved then
            table.insert(existing, resolved);
        end
    end

    -- No numbered variants — try legacy un-numbered file (either container)
    if (#existing == 0) then
        return bv_probe(folder, string.format('monster_%s', clean_ability));
    end

    -- Only one variant — play it
    if (#existing == 1) then
        return existing[1];
    end

    -- History-buffer pick (reuses the existing sound_history table)
    local key = "Monster_" .. clean_ability;
    local valid = {};
    for i = 1, #existing do
        if not is_in_history(key, i) then
            table.insert(valid, i);
        end
    end

    if (#valid == 0) then
        -- History blocked everything; partial reset keeping most recent
        local last_played = sound_history[key] and sound_history[key][#sound_history[key]];
        sound_history[key] = last_played and { last_played } or {};
        for i = 1, #existing do
            if not is_in_history(key, i) then
                table.insert(valid, i);
            end
        end
        if (#valid == 0) then
            valid = {};
            for i = 1, #existing do table.insert(valid, i); end
        end
    end

    local pick = valid[math.random(1, #valid)];
    add_to_history(key, pick);
    return existing[pick];
end


-- 5. MIXER ENGINE
local function play_sound_unmanaged(filename, debug_mode, duck_duration, actor_race)
    if (filename == nil) then return; end
    if not IsVoiceRaceAllowed(filename, actor_race) then return false; end
    if (not bt_settings.enabled) then return; end
    local path = bv_sounds_dir() .. filename;

    -- Check if file exists BEFORE attempting to play
    local f = io.open(path, "r");
    if f == nil then
        if (debug_mode) then
            print(chat.header('BeastVoice'):append(chat.error('MISSING: ' .. filename)));
        end
        return;  -- Exit early - don't play, don't duck
    end
    io.close(f);

    if (debug_mode) then
        print(chat.header('BeastVoice'):append(chat.message('Playing: ' .. filename .. ' (Slot ' .. sound_pool_index .. ')')));
    end

    local alias = "beast_sfx_" .. sound_pool_index;
    winmm.mciSendStringA("close " .. alias, nil, 0, nil);
    local open_cmd = string.format('open "%s" type mpegvideo alias %s', path, alias);
    local open_result = winmm.mciSendStringA(open_cmd, nil, 0, nil);

    -- If MCI open failed (unsupported/corrupt container, codec missing), bail
    -- without spamming volume/play on a dead alias or ducking ZoneMusic.
    if open_result ~= 0 then
        if (debug_mode) then
            print(chat.header('BeastVoice'):append(chat.error('MCI open failed: ' .. tostring(open_result) .. ' ' .. path)));
        end
        return;
    end

    -- Set volume (0-1000, where 1000 = 100%)
    local volume = bt_settings.volume or 500;
    local volume_cmd = string.format('setaudio %s volume to %d', alias, volume);
    winmm.mciSendStringA(volume_cmd, nil, 0, nil);

    -- A clip that does not start must not duck ZoneMusic.
    local play_result = winmm.mciSendStringA("play " .. alias, nil, 0, nil);
    if play_result ~= 0 then
        winmm.mciSendStringA("close " .. alias, nil, 0, nil);
        if (debug_mode) then
            print(chat.header('BeastVoice'):append(chat.error('MCI play failed: ' .. tostring(play_result) .. ' ' .. path)));
        end
        return;
    end

    -- Signal ZoneMusic to duck with appropriate duration
    signal_duck(duck_duration or DUCK_COMBAT);

    sound_pool_races[sound_pool_index] = { race=GetVoiceRace(filename), actor_race=actor_race };
    sound_pool_index = sound_pool_index + 1;
    if (sound_pool_index > MAX_POLYPHONY) then sound_pool_index = 1; end
end

-- Shadow Lord speaks on one channel. Completion status, rather than a fixed
-- duration guess, keeps long recordings from overlapping the next line.
local shadow_voice_alias = 'beast_shadow_voice';
local shadow_voice_active = nil;
local shadow_voice_pending = {};
local shadow_voice_ready_at = 0;
local shadow_combat_ready_at = 0;
local shadow_voice_last_poll = -math.huge;

local function ClearShadowVoiceQueue()
    winmm.mciSendStringA('close ' .. shadow_voice_alias, nil, 0, nil);
    shadow_voice_active = nil;
    shadow_voice_pending = {};
    shadow_voice_ready_at = 0;
    shadow_combat_ready_at = 0;
end

-- Exclusive TP vocals reuse BeastVoice's MCI player and own exactly one alias.
-- The installed Lua event API has no MCI completion notification. Schedule a
-- one-shot check from measured media length, then verify mode/position; incoming
-- voice requests also reconcile early stops. No render-loop polling is added.
local tonberry_voice_alias = 'beast_tonberry_tp';
local tonberry_exclusive = nil;

local function ClearTonberryExclusive()
    tonberry_exclusive = nil;
    winmm.mciSendStringA('close ' .. tonberry_voice_alias, nil, 0, nil);
end

local function ReadTonberryStatus(field)
    local buffer = ffi.new('char[64]');
    local result = winmm.mciSendStringA('status ' .. tonberry_voice_alias .. ' ' .. field, buffer, 64, nil);
    if result ~= 0 then return nil; end
    return ffi.string(buffer);
end

local function IsTonberryExclusiveActive()
    if not tonberry_exclusive then return false; end
    local mode = ReadTonberryStatus('mode');
    if mode == 'playing' or mode == 'seeking' then return true; end
    -- Failed, stopped, closed or paused playback cannot hold a stale lock.
    ClearTonberryExclusive();
    return false;
end

local function IsTonberryTPVocal(filename)
    local normalized = filename:lower():gsub('\\', '/');
    local stem = normalized:match('^tonberry/(.+)$');
    if not stem then return false; end
    stem = bv_stem(stem);
    -- This skill table is Tonberry's configured TP category, including variants.
    for _, entry in pairs(beast_data.Tonberry.skills) do
        local variants = type(entry) == 'table' and entry or { entry };
        for _, candidate in ipairs(variants) do
            if bv_stem(candidate):lower() == stem then return true; end
        end
    end
    return false;
end

local CheckTonberryCompletion;
local function ScheduleTonberryCompletion(state, remaining_ms)
    local ok = pcall(function()
        ashita.tasks.once(math.max(remaining_ms / 1000, 0.05), function()
            if tonberry_exclusive == state then CheckTonberryCompletion(state); end
        end);
    end);
    if not ok then ClearTonberryExclusive(); end
    return ok;
end

CheckTonberryCompletion = function(state)
    if tonberry_exclusive ~= state or not IsTonberryExclusiveActive() then return; end
    local position = tonumber(ReadTonberryStatus('position'));
    if not position or position < 0 then ClearTonberryExclusive(); return; end
    if position >= state.length_ms then
        -- Give the driver one final boundary check without assuming animation time.
        if state.checked_end then ClearTonberryExclusive(); return; end
        state.checked_end = true;
        ScheduleTonberryCompletion(state, 50);
        return;
    end
    if position <= state.last_position then
        -- A device with no forward progress must not permanently lock all voices.
        ClearTonberryExclusive();
        return;
    end
    state.last_position = position;
    ScheduleTonberryCompletion(state, state.length_ms - position);
end;

local function StartTonberryExclusive(filename, debug_mode)
    if not beast_config.tonberry_tp_enabled[1] then return false; end
    if not bv_race_allowed('Tonberry') then return false; end
    if IsTonberryExclusiveActive() then return false; end
    if not bv_category_allowed('skills') then return false; end
    if not ashita.tasks or type(ashita.tasks.once) ~= 'function' then return false; end
    local path = bv_sounds_dir() .. filename;
    local file = io.open(path, 'rb');
    if not file then return false; end
    file:close();
    winmm.mciSendStringA('close ' .. tonberry_voice_alias, nil, 0, nil);
    local result = winmm.mciSendStringA(string.format('open "%s" type mpegvideo alias %s', path, tonberry_voice_alias), nil, 0, nil);
    if result ~= 0 then ClearTonberryExclusive(); return false; end
    result = winmm.mciSendStringA('set ' .. tonberry_voice_alias .. ' time format milliseconds', nil, 0, nil);
    local length = tonumber(ReadTonberryStatus('length'));
    if result ~= 0 or not length or length <= 0 then ClearTonberryExclusive(); return false; end
    result = winmm.mciSendStringA(string.format('setaudio %s volume to %d', tonberry_voice_alias, bt_settings.volume or 500), nil, 0, nil);
    if result ~= 0 then ClearTonberryExclusive(); return false; end
    -- Stop only aliases owned by BeastVoice. Never use a global MCI close/stop.
    ClearShadowVoiceQueue();
    for i = 1, MAX_POLYPHONY do
        winmm.mciSendStringA('close beast_sfx_' .. i, nil, 0, nil);
    end
    result = winmm.mciSendStringA('play ' .. tonberry_voice_alias, nil, 0, nil);
    if result ~= 0 then ClearTonberryExclusive(); return false; end
    local state = { filename=filename, length_ms=length, last_position=-1 };
    tonberry_exclusive = state;
    -- Tonberry exclusivity never signals music ducking or changes native audio.
    if not ScheduleTonberryCompletion(state, length) then return false; end
    if debug_mode then
        print(chat.header('BeastVoice'):append(chat.message('Exclusive Tonberry voice: ' .. filename)));
    end
    return true;
end

local function StartShadowVoice(request)
    if not bv_race_allowed('Shadow Lord') then return false; end
    local path = bv_sounds_dir() .. request.filename;
    local file = io.open(path, 'rb');
    if not file then
        if request.debug_mode then
            print(chat.header('BeastVoice'):append(chat.error('MISSING: ' .. request.filename)));
        end
        return false;
    end
    file:close();
    winmm.mciSendStringA('close ' .. shadow_voice_alias, nil, 0, nil);
    local result = winmm.mciSendStringA(string.format('open "%s" type mpegvideo alias %s', path, shadow_voice_alias), nil, 0, nil);
    if result ~= 0 then
        if request.debug_mode then
            print(chat.header('BeastVoice'):append(chat.error('MCI open failed: ' .. tostring(result) .. ' ' .. request.filename)));
        end
        return false;
    end
    winmm.mciSendStringA(string.format('setaudio %s volume to %d', shadow_voice_alias, bt_settings.volume or 500), nil, 0, nil);
    result = winmm.mciSendStringA('play ' .. shadow_voice_alias, nil, 0, nil);
    if result ~= 0 then
        winmm.mciSendStringA('close ' .. shadow_voice_alias, nil, 0, nil);
        return false;
    end
    shadow_voice_active = request;
    signal_duck(request.duck_duration or DUCK_COMBAT);
    if request.debug_mode then
        print(chat.header('BeastVoice'):append(chat.message('Playing: ' .. request.filename .. ' (Shadow Lord)')));
    end
    return true;
end

local function HandleShadowVoiceQueue()
    if not bv_race_allowed('Shadow Lord') then
        if shadow_voice_active or #shadow_voice_pending > 0 then ClearShadowVoiceQueue(); end
        return;
    end
    if aggro_transition.phase ~= 'active' then return; end
    if tonberry_exclusive then return; end
    if not bt_settings.enabled then
        if shadow_voice_active or #shadow_voice_pending > 0 then ClearShadowVoiceQueue(); end
        return;
    end
    local now = os.clock();
    if shadow_voice_active then
        if now - shadow_voice_last_poll < 0.1 then return; end
        shadow_voice_last_poll = now;
        local mode = ffi.new('char[32]');
        local result = winmm.mciSendStringA('status ' .. shadow_voice_alias .. ' mode', mode, 32, nil);
        local playing = result == 0 and ffi.string(mode):lower();
        if bv_category_allowed(shadow_voice_active.category)
           and (playing == 'playing' or playing == 'seeking' or playing == 'paused') then
            return;
        end
        winmm.mciSendStringA('close ' .. shadow_voice_alias, nil, 0, nil);
        shadow_voice_active = nil;
        shadow_voice_ready_at = now + 0.2;
        shadow_combat_ready_at = now + 0.75;
    end
    if now < shadow_voice_ready_at then return; end
    while #shadow_voice_pending > 0 do
        local next_index = 1;
        for i = 2, #shadow_voice_pending do
            if shadow_voice_pending[i].priority > shadow_voice_pending[next_index].priority then
                next_index = i;
            end
        end
        local request = table.remove(shadow_voice_pending, next_index);
        if bv_category_allowed(request.category) and StartShadowVoice(request) then return; end
    end
end

local function play_sound(filename, debug_mode, duck_duration, actor_race)
    if not debug_mode and aggro_transition.phase ~= 'active' then return false; end
    if not filename or not bt_settings.enabled then return false; end
    if not IsVoiceRaceAllowed(filename, actor_race) then return false; end
    if IsTonberryExclusiveActive() then return false; end
    if IsTonberryTPVocal(filename) then return StartTonberryExclusive(filename, debug_mode); end
    local normalized = filename:lower():gsub('\\', '/');
    if not normalized:match('^shadowlord/') then
        return play_sound_unmanaged(filename, debug_mode, duck_duration, actor_race);
    end
    local category = 'skills';
    if normalized:match('/shadow_death%d+%.') then category = 'death';
    elseif normalized:match('/shadow_aggro%d+%.') then category = 'aggro';
    elseif normalized:match('/shadow_attack%d+%.') then category = 'attack';
    elseif normalized:match('/shadow_ouch%d+%.') then category = 'ouch'; end
    if not bv_category_allowed(category) then return false; end
    local priorities = { death=4, aggro=3, skills=2, attack=1, ouch=1 };
    local request = { filename=filename, debug_mode=debug_mode, duck_duration=duck_duration,
                      category=category, priority=priorities[category] };
    local now = os.clock();
    if category == 'death' then
        ClearShadowVoiceQueue();
        return StartShadowVoice(request);
    end
    if request.priority == 1 then
        -- Combat chatter is dropped, never queued behind important dialogue.
        if shadow_voice_active or #shadow_voice_pending > 0
           or now < shadow_voice_ready_at or now < shadow_combat_ready_at then return false; end
        return StartShadowVoice(request);
    end
    if shadow_voice_active and shadow_voice_active.priority == 1 then
        winmm.mciSendStringA('close ' .. shadow_voice_alias, nil, 0, nil);
        shadow_voice_active = nil;
        shadow_voice_ready_at = 0;
    end
    table.insert(shadow_voice_pending, request);
    HandleShadowVoiceQueue();
    return true;
end

ashita.events.register('d3d_present', 'beastvoice_shadow_voice_queue', HandleShadowVoiceQueue);

-- Turning a group off stops only its own channels, not another creature.
StopDisabledRaceVoices = function()
    for index, owner in pairs(sound_pool_races) do
        if not bv_race_allowed(owner.race) or not bv_race_allowed(owner.actor_race)
           or (owner.race == 'Monster' and owner.actor_race == 'Tonberry' and not beast_config.tonberry_tp_enabled[1]) then
            winmm.mciSendStringA('close beast_sfx_' .. index, nil, 0, nil);
            sound_pool_races[index] = nil;
        end
    end
    if not bv_race_allowed('Shadow Lord') and (shadow_voice_active or #shadow_voice_pending > 0) then ClearShadowVoiceQueue(); end
    if (not bv_race_allowed('Tonberry') or not beast_config.tonberry_tp_enabled[1]) and tonberry_exclusive then ClearTonberryExclusive(); end
end;

local function SetVoiceRaceEnabled(race, enabled)
    beast_config.race_enabled[race][1] = enabled;
    bt_settings.race_enabled[race] = enabled;
    StopDisabledRaceVoices();
end

-- Keep stale zone entities and delayed voice requests silent across loading.
local function BeginAggroTransition(phase)
    if phase == 'arriving' then
        shadow_encounter = { identity=nil, aggro_seen=false };
    end
    aggro_transition.phase = phase;
    aggro_transition.identity = nil;
    aggro_transition.stable_since = nil;
    engaged_mobs = {};
    last_aggro_by_race = {};
    ClearShadowVoiceQueue();
    ClearTonberryExclusive();
    for i = 1, MAX_POLYPHONY do
        winmm.mciSendStringA('close beast_sfx_' .. i, nil, 0, nil);
    end
end

local function SuspendAggroUntilReady()
    if aggro_transition.phase == 'active' then BeginAggroTransition('recovering'); end
    aggro_transition.identity = nil;
    aggro_transition.stable_since = nil;
end

-- 6. GUI Rendering
local bv_gui_page = { 0 };  -- 0=General, 1=Voice setup, 2=Rates, 3=Audition

-- Text size. S is the saved setting (1.0 = 100%); every pixel size in the
-- window goes through px() so buttons and panels grow with the text.
local S = 1.0;
-- Localized display names only. Playback and configuration use the original keys.
local names = { labels = {
    ['Advancing March'] = '無敵の進撃マーチ',
    ['Aerial Wheel'] = 'エアリアルホイール',
    ['Aeroga'] = 'エアロガ',
    ['Antican'] = 'アンティカ',
    ['Arm Block'] = 'アームブロック',
    ['Aspir'] = 'アスピル',
    ['Battle Dance'] = 'バトルダンス',
    ['Battlefield Elegy'] = '戦場のエレジー',
    ['Blade Madrigal'] = '剣豪のマドリガル',
    ['Blind'] = 'ブライン',
    ['Blizzaga'] = 'ブリザガ',
    ['Bomb Toss'] = '爆弾投げ',
    ['Bubble Armor'] = 'バブルアーマー',
    ['Burn'] = 'バーン',
    ['Carnage Elegy'] = '修羅のエレジー',
    ['Choke'] = 'チョーク',
    ['Condemnation'] = 'コンデムネーション',
    ['Dark Nova'] = 'ダークノヴァ',
    ['Demon'] = 'デーモン',
    ['Demonic Howl'] = 'デモニックハウル',
    ['Double Kick'] = '飛燕双脚',
    ['Dragonfoe Mambo'] = '闘龍士のマンボ',
    ['Drain'] = 'ドレイン',
    ['Drown'] = 'ドラウン',
    ['Feather Storm'] = '羽根吹雪',
    ['Firaga'] = 'ファイガ',
    ['Foe Lullaby'] = '魔物のララバイ',
    ['Foe Requiem'] = '魔物のレクイエム',
    ['Foe Requiem II'] = '魔物のレクイエムII',
    ['Foe Requiem III'] = '魔物のレクイエムIII',
    ['Freeze'] = 'フリーズ',
    ['Frost'] = 'フロスト',
    ['Giga Slash'] = 'ギガスラッシュ',
    ['Goblin'] = 'ゴブリン',
    ['Goblin Rush'] = 'ゴブリンラッシュ',
    ['Head Butt'] = 'ヘッドバット',
    ['Hecatomb Wave'] = 'ヘカトンウェーブ',
    ['Hellborn Yawp'] = 'ヘルボーンヨープ',
    ['Horde Lullaby'] = '魔物達のララバイ',
    ['Howl'] = '雄叫び',
    ['Hydro Ball'] = 'ハイドロボール',
    ['Hydro Shot'] = 'ハイドロショット',
    ['Hydroball'] = 'ハイドロボール',
    ['Ice Spikes'] = 'アイススパイク',
    ['Implosion'] = 'インプロージョン',
    ['Jamming Wave'] = '妨害音波',
    ['Jumping Thrust'] = 'ジャンプスラスト',
    ['Kick Back'] = '蹴り飛ばし',
    ['Lateral Slash'] = '胴斬り',
    ['Light of Penance'] = '贖罪の光',
    ['Magic Finale'] = '魔法のフィナーレ',
    ['Magnetite Cloud'] = '磁鉄粉',
    ['Monster'] = 'モンスター',
    ['Orc'] = 'オーク',
    ['Ore Toss'] = '鉱石投げ',
    ['Other Monsters'] = 'その他のモンスター',
    ['Parry'] = '受け流し',
    ['Quadav'] = 'クゥダフ',
    ['Quadrastrike'] = 'クアドラストライク',
    ['Rasp'] = 'ラスプ',
    ['Ritual Bind'] = 'リチュアルバインド',
    ['Sahagin'] = 'サハギン',
    ['Sand Shield'] = 'サンドシールド',
    ['Sand Trap'] = '砂の呪縛',
    ['Sand Veil'] = 'サンドヴェール',
    ['Shadow Lord'] = '闇の王',
    ['Sheepfoe Mambo'] = '闘羊士のマンボ',
    ['Shell Bash'] = 'シェルバッシュ',
    ['Shell Guard'] = 'シェルガード',
    ['Shock'] = 'ショック',
    ['Shoulder Attack'] = 'ショルダーアタック',
    ['Shoulder Slam'] = 'ショルダースラム',
    ['Sigh'] = 'ため息',
    ['Slam Dunk'] = 'スラムダンク',
    ['Soul Drain'] = 'ソウルドレイン',
    ['Spike Ball'] = 'スパイクボール',
    ['Spinning Fin'] = 'スピニングフィン',
    ['Stonega'] = 'ストンガ',
    ['Sweep'] = '草払い',
    ['Sword Madrigal'] = '剣闘士のマドリガル',
    ['Throat Stab'] = '急所突き',
    ['Thundaga'] = 'サンダガ',
    ['Tonberry'] = 'トンベリ',
    ['Umbra Smash'] = 'アンブラスマッシュ',
    ['Valor Minuet'] = '猛者のメヌエット',
    ['Valor Minuet II'] = '猛者のメヌエットII',
    ['Valor Minuet III'] = '猛者のメヌエットIII',
    ['Valor Minuet IV'] = '猛者のメヌエットIV',
    ['Vertical Slash'] = '袈裟斬り',
    ['Victory March'] = '栄光の凱旋マーチ',
    ['Waterga'] = 'ウォタガ',
    ['Words of Bane'] = '呪いの言葉',
    ['Yagudo'] = 'ヤグード',
}, modes = { 'auto', 'english', 'japanese' }, titles = { 'Auto', 'English', 'Japanese' } };
function names.mode()
    local v = bt_settings.display_names;
    return v == 'japanese' and 3 or v == 'english' and 2 or 1;
end
function names.wants()
    local mode = names.mode();
    if mode ~= 1 then return mode == 3; end
    if names.auto == nil then
        local ok, zone = pcall(function() return AshitaCore:GetResourceManager():GetString('zones.names', 230); end); if ok and type(zone) == 'string' and zone ~= '' then names.auto = zone:find('[\128-\255]') ~= nil; end
    end
    return names.auto;
end
function names.choose(v)
    v = tostring(v or ''):lower();
    if v == 'jp' or v == 'ja' then v = 'japanese'; elseif v == 'en' then v = 'english'; end
    for _, mode in ipairs(names.modes) do
        if mode == v then
            bt_settings.display_names = mode;
            save_settings();
            return;
        end
    end
    print('Display names: ' .. names.titles[names.mode()] .. ' (names auto | english | japanese)');
end
function names.begin_frame()
    names.active = false;
    if not names.wants() then return; end
    if not names.tried then
        names.tried = true;
        local dir = (os.getenv('WINDIR') or 'C:\\Windows') .. '\\Fonts\\';
        for _, file in ipairs({'YuGothM.ttc','YuGothR.ttc','meiryo.ttc','msgothic.ttc'}) do
            local f = io.open(dir .. file, 'rb');
            if f then
                f:close();
                local ok, font = pcall(imgui.AddFontFromFileTTF, dir .. file, 18);
                if ok and font then names.font = font; return; end
            end
        end
        print('Japanese display names unavailable: could not load Yu Gothic, Meiryo or MS Gothic.');
    elseif names.font then
        imgui.PushFont(names.font);
        names.active = true;
    end
end
function names.finish()
    if names.active then imgui.PopFont(); names.active = false; end
end
function names.label(k)
    return names.active and names.labels[k] or k;
end
function names.selector()
    if imgui.BeginCombo('Display names##voice_names', names.titles[names.mode()]) then
        for i, label in ipairs(names.titles) do
            if imgui.Selectable(label .. '##voice_names_' .. i, names.mode() == i) then names.choose(names.modes[i]); end
        end
        imgui.EndCombo();
    end
end

local function px(n) return n * S; end

-- ImGui scales text per window, and child panels are windows of their own,
-- so this runs on the main window and again inside every child.
local function scale_fonts()
    if imgui.SetWindowFontScale ~= nil then pcall(imgui.SetWindowFontScale, S); end
end

local function bv_select_preset(index)
    beast_config.voice_preset[1] = index;
    bt_settings.voice_preset = index;
    if index == BV_CUSTOM_PRESET then bv_gui_page[1] = 2; end
end

local function bv_help(text)
    imgui.PushStyleColor(ImGuiCol_Text, {0.62, 0.68, 0.76, 1.0});
    imgui.TextWrapped(text);
    imgui.PopStyleColor(1);
end

local function bv_section(label)
    imgui.Spacing();
    imgui.TextColored({0.94, 0.73, 0.43, 1.0}, label);
    imgui.Separator();
end

local function bv_rate_row(label, category)
    local config_ref = beast_config.combat_rates[category];
    local opts = { 'Off - 0%', 'Low - 10%', 'Medium - 30%', 'High - 60%', 'Max - 100%' };
    imgui.SetNextItemWidth(px(150));
    if (imgui.BeginCombo('##bvr_' .. label, opts[config_ref[1] + 1])) then
        for i = 0, 4 do
            if (imgui.Selectable(opts[i+1], i == config_ref[1])) then
                config_ref[1] = i;
                bt_settings.combat_rates[category] = i;
            end
        end
        imgui.EndCombo();
    end
    imgui.SameLine(); imgui.Text(label);
end

ashita.events.register('d3d_present', 'beastvoice_gui', function ()
    if not beast_config.is_open[1] then return; end
    local mode_names = { 'Silent', 'Ambient', 'Combat', 'Full' };
    local mode_help = {
        'All voice categories are silent.',
        'Death lines and enabled generic Monster TP announcements. Generic TP ignores category rates; Silent and Muted still suppress it.',
        'Aggro, death, TP moves and spells. Attack and ouch chatter is silent.',
        'All voice categories are available.',
    };
    local preset_names = { 'Muted', 'Occasional', 'Balanced', 'Spammy', 'Custom' };
    local nav_labels = { 'General', 'Voice Setup', 'Rates', 'Audition', 'Creatures' };
    local categories = {
        { 'Aggro', 'aggro' }, { 'Attack', 'attack' }, { 'Ouch', 'ouch' },
        { 'Death', 'death' }, { 'TP Skills', 'skills' },
    };
    local colors = {
        { ImGuiCol_WindowBg, {0.065, 0.080, 0.105, 0.98} },
        { ImGuiCol_ChildBg, {0.090, 0.110, 0.145, 1.0} },
        { ImGuiCol_Border, {0.23, 0.28, 0.35, 0.75} },
        { ImGuiCol_Text, {0.90, 0.93, 0.97, 1.0} },
        { ImGuiCol_TitleBg, {0.10, 0.12, 0.16, 1.0} },
        { ImGuiCol_TitleBgActive, {0.15, 0.19, 0.24, 1.0} },
        { ImGuiCol_FrameBg, {0.13, 0.17, 0.22, 1.0} },
        { ImGuiCol_FrameBgHovered, {0.19, 0.24, 0.31, 1.0} },
        { ImGuiCol_FrameBgActive, {0.23, 0.29, 0.37, 1.0} },
        { ImGuiCol_Button, {0.17, 0.22, 0.29, 1.0} },
        { ImGuiCol_ButtonHovered, {0.26, 0.33, 0.43, 1.0} },
        { ImGuiCol_ButtonActive, {0.33, 0.39, 0.47, 1.0} },
        { ImGuiCol_Header, {0.25, 0.31, 0.40, 1.0} },
        { ImGuiCol_HeaderHovered, {0.32, 0.39, 0.49, 1.0} },
        { ImGuiCol_HeaderActive, {0.39, 0.45, 0.54, 1.0} },
        { ImGuiCol_CheckMark, {0.94, 0.73, 0.43, 1.0} },
        { ImGuiCol_SliderGrab, {0.79, 0.59, 0.32, 1.0} },
        { ImGuiCol_SliderGrabActive, {0.98, 0.79, 0.48, 1.0} },
    };
    for _, color in ipairs(colors) do imgui.PushStyleColor(color[1], color[2]); end
    S = (bt_settings.ui_scale or 100) / 100;
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, {px(16), px(14)});
    imgui.PushStyleVar(ImGuiStyleVar_WindowRounding, px(7));
    imgui.PushStyleVar(ImGuiStyleVar_ChildRounding, px(5));
    imgui.PushStyleVar(ImGuiStyleVar_FrameRounding, px(4));
    imgui.PushStyleVar(ImGuiStyleVar_FramePadding, {px(9), px(6)});
    imgui.PushStyleVar(ImGuiStyleVar_ItemSpacing, {px(10), px(9)});
    imgui.SetNextWindowSizeConstraints({px(620), px(460)}, {px(1200), px(1000)});
    names.begin_frame();
    imgui.SetNextWindowSize({px(700), px(560)}, ImGuiCond_FirstUseEver);
    if imgui.Begin('BeastVoice', beast_config.is_open, 0) then
        scale_fonts();
        imgui.TextColored({0.94, 0.73, 0.43, 1.0}, 'BEASTVOICE');
        imgui.SameLine();
        imgui.Text('Voice control');
        bv_help('Choose what speaks, how often, and which recordings to audition.');
        imgui.Separator();

        local available_w, available_h = imgui.GetContentRegionAvail();
        local body_h = math.max(px(160), available_h - px(76));
        local nav_w = px(156);
        imgui.BeginChild('##bv_navigation', {nav_w, body_h}, ImGuiChildFlags_Borders);
        scale_fonts();
        local status_color = beast_config.enabled[1] and {0.40, 0.82, 0.63, 1.0} or {0.88, 0.52, 0.43, 1.0};
        imgui.TextColored(status_color, beast_config.enabled[1] and 'ACTIVE' or 'PAUSED');
        bv_help(mode_names[beast_config.voice_mode[1] + 1] .. '\n' .. preset_names[beast_config.voice_preset[1] + 1]);
        imgui.Spacing();
        for i, label in ipairs(nav_labels) do
            local active = bv_gui_page[1] == i - 1;
            if active then
                imgui.PushStyleColor(ImGuiCol_Button, {0.38, 0.29, 0.18, 1.0});
                imgui.PushStyleColor(ImGuiCol_Text, {1.0, 0.82, 0.55, 1.0});
            end
            if imgui.Button(label, {-1, px(34)}) then bv_gui_page[1] = i - 1; end
            if active then imgui.PopStyleColor(2); end
        end
        imgui.Spacing(); imgui.Separator();
        if imgui.Checkbox('Enabled', beast_config.enabled) then bt_settings.enabled = beast_config.enabled[1]; end
        imgui.EndChild();
        imgui.SameLine();

        imgui.BeginChild('##bv_content', {0, body_h}, ImGuiChildFlags_Borders);
        scale_fonts();
        local content_w = imgui.GetContentRegionAvail();
        imgui.PushItemWidth(-1);
        if bv_gui_page[1] == 0 then
            names.selector();
            bv_section('Playback');
            imgui.Text(string.format('Volume - %d%%', beast_config.volume[1]));
            imgui.SetNextItemWidth(-1);
            if imgui.SliderInt('##bvvol', beast_config.volume, 0, 100) then bt_settings.volume = beast_config.volume[1] * 10; end
            bv_help('Adjust voice volume independently of your rate settings.');
            -- Text size: scales the whole window. Saved for this character as
            -- soon as it changes; also /bv textsize.
            bv_section('Text size');
            local pct = bt_settings.ui_scale or 100;
            if imgui.Button('-##bv_text_smaller', {px(40), px(30)}) then set_ui_scale(pct - UI_SCALE_STEP); end
            imgui.SameLine();
            imgui.Text(string.format('%d%%', pct));
            imgui.SameLine();
            if imgui.Button('+##bv_text_larger', {px(40), px(30)}) then set_ui_scale(pct + UI_SCALE_STEP); end
            bv_help(string.format('%d%% to %d%%. Saved for this character. Also /bv textsize.', UI_SCALE_MIN, UI_SCALE_MAX));
            bv_section('Recognition');
            bv_help('BeastVoice reads combat packets, so it works with any chat log addon and in any client language.');
            bv_section('Monster announcements');
            if imgui.Checkbox('Monster TP Moves', beast_config.monster_tp_enabled) then bt_settings.monster_tp_enabled = beast_config.monster_tp_enabled[1]; end
            bv_help('Generic Monster TP announcements also play in Ambient and bypass category rates. Silent, Muted, creature switches and cooldowns still apply.');
        elseif bv_gui_page[1] == 1 then
            bv_section('Voice mode');
            imgui.SetNextItemWidth(-1);
            if imgui.BeginCombo('##bvmode', mode_names[beast_config.voice_mode[1] + 1]) then
                for i = 0, 3 do
                    if imgui.Selectable(mode_names[i+1], beast_config.voice_mode[1] == i) then beast_config.voice_mode[1] = i; bt_settings.voice_mode = i; end
                end
                imgui.EndCombo();
            end
            bv_help(mode_help[beast_config.voice_mode[1] + 1]);
            bv_section('Rate source');
            imgui.SetNextItemWidth(-1);
            if imgui.BeginCombo('##bvpreset', preset_names[beast_config.voice_preset[1] + 1]) then
                for i = 0, 4 do
                    if imgui.Selectable(preset_names[i+1], beast_config.voice_preset[1] == i) then bv_select_preset(i); end
                end
                imgui.EndCombo();
            end
            if beast_config.voice_preset[1] == BV_CUSTOM_PRESET then
                bv_help('Custom uses only your category dropdowns. No preset multiplier is applied.');
                if imgui.Button('Edit Custom Rates', {-1, px(32)}) then bv_gui_page[1] = 2; end
            else
                bv_help('This preset uses its own fixed rates. Your saved custom values do not change them.');
                if imgui.Button('View Preset Rates', {-1, px(32)}) then bv_gui_page[1] = 2; end
            end
        elseif bv_gui_page[1] == 2 then
            local custom = beast_config.voice_preset[1] == BV_CUSTOM_PRESET;
            bv_section(custom and 'Custom rates' or (preset_names[beast_config.voice_preset[1] + 1] .. ' rates'));
            if custom then
                bv_help('Each dropdown is the direct chance for its category. Voice mode and cooldowns still apply.');
                imgui.Spacing();
                for _, category in ipairs(categories) do bv_rate_row(category[1], category[2]); end
            else
                bv_help('Fixed preset values. Custom dropdowns are inactive until you select Custom.');
                imgui.Spacing();
                for _, category in ipairs(categories) do
                    imgui.Text(category[1]); imgui.SameLine(px(160));
                    imgui.TextColored({0.94, 0.73, 0.43, 1.0}, string.format('%d%%', get_combat_rate(category[2])));
                end
                imgui.Spacing();
                if imgui.Button('Use Custom Rates', {-1, px(32)}) then bv_select_preset(BV_CUSTOM_PRESET); end
            end
        elseif bv_gui_page[1] == 3 then
            bv_section('Audition recordings');
            bv_help('Pick a creature, then play a category or a specific move. Missing files are skipped.');
            imgui.SetNextItemWidth(-1);
            if imgui.BeginCombo('##bvtrace', names.label(race_list[beast_config.race_index[1] + 1])) then
                for i = 0, #race_list - 1 do
                    if imgui.Selectable(names.label(race_list[i+1]), beast_config.race_index[1] == i) then beast_config.race_index[1] = i; end
                end
                imgui.EndCombo();
            end
            local current = race_list[beast_config.race_index[1] + 1];
            local data = beast_data[current];
            bv_section(names.label(current) .. ' - Combat');
            local button_w = math.max(px(100), (content_w - px(10)) / 2);
            for i, category in ipairs({ {'Aggro','aggro'}, {'Attack','attack'}, {'Ouch','ouch'}, {'Death','death'} }) do
                if data and data[category[2]] then
                    if imgui.Button(category[1], {button_w, px(32)}) then play_sound(get_next_sound(current, category[2]), true); end
                    if i % 2 == 1 then imgui.SameLine(); end
                end
            end
            if data and data.skills then
                bv_section('Moves and spells');
                local keys = {};
                for key in pairs(data.skills) do table.insert(keys, key); end
                table.sort(keys);
                for _, key in ipairs(keys) do
                    if imgui.Button(names.label(key) .. '##bvsk_' .. key, {-1, px(30)}) then
                        local resolved = resolve_skill_sound(data.skills[key], current, key);
                        if resolved then play_sound(resolved, true); end
                    end
                end
            end
        elseif bv_gui_page[1] == 4 then
            bv_section('Creature voices');
            bv_help("Choose which groups can speak. OFF applies to every voice category and stops that group's current or waiting lines.");
            local button_w = math.max(px(100), (content_w - px(10)) / 2);
            if imgui.Button('All On', {button_w, px(30)}) then
                for _, race in ipairs(voice_race_names) do SetVoiceRaceEnabled(race, true); end
            end
            imgui.SameLine();
            if imgui.Button('All Off', {button_w, px(30)}) then
                for _, race in ipairs(voice_race_names) do SetVoiceRaceEnabled(race, false); end
            end
            imgui.Spacing();
            for _, race in ipairs(voice_race_names) do
                local label = race == 'Monster' and 'Other Monsters' or race;
                local toggle = beast_config.race_enabled[race];
                if imgui.Checkbox(names.label(label) .. '##bvrace_' .. race, toggle) then SetVoiceRaceEnabled(race, toggle[1]); end
                imgui.SameLine();
                imgui.TextColored(toggle[1] and {0.40,0.82,0.63,1.0} or {0.62,0.68,0.76,1.0}, toggle[1] and 'ON' or 'OFF');
                if race == 'Tonberry' then
                    if imgui.Checkbox('Tonberry TP Songs##bv_tonberry_tp', beast_config.tonberry_tp_enabled) then
                        bt_settings.tonberry_tp_enabled = beast_config.tonberry_tp_enabled[1];
                        StopDisabledRaceVoices();
                    end
                    bv_help('TP vocals only. Aggro, attack, ouch and death lines keep their own settings.');
                end
            end
            bv_help('Other Monsters also requires Monster TP Moves under General. Save Settings keeps these choices.');
        end
        imgui.PopItemWidth();
        imgui.EndChild();
        imgui.Spacing();
        if imgui.Button('Save Settings', {px(156), px(32)}) then save_settings(); end
        imgui.SameLine();
        if imgui.Button('Close', {px(90), px(32)}) then beast_config.is_open[1] = false; end
        bv_help('Changes apply immediately. Save keeps them for your next session.');
    end
    imgui.End();
    names.finish();
    imgui.PopStyleVar(6);
    imgui.PopStyleColor(#colors);
end);

-- 7. Slash Command
ashita.events.register('command', 'beast_command', function (e)
    local args = e.command:args();
    if (#args == 0) then return; end

    -- Accept both /beastvoice and /bv
    if (args[1] ~= '/beastvoice' and args[1] ~= '/bv') then return; end
    e.blocked = true;

    local sub = args[2] and string.lower(args[2]) or '';
    if sub == 'names' then names.choose(args[3]); return; end

    -- No sub-command: toggle GUI
    if (sub == '') then
        beast_config.is_open[1] = not beast_config.is_open[1];
        return;
    end

    -- /bv enable | /bv disable
    if (sub == 'enable') then
        bt_settings.enabled = true;
        beast_config.enabled[1] = true;
        print(chat.header('BeastVoice'):append(chat.success('Enabled.')));
        return;
    end
    if (sub == 'disable') then
        bt_settings.enabled = false;
        beast_config.enabled[1] = false;
        print(chat.header('BeastVoice'):append(chat.message('Disabled.')));
        return;
    end

    -- /bv mode: kept so old macros still work. There is no parser to pick.
    if (sub == 'mode') then
        print(chat.header('BeastVoice'):append(chat.message('BeastVoice reads combat packets now, so there is no chat parser to choose.')));
        return;
    end

    -- /bv textsize [80-200 | + | - | reset]
    if (sub == 'textsize') then
        local cur = bt_settings.ui_scale or 100;
        local want = args[3];
        if want == '+' or want == 'up' then
            cur = cur + UI_SCALE_STEP;
        elseif want == '-' or want == 'down' then
            cur = cur - UI_SCALE_STEP;
        elseif want == 'reset' then
            cur = 100;
        elseif tonumber(want) ~= nil then
            cur = tonumber(want);
        end
        local v = set_ui_scale(cur);
        print(chat.header('BeastVoice'):append(chat.message(string.format(
            'Window text size: %d%% (allowed %d-%d)', v, UI_SCALE_MIN, UI_SCALE_MAX))));
        return;
    end

    -- /bv volume [0-100]
    if (sub == 'volume') then
        local val = tonumber(args[3]);
        if (val and val >= 0 and val <= 100) then
            beast_config.volume[1] = val;
            bt_settings.volume = val * 10;
            print(chat.header('BeastVoice'):append(chat.message('Volume set to ' .. val .. '%')));
        else
            print(chat.header('BeastVoice'):append(chat.message('Usage: /bv volume [0-100]')));
        end
        return;
    end

    -- /bv aggro → toggle aggro debug
    if (sub == 'aggro') then
        DEBUG_AGGRO = not DEBUG_AGGRO;
        local status = DEBUG_AGGRO and 'ON' or 'OFF';
        print(chat.header('BeastVoice'):append(chat.message('Aggro debug: ' .. status)));
        return;
    end

    -- /bv info → current state
    if (sub == 'info') then
        local enabled_str = bt_settings.enabled and 'Enabled' or 'Disabled';
        local vol_str     = tostring(beast_config.volume[1]) .. '%';
        local engaged_count = 0;
        for _ in pairs(engaged_mobs) do engaged_count = engaged_count + 1; end
        print(chat.header('BeastVoice'):append(chat.message(
            string.format('[ %s | Vol: %s | Engaged mobs: %d | ID table: %d ranges ]',
                enabled_str, vol_str, engaged_count, #bv_ids.mob_ranges))));
        return;
    end

    -- /bv help or unknown
    print(chat.header('BeastVoice'):append(chat.message('Commands:')));
    print(chat.header('BeastVoice'):append(chat.message('  /bv             → Toggle settings menu')));
    print(chat.header('BeastVoice'):append(chat.message('  /bv enable      → Enable addon')));
    print(chat.header('BeastVoice'):append(chat.message('  /bv disable     → Disable addon')));
    print(chat.header('BeastVoice'):append(chat.message('  /bv textsize n  → Window text size 80-200 (+, -, reset)')));
    print(chat.header('BeastVoice'):append(chat.message('  /bv volume [n]  → Set volume 0-100')));
    print(chat.header('BeastVoice'):append(chat.message('  /bv info        → Show current state')));
    print(chat.header('BeastVoice'):append(chat.message('  /bv aggro       → Toggle aggro debug mode')));
    print(chat.header('BeastVoice'):append(chat.message('  /bv help        → This list')));
end);

-- 8. AGGRO DETECTION via Entity Scanning
-- Scans nearby entities for beastmen in combat targeting the player or party
ashita.events.register('d3d_present', 'beastvoice_aggro_scan', function()
    if (not bt_settings.enabled) then return; end
    if aggro_transition.phase == 'departing' then return; end

    -- Throttle checks
    local now = os.clock();
    if (now - last_check < CHECK_INTERVAL) then return; end
    last_check = now;

    local entity = AshitaCore:GetMemoryManager():GetEntity();
    local party = AshitaCore:GetMemoryManager():GetParty();
    if not entity or not party then SuspendAggroUntilReady(); return; end

    local player_index = party:GetMemberTargetIndex(0);
    local player_id = party:GetMemberServerId(0);
    local player_zone = party:GetMemberZone(0);
    if not player_index or player_index <= 0 or not player_id or player_id <= 0
       or not player_zone or player_zone <= 0
       or entity:GetServerId(player_index) ~= player_id then
        SuspendAggroUntilReady();
        return;
    end
    local player_x = entity:GetLocalPositionX(player_index);
    local player_z = entity:GetLocalPositionZ(player_index);
    if not player_x or not player_z or player_x ~= player_x or player_z ~= player_z
       or math.abs(player_x) == math.huge or math.abs(player_z) == math.huge then
        SuspendAggroUntilReady();
        return;
    end
    local encounter_identity = string.format('%d:%d', player_zone, player_id);
    if shadow_encounter.identity and shadow_encounter.identity ~= encounter_identity then
        shadow_encounter.aggro_seen = false;
    end
    shadow_encounter.identity = encounter_identity;
    local identity = string.format('%d:%d:%d', player_zone, player_id, player_index);
    if aggro_transition.phase == 'active' and aggro_transition.identity
       and aggro_transition.identity ~= identity then
        BeginAggroTransition('recovering');
    end
    local seed_aggro_only = false;
    if aggro_transition.phase ~= 'active' then
        if aggro_transition.identity ~= identity then
            aggro_transition.identity = identity;
            aggro_transition.stable_since = now;
            return;
        end
        if now - aggro_transition.stable_since < AGGRO_ARRIVAL_STABLE_TIME then return; end
        aggro_transition.phase = 'active';
        seed_aggro_only = true;
    end
    aggro_transition.identity = identity;

    -- Build list of valid party member target indices
    local party_indices = {};
    for i = 0, 5 do
        local member_index = party:GetMemberTargetIndex(i);
        if (member_index > 0) then
            party_indices[member_index] = true;
        end
    end

    if (DEBUG_AGGRO) then
        if (math.floor(now) % 5 == 0 and math.floor(now) ~= (last_debug_heartbeat or 0)) then
            last_debug_heartbeat = math.floor(now);
            print(chat.header('BeastVoice'):append(chat.message('Aggro scanner running... Player at ' .. math.floor(player_x) .. ', ' .. math.floor(player_z))));
        end
    end

    -- Scan nearby entities
    for i = 1, 1023 do
        local spawn_flags = entity:GetSpawnFlags(i);

        -- Check if entity exists and is a mob (spawn flag 0x10 = NPC/Mob type)
        if (spawn_flags and bit.band(spawn_flags, 0x10) ~= 0) then
            local status = entity:GetStatus(i);

            -- Status 1 = engaged/fighting
            if (status == 1) then
                -- Check distance to player (aggro range ~ 50 units)
                local mob_x = entity:GetLocalPositionX(i);
                local mob_z = entity:GetLocalPositionZ(i);
                local dx = player_x - mob_x;
                local dz = player_z - mob_z;
                local distance = math.sqrt(dx * dx + dz * dz);

                if distance <= 50 or seed_aggro_only then
                    -- Check if mob is targeting US or a party member
                    local mob_target = entity:GetTargetIndex(i);
                    local is_targeting_party = (mob_target and mob_target > 0 and party_indices[mob_target]);

                    -- Also check claim status - if we claimed it, it's ours
                    -- MUST check claim_id > 0 first! Otherwise 0 == 0 returns true
                    local claim_id = entity:GetClaimStatus(i);
                    local player_server_id = party:GetMemberServerId(0);
                    local is_our_claim = false;
                    local is_someone_elses_claim = false;

                    if (claim_id and claim_id > 0) then
                        -- Check if player claimed it
                        if (player_server_id and claim_id == player_server_id) then
                            is_our_claim = true;
                        else
                            -- Check if any party member claimed it
                            local found_party = false;
                            for pi = 1, 5 do  -- Start at 1, we already checked 0
                                local member_id = party:GetMemberServerId(pi);
                                if (member_id and member_id > 0 and member_id == claim_id) then
                                    is_our_claim = true;
                                    found_party = true;
                                    break;
                                end
                            end
                            -- If claimed but not by us or party, it's someone else's
                            if (not found_party) then
                                is_someone_elses_claim = true;
                            end
                        end
                    end

                    -- AGGRO LOGIC:
                    -- 1. If targeting us or we claimed it = definitely ours
                    -- 2. If UNCLAIMED and very close (< 20 units) = probably just aggro'd us
                    -- 3. If claimed by someone ELSE = not ours, skip
                    local is_our_fight = false;
                    local aggro_reason = "";

                    if (is_targeting_party) then
                        is_our_fight = true;
                        aggro_reason = "targeting";
                    elseif (is_our_claim) then
                        is_our_fight = true;
                        aggro_reason = "claimed";
                    elseif (not is_someone_elses_claim and distance <= 10) then
                        -- Unclaimed mob VERY close = fresh aggro on us
                        is_our_fight = true;
                        aggro_reason = "close+unclaimed";
                    end

                    if (is_our_fight) then
                        if (not engaged_mobs[i]) then
                            local mob_name = entity:GetName(i);
                            -- ID first (any client language), English name as a fallback.
                            local race = race_by_id(entity:GetServerId(i) or 0) or get_beastman_race(mob_name);

                            if (race) then
                                -- NEW AGGRO! Store the race for filtering
                                engaged_mobs[i] = race;

                                if (DEBUG_AGGRO) then
                                    print(chat.header('BeastVoice'):append(chat.success(string.format('AGGRO DETECTED: %s (%s) - Reason: %s, Dist: %.0f',
                                        mob_name, race, aggro_reason, distance))));
                                end

                                local allow_aggro = race ~= 'Shadow Lord' or not shadow_encounter.aggro_seen;
                                if race == 'Shadow Lord' then shadow_encounter.aggro_seen = true; end
                                if allow_aggro and not seed_aggro_only and should_play_combat('aggro', race) then
                                    local now_aggro = os.clock();
                                    if (now_aggro - (last_aggro_by_race[race] or 0) >= AGGRO_RACE_COOLDOWN) then
                                        last_aggro_by_race[race] = now_aggro;
                                        local aggro_sound = get_next_sound(race, 'aggro');
                                        if (aggro_sound) then
                                            play_sound(aggro_sound, false, DUCK_AGGRO);
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            -- FIX IS HERE: Check for Status 2 (Dead).
            -- If dead, do NOT clear from engaged_mobs yet, so the defeat packet still counts as our fight.
            elseif (status == 2) then
                -- Mob is dead (corpse visible), keep in list for now.
                -- Do nothing.
            else
                -- Mob is not fighting (1) and not dead (2). Likely Idle (0).
                -- Clear it.
                if (engaged_mobs[i]) then
                    if (DEBUG_AGGRO) then
                        print(chat.header('BeastVoice'):append(chat.message(string.format('Mob [%d] left combat/reset, clearing', i))));
                    end
                    engaged_mobs[i] = nil;
                end
            end
        else
             -- Entity is no longer a mob (or despawned/index reused)
             if (engaged_mobs[i]) then
                 engaged_mobs[i] = nil;
             end
        end
    end
end);

-- ============================================
-- 9. ACTION PACKETS
-- ============================================
-- Everything below reads packet data: action packet 0x028 for TP moves,
-- spells, attacks and damage, and battle message 0x029 for defeats. IDs and
-- message numbers are the same in every client language, so a Japanese
-- client hears the same lines as an English one. English names are only
-- used to find recordings: skills through bv_ids.lua, spells through the
-- resource manager's English name (language id 2).

-- Action packet categories and message numbers used here.
local CAT_MELEE        = 1;
local CAT_SKILL_START  = 7;   -- "<monster> readies <skill>"
local CAT_MAGIC_START  = 8;   -- "<monster> starts casting <spell>"
local CAT_MOBSKILL_END = 11;  -- monster skill finished
local START_MARK       = 0x6163;  -- low 16 bits of the start param ("ca"); interrupts differ
local MSG_HITS         = { [1]=true, [67]=true };  -- hit, critical hit
-- Every "<target> takes <n> points of damage" style message: hits, spells,
-- weapon skills, abilities, ranged attacks, additional effects.
local MSG_DAMAGE = {
    [1]=true, [2]=true, [67]=true, [77]=true, [110]=true, [157]=true, [163]=true, [185]=true,
    [197]=true, [229]=true, [252]=true, [264]=true, [317]=true, [352]=true, [353]=true,
    [576]=true, [577]=true,
};
local MSG_DEFEATS      = 6;   -- 0x029: "<actor> defeats <target>."
local MSG_FALLS        = 20;  -- 0x029: "<target> falls to the ground."

-- Race skill tables keyed by name key, built once: race -> key -> original name.
local skill_keys = {};
for race, data in pairs(beast_data) do
    skill_keys[race] = {};
    for name in pairs(data.skills or {}) do
        skill_keys[race][name_key(name)] = name;
    end
end

-- Read 0x028 into { actor, category, param, targets = { { id, actions = { { param, message } } } } }.
-- Bit layout as in Ashita's own action packet parsers (tTimers actionpacket.lua).
local function parse_action(data)
    local offset = 40;
    local function bits(n)
        local v = ashita.bits.unpack_be(data, 0, offset, n);
        offset = offset + n;
        return v;
    end
    local packet = { targets = {} };
    packet.actor = bits(32);
    local target_count = bits(6);
    offset = offset + 4;
    packet.category = bits(4);
    packet.param = bits(17);
    offset = offset + 15 + 32;  -- rest of param, recast
    for t = 1, target_count do
        local target = { id = bits(32), actions = {} };
        local action_count = bits(4);
        for a = 1, action_count do
            offset = offset + 5 + 12 + 7 + 3;  -- reaction, animation, effect, knockback
            local action = { param = bits(17), message = bits(10) };
            offset = offset + 31;  -- flags
            if bits(1) == 1 then offset = offset + 10 + 17 + 10; end  -- additional effect
            if bits(1) == 1 then offset = offset + 10 + 14 + 10; end  -- spikes
            target.actions[a] = action;
        end
        packet.targets[t] = target;
    end
    return packet;
end

-- Server IDs of the party (0-5) and their pets: the old "party member or
-- their pet" name checks, by ID.
local function party_ids()
    local ids = {};
    local mm = AshitaCore:GetMemoryManager();
    local party, entity = mm:GetParty(), mm:GetEntity();
    for i = 0, 5 do
        if party:GetMemberIsActive(i) == 1 then
            local sid = party:GetMemberServerId(i);
            if sid and sid > 0 then ids[sid] = true; end
            local index = party:GetMemberTargetIndex(i);
            if index and index > 0 then
                local pet = entity:GetPetTargetIndex(index);
                if pet and pet > 0 then
                    local pet_id = entity:GetServerId(pet);
                    if pet_id and pet_id > 0 then ids[pet_id] = true; end
                end
            end
        end
    end
    return ids;
end

local function player_engaged()
    local player = GetPlayerEntity();
    return player ~= nil and player.Status == 1;
end

-- "This fight is ours": a party member is targeted, the actor is one of
-- the monsters the aggro scan is tracking, or the player is fighting.
local function our_fight(packet, party)
    for _, target in ipairs(packet.targets) do
        if party[target.id] then return true; end
    end
    local index = index_of(packet.actor);
    if index and engaged_mobs[index] then return true; end
    if player_engaged() then return true; end
    return next(engaged_mobs) ~= nil;
end

local function debug_line(text)
    if DEBUG_AGGRO then print(chat.header('BeastVoice'):append(chat.message(text))); end
end

-- Race TP move ("readies"). Returns true when the move was handled.
local function HandleRaceSkill(packet, race, key)
    local name = skill_keys[race] and skill_keys[race][key];
    if not name then return false; end
    local entry = lookup_beast_skill(race, name);
    if not entry then return false; end
    local spam_key = tostring(packet.actor) .. '_' .. key;
    local now = os.clock();
    if (now - (monster_ability_blocker[spam_key] or -math.huge)) < 3.0 then return true; end
    monster_ability_blocker[spam_key] = now;
    if should_play_combat('skills', race) then
        local resolved = resolve_skill_sound(entry, race, name);
        if resolved then play_sound(resolved, false, DUCK_SKILL); end
    end
    return true;
end

-- Tonberry TP vocals use first-wins exclusivity, independent of TP rate rolls.
local function HandleTonberryTP(packet, key)
    local name = skill_keys.Tonberry[key];
    if not name then return false; end
    if not bv_race_allowed('Tonberry') or not beast_config.tonberry_tp_enabled[1] then return true; end
    if not bt_settings.enabled or not bv_category_allowed('skills') then return true; end
    local spam_key = tostring(packet.actor) .. '_' .. key;
    local now = os.clock();
    if now - (monster_ability_blocker[spam_key] or -math.huge) < 3 then return true; end
    local resolved = resolve_skill_sound(beast_data.Tonberry.skills[name], 'Tonberry', name);
    if resolved and play_sound(resolved, false, DUCK_SKILL) then monster_ability_blocker[spam_key] = now; end
    return true;
end

-- Any other monster's TP move: Monster\monster_<name>[N] recordings.
local function HandleMonsterTP(packet, key, actor_race, party)
    if bt_settings.monster_tp_enabled == false then return; end
    if beast_config.voice_mode[1] == 0 or beast_config.voice_preset[1] == 0 then return; end
    if not bv_race_allowed('Monster') or not bv_race_allowed(actor_race) then return; end
    if actor_race == 'Tonberry' and not beast_config.tonberry_tp_enabled[1] then return; end
    if not our_fight(packet, party) then return; end
    local resolved = resolve_monster_variant(key);
    if not resolved then return; end
    local spam_key = tostring(packet.actor) .. '_' .. key;
    local now = os.clock();
    if (now - (monster_ability_blocker[spam_key] or -math.huge)) < 3.0 then return; end
    if (now - last_skill_sound_time) < SKILL_GLOBAL_COOLDOWN then return; end
    monster_ability_blocker[spam_key] = now;
    last_skill_sound_time = now;
    play_sound(resolved, false, DUCK_SKILL, actor_race);
end

-- Category 7: a monster readies a TP move.
local function HandleSkillStart(packet, party)
    if bit.band(packet.param, 0xFFFF) ~= START_MARK then return; end  -- interrupted
    if party[packet.actor] then return; end  -- party weapon skills and pet moves
    local action = packet.targets[1] and packet.targets[1].actions[1];
    if not action then return; end
    local key = bv_ids.skills[action.param];
    local race = race_of(packet.actor);
    debug_line(string.format('READIES actor=%d race=%s skill=%d (%s)',
        packet.actor, tostring(race), action.param, tostring(key)));
    if not key then return; end
    -- Implosion speaks on completion only (category 11).
    if race == 'Shadow Lord' and key == 'implosion' then return; end
    if race == 'Tonberry' and HandleTonberryTP(packet, key) then return; end
    if race and our_fight(packet, party) and HandleRaceSkill(packet, race, key) then return; end
    HandleMonsterTP(packet, key, race, party);
end

-- Category 11: Shadow Lord's Implosion can finish without a readies line,
-- so its numbered recordings advance on the finished move.
local last_implosion_use_time = -math.huge;
local function HandleSkillFinish(packet)
    if bv_ids.skills[packet.param] ~= 'implosion' then return; end
    if race_of(packet.actor) ~= 'Shadow Lord' then return; end
    if not bv_race_allowed('Shadow Lord') then return; end
    if not bt_settings.enabled or not bv_category_allowed('skills') then return; end
    local now = os.clock();
    if now - last_implosion_use_time < 0.5 then return; end
    local resolved = resolve_skill_sound(beast_data['Shadow Lord'].skills.Implosion, 'Shadow Lord', 'Implosion');
    if resolved then
        last_implosion_use_time = now;
        play_sound(resolved, false, DUCK_SKILL);
    end
end

-- English spell name (resource language id 2), or nil if it is not plain ASCII.
local function spell_name_en(id)
    local ok, name = pcall(function()
        local spell = AshitaCore:GetResourceManager():GetSpellById(id);
        return spell and spell.Name[2];
    end);
    if ok and type(name) == 'string' and name ~= '' and not name:find('[^\32-\126]') then return name; end
    return nil;
end

-- Category 8: a beastman starts casting a song or spell.
local function HandleMagicStart(packet, party)
    if bit.band(packet.param, 0xFFFF) ~= START_MARK then return; end  -- interrupted
    if party[packet.actor] then return; end
    local action = packet.targets[1] and packet.targets[1].actions[1];
    if not action then return; end
    local race = race_of(packet.actor);
    if not race then return; end
    local name = spell_name_en(action.param);
    debug_line(string.format('CASTS actor=%d race=%s spell=%d (%s)', packet.actor, race, action.param, tostring(name)));
    if not name or not our_fight(packet, party) then return; end
    local entry = lookup_beast_skill(race, name);
    if not entry then return; end
    -- 8 s: spells have cast times, so one cast never speaks twice.
    local spam_key = tostring(packet.actor) .. '_spell_' .. tostring(action.param);
    local now = os.clock();
    if (now - (monster_ability_blocker[spam_key] or -math.huge)) < 8.0 then return; end
    if should_play_combat('skills', race) then
        monster_ability_blocker[spam_key] = now;
        local resolved = resolve_skill_sound(entry, race, name);
        if resolved then play_sound(resolved, false, DUCK_SKILL); end
    end
end

-- Attack (a beastman hits the party) and ouch (the party damages a beastman).
-- One line per packet at most, like one chat line before.
local function HandleCombat(packet, party)
    local actor_race = (not party[packet.actor]) and race_of(packet.actor) or nil;
    for _, target in ipairs(packet.targets) do
        for _, action in ipairs(target.actions) do
            if actor_race and packet.category == CAT_MELEE and MSG_HITS[action.message]
               and party[target.id] and is_engaged_with_race(actor_race) then
                if should_play_combat('attack', actor_race) then
                    play_sound(get_next_sound(actor_race, 'attack'), false, DUCK_COMBAT);
                end
                return;
            end
            if party[packet.actor] and MSG_DAMAGE[action.message] then
                local target_race = race_of(target.id);
                if target_race and is_engaged_with_race(target_race) then
                    if should_play_combat('ouch', target_race) then
                        play_sound(get_next_sound(target_race, 'ouch'), false, DUCK_COMBAT);
                    end
                    return;
                end
            end
        end
    end
end

-- 0x029 defeats: same rules as the old chat check. A party member or pet,
-- the player fighting, a fight with that race, or a killer who is not a
-- beastman makes it our kill. "Falls to the ground" needs a fight with that race.
local function HandleDefeat(e)
    local killer  = struct.unpack('L', e.data, 0x04 + 0x01);
    local target  = struct.unpack('L', e.data, 0x08 + 0x01);
    local message = struct.unpack('H', e.data, 0x18 + 0x01);
    if message ~= MSG_DEFEATS and message ~= MSG_FALLS then return; end
    local race = race_of(target);
    debug_line(string.format('DEFEAT msg=%d killer=%d target=%d race=%s', message, killer, target, tostring(race)));
    if not race then return; end
    local valid;
    if message == MSG_DEFEATS and killer ~= target then
        valid = party_ids()[killer] or player_engaged() or is_engaged_with_race(race)
             or race_of(killer) == nil;
    else
        valid = is_engaged_with_race(race);
    end
    if valid and should_play_combat('death', race) then
        play_sound(get_next_sound(race, 'death'), false, DUCK_DEATH);
    end
end

-- Zone-out must suspend scanning until zone-in and stable player identity.
ashita.events.register('packet_in', 'beastvoice_packet', function(e)
    if e.id == 0x00B then
        BeginAggroTransition('departing');
        return false;
    elseif e.id == 0x00A then
        BeginAggroTransition('arriving');
        return false;
    end
    if e.id ~= 0x028 and e.id ~= 0x029 then return false; end
    if not bt_settings.enabled or aggro_transition.phase ~= 'active' then return false; end
    if IsTonberryExclusiveActive() then return false; end
    local ok, err = pcall(function()
        if e.id == 0x029 then
            HandleDefeat(e);
            return;
        end
        local packet = parse_action(e.data_raw);
        local party = party_ids();
        if packet.category == CAT_SKILL_START then
            HandleSkillStart(packet, party);
        elseif packet.category == CAT_MAGIC_START then
            HandleMagicStart(packet, party);
        elseif packet.category == CAT_MOBSKILL_END then
            HandleSkillFinish(packet);
            HandleCombat(packet, party);
        else
            HandleCombat(packet, party);
        end
    end);
    if not ok then debug_line('packet error: ' .. tostring(err)); end
    return false;
end);

-- Cleanup on unload to prevent crash
ashita.events.register('unload', 'beastvoice_unload', function()
    -- Save all settings using the proper function
    pcall(save_settings);

    -- Close all MCI sound aliases
    pcall(function()
        ClearShadowVoiceQueue();
        ClearTonberryExclusive();
        for i = 1, MAX_POLYPHONY do
            local alias = "beast_sfx_" .. i;
            winmm.mciSendStringA("close " .. alias, nil, 0, nil);
        end
    end);
end);
