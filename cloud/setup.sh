#!/usr/bin/env bash
# One-time setup of a fresh Ubuntu 24.04 server for reproduce.sh. Run on the server.
set -euo pipefail

sudo apt-get update -qq
sudo apt-get install -y -qq tmux rsync curl git >/dev/null

# uv: installs Python 3.14/3.15 (both builds) into the home folder
command -v uv >/dev/null || curl -LsSf https://astral.sh/uv/install.sh | sh

# memwatch.py runs each benchmark in a systemd user scope; keep the user manager
# alive when the SSH session ends (the run continues in tmux)
sudo loginctl enable-linger "$USER"

# fixed, highest CPU frequency policy where the kernel exposes one
if ls /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor >/dev/null 2>&1; then
  echo performance | sudo tee /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor >/dev/null
fi

# perf, for the hardware-counter follow-up (run_all.sh perf); optional
sudo apt-get install -y -qq "linux-tools-$(uname -r)" linux-tools-common >/dev/null 2>&1 \
  || echo "perf not installed: no linux-tools package for $(uname -r)"

# stop background jobs that wake up during the run
sudo systemctl stop unattended-upgrades snapd apt-daily.timer apt-daily-upgrade.timer 2>/dev/null || true

echo "setup done: $(nproc) CPUs, governor $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo n/a)"
