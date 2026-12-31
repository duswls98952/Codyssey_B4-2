#!/usr/bin/env bash
# =============================================================================
# monitor.sh — agent-leak-app 시스템·프로세스 관제 스크립트 (B4-2)
#
# B4-1에서 만든 monitor.sh를 B4-2 앱에 맞게 고친 것이다.
# B4-2에서 바꾼 곳: 설정 파일 경로, 앱 이름 패턴, 앱 프로세스 자원(3-2) 추가, 로그 한 줄 뒤에 PROC_* 추가.
# 시스템 전체 자원(3-1)과 로그 교체는 B4-1 그대로다.
#
# 설치 위치: /home/heoney/agent-leak-app/monitor.sh  (소유자 heoney, 권한 750)
# 실행 계정: heoney. 실험 중에는 짧은 간격으로 반복 실행한다.
#
# 하는 일
#   1. Health Check (실패하면 exit 1)
#      - 프로세스: 제공 앱(agent-leak-app-arm64 또는 agent-leak-app-x86)이 실행 중인지
#      - 포트: TCP 15034가 LISTEN 상태인지
#   2. 상태 점검 (경고만 출력하고 계속 진행)
#      - 방화벽(UFW)이 활성 상태인지
#   3. 자원 수집과 임계값 경고 (경고만 출력하고 계속 진행)
#      3-1. 시스템 전체: CPU 사용률 > 20%, 메모리 사용률 > 10%, root(/) 디스크 사용률 > 80%
#      3-2. 앱 프로세스 하나(포트를 연 PID): CPU 사용률, 물리 메모리(RSS), 전체 메모리 중 비율
#   4. 로그 기록: $AGENT_LOG_DIR/monitor.log 에 한 줄 추가(>>)
#      [YYYY-MM-DD HH:MM:SS] PID:<앱 PID> CPU:<n>% MEM:<n>% DISK_USED:<n>% PROC_CPU:<n>% PROC_RSS:<n>MB PROC_MEM:<n>%
#   5. 로그 용량 관리: 쓰기 직전에 (현재 크기 + 새 줄)이 10MB를 넘으면 파일을 교체한다.
#      monitor.log → monitor.log.1 → … → monitor.log.9, 가장 오래된 .9는 삭제
#      → 항상 현재 파일 포함 최대 10개, 각 파일 10MB 이하
#
# 종료 코드
#   0  정상 (경고가 있어도 0)
#   1  Health Check 실패 (앱 프로세스 없음 또는 15034 LISTEN 아님)
#   2  로그 파일에 쓰지 못함
#
# 시험용으로 바꿀 수 있는 값 (기본값은 미션 기준)
#   CPU_LIMIT=20  MEM_LIMIT=10  DISK_LIMIT=80   임계값(%)
#   MONITOR_PORT=15034                         검사할 포트 (기본: agent.env의 AGENT_PORT)
#   MONITOR_LOG_DIR=/tmp/monitor-test          로그 폴더 (기본: agent.env의 AGENT_LOG_DIR, 교체 시험용)
#   예) CPU_LIMIT=-1 ./monitor.sh   → CPU 경고가 반드시 나오는지 확인
# =============================================================================

# 오류가 나도 바로 멈추지 않고 직접 판단해 종료 코드를 정한다(set -e 쓰지 않음).
# 없는 변수를 쓰는 실수는 막는다.
set -u

# -----------------------------------------------------------------------------
# 설정: 실행 환경은 agent.env 한 곳에서 읽는다 (cron은 로그인 설정을 읽지 않으므로 직접 읽음)
# -----------------------------------------------------------------------------
ENV_FILE="/home/heoney/agent-leak-app/agent.env"
if [ -r "$ENV_FILE" ]; then
  # shellcheck source=/dev/null
  . "$ENV_FILE"
fi

PORT="${MONITOR_PORT:-${AGENT_PORT:-15034}}"
LOG_DIR="${MONITOR_LOG_DIR:-${AGENT_LOG_DIR:-/home/heoney/agent-leak-app/logs}}"
LOG_FILE="$LOG_DIR/monitor.log"

# 로그 용량 정책: 파일 하나 최대 10MB, 현재 파일 포함 최대 10개 (시험용으로도 바꾸지 않는 고정값)
LOG_MAX_BYTES=$((10 * 1024 * 1024))   # 10MB = 10,485,760 바이트
LOG_KEEP=10                           # monitor.log + monitor.log.1 ~ .9

CPU_LIMIT="${CPU_LIMIT:-20}"
MEM_LIMIT="${MEM_LIMIT:-10}"
DISK_LIMIT="${DISK_LIMIT:-80}"

# 제공 앱 프로세스를 찾는 패턴(확장 정규식, 명령줄 전체와 비교).
#   (^|/)  : 명령줄 맨 앞이거나 경로 구분자(/) 바로 뒤 → "./agent-leak-app-arm64", "/…/agent-leak-app-x86"
#   ( |$)  : 이름 뒤가 공백이거나 끝 → "grep agent-leak-app-arm64" 같은 다른 명령은 제외
APP_PATTERN='(^|/)agent-leak-app-(arm64|x86)( |$)'

# -----------------------------------------------------------------------------
# 도움 함수
# -----------------------------------------------------------------------------
# 소수 비교: $1 > $2 이면 참. Bash 산술은 정수만 되므로 awk로 비교한다.
greater_than() {
  awk -v v="$1" -v l="$2" 'BEGIN { exit !(v > l) }'
}

# 값 뒤에 단위 붙이기: 값이 N/A(측정 못 함)이면 단위 없이 N/A만 출력한다. 예) 9.0 % → 9.0%, N/A % → N/A
with_unit() {
  if [ "$1" = "N/A" ]; then printf 'N/A'; else printf '%s%s' "$1" "$2"; fi
}

# 로그 교체: (현재 크기 + 새 줄 바이트)가 10MB를 넘을 때만 번호를 하나씩 밀고 새 파일을 시작한다.
#   인자: 새로 쓸 줄의 바이트 수
rotate_log_if_needed() {
  local new_bytes="$1" size i
  [ -f "$LOG_FILE" ] || return 0
  size="$(stat -c %s "$LOG_FILE")"
  [ $((size + new_bytes)) -le "$LOG_MAX_BYTES" ] && return 0

  rm -f "$LOG_FILE.$((LOG_KEEP - 1))"              # 가장 오래된 monitor.log.9 삭제
  for ((i = LOG_KEEP - 2; i >= 1; i--)); do         # .8→.9, .7→.8, … , .1→.2
    if [ -f "$LOG_FILE.$i" ]; then
      mv -f "$LOG_FILE.$i" "$LOG_FILE.$((i + 1))"
    fi
  done
  mv -f "$LOG_FILE" "$LOG_FILE.1"                  # 현재 파일 → .1, 아래 >> 가 새 monitor.log를 만든다
  echo "[INFO] Log rotated: $LOG_FILE → $LOG_FILE.1 (size ${size} bytes, keep ${LOG_KEEP} files)"
}

# CPU 누적 시간 읽기: /proc/stat 첫 줄(cpu)의 user~steal 합계와 idle(idle+iowait)
read_cpu_times() {
  awk '/^cpu / { total = 0; for (i = 2; i <= 9; i++) total += $i; print total, $5 + $6 }' /proc/stat
}

# 앱 프로세스의 누적 CPU 시간 읽기: /proc/<PID>/stat 의 utime(14번째)+stime(15번째) 칸, 단위는 /proc/stat과 같은 틱.
# 2번째 칸(프로그램 이름)은 괄호 안에 공백이 들어갈 수 있어서, 마지막 ')' 뒤부터 칸을 센다.
# 그 뒤에서 utime은 12번째, stime은 13번째다. 프로세스가 사라졌으면 아무것도 출력하지 않는다.
read_proc_ticks() {
  local stat
  stat="$(cat "/proc/$1/stat" 2>/dev/null)" || return 0
  printf '%s\n' "${stat##*) }" | awk '{ print $12 + $13 }'
}

echo "====== SYSTEM MONITOR RESULT ======"

# -----------------------------------------------------------------------------
# 1. Health Check — 실패하면 exit 1
# -----------------------------------------------------------------------------
echo "[HEALTH CHECK]"

# 1-1. 프로세스: pgrep -f 는 명령줄 전체에서 패턴을 찾고 일치하는 PID를 출력한다.
APP_PIDS="$(pgrep -f -- "$APP_PATTERN")"
if [ -z "$APP_PIDS" ]; then
  echo "Checking process 'agent-leak-app-*'... [FAIL] (not running)"
  exit 1
fi

# 1-2. 포트: ss -t(TCP) -l(LISTEN) -n(숫자) -H(머리줄 없음), 'sport = :포트' 로 그 포트만 거른다.
LISTEN_LINE="$(ss -tlnpH "sport = :$PORT" 2>/dev/null)"

# 로그에 남길 PID: 포트를 실제로 듣는 프로세스의 PID(ss -p의 pid=).
# 이 앱은 실행하면 부모·자식 2개 프로세스가 생기고 자식이 포트를 듣는다.
# 다른 계정으로 실행해 ss가 PID를 보여주지 않으면, 가장 최근에 시작된 앱 프로세스(자식)를 쓴다.
APP_PID="$(printf '%s\n' "$LISTEN_LINE" | grep -o 'pid=[0-9]*' | head -n 1 | cut -d= -f2)"
[ -z "$APP_PID" ] && APP_PID="$(pgrep -n -f -- "$APP_PATTERN")"
APP_NAME="$(basename "$(ps -o args= -p "$APP_PID" | awk '{print $1}')")"
echo "Checking process '$APP_NAME'... [OK] (PID: $APP_PID)"

if [ -z "$LISTEN_LINE" ]; then
  echo "Checking port $PORT... [FAIL] (not listening)"
  exit 1
fi
echo "Checking port $PORT... [OK]"

# -----------------------------------------------------------------------------
# 2. 방화벽 점검 — 경고만 출력
# -----------------------------------------------------------------------------
# ufw status는 root만 볼 수 있다. sudoers(/etc/sudoers.d/b4-2-monitor)에서 heoney에게 이 명령 하나만
# 비밀번호 없이 허용했다(-n: 비밀번호를 묻지 않고, 허용되지 않았으면 바로 실패).
if UFW_STATUS="$(sudo -n /usr/sbin/ufw status 2>/dev/null)"; then
  if printf '%s\n' "$UFW_STATUS" | grep -q '^Status: active'; then
    echo "Checking firewall (UFW)... [OK] (active)"
  else
    echo "[WARNING] Firewall (UFW) is not active"
  fi
else
  echo "[WARNING] Firewall (UFW) status unavailable (sudo permission required)"
fi

# -----------------------------------------------------------------------------
# 3. 자원 수집과 임계값 점검 — 경고만 출력
# -----------------------------------------------------------------------------
echo "[RESOURCE MONITORING]"

# CPU: /proc/stat의 누적 시간을 1초 간격으로 두 번 읽어, 그동안 쉬지 않은(idle 아닌) 비율을 계산한다.
# 같은 1초 동안 앱 프로세스의 누적 CPU 시간도 함께 읽는다(3-2에서 사용).
read -r TOTAL1 IDLE1 <<< "$(read_cpu_times)"
PROC_TICKS1="$(read_proc_ticks "$APP_PID")"
sleep 1
read -r TOTAL2 IDLE2 <<< "$(read_cpu_times)"
PROC_TICKS2="$(read_proc_ticks "$APP_PID")"
CPU="$(awk -v t=$((TOTAL2 - TOTAL1)) -v i=$((IDLE2 - IDLE1)) \
  'BEGIN { if (t > 0) printf "%.1f", (t - i) * 100 / t; else printf "0.0" }')"

# 메모리: /proc/meminfo의 (전체 - 사용 가능) / 전체. MemAvailable은 캐시처럼 바로 돌려받을 수 있는 양을 포함한다.
MEM="$(awk '/^MemTotal:/ {t = $2} /^MemAvailable:/ {a = $2} END { printf "%.1f", (t - a) * 100 / t }' /proc/meminfo)"

# 디스크: df -P(한 줄 고정 형식) / 의 Use% 열에서 % 기호를 뗀다.
DISK="$(df -P / | awk 'NR == 2 { gsub("%", "", $5); print $5 }')"

echo "CPU Usage : ${CPU}%"
echo "MEM Usage : ${MEM}%"
echo "DISK Used : ${DISK}%"

greater_than "$CPU"  "$CPU_LIMIT"  && echo "[WARNING] CPU threshold exceeded (${CPU}% > ${CPU_LIMIT}%)"
greater_than "$MEM"  "$MEM_LIMIT"  && echo "[WARNING] MEM threshold exceeded (${MEM}% > ${MEM_LIMIT}%)"
greater_than "$DISK" "$DISK_LIMIT" && echo "[WARNING] DISK threshold exceeded (${DISK}% > ${DISK_LIMIT}%)"

# -----------------------------------------------------------------------------
# 3-2. 앱 프로세스 자원 (B4-2 추가) — 시스템 전체가 아닌 이 PID 하나의 값
# -----------------------------------------------------------------------------
echo "[PROCESS MONITORING] (PID: $APP_PID)"

# CPU: 위 1초 동안 이 프로세스가 쓴 CPU 틱 ÷ CPU 코어 하나의 1초 틱 × 100.
#   /proc/stat 합계는 코어 전체 틱이므로 코어 수로 나눠 "코어 하나 기준"으로 맞춘다 → top의 %CPU와 같은 기준.
#   코어가 2개면 최대 200%까지 나올 수 있다. (ps -o %cpu 는 시작부터 지금까지의 평균이라 순간 급상승이 묻힌다)
NCPU="$(getconf _NPROCESSORS_ONLN)"
if [ -n "$PROC_TICKS1" ] && [ -n "$PROC_TICKS2" ]; then
  PROC_CPU="$(awk -v p=$((PROC_TICKS2 - PROC_TICKS1)) -v t=$((TOTAL2 - TOTAL1)) -v n="$NCPU" \
    'BEGIN { if (t > 0) printf "%.1f", p * 100 * n / t; else printf "0.0" }')"
else
  PROC_CPU="N/A"   # 측정 중에 프로세스가 끝났다
fi

# 메모리: /proc/<PID>/status 의 VmRSS = 이 프로세스가 지금 실제로 차지한 물리 메모리(kB).
#   MB로 바꾸고, 전체 물리 메모리(MemTotal) 중 몇 %인지도 계산한다.
RSS_KB="$(awk '/^VmRSS:/ { print $2 }' "/proc/$APP_PID/status" 2>/dev/null)"
if [ -n "$RSS_KB" ]; then
  PROC_RSS="$(awk -v r="$RSS_KB" 'BEGIN { printf "%.1f", r / 1024 }')"
  PROC_MEM="$(awk -v r="$RSS_KB" '/^MemTotal:/ { printf "%.1f", r * 100 / $2 }' /proc/meminfo)"
else
  PROC_RSS="N/A"
  PROC_MEM="N/A"
fi

# 화면과 로그에 같은 표기를 쓰도록 단위를 붙인 값을 한 번 만든다.
PROC_CPU_TXT="$(with_unit "$PROC_CPU" '%')"
PROC_RSS_TXT="$(with_unit "$PROC_RSS" 'MB')"
PROC_MEM_TXT="$(with_unit "$PROC_MEM" '%')"

echo "PROC CPU  : $PROC_CPU_TXT"
echo "PROC RSS  : $PROC_RSS_TXT"
echo "PROC MEM  : $PROC_MEM_TXT"

# -----------------------------------------------------------------------------
# 4. 로그 용량 관리 + 기록
#    >> 로 기존 내용 뒤에 한 줄 추가한다 (> 는 파일을 비우고 새로 써서 기록이 사라진다).
# -----------------------------------------------------------------------------
LOG_LINE="$(printf '[%s] PID:%s CPU:%s%% MEM:%s%% DISK_USED:%s%% PROC_CPU:%s PROC_RSS:%s PROC_MEM:%s' \
  "$(date '+%Y-%m-%d %H:%M:%S')" "$APP_PID" "$CPU" "$MEM" "$DISK" "$PROC_CPU_TXT" "$PROC_RSS_TXT" "$PROC_MEM_TXT")"

# cron 실행과 손으로 한 실행이 겹쳐 교체가 두 번 일어나지 않도록, 로그 폴더에 잠금(flock)을 걸고
# 교체와 기록을 한 번에 처리한다. 폴더 자체를 잠그므로 잠금용 파일이 따로 생기지 않는다.
{
  flock -w 5 9 || echo "[WARNING] Log lock timeout, writing without lock"
  rotate_log_if_needed $(( ${#LOG_LINE} + 1 ))     # 새 줄 바이트 = 글자 수 + 줄바꿈 1
  if ! printf '%s\n' "$LOG_LINE" >> "$LOG_FILE" 2>/dev/null; then
    echo "[ERROR] Cannot write log: $LOG_FILE"
    exit 2
  fi
} 9< "$LOG_DIR" || { echo "[ERROR] Cannot open log directory: $LOG_DIR"; exit 2; }
echo "[INFO] Log appended: $LOG_FILE"
exit 0
