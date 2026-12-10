#!/usr/bin/env bash
# Link + enable các unit trong systemD/ vào systemd (chạy trên Jetson).
#
# Cách dùng:
#   ./install.sh                      link + enable cả 3: core, web_app, pnk_camera
#   ./install.sh core pnk_camera      chỉ mấy folder được kể tên
#   ./install.sh remove               disable + gỡ link cả 3 (KHÔNG stop cái đang chạy)
#   ./install.sh remove web_app       chỉ gỡ web_app
#
# Mỗi folder: mọi *.service / *.target được symlink vào /etc/systemd/system, rồi enable
# *.target của folder đó (service đi theo target qua Wants=, nên không enable riêng service).
# Chỉ enable (lên lúc boot), không start. Start tay:  sudo systemctl start pnk_core.target
#
# Các unit trỏ cứng vào /home/JetsonAGX/work/systemD/<folder>/... (EnvironmentFile, script camera),
# nên folder systemD/ phải nằm đúng chỗ đó trên Jetson.

set -euo pipefail

EXPECTED_DIR="/home/JetsonAGX/work/systemD"
SYSTEMD_DIR="/etc/systemd/system"
ALL_FOLDERS=(core web_app pnk_camera)

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ "$HERE" != "$EXPECTED_DIR" ]]; then
  echo "Lỗi: script đang nằm ở $HERE, nhưng các unit trỏ vào $EXPECTED_DIR."
  echo "Chép cả folder systemD/ về đúng $EXPECTED_DIR rồi chạy lại."
  exit 1
fi

# Cần root để ghi /etc/systemd/system -> tự gọi lại bằng sudo
if [[ "$EUID" -ne 0 ]]; then
  exec sudo "$0" "$@"
fi

MODE="install"
if [[ "${1:-}" == "remove" ]]; then
  MODE="remove"
  shift
fi

FOLDERS=("$@")
if [[ ${#FOLDERS[@]} -eq 0 ]]; then
  FOLDERS=("${ALL_FOLDERS[@]}")
fi

for folder in "${FOLDERS[@]}"; do
  if [[ ! -d "$HERE/$folder" ]]; then
    echo "Lỗi: không có folder '$folder' (có: ${ALL_FOLDERS[*]})"
    exit 1
  fi
done

# Các file unit (*.service, *.target) trong một folder
units_of() {
  find "$HERE/$1" -maxdepth 1 -type f \( -name '*.service' -o -name '*.target' \) | sort
}

install_folder() {
  local folder="$1" unit name dest

  # Script mà unit gọi phải chạy được
  find "$HERE/$folder" -maxdepth 1 -type f -name '*.sh' -exec chmod +x {} +

  for unit in $(units_of "$folder"); do
    name="$(basename "$unit")"
    dest="$SYSTEMD_DIR/$name"
    # Không đè file thật (không phải symlink) do ai đó cài tay
    if [[ -e "$dest" && ! -L "$dest" ]]; then
      echo "Lỗi: $dest là file thật, không phải symlink -> không đè. Xem lại rồi xóa tay nếu cần."
      exit 1
    fi
    ln -sfn "$unit" "$dest"
    echo "  link   $dest -> $unit"
  done
}

remove_folder() {
  local folder="$1" unit name dest

  for unit in $(units_of "$folder"); do
    name="$(basename "$unit")"
    dest="$SYSTEMD_DIR/$name"
    if [[ "$name" == *.target ]]; then
      systemctl disable "$name" 2>/dev/null || true
    fi
    if [[ -L "$dest" ]]; then
      rm "$dest"
      echo "  unlink $dest"
    fi
  done
}

if [[ "$MODE" == "install" ]]; then
  for folder in "${FOLDERS[@]}"; do
    echo "[$folder]"
    install_folder "$folder"
  done
  systemctl daemon-reload
  for folder in "${FOLDERS[@]}"; do
    for unit in $(units_of "$folder"); do
      name="$(basename "$unit")"
      if [[ "$name" == *.target ]]; then
        systemctl enable "$name"
        echo "  enable $name"
      fi
    done
  done
  echo
  echo "Xong: đã link + enable (lên lúc boot). Chưa start gì. Start ngay:"
  for folder in "${FOLDERS[@]}"; do
    for unit in $(units_of "$folder"); do
      name="$(basename "$unit")"
      [[ "$name" == *.target ]] && echo "  sudo systemctl start $name"
    done
  done
else
  for folder in "${FOLDERS[@]}"; do
    echo "[$folder]"
    remove_folder "$folder"
  done
  systemctl daemon-reload
  echo
  echo "Xong: đã disable + gỡ link. Cái nào đang chạy vẫn chạy tới khi stop hoặc reboot."
fi
