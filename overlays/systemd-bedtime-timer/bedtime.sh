#!/usr/bin/env bash
set -euo pipefail
# set -x

bedtime_start="20:55"
bedtime_end="06:00"

config_file="/etc/systemd-bedtime-timer/config.json"

if [ -f "$config_file" ]; then
  bedtime_start=$(jq --raw-output ".bedtime.start" "$config_file")
  bedtime_end=$(jq --raw-output ".bedtime.end" "$config_file")
fi

# Bedtime starts at bedtime_start, inclusive, and ends at bedtime_end.
is_bedtime() {
  local current_time
  current_time=$(date +%H:%M)
  ! [[ "$current_time" < "$bedtime_start" ]] || [[ "$current_time" < "$bedtime_end" ]]
}

notify_status() {
  if [ -n "${NOTIFY_SOCKET+x}" ]; then
    systemd-notify --ready --status="$1"
  else
    echo "$1"
  fi
}

# The warning shown to each user, by user ID, so that it can be replaced and closed.
# The machine suspends before anyone can dismiss a warning, and the timer starts this service again
# after every resume, so without replacing and closing them a night of warnings piles up unread by morning.
declare -A notifications=()

# Run a command on a user's session bus.
# This runs as a system service, which has no session bus of its own.
run_on_session_bus() {
  local user=$1 bus=$2
  shift 2
  runuser --user "$user" -- "$(command -v env)" DBUS_SESSION_BUS_ADDRESS="unix:path=$bus" "$@"
}

# Warn every logged-in user, replacing the warning sent to them earlier.
# Notifications are best-effort and must never prevent suspending.
notify_users() {
  local bus uid user id
  for bus in /run/user/*/bus; do
    [ -S "$bus" ] || continue
    uid=$(basename "$(dirname "$bus")")
    user=$(id --name --user "$uid") || continue
    # Transient notifications aren't kept in the notification history.
    id=$(run_on_session_bus "$user" "$bus" notify-send \
      --app-name=bedtime --urgency=critical --expire-time=30000 \
      --transient --replace-id="${notifications[$uid]:-0}" --print-id "$1") || continue
    notifications[$uid]=$id
  done
}

# Close the warnings, which are stale once the machine suspends or bedtime ends.
close_notifications() {
  local bus uid user
  for uid in "${!notifications[@]}"; do
    bus=/run/user/$uid/bus
    user=$(id --name --user "$uid" 2>/dev/null) || continue
    if [ -S "$bus" ]; then
      run_on_session_bus "$user" "$bus" busctl --user call \
        org.freedesktop.Notifications /org/freedesktop/Notifications org.freedesktop.Notifications \
        CloseNotification u "${notifications[$uid]}" >/dev/null || true
    fi
    unset "notifications[$uid]"
  done
}

# Never leave a warning behind, even when this service is stopped mid-warning.
trap close_notifications EXIT

# Run only while it is bedtime, otherwise exit.
while :; do
  if is_bedtime; then
    notify_status "It's bedtime!"
    notify_users "Less than 5 minutes until bedtime"
    sleep 240 # 4 minutes
    notify_users "60 seconds until bedtime"
    sleep 60 # 1 minute
    # Bedtime can end while warning, since the timer fires as late as three minutes before it ends.
    # Suspending then would put the machine to sleep just after it was time to get up.
    if ! is_bedtime; then
      notify_status "Bedtime ended while warning. Exiting."
      exit 0
    fi
    close_notifications
    systemctl suspend
  else
    notify_status "It is not bedtime. Exiting."
    exit 0
  fi
done
