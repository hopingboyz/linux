#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════════
#  Hopingboyz Linux VPS & Proxmox Optimizer
#  Author : Hopingboyz  |  Version : 2.1  |  License : MIT
# ═══════════════════════════════════════════════════════════════════════════

set -o pipefail
VERSION="2.1"
AUTHOR="Hopingboyz"

# ─── Locale / UTF-8 fix (CRITICAL) ─────────────────────────────────────────
# Agar system locale C/POSIX hai to UTF-8 chars (box drawing, ✓, ⚠) broken
# dikhte hain. Force UTF-8 locale.
export LANG="${LANG:-en_US.UTF-8}"
export LC_ALL="en_US.UTF-8"
if ! locale charmap 2>/dev/null | grep -qi utf; then
  export LANG="C.UTF-8"
  export LC_ALL="C.UTF-8"
  export LC_CTYPE="C.UTF-8"
fi

# ─── Detect if terminal truly supports UTF-8 ───────────────────────────────
UTF8_OK=0
if locale charmap 2>/dev/null | grep -qi 'utf-\?8'; then
  UTF8_OK=1
fi

# ─── Colors & Styles ────────────────────────────────────────────────────────
if [[ -t 1 ]]; then
  ESC=$'\033'
  BOLD="${ESC}[1m"
  DIM="${ESC}[2m"
  RESET="${ESC}[0m"
  CLR="${ESC}[2K"
  HIDE="${ESC}[?25l"
  SHOW="${ESC}[?25h"

  RED="${ESC}[31m";     GREEN="${ESC}[32m";     YELLOW="${ESC}[33m"
  BLUE="${ESC}[34m";    MAGENTA="${ESC}[35m";   CYAN="${ESC}[36m"
  WHITE="${ESC}[37m"
  BRED="${ESC}[91m";    BGREEN="${ESC}[92m";    BYELLOW="${ESC}[93m"
  BBLUE="${ESC}[94m";   BMAGENTA="${ESC}[95m";  BCYAN="${ESC}[96m"
  BWHITE="${ESC}[97m"
  BG_CYAN="${ESC}[46m"; BGREEN_BG="${ESC}[42m"
else
  BOLD=""; DIM=""; RESET=""; CLR=""; HIDE=""; SHOW=""
  RED=""; GREEN=""; YELLOW=""; BLUE=""; MAGENTA=""; CYAN=""; WHITE=""
  BRED=""; BGREEN=""; BYELLOW=""; BBLUE=""; BMAGENTA=""; BCYAN=""; BWHITE=""
  BG_CYAN=""; BGREEN_BG=""
fi

# ─── Width detection (safe) ────────────────────────────────────────────────
get_width() {
  local w=80
  if [[ -n "$COLUMNS" && "$COLUMNS" =~ ^[0-9]+$ ]] && (( COLUMNS >= 40 )); then
    w=$COLUMNS
  elif command -v tput >/dev/null 2>&1; then
    w=$(tput cols 2>/dev/null || echo 80)
  fi
  # Cap at 100 (badi terminal mein box avoid 200 char)
  (( w > 100 )) && w=100
  (( w < 40 )) && w=40
  echo "$w"
}

TERM_COLS=$(get_width)

# ─── Global State ───────────────────────────────────────────────────────────
PKG_FAMILY=""
IS_PROXMOX="No"
OS_NAME="Linux"
OS_ID=""
LOG_FILE="/tmp/hopingboyz-optimizer-$(date +%Y%m%d-%H%M%S).log"

trap 'printf "%s" "$SHOW"; echo; echo -e "${RED}${BOLD}[x] Interrupted by user.${RESET}"; exit 130' INT TERM

# ─── Safe glyphs (UTF-8 fallback) ──────────────────────────────────────────
if [[ $UTF8_OK -eq 1 ]]; then
  G_BOX_TL="┌"; G_BOX_TR="┐"; G_BOX_BL="└"; G_BOX_BR="┘"
  G_BOX_H="─";   G_BOX_V="│";  G_BOX_T="├"; G_BOX_B="┤"
  G_DIV="─"
  G_CHECK="✔"; G_WARN="⚠"; G_SKIP="⊘"; G_ARROW="▸"; G_DIAMOND="◆"
  G_BULLET="•"; G_PROMPT="❯"
else
  G_BOX_TL="+"; G_BOX_TR="+"; G_BOX_BL="+"; G_BOX_BR="+"
  G_BOX_H="-";  G_BOX_V="|";  G_BOX_T="+"; G_BOX_B="+"
  G_DIV="-"
  G_CHECK="[OK]"; G_WARN="[!]"; G_SKIP="[-]"; G_ARROW=">"; G_DIAMOND="*"
  G_BULLET="*"; G_PROMPT=">"
fi

# ─── Spinner ────────────────────────────────────────────────────────────────
spinner() {
  local pid=$1 msg="${2:-Working...}" i=0
  local frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  [[ $UTF8_OK -eq 0 ]] && frames=(. o O o . o O o)
  printf "%s" "$HIDE"
  while kill -0 "$pid" 2>/dev/null; do
    printf "\r${CYAN}%s${RESET} ${DIM}%s${RESET}" "${frames[$i]}" "$msg"
    i=$(( (i + 1) % ${#frames[@]} ))
    sleep 0.08
  done
  printf "\r${CLR}"
  printf "%s" "$SHOW"
}

# ─── Divider ────────────────────────────────────────────────────────────────
divider() {
  local color="${1:-$BCYAN}"
  local w=$(( TERM_COLS - 2 ))
  printf "%s" "$color"
  printf "%${w}s" "" | tr ' ' "$G_DIV"
  printf "%s\n" "$RESET"
}

# ─── Box header (FIXED: no wrap) ───────────────────────────────────────────
box_header() {
  local title="$1" color="${2:-$BCYAN}"
  local w=$(( TERM_COLS - 2 ))
  local inner=$(( w - 2 ))
  local tlen=${#title}
  local pad_total=$(( inner - tlen - 2 ))
  (( pad_total < 0 )) && pad_total=0
  local lpad=$(( pad_total / 2 ))
  local rpad=$(( pad_total - lpad ))

  printf "%s%s" "$color" "$G_BOX_TL"
  printf "%${inner}s" "" | tr ' ' "$G_BOX_H"
  printf "%s%s\n" "$G_BOX_TR" "$RESET"

  printf "%s%s%s" "$color" "$G_BOX_V" "$RESET"
  printf "%${lpad}s" ""
  printf " %s%s%s " "$BOLD" "$title" "$RESET"
  printf "%${rpad}s" ""
  printf "%s%s%s\n" "$color" "$G_BOX_V" "$RESET"

  printf "%s%s" "$color" "$G_BOX_T"
  printf "%${inner}s" "" | tr ' ' "$G_BOX_H"
  printf "%s%s\n" "$G_BOX_B" "$RESET"
}

box_footer() {
  local color="${1:-$BCYAN}"
  local w=$(( TERM_COLS - 2 ))
  local inner=$(( w - 2 ))
  printf "%s%s" "$color" "$G_BOX_BL"
  printf "%${inner}s" "" | tr ' ' "$G_BOX_H"
  printf "%s%s\n" "$G_BOX_BR" "$RESET"
}

box_line() {
  local color="${1:-$BCYAN}" text="$2"
  printf "%s%s%s  %s\n" "$color" "$G_BOX_V" "$RESET" "$text"
}

# ─── Section ────────────────────────────────────────────────────────────────
section() {
  local title="$1"
  echo
  printf "%s%s%s %s%s%s\n" \
    "$BCYAN" "$G_DIAMOND" "$RESET" "$BOLD$BWHITE" "$title" "$RESET"
  divider "$BCYAN"
}

# ─── Ask ────────────────────────────────────────────────────────────────────
ask() {
  local prompt="$1" default="${2:-N}" reply hint
  if [[ "$default" == "Y" ]]; then hint="[Y/n]"; else hint="[y/N]"; fi
  while true; do
    printf "%s%s%s %s%s%s %s%s%s " \
      "$BYELLOW" "$G_PROMPT" "$RESET" \
      "$BOLD" "$prompt" "$RESET" \
      "$DIM" "$hint" "$RESET"
    read -r reply
    reply="${reply:-$default}"
    case "$reply" in
      [yY]|[yY][eE][sS]) return 0 ;;
      [nN]|[nN][oO]) return 1 ;;
      *) printf "  %s[x] Please answer y or n.%s\n" "$RED" "$RESET" ;;
    esac
  done
}

bytes_human() {
  awk -v n="${1:-0}" 'BEGIN {
    split("B KiB MiB GiB TiB", u, " "); i = 1;
    while (n >= 1024 && i < 5) { n /= 1024; i++ }
    printf "%.2f %s", n, u[i]
  }'
}

run_spinner() {
  local msg="$1"; shift
  local tmp rc
  tmp=$(mktemp)
  ( "$@" ) >>"$tmp" 2>&1 &
  local pid=$!
  spinner "$pid" "$msg"
  wait "$pid"; rc=$?
  while IFS= read -r l; do
    [[ -n "$l" ]] && printf "  %s%s%s %s\n" "$DIM" "$G_BOX_V" "$RESET" "$l"
  done < "$tmp"
  rm -f "$tmp"
  return $rc
}

# ─── Detect env ─────────────────────────────────────────────────────────────
detect_env() {
  if [[ $EUID -ne 0 ]]; then
    printf "%s[x] Please run as root:%s %s sudo bash %s%s\n" \
      "$BRED" "$RESET" "$BWHITE" "$0" "$RESET"
    exit 1
  fi
  command -v apt-get >/dev/null 2>&1 && PKG_FAMILY="deb"
  command -v dnf     >/dev/null 2>&1 && PKG_FAMILY="rpm"
  command -v yum     >/dev/null 2>&1 && [[ -z "$PKG_FAMILY" ]] && PKG_FAMILY="rpm"
  command -v zypper  >/dev/null 2>&1 && PKG_FAMILY="suse"

  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    OS_NAME="${PRETTY_NAME:-Linux}"
    OS_ID="${ID:-linux}"
  fi
  if [[ -r /etc/pve/.version ]] || command -v pveversion >/dev/null 2>&1; then
    IS_PROXMOX="Yes (Proxmox VE)"
  fi
}

# ─── Banner (FIXED: no duplicate) ──────────────────────────────────────────
show_banner() {
  clear 2>/dev/null || printf "\033[2J\033[H"
  if [[ $UTF8_OK -eq 1 ]]; then
    cat <<EOF
${BCYAN}
  ██╗  ██╗ ██████╗ ██████╗ ██╗███╗   ██╗ ██████╗
  ██║  ██║██╔═══██╗██╔══██╗██║████╗  ██║██╔════╝
  ███████║██║   ██║██████╔╝██║██╔██╗ ██║██║  ███╗
  ██╔══██║██║   ██║██╔═══╝ ██║██║╚██╗██║██║   ██║
  ██║  ██║╚██████╔╝██║     ██║██║ ╚████║╚██████╔╝
  ╚═╝  ╚═╝ ╚═════╝ ╚═╝     ╚═╝╚═╝  ╚═══╝ ╚═════╝
${BMAGENTA}  ██████╗ ██╗   ██╗███████╗
  ██╔══██╗╚██╗ ██╔╝╚══███╔╝
${BBLUE}  ██████╔╝ ╚████╔╝   ███╔╝
  ██╔══██╗  ╚██╔╝   ███╔╝
${BGREEN}  ██████╔╝   ██║   ███████╗
  ╚═════╝    ╚═╝   ╚══════╝
${RESET}
EOF
  else
    cat <<EOF
${BCYAN}
   _   _                       _
  | | | | ___  _ __ (_)_ __   __ _| |__   ___ _   _
  | |_| |/ _ \| '_ \| | '_ \ / _\` | '_ \ / _ \ | | |
  |  _  | (_) | |_) | | | | | (_| | |_) | (_) | |_| |
  |_| |_|\___/| .__/|_|_| |_|\__, |_.__/ \___/ \__, |
              |_|            |___/             |___/
${BMAGENTA}       ___  _   _ ___ ___
${BBLUE}      / _ \| | | | __/ __|
${BGREEN}     | (_) | |_| | _|\__ \\
            \___/ \___/|___|___/
${RESET}
EOF
  fi
  printf "\n%s  %sLinux VPS & Proxmox Optimizer%s  %sv%s%s  %s|%s  %sby %s%s\n\n" \
    "$BOLD$BWHITE" "  " "$RESET" \
    "$DIM" "$VERSION" "$RESET" \
    "$DIM" "$RESET" \
    "$DIM" "by " "$AUTHOR" "$RESET"
}

# ─── Intro ──────────────────────────────────────────────────────────────────
show_intro() {
  box_header "SYSTEM INFORMATION" "$BBLUE"
  box_line "$BBLUE" "$(printf '%-14s : %s' 'Hostname' "$(hostname)")"
  box_line "$BBLUE" "$(printf '%-14s : %s' 'OS' "$OS_NAME")"
  box_line "$BBLUE" "$(printf '%-14s : %s' 'Package' "${PKG_FAMILY:-Unknown}")"
  box_line "$BBLUE" "$(printf '%-14s : %s' 'Proxmox' "$IS_PROXMOX")"
  box_line "$BBLUE" "$(printf '%-14s : %s' 'Kernel' "$(uname -r)")"
  box_line "$BBLUE" "$(printf '%-14s : %s' 'Uptime' "$(uptime -p 2>/dev/null || uptime)")"
  box_line "$BBLUE" "$(printf '%-14s : %s' 'CPU' "$(nproc 2>/dev/null || echo '?') logical CPU(s)")"
  box_line "$BBLUE" "$(printf '%-14s : %s' 'Load' "$(awk '{print $1", "$2", "$3}' /proc/loadavg 2>/dev/null)")"
  box_line "$BBLUE" "$(printf '%-14s : %s' 'Log file' "$LOG_FILE")"
  box_footer "$BBLUE"
  echo
}

welcome_prompt() {
  echo
  box_header "WELCOME" "$BMAGENTA"
  box_line "$BMAGENTA" ""
  box_line "$BMAGENTA" "This tool performs safe, interactive diagnostics and cleanup."
  box_line "$BMAGENTA" "Every action asks for your confirmation before running."
  box_line "$BMAGENTA" "It never deletes VM/CT disks, backups, Docker volumes,"
  box_line "$BMAGENTA" "databases, or arbitrary large files automatically."
  box_line "$BMAGENTA" ""
  box_footer "$BMAGENTA"
  echo
  if ! ask "Start system scan and optimization menu?" "Y"; then
    printf "\n%s[x] Cancelled by user.%s\n" "$BYELLOW" "$RESET"
    exit 0
  fi
}

# ─── SYSTEM REPORT ──────────────────────────────────────────────────────────
show_report() {
  section "SYSTEM REPORT"

  printf "  %s%s RAM / Swap%s\n" "$BOLD" "$BBLUE" "$RESET"
  free -h 2>/dev/null | sed 's/^/    /'
  echo

  printf "  %s%s Disk Usage%s\n" "$BOLD" "$BBLUE" "$RESET"
  df -hT -x tmpfs -x devtmpfs 2>/dev/null | sed 's/^/    /' || df -h | sed 's/^/    /'
  echo

  printf "  %s%s Top RAM Processes%s\n" "$BOLD" "$BBLUE" "$RESET"
  ps aux --sort=-%mem 2>/dev/null | head -n 8 | sed 's/^/    /'
  echo

  printf "  %s%s Top CPU Processes%s\n" "$BOLD" "$BBLUE" "$RESET"
  ps aux --sort=-%cpu 2>/dev/null | head -n 8 | sed 's/^/    /'
  echo

  printf "  %s%s Largest Top-Level Directories%s\n" "$BOLD" "$BBLUE" "$RESET"
  du -xhd1 / 2>/dev/null | sort -h | tail -n 12 | sed 's/^/    /'
  echo

  printf "  %s%s Journal Size%s\n" "$BOLD" "$BBLUE" "$RESET"
  if command -v journalctl >/dev/null 2>&1; then
    journalctl --disk-usage 2>/dev/null | sed 's/^/    /'
  else
    echo "    systemd journal not available"
  fi
  echo

  printf "  %s%s Docker Status%s\n" "$BOLD" "$BBLUE" "$RESET"
  if command -v docker >/dev/null 2>&1; then
    if docker info >/dev/null 2>&1; then
      docker system df 2>/dev/null | sed 's/^/    /'
    else
      echo "    Docker installed but not running"
    fi
  else
    echo "    Docker not installed"
  fi
  echo

  printf "  %s%s Proxmox Storage%s\n" "$BOLD" "$BBLUE" "$RESET"
  if [[ "$IS_PROXMOX" != "No" ]]; then
    pvesm status 2>/dev/null | sed 's/^/    /' || echo "    pvesm not available"
    echo "    VM/CT disk files and backups will not be deleted by this script."
  else
    echo "    Not detected as Proxmox VE"
  fi
  echo
  divider "$BBLUE"
}

# ─── Cleanups ───────────────────────────────────────────────────────────────
clean_package_cache() {
  section "PACKAGE CACHE CLEANUP"
  case "$PKG_FAMILY" in
    deb)
      echo "  Will run apt-get clean, autoclean, and autoremove."
      echo "  ${BYELLOW}${G_WARN} This removes packages no longer required.${RESET}"
      if ask "Run apt cache cleanup and autoremove?"; then
        run_spinner "Cleaning APT cache..."       apt-get clean
        run_spinner "Running apt autoclean..."    apt-get autoclean
        run_spinner "Removing unneeded packages..." apt-get -y autoremove
        printf "  %s%s Package cache cleanup complete.%s\n" "$BGREEN" "$G_CHECK" "$RESET"
      else
        printf "  %s%s Skipped.%s\n" "$DIM" "$G_SKIP" "$RESET"
      fi
      ;;
    rpm)
      if command -v dnf >/dev/null 2>&1; then
        echo "  Will clean DNF metadata/cache only; no packages removed."
        if ask "Run dnf clean all?"; then
          run_spinner "Cleaning DNF cache..." dnf clean all
          printf "  %s%s DNF cache cleaned.%s\n" "$BGREEN" "$G_CHECK" "$RESET"
        else
          printf "  %s%s Skipped.%s\n" "$DIM" "$G_SKIP" "$RESET"
        fi
      elif command -v yum >/dev/null 2>&1; then
        if ask "Run yum clean all?"; then
          run_spinner "Cleaning YUM cache..." yum clean all
          printf "  %s%s YUM cache cleaned.%s\n" "$BGREEN" "$G_CHECK" "$RESET"
        else
          printf "  %s%s Skipped.%s\n" "$DIM" "$G_SKIP" "$RESET"
        fi
      fi
      ;;
    suse)
      if ask "Clean Zypper package cache?"; then
        run_spinner "Cleaning Zypper cache..." zypper clean --all
        printf "  %s%s Zypper cache cleaned.%s\n" "$BGREEN" "$G_CHECK" "$RESET"
      else
        printf "  %s%s Skipped.%s\n" "$DIM" "$G_SKIP" "$RESET"
      fi
      ;;
    *)
      printf "  %s%s Package manager not recognized; skipping.%s\n" "$DIM" "$G_SKIP" "$RESET"
      ;;
  esac
}

clean_journal() {
  section "SYSTEMD JOURNAL CLEANUP"
  if ! command -v journalctl >/dev/null 2>&1; then
    printf "  %s%s journalctl not found.%s\n" "$DIM" "$G_SKIP" "$RESET"
    return
  fi
  journalctl --disk-usage 2>/dev/null | sed 's/^/  /'
  echo "  Vacuum keeps recent logs and removes older archived data."
  if ask "Keep only the last 14 days of journal logs?"; then
    run_spinner "Vacuuming journals older than 14 days..." journalctl --vacuum-time=14d
    printf "  %s%s Journal vacuum complete.%s\n" "$BGREEN" "$G_CHECK" "$RESET"
  else
    printf "  %s%s Skipped.%s\n" "$DIM" "$G_SKIP" "$RESET"
  fi
  if ask "Also cap journal storage at 300 MiB?"; then
    run_spinner "Capping journal storage at 300 MiB..." journalctl --vacuum-size=300M
    printf "  %s%s Journal size capped.%s\n" "$BGREEN" "$G_CHECK" "$RESET"
  else
    printf "  %s%s Skipped.%s\n" "$DIM" "$G_SKIP" "$RESET"
  fi
}

clean_temp() {
  section "TEMPORARY FILE CLEANUP"
  echo "  Uses systemd-tmpfiles policy - never blindly deletes /tmp."
  if command -v systemd-tmpfiles >/dev/null 2>&1; then
    if ask "Run systemd-tmpfiles --clean (safe cleanup rules)?"; then
      run_spinner "Cleaning temp files..." systemd-tmpfiles --clean
      printf "  %s%s Temp cleanup complete.%s\n" "$BGREEN" "$G_CHECK" "$RESET"
    else
      printf "  %s%s Skipped.%s\n" "$DIM" "$G_SKIP" "$RESET"
    fi
  else
    printf "  %s%s systemd-tmpfiles not available; skipping.%s\n" "$DIM" "$G_SKIP" "$RESET"
  fi
}

docker_cleanup() {
  section "DOCKER CLEANUP"
  if ! command -v docker >/dev/null 2>&1; then
    printf "  %s%s Docker not installed.%s\n" "$DIM" "$G_SKIP" "$RESET"
    return
  fi
  if ! docker info >/dev/null 2>&1; then
    printf "  %s%s Docker daemon not running.%s\n" "$DIM" "$G_SKIP" "$RESET"
    return
  fi
  docker system df 2>/dev/null | sed 's/^/  /'
  echo "  Removes unused containers, networks, dangling images, build cache."
  echo "  ${BGREEN}${G_CHECK} Docker volumes are NOT included and will NOT be removed.${RESET}"
  if ask "Run docker system prune (without --volumes)?"; then
    run_spinner "Pruning Docker..." docker system prune -f
    printf "  %s%s Docker prune complete.%s\n" "$BGREEN" "$G_CHECK" "$RESET"
  else
    printf "  %s%s Skipped.%s\n" "$DIM" "$G_SKIP" "$RESET"
  fi
}

ram_cache_note() {
  section "RAM CACHE"
  free -h 2>/dev/null | sed 's/^/  /'
  echo
  echo "  Linux uses spare RAM for filesystem cache - normally beneficial."
  echo "  Kernel reclaims cache when apps need memory. Clearing may slow system."
  if ask "Temporarily drop filesystem caches now?"; then
    sync
    echo 3 > /proc/sys/vm/drop_caches
    printf "  %s%s Cache drop requested.%s\n" "$BGREEN" "$G_CHECK" "$RESET"
    echo
    free -h 2>/dev/null | sed 's/^/  /'
  else
    printf "  %s%s Skipped.%s\n" "$DIM" "$G_SKIP" "$RESET"
  fi
}

large_file_scan() {
  section "LARGE FILE SCAN"
  echo "  Searching common locations for files larger than 1 GiB..."
  local found
  found=$(find /var /home /root /opt /srv -xdev -type f -size +1G \
    -printf '%s\t%p\n' 2>/dev/null | sort -rn | head -n 40)
  if [[ -z "$found" ]]; then
    printf "  %s%s No files larger than 1 GiB found.%s\n" "$BGREEN" "$G_CHECK" "$RESET"
  else
    printf "  %-12s %s\n" "SIZE" "PATH"
    divider "$DIM"
    while IFS=$'\t' read -r size path; do
      printf "  %-12s %s\n" "$(bytes_human "$size")" "$path"
    done <<<"$found"
  fi
  echo
  echo "  No files are deleted by this scan."
}

service_review() {
  section "SERVICE REVIEW"
  if command -v systemctl >/dev/null 2>&1; then
    printf "  %s%s Failed Services%s\n" "$BOLD" "$BBLUE" "$RESET"
    local failed
    failed=$(systemctl --failed --no-pager --no-legend 2>/dev/null)
    if [[ -z "$failed" ]]; then
      printf "  %s%s No failed services.%s\n" "$BGREEN" "$G_CHECK" "$RESET"
    else
      echo "$failed" | sed 's/^/    /'
    fi
    echo
    printf "  %s%s Enabled Services%s %s(review manually)%s\n" "$BOLD" "$BBLUE" "$RESET" "$DIM" "$RESET"
    systemctl list-unit-files --type=service --state=enabled --no-pager --no-legend 2>/dev/null \
      | awk '{printf "    %-45s %s\n", $1, $2}' | head -n 50
    echo
    echo "  ${BYELLOW}${G_WARN} Disabling services without knowing their purpose can break things.${RESET}"
    echo "  ${BYELLOW}   This script never disables anything automatically.${RESET}"
  else
    printf "  %s%s systemctl unavailable.%s\n" "$DIM" "$G_SKIP" "$RESET"
  fi
}

safe_tuning_info() {
  section "PERFORMANCE NOTES"
  echo "  No aggressive sysctl / CPU governor / swappiness changes applied."
  echo "  Those depend on workload (database, web, Docker, Proxmox, etc.)."
  echo
  printf "  %s%s Current Tunables%s\n" "$BOLD" "$BBLUE" "$RESET"
  printf "    %-20s : %s\n" "swappiness"  "$(cat /proc/sys/vm/swappiness 2>/dev/null || echo unavailable)"
  printf "    %-20s : %s\n" "dirty_ratio" "$(cat /proc/sys/vm/dirty_ratio 2>/dev/null || echo unavailable)"
  printf "    %-20s :\n" "CPU governor(s)"
  local found_gov=0 f
  for f in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
    [[ -r "$f" ]] && { printf "      %s: %s\n" "$f" "$(cat "$f")"; found_gov=1; }
  done
  [[ $found_gov -eq 0 ]] && printf "      %snot available (VM / no cpufreq)%s\n" "$DIM" "$RESET"
  echo
  if [[ "$IS_PROXMOX" != "No" ]]; then
    echo "  ${BYELLOW}${G_WARN} Proxmox: never delete /var/lib/vz, /etc/pve, storage mountpoints,${RESET}"
    echo "  ${BYELLOW}   or VM/CT disks & backups unless verified.${RESET}"
  fi
}

final_report() {
  section "FINAL REPORT"
  printf "  %s%s RAM / Swap%s\n" "$BOLD" "$BBLUE" "$RESET"
  free -h 2>/dev/null | sed 's/^/    /'
  echo
  printf "  %s%s Disk Usage%s\n" "$BOLD" "$BBLUE" "$RESET"
  df -hT -x tmpfs -x devtmpfs 2>/dev/null | sed 's/^/    /' || df -h | sed 's/^/    /'
  echo
  divider "$BBLUE"
  echo
  printf "%s%s  %s All done! Review services and large files manually.%s\n" \
    "$BGREEN" "$BOLD" "$G_CHECK" "$RESET"
  printf "%s  Log saved to: %s%s\n" "$DIM" "$BWHITE" "$LOG_FILE"
  printf "%s  %s Optimizer v%s%s\n\n" "$DIM" "$AUTHOR" "$VERSION" "$RESET"
}

# ─── Main ───────────────────────────────────────────────────────────────────
main() {
  detect_env
  show_banner
  show_intro
  welcome_prompt

  exec > >(tee -a "$LOG_FILE") 2>&1

  show_report
  clean_package_cache
  clean_journal
  clean_temp
  docker_cleanup
  ram_cache_note
  large_file_scan
  service_review
  safe_tuning_info
  final_report
}

main "$@"
