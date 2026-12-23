-- LhUE4SS discovery-run config (The Midnight Walk, Steam appid 2863640)
-- No reflection dump exists for this game yet: the first launch is the DISCOVERY run
-- (reflection scan + DumpAllObjects/DumpJMAP + smoke burst, all self-scheduled).
return {
    game_id = "pc-MidnightWalk",             -- must equal the catalogue manifest id (SendSetActiveGame)
    port = 19800,                       -- LH Native UDP port (Player setting LocalUdpEventPort)
    shm = true,                         -- use the Windows SHM ring when the Player exposes it (UDP fallback)
    log_effects = true,                 -- bridge log flag (legacy bridge sink only)
    emit_debug = true,                  -- log every emitted event line in Mods/LhUE4SS/lhue4ss.log
    generic_hooks = true,               -- engine-level hooks (TakeDamage/OnLanded/K2_OnStartCrouch), no dump needed
    metro_hooks = false,                -- Metro Awakening hooks are Metro-only, never register them here
    diag_hooks = false,                 -- no game-specific DIAG hooks yet (added after the dump)
    event_sink = "bridge",           -- bundled bin/LhUe4ssBridge.exe -> LH Native (UDP 127.0.0.1:19800 / SHM)
    modengine_capture = "",             -- empty = <mod folder>/events.jsonl
    auto_schedule = true,
    auto_scan_at = 20,                  -- reflection scan -> hooks-scan.txt
    auto_smoke_at = 30,                 -- synthetic smoke burst (5 pulses)
    auto_dump_at = 45,                  -- DumpAllObjects() + DumpJMAP() -> ue4ss/
}
