---
name: home-assistant
description: Fast path and entity map for controlling or querying John's Home Assistant via MCP (lights, apartment modes, locks, vacuum, air purifier, presence, media). Use for ANY Home Assistant request.
---

# Home Assistant

## Fast path (1–2 calls)

1. **Skip `GetLiveContext` and `search__search` for modes, individual bulbs, locks, vacuums, or sensors.** `homeassistant__GetLiveContext` only sees 6 exposed light groups/scenes (`light.kitchen_lights`, `light.bathroom_lights`, `light.bedroom_lights`, `scene.alarm`, `scene.lights_out`, `scene.shaving`), so searching it for `input_boolean.*` modes wastes turns.
2. **Use `homeassistant__call_action` directly for actions** (read its MCP schema if lazy-loaded, then call with `action`, `target`, and optional `data`).
3. **Use `homeassistant__render_template` for state lookups or readback** in a single Jinja2 template (for example `{{ states('input_boolean.cooking_mode') }}`).
4. **Never call toggle scripts (`script__toggle_cooking`, `script.toggle_hobby`, `script.toggle_dad_eating`) when asked to turn a mode ON or OFF.** Use idempotent `input_boolean.turn_on` / `input_boolean.turn_off` directly via `homeassistant__call_action` — no state pre-check or accidental flip.
5. **Exception — `input_boolean.meditation_mode`:** Meditation mode has no state-change automation; its lighting, mode-clearing, and `automation.living_room_presence_lighting` toggle live in `script.toggle_meditation`. Check `states('input_boolean.meditation_mode')` via `render_template` first and call `script.toggle_meditation` only if a change is needed.
6. **Use guarded routine scripts instead of raw scenes** when clearing modes or leaving:
   - `script.departing_home` (guards `cleaning_mode` and `babysitter_mode` before `script.reset_all_modes` + `scene.lights_out`)
   - `script.lock_down` (resets modes, locks front door, turns off lights/TV, enables `input_boolean.alarm_enabled`)
   - `script.reset_all_modes` (automation-disable sandwich so mode OFF handlers do not flash lights)

## Verified entity map

### Apartment modes (`input_boolean.*`)

Control with `input_boolean.turn_on` / `input_boolean.turn_off` (except `meditation_mode`):

- `input_boolean.cooking_mode` ("cook mode" / "cooking mode") — bright kitchen task lighting (`scene.cooking`); protects kitchen lights from presence-off and `tv_time`
- `input_boolean.hobby_mode` — bright living room project lighting
- `input_boolean.dad_eating_mode` ("eat mode" / "eating mode") — cozy living room dining (`script.eating`); protects living room from presence-off and `tv_time`
- `input_boolean.charlie_eating_mode` — island bulb only (`script.charlie_eating`)
- `input_boolean.working_mode` — bedroom lights (`scene.working`), bypasses bedroom-bathroom presence-off
- `input_boolean.bathing_mode` — dim warm bathroom (`scene.bathing`), bypasses bathroom presence-off
- `input_boolean.cleaning_mode` — all lights 100% 6500K (except laundry), disables presence automations
- `input_boolean.babysitter_mode` — soft warm kitchen + living room, disables presence and blocks `departing_home`
- `input_boolean.lights_out_mode` — keeps kitchen + living room dark, blocks presence lighting
- `input_boolean.sexy_time_mode` — bedroom `scene.sexy_time` + Hania Rani on `media_player.bedroom_3`
- `input_boolean.camera_mode` — full-brightness living room floor lamp (`light.living_room_light`) while camera is active
- `input_boolean.tv_mode` — synced with Apple TV (`automation.tv_mode_auto`)
- `input_boolean.meditation_mode` — use `script.toggle_meditation` (see fast path #5)

### Presence and utility (`input_boolean.*`)

- `input_boolean.charlie_presence` (or `script.charlies_home` / `script.charlies_away`)
- `input_boolean.alarm_enabled`
- `input_boolean.door_lock` (synced with `lock.nuki_smart_lock`)

### Lights and switches

- **Kitchen:** `light.kitchen_lights` (`light.island_bulb`, `light.sink_bulb`, `light.hue_lightstrip_plus_1`), `light.island_lights` (`island_bulb`, `sink_bulb`), `switch.kitchen_counter_switch`, `group.kitchen_all`
- **Living room:** `light.living_room_lights` (`light.living_room_light`, `light.living_room_overhead_thread`; group `light.living_room_overhead_light`)
- **Bedroom:** `light.bedroom_lights` (`light.bedroom_lamp`, `light.bedroom_overhead_left`, `light.bedroom_overhead_right`), `light.dad_s_overhead_lights`
- **Bathroom:** `light.bathroom_lights` (`light.bathroom`, `light.bathroom_lamp`), `light.bathroom_strip`
- **Other:** `light.charlie_s_shapes`, `switch.laundry_room_switch`, `switch.sound_machine_outlet`

### Devices, media, scripts, and scenes

- **Lock:** `lock.nuki_smart_lock` (`lock.lock` / `lock.unlock`)
- **Vacuum (`vacuum.roborock_q5_max`):** `script.clean_charlies_room`, `script.done_shaving`, `script.vacuum_all_rooms`, `script.vacuum_non_charlie_rooms`, `script.vacuum_non_dad_rooms`, `script.vacuum_common_areas`
- **Air purifier:** `fan.airversa_ap2_1120_airpurifier`, `select.airversa_ap2_1120_air_purifier_mode`, `script.airversa_purge`
- **Media:** `media_player.living_room_appletv`, `media_player.living_room`, `media_player.bedroom_3`
- **Lighting routines & scenes:** `script.bedroom_lights`, `script.bathroom_lights`, `script.kitchen_chill`, `script.good_morning`, `script.tv_time`, `script.winding_down`, `script.arriving_home`, `scene.alarm`, `scene.shaving`, `scene.lights_out`, `scene.cooking`

## Source repo

For editing automations, scripts, or entity exposure rather than runtime control, inspect `~/dev/src/playground/home-assistant` (`config/configuration.yaml`, `config/scripts.yaml`, `config/automations/`, `config/exposed_entities.yaml`).
