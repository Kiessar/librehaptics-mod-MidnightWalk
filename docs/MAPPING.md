# The Midnight Walk EventTap — mapping (0.1.0-beta)

`mapping.json` (LHFX v1.1, 13 rules -> 13 effect tags) for **The Midnight Walk** (`pc-MidnightWalk`, Steam appid 2863640).

First-pass original design: each rule fires one LHFX effect on one hook (`on`, plus optional `when` condition and `cooldown_ms`/`mutex`). Edit in the LH Mapper / LH Editor; verify offline with `python -m lhmodengine validate mapping.json` and `python -m lhmodengine dispatch mapping.json <Event> k=v --dry-run`.

## Rules

| # | event (`on`) | when | effect tag | effect name | bus | intensity | zone/fill | decay ms | cooldown ms | mutex |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | `UE.Damage` | dir >= 0.5 | `MidnightWalkDamageDirectional` | Damage from a direction | CRITICAL_IMPACT | `clamp(0.35 + 0.65 * amount, 0.3, 1)` | Torso/`ux,0.2,uz` | 200 | 80 | damage |
| 2 | `UE.Damage` | dir < 0.5 | `MidnightWalkDamageNoDirection` | Damage no direction | CRITICAL_IMPACT | `clamp(0.35 + 0.65 * amount, 0.3, 1)` | Torso/`both` | 200 | 80 | damage |
| 3 | `UE.Death` | — | `MidnightWalkPlayerDeath` | Player death | PLAYER_VITALS | `clamp(0.4 + 0.4 * amount, 0.4, 0.8)` | Torso/`both` | 700 | 1500 | — |
| 4 | `UE.Heal` | — | `MidnightWalkHealing` | Healing | PLAYER_VITALS | `clamp(0.2 + 0.3 * amount, 0.15, 0.5)` | Torso/`both` | 400 | 400 | — |
| 5 | `UE.HeartBeat` | — | `MidnightWalkHeartBeat` | Heartbeat | PLAYER_VITALS | `0.40` | Torso/`front` | 200 | 400 | — |
| 6 | `UE.Darkness` | — | `MidnightWalkDarkness` | Chase | CRITICAL_IMPACT | `0.30` | Torso/`both` | 100 | 400 | damage |
| 7 | `UE.Shot` | side <= 0 | `MidnightWalkShotLeft` | Left hand shot | WEAPON_RECOIL | `clamp(0.35 + 0.45 * power, 0.3, 0.85)` | HandLeft/`front` | 100 | 40 | — |
| 8 | `UE.Shot` | side > 0 | `MidnightWalkShotRight` | Right hand shot | WEAPON_RECOIL | `clamp(0.35 + 0.45 * power, 0.3, 0.85)` | HandRight/`front` | 100 | 40 | — |
| 9 | `UE.Grab` | side <= 0 | `MidnightWalkGrabLeft` | Left hand grab | UI_FEEDBACK | `0.40` | HandLeft/`front` | 200 | 100 | — |
| 10 | `UE.Grab` | side > 0 | `MidnightWalkGrabRight` | Right hand grab | UI_FEEDBACK | `0.40` | HandRight/`front` | 200 | 100 | — |
| 11 | `UE.Slot` | front >= 0.5 | `MidnightWalkSlotFront` | Item moved to slot (front) | UI_FEEDBACK | `0.30` | Torso/`front` | 200 | 150 | — |
| 12 | `UE.Slot` | front < 0.5 | `MidnightWalkSlotBack` | Item moved to slot (back) | UI_FEEDBACK | `0.30` | Torso/`back` | 350 | 150 | — |
| 13 | `UE.Crouch` | — | `MidnightWalkCrouch` | Crouch | ENVIRONMENT | `0.35` | Torso/`both` | 140 | 300 | — |

## Effect tags (LHFX `metadata.id`, `.lhfxpack` override keys)

| effect tag | hooks | bus | tags |
|---|---|---|---|
| `MidnightWalkDamageDirectional` | `UE.Damage` | CRITICAL_IMPACT | damage, directional |
| `MidnightWalkDamageNoDirection` | `UE.Damage` | CRITICAL_IMPACT | damage |
| `MidnightWalkPlayerDeath` | `UE.Death` | PLAYER_VITALS | death |
| `MidnightWalkHealing` | `UE.Heal` | PLAYER_VITALS | heal, vitals |
| `MidnightWalkHeartBeat` | `UE.HeartBeat` | PLAYER_VITALS | vitals |
| `MidnightWalkDarkness` | `UE.Darkness` | CRITICAL_IMPACT | darkness |
| `MidnightWalkShotLeft` | `UE.Shot` | WEAPON_RECOIL | weapon, fire |
| `MidnightWalkShotRight` | `UE.Shot` | WEAPON_RECOIL | weapon, fire |
| `MidnightWalkGrabLeft` | `UE.Grab` | UI_FEEDBACK | interaction, grab |
| `MidnightWalkGrabRight` | `UE.Grab` | UI_FEEDBACK | interaction, grab |
| `MidnightWalkSlotFront` | `UE.Slot` | UI_FEEDBACK | inventory |
| `MidnightWalkSlotBack` | `UE.Slot` | UI_FEEDBACK | inventory |
| `MidnightWalkCrouch` | `UE.Crouch` | ENVIRONMENT | movement |
