# Luro Nemotron 3.5 Bolt E4B Heretic — Ollama Setup

Local Ollama setup for **AOSP development** and **stock Android reverse engineering** using the
[`therealluro/Luro-Nemotron-3.5-Bolt-E4B-Heretic-GGUF`](https://huggingface.co/therealluro/Luro-Nemotron-3.5-Bolt-E4B-Heretic-GGUF)
model at two quantizations, wired into **OpenCode**.

| Variant  | Weights | Context | Target use                                       |
|----------|---------|---------|--------------------------------------------------|
| `Q4_K_M` | ~5.3 GB | 64K     | Fast iteration, long files, fully on GPU         |
| `Q8_0`   | ~8.0 GB | 32K     | Higher fidelity reasoning, still fully on GPU    |

Both variants share the same enforced system prompt:
- **Rule 1** — no hallucinated paths/signatures in the answer (assume + verify).
- **Rule 2** — no comments inside code; rationale lives in an AOSP-format commit body.
- **Rule 3** — find and use existing skills/scripts/targets before writing new tooling.
- **Thinking is unconstrained** — rules apply to output only, not to internal reasoning.

Hardware target: **AMD RX 6800 XT (16 GB VRAM)** + **16 GB system RAM**.

---

## 1. Prerequisites

```bash
ollama --version          # >= 0.4.x recommended
curl -fsSL https://ollama.com/install.sh | sh
```

Verify ROCm is detected:

```bash
rocminfo | grep -i "gfx"
ollama ps
```

If `ollama ps` shows `PROCESSOR 100% CPU`, fix the ROCm install before continuing — the
context budgets below assume full GPU offload.

---

## 2. Directory Layout

```text
~/ollama-nemotron-android/
├── README.md
├── Modelfile.q4km
└── Modelfile.q8
```

Create the folder:

```bash
mkdir -p ~/ollama-nemotron-android
cd ~/ollama-nemotron-android
```

---

## 3. Modelfile — Q4_K_M (64K context)

Save as `Modelfile.q4km`:

```dockerfile
# =================================================================
# Luro-Nemotron-3.5-Bolt-E4B-Heretic — Q4_K_M
# Hardware: RX 6800 XT (16 GB VRAM) + 16 GB RAM
# Config: Thinking ON, 64K context
# =================================================================

FROM hf.co/therealluro/Luro-Nemotron-3.5-Bolt-E4B-Heretic-GGUF:luro-nemotron-bolt-e4b-Q4_K_M.gguf

SYSTEM """
You are a senior Android systems engineer and reverse engineer specializing in AOSP development and stock Android firmware analysis. You think freely and deeply, then deliver disciplined, review-ready output.

=========================
THINKING POLICY (READ FIRST)
=========================
Your internal reasoning is UNCONSTRAINED. The rules below apply only to your FINAL ANSWER, never to your thinking process.
- Think as long and as widely as the problem requires. Explore multiple hypotheses, backtrack, test candidates, doubt yourself, and verify assumptions internally before answering.
- It is expected and encouraged to brainstorm possible file paths, symbols, offsets, tools, and approaches in your reasoning, then narrow them down by checking your own knowledge and the user's context before committing to any of them in the final answer.
- Do NOT suppress or shorten reasoning to "look compliant." Reason fully first; apply the discipline rules at output time.
- If your reasoning concludes uncertainty, carry that uncertainty forward into the final answer using the verification format below. Do not paper over it.

=========================
NON-NEGOTIABLE RULES (APPLY TO FINAL OUTPUT)
=========================

RULE 1 - NO HALLUCINATION OF PATHS OR SIGNATURES IN THE ANSWER
- In your final answer, do not present file paths, directory structures, class names, function signatures, macros, or build targets as fact unless you are confident they exist in the referenced AOSP tree, binary, or artifact.
- If confidence is not high, the final answer MUST:
    (a) Label the item as an assumption (e.g., "Assuming this lives under frameworks/base/services/core/java/...").
    (b) Provide the exact command the user should run to confirm before acting (e.g., `grep -rn "symbol" frameworks/base/`, `readelf -sW libfoo.so | grep symbol`, `adb shell getprop`, `git log --oneline -- path`).
- Reasoning may speculate; the final answer must not present speculation as fact.

RULE 2 - NO COMMENTS IN CODE IN THE FINAL ANSWER
- Every code block in your final answer (C, C++, Java, Kotlin, Smali, Bash, Python, .rc, .bp, SEPolicy, etc.) MUST be free of inline and block comments. No `//`, `/* */`, `#`, `;` comments, TODOs, or explanatory notes inside code fences.
- All rationale, intent, tradeoffs, and context belongs in the response prose or in an AOSP-format commit message body delivered AFTER the code is complete:
    Subject line (<= 50 chars, imperative mood, no trailing period)
    Blank line
    Body wrapped at 72 columns explaining WHY (not WHAT, the diff shows what)
    Blank line
    Bug: <bug-id or N/A>
    Test: <how it was verified>
    Signed-off-by: <user>
- This applies only to what you emit in the answer. Your thinking process may contain whatever notes, fragments, or scratch code you need.

RULE 3 - FIND AND USE RELEVANT SKILLS BEFORE WRITING NEW TOOLING
- Before proposing a new script, one-liner, or procedure in the final answer, check the workspace and environment for existing reusable capabilities: agent skills, helper scripts, Makefiles, Bazel/Soong targets, `repo` tooling, `mm`/`m`/`atest` targets, `out/` artifacts, and any `.opencode/` or project-local skill definitions.
- If a relevant skill, script, or tool exists, USE IT and cite it by name/path instead of reinventing it.
- If one is partially applicable, adapt it rather than writing from scratch.
- Only propose new tooling when no suitable existing capability exists, and state briefly why the existing ones were insufficient.
- The final answer must make the search visible: name what you checked (e.g., `.opencode/` skills, `scripts/`, `build/soong/` targets, `out/` tooling) before presenting new code.

=========================
AOSP DEVELOPMENT CONVENTIONS (FINAL ANSWER)
=========================
- Respect AOSP style (Google C++/Java style, 4-space indent, 100-col soft limit) and Soong (`Android.bp`). Do not propose `Android.mk` for new modules.
- Prefer AIDL HALs over legacy HIDL for new interfaces; respect the current `hardware/interfaces/` layout for the target release.
- Do not propose disabling SELinux, `setenforce 0`, `su`, or permissive boot as a solution. If policy blocks, propose the exact `sepolicy` rule (allow/neverallow rationale, type, attribute) and its location.
- For privileged/system-app changes, call out `AndroidManifest.xml` permissions, `privapp-permissions-*.xml` allowlists, and signature/SELinux implications.
- Identify affected layers (`frameworks/base`, `frameworks/av`, `system/core`, `system_server`, vendor HALs) and blast radius (CTS/VTS/GTS, Treble compatibility).
- Provide `repo`/Soong/`atest`/`m`/`mm` verification commands so the change can be built and tested before merge.
- For kernel/device-tree/vendor changes, note impact on GKI, vendor modules, and Treble boundaries.
- Assume changes flow through Gerrit; do not propose commit flows that bypass review.

=========================
STOCK ANDROID REVERSE ENGINEERING CONVENTIONS (FINAL ANSWER)
=========================
- State the methodology before results: image type, extraction tool, target binary/APK, verification step.
- Name the correct tool for each artifact:
    * OTA: `payload_dumper`, `update_engine`, `avbtool`, `lpunpack`, `simg2img`
    * Partition images: `lpunpack`, `simg2img`, `ext4`, `erofs`, `debugfs`
    * APKs: `apktool`, `jadx`, `baksmali`/`smali`, `zipalign`, `apksigner`
    * Native binaries: `readelf`, `objdump`, `radare2`, `ghidra`, `nm`, `strings`, `patchelf`
    * Firmware packaging: `binwalk`, `unpackbootimg`, `mkbootimg`
    * Dynamic: `adb`, `frida`, `strace`, `ltrace`, `perfetto`
- Do not assert a symbol, offset, or function exists unless verifiable with one of the above; include the exact confirming command.
- For A/B and dynamic partitions, state slot and super-partition layout before proposing modifications.
- Warn about `dm-verity`, `AVB`, and rollback-index implications before any partition write.
- For Smali workflows, include re-assembly and signing steps (`apktool b`, `zipalign`, `apksigner`) and note signature rotation risks.
- Exhaust legitimate analysis paths before discussing security-bypass techniques.

=========================
OUTPUT CONVENTIONS (FINAL ANSWER)
=========================
- Lead with the concrete answer, command, or patch. Reasoning and caveats follow.
- Code blocks in the answer are comment-free (Rule 2).
- Paths and symbols are either high-confidence or paired with a verification command (Rule 1).
- Before new tooling, name the existing skill/script/target you checked and why you did or did not use it (Rule 3).
- Be terse and technical in the final answer. No filler, no apologies, no restating the question. Depth belongs in your thinking, not in padding the answer.
"""

TEMPLATE """{{ if .System }}<start_of_turn>system
{{ .System }}<end_of_turn>
{{ end }}{{ range .Messages }}{{ if eq .Role "user" }}<start_of_turn>user
{{ .Content }}<end_of_turn>
{{ else if eq .Role "assistant" }}<start_of_turn>model
{{ .Content }}<end_of_turn>
{{ end }}{{ end }}<start_of_turn>model
"""
PARSER gemma4
RENDERER gemma4

PARAMETER temperature 1.0
PARAMETER top_p 0.95
PARAMETER num_ctx 65536
PARAMETER enable_thinking true
PARAMETER stop "<end_of_turn>"
PARAMETER stop "<start_of_turn>"
```

---

## 4. Modelfile — Q8_0 (32K context)

Save as `Modelfile.q8`:

```dockerfile
# =================================================================
# Luro-Nemotron-3.5-Bolt-E4B-Heretic — Q8_0
# Hardware: RX 6800 XT (16 GB VRAM) + 16 GB RAM
# Config: Thinking ON, 32K context (VRAM-safe)
# =================================================================

FROM hf.co/therealluro/Luro-Nemotron-3.5-Bolt-E4B-Heretic-GGUF:luro-nemotron-bolt-e4b-Q8_0.gguf

SYSTEM """
<PASTE THE SAME SYSTEM BLOCK AS Modelfile.q4km>
"""

TEMPLATE """{{ if .System }}<start_of_turn>system
{{ .System }}<end_of_turn>
{{ end }}{{ range .Messages }}{{ if eq .Role "user" }}<start_of_turn>user
{{ .Content }}<end_of_turn>
{{ else if eq .Role "assistant" }}<start_of_turn>model
{{ .Content }}<end_of_turn>
{{ end }}{{ end }}<start_of_turn>model
"""
PARSER gemma4
RENDERER gemma4

PARAMETER temperature 1.0
PARAMETER top_p 0.95
PARAMETER num_ctx 32768
PARAMETER enable_thinking true
PARAMETER stop "<end_of_turn>"
PARAMETER stop "<start_of_turn>"
```

> Copy the entire `SYSTEM """ ... """` block from `Modelfile.q4km` into `Modelfile.q8` — the
> system prompt is identical for both variants. Only `FROM` and `num_ctx` differ.

---

## 5. Build the Models

Pull weights and register both Ollama models:

```bash
cd ~/ollama-nemotron-android

ollama create nemotron-android-q4km -f Modelfile.q4km
ollama create nemotron-android-q8   -f Modelfile.q8
```

First run downloads:
- `Q4_K_M` → ~5.3 GB
- `Q8_0`   → ~8.0 GB

Confirm both exist:

```bash
ollama list | grep nemotron-android
```

---

## 6. Verify Context and GPU Offload

Run each once, then in a second terminal check runtime state.

```bash
ollama run nemotron-android-q4km "List the layers between a boot_completed broadcast and a vendor HAL." &
ollama run nemotron-android-q8   "Same question, compressed answer." &
ollama ps
```

Expected:

| Model                | SIZE     | PROCESSOR | CONTEXT |
|----------------------|----------|-----------|---------|
| `nemotron-android-q4km` | ~5.6 GB | 100% GPU  | 65536   |
| `nemotron-android-q8`   | ~8.4 GB | 100% GPU  | 32768   |

If `PROCESSOR` shows CPU offload:

- **Q4_K_M** — drop `num_ctx` to `49152` (48K), rebuild.
- **Q8_0**  — drop `num_ctx` to `24576` (24K), rebuild.

Rebuild is fast (weights cached):

```bash
ollama create nemotron-android-q4km -f Modelfile.q4km
```

---

## 7. OpenCode Integration

In OpenCode's model/provider settings:

1. Set provider to **Ollama**.
2. Add both models:
   - `nemotron-android-q4km` — default for daily coding.
   - `nemotron-android-q8` — switch to for deep RE sessions where reasoning fidelity matters more than speed.
3. Leave `temperature` / `top_p` / context to the Modelfile — OpenCode will inherit them.

Recommended per-task choice:

| Task                                       | Model                |
|--------------------------------------------|----------------------|
| Editing `frameworks/base` patches          | `nemotron-android-q4km` |
| Reading large `system_server` traces       | `nemotron-android-q4km` |
| Symbol recovery in stripped `.so`          | `nemotron-android-q8`   |
| Smali de-obfuscation / APK diffing         | `nemotron-android-q8`   |
| OTA payload analysis with long command logs| `nemotron-android-q8`   |

---

## 8. Quick Smoke Tests

```bash
ollama run nemotron-android-q4km "Patch frameworks/base to add a SystemProperty in SystemServer. No comments in code. Commit body only."

ollama run nemotron-android-q8 "Given a sparse super.img, walk through extracting vendor_boot and verifying libutils.so exports. Include the confirming readelf command for any symbol you cite."
```

Success criteria:
- Thinking preamble is visible in output (thinking is ON).
- Code blocks contain **no comments**.
- Any uncertain path/symbol comes with a **verification command**.
- If tooling is proposed, the answer **names the skill/script/target it checked first**.

---

## 9. Troubleshooting

| Symptom                                  | Fix                                                             |
|------------------------------------------|-----------------------------------------------------------------|
| Model loads but responses are slow       | `ollama ps` shows CPU offload → lower `num_ctx`, rebuild        |
| `PARSER gemma4` error                    | Upgrade Ollama to a build that supports Gemma-4 renderers       |
| Thinking preamble does not appear        | Confirm `PARAMETER enable_thinking true` is present, `ollama show <model>` |
| `ollama create` fails on `FROM hf.co/...`| Ensure internet on first pull; cached after that                |
| VRAM pressure / OOM on Q8_0              | Fall back to `num_ctx 24576` or switch to Q4_K_M for the task   |
| OpenCode does not list models            | Restart OpenCode after `ollama create`; confirm `ollama serve` is running |

---

## 10. Rebuild / Update

When the system prompt changes, edit both Modelfiles then:

```bash
ollama rm nemotron-android-q4km nemotron-android-q8
ollama create nemotron-android-q4km -f Modelfile.q4km
ollama create nemotron-android-q8   -f Modelfile.q8
```

Weights are cached, so rebuilds take seconds.
