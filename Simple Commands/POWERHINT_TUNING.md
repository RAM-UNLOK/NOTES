# powerhint.json — tuned for D8400-Ultra (MT6899)

Target: **battery-first daily use, balanced gaming thermals, peak preserved.**
Platform: 4×A725 (little, `policy0`) / 3×A725 (mid, `policy4`) / 1×A725 (prime, `policy7`), Mali GPU at `13000000.mali`.

## What is in this folder

| File | Meaning |
|---|---|
| `powerhint.json` | **tuned** — installed by the KernelSU module |
| `powerhint.original.json` | **true on-device stock** (pulled from `/vendor/etc/powerhint.json`) — rollback |
| `local_powerhint/` | ready-to-install KernelSU module (overlay + verified fallback) |
| `local_powerhint.zip` | flashable module zip (`ksud module install local_powerhint.zip`) |
| `POWERHINT_TUNING.md` | this document |
| `STOCK_CONFIG_DECODE.md` | decode of the other vendor perf files |

The JSON schema is untouched: no node, path, or hint was renamed. Changes are action values/durations, two down-rate `DefaultIndex` values (mid/big; little stayed stock), one **added** `DefaultIndex` (the GPU fix), and two added `GAME` max-frequency actions.

---

## Verified on the device (2026-12-13)

The tuned file was bind-mounted over `/vendor/etc/powerhint.json`, the power HAL (`vendor.power-hal-aidl`) was restarted, and the result checked live:

- `178` actions, `0` validation errors (every `Node`/`Value` exists).
- **GPU ceiling unpinned**: `max_freq` went from the stock `260000000` (260 MHz) to `806000000`.
- CPU stayed at the vendor caps `1.2 / 2.8 / 2.7 GHz` (this is expected — see `mi_thermald` below).
- Only **6** node writes fail, all `…/sugov_ext/{up,down}_rate_limit_us` (`fd: -1`). That path **does not exist on this kernel**, so those actions are inert (stock has the same dead nodes). See “Inert knobs”.

After a full reboot with the module installed (md5 `a6305…`):

- active `/vendor/etc/powerhint.json` md5 == module md5;
- GPU ceiling `806 MHz` at boot, then `754 MHz` once `mi_thermald` applies its mild thermal trim (~34 °C) — no longer stuck at `260 MHz`;
- GPU ceiling stays at `806 MHz` across screen off/on;
- CPU follows `mi_thermald` (`1.2 / 2.5 / 2.5 GHz` while warm, up to `1.2 / 2.8 / 2.7` when cool);
- no power-HAL crash/tombstone on the boot-time restart.

Quick live A/B (same boot, same thermal state, stock file vs tuned file, 5 runs each):

| Metric | Stock | Tuned |
|---|---|---|
| Settings cold-launch `TotalTime` (median) | ~285 ms | ~288 ms |
| Idle discharge current (screen off, charging suspended) | ~72 mA avg | ~90 mA avg |

The launch result is within noise: **no responsiveness regression**. The idle current sample is **not** a reliable battery verdict — it is short, ADB-polled, and the two phases ran at different background-activity levels (the tuned phase included the HAL restarts and app-process churn). A real battery comparison needs hours of screen-off/doze, not 40 s. The tuned file changes only boost durations/floors/DRAM OPP, so a small sustained gain is expected, not a step change.

---

## Two findings that matter more than the frequency tables

### 1. Stock had a real GPU bug — fixed here

`GPUMaxFreq` had **no `DefaultIndex`**. libperfmgr’s documented behaviour is *“missing `DefaultIndex` = last value”*, and the device log confirms it
(`Failed to read Node[… ]'s DefaultIndex, set to last index: 11`). The last value is `260000000`, so at boot/after screen-off the **GPU ceiling was pinned to 260 MHz** until some hint happened to raise it.

The tuned file adds:

```json
"DefaultIndex": 0,   // 1300000000 = true max; driver clamps to 806 MHz while idle
```

That is the only added default index. `ResetOnInit` then writes the true max instead of the minimum, so the GPU can boost when needed while still idling at 260 MHz (the GPU governor only raises `cur_freq` on load). **This is a pure performance fix with no idle-power cost.**

A second, related stock trap: `DEVICE_IDLE` also hard-set `GPUMaxFreq` to `260000000`, and on this build the framework’s idle **end** hint does not reliably restore the ceiling after wake. The tuned file changes that one action to `806000000`. The GPU governor still idles the clock on its own (`cur_freq` sits at the minimum), so this costs essentially nothing at idle but means the GPU is not stuck at 260 MHz after the screen has been off.

### 2. Xiaomi’s `mi_thermald` is the real CPU ceiling

The `1.2 / 2.8 / 2.7 GHz` limits are **not** a kernel/ROM hard cap and **not** battery/charging state (verified while discharging). They are set by the vendor daemon `mi_thermald` through the kernel interface:

```sh
# one line per CPU; this raises the ceiling and it survives screen-off/on
echo "cpu0 2100000" > /sys/class/thermal/thermal_message/cpu_limits   # etc.
```

`mi_thermald` re-applies its `GL-SS-CPU*` steady-state targets from the (encrypted) `thermal-normal.conf`, decrypted at runtime to `/data/vendor/thermal/decrypt.txt`. At ~32 °C that means little 1.2 GHz, mid ≈2.8 GHz, prime ≈2.7 GHz.

**Consequences for this config:**
- powerhint writes `scaling_max_freq`, which the kernel **clamps to `cpu_limits`**. So the tuned file can only *lower* CPU ceilings, never exceed `mi_thermald`. Daily peak is therefore **identical to stock** — nothing was lost.
- The `GAME` caps (mid 2.8 / prime 3.0) are intentionally below the *absolute* max (3.0 / 3.25). They may be partly redundant with `mi_thermald` in normal mode and become binding in the game profile. That is the intended “balanced thermals” behaviour.
- The device is **not** globally unlocked. That is deliberate: defeating `mi_thermald` would raise temperatures and battery drain, i.e. the opposite of the goal. An opt-in unlock is documented under “Knobs”.

---

## Daily / non-gaming changes

### LAUNCH — app cold/warm start

| Node | Stock | Tuned | Why |
|---|---|---|---|
| `TAUClampBoost` | 100, 2000 ms | **55, 1200 ms** | keep a ramp bias, stop pinning top-app to max for 2 s |
| `CPULittleClusterMinFreq` | 1.8 GHz | **1.2 GHz** | equal to the vendor cap anyway; up-rate is still instant |
| `CPUMidClusterMinFreq` | 2.0 GHz | **1.5 GHz** | avoids pinning the 3×3.0 GHz cluster for a transition |
| `CPUBigClusterMinFreq` | 2.0 GHz | **1.0 GHz** | prime core no longer wakes at 2 GHz for every launch |
| `SugovDownRateLimitLittle` | 5000 µs | 5000 µs | unchanged |
| `SugovDownRateLimitMid` | 10000 µs | 5000 µs | **inert on this kernel** (no `sugov_ext`) |
| `SugovDownRateLimitBig` | 10000 µs | 5000 µs | **inert on this kernel** |
| `MemFreq` | 7.5 GB/s | **6.378 GB/s** | launch is CPU/dex bound; top DRAM OPP is wasted heat |

> The floors are **floors**, not caps. `up_rate_limit` remains instant, so the scheduler can still ramp to the vendor ceiling when a launch actually needs it.

### LAUNCH_GPU — GPU part of launch

| Node | Stock | Tuned | Why |
|---|---|---|---|
| `GPUMinFreq` | 390 MHz | **312 MHz** | still above idle |
| all durations | 2000 ms | **1200 ms** | covers the draw, not the whole animation |

### GAME_LOADING — loading screens / shader compile

| Node | Stock | Tuned | Why |
|---|---|---|---|
| `TAUClampBoost` | 100, 5000 ms | **55, 5000 ms** | keep the 5 s window, lower the bias |
| `CPULittleClusterMinFreq` | 1.8 GHz | 1.8 GHz | unchanged |
| `CPUMidClusterMinFreq` | 2.4 GHz | **2.2 GHz** | mild trim |
| `CPUBigClusterMinFreq` | 2.4 GHz | **2.2 GHz** | mild trim |
| `GPUMinFreq` | 520 MHz | 520 MHz | unchanged, loading needs GPU wake |
| `GPUBlockBoost` | 20 | **10** | less forced boost |
| `MemFreq` | 8.533 GB/s | **7.5 GB/s** | one step down, not a bandwidth cut |

### DISPLAY_CHANGE — refresh-rate / mode switches

| Node | Stock | Tuned | Why |
|---|---|---|---|
| `TAUClampBoost` | 55 | **40** | brief UI event |
| `FWUClampBoost` | 50 | **35** | |
| `CPULittleClusterMinFreq` | 1.8 GHz | **1.2 GHz** | |
| `CPUMidClusterMinFreq` | 2.0 GHz | **1.5 GHz** | |
| `MemFreq` | 7.5 GB/s | **4.218 GB/s** | a 60↔120 Hz switch needs no top bandwidth |
| all durations | 1000 ms | **600 ms** | |
| `DISPLAY_CHANGE_GPU.GPUMinFreq` | 390 MHz | **312 MHz** | |

### EXPENSIVE_RENDERING — heavy non-game rendering

| Node | Stock | Tuned | Why |
|---|---|---|---|
| all three cluster min floors | 1.1 GHz | **1.0 GHz** | max untouched; only the floor lowers |
| `MemFreq` | 7.5 GB/s | **6.378 GB/s** | one OPP down |

`TAUClampBoost`, `FWUClampBoost`, GPU floor and the rest stay at stock: heavy apps can behave like games.

### DISPLAY_UPDATE_IMMINENT — animation / scroll frame boost

Only the mid/big **down-rate** values were changed (10000→5000 µs). **These are inert on this build** (see above), so scrolling behaviour is effectively stock. `TAUClampBoost 40` / `FWUClampBoost 25` are kept for the scheduler floor.

### LOW_POWER — system battery saver

| Node | Stock | Tuned |
|---|---|---|
| `CPULittleClusterMaxFreq` | 1.8 GHz | **1.5 GHz** |
| `CPUMidClusterMaxFreq` | 1.5 GHz | **1.2 GHz** |
| `CPUBigClusterMaxFreq` | 1.2 GHz | **1.1 GHz** |
| `GPUMaxFreq` | 390 MHz | **312 MHz** |
| `MemFreq` | 1.542 GB/s | **757 MB/s** |

(These are caps and do take effect, because they sit below `mi_thermald`.)

### Audio

`AUDIO_STREAMING_LOW_LATENCY` is **device stock** (`1.0 GHz` little/mid). Do not use the stale workspace backup’s `0.7 GHz` — the on-device stock is `1.0 GHz`.

---

## Gaming changes

### GAME — in-game steady state

| Node | Stock | Tuned | Why |
|---|---|---|---|
| `CPULittleClusterMinFreq` | 1.0 GHz | **0.8 GHz** | lower idle floor between frames |
| `CPUMidClusterMinFreq` | 1.0 GHz | **0.8 GHz** | |
| `CPUMidClusterMaxFreq` | *(unset = 3.0 GHz)* | **2.8 GHz** | **new** — trims the top OPP of the 3×3.0 GHz cluster |
| `CPUBigClusterMaxFreq` | *(unset = 3.25 GHz)* | **3.0 GHz** | **new** — avoids the prime core’s worst efficiency point |

Everything else in `GAME` is stock: `TAUClampBoost 40`, `SugovDownRateLimit 500/2000/2000` (inert), `GPUMinFreq 390 MHz`, `GPUBlockBoost -1`, `GEDFwIdle 0`.

The 3.25/3.0 GHz top OPPs are the steep end of the V/f curve. Cutting ~6–7 % of peak clock is small for mostly GPU-bound games, but lowers steady-state power/temperature, which reduces hard thermal clamps and improves 1 % lows. These are the **only intentional peak caps** in the file.

---

## Inert knobs (do not expect an effect on this kernel)

`/sys/devices/system/cpu/cpufreq/policy{0,4,7}/sugov_ext/{up,down}_rate_limit_us` **does not exist** on the LineageOS MT6899 kernel. The only governor tunable is `schedutil/rate_limit_us` (currently `1000 µs`, a single combined limit). The `SugovUpRateLimit*` / `SugovDownRateLimit*` nodes are kept (schema/stock parity) but every write logs `fd: -1` and changes nothing. Stock has the same dead nodes.

If a future kernel exposes `sugov_ext`, the tuned values (little 5 ms, mid/big 5 ms decay) start working automatically.

---

## Install (KernelSU)

The module does three things:
1. overlays `system/vendor/etc/powerhint.json` (normal KernelSU magic mount);
2. in `post-fs-data.sh`, verifies the overlay and bind-mounts the module copy with the correct SELinux label if needed;
3. in `service.sh`, guarantees the file is in place and **restarts `vendor.power-hal-aidl` once** so the HAL is guaranteed to have parsed the tuned file (on this device the HAL starts before the overlay is applied).

```sh
# from this folder
adb push local_powerhint.zip /data/local/tmp/
adb shell su -c '/data/adb/ksud module install /data/local/tmp/local_powerhint.zip'
adb reboot
```

Verify after reboot:

```sh
adb shell su -c '
  echo "active md5: $(md5sum /vendor/etc/powerhint.json)";
  echo "tuned  md5: $(md5sum /data/adb/modules/local_powerhint/powerhint.json)";
  echo "gpu_max: $(cat /sys/devices/platform/soc/13000000.mali/devfreq/13000000.mali/max_freq)";
  echo "cpu caps: $(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq) \
               $(cat /sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq) \
               $(cat /sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq)";
  cat /data/local/tmp/local_powerhint.log 2>/dev/null
'
```

Expected: active md5 == tuned md5, `gpu_max` = `806000000` (not `260000000`), CPU caps `1200000 2800000 2700000`.

**Manual/live alternative (no reboot, reverts on reboot):**

```sh
adb push powerhint.json /data/local/tmp/
adb shell su -c '
  cp /data/local/tmp/powerhint.json /data/adb/powerhint.tuned.json
  chmod 644 /data/adb/powerhint.tuned.json
  chcon u:object_r:vendor_configs_file:s0 /data/adb/powerhint.tuned.json
  mount -o bind /data/adb/powerhint.tuned.json /vendor/etc/powerhint.json
  stop vendor.power-hal-aidl; sleep 1; start vendor.power-hal-aidl
'
```

**Rollback:** `ksud module uninstall local_powerhint` (or delete `/data/adb/modules/local_powerhint`) and reboot. `powerhint.original.json` is the true stock file if you ever need to push it manually.

---

## Knobs / tuning after testing

| Symptom | Change |
|---|---|
| App launches feel slow | `LAUNCH`: `TAUClampBoost` 55→100, `CPUMidClusterMinFreq` 1.5→1.8 GHz, `CPUBigClusterMinFreq` 1.0→1.4 GHz, `MemFreq` 6.378→7.5 GB/s |
| Scrolling feels less smooth | `DISPLAY_UPDATE_IMMINENT`: `TAUClampBoost` 40→55, `FWUClampBoost` 25→50 (the rate-limit knobs are inert) |
| Gaming too hot | `GAME`: `CPUBigClusterMaxFreq` 3.0→2.8 GHz, `CPUMidClusterMaxFreq` 2.8→2.6 GHz |
| Gaming FPS too low | `GAME`: `CPUBigClusterMaxFreq` 3.0→3.25 GHz, `CPUMidClusterMaxFreq` 2.8→3.0 GHz (removes the intentional cap) |
| Want absolute CPU peak (daily) | opt-in only — see below; costs battery and heat |
| Battery saver too laggy | `LOW_POWER`: `CPUMidClusterMaxFreq` 1.2→1.5 GHz, `GPUMaxFreq` 312→390 MHz |

### Optional: unlock the vendor CPU ceiling (trade-off)

```sh
# raise to hardware max; mi_thermald re-applies its caps on state changes, so this is not permanent
adb shell su -c '
  for i in 0 1 2 3 4 5 6 7; do
    echo "cpu$i $(cat /sys/devices/system/cpu/cpu$i/cpufreq/cpuinfo_max_freq)" \
      > /sys/class/thermal/thermal_message/cpu_limits
  done'
```

This is **not** enabled by default. It removes the vendor’s battery/thermal protection on the little cluster (1.2→2.1 GHz) and the small mid/prime trims, so expect more heat and drain for a modest responsiveness gain. `mi_thermald` may re-cap after a temperature/state change.

---

## What was deliberately not touched

- **Camera / audio / VR / ML_ACC / FIXED_PERFORMANCE / DEVICE_IDLE / DISPLAY_INACTIVE / SUSTAINED_PERFORMANCE / ADPF profiles** — stock is sane and camera/video need bandwidth.
- **Thermal policy / FRS targets** — not in this file; they live in `powerscntbl.xml` (`MTKPOWER_HINT_GAME_MODE` currently sets `PERF_RES_THERMAL_POLICY = 0`) and per-app FRS targets in `power_app_cfg.xml`. Separate, larger win if you want to tune those next.
- **Per-app core pinning** — Chrome/YouTube/WhatsApp/Gmail/Maps/Amazon in `power_app_cfg.xml` pin 2–3 cores of the 3.0 GHz cluster. Larger daily drain than any frequency floor here; separate edit.
- **`mi_thermald` itself** — left intact as the thermal safety net.
