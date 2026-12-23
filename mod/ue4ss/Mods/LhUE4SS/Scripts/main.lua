--[[
    LhUE4SS — LibreHaptics LH Native haptics mod for Unreal Engine games, running under UE4SS (open source).

    Provenance / clean-room: this mod is written from scratch. It uses the public open-source UE4SS
    Lua API (RegisterHook / RegisterKeyBind / ForEachUObject, docs/lua-api of RE-UE4SS v4.0.0) and the
    LibreHaptics LH Native ABI v1.1+ (64-byte LH_EventPacket, UDP 127.0.0.1:19800 + Windows SHM ring).
    Hook targets are chosen from the GAME's own reflection data, never from vendor mod code.

    Transport (config.lua `event_sink`):
      UE4SS Lua is plain Lua 5.4 (no FFI, no socket library), so it cannot emit UDP itself. Two sinks:
      "modengine" (default) - append one EventForge capture JSONL line per event
          {"id":"UE.Damage","params":{"amount":0.6},"t":<ms>} to <mod>/events.jsonl; run
          `python -m lhmodengine tail <mapping.json> <events.jsonl> --follow --from-end` next to the
          game and LH ModEngine renders the mapping.json and sends the LH Native packets.
      "bridge" - legacy bundled C# runtime: pipe "EV <eventId> k=v ..." lines to
          bin/LhUe4ssBridge.exe over stdin (evaluates the same mapping.json itself, UDP + SHM).

    Keybinds:
      F8  synthetic smoke burst (no game hook needed) - proves Lua -> bridge -> LH Native end to end
      F9  reflection scan -> <mod>/hooks-scan.txt (UFunction candidates from the game's own UObjects)
]]

local SRC = debug.getinfo(1, "S").source or ""
local SCRIPT_DIR = SRC:match("@?(.*)[/\\][^/\\]+$") or "."
local MOD_DIR = SCRIPT_DIR .. "/.."
local BRIDGE_LOG = MOD_DIR .. "/lhue4ss.log"

local function file_append(path, line)
    local f = io.open(path, "a")
    if f then f:write(line, "\n"); f:close() end
end

local function log(msg)
    local line = string.format("[LhUE4SS] %s", tostring(msg))
    print(line .. "\n")
    file_append(BRIDGE_LOG, os.date("%H:%M:%S ") .. line)
end

-- ------------------------------------------------------------------ config
local ok_cfg, cfg = pcall(dofile, MOD_DIR .. "/config.lua")
if not ok_cfg or type(cfg) ~= "table" then
    log("config.lua missing/invalid (" .. tostring(cfg) .. "), using defaults")
    cfg = {}
end
local GAME_ID = cfg.game_id or ""
local BRIDGE_EXE = cfg.bridge_exe or (MOD_DIR .. "/bin/LhUe4ssBridge.exe")
local MAPPING = cfg.mapping or (MOD_DIR .. "/mapping.json")
local USE_SHM = cfg.shm ~= false
local LOG_EFFECTS = cfg.log_effects ~= false
local PORT = cfg.port or 19800
local SINK = cfg.event_sink or "modengine"          -- "modengine" (JSONL capture) | "bridge" (legacy exe)
local CAPTURE = (cfg.modengine_capture and cfg.modengine_capture ~= "") and cfg.modengine_capture or (MOD_DIR .. "/events.jsonl")

-- ------------------------------------------------------------------ bridge stdin
local bridge_in
local last_retry = -10

local function now_s()
    return os.clock()
end

local function emit_raw(line)
    if SINK == "modengine" then return true end      -- only PING/heartbeat lines use emit_raw
    if not bridge_in then
        if now_s() - last_retry < 2 then return false end
        last_retry = now_s()
        local inner = string.format('"%s" --game %s --mapping "%s" --port %d --shm %d --log-effects %d',
            BRIDGE_EXE, GAME_ID, MAPPING, PORT, USE_SHM and 1 or 0, LOG_EFFECTS and 1 or 0)
        -- cmd.exe /c needs the WHOLE command wrapped in one extra pair of quotes whenever any
        -- argument is quoted, otherwise _popen fails with "Die Syntax fuer den Dateinamen ...".
        local cmd = '"' .. inner .. '"'
        local ok, h = pcall(io.popen, cmd, "w")
        if not ok or not h then
            log("cannot start bridge: " .. inner)
            return false
        end
        bridge_in = h
        bridge_in:write("GAME " .. GAME_ID .. "\n")
        bridge_in:flush()
        log("bridge started: " .. cmd)
    end
    local ok, err = pcall(function()
        bridge_in:write(line, "\n")
        bridge_in:flush()
    end)
    if not ok then
        log("bridge write failed (" .. tostring(err) .. "), will retry")
        pcall(function() bridge_in:close() end)
        bridge_in = nil
        return false
    end
    return true
end

-- Emit(event_id, {k = number, ...}) -> "EV event_id k=1.23 ..."
local function Emit(event_id, params)
    local parts = { "EV", event_id }
    if params then
        for k, v in pairs(params) do
            if type(v) == "number" then
                parts[#parts + 1] = string.format("%s=%.6g", tostring(k), v)
            end
        end
    end
    local line = table.concat(parts, " ")
    if cfg.emit_debug ~= false then file_append(BRIDGE_LOG, os.date("%H:%M:%S ") .. "> " .. line) end
    if SINK == "modengine" then
        local kv = {}
        if params then
            for k, v in pairs(params) do
                if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
                    kv[#kv + 1] = string.format('"%s":%.6g', tostring(k), v)
                end
            end
        end
        local jl = string.format('{"id":"%s","params":{%s},"t":%d}', event_id,
            table.concat(kv, ","), os.time() * 1000)
        local ok, err = pcall(file_append, CAPTURE, jl)
        if not ok then log("modengine capture write failed: " .. tostring(err)) return false end
        return true
    end
    return emit_raw(line)
end

-- ------------------------------------------------------------------ UE -> TCS projection
-- Unreal (left-handed, Z-up, +X forward, +Y right, cm) -> LibreHaptics torso coordinates
-- (x right, y up [-0.85..0.85], z forward). Matches LibreHaptics-Docs examples/06-lua-uevr.
local function unreal_to_tcs(dx_cm, dy_cm, dz_cm, yaw_deg)
    local rad = math.rad(yaw_deg or 0)
    local cy, sy = math.cos(rad), math.sin(rad)
    local fwd = dx_cm * cy + dy_cm * sy
    local right = -dx_cm * sy + dy_cm * cy
    local len = math.sqrt(fwd * fwd + right * right)
    local ux = (len > 1e-3) and (right / len) or 0.0
    local uz = (len > 1e-3) and (fwd / len) or 1.0
    local ty = (dz_cm * 0.01) / 0.30
    if ty < -0.85 then ty = -0.85 elseif ty > 0.85 then ty = 0.85 end
    return ux, ty, uz
end

local function clamp01(v)
    if type(v) ~= "number" or v ~= v then return 0 end
    if v < 0 then return 0 elseif v > 1 then return 1 end
    return v
end

-- ------------------------------------------------------------------ hooks
local REGISTERED = 0
local HOOK_HITS = 0
local REGISTERED_PATHS = {}

-- RemoteUnrealParam -> UObject / number / struct wrapper (never throws)
local function pget(p)
    if p == nil then return nil end
    local ok, v = pcall(function() return p:get() end)
    if ok then return v end
    return p
end

-- Hook(path, event_id, extractor)
-- extractor(ctx, args, nargs) -> numeric params table for Emit, or nil to skip the event.
-- UE4SS callback params: (RemoteUnrealParam self/context, RemoteUnrealParam params...);
-- ctx is self unwrapped, args[i] is the i-th UFunction parameter (RemoteUnrealParam, use pget()).
-- /Script/... paths are PRE hooks (extractor runs before the original UFunction).
-- event_id nil + extractor returning nil = pure diagnostic hook (logs only, no event).
local function Hook(path, event_id, extractor)
    if REGISTERED_PATHS[path] then
        log("hook skipped (already registered) " .. path)
        return
    end
    REGISTERED_PATHS[path] = true
    local ok, err = pcall(function()
        local pre = RegisterHook(path, function(self, ...)
            local args = table.pack(...)
            local ok2, err2 = pcall(function()
                local ctx = pget(self)
                local p = extractor and extractor(ctx, args, args.n)
                if p then HOOK_HITS = HOOK_HITS + 1; Emit(event_id, p) end
            end)
            if not ok2 then log("hook " .. path .. " failed: " .. tostring(err2)) end
        end)
        if pre then
            REGISTERED = REGISTERED + 1
            log("hook registered " .. path .. " -> " .. tostring(event_id or "(diag)"))
        else
            log("hook NOT registered (UFunction not found?) " .. path)
        end
    end)
    if not ok then log("RegisterHook error " .. path .. ": " .. tostring(err)) end
end

-- ------------------------------------------------------------------ actor helpers
local last_log = {}
local function rate_log(key, msg)
    local now = now_s()
    if last_log[key] and (now - last_log[key]) < 2 then return end
    last_log[key] = now
    log(msg)
end

local function full_name(obj)
    if obj == nil then return "" end
    local ok, full = pcall(function() return obj:GetFullName() end)
    return (ok and type(full) == "string") and full or ""
end

local function outer_chain(obj, depth)
    local parts, cur = {}, pget(obj)
    for _ = 1, depth or 5 do
        local full = full_name(cur)
        if full == "" then break end
        parts[#parts + 1] = full
        local ok, out = pcall(function() return cur:GetOuter() end)
        if not ok or not out then break end
        cur = pget(out)
    end
    return table.concat(parts, " <- ")
end

local function side_from_name(s)
    if not s or s == "" then return 0 end
    local low = s:lower()
    if low:find("left", 1, true) then return -1 end
    if low:find("right", 1, true) then return 1 end
    return 0
end

local function vec_xyz(v)
    if v == nil then return nil end
    local ok, x, y, z = pcall(function() return v.X, v.Y, v.Z end)
    if ok and type(x) == "number" then return x, y, z end
    return nil
end

-- Player pawn in Metro Awakening is /Game/Blueprints/Framework/Game/BP_Pawn_Game (class _C).
local function is_player_actor(obj)
    return obj ~= nil and full_name(obj):find("BP_Pawn_Game", 1, true) ~= nil
end

local function is_player_component(comp)
    local ok, res = pcall(function() return comp:GetOuter() end)
    if ok and res then return is_player_actor(pget(res)) end
    return false
end

local function actor_location(obj)         -- returns x,y,z in cm (Unreal) or nil
    if obj == nil then return nil end
    local ok, loc = pcall(function() return obj:K2_GetActorLocation() end)
    if ok and loc then
        local x, y, z = vec_xyz(loc)
        if x then return x, y, z end
    end
    return nil
end

local function pawn_yaw(pawn)
    if pawn == nil then return 0 end
    local ok, rot = pcall(function() return pawn:GetActorRotation() end)
    if ok and rot then
        local ok2, yaw = pcall(function() return rot.Yaw end)
        if ok2 and type(yaw) == "number" then return yaw end
    end
    return 0
end

-- direction from pawn to a world point, projected into torso coords
local function dir_to_point(pawn, x, y, z)
    local px, py, pz = actor_location(pawn)
    if not px then return 0.0, 0.0, 0 end
    local ux, _, uz = unreal_to_tcs(x - px, y - py, z - pz, pawn_yaw(pawn))
    if math.abs(ux) > 0.01 or math.abs(uz) > 0.01 then return ux, uz, 1 end
    return 0.0, 0.0, 0
end

-- ------------------------------------------------------------------ Metro Awakening hooks
-- Sources: game's own reflection dump (analysis\dumps\2669410\*.jmap of Impact 5.2.1).
--   /Script/UtilityExtensions.VGHealthComponent:OnAnyDamage(DamagedActor, DamageAmount, DamageType,
--       InstigatedBy, DamageCauser)                      -> UE.Damage
--   :OnTakePointDamage(DamagedActor, Damage, InstigatedBy, HitLocation, FHitComponent, BoneName,
--       ShotFromDirection, DamageType, DamageCauser)     -> UE.Damage (dir from ShotFromDirection)
--   :OnTakeRadialDamage(DamagedActor, Damage, DamageType, Origin, HitInfo, InstigatedBy, Causer)
--                                                       -> UE.Explosion
--   :OnFatalDamage(FatalDamageInfo) / :OnBeginHealthRegeneration()   -> UE.Death / UE.Heal
--   /Script/Impact.VGFirearmComponent:FireProjectile     -> UE.Shot (side, weapon, power)
--   /Script/Impact.VGFirearmMagazineChamberComponent:LoadMagazine    -> UE.Reload
--   /Script/Engine.Character:OnLanded(hit)               -> UE.Land
--   :K2_OnStartCrouch()                                  -> UE.Crouch
--   /Script/Impact.VGRadiationFeedbackComponent:HandleStateChangeBP(OldSeverity, NewSeverity)
--                                                       -> UE.Poison (severity 0..3)
--   /Script/Impact.VGGhostFeedbackComponent:OnMadnessProgressUpdated(OldProgress, NewProgress)
--                                                       -> UE.Darkness (progress 0..1)
--   BAC_PrimaryHealthFeedbackComponent_C:StartHeartbeat  -> UE.HeartBeat (game's own low-HP beat)
--   BP_SyringeGun_C:StartInjection                       -> UE.Inject
-- Only the player pawn's components (BP_Pawn_Game) count; enemies are ignored.
local PLAYER_HP_FULLNAME

local function classify_weapon(name)
    local low = (name or ""):lower()
    if low:find("tokarev") or low:find("pistol") then return 1 end
    if low:find("shambler") or low:find("shotgun") then return 3 end
    if low:find("helsing") or low:find("machine") then return 4 end
    if low:find("kalash") or low:find("rifle") then return 2 end
    if low:find("blowgun") or low:find("tikhar") then return 5 end
    if low:find("crossbow") or low:find("cross") then return 6 end
    if low:find("syringe") then return 7 end
    return 0
end

if cfg.metro_hooks ~= false then
    Hook("/Script/UtilityExtensions.VGHealthComponent:OnAnyDamage", "UE.Damage", function(ctx, args, n)
        local hit = pget(args[1])
        if not is_player_actor(hit) then return nil end
        local dmg = tonumber(pget(args[2])) or 0
        if dmg <= 0 then return nil end
        local dtype, causer = pget(args[3]), pget(args[5])
        PLAYER_HP_FULLNAME = full_name(ctx)
        local amount = clamp01(dmg / 40.0)
        local pux, puz, dir = 0.0, 0.0, 0
        local cx, cy, cz = actor_location(causer)
        if cx then pux, puz, dir = dir_to_point(hit, cx, cy, cz) end
        rate_log("damage", string.format(
            "player damage %.1f type=%s causer=%s -> amount=%.3f dir=%d ux=%.2f uz=%.2f",
            dmg, full_name(dtype), full_name(causer), amount, dir, pux, puz))
        return { amount = amount, ux = pux, uz = puz, dir = dir }
    end)

    Hook("/Script/UtilityExtensions.VGHealthComponent:OnTakePointDamage", "UE.Damage", function(ctx, args, n)
        local hit = pget(args[1])
        if not is_player_actor(hit) then return nil end
        local dmg = tonumber(pget(args[2])) or 0
        if dmg <= 0 then return nil end
        local sx, sy, sz = vec_xyz(pget(args[7]))       -- ShotFromDirection
        local ux, uz, dir = 0.0, 0.0, 0
        if sx then
            local u, _, z = unreal_to_tcs(sx, sy, sz, pawn_yaw(hit))
            if math.abs(u) > 0.01 or math.abs(z) > 0.01 then ux, uz, dir = u, z, 1 end
        end
        local amount = clamp01(dmg / 40.0)
        rate_log("point_damage", string.format(
            "point damage %.1f -> amount=%.3f dir=%d ux=%.2f uz=%.2f", dmg, amount, dir, ux, uz))
        return { amount = amount, ux = ux, uz = uz, dir = dir }
    end)

    Hook("/Script/UtilityExtensions.VGHealthComponent:OnTakeRadialDamage", "UE.Explosion", function(ctx, args, n)
        local hit = pget(args[1])
        if not is_player_actor(hit) then return nil end
        local dmg = tonumber(pget(args[2])) or 0
        if dmg <= 0 then return nil end
        rate_log("radial", string.format("radial damage %.1f -> UE.Explosion", dmg))
        return { amount = clamp01(dmg / 60.0) }
    end)

    Hook("/Script/UtilityExtensions.VGHealthComponent:OnFatalDamage", "UE.Death", function(ctx, args, n)
        local mine = (PLAYER_HP_FULLNAME and PLAYER_HP_FULLNAME ~= "" and full_name(ctx) == PLAYER_HP_FULLNAME)
            or is_player_component(ctx)
        if not mine then return nil end
        rate_log("death", "player fatal damage -> UE.Death")
        return { amount = 1 }
    end)

    Hook("/Script/UtilityExtensions.VGHealthComponent:OnBeginHealthRegeneration", "UE.Heal", function(ctx, args, n)
        if not is_player_component(ctx) then return nil end
        rate_log("heal", "player health regeneration -> UE.Heal")
        return { amount = 1 }
    end)

    -- weapon fire: FireProjectile (the actual shot, not the trigger input)
    Hook("/Script/Impact.VGFirearmComponent:FireProjectile", "UE.Shot", function(ctx, args, n)
        local chain = outer_chain(ctx, 5)
        local side = side_from_name(chain)
        local weapon = classify_weapon(chain)
        rate_log("shot", string.format("shot weapon=%d side=%d chain=%s", weapon, side, chain))
        return { side = side, weapon = weapon, power = 0.7 }
    end)

    Hook("/Script/Impact.VGFirearmMagazineChamberComponent:LoadMagazine", "UE.Reload", function(ctx, args, n)
        local chain = outer_chain(ctx, 5)
        rate_log("reload", "reload chain=" .. chain)
        return { side = side_from_name(chain), weapon = classify_weapon(chain) }
    end)

    Hook("/Script/Engine.Character:OnLanded", "UE.Land", function(ctx, args, n)
        if not is_player_actor(ctx) then return nil end
        rate_log("land", "player landed -> UE.Land")
        return { hardness = 0.5 }
    end)

    Hook("/Script/Engine.Character:K2_OnStartCrouch", "UE.Crouch", function(ctx, args, n)
        if not is_player_actor(ctx) then return nil end
        return { on = 1 }
    end)

    -- hazard severity: 0 none .. 3 severe (suffocation / radiation) -> PoisonWeak / PoisonStrong
    Hook("/Script/Impact.VGRadiationFeedbackComponent:HandleStateChangeBP", "UE.Poison", function(ctx, args, n)
        if not is_player_component(ctx) then return nil end
        local old_s = tonumber(pget(args[1])) or 0
        local new_s = tonumber(pget(args[2])) or 0
        if new_s <= old_s then return nil end
        rate_log("poison", string.format("radiation severity %s -> %d", tostring(old_s), new_s))
        return { severity = clamp01(new_s / 3.0) }
    end)

    -- ghost/darkness madness progress 0..1 (fills while a Shade presses the player)
    Hook("/Script/Impact.VGGhostFeedbackComponent:OnMadnessProgressUpdated", "UE.Darkness", function(ctx, args, n)
        if not is_player_component(ctx) then return nil end
        local old_p = tonumber(pget(args[1])) or 0
        local new_p = tonumber(pget(args[2])) or 0
        if new_p < old_p + 0.15 then return nil end        -- rising step, not the decay
        rate_log("madness", string.format("madness %.2f -> %.2f", old_p, new_p))
        return { amount = clamp01(new_p) }
    end)

    -- the game's own low-health heartbeat trigger
    Hook("/Game/Blueprints/Framework/Game/Health/BAC_PrimaryHealthFeedbackComponent.BAC_PrimaryHealthFeedbackComponent_C:StartHeartbeat",
        "UE.HeartBeat", function(ctx, args, n)
        if not is_player_component(ctx) then return nil end
        return { amount = 1 }
    end)

    Hook("/Game/Blueprints/Equipment/SyringeGun/BP_SyringeGun.BP_SyringeGun_C:StartInjection", "UE.Inject", function(ctx, args, n)
        rate_log("inject", "syringe injection -> UE.Inject")
        return { amount = 1 }
    end)
end

-- ------------------------------------------------------------------ generic UE engine hooks
-- Engine-level UFunctions exist in EVERY UE4/UE5 game, so these fire on the first launch even
-- with no reflection dump and no per-game hook block: player damage (AActor::TakeDamage),
-- landing and crouch (ACharacter). Active whenever metro_hooks is explicitly false (all
-- non-Metro games). Paths already registered above (e.g. OnLanded in the Metro block) are
-- skipped by Hook(), so nothing double-fires. The per-game hooks added after the discovery
-- dump replace or extend these; they reuse the same UE.* event ids and mapping rules.
local function class_name(obj)
    if obj == nil then return "" end
    local ok, cls = pcall(function() return obj:GetClass() end)
    if ok and cls ~= nil then
        local ok2, nm = pcall(function() return cls:GetName() end)
        if ok2 and type(nm) == "string" then return nm end
        return full_name(cls)
    end
    return ""
end

-- a Pawn whose controller is a PlayerController is the player's pawn
local function is_player_pawn(pawn)
    if pawn == nil then return false end
    local ok, ctl = pcall(function() return pawn:GetController() end)
    if not ok or ctl == nil then return false end
    return class_name(pget(ctl)):find("PlayerController", 1, true) ~= nil
end

if cfg.generic_hooks ~= false and cfg.metro_hooks == false then
    -- AActor::TakeDamage(float DamageAmount, FDamageEvent const&, AController* EventInstigator,
    --                     AActor* DamageCauser) -> float
    -- Only the player is reported: a Pawn victim must be the player's pawn (GetController ->
    -- PlayerController), and a non-Pawn victim (e.g. a health component) is skipped when a
    -- PlayerController instigated it (that is damage the player deals out).
    Hook("/Script/Engine.Actor:TakeDamage", "UE.Damage", function(ctx, args, n)
        local dmg = tonumber(pget(args[1])) or 0
        if dmg <= 0 then return nil end
        local okc, ctl = pcall(function() return ctx:GetController() end)
        if okc then
            if ctl == nil or not is_player_pawn(ctx) then return nil end
        end
        local instigator = pget(args[3])
        if instigator ~= nil and class_name(instigator):find("PlayerController", 1, true) then
            return nil
        end
        local amount = clamp01(dmg / 50.0)
        local ux, uz, dir = 0.0, 0.0, 0
        local causer = pget(args[4])
        if causer ~= nil then
            local cx, cy, cz = actor_location(causer)
            if cx then ux, uz, dir = dir_to_point(ctx, cx, cy, cz) end
        end
        rate_log("g_damage", string.format(
            "generic TakeDamage %.1f -> amount=%.3f dir=%d ux=%.2f uz=%.2f (%s)",
            dmg, amount, dir, ux, uz, full_name(ctx)))
        return { amount = amount, ux = ux, uz = uz, dir = dir }
    end)

    Hook("/Script/Engine.Character:OnLanded", "UE.Land", function(ctx, args, n)
        if not is_player_pawn(ctx) then return nil end
        rate_log("g_land", "generic player land -> UE.Land")
        return { hardness = 0.5 }
    end)

    Hook("/Script/Engine.Character:K2_OnStartCrouch", "UE.Crouch", function(ctx, args, n)
        if not is_player_pawn(ctx) then return nil end
        rate_log("g_crouch", "generic player crouch -> UE.Crouch")
        return { on = 1 }
    end)
end

-- ------------------------------------------------------------------ diagnostics (no events)
-- Logs the runtime object names behind weapon/interaction calls so the next round can pick the
-- real hook targets (which hand, which weapon class) without another reflection dump.
if cfg.diag_hooks then
    Hook("/Script/Impact.VGFirearmComponent:PullTrigger", nil, function(ctx, args, n)
        rate_log("pull", "DIAG PullTrigger: " .. outer_chain(ctx, 4))
        return nil
    end)
    Hook("/Script/Hands.VGHandInteractionComponent:OnGripInput", nil, function(ctx, args, n)
        local val = tonumber(pget(args[2])) or -1
        rate_log("grip", string.format("DIAG OnGripInput value=%.2f: %s", val, outer_chain(ctx, 4)))
        return nil
    end)
    Hook("/Script/Hands.VGHandInteractionComponent:FinishInteraction", nil, function(ctx, args, n)
        rate_log("finish", "DIAG FinishInteraction: " .. outer_chain(ctx, 5))
        return nil
    end)
    Hook("/Script/Hands.VGHandInteractionComponent:TryInteractWithSocket", nil, function(ctx, args, n)
        rate_log("interact", "DIAG TryInteractWithSocket: " .. outer_chain(ctx, 5) .. " target=" .. full_name(pget(args[1])))
        return nil
    end)
end

-- ------------------------------------------------------------------ keybinds / timers
local function smoke_burst()
    log("smoke burst: 5 synthetic events")
    local seq = {
        { "UE.Damage", { amount = 0.6, ux = 1.0, uz = 0.0, dir = 1 } },
        { "UE.Heal",   { amount = 0.8 } },
        { "UE.Shot",   { side = -1, power = 0.8 } },
        { "UE.Slot",   { side = 1, front = 1 } },
        { "UE.Death",  { amount = 0.5 } },
    }
    for i, ev in ipairs(seq) do
        ExecuteWithDelay(i * 160, function() Emit(ev[1], ev[2]) end)
    end
end

local SCAN_KEYWORDS = {
    "Damage", "Health", "Heal", "Hurt", "Death", "Die", "Kill", "Shot", "Fire", "Weapon", "Grab",
    "Pickup", "Interact", "Land", "Jump", "Fall", "Explode", "Poison", "Bleed", "Slot", "Ammo",
    "Hit", "Attack", "Injur",
}

local function scan_functions()
    log("F9 reflection scan started (UFunction keywords) ...")
    local lines, total = {}, 0
    local ok, err = pcall(function()
        ForEachUObject(function(obj)
            local ok2, full = pcall(function() return obj:GetFullName() end)
            if ok2 and type(full) == "string" and full:sub(1, 9) == "Function " then
                total = total + 1
                for _, kw in ipairs(SCAN_KEYWORDS) do
                    if full:find(kw, 10, true) then
                        lines[#lines + 1] = full
                        break
                    end
                end
            end
        end)
    end)
    if not ok then log("scan error: " .. tostring(err)) end
    table.sort(lines)
    local out = MOD_DIR .. "/hooks-scan.txt"
    local f = io.open(out, "w")
    if f then
        f:write(string.format("-- LhUE4SS reflection scan (%s): %d of %d UFunctions matched\n",
            os.date("%Y-%m-%d %H:%M:%S"), #lines, total))
        for _, l in ipairs(lines) do f:write(l, "\n") end
        f:close()
        log(string.format("scan done: %d/%d UFunctions -> %s", #lines, total, out))
    else
        log("scan: cannot write " .. out)
    end
end

local ok_f8 = pcall(RegisterKeyBind, Key.F8, smoke_burst)
local ok_f9 = pcall(RegisterKeyBind, Key.F9, scan_functions)
log(string.format("mod loaded: game=%s sink=%s hooks=%d F8=%s F9=%s", GAME_ID, SINK, REGISTERED, tostring(ok_f8), tostring(ok_f9)))
emit_raw("PING")

-- ------------------------------------------------------------------ automatic pilot schedule
-- Keybinds only fire while the GAME WINDOW is focused on the desktop, which is not guaranteed in
-- VR (SteamVR / headset focus). The pilot therefore runs itself on a timer: reflection scan, smoke
-- burst, built-in dumps, periodic heartbeat. F8 / F9 stay as manual repeat triggers.
local function dump_reflection()
    local function try(name, fn)
        local ok, err = pcall(fn)
        log(string.format("dumper %s: %s", name, ok and "ok" or ("error " .. tostring(err))))
    end
    try("DumpAllObjects", DumpAllObjects)
    try("DumpJMAP", DumpJMAP)
end

local function heartbeat()
    log(string.format("alive t=%ds hook_hits=%d", math.floor(now_s()), HOOK_HITS or 0))
    emit_raw("PING")
end

if cfg.auto_schedule ~= false then
    local scan_at, smoke_at, dump_at = cfg.auto_scan_at or 20, cfg.auto_smoke_at or 30, cfg.auto_dump_at or 45
    if scan_at > 0 then ExecuteWithDelay(scan_at * 1000, scan_functions) end
    if smoke_at > 0 then ExecuteWithDelay(smoke_at * 1000, smoke_burst) end
    if dump_at > 0 then ExecuteWithDelay(dump_at * 1000, dump_reflection) end
    ExecuteWithDelay(150 * 1000, smoke_burst)
    local function tick()
        heartbeat()
        ExecuteWithDelay(60000, tick)
    end
    ExecuteWithDelay(60000, tick)
    log(string.format("auto schedule: scan=%ds smoke=%ds dump=%ds", scan_at, smoke_at, dump_at))
end
