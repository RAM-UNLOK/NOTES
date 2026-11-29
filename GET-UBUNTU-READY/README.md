# AOSP Build Environment on Ubuntu / Kubuntu 26.04.1 LTS

A complete guide to preparing an Ubuntu 26.04.1 LTS machine for building the Android Open Source Project (AOSP) on the latest Android 17 (API 37) toolchain. It covers two paths:

1. **Automated**: `setup_aosp_kubuntu.sh` does everything in one run.
2. **Manual**: every component, installed one part at a time, with the commands the script runs.

Both paths produce the same result, and the script is idempotent, so you can re-run it to update.

---

## Contents

- [1. Target versions](#1-target-versions)
- [2. Hardware and disk requirements](#2-hardware-and-disk-requirements)
- [3. Quick start (automated)](#3-quick-start-automated)
- [4. Manual installation, part by part](#4-manual-installation-part-by-part)
  - [Part 0: Base system preparation](#part-0-base-system-preparation)
  - [Part 1: AOSP build libraries](#part-1-aosp-build-libraries)
  - [Part 2: Latest LTS OpenJDK (JDK and JRE)](#part-2-latest-lts-openjdk-jdk-and-jre)
  - [Part 3: Latest LLVM, Clang, LLD and LLDB](#part-3-latest-llvm-clang-lld-and-lldb)
  - [Part 4: Node.js LTS through fnm](#part-4-nodejs-lts-through-fnm)
  - [Part 5: Git, Git LFS and GitHub access (SSH)](#part-5-git-git-lfs-and-github-access-ssh)
  - [Part 6: ccache](#part-6-ccache)
  - [Part 7: Google git-repo](#part-7-google-git-repo)
  - [Part 8: Android SDK, build-tools and NDK for API 37](#part-8-android-sdk-build-tools-and-ndk-for-api-37)
  - [Part 9: Apktool](#part-9-apktool)
  - [Part 10: Android udev rules](#part-10-android-udev-rules)
  - [Part 11: KVM and libvirt](#part-11-kvm-and-libvirt)
  - [Part 12: Flatpak applications](#part-12-flatpak-applications)
  - [Part 13: Environment variables](#part-13-environment-variables)
  - [Part 14: Verification](#part-14-verification)
- [5. Working with AOSP sources](#5-working-with-aosp-sources)
  - [5.1 Shallow repo init (depth=1)](#51-shallow-repo-init-depth1)
  - [5.2 Syncing with repo sync -d](#52-syncing-with-repo-sync--d)
  - [5.3 Hard-resetting every project to origin](#53-hard-resetting-every-project-to-origin)
  - [5.4 Useful repo commands](#54-useful-repo-commands)
  - [5.5 Building](#55-building)
- [6. Troubleshooting](#6-troubleshooting)
- [7. Rolling back or uninstalling](#7-rolling-back-or-uninstalling)
- [8. Script reference](#8-script-reference)

---

## 1. Target versions

| Component | How the version is chosen | Notes |
|---|---|---|
| Ubuntu | 26.04.1 LTS (Resolute Raccoon) | Script warns if `VERSION_ID` is not `26.04` |
| AOSP source | `main` (tip) or `android-latest-release` | Choose with `repo init -b` (see Part 5) |
| Android SDK platform | Highest `platforms;android-N` offered by sdkmanager (API 37 for Android 17) | Override with `ANDROID_API=37` |
| Build-tools | Highest `build-tools;X` offered by sdkmanager | Currently 37.x |
| NDK | Highest `ndk;X` offered by sdkmanager | |
| OpenJDK | Highest LTS package in apt (17, 21, 25, 29, ...) | LTS rule: N ≥ 17 and (N − 17) mod 4 = 0 |
| LLVM / Clang | Latest release tag from `llvm/llvm-project` on GitHub | Installed through apt.llvm.org |
| Node.js | Latest LTS from `nodejs.org/dist/index.json` | Managed by fnm, linked system-wide |
| fnm | `latest` release of `Schniz/fnm` | |
| GitHub access | SSH keys (Part 5b). Git Credential Manager is not used | |
| Apktool | Latest release of `iBotPeaches/Apktool` | |
| git-repo | Google's stable `repo` script | |

Because the script resolves most versions at run time, the exact numbers change over time. The commands in Part 4 show how to look up each one.

---

## 2. Hardware and disk requirements

| Resource | Minimum | Recommended (this setup) |
|---|---|---|
| CPU | 8 threads | 20 threads (i7-12700KF) |
| RAM | 32 GB | 64 GB |
| Free disk | 400 GB for a full AOSP tree and output | 1 TB NVMe |
| ccache | 100 GB | 100 GB (`CCACHE_SIZE`) |
| Internet | Required | Required |

Use an ext4 or btrfs partition on NVMe. AOSP builds are heavily I/O bound.

---

## 3. Quick start (automated)

```bash
# 1. Make the script executable
chmod +x setup_aosp_kubuntu.sh

# 2. Run it as your normal user through sudo (not as root directly)
sudo bash setup_aosp_kubuntu.sh

# 3. Reload your shell environment
source ~/.bashrc

# 4. Log out and back in once (for the kvm and libvirt groups)
```

### How the automated run behaves (v4.0)

- **Every step asks first:** `[Y]es` runs it, `[s]kip` skips it, `[q]uit` stops cleanly. Completed steps are kept.
- **Optional steps default to No:** Step 2 (universe/multiverse) and Step 3 (git-core PPA). Nothing is added to your apt sources unless you approve them.
- **Critical choices are always asked:** SDK licence acceptance, your git name and email, and adding your user to the `kvm` and `libvirt` groups.
- **Live progress:** every install and download shows a spinner, elapsed time, how many packages have been unpacked, and the current action. Nothing is hidden in the background any more.
- **Ctrl+C opens the abort menu:**

  | Key | Action |
  |---|---|
  | `r` | Revert the incomplete step and exit. **Safe; recommended.** |
  | `e` | Exit now and keep partial changes. Completed steps are still recorded. |
  | `c` | Continue. |

  While a package command is running, the menu first offers `[w]` (wait for it to finish, then revert, the default), `[f]` (force-stop now, then revert), or `[c]` (continue). The default never cuts dpkg off mid-way.

- **Unattended re-run:** `sudo bash setup_aosp_kubuntu.sh --yes` accepts the defaults. Critical choices take their defaults too, so universe stays off.

Optional overrides:

```bash
# Use your own identity and avoid GitHub API rate limits
sudo GIT_USER_NAME="Jane Doe" GIT_USER_EMAIL="jane@example.com" \
     GITHUB_TOKEN="ghp_xxx" bash setup_aosp_kubuntu.sh

# Skip heavy optional parts
sudo SKIP_FLATPAK=1 SKIP_KVM=1 bash setup_aosp_kubuntu.sh
```

Every step is also logged to `/var/log/aosp-setup/setup_<timestamp>.log`.

---

## 4. Manual installation, part by part

Run these commands as your normal user. Use `sudo` where shown. Each part can be done independently, in order.

### Part 0: Base system preparation

Update the system. Universe and Multiverse are optional and off by default; see the note below.

```bash
# Confirm the release
cat /etc/os-release | grep -E 'VERSION_ID|PRETTY_NAME'

# Update and upgrade
sudo apt-get update
sudo apt-get upgrade -y

# Helper tools used by the later parts
sudo apt-get install -y jq lsb-release ca-certificates curl wget gnupg \
  software-properties-common apt-transport-https
```

> **Optional: Universe and Multiverse.** Ubuntu's community-maintained package sets. Most AOSP builds do not need them. Enable them only if a package you need is missing:
> ```bash
> sudo add-apt-repository -y universe
> sudo add-apt-repository -y multiverse
> sudo apt-get update
> ```

> **Optional:** only if you need a newer Git than Ubuntu ships. Ubuntu 26.04 already has a current Git, and the PPA may not yet have resolute builds.
> ```bash
> sudo add-apt-repository -y ppa:git-core/ppa
> sudo apt-get update
> ```

Reboot if the kernel was upgraded:

```bash
[ -f /var/run/reboot-required ] && echo "Reboot required" || echo "No reboot needed"
```

---

### Part 1: AOSP build libraries

#### 1a. Required build tools

```bash
sudo apt-get install -y \
  bc bison flex gperf make ninja-build build-essential \
  ccache schedtool zip unzip zlib1g-dev \
  git git-lfs \
  libgl1-mesa-dev libx11-dev x11proto-core-dev libxml2-utils xsltproc \
  libssl-dev libelf-dev libbz2-dev lz4 lzop liblzma-dev \
  squashfs-tools rsync imagemagick pngcrush \
  python3 python3-pip python3-venv python-is-python3 python3-protobuf \
  protobuf-compiler libprotobuf-dev \
  cmake automake autoconf libtool pkg-config \
  fakeroot dpkg-dev patchelf \
  android-sdk-libsparse-utils erofs-utils
```

#### 1b. Optional and release-dependent libraries

Some of these names change between Ubuntu releases. Install them one at a time so one missing name does not block the rest:

```bash
for p in libncurses-dev libreadline-dev libsdl2-dev \
         libcurl4-openssl-dev libexpat1-dev libnghttp2-dev nghttp2 \
         gettext 7zip 7zip-rar unrar rar sharutils uudeview mpack \
         arj cabextract rename brotli libghc-bzlib-dev aria2 optipng fontconfig \
         policycoreutils policycoreutils-python-utils python3-networkx \
         asciidoc xmlto docbook2x libxml-sax-base-perl libxml-simple-perl \
         libswitch-perl maven pwgen minicom xorg-dev; do
  sudo apt-get install -y "$p" || echo "Skipped: $p"
done
```

#### 1c. 32-bit (multiarch) libraries

AOSP host tools still need some 32-bit libraries on x86_64.

```bash
sudo dpkg --add-architecture i386
sudo apt-get update
for p in gcc-multilib g++-multilib libc6-dev-i386 lib32z1-dev lib32stdc++6 \
         lib32ncurses-dev lib32readline-dev; do
  sudo apt-get install -y "$p" || echo "Skipped: $p"
done
```

#### 1d. Python note (PEP 668)

Ubuntu 26.04 blocks system-wide `pip install`. Use a virtual environment for Python tools:

```bash
python3 -m venv ~/.venvs/aosp
source ~/.venvs/aosp/bin/activate
pip install <package>
```

---

### Part 2: Latest LTS OpenJDK (JDK and JRE)

Java LTS releases follow the pattern 17, 21, 25, 29, and so on. Find the newest one that apt offers:

```bash
apt-cache pkgnames openjdk | grep -E '^openjdk-[0-9]+-jdk$'
```

Pick the highest LTS number and install its JDK and JRE. For example, if the highest LTS is 25:

```bash
JDK_MAJOR=25
sudo apt-get install -y "openjdk-${JDK_MAJOR}-jdk" "openjdk-${JDK_MAJOR}-jre"
```

Make it the system default:

```bash
sudo update-java-alternatives --set "java-${JDK_MAJOR}-openjdk-$(dpkg --print-architecture)"
```

Verify:

```bash
java -version
javac -version
readlink -f "$(command -v javac)"
```

The JDK path is `/usr/lib/jvm/java-<N>-openjdk-amd64`. Part 13 exports it as `JAVA_HOME`.

---

### Part 3: Latest LLVM, Clang, LLD and LLDB

#### 3a. Find the latest LLVM major version

```bash
curl -fsSL https://api.github.com/repos/llvm/llvm-project/releases/latest | jq -r .tag_name
# Example output: llvmorg-22.1.0  →  major version 22
```

#### 3b. Install from apt.llvm.org

```bash
sudo apt-get install -y lsb-release wget software-properties-common gnupg
LLVM_MAJOR=22          # replace with the number from 3a
wget -qO /tmp/llvm.sh https://apt.llvm.org/llvm.sh
sudo bash /tmp/llvm.sh "$LLVM_MAJOR" all
```

`all` installs every LLVM package, including `lld`, `lldb`, and `clangd`. Use `sudo bash /tmp/llvm.sh "$LLVM_MAJOR"` to install only the core toolchain.

> If apt.llvm.org does not yet publish packages for 26.04 (`resolute`), the installer fails. Fall back to Ubuntu's packages:
> ```bash
> sudo apt-get install -y clang lld lldb llvm
> ```

#### 3c. Make LLVM the system default

Register each tool with the alternatives system at a priority above the distribution's own packages:

```bash
LLVM_BIN="/usr/lib/llvm-${LLVM_MAJOR}/bin"
PRIO=$(( LLVM_MAJOR * 100 + 100 ))

for t in clang clang++ clang-cpp clang-format clang-tidy clangd \
         ld.lld lld lldb lldb-dap llvm-ar llvm-ranlib llvm-nm llvm-objcopy \
         llvm-objdump llvm-readelf llvm-strip llvm-as llvm-link llvm-config; do
  [ -x "$LLVM_BIN/$t" ] || continue
  sudo update-alternatives --install "/usr/bin/$t" "$t" "$LLVM_BIN/$t" "$PRIO"
  sudo update-alternatives --auto "$t"
done
```

Verify:

```bash
clang --version
ld.lld --version
update-alternatives --query clang | head -5
```

---

### Part 4: Node.js LTS through fnm

fnm (Fast Node Manager) is installed system-wide so every user and every GUI application sees the same Node.js.

#### 4a. Install fnm

```bash
curl -fsSL -o /tmp/fnm.zip https://github.com/Schniz/fnm/releases/latest/download/fnm-linux.zip
sudo unzip -o -q /tmp/fnm.zip fnm -d /usr/local/bin
sudo chmod 755 /usr/local/bin/fnm
fnm --version
```

#### 4b. Find the latest LTS version

```bash
curl -fsSL https://nodejs.org/dist/index.json \
  | jq -r '[.[] | select(.lts != false)][0].version'
# Example output: v26.1.0
```

#### 4c. Install it as the default

Use a shared directory, `/opt/fnm`, so the install is not tied to one user:

```bash
export FNM_DIR=/opt/fnm
NODE_LTS=v26.1.0          # replace with the version from 4b
sudo mkdir -p "$FNM_DIR"
sudo FNM_DIR="$FNM_DIR" fnm install "$NODE_LTS"
sudo FNM_DIR="$FNM_DIR" fnm default "$NODE_LTS"
sudo chmod -R a+rX "$FNM_DIR"
```

#### 4d. Link it system-wide

```bash
for b in node npm npx corepack; do
  [ -e "/opt/fnm/aliases/default/bin/$b" ] && \
    sudo ln -sfn "/opt/fnm/aliases/default/bin/$b" "/usr/local/bin/$b"
done
node --version
npm --version
```

Because the links point at `aliases/default`, running `fnm default <version>` later updates the system default automatically.

#### 4e. Per-user global npm packages

Do not run `sudo npm install -g`. Use a user prefix instead:

```bash
mkdir -p ~/.npm-global
npm config set prefix "$HOME/.npm-global"
echo 'export PATH="$HOME/.npm-global/bin:$PATH"' >> ~/.bashrc
```

---

### Part 5: Git, Git LFS and GitHub access (SSH)

This setup does not use Git Credential Manager. GitHub access uses SSH keys.

#### 5a. Git and Git LFS

```bash
sudo apt-get install -y git git-lfs
git --version
git lfs install
```

#### 5b. Create an SSH key for GitHub

```bash
ssh-keygen -t ed25519 -C "your-email@example.com"   # press Enter to accept the default path
cat ~/.ssh/id_ed25519.pub                           # copy this whole line
```

Add the public key on GitHub: **Settings → SSH and GPG keys → New SSH key**. For organizations with SAML SSO (such as `Digimend-X-Rodin`), click **Configure SSO** next to the key and authorize it.

Test the connection:

```bash
ssh -T git@github.com
# Expected: "Hi <username>! You've successfully authenticated..."
```

Clone with the SSH address:

```bash
git clone git@github.com:Digimend-X-Rodin/MiuiCamera.git
```

#### 5c. Make sure Git does not reuse stored logins

Check that no credential helper or stored login is configured:

```bash
git config --global --get credential.helper || echo "no credential helper (good)"
git config --show-origin --get-all credential.helper 2>/dev/null || true
```

If a `manager` helper appears, remove it: `git config --global --unset-all credential.helper`. Delete `~/.git-credentials` if it exists. Passwords and tokens are not used for GitHub in this setup.

#### 5d. Git identity and defaults

```bash
git config --global user.name  "Your Name"
git config --global user.email "you@example.com"
git config --global init.defaultBranch main
git config --global pull.rebase true
git config --global color.ui auto
```

---

### Part 6: ccache

ccache caches compiler output, which cuts rebuild times dramatically.

```bash
mkdir -p ~/.ccache
CCACHE_DIR=~/.ccache ccache -M 100G
CCACHE_DIR=~/.ccache ccache -p | grep max_size
```

Set `CCACHE_MAXSIZE` (not `CCACHE_SIZE`, which ccache ignores) in your shell, as shown in Part 13.

Check statistics after a build with:

```bash
ccache -s
```

---

### Part 7: Google git-repo

```bash
mkdir -p ~/.bin
curl -fsSL -o ~/.bin/repo https://storage.googleapis.com/git-repo-downloads/repo
chmod 755 ~/.bin/repo
~/.bin/repo --version
```

Part 13 adds `~/.bin` to `PATH`.

---

### Part 8: Android SDK, build-tools and NDK for API 37

Android 17 is API level 37.

#### 8a. Download the command-line tools

```bash
mkdir -p ~/Android/Sdk/cmdline-tools
cd /tmp
ZIP=$(curl -fsSL https://developer.android.com/studio \
  | grep -oE 'commandlinetools-linux-[0-9]+_latest\.zip' | head -1)
echo "Downloading $ZIP"
curl -fLO "https://dl.google.com/android/repository/$ZIP"
unzip -q "$ZIP" -d /tmp/clt
rm -rf ~/Android/Sdk/cmdline-tools/latest
mv /tmp/clt/cmdline-tools ~/Android/Sdk/cmdline-tools/latest
cd ~
```

The tools must sit under `cmdline-tools/latest/`, which is the path sdkmanager expects.

#### 8b. Accept licenses

```bash
SDKMANAGER=~/Android/Sdk/cmdline-tools/latest/bin/sdkmanager
yes | $SDKMANAGER --sdk_root="$HOME/Android/Sdk" --licenses
```

#### 8c. Find the latest packages

```bash
$SDKMANAGER --sdk_root="$HOME/Android/Sdk" --list 2>/dev/null \
  | grep -E 'platforms;android-|build-tools;|ndk;' | tail -60
```

Pick the highest `platforms;android-NN` (37 for Android 17), the highest `build-tools;X`, and the highest `ndk;X`.

#### 8d. Install

Replace the example versions with the values you found in 8c:

```bash
PLATFORM=37
BUILD_TOOLS=37.0.0
NDK=30.0.16248370

$SDKMANAGER --sdk_root="$HOME/Android/Sdk" \
  "platform-tools" \
  "platforms;android-${PLATFORM}" \
  "build-tools;${BUILD_TOOLS}" \
  "ndk;${NDK}" \
  "emulator"
```

Confirm:

```bash
~/Android/Sdk/platform-tools/adb version
ls ~/Android/Sdk/platforms
ls ~/Android/Sdk/build-tools
ls ~/Android/Sdk/ndk
```

---

### Part 9: Apktool

#### 9a. Find the latest release

```bash
curl -fsSL https://api.github.com/repos/iBotPeaches/Apktool/releases/latest \
  | jq -r '.tag_name, (.assets[].browser_download_url | select(test("/apktool_[0-9.]+\\.jar$")))'
```

#### 9b. Install the wrapper and the JAR system-wide

```bash
APK_VER=2.12.1          # replace with the tag from 9a, without the leading "v"
sudo curl -fsSL -o /usr/local/bin/apktool \
  https://raw.githubusercontent.com/iBotPeaches/Apktool/master/scripts/linux/apktool
sudo curl -fsSL -o /usr/local/bin/apktool.jar \
  "https://github.com/iBotPeaches/Apktool/releases/download/v${APK_VER}/apktool_${APK_VER}.jar"
sudo chmod 755 /usr/local/bin/apktool
sudo chmod 644 /usr/local/bin/apktool.jar
apktool --version
```

The wrapper calls `/usr/local/bin/apktool.jar`, so keep the two files together.

---

### Part 10: Android udev rules

Without these rules, devices like Pixel phones are not detected by `adb` or `fastboot`.

```bash
sudo curl -fsSL -o /etc/udev/rules.d/51-android.rules \
  https://raw.githubusercontent.com/snowdream/51-android/master/51-android.rules
sudo chmod 644 /etc/udev/rules.d/51-android.rules
sudo udevadm control --reload-rules
sudo udevadm trigger
```

Plug in a device, enable USB debugging, and run `adb devices`.

---

### Part 11: KVM and libvirt

Needed for Cuttlefish and the hardware-accelerated emulator.

Check that virtualization is enabled in the BIOS (Intel VT-x or AMD-V):

```bash
grep -Eo '(vmx|svm)' /proc/cpuinfo | sort -u
```

Install and enable:

```bash
sudo apt-get install -y qemu-system-x86 libvirt-daemon-system libvirt-clients bridge-utils
sudo apt-get install -y virtinst virt-manager
sudo usermod -aG kvm,libvirt "$USER"
sudo systemctl enable --now libvirtd.service
```

Log out and back in, then check:

```bash
groups | tr ' ' '\n' | grep -E '^(kvm|libvirt)$'
```

---

### Part 12: Flatpak applications

```bash
sudo apt-get install -y flatpak
sudo apt-get install -y plasma-discover-backend-flatpak   # Kubuntu: Discover store support
flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo

flatpak install -y flathub \
  org.telegram.desktop \
  com.google.Chrome \
  org.mozilla.firefox \
  com.google.AndroidStudio

flatpak update -y
```

Android Studio from Flathub can use the SDK in `~/Android/Sdk` if you point it there in *Settings → Android SDK*. Flatpak sandboxing may need access to USB devices for `adb`. The udev rules from Part 10 handle this on the host.

---

### Part 13: Environment variables

Two files hold the environment: a system-wide file for toolchain paths, and a user block in `~/.bashrc` for SDK and ccache settings.

#### 13a. System-wide (`/etc/profile.d/aosp-dev.sh`)

```bash
sudo tee /etc/profile.d/aosp-dev.sh >/dev/null <<'EOF'
export JAVA_HOME="/usr/lib/jvm/java-25-openjdk-amd64"   # adjust to your JDK
export FNM_DIR="/opt/fnm"
export LLVM_HOME="/usr/lib/llvm-22"                      # adjust to your LLVM major
export PATH="$JAVA_HOME/bin:$PATH"
EOF
sudo chmod 644 /etc/profile.d/aosp-dev.sh
```

#### 13b. User (`~/.bashrc`)

Append this block. Replace the SDK versions with the ones you installed in Part 8.

```bash
cat >> ~/.bashrc <<'EOF'
# --- AOSP ENV START ---
export ANDROID_HOME="$HOME/Android/Sdk"
export ANDROID_SDK_ROOT="$HOME/Android/Sdk"
export NDK_HOME="$HOME/Android/Sdk/ndk/30.0.16248370"
export PATH="$HOME/Android/Sdk/platform-tools:$PATH"
export PATH="$HOME/Android/Sdk/cmdline-tools/latest/bin:$PATH"
export PATH="$HOME/Android/Sdk/build-tools/37.0.0:$PATH"
export PATH="$HOME/Android/Sdk/emulator:$PATH"

export PATH="$HOME/.bin:$HOME/.local/bin:$PATH"

# ccache
export USE_CCACHE=1
export CCACHE_DIR="$HOME/.ccache"
export CCACHE_MAXSIZE="100G"
export PATH="/usr/lib/ccache:$PATH"

# Node.js (fnm): system default is already linked; this enables per-directory .node-version switching
export FNM_DIR="/opt/fnm"
if command -v fnm >/dev/null 2>&1; then
  eval "$(fnm env --use-on-cd --shell bash)"
fi
# --- AOSP ENV END ---
EOF

source ~/.bashrc
```

> Note: the lines in `~/.bashrc` use `$HOME` so they work for any user. The versions are hardcoded here, so update them when you install a newer SDK.

Zsh users: add the same block to `~/.zshrc`, and use `fnm env --use-on-cd --shell zsh`.

---

### Part 14: Verification

Run each command and confirm it prints a version:

```bash
java -version
clang --version
ld.lld --version
node --version
npm --version
fnm --version
git --version
git lfs version
ccache --version
~/.bin/repo --version
apktool --version
sdkmanager --version
adb version
echo "NDK_HOME=$NDK_HOME"
echo "JAVA_HOME=$JAVA_HOME"
```

If any line reports *command not found*, open a new terminal or run `source ~/.bashrc`, then check that Part 13 was applied.

---

## 5. Working with AOSP sources

### 5.1 Shallow repo init (depth=1)

A full AOSP history is hundreds of gigabytes. `--depth=1` fetches only the latest commit of every project, which cuts download size and time substantially.

```bash
mkdir -p ~/aosp && cd ~/aosp

repo init \
  -u https://android.googlesource.com/platform/manifest \
  -b main \
  --depth=1 \
  --partial-clone \
  --no-use-superproject
```

Choose the branch to match your goal:

| Goal | `-b` value |
|---|---|
| Latest AOSP development | `main` |
| Latest stable release | `android-latest-release` |
| A specific release | a tag such as `android-17.0.0_r1` (check the exact name at source.android.com/docs/setup/reference/build-numbers) |

Flag reference:

| Flag | Meaning |
|---|---|
| `--depth=1` | Shallow clone with only the latest commit per project |
| `--partial-clone` | Fetch blobs on demand, which speeds up the initial fetch |
| `--no-use-superproject` | Avoid the superproject mechanism for a simpler, predictable checkout |
| `--clone-bundle` / `--no-clone-bundle` | Use or skip the pre-packaged bundles (skip them for shallow syncs) |
| `--git-lfs` | Enable Git LFS in the manifest (only needed when a project requires it) |

> Shallow clones have no full history, so `git log` shows only one commit. To convert a project to a full clone later, run `git fetch --unshallow` inside it. Do this only for projects you need to browse in depth.

### 5.2 Syncing with `repo sync -d`

Full sync with the flags that matter for AOSP:

```bash
repo sync -c -j"$(nproc)" \
  --no-clone-bundle \
  --no-tags \
  --optimized-fetch \
  --prune \
  -d
```

| Flag | Meaning |
|---|---|
| `-c` / `--current-branch` | Fetch only the branch named in the manifest |
| `-j N` | Parallel jobs; `$(nproc)` uses all threads (20 on the i7-12700KF) |
| `--no-clone-bundle` | Skip bundle downloads; they are not compatible with shallow fetches |
| `--no-tags` | Skip tags, which AOSP does not need for the build |
| `--optimized-fetch` | Skip fetching projects whose pinned commit is already present |
| `--prune` | Delete local branches that no longer exist upstream |
| `-d` / `--detach` | Check out each project in **detached HEAD** mode, matching the manifest's pinned revision. This is the recommended mode for building AOSP. |

Why `-d` matters: without it, `repo` creates and updates local branches, and those branches can drift from upstream. With `-d`, every project sits at exactly the revision the manifest specifies.

### 5.3 Hard-resetting every project to origin

Use this when local changes must be thrown away and every project must match origin again. **It deletes uncommitted work**, so commit or stash anything you need first.

#### Step 1: Fetch first, without touching working trees

Network-only sync downloads new objects and changes nothing on disk:

```bash
repo sync -n -c -j"$(nproc)" --no-clone-bundle --no-tags --optimized-fetch
```

Confirm the fetch worked before going further:

```bash
repo forall -c 'echo "$REPO_PATH  $(git rev-parse --short HEAD)  $REPO_RREV"' | head -20
```

#### Step 2: Update working trees to the manifest revision, overriding local state

```bash
repo sync -l -d -c --force-sync --force-remove-dirty --prune
```

| Flag | Meaning |
|---|---|
| `-l` / `--local-only` | Do not touch the network, so it uses the objects fetched in Step 1 |
| `--force-sync` | Overwrite local changes that conflict with the manifest |
| `--force-remove-dirty` | Delete projects that have uncommitted changes |

#### Step 3: Hard reset and clean each project to origin

`REPO_RREV` is the remote revision from the manifest, for example `refs/heads/main`. Each project is reset to that revision on origin:

```bash
repo forall -j"$(nproc)" -c '
  git fetch --depth=1 origin "$REPO_RREV" &&
  git reset --hard FETCH_HEAD &&
  git clean -ffdx
'
```

What each command does:

| Command | Effect |
|---|---|
| `git fetch --depth=1 origin "$REPO_RREV"` | Fetch the latest commit of the pinned branch from origin |
| `git reset --hard FETCH_HEAD` | Make the working tree and index match that commit exactly |
| `git clean -ffdx` | Remove every untracked and ignored file, including build leftovers inside project directories |

`git clean -ffdx` is the step that removes everything not tracked. The top-level `out/` directory is outside all projects, so it is not affected.

#### Step 4: Verify

```bash
repo status                       # should print nothing
repo forall -c 'git status --short' | head
repo forall -c 'git log -1 --oneline' | head -5
```

#### A one-shot command

To run all three steps together:

```bash
cd ~/aosp && \
repo sync -n -c -j"$(nproc)" --no-clone-bundle --no-tags --optimized-fetch && \
repo sync -l -d -c --force-sync --force-remove-dirty --prune && \
repo forall -j"$(nproc)" -c 'git fetch --depth=1 origin "$REPO_RREV" && git reset --hard FETCH_HEAD && git clean -ffdx' && \
repo status
```

#### Projects pinned to a commit hash

If a project's manifest entry pins a SHA rather than a branch, `git fetch origin "$REPO_RREV"` may fail because a raw SHA is not always fetchable. In that case, use:

```bash
repo forall -j"$(nproc)" -c '
  git reset --hard "$REPO_LREV" 2>/dev/null || git reset --hard FETCH_HEAD;
  git clean -ffdx
'
```

### 5.4 Useful repo commands

| Command | Purpose |
|---|---|
| `repo status` | Show uncommitted changes across all projects |
| `repo branches` | List local branches in every project |
| `repo start <name> --all` | Create a topic branch in every project |
| `repo abandon <name>` | Delete a topic branch in every project |
| `repo forall -p -c 'git diff'` | Show diffs with project names |
| `repo manifest -r -o snapshot.xml` | Save a pinned snapshot of every project's current commit |
| `repo sync -n` | Fetch only (no working-tree changes) |
| `repo sync -l` | Update working trees only (no network) |
| `repo gc` | Compact the object store across all projects |
| `repo info` | Show the manifest branch and commit for each project |

Shallow clones and `repo gc` work well together. Run `repo gc` after a few syncs if disk space gets tight.

### 5.5 Building

After the sync, set up the build environment and pick a target:

```bash
cd ~/aosp
source build/envsetup.sh
lunch                              # interactive list of targets
# or non-interactively, for the emulator:
lunch sdk_phone64_x86_64-trunk_staging-userdebug

m -j"$(nproc)"                     # full build
```

Build outputs appear under `out/`. For an incremental build of a single module:

```bash
m <module-name> -j"$(nproc)"
```

Check the ccache hit rate after a build:

```bash
ccache -s
```

---

## 6. Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `apt.llvm.org` installer fails | No packages for 26.04 yet | Use the Ubuntu fallback (Part 3, 3b) |
| `node` is an old version | Another Node install earlier in `PATH` | `which -a node`, then remove the other install or fix the order |
| `java -version` shows the wrong JDK | Alternative not switched | `sudo update-java-alternatives -l` then `--set` the LTS entry |
| `sdkmanager` says licenses not accepted | Licenses never accepted | `yes \| sdkmanager --licenses` |
| `adb devices` shows nothing | udev rules missing or user not in group | Re-do Part 10, reconnect the cable, check USB debugging |
| `Permission denied` on `/dev/kvm` | `kvm` group not active | Log out and back in, then `groups` |
| GitHub API returns HTTP 403 | Unauthenticated rate limit | `export GITHUB_TOKEN=...` before running the script |
| `repo init` SSL errors | Corporate proxy or outdated CA | Install corporate CA certificates into `/usr/local/share/ca-certificates` and run `sudo update-ca-certificates` |
| `repo sync` fails on a dirty tree | Local changes block the update | Use `--force-sync --force-remove-dirty` (section 5.3) |
| Build fails with `CCACHE` messages | Wrong ccache variable | Use `CCACHE_MAXSIZE`, not `CCACHE_SIZE` |
| `pip install` refused | PEP 668 system protection | Use a virtual environment (Part 1d) |
| Script stops with `apt-get install failed` | A package is missing or conflicts on this release | Run `grep -E '^(E:\|W: Failed)' /var/log/aosp-setup/setup_*.log \| tail`, which names the exact package. Re-run the script (v3.1 skips unavailable packages automatically) |
| `Permission denied (publickey)` on clone | SSH key missing or not added to GitHub | Run `ssh -T git@github.com`; add the key from Part 5b under GitHub → SSH keys, and authorize it for SSO |
| `403` or `Write access not granted` on clone | Account has no access to the repository | Ask the org owner to add your GitHub account, then accept the invitation |
| A KDE password dialog (ksshaskpass) or a stored login is used | Old `credential.helper` or stored credentials | Run Part 5c, clear the entry in KDE Wallet Manager, delete `~/.git-credentials` |
| Setup looks idle during a long install | Earlier versions hid apt output in the log | v4.0 shows a live line for every command: elapsed time, packages unpacked, current action. Check the log for detail |
| `Failed to find package 'platforms;android-37'` | Platform IDs can carry minor versions (for example `android-37.1`) | v4.0 selects the exact ID from the sdkmanager listing and falls back to the next newest if needed |
| `update-java-alternatives: file does not exist …jinfo` | The JDK's `.jinfo` file is missing on this release | v4.0 pins each JDK tool with `update-alternatives --set` |
| `clang: command not found` after LLVM install | llvm.sh installed `clang-N` without the unversioned name | v4.0 finds `/usr/lib/llvm-*/bin` and registers each tool itself |
| Script ends with a "Packages skipped" list | Those names do not exist on 26.04.1 | Harmless for most of them. Search for an alternative with `apt-cache search <keyword>` if you need one |

Review the script log at `/var/log/aosp-setup/` for any step that failed.

---

## 7. Rolling back or uninstalling

Remove the AOSP environment block from `~/.bashrc`:

```bash
sed -i '/# --- AOSP ENV START ---/,/# --- AOSP ENV END ---/d' ~/.bashrc
```

Remove system-wide files:

```bash
sudo rm -f /etc/profile.d/aosp-dev.sh
sudo rm -f /etc/udev/rules.d/51-android.rules
sudo rm -f /usr/local/bin/apktool /usr/local/bin/apktool.jar
sudo rm -f /usr/local/bin/fnm /usr/local/bin/node /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack
sudo rm -rf /opt/fnm
```

Remove the toolchains:

```bash
sudo apt-get remove --purge -y "openjdk-*-jdk" "openjdk-*-jre"
sudo apt-get autoremove -y
rm -rf ~/Android ~/.bin/repo ~/.ccache
```


---

## 8. Script reference

File: `setup_aosp_kubuntu.sh`. Log: `/var/log/aosp-setup/`.

| Step | What it does | Asks? |
|---|---|---|
| 1 | Release check; apt index refresh; optional `apt-get upgrade`; base helper tools. No repositories are added. | Upgrade |
| 2 | **Optional:** enables universe and multiverse | Default No |
| 3 | **Optional:** git-core PPA | Default No |
| 4 | Mandatory core build packages (ccache, git-lfs, Python, make...) | Step |
| 5 | AOSP build libraries (names checked against the release) | Step |
| 6 | Optional and extra libraries (ncurses resolved by name) | Step |
| 7 | i386 multiarch and 32-bit libraries | Step |
| 8 | Latest LTS OpenJDK + JRE, pinned and verified as the system default (newest release offered as an option) | Step, JDK choice |
| 9 | Latest LLVM from apt.llvm.org (Ubuntu clang fallback); priority from the real major version | Step |
| 10 | fnm, latest Node.js LTS in `/opt/fnm`, linked system-wide | Step |
| 11 | Git LFS; removes any old `credential.helper = manager`; git name and email. Git Credential Manager is not used. | Step, name, email |
| 12 | ccache 100G | Step |
| 13 | Google git-repo in `~/.bin/repo` | Step |
| 14 | Android SDK: newest platform (including minor IDs such as `android-37.1`), build-tools, NDK | Step, licences |
| 15 | Apktool (latest release), system-wide | Step |
| 16 | Android udev rules | Step |
| 17 | KVM and libvirt; `kvm`/`libvirt` group membership | Step, each group |
| 18 | KWallet Manager (`kwalletmanager`, apt); Flatpak: Telegram, Chrome, Firefox, Android Studio (one at a time, each revertible) | Step |
| 19 | `/etc/profile.d/aosp-dev.sh` and the `~/.bashrc` block | Step |
| 20 | Verification table | Step |

Each step records what it changed (files backed up, packages installed, groups added). If the step is aborted or fails, those changes are undone in reverse order. Completed steps are listed in `/var/lib/aosp-setup/state`, and backups are kept in `/var/log/aosp-setup/backup_<timestamp>/`.

Environment overrides: `GIT_USER_NAME`, `GIT_USER_EMAIL`, `GITHUB_TOKEN`, `CCACHE_SIZE`, `ANDROID_API`, `CMDLINE_TOOLS_URL`, `APKTOOL_FALLBACK_VERSION`, `SKIP_LLVM`, `SKIP_KVM`, `SKIP_FLATPAK`. The git-core PPA is now a prompted step (Step 2), not a variable.

---

*Maintained by Omkar Parte, Digimend Labs.*
