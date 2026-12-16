# shellcheck shell=bash
# 共用函式：讓 asciinema 錄影裡同時看得到「命令」和「輸出」。

set -Eeuo pipefail

HOST_SETUP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=versions.env
source "${HOST_SETUP_DIR}/versions.env"

export DEBIAN_FRONTEND=noninteractive
export PATH="/usr/local/go/bin:/usr/local/bin:${PATH}"

section() {
  printf '\n\033[1;36m==== %s ====\033[0m\n' "$*"
}

# 先印出命令，再執行。
run() {
  printf '\033[1;32m$ %s\033[0m\n' "$*"
  "$@"
}

# 和 run 一樣，但用 bash -c 執行，可以使用管線和萬用字元。
run_sh() {
  printf '\033[1;32m$ %s\033[0m\n' "$1"
  bash -c "$1"
}

trap 'rc=$?; printf "\n\033[1;31m!! 失敗（exit %s）：%s\033[0m\n" "${rc}" "${BASH_COMMAND}"' ERR

banner() {
  section "$1"
  run_sh 'echo "host=$(hostname)  user=$(id -un)  date=$(date -Is)"; . /etc/os-release; echo "os=${PRETTY_NAME}  kernel=$(uname -r)"'
}
