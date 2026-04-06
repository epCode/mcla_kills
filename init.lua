-- Get the mod's dedicated storage for keeping stats across restarts
local storage = core.get_mod_storage()

local KILLCREDITTIMEOUT = 7 -- five seconds till your credit for killing someone from a fall or whatever is gone

-- Tables to hold runtime data
local player_stats = {}
local hud_ids = {}

-- Helper to load stats from the database
local function load_stats(name)
    return {
        kills = storage:get_int("kills_" .. name) or 0,
        deaths = storage:get_int("deaths_" .. name) or 0
    }
end

-- Helper to save stats to the database
local function save_stats(name)
    if player_stats[name] then
        storage:set_int("kills_" .. name, player_stats[name].kills)
        storage:set_int("deaths_" .. name, player_stats[name].deaths)
    end
end

-- Helper to update the player's personal HUD
local function update_hud(player)
    local name = player:get_player_name()
    local stats = player_stats[name]
    local ids = hud_ids[name]
    
    if stats and ids then
        player:hud_change(ids.kills, "text", "Kills: " .. stats.kills)
        player:hud_change(ids.deaths, "text", "Deaths: " .. stats.deaths)
    end
end

-- Helper to generate the leaderboard text
local function get_leaderboard_text()
    local data = storage:to_table().fields
    local all_kills = {}
    local recorded_players = {}

    -- Pull all saved kill stats from storage
    for k, v in pairs(data) do
        if k:sub(1, 6) == "kills_" then
            local pname = k:sub(7)
            -- Use runtime stats if the player is online to ensure immediate updates
            local k_count = player_stats[pname] and player_stats[pname].kills or tonumber(v)
            table.insert(all_kills, {name = pname, kills = k_count})
            recorded_players[pname] = true
        end
    end
    
    -- Include online players who might not have a storage entry yet
    for pname, stats in pairs(player_stats) do
        if not recorded_players[pname] then
            table.insert(all_kills, {name = pname, kills = stats.kills})
        end
    end

    -- Sort highest to lowest
    table.sort(all_kills, function(a, b) return a.kills > b.kills end)

    -- Build the display string
    local text = "Top Killers:\n"
    local inter = 0
    for i = 1, math.min(5, #all_kills) do
        if core.get_player_by_name(all_kills[i].name) then
          inter = inter + 1
          text = text .. inter .. ". " .. all_kills[i].name .. " - " .. all_kills[i].kills .. "\n"
        end
    end
    
    return text
end

-- Helper to update the leaderboard HUD for all connected players
local function update_all_leaderboards()
    local leaderboard_text = get_leaderboard_text()
    for _, player in ipairs(core.get_connected_players()) do
        local name = player:get_player_name()
        local ids = hud_ids[name]
        if ids and ids.leaderboard then
            player:hud_change(ids.leaderboard, "text", leaderboard_text)
        end
    end
end


-- When a player joins, load their stats and create the HUD
core.register_on_joinplayer(function(player)
    local name = player:get_player_name()
    player_stats[name] = load_stats(name)

    -- Kills HUD (Green)
    local id_kills = player:hud_add({
        type = "text",
        position = {x = 1, y = 0},
        offset = {x = -100, y = 15}, -- Positioned beside deaths
        alignment = {x = -1, y = 1},
        text = "Kills: " .. player_stats[name].kills,
        number = 0x00FF00, 
    })

    -- Deaths HUD (Red)
    local id_deaths = player:hud_add({
        type = "text",
        position = {x = 1, y = 0},
        offset = {x = -15, y = 15}, -- Closer to the right edge
        alignment = {x = -1, y = 1},
        text = "Deaths: " .. player_stats[name].deaths,
        number = 0xFF0000,
    })

    -- Leaderboard HUD (Gold)
    local id_leaderboard = player:hud_add({
        type = "text",
        position = {x = 1, y = 0},
        offset = {x = -15, y = 35}, -- Positioned below the tally
        alignment = {x = -1, y = 1},
        text = "", -- Populated immediately by the update call below
        number = 0xFFD700,
    })

    hud_ids[name] = {kills = id_kills, deaths = id_deaths, leaderboard = id_leaderboard}
    
    -- Update the leaderboard for everyone when someone new joins
    update_all_leaderboards()
end)

-- Clean up and save when a player leaves
core.register_on_leaveplayer(function(player)
    local name = player:get_player_name()
    save_stats(name)
    hud_ids[name] = nil
    player_stats[name] = nil
    update_all_leaderboards()
end)

local kill_credit = {}

core.register_on_punchplayer(function(player, hitter, time_from_last_punch, tool_capabilities, dir, damage)
  if hitter and hitter:is_player() or hitter:get_luaentity() and hitter:get_luaentity()._shooter then
    if hitter:is_player() then
      kill_credit[player:get_player_name()] = {playername = hitter:get_player_name(), time = core.get_gametime()}
    else
      kill_credit[player:get_player_name()] = {playername = hitter:get_luaentity()._shooter:get_player_name(), time = core.get_gametime()}
    end
  end
end)

-- Handle player deaths and kills
core.register_on_dieplayer(function(player, reason)
    local name = player:get_player_name()

    -- 1. Increment deaths for the victim
    if player_stats[name] then
        player_stats[name].deaths = player_stats[name].deaths + 1
        save_stats(name)
        update_hud(player)
    end

    -- 2. Increment kills for the attacker (if they were killed by another player)
    if reason and reason.object and reason.object:is_player() or
    reason._mcl_reason and reason._mcl_reason.source and reason._mcl_reason.source:is_player() or 
    kill_credit[name] and core.get_gametime()-kill_credit[name].time <= KILLCREDITTIMEOUT and reason.type == "fall" then
      
      local object = reason.object or
      (reason._mcl_reason and reason._mcl_reason.source) or
      core.get_player_by_name(kill_credit[name].playername)
      if not object then return end
      
      local killer_name = object:get_player_name()
      
      if killer_name ~= name and player_stats[killer_name] then
          player_stats[killer_name].kills = player_stats[killer_name].kills + 1
          save_stats(killer_name)
          update_hud(object)
          
          -- Broadcast the new leaderboard since the killer's score went up
          update_all_leaderboards()
      end
    end
end)


-- Admin command to wipe all stats
core.register_chatcommand("clearkills", {
    description = "Clears all player kill and death stats (requires server priv)",
    privs = {server = true},
    func = function(name, param)
        -- 1. Clear runtime stats for players currently online
        for pname, stats in pairs(player_stats) do
            stats.kills = 0
            stats.deaths = 0
        end
        
        -- 2. Clear all persistent storage stats
        local data = storage:to_table().fields
        for k, _ in pairs(data) do
            if k:sub(1, 6) == "kills_" or k:sub(1, 7) == "deaths_" then
                storage:set_int(k, 0)
            end
        end
        
        -- 3. Visually reset personal HUDs for everyone online
        for _, player in ipairs(core.get_connected_players()) do
            update_hud(player)
        end
        
        -- 4. Visually reset the global leaderboard
        update_all_leaderboards()
        
        -- Broadcast a message so everyone knows what happened
        core.chat_send_all("All kill and death statistics have been reset by an admin.")
        
        return true, "Stats cleared successfully."
    end,
})