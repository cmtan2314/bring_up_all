#!/usr/bin/env bash
# Launch three RealSense cameras, color only at 640x480 30 fps. The driver publishes each stream also as
# JPEG (<camera>/color/image_raw/compressed) through image_transport's plugins: no republish needed.
#
# Runs locally, on the machine the cameras are plugged into: no ssh.
#
# Usage:
#   <script>          start the cameras in a tmux session, one at a time, and attach
#   <script> stop     Ctrl-C the three cameras, wait for them to exit, close the session
#
# Cameras:
#   cam_head  D435i  243122072346
#   cam_left  D405   260322270361
#   cam_right D405  260322277300
#
# The D435i (head) has an RGB sensor: its color profile is rgb_camera.color_profile. The D405s (wrists) have none:
# their color comes from the depth module, so rgb_camera.color_profile is ignored there and they run at their
# default 848x480 at 10 fps; depth_module.color_profile sets it.
#
# Requirements:
#   tmux
#   sudo apt install ros-jazzy-image-transport-plugins
#   ROS 2 Jazzy and realsense2_camera sourced in the shell tmux opens (e.g. from ~/.bashrc).

set -euo pipefail

SESSION="jetson_3_cameras"
PANES=("$SESSION:0.0" "$SESSION:0.1" "$SESSION:0.2")
STOP_TIMEOUT_S=15
# The cameras are started one at a time: each one waits for the previous one's driver to print READY_MARKER.
START_TIMEOUT_S=30
READY_MARKER="RealSense Node Is Up!"
CAPTURE_LINES=500

if ! command -v tmux >/dev/null 2>&1; then
  echo "Missing dependency: tmux"
  echo "Install it and run this script again."
  exit 1
fi

# True while the pane still runs something other than its shell.
pane_busy() {
  local cmd
  cmd="$(tmux display-message -p -t "$1" '#{pane_current_command}' 2>/dev/null || true)"
  case "$cmd" in
    "" | bash | zsh | sh | fish) return 1 ;;
    *) return 0 ;;
  esac
}

stop_cameras() {
  if ! tmux has-session -t "$SESSION" 2>/dev/null; then
    echo "tmux session '$SESSION' is not running: nothing to stop."
    return 0
  fi

  # Ctrl-C, as in the pane: the driver closes the RealSense devices itself.
  local pane
  for pane in "${PANES[@]}"; do
    tmux send-keys -t "$pane" C-c 2>/dev/null || true
  done

  local waited=0 busy
  while (( waited < STOP_TIMEOUT_S )); do
    busy=0
    for pane in "${PANES[@]}"; do
      if pane_busy "$pane"; then
        busy=1
      fi
    done
    (( busy == 0 )) && break
    sleep 1
    waited=$(( waited + 1 ))
  done

  if (( busy != 0 )); then
    echo "Cameras still running after ${STOP_TIMEOUT_S}s: closing the session anyway."
  fi

  tmux kill-session -t "$SESSION"
  echo "Cameras stopped, tmux session '$SESSION' closed."
}

case "${1:-start}" in
  stop)
    stop_cameras
    exit 0
    ;;
  start) ;;
  *)
    echo "Usage: $0 [start|stop]"
    exit 1
    ;;
esac

if tmux has-session -t "$SESSION" 2>/dev/null; then
  echo "tmux session '$SESSION' already exists."
  echo "Attach:  tmux attach -t $SESSION"
  echo "Stop:    $0 stop"
  echo "Restart: $0 stop && $0"
  exit 0
fi

tmux new-session -d -s "$SESSION" -n cameras
tmux split-window -h -t "$SESSION:0"
tmux split-window -v -t "$SESSION:0.0"
tmux select-layout -t "$SESSION:0" tiled

PROFILE="640x480x30"

start_camera() {
  local pane="$1"
  local camera_name="$2"
  local serial="$3"
  local extra_args="${4:-}"

  # In the foreground: Ctrl-C in the pane stops the camera.
  local launch_cmd
  launch_cmd="ros2 launch realsense2_camera rs_launch.py camera_name:=${camera_name} camera_namespace:=${camera_name} serial_no:=_${serial} enable_color:=true enable_depth:=false enable_infra1:=false enable_infra2:=false ${extra_args}"
  tmux send-keys -t "$pane" "$launch_cmd" C-m

  # One camera at a time: wait for this one to be up before the next one starts.
  echo -n "Starting ${camera_name} ..."
  local waited=0 screen
  while (( waited < START_TIMEOUT_S )); do
    # -J joins wrapped lines, so the marker is found in a narrow pane too.
    screen="$(tmux capture-pane -p -J -t "$pane" -S -"$CAPTURE_LINES" 2>/dev/null || true)"
    if [[ "$screen" == *"$READY_MARKER"* ]]; then
      echo " up after ${waited}s."
      return 0
    fi
    sleep 1
    waited=$(( waited + 1 ))
  done
  echo " not up after ${START_TIMEOUT_S}s: going on to the next camera, check the pane."
}

start_camera "${PANES[0]}" "cam_head" "243122072346" "rgb_camera.color_profile:=${PROFILE} initial_reset:=true"
start_camera "${PANES[1]}" "cam_left" "260322270361" "depth_module.color_profile:=${PROFILE}"
start_camera "${PANES[2]}" "cam_right" "260322277300" "depth_module.color_profile:=${PROFILE}"

tmux select-pane -t "${PANES[0]}"
# Chỉ attach khi chạy tay trong terminal; dưới systemd (pnk_camera.service) không có tty -> bỏ qua
if [[ -t 0 && -t 1 ]]; then
  tmux attach -t "$SESSION"
else
  echo "Cameras started in tmux session '$SESSION' (attach: tmux attach -t $SESSION)."
fi
