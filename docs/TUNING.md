# The Midnight Walk EventTap — tuning state (0.1.0-beta)

## Status

- **Staged, not yet launched.** No reflection dump exists yet, so only the generic engine hooks fire
  (`Actor:TakeDamage` -> UE.Damage, `Character:OnLanded` -> UE.Land, `K2_OnStartCrouch` -> UE.Crouch;
  PlayerController filter on the pawn/instigator). `TakeDamage` hit rate in shipping titles is
  unverified (`Actor:ReceiveAnyDamage` gave 0 hits on the Metro pilot); OnLanded / K2_OnStartCrouch are
  proven on Metro Awakening.
- First launch = DISCOVERY run: reflection scan (~20 s), synthetic smoke burst (~30 s), dumps (~45 s).
  Then read `ue4ss/UE4SS.log`, `Mods/LhUE4SS/lhue4ss.log`, `Mods/LhUE4SS/bin/bridge.log`, `hooks-scan.txt`
  and the dumps, and add game-specific hooks from the game's own reflection.

## Target

- **The Midnight Walk** Steam appid 2863640, `TheMidnightWalk-Win64-Shipping.exe`, install folder `The Midnight Walk`,
  Win64 dir `The Midnight Walk/TheMidnightWalk/Binaries/Win64`, active game `pc-MidnightWalk`, loader UE4SS v4.0.0.

## Rules (13, generic `UE.*` contract)

| # | event | when | effect tag | intensity | fill/position | decay ms | cooldown ms |
|---|---|---|---|---|---|---|---|
| 1 | `UE.Damage` | dir >= 0.5 | `MidnightWalkDamageDirectional` | `clamp(0.35 + 0.65 * amount, 0.3, 1)` | ux,0.2,uz | 200 | 80 |
| 2 | `UE.Damage` | dir < 0.5 | `MidnightWalkDamageNoDirection` | `clamp(0.35 + 0.65 * amount, 0.3, 1)` | both | 200 | 80 |
| 3 | `UE.Death` | — | `MidnightWalkPlayerDeath` | `clamp(0.4 + 0.4 * amount, 0.4, 0.8)` | both | 700 | 1500 |
| 4 | `UE.Heal` | — | `MidnightWalkHealing` | `clamp(0.2 + 0.3 * amount, 0.15, 0.5)` | both | 400 | 400 |
| 5 | `UE.HeartBeat` | — | `MidnightWalkHeartBeat` | `0.40` | front | 200 | 400 |
| 6 | `UE.Darkness` | — | `MidnightWalkDarkness` | `0.30` | both | 100 | 400 |
| 7 | `UE.Shot` | side <= 0 | `MidnightWalkShotLeft` | `clamp(0.35 + 0.45 * power, 0.3, 0.85)` | front | 100 | 40 |
| 8 | `UE.Shot` | side > 0 | `MidnightWalkShotRight` | `clamp(0.35 + 0.45 * power, 0.3, 0.85)` | front | 100 | 40 |
| 9 | `UE.Grab` | side <= 0 | `MidnightWalkGrabLeft` | `0.40` | front | 200 | 100 |
| 10 | `UE.Grab` | side > 0 | `MidnightWalkGrabRight` | `0.40` | front | 200 | 100 |
| 11 | `UE.Slot` | front >= 0.5 | `MidnightWalkSlotFront` | `0.30` | front | 200 | 150 |
| 12 | `UE.Slot` | front < 0.5 | `MidnightWalkSlotBack` | `0.30` | back | 350 | 150 |
| 13 | `UE.Crouch` | — | `MidnightWalkCrouch` | `0.35` | both | 140 | 300 |

## Rebuild / re-tune

- Edit `mapping.json` (mod folder or repo root), copy into `<game>/The Midnight Walk/TheMidnightWalk/Binaries/Win64/ue4ss/Mods/LhUE4SS/mapping.json`,
  restart the game (the bridge reads the mapping at start).
- After `Scripts/main.lua` or `mapping.json` changes: re-copy into the game dir, then
  `./scripts/build_release.sh <version>` for a new asset.
- Offline mapping check: `python -m lhmodengine validate mapping.json`.

## Open items

- Discovery launch: confirm UE4SS loads, hook registration lines, dump files present.
- Add game-specific hooks (from the dump) for shot/reload/grab/interact/hit/death; replace provisional
  generic numbers after the first capture.
- Confirm TakeDamage firing (capture counts) - fall back to a game-specific health component hook.
