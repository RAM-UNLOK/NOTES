#!/usr/bin/env bash
# ==============================================================================
# AOSP Build Environment Setup & Updater  (v4.0)
# Target OS : Ubuntu / Kubuntu 26.04.1 LTS
# Target    : AOSP (main) and the Android 17 (API 37) SDK
# Hardware  : Intel i7-12700KF (20 threads) & AMD RX 6800 XT
# Author    : Omkar Parte (Digimend Labs)
#
# Interactive by default:
#   * every step asks before it runs:  [Y]es  [s]kip  [q]uit
#   * critical choices are always asked (universe/multiverse, PPA, SDK licences,
#     git identity, group membership), unless --yes is given
#   * live progress for every install and download: elapsed time, packages
#     unpacked so far, and the current action
#   * Ctrl+C opens the abort menu:
#       r  revert the incomplete step and exit        (safe, recommended)
#       e  exit now and keep partial changes
#       c  continue
#     While a package command is running, the menu waits for it to finish
#     before reverting, so dpkg is never cut off mid-way unless you choose 'f'.
#
# Usage:  sudo bash setup_aosp_kubuntu.sh [--yes]
#   --yes   accept defaults without asking (unattended re-run)
#
# Environment overrides: GIT_USER_NAME, GIT_USER_EMAIL, GITHUB_TOKEN, CCACHE_SIZE,
#   ANDROID_API (e.g. 37), CMDLINE_TOOLS_URL, APKTOOL_FALLBACK_VERSION,
#   SKIP_LLVM=1, SKIP_KVM=1, SKIP_FLATPAK=1
# ==============================================================================

set -Eeuo pipefail   # -E: ERR trap is inherited by functions
export DEBIAN_FRONTEND=noninteractive

# ── Root check (before anything else) ─────────────────────────────────────────
if [[ "$EUID" -ne 0 ]]; then
  echo "Run with sudo:  sudo bash $0" >&2
  exit 1
fi
ACTUAL_USER="${SUDO_USER:-}"
if [[ -z "$ACTUAL_USER" || "$ACTUAL_USER" == "root" ]]; then
  echo "Run via sudo from your normal user account (not a root shell)." >&2
  exit 1
fi
ACTUAL_HOME="$(getent passwd "$ACTUAL_USER" | cut -d: -f6)"

# ── Options ───────────────────────────────────────────────────────────────────
TOTAL_STEPS=20
ASSUME_YES=0
STEP_PROMPTS=1
for arg in "$@"; do
  case "$arg" in
    -y|--yes)  ASSUME_YES=1 ;;
    -h|--help) sed -n '2,27p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

# ── Runtime state ─────────────────────────────────────────────────────────────
ABORT_REQUESTED=0
ABORT_MENU_OPEN=0
IN_PROGRESS=0
PENDING_REVERT=0
REVERTING=0
CURRENT_STEP=""
CURRENT_TITLE=""
UNDO_STACK=()
COMPLETED_STEPS=()
SKIPPED_STEPS=()
SKIPPED_PKGS=()
declare -A BACKED_UP=()

JAVA_HOME=""; JDK_MAJOR=""; LLVM_HOME=""; NODE_LTS=""
SDKMANAGER=""; API_ID=""; API=""; BT=""; NDK=""
GIT_USER_NAME="${GIT_USER_NAME:-Omkar Parte}"
GIT_USER_EMAIL="${GIT_USER_EMAIL:-rakmoparte@gmail.com}"
ANDROID_SDK="$ACTUAL_HOME/Android/Sdk"
CCACHE_DIR_USER="$ACTUAL_HOME/.ccache"
CCACHE_SIZE="${CCACHE_SIZE:-100G}"
FNM_DIR="/opt/fnm"
APKTOOL_FALLBACK_VERSION="${APKTOOL_FALLBACK_VERSION:-2.12.1}"
SKIP_LLVM="${SKIP_LLVM:-0}"
SKIP_KVM="${SKIP_KVM:-0}"
SKIP_FLATPAK="${SKIP_FLATPAK:-0}"
FLATPAK_APPS=(org.telegram.desktop com.google.Chrome org.mozilla.firefox com.google.AndroidStudio)
CORE_PKGS=(build-essential make ccache git git-lfs python3 python3-venv python-is-python3 zip unzip bc bison flex gperf)
LIB_PKGS=(ninja-build schedtool zlib1g-dev libgl1-mesa-dev libx11-dev x11proto-core-dev libxml2-utils xsltproc
          libssl-dev libelf-dev libbz2-dev lz4 lzop liblzma-dev squashfs-tools rsync imagemagick pngcrush
          python3-pip python3-protobuf protobuf-compiler libprotobuf-dev cmake automake autoconf libtool pkg-config
          fakeroot dpkg-dev patchelf android-sdk-libsparse-utils erofs-utils gnupg)
OPT_PKGS=(libreadline-dev libsdl2-dev libcurl4-openssl-dev libexpat1-dev libnghttp2-dev nghttp2 gettext
          7zip 7zip-rar unrar rar sharutils uudeview mpack arj cabextract rename brotli libghc-bzlib-dev
          aria2 optipng fontconfig policycoreutils policycoreutils-python-utils python3-networkx
          asciidoc xmlto docbook2x libxml-sax-base-perl libxml-simple-perl libswitch-perl maven pwgen minicom xorg-dev)
I386_PKGS=(gcc-multilib g++-multilib libc6-dev-i386 lib32z1-dev lib32stdc++6 lib32readline-dev)
KVM_PKGS=(qemu-system-x86 libvirt-daemon-system libvirt-clients bridge-utils virtinst virt-manager)
APT_OPTS=(-y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

# ── Colours & logging ─────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'

LOG_DIR="/var/log/aosp-setup"
TS="$(date +%Y%m%d_%H%M%S)"
LOG_FILE="$LOG_DIR/setup_$TS.log"
BACKUP_DIR="$LOG_DIR/backup_$TS"
STATE_DIR="/var/lib/aosp-setup"
STATE_FILE="$STATE_DIR/state"
mkdir -p "$LOG_DIR" "$BACKUP_DIR/files" "$STATE_DIR"
echo "=== AOSP Setup Log — $(date) ===" > "$LOG_FILE"

_log()    { printf '%b\n' "$*" | sed 's/\x1b\[[0-9;]*m//g' >> "$LOG_FILE"; }
info()    { echo -e "${CYAN}[INFO]${RESET}  $*";   _log "[INFO]  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; _log "[OK]    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; _log "[WARN]  $*"; }
error()   { echo -e "${RED}[ERROR]${RESET} $*" >&2; _log "[ERROR] $*"; }
header() {
  echo -e "\n${BOLD}${CYAN}━━━ $* ━━━${RESET}"
  _log ""; _log "=== $* ==="
}

# ══════════════════════════════════════════════════════════════════════════════
# Generic helpers
# ══════════════════════════════════════════════════════════════════════════════

as_user() { sudo -H -u "$ACTUAL_USER" "$@"; }

# add_undo <command...> — push a command (quoted safely) onto the undo stack
add_undo() { UNDO_STACK+=("$(printf '%q ' "$@")"); }

# ask_yes_no "question" Y|N — exit status 0 means yes
ask_yes_no() {
  local q="$1" def="$2" ans="" hint
  if [[ "$def" == Y ]]; then hint="Y/n"; else hint="y/N"; fi
  if (( ASSUME_YES )); then
    ans="$def"
  else
    read -rp "  $q [$hint]: " ans </dev/tty || ans=""
  fi
  ans="${ans:-$def}"
  if [[ "$ans" =~ ^[Yy]$ ]]; then return 0; fi
  return 1
}

# ask_step <num> <Y|N> — 0 = run, 1 = skip; 'q' exits cleanly
ask_step() {
  local num="$1" def="$2" ans=""
  if (( ASSUME_YES || ! STEP_PROMPTS )); then
    [[ "$def" == Y ]] && return 0
    return 1
  fi
  echo -e "  ${BOLD}Approve Step $num?${RESET}  [Y] apply this step   [s] skip it   [q] quit setup   (default: $def)"
  read -rp "  > " ans </dev/tty || ans=""
  ans="${ans:-$def}"
  case "$ans" in
    [Yy]*)       return 0 ;;
    [Ss]*|[Nn]*) return 1 ;;
    [Qq]*)       info "Stopped before Step $num. Completed steps are kept."; exit 0 ;;
    *)           [[ "$def" == Y ]] && return 0; return 1 ;;
  esac
}

# component_enabled <name> — is an apt component (universe, multiverse) enabled?
component_enabled() {
  grep -rhsqE "^Components:.*\b$1\b|^deb .*\b$1\b" /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null
}

# gh_api <path> — GitHub REST API (uses GITHUB_TOKEN if set)
gh_api() {
  local -a args=(-fsSL --retry 3 -H "Accept: application/vnd.github+json")
  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    args+=(-H "Authorization: Bearer $GITHUB_TOKEN")
  fi
  curl "${args[@]}" "https://api.github.com/$1"
}

# fetch <url> <dest> — download with retries (output goes to the log)
fetch() { curl -fsSL --retry 3 --retry-delay 2 -o "$2" "$1" >> "$LOG_FILE" 2>&1; }

# show <label> <cmd...> — print the first line of a tool's version output
show() {
  local label="$1"; shift
  local out
  out="$("$@" 2>&1 | head -1 || true)"
  printf '  %-16s %s\n' "$label" "${out:-NOT FOUND}"
}

show_apt_errors() {
  grep -E '^(E:|W: Failed)' "$LOG_FILE" | tail -8 | sed 's/^/    /' >&2 || true
}

# ══════════════════════════════════════════════════════════════════════════════
# Progress runner — every long command goes through here
# ══════════════════════════════════════════════════════════════════════════════

# run_progress <label> <command...>
# Runs the command in the background (output → log) and shows a live status line.
# Background jobs in a non-interactive shell ignore SIGINT, so Ctrl+C is handled
# here instead of killing dpkg mid-way.
run_progress() {
  local label="$1"; shift
  local off t0 pid rc=0 i=0 frame n cur
  local spin='|/-\'
  off="$(stat -c %s "$LOG_FILE")"
  t0=$SECONDS
  IN_PROGRESS=1
  "$@" >> "$LOG_FILE" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    frame="${spin:$(( i % 4 )):1}"
    i=$(( i + 1 ))
    cur="$(tail -c +"$(( off + 1 ))" "$LOG_FILE" | tr '\r' '\n' | grep -vE '^[[:space:]]*$|^\[(INFO|OK|WARN|ERROR)\]' | tail -1 | cut -c1-70 || true)"
    n="$(tail -c +"$(( off + 1 ))" "$LOG_FILE" | tr '\r' '\n' | grep -c '^Unpacking' || true)"
    printf '\r  %s %-34s %02d:%02d  %4s pkgs  %s\033[K' \
      "$frame" "$label" $(( (SECONDS - t0) / 60 )) $(( (SECONDS - t0) % 60 )) "${n:-0}" "$cur"
    if (( ABORT_REQUESTED )); then
      handle_abort_during "$pid"
    fi
    sleep 0.5 || true
  done
  wait "$pid" 2>/dev/null || rc=$?
  IN_PROGRESS=0
  printf '\r\033[K'
  if (( rc == 0 )); then success "$label"; else warn "$label — exit $rc (see log)"; fi
  check_pending_revert
  return "$rc"
}

handle_abort_during() {
  local pid="$1" ans=""
  ABORT_REQUESTED=0
  ABORT_MENU_OPEN=1
  printf '\n'
  warn "Abort requested while a command is running."
  echo "  [w] Wait for it to finish safely, then revert this step   (recommended, default)"
  echo "  [f] Force-stop it now, then revert (dpkg is repaired afterwards)"
  echo "  [c] Continue normally"
  read -rp "  Choice [w/f/c]: " ans </dev/tty || ans="w"
  ABORT_MENU_OPEN=0
  case "${ans:-w}" in
    [Ff]) PENDING_REVERT=1
          pkill -TERM -P "$pid" 2>/dev/null || true
          kill -TERM "$pid" 2>/dev/null || true
          warn "Stop signal sent." ;;
    [Cc]) info "Continuing." ;;
    *)    PENDING_REVERT=1
          info "Will revert once the current command finishes." ;;
  esac
}

check_pending_revert() {
  if (( PENDING_REVERT )); then
    PENDING_REVERT=0
    revert_current_step
    info "Stopped on your request. The incomplete step was reverted."
    exit 130
  fi
}

# ══════════════════════════════════════════════════════════════════════════════
# Undo / revert machinery
# ══════════════════════════════════════════════════════════════════════════════

snapshot_packages() {
  dpkg-query -W -f='${Package}\t${db:Status-Status}\n' 2>/dev/null \
    | awk -F'\t' '$2=="installed"{print $1}' | sort -u > "$1" || true
}

# undo_new_packages <before-file> — purge packages installed since the snapshot
undo_new_packages() {
  local before="$1" now new
  local -a pkgs=()
  now="$(mktemp)"
  snapshot_packages "$now"
  new="$(comm -13 "$before" "$now" | tr '\n' ' ' || true)"
  rm -f "$now"
  if [[ -n "${new// /}" ]]; then
    read -ra pkgs <<< "$new"
    info "Removing packages installed by the incomplete step: ${pkgs[*]}"
    apt-get remove --purge -y "${pkgs[@]}" >> "$LOG_FILE" 2>&1 \
      || warn "Some packages could not be removed (see log)."
  fi
}

restore_path() { cp -a "$1" "$2"; }
restore_dir()  { rm -rf "$2"; cp -a "$1" "$2"; }
udev_reload()  { udevadm control --reload-rules 2>/dev/null || true; udevadm trigger 2>/dev/null || true; }

# backup_path <file> — save a file so this step can restore it on revert
backup_path() {
  local p="$1" key="$CURRENT_STEP:$1" bk
  if [[ -n "${BACKED_UP[$key]:-}" ]]; then return 0; fi
  BACKED_UP[$key]=1
  bk="$BACKUP_DIR/files/${CURRENT_STEP}_$(echo "$p" | tr '/' '_')"
  if [[ -e "$p" || -L "$p" ]]; then
    cp -a "$p" "$bk"
    add_undo restore_path "$bk" "$p"
  else
    add_undo rm -f "$p"
  fi
}

# backup_dir <dir> — save a whole directory so this step can restore it on revert
backup_dir() {
  local d="$1" key="$CURRENT_STEP:$1" bk
  if [[ -n "${BACKED_UP[$key]:-}" ]]; then return 0; fi
  BACKED_UP[$key]=1
  bk="$BACKUP_DIR/files/${CURRENT_STEP}_$(echo "$d" | tr '/' '_')"
  if [[ -d "$d" ]]; then
    rm -rf "$bk"; cp -a "$d" "$bk"
    add_undo restore_dir "$bk" "$d"
  fi
}

# revert_current_step — undo every action of the incomplete step, newest first
revert_current_step() {
  if [[ -z "$CURRENT_STEP" ]]; then
    info "No incomplete step to revert."
    return 0
  fi
  REVERTING=1
  warn "Reverting incomplete Step $CURRENT_STEP: $CURRENT_TITLE"
  dpkg --configure -a >> "$LOG_FILE" 2>&1 || true
  local i
  for (( i=${#UNDO_STACK[@]}-1; i>=0; i-- )); do
    _log "undo: ${UNDO_STACK[i]}"
    if ! eval "${UNDO_STACK[i]}" >> "$LOG_FILE" 2>&1; then
      warn "Could not undo: ${UNDO_STACK[i]} (see log)"
    fi
  done
  success "Step $CURRENT_STEP reverted."
  CURRENT_STEP=""; CURRENT_TITLE=""; UNDO_STACK=(); REVERTING=0
}

begin_step() {
  CURRENT_STEP="$1"; CURRENT_TITLE="$2"; UNDO_STACK=()
  local before="$BACKUP_DIR/pkgs-$1.before"
  snapshot_packages "$before"
  add_undo undo_new_packages "$before"
}

commit_step() {
  echo "$1 $(date -Iseconds) $2" >> "$STATE_FILE"
  COMPLETED_STEPS+=("$1: $2")
  CURRENT_STEP=""; CURRENT_TITLE=""; UNDO_STACK=()
  success "Step $1 complete."
}

# ══════════════════════════════════════════════════════════════════════════════
# Failure and abort handling
# ══════════════════════════════════════════════════════════════════════════════

fail_step() {
  error "$1"
  show_apt_errors
  error "Full log: $LOG_FILE"
  if [[ -n "$CURRENT_STEP" ]]; then
    if ask_yes_no "Revert the incomplete Step $CURRENT_STEP now? (recommended)" Y; then
      revert_current_step
    else
      warn "Partial changes kept. Completed steps are recorded in $STATE_FILE."
    fi
  fi
  exit 1
}

on_error() {
  local rc=$? line="${BASH_LINENO[0]}" cmd="$BASH_COMMAND"
  # A failure inside a $(...) subshell: exit quietly; the parent shell's
  # failing statement then reports it once.
  if [[ "$BASHPID" != "$$" ]]; then exit "$rc"; fi
  if (( REVERTING )); then return 0; fi
  error "Unexpected failure at line $line (exit $rc): $cmd"
  fail_step "Step ${CURRENT_STEP:-(setup)} stopped"
}

abort_menu() {
  ABORT_MENU_OPEN=1
  echo ""
  warn "Abort requested."
  if [[ -n "$CURRENT_STEP" ]]; then
    echo "  [r] Revert the incomplete Step $CURRENT_STEP and exit   (safe, recommended)"
  else
    echo "  [r] (no incomplete step to revert)"
  fi
  echo "  [e] Exit now and keep partial changes (re-run later; completed steps are kept)"
  echo "  [c] Continue"
  local ans=""
  read -rp "  Choice [r/e/c] (default c): " ans </dev/tty || ans="c"
  ABORT_MENU_OPEN=0
  case "${ans:-c}" in
    [Rr]) revert_current_step; info "Stopped. Revert complete."; exit 130 ;;
    [Ee]) info "Exited. Partial changes kept. Log: $LOG_FILE"; exit 130 ;;
    *)    info "Continuing." ;;
  esac
}

on_interrupt() {
  if (( ABORT_MENU_OPEN )); then return 0; fi
  if (( IN_PROGRESS )); then
    ABORT_REQUESTED=1
    return 0
  fi
  abort_menu
}

# ══════════════════════════════════════════════════════════════════════════════
# apt helpers (all installs go through run_progress)
# ══════════════════════════════════════════════════════════════════════════════

apt_update() {
  if ! run_progress "Refreshing package lists" apt-get update; then
    fail_step "apt-get update failed."
  fi
}

# apt_install <pkgs...> — required packages; stops the step on failure
apt_install() {
  info "Packages: $*"
  if ! run_progress "Installing $# package(s)" apt-get install "${APT_OPTS[@]}" "$@"; then
    fail_step "apt-get install failed for: $*"
  fi
}

# apt_install_optional <pkgs...> — batch first, then one by one; never stops the step
apt_install_optional() {
  if run_progress "Installing $# package(s)" apt-get install "${APT_OPTS[@]}" "$@"; then
    return 0
  fi
  warn "Batch had failures; installing one by one …"
  local p
  for p in "$@"; do
    if ! run_progress "Installing $p" apt-get install "${APT_OPTS[@]}" "$p"; then
      warn "Skipped (not available or failed): $p"
      SKIPPED_PKGS+=("$p")
    fi
  done
}

pkg_available() {
  local cand
  cand="$(apt-cache policy "$1" 2>/dev/null | awk '/Candidate:/ {print $2}')"
  [[ -n "$cand" && "$cand" != "(none)" ]]
}

# apt_install_available <pkgs...> — install only names this release provides
apt_install_available() {
  local -a ok=()
  local p
  for p in "$@"; do
    if pkg_available "$p"; then
      ok+=("$p")
    else
      warn "Not available on this release, skipped: $p"
      SKIPPED_PKGS+=("$p")
    fi
  done
  if (( ${#ok[@]} > 0 )); then
    apt_install_optional "${ok[@]}"
  fi
}

# apt_install_first "a|b|c" ... — per group, install the first name that exists
apt_install_first() {
  local group c picked
  local -a cands list=()
  for group in "$@"; do
    IFS='|' read -ra cands <<< "$group"
    picked=""
    for c in "${cands[@]}"; do
      if pkg_available "$c"; then picked="$c"; break; fi
    done
    if [[ -n "$picked" ]]; then
      list+=("$picked")
    else
      warn "No candidate available for: $group"
      SKIPPED_PKGS+=("$group")
    fi
  done
  if (( ${#list[@]} > 0 )); then
    apt_install_optional "${list[@]}"
  fi
}


# explain <text> — one line of plain-language detail shown before a decision
explain() { echo -e "  ${CYAN}›${RESET} $*"; _log "  > $*"; }

pkg_status() { dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null || true; }

# show_apt_plan <pkgs...> — list each package with its real apt description,
# then ask apt (simulation only, nothing is installed) for size and dependency counts
show_apt_plan() {
  local p st desc sim
  local -a new=()
  echo -e "  ${BOLD}Packages:${RESET}"
  for p in "$@"; do
    if ! pkg_available "$p"; then
      echo "    ✖ $p — no install candidate in apt lists, will be skipped"
      continue
    fi
    st="$(pkg_status "$p")"
    desc="$(apt-cache show --no-all-versions "$p" 2>/dev/null \
             | awk -F': ' '/^Description:/{print $2; exit}' | cut -c1-62 || true)"
    if [[ "$st" == "installed" ]]; then
      echo "    ✔ $p — already installed"
    else
      echo "    + $p — ${desc:-no description}"
      new+=("$p")
    fi
  done
  if (( ${#new[@]} > 0 )); then
    sim="$(apt-get -s install "${APT_OPTS[@]}" "${new[@]}" 2>/dev/null || true)"
    echo -e "  ${BOLD}Estimate:${RESET} ${#new[@]} new package(s), plus dependencies:"
    grep -E '^(Need to get|After this operation)' <<< "$sim" | sed 's/^/    /' || true
    echo "    Total packages apt will add: $(grep -c '^Inst ' <<< "$sim" || true)"
  else
    echo "  Estimate: nothing new to install."
  fi
}

# resolve_jdk_major — newest LTS OpenJDK major in apt (17, 21, 25, 29, ...)
resolve_jdk_major() {
  local n
  while read -r n; do
    if (( n >= 17 && (n - 17) % 4 == 0 )); then
      echo "$n"
      return 0
    fi
  done < <(apt-cache pkgnames openjdk 2>/dev/null \
            | grep -oE '^openjdk-[0-9]+-jdk$' | grep -oE '[0-9]+' | sort -rn || true)
  return 0
}

# jdk_candidates — every openjdk-N-jdk in apt, newest first
jdk_candidates() {
  apt-cache pkgnames openjdk 2>/dev/null \
    | grep -oE '^openjdk-[0-9]+-jdk$' | grep -oE '[0-9]+' | sort -rn || true
}

# pin_jdk — make the chosen JDK the default for every JDK tool, then prove it
pin_jdk() {
  local f name major cur
  for f in "$JAVA_HOME"/bin/*; do
    [[ -x "$f" ]] || continue
    name="$(basename "$f")"
    if ! update-alternatives --query "$name" >/dev/null 2>&1; then
      update-alternatives --install "/usr/bin/$name" "$name" "$f" 1000 >> "$LOG_FILE" 2>&1 \
        || warn "Could not register $name"
    fi
    update-alternatives --set "$name" "$f" >> "$LOG_FILE" 2>&1 \
      || warn "Could not set $name to $f (see log)"
  done

  # Verify rather than assume: the default must point at the new JDK.
  cur="$(readlink -f /usr/bin/java 2>/dev/null || true)"
  if [[ "$cur" != "$JAVA_HOME/bin/java" ]]; then
    fail_step "/usr/bin/java points to '$cur', not '$JAVA_HOME/bin/java'. The default was not set."
  fi
  major="$(java -version 2>&1 | head -1 | grep -oE '"[0-9]+' | tr -d '"' || true)"
  if [[ "$major" != "$JDK_MAJOR" ]]; then
    fail_step "'java -version' reports major $major, expected $JDK_MAJOR."
  fi
  success "Default verified: java $major from $JAVA_HOME"
}

# step_optional_repos — universe/multiverse. Never runs unless approved in this step.
step_optional_repos() {
  local r missing=()
  for r in universe multiverse; do
    if component_enabled "$r"; then
      info "$r is already enabled. Nothing to add."
    else
      missing+=("$r")
    fi
  done
  if (( ${#missing[@]} == 0 )); then
    success "Both components are already enabled."
    return 0
  fi
  backup_dir /etc/apt/sources.list.d
  backup_path /etc/apt/sources.list
  local r
  for r in "${missing[@]}"; do
    if ! run_progress "Enabling $r" add-apt-repository -y "$r"; then
      fail_step "Could not enable $r."
    fi
  done
  apt_update
}

plan_optional_repos() {
  local r
  explain "Optional. Off by default. Nothing is added unless you approve this step."
  explain "universe and multiverse are Ubuntu's community-maintained package sets."
  explain "They are NOT needed for most AOSP builds. Some extras such as ccache or git-lfs may need universe if your release does not ship them elsewhere."
  for r in universe multiverse; do
    if component_enabled "$r"; then
      echo "    ✔ $r — already enabled, nothing to do"
    else
      echo "    + $r — would run: sudo add-apt-repository -y $r"
    fi
  done
}

# ══════════════════════════════════════════════════════════════════════════════
# Steps — each is a function. run_step wraps it with prompts, undo and commit.
# ══════════════════════════════════════════════════════════════════════════════

step_repos() {
  # shellcheck disable=SC1091
  . /etc/os-release
  info "Detected: ${PRETTY_NAME:-unknown}"
  if [[ "${VERSION_ID:-}" != "26.04" ]]; then
    warn "This script is written for Ubuntu 26.04.x; detected ${VERSION_ID:-unknown}."
    if ! ask_yes_no "Continue on this release anyway?" N; then
      error "Stopped: unsupported release. Nothing was changed."
      exit 1
    fi
  fi

  backup_dir /etc/apt/sources.list.d
  backup_path /etc/apt/sources.list

  apt_update
  local n
  n="$(apt-get -s upgrade 2>/dev/null | grep -c '^Inst' || true)"
  explain "Upgrade: $n installed package(s) have newer versions. This is 'apt-get upgrade' (no packages are removed)."
  if ask_yes_no "Upgrade them now?" Y; then
    if ! run_progress "Upgrading system packages" apt-get upgrade "${APT_OPTS[@]}"; then
      fail_step "apt-get upgrade failed."
    fi
  fi
  apt_install jq lsb-release ca-certificates curl wget gnupg \
    software-properties-common apt-transport-https
}

step_git_ppa() {
  backup_dir /etc/apt/sources.list.d
  if run_progress "Adding git-core PPA" add-apt-repository -y ppa:git-core/ppa; then
    apt_update
  else
    warn "Could not add the git-core PPA (it may not support this release). Keeping distro Git."
  fi
}

step_core() {
  if ! component_enabled universe; then
    warn "universe is disabled: ccache and git-lfs may fail to install."
  fi
  apt_install "${CORE_PKGS[@]}"
}

step_libs() {
  apt_install_available "${LIB_PKGS[@]}"
}

step_optlibs() {
  # Current names on 26.04: libncurses5-dev was removed; libz-dev never existed.
  apt_install_first "libncurses-dev|libncursesw-dev"
  apt_install_available "${OPT_PKGS[@]}"
}

step_i386() {
  if ! grep -qx i386 <<< "$(dpkg --print-foreign-architectures)"; then
    dpkg --add-architecture i386
    info "Enabled the i386 architecture."
  else
    info "i386 architecture already enabled."
  fi
  apt_update
  apt_install_first "lib32ncurses-dev|lib32ncursesw-dev"
  apt_install_available "${I386_PKGS[@]}"
}

step_jdk() {
  local lts newest
  lts="$(resolve_jdk_major)"
  newest="$(jdk_candidates | head -1 || true)"
  JDK_MAJOR="$lts"

  if [[ -z "$JDK_MAJOR" ]]; then
    warn "No LTS OpenJDK in apt; falling back to default-jdk."
    apt_install default-jdk default-jre
    JDK_MAJOR="$(jdk_candidates | head -1 || true)"
  else
    if [[ -n "$newest" && "$newest" != "$lts" ]]; then
      explain "Newest JDK in apt is $newest, which is not LTS (about 6 months of updates). The LTS is $lts."
      if ask_yes_no "Install the newest release ($newest) instead of the LTS ($lts)?" N; then
        JDK_MAJOR="$newest"
      fi
    fi
    info "Installing OpenJDK $JDK_MAJOR (JDK + JRE)"
    apt_install "openjdk-${JDK_MAJOR}-jdk" "openjdk-${JDK_MAJOR}-jre"
  fi

  JAVA_HOME="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
  pin_jdk
  show "java" java -version
}

step_llvm() {
  if [[ "$SKIP_LLVM" == "1" ]]; then info "Skipped (SKIP_LLVM=1)."; return 0; fi

  backup_dir /etc/apt/sources.list.d
  local LLVM_MAJOR
  LLVM_MAJOR="$(gh_api repos/llvm/llvm-project/releases/latest 2>/dev/null \
                 | jq -r '.tag_name' 2>/dev/null | sed -E 's/^llvmorg-([0-9]+).*/\1/' || true)"
  if [[ ! "$LLVM_MAJOR" =~ ^[0-9]+$ ]]; then
    warn "Could not read the latest LLVM version from GitHub; using apt.llvm.org's default."
    LLVM_MAJOR=""
  else
    info "Latest LLVM major version: $LLVM_MAJOR"
  fi

  local LLVM_SH
  LLVM_SH="$(mktemp --suffix=.sh)"
  install_llvm() { bash "$LLVM_SH" ${LLVM_MAJOR:+"$LLVM_MAJOR"} all; }
  if run_progress "Downloading llvm.sh" fetch "https://apt.llvm.org/llvm.sh" "$LLVM_SH" \
     && run_progress "Installing LLVM ${LLVM_MAJOR:-default}" install_llvm; then
    success "LLVM installed from apt.llvm.org."
  else
    warn "apt.llvm.org install failed for this release; falling back to Ubuntu's clang/lld/lldb."
    apt_install_optional clang lld lldb llvm
  fi
  rm -f "$LLVM_SH"

  # Find the newest LLVM bin directory (clang may not be on PATH after llvm.sh).
  local LLVM_BIN t PRIO
  LLVM_BIN="$(ls -d /usr/lib/llvm-*/bin 2>/dev/null | sort -V | tail -1 || true)"
  if [[ -z "$LLVM_BIN" ]]; then LLVM_BIN="/usr/bin"; fi
  local CLANG_MAJOR
  CLANG_MAJOR="$("$LLVM_BIN/clang" --version 2>/dev/null | grep -oE '[0-9]+' | head -1 || true)"
  LLVM_HOME="$(dirname "$LLVM_BIN")"
  PRIO=$(( ${CLANG_MAJOR:-1} * 100 ))

  for t in clang clang++ clang-cpp clang-format clang-tidy clangd \
           ld.lld lld lldb lldb-dap llvm-ar llvm-ranlib llvm-nm llvm-objcopy \
           llvm-objdump llvm-readelf llvm-strip llvm-as llvm-link llvm-config; do
    [[ -x "$LLVM_BIN/$t" ]] || continue
    update-alternatives --install "/usr/bin/$t" "$t" "$LLVM_BIN/$t" "$PRIO" >> "$LOG_FILE" 2>&1 || true
    update-alternatives --auto "$t" >> "$LOG_FILE" 2>&1 || true
  done
  success "LLVM ${CLANG_MAJOR:-?} registered as system default (priority $PRIO)."
  show "clang" "$LLVM_BIN/clang" --version
  show "ld.lld" "$LLVM_BIN/ld.lld" --version
}

step_node() {
  [[ -d "$FNM_DIR" ]] || add_undo rm -rf "$FNM_DIR"
  backup_path /usr/local/bin/fnm
  local b
  for b in node npm npx corepack; do backup_path "/usr/local/bin/$b"; done

  local tmp
  tmp="$(mktemp -d)"
  if ! run_progress "Downloading fnm" fetch \
       "https://github.com/Schniz/fnm/releases/latest/download/fnm-linux.zip" "$tmp/fnm.zip"; then
    fail_step "Could not download fnm."
  fi
  unzip -o -q "$tmp/fnm.zip" fnm -d /usr/local/bin
  chmod 755 /usr/local/bin/fnm
  rm -rf "$tmp"

  NODE_LTS="$(curl -fsSL https://nodejs.org/dist/index.json \
               | jq -r '[.[] | select(.lts != false)][0].version' || true)"
  if [[ ! "$NODE_LTS" =~ ^v[0-9]+\. ]]; then
    fail_step "Could not determine the latest Node.js LTS version."
  fi
  info "Latest Node.js LTS: $NODE_LTS"

  mkdir -p "$FNM_DIR"
  if ! run_progress "Installing Node.js $NODE_LTS" env FNM_DIR="$FNM_DIR" fnm install "$NODE_LTS"; then
    fail_step "fnm install $NODE_LTS failed."
  fi
  FNM_DIR="$FNM_DIR" fnm default "$NODE_LTS" >> "$LOG_FILE" 2>&1
  chmod -R a+rX "$FNM_DIR"
  for b in node npm npx corepack; do
    if [[ -e "$FNM_DIR/aliases/default/bin/$b" ]]; then
      ln -sfn "$FNM_DIR/aliases/default/bin/$b" "/usr/local/bin/$b"
    fi
  done
  success "Node.js $NODE_LTS is the system default."
  show "node" node --version
  show "npm" npm --version
}


step_git() {
  backup_path "$ACTUAL_HOME/.gitconfig"

  # This script does not use Git Credential Manager. GitHub access uses SSH keys
  # (see README, Part 5). If an old 'manager' helper is still set, remove it so
  # Git cannot fall back to a stored login for the wrong account.
  if [[ "$(as_user git config --global --get credential.helper 2>/dev/null || true)" == "manager" ]]; then
    as_user git config --global --unset-all credential.helper
    warn "Removed the old credential.helper = manager setting (Git Credential Manager is not used)."
  else
    info "No credential helper is set. Git will not reuse stored logins."
  fi

  local name email
  explain "Git stores your name and email in each commit. They go to ~/.gitconfig and are shown publicly on any project you push to."
  name="$(as_user git config --global user.name 2>/dev/null || true)"
  if [[ -z "$name" ]]; then
    if (( ASSUME_YES )); then
      name="$GIT_USER_NAME"
    else
      read -rp "  Git user.name [$GIT_USER_NAME]: " name </dev/tty || name=""
      name="${name:-$GIT_USER_NAME}"
    fi
    as_user git config --global user.name "$name"
  fi
  email="$(as_user git config --global user.email 2>/dev/null || true)"
  if [[ -z "$email" ]]; then
    if (( ASSUME_YES )); then
      email="$GIT_USER_EMAIL"
    else
      read -rp "  Git user.email [$GIT_USER_EMAIL]: " email </dev/tty || email=""
      email="${email:-$GIT_USER_EMAIL}"
    fi
    as_user git config --global user.email "$email"
  fi

  as_user git lfs install >> "$LOG_FILE" 2>&1
  success "Git LFS filters and identity configured."
  show "git" git --version
  show "git-lfs" git-lfs version
}

step_ccache() {
  backup_path "$CCACHE_DIR_USER/ccache.conf"
  as_user mkdir -p "$CCACHE_DIR_USER"
  as_user env CCACHE_DIR="$CCACHE_DIR_USER" ccache -M "$CCACHE_SIZE" >> "$LOG_FILE" 2>&1
  success "ccache max size is $CCACHE_SIZE ($CCACHE_DIR_USER)."
  show "ccache" ccache --version
}

step_repo() {
  backup_path "$ACTUAL_HOME/.bin/repo"
  as_user mkdir -p "$ACTUAL_HOME/.bin"
  local tmp
  tmp="$(mktemp)"
  if ! run_progress "Downloading git-repo" fetch \
       "https://storage.googleapis.com/git-repo-downloads/repo" "$tmp"; then
    fail_step "Failed to download git-repo."
  fi
  [[ -s "$tmp" ]] || fail_step "git-repo download is empty."
  install -m 755 -o "$ACTUAL_USER" -g "$ACTUAL_USER" "$tmp" "$ACTUAL_HOME/.bin/repo"
  rm -f "$tmp"
  show "repo" "$ACTUAL_HOME/.bin/repo" --version
}

# sdk_cmd <args...> — run sdkmanager as the normal user with JAVA_HOME set
sdk_cmd() {
  as_user env JAVA_HOME="$JAVA_HOME" "$SDKMANAGER" --sdk_root="$ANDROID_SDK" "$@"
}
sdk_list_to() { sdk_cmd --list > "$1" 2>/dev/null; }
accept_licenses() { yes | sdk_cmd --licenses >> "$LOG_FILE" 2>&1 || true; }

# sdk_ids <listfile> — first column of every package row in sdkmanager's table
sdk_ids() { awk -F'|' 'NF>1 {gsub(/^[ \t]+|[ \t]+$/, "", $1); print $1}' "$1"; }

step_sdk() {
  [[ -d "$ANDROID_SDK" ]] || add_undo rm -rf "$ANDROID_SDK"
  as_user mkdir -p "$ANDROID_SDK/cmdline-tools"

  local url="${CMDLINE_TOOLS_URL:-}" zipname
  if [[ -z "$url" ]]; then
    zipname="$(curl -fsSL https://developer.android.com/studio 2>/dev/null \
                | grep -oE 'commandlinetools-linux-[0-9]+_latest\.zip' | head -1 || true)"
    if [[ -n "$zipname" ]]; then url="https://dl.google.com/android/repository/$zipname"; fi
  fi
  [[ -n "$url" ]] || fail_step "Could not locate the Android command-line tools. Set CMDLINE_TOOLS_URL."
  info "Command-line tools: $url"

  local tmpd
  tmpd="$(mktemp -d)"
  if ! run_progress "Downloading command-line tools" fetch "$url" "$tmpd/cmd.zip"; then
    fail_step "Download failed: $url"
  fi
  unzip -q "$tmpd/cmd.zip" -d "$tmpd/x"
  rm -rf "$ANDROID_SDK/cmdline-tools/latest"
  mv "$tmpd/x/cmdline-tools" "$ANDROID_SDK/cmdline-tools/latest"
  rm -rf "$tmpd"
  chown -R "$ACTUAL_USER:$ACTUAL_USER" "$ANDROID_SDK"
  SDKMANAGER="$ANDROID_SDK/cmdline-tools/latest/bin/sdkmanager"

  explain "Google's Android SDK licence (https://developer.android.com/studio/terms) must be accepted before packages can be downloaded."
  explain "Your answer is recorded by sdkmanager in $ANDROID_SDK/licenses."
  if ask_yes_no "Accept the Android SDK licences now? (required to install packages)" Y; then
    run_progress "Accepting SDK licences" accept_licenses || true
  else
    fail_step "The SDK licences must be accepted to install the SDK."
  fi

  local list_file
  list_file="$(mktemp)"
  if ! run_progress "Querying SDK package list (slow)" sdk_list_to "$list_file"; then
    fail_step "sdkmanager --list failed."
  fi

  # Platform IDs can carry a minor version (android-37.1). Keep the full ID.
  local plat_filter='^platforms;android-[0-9][0-9.]*$'
  if [[ -n "${ANDROID_API:-}" ]]; then plat_filter="^platforms;android-${ANDROID_API}(\.[0-9]+)?$"; fi
  local -a plats=()
  mapfile -t plats < <(sdk_ids "$list_file" | grep -E "$plat_filter" | sort -uV | tac || true)
  BT="$(sdk_ids "$list_file" | grep -E '^build-tools;[0-9][0-9.]*$' | sed 's/^build-tools;//' | sort -uV | tail -1 || true)"
  NDK="$(sdk_ids "$list_file" | grep -E '^ndk;[0-9][0-9.]*$' | sed 's/^ndk;//' | sort -uV | tail -1 || true)"
  rm -f "$list_file"

  (( ${#plats[@]} > 0 )) || fail_step "No matching Android platform in the SDK listing."
  [[ -n "$BT" && -n "$NDK" ]] || fail_step "Could not resolve build-tools or NDK versions."
  info "Newest available: ${plats[0]} · build-tools $BT · NDK $NDK"

  local cand
  API_ID=""
  for cand in "${plats[@]:0:3}"; do
    if run_progress "Installing $cand" sdk_cmd --install "$cand"; then
      API_ID="$cand"
      break
    fi
    warn "Could not install $cand; trying the next newest platform."
  done
  [[ -n "$API_ID" ]] || fail_step "No Android platform could be installed."
  API="${API_ID#platforms;android-}"

  if ! run_progress "Installing platform-tools, emulator, build-tools $BT, NDK $NDK" \
       sdk_cmd --install "platform-tools" "emulator" "build-tools;$BT" "ndk;$NDK"; then
    fail_step "sdkmanager failed while installing build-tools / NDK."
  fi
  chown -R "$ACTUAL_USER:$ACTUAL_USER" "$ANDROID_SDK"
  success "SDK ready: $API_ID · build-tools $BT · NDK $NDK"
  show "adb" "$ANDROID_SDK/platform-tools/adb" version
}

step_apktool() {
  backup_path /usr/local/bin/apktool
  backup_path /usr/local/bin/apktool.jar

  local rel ver url
  rel="$(gh_api repos/iBotPeaches/Apktool/releases/latest 2>/dev/null || true)"
  ver="$(jq -r '.tag_name // empty' <<< "$rel" 2>/dev/null | sed 's/^v//' || true)"
  url="$(jq -r '.assets[].browser_download_url' <<< "$rel" 2>/dev/null \
          | grep -E '/apktool_[0-9.]+\.jar$' | head -1 || true)"
  if [[ -z "$ver" || -z "$url" ]]; then
    warn "GitHub API unavailable; using pinned fallback $APKTOOL_FALLBACK_VERSION."
    ver="$APKTOOL_FALLBACK_VERSION"
    url="https://github.com/iBotPeaches/Apktool/releases/download/v${ver}/apktool_${ver}.jar"
  fi
  info "Apktool $ver"

  if ! run_progress "Downloading apktool wrapper" fetch \
       "https://raw.githubusercontent.com/iBotPeaches/Apktool/master/scripts/linux/apktool" \
       /usr/local/bin/apktool; then
    fail_step "Failed to download the apktool wrapper."
  fi
  if ! run_progress "Downloading apktool.jar $ver" fetch "$url" /usr/local/bin/apktool.jar; then
    fail_step "Failed to download $url"
  fi
  chmod 755 /usr/local/bin/apktool
  chmod 644 /usr/local/bin/apktool.jar
  show "apktool" apktool --version
}

step_udev() {
  add_undo udev_reload                       # runs after the file is restored
  backup_path /etc/udev/rules.d/51-android.rules
  local url="https://raw.githubusercontent.com/snowdream/51-android/master/51-android.rules"
  if ! run_progress "Downloading 51-android.rules" fetch "$url" /etc/udev/rules.d/51-android.rules; then
    fail_step "Download of 51-android.rules failed."
  fi
  [[ -s /etc/udev/rules.d/51-android.rules ]] || fail_step "Rules file is empty."
  chmod 644 /etc/udev/rules.d/51-android.rules
  udev_reload
  success "udev rules installed."
}

step_kvm() {
  if [[ "$SKIP_KVM" == "1" ]]; then info "Skipped (SKIP_KVM=1)."; return 0; fi
  if ! grep -Eq '(vmx|svm)' /proc/cpuinfo; then
    warn "CPU virtualization flags are not visible. Enable VT-x / AMD-V in the BIOS."
  fi
  apt_install_available "${KVM_PKGS[@]}"

  local g groups_now
  for g in kvm libvirt; do
    groups_now="$(id -nG "$ACTUAL_USER")"
    case " $groups_now " in
      *" $g "*) info "$ACTUAL_USER is already in '$g'." ;;
      *)
        explain "Group '$g': $( [[ $g == kvm ]] && echo 'read/write access to /dev/kvm (hardware virtualisation) without root' || echo 'manage virtual machines through libvirtd without sudo' )."
        if ask_yes_no "Add $ACTUAL_USER to '$g'?" Y; then
          add_undo gpasswd -d "$ACTUAL_USER" "$g"
          usermod -aG "$g" "$ACTUAL_USER"
          success "Added to '$g' (log out and back in to apply)."
        fi
        ;;
    esac
  done
  systemctl enable --now libvirtd.service >> "$LOG_FILE" 2>&1 \
    || warn "Could not enable libvirtd now (it may use socket activation)."
}

step_flatpak() {
  if [[ "$SKIP_FLATPAK" == "1" ]]; then info "Skipped (SKIP_FLATPAK=1)."; return 0; fi
  apt_install_available kwalletmanager
  apt_install flatpak
  apt_install_available plasma-discover-backend-flatpak
  flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo >> "$LOG_FILE" 2>&1 \
    || warn "Could not add the Flathub remote."

  local app
  for app in "${FLATPAK_APPS[@]}"; do
    if flatpak info "$app" >/dev/null 2>&1; then
      info "$app already installed."
      continue
    fi
    add_undo flatpak uninstall -y --noninteractive "$app"
    if ! run_progress "Installing $app" flatpak install -y --noninteractive flathub "$app"; then
      warn "Could not install $app (see log)."
    fi
  done
}

step_env() {
  backup_path /etc/profile.d/aosp-dev.sh
  backup_path "$ACTUAL_HOME/.bashrc"

  {
    echo "# Managed by setup_aosp_kubuntu.sh — system-wide toolchain defaults"
    echo "export JAVA_HOME=\"$JAVA_HOME\""
    echo "export FNM_DIR=\"$FNM_DIR\""
    if [[ -n "$LLVM_HOME" ]]; then echo "export LLVM_HOME=\"$LLVM_HOME\""; fi
    echo 'export PATH="$JAVA_HOME/bin:$PATH"'
  } > /etc/profile.d/aosp-dev.sh
  chmod 644 /etc/profile.d/aosp-dev.sh
  success "System-wide variables written to /etc/profile.d/aosp-dev.sh"

  local rc="$ACTUAL_HOME/.bashrc"
  touch "$rc"
  if grep -q "# --- AOSP ENV START ---" "$rc"; then
    sed -i '/# --- AOSP ENV START ---/,/# --- AOSP ENV END ---/d' "$rc"
  fi
  {
    echo "# --- AOSP ENV START ---"
    echo "# Managed by setup_aosp_kubuntu.sh — re-run the script to regenerate."
    cat <<EOL
export ANDROID_HOME="$ANDROID_SDK"
export ANDROID_SDK_ROOT="$ANDROID_SDK"
export NDK_HOME="$ANDROID_SDK/ndk/$NDK"
export PATH="$ANDROID_SDK/platform-tools:\$PATH"
export PATH="$ANDROID_SDK/cmdline-tools/latest/bin:\$PATH"
export PATH="$ANDROID_SDK/build-tools/$BT:\$PATH"
export PATH="$ANDROID_SDK/emulator:\$PATH"
EOL
    cat <<'EOL'
export PATH="$HOME/.bin:$HOME/.local/bin:$PATH"

# ccache (CCACHE_MAXSIZE is the correct override variable)
export USE_CCACHE=1
export CCACHE_DIR="$HOME/.ccache"
export CCACHE_MAXSIZE="100G"
export PATH="/usr/lib/ccache:$PATH"

# Node.js via fnm (system default is linked; this enables per-directory switching)
export FNM_DIR="/opt/fnm"
if command -v fnm >/dev/null 2>&1; then
  eval "$(fnm env --use-on-cd --shell bash)"
fi
EOL
    echo "# --- AOSP ENV END ---"
  } >> "$rc"
  chown "$ACTUAL_USER:$ACTUAL_USER" "$rc"
  success "AOSP environment block written to ~/.bashrc"
  as_user mkdir -p "$ACTUAL_HOME/aosp"
}

step_verify() {
  show "java"       java -version
  show "javac"      javac -version
  show "clang"      clang --version
  show "ld.lld"     ld.lld --version
  show "node"       node --version
  show "npm"        npm --version
  show "fnm"        fnm --version
  show "git"        git --version
  show "git-lfs"    git-lfs version
  show "ccache"     ccache --version
  show "repo"       "$ACTUAL_HOME/.bin/repo" --version
  show "apktool"    apktool --version
  show "sdkmanager" "$SDKMANAGER" --version
  show "adb"        "$ANDROID_SDK/platform-tools/adb" version
}


# ══════════════════════════════════════════════════════════════════════════════
# Plans — read-only previews shown before each step's approval prompt.
# They must never change the system.
# ══════════════════════════════════════════════════════════════════════════════

plan_repos() {
  explain "Refreshes the apt package index. No repositories are added or changed in this step."
  explain "Asks before upgrading packages that are already installed."
  show_apt_plan jq lsb-release ca-certificates curl wget gnupg software-properties-common apt-transport-https
}

plan_git_ppa() {
  explain "Adds the third-party PPA ppa:git-core/ppa: a new apt source file in /etc/apt/sources.list.d/ and its signing key."
  explain "It installs nothing by itself. After this, a normal 'apt upgrade' may replace Ubuntu's Git with the PPA build."
  explain "Skip it unless you need a Git newer than the one Ubuntu ships."
}

plan_core() {
  explain "Required for AOSP. Without these the build cannot run."
  show_apt_plan "${CORE_PKGS[@]}"
}

plan_libs() {
  explain "Libraries and tools the AOSP build calls: graphics, crypto, compression, protobuf, CMake, packaging helpers."
  explain "Names are checked against this release first; any name missing here is skipped and listed at the end."
  show_apt_plan "${LIB_PKGS[@]}"
}

plan_optlibs() {
  explain "Extra libraries and archive tools used by some AOSP host scripts and utilities."
  explain "libncurses is resolved by name: libncurses5-dev no longer exists on 26.04, libncurses-dev does."
  show_apt_plan libncurses-dev "${OPT_PKGS[@]}"
}

plan_i386() {
  explain "Adds the i386 (32-bit) architecture to dpkg system-wide, then installs 32-bit libraries some host tools need."
  explain "Warning: an abort does NOT undo the architecture. Removing it later requires removing its packages first, so it is left in place."
  show_apt_plan lib32ncurses-dev "${I386_PKGS[@]}"
}

plan_jdk() {
  local lts newest
  lts="$(resolve_jdk_major)"
  newest="$(jdk_candidates | head -1 || true)"
  if [[ -z "$lts" ]]; then
    explain "No LTS OpenJDK in apt; default-jdk will be installed."
    return 0
  fi
  explain "Default choice: LTS OpenJDK $lts (receives updates for years)."
  if [[ -n "$newest" && "$newest" != "$lts" ]]; then
    explain "The newest release, $newest, is also available. You will be asked which one to install."
  fi
  show_apt_plan "openjdk-${lts}-jdk" "openjdk-${lts}-jre"
  explain "Then makes it the default for every JDK tool (java, javac, jar, ...) and checks that 'java -version' reports it."
  explain "If the default cannot be set, the step fails and offers to revert."
}

plan_llvm() {
  explain "Downloads apt.llvm.org's installer (llvm.sh) and runs it for the newest LLVM major version reported by GitHub."
  explain "Adds a new apt source and signing key for apt.llvm.org (under /etc/apt/sources.list.d and /etc/apt/trusted.gpg.d)."
  explain "Installs the 'all' LLVM package set: clang, lld, lldb, clangd, clang-format and more."
  explain "Size: large, typically 1-2 GB. If apt.llvm.org does not support this release, Ubuntu's clang/lld/lldb are installed instead."
  explain "Then registers each tool in /usr/bin with update-alternatives, so the newest LLVM is the default."
}

plan_node() {
  explain "Downloads fnm (Node version manager) from github.com to /usr/local/bin/fnm."
  explain "Downloads the latest Node.js LTS release (roughly 30-60 MB) into /opt/fnm. The version is looked up on nodejs.org when the step runs."
  explain "Creates symlinks /usr/local/bin/{node,npm,npx,corepack} to the default version, so every user gets the same Node."
}

plan_git() {
  explain "Git Credential Manager is NOT installed or used. GitHub access uses SSH keys (README, Part 5)."
  explain "If an old 'credential.helper = manager' setting exists, it is removed so Git stops reusing stored logins."
  explain "Asks for your git name and email, then runs 'git lfs install' (adds LFS filters to ~/.gitconfig)."
}

plan_ccache() {
  explain "Writes ~/.ccache/ccache.conf with a max size of $CCACHE_SIZE. Nothing is downloaded; the cache fills during builds."
}

plan_repo() {
  explain "Downloads Google's 'repo' tool (a small script, about 100 KB) from storage.googleapis.com to ~/.bin/repo."
  explain "Nothing else changes. Only ~/.bin/repo is written."
}

plan_sdk() {
  explain "Downloads Android command-line tools (about 150 MB) from dl.google.com to $ANDROID_SDK/cmdline-tools/latest."
  explain "Asks you to accept the Android SDK licence. Required before any SDK package can be downloaded."
  explain "Then installs the newest platform (android-NN, including minor IDs such as 37.1), platform-tools, emulator, build-tools and the NDK."
  explain "Approximate downloads: platform ~100 MB, build-tools ~100 MB, emulator ~0.5 GB, NDK ~1.5 GB, platform-tools ~10 MB. About 3 GB in total."
  explain "Everything is written under $ANDROID_SDK. An abort deletes that folder only if it did not exist before this step."
}

plan_apktool() {
  explain "Downloads the latest Apktool release (apktool.jar, about 25 MB) and its launcher script from GitHub."
  explain "Writes both to /usr/local/bin (system-wide, owned by root). Existing files are backed up and restored on abort."
}

plan_udev() {
  explain "Downloads 51-android.rules to /etc/udev/rules.d/. This lets adb and fastboot see Android phones over USB."
  explain "Reloads udev. No packages are installed."
}

plan_kvm() {
  explain "Installs virtualisation packages (QEMU and libvirt) needed by Cuttlefish and the hardware-accelerated emulator."
  show_apt_plan "${KVM_PKGS[@]}"
  explain "Then asks, separately, whether to add you to the 'kvm' and 'libvirt' groups, and enables the libvirtd service."
}

plan_flatpak() {
  explain "Desktop tools: KWallet Manager (kwalletmanager) lets you view and delete passwords stored in KDE Wallet."
  show_apt_plan kwalletmanager
  explain "Flatpak system from apt, the Flathub remote, then these sandboxed apps into /var/lib/flatpak:"
  local app
  for app in "${FLATPAK_APPS[@]}"; do
    echo "    + $app"
  done
  explain "Android Studio is the largest (about 1 GB or more). Each app is checked first and skipped if already installed."
  show_apt_plan flatpak
}

plan_env() {
  explain "Overwrites /etc/profile.d/aosp-dev.sh: JAVA_HOME, FNM_DIR and LLVM_HOME for all users."
  explain "Replaces only the '# --- AOSP ENV ---' block in ~/.bashrc. Your other lines are not touched."
  explain "Both files are backed up first and restored if you abort."
}

plan_verify() {
  explain "Read-only. Prints the version of each installed tool. Changes nothing."
}

# ══════════════════════════════════════════════════════════════════════════════
# Step runner, banner, summary
# ══════════════════════════════════════════════════════════════════════════════

# run_step <num> <title> <function> <Y|N default>
run_step() {
  local num="$1" title="$2" fn="$3" def="$4"
  local plan="plan_${fn#step_}"
  header "Step $num/$TOTAL_STEPS · $title"
  if declare -F "$plan" >/dev/null; then
    echo -e "  ${BOLD}What this step will do (nothing changes until you approve):${RESET}"
    "$plan"
    echo ""
  fi
  if ! ask_step "$num" "$def"; then
    warn "Step $num skipped."
    SKIPPED_STEPS+=("$num: $title")
    return 0
  fi
  begin_step "$num" "$title"
  "$fn"
  commit_step "$num" "$title"
}

banner() {
  echo -e "\n${BOLD}${CYAN}"
  echo "  ╔══════════════════════════════════════════════════════════╗"
  echo "  ║   AOSP Build Environment · Ubuntu 26.04.1 LTS · v4.0     ║"
  echo "  ║   Android 17 (API 37) · Digimend Labs                    ║"
  echo "  ╚══════════════════════════════════════════════════════════╝"
  echo -e "${RESET}"
  info "User: ${BOLD}$ACTUAL_USER${RESET} (home: $ACTUAL_HOME)"
  info "Log : $LOG_FILE"
  info "Ctrl+C at any time opens the abort menu (revert the incomplete step, or exit)."
}

finish() {
  echo ""
  echo -e "${BOLD}${GREEN}  ✅ Setup finished.${RESET}"
  echo -e "  ${CYAN}Android SDK :${RESET} ${API_ID:-n/a} · build-tools ${BT:-n/a} · NDK ${NDK:-n/a}"
  echo -e "  ${CYAN}Node.js     :${RESET} ${NODE_LTS:-n/a} (system default)"
  echo -e "  ${CYAN}Java        :${RESET} OpenJDK ${JDK_MAJOR:-default} (JAVA_HOME=${JAVA_HOME:-n/a})"
  echo -e "  ${CYAN}Next step   :${RESET} open a new terminal, or run: source ~/.bashrc"
  echo -e "  ${CYAN}Groups      :${RESET} log out and back in for kvm/libvirt"
  if (( ${#COMPLETED_STEPS[@]} > 0 )); then
    echo ""
    echo "  Completed steps:"
    printf '    ✔ %s\n' "${COMPLETED_STEPS[@]}"
  fi
  if (( ${#SKIPPED_STEPS[@]} > 0 )); then
    echo ""
    warn "Skipped steps:"
    printf '    - %s\n' "${SKIPPED_STEPS[@]}"
  fi
  if (( ${#SKIPPED_PKGS[@]} > 0 )); then
    echo ""
    warn "Packages not installed (not available or failed on this release):"
    printf '    - %s\n' "${SKIPPED_PKGS[@]}"
  fi
  echo ""
  echo -e "  ${CYAN}Full log   :${RESET} $LOG_FILE"
  echo ""
}

main() {
  banner
  if ! (exec </dev/tty) 2>/dev/null; then
    ASSUME_YES=1
    warn "No terminal available; running with defaults (--yes)."
  fi

  # Release check happens inside step 1; this only decides how often to prompt.
  if (( ASSUME_YES )); then
    STEP_PROMPTS=0
  elif ask_yes_no "Confirm each step before it runs? (No = run all steps; critical choices are still asked)" Y; then
    STEP_PROMPTS=1
  else
    STEP_PROMPTS=0
  fi

  run_step 1  "Repositories & system update"       step_repos          Y
  run_step 2  "Optional: universe / multiverse"    step_optional_repos N
  run_step 3  "Optional: git-core PPA"             step_git_ppa        N
  run_step 4  "Core build packages (mandatory)"    step_core           Y
  run_step 5  "AOSP build libraries"               step_libs           Y
  run_step 6  "Optional & extra libraries"         step_optlibs        Y
  run_step 7  "32-bit multiarch libraries"         step_i386           Y
  run_step 8  "Latest LTS OpenJDK + JRE"           step_jdk            Y
  run_step 9  "Latest LLVM / Clang / LLD / LLDB"   step_llvm           Y
  run_step 10 "Node.js LTS via fnm"                step_node           Y
  run_step 11 "Git, Git LFS & identity"            step_git            Y
  run_step 12 "ccache"                             step_ccache         Y
  run_step 13 "Google git-repo"                    step_repo           Y
  run_step 14 "Android SDK, build-tools, NDK"      step_sdk            Y
  run_step 15 "Apktool"                            step_apktool        Y
  run_step 16 "Android udev rules"                 step_udev           Y
  run_step 17 "KVM / libvirt"                      step_kvm            Y
  run_step 18 "Desktop tools & Flatpak apps"       step_flatpak        Y
  run_step 19 "Environment variables"              step_env            Y
  run_step 20 "Verification"                       step_verify         Y

  finish
}

# ── Traps (set after all functions exist) ─────────────────────────────────────
trap on_error ERR
trap on_interrupt INT TERM

main "$@"
