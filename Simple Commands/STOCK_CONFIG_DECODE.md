# Stock MTK power config — decoded reference (target: Dimensity 8400-Ultra / MT6899)

Purpose: baseline understanding before rewriting `powerhint.json`.
All frequencies are **kHz** unless stated. Temperatures are **millidegrees C**.
"c0 / c1 / c2" = MTK cluster 0 / 1 / 2.

---

## 1. Target hardware baseline

| Item | Value |
|---|---|
| SoC | MediaTek Dimensity 8400-Ultra (MT6899), TSMC N4 |
| CPU | 8x Cortex-A725, all-big-core, no A5xx |
| c0 (cpu0-3) | 4x A725, max 2,100,000 kHz (2.1 GHz), 256 KB L2/core |
| c1 (cpu4-6) | 3x A725, max 3,000,000 kHz (3.0 GHz), 512 KB L2/core |
| c2 (cpu7) | 1x A725, max 3,250,000 kHz (3.25 GHz), 512 KB L2 |
| GPU | Mali-G720 MC7, max 1,300,000 kHz |
| RAM | LPDDR5X (~8533 MT/s, devfreq OPP table decides real steps) |
| Policies | 3 clusters → policy0 / policy4 / policy7 on a clean D8400 kernel |

Why this matters for tuning:
- There is **no low-power little core**. c0 (2.1 GHz A725) is the "efficiency" cluster, and it is already
  strong. Daily work should live there; c1 is the sustained-perf cluster; c2 is a burst core.
- Pinning c1 to 2.85–3.0 GHz "for smoothness" costs a lot of energy for very little perceived gain.
- The prime core at 3.25 GHz is the least efficient operating point (top of the V/f curve). Use it for
  short bursts (launch, load, scene change), not as a floor.
- All-big-core → thermal density is high; sustained gaming is won by *capping* clocks + a sane thermal
  target, not by unlocking them.

### Donor-SoC caution
The `.rc` file exposes **policy0/4/6/7** and `powerscntbl.xml` / `cameraopt_perf.json` contain 3,350,000 kHz,
3,148,800 kHz, 3,052,000 kHz and a 4th "titanium" cluster (`0x4080_4300`). A real D8400 is 4/3/1 with a
3.25 GHz top, so those files were inherited from a 4-cluster, 3.35 GHz-class MTK (D8300/D9300 family).
Consequences on your device:
- every `3,350,000` behaves as "unlimited" (clamped to 3,250,000);
- `"titanium"` writes land on a nonexistent cluster and are no-ops;
- but the *floors* (2.1 / 2.85 / 3.0 GHz) are real and are being applied → this is why stock feels snappy
  and drains fast.

---

## 2. The "sysfs index" / PERF_RES resource-id encoding

Every MTK powerhal action is `(resource_id, value)`. The 32-bit id is a bitfield, not an address:

```
0x 00 40 00 00
   │  │  │  └── bits 7-0    : instance / cluster (0,1,2 ...)
   │  │  └───── bits 15-8   : sub-block / field (0x40=max flag+field, 0x83=uclamp, ...)
   │  └──────── bits 23-16  : module group (0x40 cpu-freq, 0x00 cpu-freq min, 0x83 sched, ...)
   └─────────── bits 31-24  : top module (0x00 cpu, 0x01 dram, 0x02 fps, 0x03 thermal, ...)
```

Practical rule for CPU frequency/core ids verified from the supplied files:

| id | meaning |
|---|---|
| `0x00400000` | CPUFREQ **MIN** cluster 0 |
| `0x00404000` | CPUFREQ **MAX** cluster 0 (`+0x4000` = max) |
| `0x00400100` | CPUFREQ MIN cluster 1 |
| `0x00404100` | CPUFREQ MAX cluster 1 |
| `0x00400200` | CPUFREQ MIN cluster 2 |
| `0x00404200` | CPUFREQ MAX cluster 2 |
| `0x00800000` / `0x00804000` | CPUCORE MIN / MAX cluster 0 |
| `0x00800200` / `0x00804200` | CPUCORE MIN / MAX cluster 2 |
| `0x00410000` | CPUFREQ CCI freq mode |
| `0x00414000` | CPUFREQ PERF_MODE |
| `0x01000000` | DRAM OPP MIN (**index**, 0 = top OPP) |
| `0x01408300` | SCHED UCLAMP_MIN top-app (0-100) |
| `0x01404300` | SCHED PREFER_IDLE top-app |
| `0x01404400` | SCHED PREFER_IDLE foreground |
| `0x01438400` / `0x01438500` | SCHED UTIL up-rate-limit us, c1 / c2 |
| `0x01438700` / `0x01438800` | SCHED UTIL down-rate-limit us, c1 / c2 |
| `0x01404100` | SCHED BOOST |
| `0x0143c000` | SCHED ISOLATION cpu mask |
| `0x01c3c100` | PM_QOS CPUIDLE MCDI enable |
| `0x02020000` | FPSGO FBT BHR OPP |
| `0x0201c000` / `0x0201c100` | FSTB soft FPS lower / upper |
| `0x03000000` | THERMAL POLICY selector |
| `0x00c00000` | GPU freq level (min) |
| `0x01810000` | AI APUSYS IPU-IF boost |

Other id families seen in `power_app_cfg.xml` (per-app only, not needed in powerhint.json):
`0x02064a00/b00/c00` = FPSGO game-policy CPU/RF caps + enable, `0x01404100` sched boost,
`0x00c0c200` / `0x00c0c300` = GED opaque tuning words (not frequencies).

Qualcomm-style `0x40xx_xxxx` ids (cameraopt / schedboost QCOM groups) are a *different* namespace
(MSM_PERFORMANCE opcodes) used by Xiaomi's camera/perf daemon; they do not belong in an MTK
powerhint.json.

---

## 3. File-by-file

### 3.1 `powerscntbl.xml` — stock scenario → resource table (the real baseline)

This is the most important file: it is what MTK powerhal does today for named scenarios.

| Scenario | c0 min | c1 min | c2 min | Other actions | Read |
|---|---|---|---|---|---|
| ACT_SWITCH | 1.0 G | 2.1 G | 2.2 G | uclamp TA 100 | app switch |
| PACK_SWITCH | 1.3 G | **3.0 G** | **3.25 G** | uclamp TA 100 | **pins c1 to max on every recents/app switch** |
| HOT_LAUNCH | – | – | max 3.25 G | – | 2nd-stage launch |
| LAUNCH | (empty) | | | | Google hint, left to others |
| PROCESS_CREATE | – | – | – | perf_mode 1, uclamp 100, hold **6000 ms**, task_turbo 15, runnable_boost 0 | **6 s of pinned-high per process create** |
| APP_ROTATE | 1.7 G | 2.7 G | 2.8 G | max 1.9/2.7/3.0, perf_mode 1, FPSGO thrm off, DRAM opp 1, uclamp 100 | rotation |
| PMS_INSTALL | 1.8 G | 2.85 G | 3.0 G | perf_mode 1, thrm off, DRAM 1, uclamp TA+FG 100, prefer_idle FG, screen-off state 2 | install |
| AUDIO_POWER_DL/UL | 0.4 G | – | – | screen-off state 1 | audio |
| AUDIO_LATENCY_UL | 1.0 G | 1.0 G | – | screen-off state 1 | low-latency audio |
| AUDIO_ROUTING | 1.5 G | 1.0 G | – | screen-off state 1 | route change |
| UX_MOVE_SCROLLING | – | 0.6 G | – | max c1 2.2 G, uclamp 25 | light scroll |
| GAME_LOADING | 2.0 G | 2.85 G | 3.25 G | DRAM opp 0 | load screen |
| UX_SCROLLING | – | 1.1 G | 1.1 G | max c1/c2 3.0 G, uclamp 40 | **floors prime to 1.1 GHz + allows 3.0 on c2 while scrolling** |
| UX_SCROLLING_COMMON | – | – | – | SBE rescue 50, dy-frame 3, scroll cnt 6, runnable boost 0, prefer_idle TA 1, up/down rate limit 0 | instant up *and* instant down |
| UX_SCROLLING_COMMON_MASK | – | – | – | same + TA mask `0x70` (cpu4-6) | scroll tasks on c1 only |
| GAME_MODE | – | – | – | FPSGO by-pid, FSTBv2, rescue, **thermal policy 0**, core_ctl off, GCC 2, VIP 2, force perf min 50, touch boost 0, DPT 0, t_up 150, affinity 2 | **thermals disabled in game** |
| FRS_ACT | – | – | – | cfp 0, minitop heavy 101 (off), ceiling 1, C-minfreq 1, DRAM thermal hint | frame-rate stabiliser on |
| SF_LOW_POWER_MODE | – | – | – | PELT halflife 32 | SurfaceFlinger idle |
| SCENE_TRANSITION | 2.0 G | 2.85 G | 3.25 G | DRAM 0 | same as game loading, for transitions |
| PROCESS_CREATE_PERF_MODE | – | – | 3.35 G | perf_mode 1, uclamp 100, hold 6000, task_turbo 15, runnable 0 | |
| PROCESS_CREATE_PERF_MODE_GAME | – | – | 3.35 G | + DRAM 0, EXT_HINT 55 for **30000 ms**, turbo 15 | 30 s of extra boost per game process create |
| PROCESS_CREATE_BALANCE_MODE_GAME | – | – | – | perf_mode 1, DRAM 0, uclamp 100, hold 6000, EXT 55/30000 | |
| UNZIP_BOOST_MODE | 2.0 G | 2.85 G | 3.25 G | CCI freq 1 | |
| EXT_LAUNCH_FOR_GAME | – | – | – | BHR opp 31, DRAM 2, uclamp 40, perf_mode 1 | |
| CAMERA_MODE | – | – | – | FPSGO by-pid, separate AA, GCC 2, margin -5, QR, camera window 1000 ms, uclamp… | |
| MIUI_HINT_SCROLLING | – | – | – | custom res 1 = 0 | |

Battery-relevant observations
1. **PACK_SWITCH is the single worst daily entry**: every app/recents switch pins the 3x3.0 GHz cluster
   to 3.0 GHz and the prime to 3.25 GHz for a UI animation.
2. **PROCESS_CREATE holds 6 s** with `perf_mode 1` + uclamp 100 → every cold start (and many background
   starts) keeps clocks high long after the screen is drawn.
3. **UX_SCROLLING floors the prime core at 1.1 GHz and allows it to 3.0 GHz**; scrolling should be served
   by c0/c1.
4. **GAME_MODE turns thermal policy off** (`0`) and disables core_ctl → hottest possible steady state,
   which then gets throttled by the kernel/PPM anyway (bad FPS consistency + heat).
5. `SCENE_TRANSITION` and `GAME_LOADING` both floor all three clusters at 2.0/2.85/3.25 → fine for 200 ms,
   expensive if the window is long.

### 3.2 `UniperfHintMapsConfig.xml` — which hints actually fire

This is the routing layer: uniperf → MTK powerhint **numeric ids**. It tells us exactly which ids your
`powerhint.json` must contain to matter on this ROM:

| Trigger | MTK hint id | Duration |
|---|---|---|
| App launch (main) | **21** | 5000 ms |
| Game launch | **54** | 5000 ms |
| Short launch (0.6 s) | **23** | 600 ms |
| Fast launch | **22** | 2000 ms |
| Hot boost | **22** | 3000 ms |
| Resume | **23** | 400 ms |
| Scroll (heavy / medium / light) + drag | **900** | 3000 ms |
| Touch-up | **911** | 1000 ms |
| Ticket scenario | **910** | 3000 ms |
| SpeedUI type 1 | **1013** | 2000 ms |
| SpeedUI type 2 / 11 | **912** | 2000 ms |
| Process create, no PPB | **1010** | 5000 ms |
| Hot launch, no PPB | **1012** | 3000 ms |

(`0x1081`/`0x1082`/`0x1080`/`0x1087`/`0x1085`/`0x1086`/`0x11A0` are uniperf-side ids; `type` selects the
sub-hint. qcom/xring targets in the same file are irrelevant here.)

Implication: tuning ids **21, 22, 23, 54, 900, 910, 911, 912, 1010, 1012, 1013** changes real behaviour;
anything else is dead weight unless the framework calls it.

### 3.3 `schedboost_config.xml`

- `scene_groups` maps Android/jank scene **codings** (258/272/297/312/467/501/841/…) to internal
  `hintId` + `mode` (e.g. animations → hint 11 mode 4, unlock → 2/5, notification panel → 1/6,
  clear recents → 10/11). These feed the schedboost service, which then raises one of the uniperf hints.
- QCOM `ConfigGroup`s (MSM_PERFORMANCE opcodes) — present but inert on MTK:
  `0x40804000/0x40804100/0x40804300` = max big/little/titanium, `0x40800000/0x40800100/0x40800300`
  = min big/little/titanium, `0xFFF` (4095) = "no cap", `0x40C00000` = sched boost,
  `0x42804000` = GPU min power level, `0x42C20000` = bus boost flag.
- MTK group **decoded**:
  | id | value | meaning |
  |---|---|---|
  | `0x00400000` | 1,800,000 | c0 floor 1.8 GHz |
  | `0x00400100` | 2,000,000 | c1 floor 2.0 GHz |
  | `0x00400200` | 2,000,000 | c2 floor 2.0 GHz |
  | `0x01438400` / `0x01438500` | 100 us | up-rate limit c1/c2 = ramp fast |
  | `0x01404100` | 1 | sched boost on |
  | `0x01404300` | 0 | prefer_idle TA off |
  | `0x01404400` | 1 | prefer_idle FG on |
  | `0x00c00000` | 35 | GPU level floor (low, i.e. no GPU boost) |
  | `0x00c0c200` / `0x00c0c300` | 18743356 / 771 | GED opaque words |
- `MTK_GAME_POLICY_OPEN_LIST`: `0x02064a00`=3.0 GHz, `0x02064b00`=2.8 GHz, `0x02064c00`=1
  → FPSGO game-policy CPU cap 3.0 / RF cap 2.8, enabled.

Note: this file boosts **c0 1.8 G + c1 2.0 G + c2 2.0 G simultaneously** on every "boost scene" —
that is a lot of floor for a tap/scroll.

### 3.4 `power_app_cfg.xml` (93 packages, 1787 lines)

Structure: `Package → Activity → FPS value → WINDOW mode → [data cmd, param1]`, applied as extra hints
when that app/window is foreground. FPS-specific blocks (60/90/120/Common) stack on top of Common.

Categories
- **~80 games** (Tencent, miHoYo, Krafton, Riot, Garena, NetEase, Gameloft, …)
- **daily apps**: `com.miui.home`, `com.android.settings`, `com.miui.securitycenter`, `com.twitter.android`,
  `com.spotify.music`, `com.whatsapp`, `com.google.android.gm`, `com.google.android.apps.maps`,
  `com.google.android.youtube`, `com.android.chrome`, `com.amazon.mShop.android.shopping`,
  `com.mi.globalbrowser`, `com.google.android.googlequicksearchbox:search`
- **benchmarks**: Antutu (full), AndroBench, Ludashi → these disable throttling and enable MPBE.

Recurring game patterns (what stock considers "balanced")
- PUBG family: cap c0 **1.6 G**, c1 **2.7 G**, c2 **2.8 G**, GPU max level **39** (strong GPU cap),
  FBT C2-cap 2.0/2.2, R2-cap 2.6, affinity 6, heavy/second masks `240` (cpu4-7), VIP 2 mask 7,
  engine cooler on, FRS target **44.5 °C**, FPS margin -3/-4/-8.
- MLBB: thermal policy **0**, core_ctl off, DRAM ceil 3, GPU max 25; 120 fps block: affinity 6,
  masks 240/127, VIP 2 mask 7.
- Wild Rift: c0 1.9 / c1 3.0 / c2 3.2, GPU 25, DRAM ceil 1, minitop off, affinity 4.
- Wuthering Waves: thermal **3**, FRS **47 °C**, GPU max **21**, reclaim 1, cfp 0,
  c0 1.7 / c1 2.9 / c2 3.0, C2-cap 2.3/2.4, R2-cap 2.5/2.6, CM big cap 100, CM tdiff 30 s.
- CODM (3 packages): thermal 3, FRS **47.5 °C**, MAGT thermal-aware 13, bat avg/max current 1000/1500,
  GBE2 on.
- Genshin / HSR: thermal 3, FRS 47 °C, GPU reclaim 1, minitop off, MCDI off.
- Diablo / Arena Breakout: thermal 1, FPSGO ceiling + GCC (2.3/2.75 GHz limits).
- Minecraft: GPU GED margin 20, rescue 100.
- 90/120 fps blocks mostly adjust affinity (1/3/6), expected FPS margin (-3/-4/-8), masks, VIP.

Daily-app anti-pattern: Chrome / YouTube / WhatsApp / Gmail / Maps / Amazon all set
`CPUCORE_MIN_CLUSTER_1 = 2` and `MAX = 3` → they **pin two-to-three 3.0 GHz cores** for a chat list or a
video. This is a bigger daily drain than any frequency floor, because core count costs idle power.

### 3.5 `nnapi_powerhal.json`

| Profile | Actions | Read |
|---|---|---|
| `fast_single_answer` | c0 min **and** max 2.1 G, c1 min **and** max **3.2 G** (clamps to 3.0 = full pin), DRAM 0, isolate 128 (bit7 = prime), uclamp 100, FSTB soft 60/60, BHR 31, up-rate 0, down 40 ms, MCDI 0, CCI 1, prefer_idle TA | latency profile: pins everything |
| `sustained_speed` | DRAM 4, uclamp **128**, thermal policy **8** | long-run ML |
| `compilation` | perf_mode 1, DRAM 0, uclamp 100, BHR 31 | NNAPI compile |
| `baseline` | APUSYS IPU-IF 0 | |
| `cpu_cluster` | little `15` = cpus 0-3, big `112` = cpus 4-6, ultra `0` | confirms 4/3/1 topology |

Only relevant when an app uses NNAPI/ML. Worth keeping stock; no powerhint.json change needed.

### 3.6 `MispeedMapConfig.json`

Three-point **speed ladder** per core type (level0 highest → level2 lowest), used by the mispeed/boost
ceiling logic.

- `mt6899` (your SoC entry): big `[2,400,000 / 1,800,000 / 1,200,000]` = **80 / 60 / 40 %** of 3.0 GHz,
  little `[1,600,000 / 1,200,000 / 800,000]` = **76 / 57 / 38 %** of 2.1 GHz.
  → stock considers "normal" big-core operation to be ~1.8 GHz, not 3.0. Useful sanity check: your
  floors of 2.85–3.0 GHz in powerscntbl are far above the vendor's own "high" rung.
- `mt6897` (D8300) identical ladder → confirms these SoC entries are shared mid-range values.
- Other families (xring/qcom/sprd/`yili`/`zephyr`/…) irrelevant; some are absolute MHz with GPU in Hz
  (`gpu_freq_value` e.g. `1200000000`) and DDR in MT/s (`ddr_freq_value` `[9600, 6400, 4200]`).

### 3.7 `cameraopt_perf.json` (camera only)

- `CLUSTER_OPCODE_INFO`: cluster0 = little (`max 0x40804100 / min 0x40800100`), cluster1 = big
  (`0x40804000 / 0x40800000`), cluster2 = plus (`0x40804200 / 0x40800200`); a 4th "titanium" pair
  `0x40804300 / 0x40800300` is used in `perf_params` → donor 4-cluster SoC.
- Thermal levels `[min,max]` per level 0-3:
  - c0: 2265/2265 → 1689/2265 → 1132/1920 → 1017/1689 MHz
  - c1: 3148/3148 → 2841/3148 → 2035/2956 → 2035/2841
  - c2: 3052/3052 → 2688/3052 → 2035/2937 → 2035/2688
  - gpu max level 2 → 3 → 4 → 5
- Snapshot capture: GPU max level **2**, cpuctl shares 4096/4096, kswapd/kcompactd affinity **127**
  (cpu0-6, prime excluded), bus DCVS DDR 4,224,000 kHz, L3 2,035,200 kHz, LLCC 1,066,000 kHz,
  `SCHED_UP_DOWN_MIGRATE_LITTLE = 1310750` = `0x0014_001E` (up 20 / down 30), target-load thresholds
  `100` %, background share 512.
- `mivi_reset_platforms`: GPU max & min level **11**.
- Conclusion: camera-only, donor clock plan. **Do not copy these numbers into powerhint.json.**

### 3.8 `vendor.mediatek.hardware.mtkpower@1.0-init.rc.txt`

Almost entirely `chown/chmod` of nodes (i.e., an inventory of knobs powerhal is allowed to write) plus
4 property-triggered VM writes (swappiness, drop_caches, extra_free_kbytes, watermark_scale_factor).

Relevant node inventory:
- cpufreq: `policy0/4/6/7 scaling_min_freq|max_freq`, `sugov_ext/{up,down}_rate_limit_us`,
  `schedutil/up|down_rate_limit_us`, `cpufreq_cci_mode`.
- EAS/uclamp: `/dev/cpuctl/*/cpu.uclamp.{min,max,latency_sensitive}`,
  `/dev/stune/*/schedtune.{boost,prefer_idle,uclamp.min,max}`,
  `/proc/perfmgr/boost_ctrl/eas_ctrl/*` (perfserv_* boost/uclamp, migrate cost, prefer_idle, sched_boost).
- core control: `cpu4/7 core_ctl/*` (offline_throttle_ms, btask_up_thresh, thermal_up_thres, cpu_tj_*),
  `mtk_core_ctl/policy_enable`.
- perfmgr: `syslimiter_*`, `perfserv_iso_cpu`, `touch_boost/*` (boost_opp_cluster_0/1/2, duration,
  boost_ta/fg, idleprefer, deboost_when_render), CFP knobs.
- FPSGO: `mtk_fpsgo/parameters/*` (bhr_opp, bhr, floor_bound, kmin, variance, cfp_*),
  `/sys/kernel/fpsgo/fbt/*` (boost_ta, boost_VIP, RT_prio1-3, group_by_lr, heavy_group_num,
  second_group_num), `fstb/*` (fstb_soft_level, fstb_tune_dfps_ceiling, fstb_fps_list),
  `minitop/*`, `composer/*`, `xgf/*`, `eara/*`.
- GED/GPU: `total_gpu_freq_level_count`, `custom_boost_gpu_freq`, `custom_upbound_gpu_freq`,
  `gpu_boost_level`, `fw_idle`, `dvfs_margin_value`, `dvfs_loading_mode`,
  `timer_base_dvfs_margin`, `loading_base_dvfs_step`, `mali0/power_policy`.
- thermal: `thermal_message/boost`, `kernel/thermal/sports_mode`, `thermal_hint`.
- peak power / battery: `/proc/ppb/peak_power_mode`, `/proc/ppb/ppb_cg_min_power`,
  `low_battery_protect_ut/stop`, `mtk_batoc_throttling/battery_oc_protect_ut/stop`.
- MAGT: thermal_aware_threshold, fpsdrop_aware_threshold, advice_bat_avg/max_current,
  targetfps_throttling_temp.
- C2PS (camera scheduling), cpuidle/mcdi, APU, IO (`clkscale_control`), NET (`setCAM`, `twt_smart_sta`).

Takeaway: the ROM already exposes every knob we need (per-cluster min/max, uclamp, rate limits, GPU level,
DRAM OPP, fpsgo ceilings, thermal hint). A powerhint.json rewrite does not require new permissions.

---

## 4. How it all flows (logic)

1. **Touch / scroll / app switch** → schedboost `scene_groups` → uniperf hint (0x1080/0x1087/0x1085) →
   MTK id **900 / 911 / 910** (2-3 s) → powerhint actions.
2. **App launch / process create** → uniperf 0x1081 type 1 → MTK **21** (5 s); framework also fires
   `MTKPOWER_HINT_PROCESS_CREATE` (perf_mode + 6 s hold). Game launches → **54** and, for process create,
   EXT_HINT 55 for **30 s**.
3. **Per-app overrides** (`power_app_cfg.xml`) are applied on top (CPU caps, GPU level caps, FPSGO
   tuning, thermal policy, FRS target) while the app/window is foreground.
4. **FPSGO** then does continuous closed-loop control (BHR OPP, ceiling, rescue, GCC, VIP/affinity) and
   may override the hint floors — so a hard `MIN_FREQ` in a hint competes with FPSGO's ceiling logic.
5. **Thermal** (PPM + `thermal_hint` + FRS) caps clocks/temperature. If a hint disables thermal policy
   (`0`), the kernel still has PPM/thermal zones, so you get heat first, then a hard clamp → unstable FPS.
6. **EAS/schedutil** uses uclamp_min from cpuctl (TA/FG/BG) — a cleaner lever than hard min freq, because
   it lets the governor choose the OPP instead of pinning it.

Consequences for tuning:
- Prefer **uclamp_min** (ramp hint) over **CPUFREQ_MIN** (pin) for anything longer than ~500 ms.
- Keep floors low, ceilings targeted; let FPSGO + EAS fill the gap.
- Never stack `PACK_SWITCH`-style max pins with a game's own caps — the last writer wins and behaviour
  becomes non-deterministic.

---

## 5. Tuning targets (proposed, to be applied to powerhint.json)

> **Status:** applied to `powerhint.json` — exact old→new values and install steps are in `POWERHINT_TUNING.md`. The stock backup is `powerhint.original.json`.

### A. Daily / non-gaming — battery first

| Knob | Stock | Proposed | Why |
|---|---|---|---|
| launch c0 floor | 1.0–1.8 G | **0.8–1.2 G** | c0 is efficient; let EAS ramp |
| launch c1 floor | 2.1–2.85 G | **1.2–1.5 G** | avoids pinning 3x3.0 GHz for a UI transition |
| launch c2 (prime) floor | 2.2–3.35 G | **0 (unparked, no floor)** | prime only via uclamp/burst |
| uclamp TA | 100 | **50–65** | fast ramp without pinning |
| task turbo | 15 | **2–4** | 15 is a heavy scheduler bias |
| hold time | 6000 ms | **800–1200 ms** | covers draw, not the whole animation |
| DRAM OPP min | 0–1 | **2–3** | 0 = top OPP = max bandwidth burn |
| scroll floors | c1/c2 1.1 G | **c0 1.2–1.4 G, c1 0.6–0.8 G, c2 0** | scroll is c0 work |
| scroll max | c1/c2 3.0 G | **c1 2.4 G, c2 2.2 G** | avoid prime churn |
| up/down rate limit | 0 / 0 | **0 / 60–80 ms** | stops freq bouncing after the gesture |
| prefer_idle TA | 0–1 | **1** | pack tasks, fewer active cores |
| app-switch (PACK_SWITCH-like) | c1 3.0 / c2 3.25 | **c1 1.5, c2 0** | biggest single win |
| core counts | pinned 2–3 on c1 (per-app) | **leave to EAS** | remove the "min 2 / max 3" idea for daily apps |

Expected effect: fewer cores active and lower average OPP during UI; launch latency impact is small
because c0/c1 ramp in <1 ms with `up_rate_limit 0` and uclamp 50-65.

### B. Gaming — thermal/performance balance

| Knob | Stock | Proposed | Why |
|---|---|---|---|
| thermal policy in game | **0 (off)** | **normal / 3 with FRS target** | stability > 30 s burst |
| FRS target temp | 44.5–47.5 °C | **45–46 °C** | hand comfort + no cliff |
| prime max | 3.25 G (unlocked) | **2.9–3.05 G** | top OPP costs most, adds ~0 sustained FPS |
| c1 max | 3.0 G | **2.7–2.85 G** | sustained sweet spot |
| c0 max | 2.1 G | **1.8–2.1 G** | fine to keep |
| c1 floor during game | 0/1.1 G | **1.2–1.6 G** | avoids ramp spikes/jank |
| prime floor | 1.1 G (scroll) | **0** | park it; unblock via affinity/uclamp |
| uclamp TA | 100 | **70–85** | smooth without max pins |
| GPU cap | level 21/25/39 (donor table) | **re-derive on G720 MC7** | must be re-mapped to real OPPs |
| DRAM OPP | 0–1 | **load 1, steady 2** | bandwidth only when needed |
| heavy/VIP masks | 240 (cpu4-7) | **112 (cpu4-6) heavy, 128 VIP** | keep prime for the render thread only |
| FPSGO | GCC 2, ceiling, rescue, VIP 2 | **keep**, tune margins only | frame pacing is already good |
| game launch boost | 54 @5 s + EXT 55 @30 s | **54 @2.5 s, EXT 55 @8–10 s** | 30 s of boost per process create is excessive |

Expected effect: lower steady-state power and temperature → fewer thermal clamps → *better* 1% lows and
sustained FPS, at the cost of a slightly lower peak benchmark score.

### C. Things I will NOT do
- No `PERF_RES_THERMAL_POLICY = 0` in any long-lived hint.
- No value above the real OPP ceiling (everything is clamped against `scaling_available_frequencies`).
- No disabling of FPSGO rescue/ceiling, no core_ctl off in game, no benchmark-style unlocks.
- No schema changes: same hint ids, same node names, same index tables — only values/durations.

---

## 6. What I need to finish the rewrite

1. **`powerhint.json` from your device** (the sysfs-index file). That defines the exact schema,
   hint ids, node names and index tables I must edit.
2. Ideally (one-time dumps, so I don't guess OPP tables):
   - `/sys/devices/system/cpu/cpufreq/policy{0,4,7}/scaling_available_frequencies`
   - `/sys/devices/system/cpu/cpufreq/policy{0,4,7}/scaling_available_governors`
   - GPU: `/sys/kernel/ged/hal/total_gpu_freq_level_count`, and any `gpu_working_opp_table` /
     `proc/gpufreqv2/*` table
   - DRAM OPP table (`/proc/perfmgr/boost_ctrl/dram_ctrl/*` or devfreq `available_frequencies`)
   - `getprop ro.product.device`, `ro.build.version.incremental`, ROM name
3. Confirm which file the ROM actually loads for hints (`powerhint.json` vs `powerscntbl.xml`) if you
   know it — if both exist, the json usually wins for the ids it defines.

Once I have the json I will return:
- a line-by-line diff (old value → new value → reason),
- the full rewritten file,
- a short "what changed and why" table for daily vs gaming,
- a rollback copy of your original.
