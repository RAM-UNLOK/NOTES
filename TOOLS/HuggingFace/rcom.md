# AMD RX 6800 XT — Graphics + ROCm Install for Ollama (Ubuntu)

This guide installs the AMDGPU graphics driver and ROCm compute stack for an **RX 6800 XT (gfx1030)** on Ubuntu 26.04 “resolute”, with Secure Boot handled correctly from start to finish.

**What this covers:**
- Full `apt update && apt upgrade` **before** touching AMD repositories.
- `amdgpu-install` `.deb` install, followed by a mandatory second `apt update` — this is the step whose omission causes `Unable to locate package amdrocm-gfx1030`.
- Secure Boot disabled during install.
- Correct `amdgpu-install --usecase=graphics,rocm` invocation.
- ROCm environment override for Ollama.
- Secure Boot re-enabled with MOK enrollment so the driver still loads.

---

## 0. Pre-flight Checks

Run these before anything else. If any fail, stop and fix that layer first.

```bash
lspci -nn | grep -i "VGA\|3D"
```
Confirm the RX 6800 XT appears with `1002:73bf` (Navi 21).

```bash
df -h / /var
```
Keep at least **10 GB free**. ROCm + driver + libraries consume several GB, and a full disk leaves half-registered apt sources that break retries.

```bash
lsb_release -cs
```
Should print `resolute`.

---

## 1. Disable Secure Boot in BIOS

Secure Boot blocks unsigned DKMS kernel modules. The AMDGPU module built by `amdgpu-install` is not signed by Microsoft, so Secure Boot must be off during install. It will be re-enabled with MOK enrollment at the end.

1. Reboot and enter BIOS/UEFI (usually `Del`, `F2`, or `F12`).
2. Go to **Security → Secure Boot**.
3. Set **Secure Boot** to **Disabled**.
4. Save and exit.

After rebooting into Ubuntu, verify:

```bash
mokutil --sb-state
```
Expected: `SecureBoot disabled`.

---

## 2. Fully Update the System

This must complete cleanly before any AMD package is touched.

```bash
sudo apt update
sudo apt full-upgrade -y
sudo apt autoremove -y
```

Reboot if the kernel or core libraries changed:

```bash
sudo reboot
```

After reboot, confirm the running kernel matches the installed kernel — DKMS builds against the running kernel, so a mismatch silently produces a module that never loads:

```bash
uname -r
dpkg -l | grep linux-image | grep ^ii
```

---

## 3. Install `amdgpu-install`

```bash
sudo apt update
wget https://repo.radeon.com/amdgpu-install/31.70/ubuntu/resolute/amdgpu-install_31.70.317000-1_all.deb
sudo apt install ./amdgpu-install_31.70.317000-1_all.deb
```

This is the version published for Ubuntu 26.04.1 in the ROCm documentation.

---

## 4. Update Again After the Installer (critical)

The `amdgpu-install` `.deb` adds new AMD apt repositories under `/etc/apt/sources.list.d/`. **The package index must be refreshed before the installer script is run**, or the script cannot resolve `amdrocm-gfx1030` and fails with `Unable to locate package`.

```bash
sudo apt update
```

If you skip this, Step 5 will fail with the exact error `E: Unable to locate package amdrocm-gfx1030`. The repository is populated; the local index is just stale.

---

## 5. Run the Combined Graphics + ROCm Install

```bash
sudo amdgpu-install -y --usecase=graphics,rocm
```

This installs the unified kernel-mode driver, the graphics userspace stack, and the ROCm compute libraries for `gfx1030`.

---

## 6. Add Your User to Render and Video Groups

Required for GPU access without `sudo`:

```bash
sudo usermod -aG render,video $USER
```

Log out and back in, or reboot, for the group change to take effect.

---

## 7. Reboot

```bash
sudo reboot
```

---

## 8. Verify the Driver and ROCm Detection

```bash
lsmod | grep amdgpu
lspci -k | grep -A 3 -E "VGA|3D"
```
`lsmod` must show `amdgpu`, and `lspci -k` must show `Kernel driver in use: amdgpu`.

```bash
rocminfo | grep gfx
```
Expected: `gfx1030`.

If `rocminfo` fails or does not list the GPU, set the ROCm architecture override for RDNA2:

```bash
echo 'export HSA_OVERRIDE_GFX_VERSION=10.3.0' | sudo tee -a /etc/environment
```

Reboot once more after adding the environment variable.

---

## 9. Verify Ollama Uses the GPU

If Ollama is already installed, restart it so it picks up the new ROCm libraries:

```bash
sudo systemctl restart ollama
```

Load a model and check:

```bash
ollama run llama3.2:1b "test" &
ollama ps
```

The `PROCESSOR` column must show `100% GPU`. If it shows `100% CPU`, `rocminfo` is still not detecting the GPU — revisit Step 8.

---

## 10. Re-Enable Secure Boot with MOK Enrollment

The `amdgpu-install` DKMS build should have created a Machine Owner Key. Verify:

```bash
ls -l /var/lib/shim-signed/mok/
```
You should see `MOK.der` and `MOK.priv`.

Import the public certificate:

```bash
sudo mokutil --import /var/lib/shim-signed/mok/MOK.der
```

You will be prompted to create a **temporary password**. Remember it — it is used once at the next reboot.

Reboot. Before Ubuntu loads, the **MOK Manager** (blue screen) appears:

1. Select **Enroll MOK**.
2. Select **Continue**.
3. Select **Yes**.
4. Enter the temporary password you created.
5. Select **Reboot**.

After the enrollment reboot completes, re-enable **Secure Boot** in BIOS/UEFI.

Boot back into Ubuntu and verify:

```bash
mokutil --sb-state
lsmod | grep amdgpu
rocminfo | grep gfx
```

Expected:
- `SecureBoot enabled`
- `amdgpu` listed in `lsmod`
- `gfx1030` listed in `rocminfo`

If `lsmod` does not show `amdgpu` after re-enabling Secure Boot, the MOK enrollment did not complete. Disable Secure Boot again, re-run the import and enrollment steps, and confirm the key appears in `mokutil --list-enrolled`.

---

## 11. Quick Troubleshooting Reference

| Symptom | Fix |
|---|---|
| `Unable to locate package amdrocm-gfx1030` | You skipped `sudo apt update` after installing `amdgpu-install_*.deb`. Run it (Step 4), then re-run Step 5. |
| `lsmod` shows no `amdgpu` | Secure Boot is still on and MOK is not enrolled. Disable Secure Boot, confirm `lsmod`, then redo Step 10. |
| `rocminfo` shows no GPU | Ensure `HSA_OVERRIDE_GFX_VERSION=10.3.0` is exported (Step 8) and reboot. |
| Ollama uses CPU only | Restart Ollama after ROCm is verified: `sudo systemctl restart ollama`. |
| DKMS build fails after kernel update | `sudo dkms autoinstall` then reboot; ensure `linux-headers-$(uname -r)` is installed. |

---

## 12. One-Line Post-Install Sanity Check

```bash
mokutil --sb-state && lsmod | grep amdgpu && rocminfo | grep gfx && ollama ps
```

All four outputs should confirm Secure Boot is enabled, the driver is loaded, the GPU is detected as `gfx1030`, and Ollama is running on GPU.