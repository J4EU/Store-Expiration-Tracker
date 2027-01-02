#!/usr/bin/env bash
set -euo pipefail

# EC2의 SQLite DB를 온라인 백업(.backup API)으로 안전하게 생성해
# 맥북 로컬 디렉터리로 내려받고, 무결성 검증·최근 7일치 보관·latest.db 갱신을 수행한다.

DEFAULT_HOST="${BACKUP_EC2_HOST:-store.j4eu.dev}"
DEFAULT_USER="${BACKUP_SSH_USER:-ec2-user}"
DEFAULT_KEY="${BACKUP_SSH_KEY:-}"
DEFAULT_REMOTE_DB="${BACKUP_REMOTE_DB:-/srv/store-expiration-tracker/data/store_expiration_tracker.db}"
DEFAULT_LOCAL_DIR="${BACKUP_LOCAL_DIR:-${HOME}/backups/store-expiration-tracker}"
DEFAULT_KEEP_COUNT="${BACKUP_KEEP_COUNT:-7}"

HOST="${DEFAULT_HOST}"
SSH_USER="${DEFAULT_USER}"
SSH_KEY="${DEFAULT_KEY}"
REMOTE_DB="${DEFAULT_REMOTE_DB}"
LOCAL_DIR="${DEFAULT_LOCAL_DIR}"
KEEP_COUNT="${DEFAULT_KEEP_COUNT}"

usage() {
  cat <<EOF
사용법: $(basename "$0") [옵션]

EC2의 운영 SQLite DB 사본을 맥북 로컬로 내려받고 무결성을 검증합니다.

옵션:
  --host <host>           EC2 호스트 또는 공인 IP (기본값: ${DEFAULT_HOST}, 환경변수: BACKUP_EC2_HOST)
  --user <user>           SSH 사용자 (기본값: ${DEFAULT_USER}, 환경변수: BACKUP_SSH_USER)
  --key <path>            SSH 개인 키 경로 (선택, 환경변수: BACKUP_SSH_KEY)
  --remote-db <path>      EC2 내 SQLite DB 경로 (기본값: ${DEFAULT_REMOTE_DB})
  --backup-dir <dir>      로컬 백업 보관 디렉터리 (기본값: ${DEFAULT_LOCAL_DIR}, 환경변수: BACKUP_LOCAL_DIR)
  --keep <count>          보관할 최근 일자별 사본 개수 (기본값: ${DEFAULT_KEEP_COUNT}, 환경변수: BACKUP_KEEP_COUNT)
  -h, --help              도움말 출력

예시:
  $(basename "$0") --key ~/.ssh/j4eu-ec2.pem
  $(basename "$0") --host <public_ip> --key ~/.ssh/j4eu-ec2.pem
EOF
}

require_value() {
  local opt="$1"
  local val="${2-}"
  if [[ -z "${val}" || "${val}" == -* ]]; then
    echo "오류: ${opt} 옵션에 올바른 값이 필요합니다." >&2
    usage >&2
    exit 1
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host)
      require_value "$1" "${2-}"
      HOST="$2"
      shift 2
      ;;
    --user)
      require_value "$1" "${2-}"
      SSH_USER="$2"
      shift 2
      ;;
    --key)
      require_value "$1" "${2-}"
      SSH_KEY="$2"
      shift 2
      ;;
    --remote-db)
      require_value "$1" "${2-}"
      REMOTE_DB="$2"
      shift 2
      ;;
    --backup-dir)
      require_value "$1" "${2-}"
      LOCAL_DIR="$2"
      shift 2
      ;;
    --keep)
      require_value "$1" "${2-}"
      KEEP_COUNT="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "알 수 없는 옵션입니다: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if ! [[ "${KEEP_COUNT}" =~ ^[1-9][0-9]*$ ]]; then
  echo "오류: --keep 값은 1 이상의 정수여야 합니다: ${KEEP_COUNT}" >&2
  exit 1
fi

for cmd in ssh scp sqlite3; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "오류: 필수 명령어를 찾을 수 없습니다: ${cmd}" >&2
    exit 1
  fi
done

if [[ -n "${SSH_KEY}" && ! -f "${SSH_KEY}" ]]; then
  echo "오류: SSH 키 파일을 찾을 수 없습니다: ${SSH_KEY}" >&2
  exit 1
fi

TODAY="$(date +%Y-%m-%d)"
RUN_ID="$(date +%Y%m%d%H%M%S)-$$"
FINAL_FILENAME="store_expiration_tracker_${TODAY}.db"
FINAL_PATH="${LOCAL_DIR}/${FINAL_FILENAME}"
TMP_LOCAL_PATH="${LOCAL_DIR}/.${FINAL_FILENAME}.${RUN_ID}.tmp"
REMOTE_TMP_PATH="/tmp/store_expiration_tracker_backup_${RUN_ID}.db"
REMOTE_TARGET="${SSH_USER}@${HOST}"

SSH_OPTS=(-o ConnectTimeout=10)
if [[ -n "${SSH_KEY}" ]]; then
  SSH_OPTS+=(-i "${SSH_KEY}")
fi

REMOTE_TMP_CREATED=0

cleanup() {
  if [[ -f "${TMP_LOCAL_PATH}" ]]; then
    rm -f "${TMP_LOCAL_PATH}"
  fi
  if [[ "${REMOTE_TMP_CREATED}" -eq 1 ]]; then
    # REMOTE_TMP_PATH는 로컬에서 생성한 경로라 클라이언트 측 확장이 의도된 동작
    # shellcheck disable=SC2029
    ssh "${SSH_OPTS[@]}" "${REMOTE_TARGET}" "rm -f '${REMOTE_TMP_PATH}'" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

mkdir -p "${LOCAL_DIR}"
chmod 700 "${LOCAL_DIR}"

echo "[1/4] EC2(${HOST})에서 SQLite 온라인 백업을 생성합니다..."
REMOTE_TMP_CREATED=1
ssh "${SSH_OPTS[@]}" "${REMOTE_TARGET}" bash -s -- "${REMOTE_DB}" "${REMOTE_TMP_PATH}" "${SSH_USER}" <<'REMOTE_EOF'
set -euo pipefail

remote_db="$1"
remote_tmp="$2"
ssh_user="$3"

if [[ "${remote_db}" == /srv/store-expiration-tracker/data/* ]]; then
  if ! findmnt -n /srv/store-expiration-tracker/data >/dev/null 2>&1; then
    echo "오류: Data EBS(/srv/store-expiration-tracker/data)가 마운트되어 있지 않습니다." >&2
    exit 1
  fi
fi

if ! sudo test -f "${remote_db}"; then
  echo "오류: 원격 DB 파일을 찾을 수 없습니다: ${remote_db}" >&2
  exit 1
fi

sudo python3 - "${remote_db}" "${remote_tmp}" <<'PY_EOF'
import sqlite3
import sys

src_path, dst_path = sys.argv[1], sys.argv[2]
src = sqlite3.connect(f"file:{src_path}?mode=ro", uri=True)
dst = sqlite3.connect(dst_path)
try:
    with dst:
        src.backup(dst)
finally:
    dst.close()
    src.close()
PY_EOF

sudo chown "${ssh_user}" "${remote_tmp}"
chmod 600 "${remote_tmp}"
REMOTE_EOF

echo "[2/4] 사본을 맥북으로 내려받습니다..."
scp "${SSH_OPTS[@]}" "${REMOTE_TARGET}:${REMOTE_TMP_PATH}" "${TMP_LOCAL_PATH}"
chmod 600 "${TMP_LOCAL_PATH}"

# REMOTE_TMP_PATH는 로컬에서 생성한 경로라 클라이언트 측 확장이 의도된 동작
# shellcheck disable=SC2029
ssh "${SSH_OPTS[@]}" "${REMOTE_TARGET}" "rm -f '${REMOTE_TMP_PATH}'"
REMOTE_TMP_CREATED=0

echo "[3/4] 내려받은 사본의 무결성을 검사합니다(PRAGMA integrity_check)..."
INTEGRITY_RESULT="$(sqlite3 "${TMP_LOCAL_PATH}" "PRAGMA integrity_check;")"
if [[ "${INTEGRITY_RESULT}" != "ok" ]]; then
  echo "오류: 무결성 검사에 실패해 사본을 폐기합니다. 결과:" >&2
  echo "${INTEGRITY_RESULT}" >&2
  exit 1
fi

echo "[4/4] 사본을 저장하고 latest.db 및 보관 기간(최근 ${KEEP_COUNT}개)을 갱신합니다..."
mv -f "${TMP_LOCAL_PATH}" "${FINAL_PATH}"
chmod 600 "${FINAL_PATH}"
ln -sfn "${FINAL_FILENAME}" "${LOCAL_DIR}/latest.db"

# 날짜별 사본 목록을 오래된 순으로 모아 KEEP_COUNT를 초과하는 파일 삭제
BACKUPS=()
while IFS= read -r file; do
  [[ -n "${file}" ]] && BACKUPS+=("${file}")
done < <(
  find "${LOCAL_DIR}" -maxdepth 1 -type f -name 'store_expiration_tracker_[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].db' \
    | sort
)

TOTAL_COUNT="${#BACKUPS[@]}"
if [[ "${TOTAL_COUNT}" -gt "${KEEP_COUNT}" ]]; then
  REMOVE_COUNT=$((TOTAL_COUNT - KEEP_COUNT))
  for ((i = 0; i < REMOVE_COUNT; i++)); do
    rm -f "${BACKUPS[i]}"
  done
fi

REMAINING_COUNT=$((TOTAL_COUNT > KEEP_COUNT ? KEEP_COUNT : TOTAL_COUNT))
FILE_SIZE="$(wc -c < "${FINAL_PATH}" | tr -d ' ')"

echo "완료: ${FINAL_PATH} (${FILE_SIZE} bytes)"
echo "최신 링크: ${LOCAL_DIR}/latest.db -> ${FINAL_FILENAME}"
echo "보관 중인 사본: ${REMAINING_COUNT}개 (최대 ${KEEP_COUNT}개)"
