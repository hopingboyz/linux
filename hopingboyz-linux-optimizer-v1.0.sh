#!/usr/bin/env bash
# Hopingboyz Linux VPS & Proxmox Optimizer
# Author: Hopingboyz | Version: 1.0
# Safe, interactive diagnostics and cleanup for Debian/RPM Linux and Proxmox VE.
# This script does NOT remove VM/CT disks, backups, Docker volumes, databases,
# packages, or arbitrary large files automatically.

set -o pipefail
VERSION="1.0"
AUTHOR="Hopingboyz"

if [[ $EUID -ne 0 ]]; then
  echo "Please run as root: sudo bash $0"
  exit 1
fi

command -v apt-get >/dev/null 2>&1 && PKG_FAMILY="deb"
command -v dnf >/dev/null 2>&1 && PKG_FAMILY="rpm"
command -v yum >/dev/null 2>&1 && PKG_FAMILY="rpm"
command -v zypper >/dev/null 2>&1 && PKG_FAMILY="suse"

OS_NAME="$(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-Linux}")"
IS_PROXMOX="No"
if [[ -r /etc/pve/.version ]] || command -v pveversion >/dev/null 2>&1; then
  IS_PROXMOX="Yes (Proxmox VE)"
fi

ask() {
  local prompt="$1" reply
  while true; do
    read -r -p "$prompt [y/N]: " reply
    case "$reply" in
      [yY]|[yY][eE][sS]) return 0 ;;
      ""|[nN]|[nN][oO]) return 1 ;;
      *) echo "Please answer y or n." ;;
    esac
  done
}

section() { printf '\\n\\033[1;36m==== %s ====\\033[0m\\n' "$1"; }
line() { printf '%s\\n' "----------------------------------------------"; }

bytes_human() {
  awk -v n="${1:-0}" 'BEGIN {
    split("B KiB MiB GiB TiB",u," "); i=1;
    while(n>=1024 && i<5){n/=1024;i++}
    printf "%.2f %s",n,u[i]
  }'
}

show_report() {
  section "SYSTEM REPORT"
  echo "Hostname       : $(hostname)"
  echo "OS             : $OS_NAME"
  echo "Package family : ${PKG_FAMILY:-Unknown}"
  echo "Proxmox        : $IS_PROXMOX"
  echo "Kernel         : $(uname -r)"
  echo "Uptime         : $(uptime -p 2>/dev/null || uptime)"
  echo "CPU            : $(nproc 2>/dev/null || echo unknown) logical CPU(s)"
  echo "Load average   : $(awk '{print $1, $2, $3}' /proc/loadavg 2>/dev/null)"
  echo
  echo "-- RAM / Swap --"
  free -h 2>/dev/null || true
  echo
  echo "-- Disk usage --"
  df -hT -x tmpfs -x devtmpfs 2>/dev/null || df -h
  echo
  echo "-- Top RAM processes --"
  ps aux --sort=-%mem 2>/dev/null | head -n 8 || true
  echo
  echo "-- Top CPU processes --"
  ps aux --sort=-%cpu 2>/dev/null | head -n 8 || true
  echo
  echo "-- Largest top-level directories (root filesystem) --"
  du -xhd1 / 2>/dev/null | sort -h | tail -n 12 || true
  echo
  echo "-- Journal size --"
  journalctl --disk-usage 2>/dev/null || echo "systemd journal not available"
  echo
  echo "-- Docker status --"
  if command -v docker >/dev/null 2>&1; then
    docker system df 2>/dev/null || echo "Docker not running or unavailable"
  else
    echo "Docker not installed"
  fi
  echo
  echo "-- Proxmox storage (if applicable) --"
  if [[ "$IS_PROXMOX" != "No" ]]; then
    pvesm status 2>/dev/null || true
    echo "VM/CT disk files and backups will not be deleted by this script."
  else
    echo "Not detected as Proxmox VE"
  fi
}

clean_package_cache() {
  section "PACKAGE CACHE CLEANUP"
  case "$PKG_FAMILY" in
    deb)
      echo "Will run apt cache cleanup and remove packages no longer required."
      if ask "Run apt-get clean, autoclean and autoremove?"; then
        apt-get clean
        apt-get autoclean
        apt-get -y autoremove
      fi
      ;;
    rpm)
      if command -v dnf >/dev/null 2>&1; then
        echo "Will clean DNF metadata/cache only; no installed packages are removed."
        ask "Run dnf clean all?" && dnf clean all
      elif command -v yum >/dev/null 2>&1; then
        ask "Run yum clean all?" && yum clean all
      fi
      ;;
    suse)
      ask "Clean Zypper package cache?" && zypper clean --all
      ;;
    *)
      echo "Package manager not recognized; skipping."
      ;;
  esac
}

clean_journal() {
  section "SYSTEMD JOURNAL CLEANUP"
  if ! command -v journalctl >/dev/null 2>&1; then
    echo "journalctl not found."
    return
  fi
  journalctl --disk-usage
  echo "Vacuum keeps recent logs and removes older archived journal data."
  if ask "Keep only the last 14 days of journal logs?"; then
    journalctl --vacuum-time=14d
  fi
  if ask "Also cap journal storage at 300 MiB?"; then
    journalctl --vacuum-size=300M
  fi
}

clean_temp() {
  section "TEMPORARY FILE CLEANUP"
  echo "Uses systemd-tmpfiles policy when available; does not blindly delete /tmp contents."
  if command -v systemd-tmpfiles >/dev/null 2>&1; then
    if ask "Run systemd-tmpfiles --clean (system-defined safe cleanup rules)?"; then
      systemd-tmpfiles --clean
    fi
  else
    echo "systemd-tmpfiles not available. Skipping automatic temp cleanup."
  fi
}

docker_cleanup() {
  section "DOCKER CLEANUP"
  if ! command -v docker >/dev/null 2>&1; then
    echo "Docker not installed."
    return
  fi
  docker system df 2>/dev/null || true
  echo "This removes unused containers, networks, dangling/unused images and build cache."
  echo "Docker volumes are NOT included and will NOT be removed."
  if ask "Run docker system prune (without --volumes)?"; then
    docker system prune
  fi
}

ram_cache_note() {
  section "RAM CACHE"
  free -h
  echo "Linux uses spare RAM for filesystem cache; this is normally beneficial."
  echo "The kernel reclaims cache when applications need memory. Clearing it may slow the system."
  if ask "Temporarily drop filesystem caches now (not a permanent RAM optimization)?"; then
    sync
    echo 3 > /proc/sys/vm/drop_caches
    echo "Cache drop requested. This is temporary; cache will build again as needed."
    free -h
  fi
}

large_file_scan() {
  section "LARGE FILE SCAN"
  echo "Searching common locations for files larger than 1 GiB; scan may take a while."
  find /var /home /root /opt /srv -xdev -type f -size +1G \
    -printf '%s bytes  %p\\n' 2>/dev/null | sort -nr | head -n 40
  echo
  echo "No files are deleted by this scan."
}

service_review() {
  section "OPTIONAL SERVICE REVIEW"
  if command -v systemctl >/dev/null 2>&1; then
    echo "Failed services:"
    systemctl --failed --no-pager 2>/dev/null || true
    echo
    echo "Enabled services (review manually; no service will be disabled automatically):"
    systemctl list-unit-files --type=service --state=enabled --no-pager 2>/dev/null | head -n 50
    echo
    echo "Disabling services without knowing their purpose can break networking, SSH, storage or workloads."
  else
    echo "systemctl unavailable."
  fi
}

safe_tuning_info() {
  section "SAFE PERFORMANCE NOTES"
  echo "No aggressive sysctl, CPU governor, swappiness, scheduler, or service changes are applied."
  echo "Those settings depend on workload (database, web, Docker, Proxmox, etc.)."
  echo
  echo "Current swappiness: $(cat /proc/sys/vm/swappiness 2>/dev/null || echo unavailable)"
  echo "Current dirty ratio: $(cat /proc/sys/vm/dirty_ratio 2>/dev/null || echo unavailable)"
  echo "Current CPU governor(s):"
  for f in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
    [[ -r "$f" ]] && echo "  $f: $(cat "$f")"
  done
  echo
  echo "For Proxmox, avoid deleting anything under /var/lib/vz, /etc/pve, storage mountpoints,"
  echo "or VM/CT disks and backups unless you have verified exactly what it is."
}

section "$AUTHOR Linux VPS & Proxmox Optimizer v$VERSION"
echo "Interactive system report and safe cleanup"
echo "OS: $OS_NAME"
echo "Proxmox: $IS_PROXMOX"
line
echo "This tool asks before each cleanup action. It does not auto-delete arbitrary files."
if ! ask "Start system scan and optimization menu?"; then
  echo "Cancelled."
  exit 0
fi

show_report

section "OPTIMIZATION ACTIONS"
echo "Each task will ask for confirmation before making changes."
clean_package_cache
clean_journal
clean_temp
docker_cleanup
ram_cache_note
large_file_scan
service_review
safe_tuning_info

section "FINAL REPORT"
free -h 2>/dev/null || true
df -hT -x tmpfs -x devtmpfs 2>/dev/null || df -h
echo
echo "Finished. Review services and large files manually before removing anything."
echo "$AUTHOR Optimizer v$VERSION"
