# Codyssey B4-2 — 컴퓨터가 느려지거나 멈췄을 때 원인 찾아 고치기

제공 앱 `agent-leak-app`으로 세 가지 장애(OOM, CPU 과점유, Deadlock)를 재현했다. 각 장애를 관제 스크립트(`monitor.sh`), `ps`/`top`, 앱 로그로 증명하고, 환경변수 하나만 바꿔 Before/After를 비교했다. 결과는 GitHub Issue 형식의 보고서 3건으로 정리했다.

## 결과 요약

| 장애 | 보고서 | 바꾼 환경변수 | Before | After |
|---|---|---|---|---|
| OOM Crash | [issues/01-oom-crash.md](issues/01-oom-crash.md) | `MEMORY_LIMIT` 256 → 512 | 메모리가 3초마다 +25MB씩 늘다가 275MB에서 MemoryGuard가 강제 종료(exit 137). **약 33초 생존** | 525MB에서 캐시를 비우고 회복. **120초 이상 생존**(exit 124) |
| CPU Latency | [issues/02-cpu-latency.md](issues/02-cpu-latency.md) | `CPU_MAX_OCCUPY` 80 → 50 | 부하가 기준선(약 50%)을 넘은 53.36%에서 Watchdog이 SIGTERM으로 종료(exit 143). **약 27초 생존**, 3회 재현 | 50%에서 cooldown을 반복. **180초 이상 생존**(exit 124) |
| Deadlock | [issues/03-deadlock.md](issues/03-deadlock.md) | `MULTI_THREAD_ENABLE` true → false | 두 워커가 서로의 락을 기다리며 정지. PID는 살아 있고 CPU·메모리·로그 정지(56번 측정값 1가지) | Scheduler가 하나씩 실행해 `All tasks completed`. 로그·수치가 계속 변함(49가지) |

> 각 보고서는 `## 1. Description` → `## 2. Evidence & Logs` → `## 3. Root Cause Analysis` → `## 4. Workaround & Verification` 순서다. 같은 내용을 이 저장소의 Issues 탭에도 등록했다.

## 저장소 구조

```text
.
├── README.md
├── monitor.sh                 # 관제 스크립트 (VM의 ~/agent-leak-app/monitor.sh로 설치)
├── issues/
│   ├── 01-oom-crash.md        # [Bug] OOM Crash
│   ├── 02-cpu-latency.md      # [Bug] CPU Latency
│   └── 03-deadlock.md         # [Bug] Deadlock
└── docs/
    ├── evaluation-evidence.md # 평가 항목 순서대로 모은 증빙 캡처
    └── screenshots/           # 증빙 캡처. 앞 번호 = 단계 (01 준비, 02 OOM, 03 CPU, 04 Deadlock)
```

- 제공 앱 바이너리는 저장소에 넣지 않았다.
- 앱 로그(`agent_app.log`)와 관제 로그(`monitor.log`)는 VM의 `~/agent-leak-app/logs/` 아래 단계별 폴더(`stage1/`, `stage2-oom/`, `stage3-explore/`, `stage3-cpu/`, `stage4-deadlock/`, `stage5-oom-tools/`)에 보관했다. 보고서에는 필요한 줄을 발췌해 넣었다.

## 실행 환경

| 항목 | 값 |
|---|---|
| 서버 | UTM VM, Ubuntu 22.04 ARM64, 2 vCPU, 메모리 약 3.9GB |
| 접속 | Mac 터미널에서 SSH (창 3개: 앱 실행 / 관제 / 확인 명령) |
| 앱 | `agent-leak-app-arm64` (PyInstaller 바이너리) |
| 실행 계정 | 일반 사용자 `heoney` (uid 1000), root 아님 |
| 앱 폴더 | `/home/heoney/agent-leak-app` |
| 포트 | `0.0.0.0:15034` |

> PyInstaller 바이너리는 실행하면 껍데기 부모와 실제 앱 자식, 두 프로세스로 뜬다. 측정 대상은 포트를 연 **자식 프로세스**다.

## 관제 도구: monitor.sh

한 번 실행하면 한 번 점검하고, `monitor.log`에 한 줄을 추가한다. 실험 중에는 `watch -n 1`로 반복 실행했다. 점검과 기록에 1초가량 걸려서 실제 간격은 약 2초다.

| 순서 | 하는 일 | 실패 시 |
|---|---|---|
| 1 | Health Check: 앱 프로세스 실행 여부, 15034 포트 LISTEN 여부 | exit 1 |
| 2 | 방화벽(UFW) 활성 여부 | 경고만 |
| 3-1 | VM 전체 CPU·메모리·디스크 사용률 (임계값 CPU 20%, MEM 10%, DISK 80%) | 경고만 |
| 3-2 | **앱 프로세스 하나**의 CPU·RSS·메모리 비율 | 값을 못 읽으면 `N/A` |
| 4 | `$AGENT_LOG_DIR/monitor.log`에 한 줄 추가. 10MB가 넘으면 `.1`~`.9`로 교체 | exit 2 |

로그 한 줄의 형식
```text
[2026-12-30 17:22:30] PID:3521 CPU:0.0% MEM:8.8% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
```

| 칸 | 계산 방법 |
|---|---|
| `PID` | 15034 포트를 LISTEN 중인 프로세스(`ss -tlnp`의 `pid=`) |
| `CPU` | `/proc/stat`의 누적 시간을 1초 간격으로 두 번 읽어 쉬지 않은 비율 계산 (VM 전체) |
| `MEM`, `DISK_USED` | `/proc/meminfo`, `df /` (VM 전체) |
| `PROC_CPU` | `/proc/<PID>/stat`의 utime+stime 증가분을 같은 1초 동안 재서 계산. `top`처럼 코어 하나 기준 |
| `PROC_RSS` | `/proc/<PID>/status`의 `VmRSS` (실제 차지한 물리 메모리) |
| `PROC_MEM` | RSS / 전체 메모리 |

로그에서 한 실행만 골라내는 방법(보고서에서 쓴 명령)
```bash
awk '{print $3}' monitor.log | uniq -c                         # 로그에 든 실행(PID)과 줄 수
grep "PID:<PID> " monitor.log                                  # 그 PID의 줄만
grep "PID:<PID> " monitor.log | awk '{print $2, $5, $8, $9}'   # 시각, VM MEM, RSS, PROC_MEM만
grep "PID:<PID> " monitor.log | awk '{print $7}' | sort -t: -k2 -n | tail -1   # PROC_CPU 최댓값
```

## 재현 방법

### 1. VM 준비 (한 번)
```bash
# 앱 폴더와 필수 파일
mkdir -p ~/agent-leak-app/{api_keys,upload_files,logs}
echo 'agent_api_key_test' > ~/agent-leak-app/api_keys/secret.key
chmod 600 ~/agent-leak-app/api_keys/secret.key
# 제공 바이너리를 ~/agent-leak-app/agent-leak-app-arm64 로 복사한 뒤
chmod +x ~/agent-leak-app/agent-leak-app-arm64
```

환경변수는 `~/agent-leak-app/agent.env` 한 파일에 두고, `~/.profile` 끝에 `source ~/agent-leak-app/agent.env`를 넣어 로그인할 때 자동으로 읽는다.
```bash
export AGENT_HOME=/home/heoney/agent-leak-app
export AGENT_PORT=15034
export AGENT_UPLOAD_DIR="$AGENT_HOME/upload_files"
export AGENT_KEY_PATH="$AGENT_HOME/api_keys"
export AGENT_LOG_DIR="$AGENT_HOME/logs"
export MEMORY_LIMIT=256
export CPU_MAX_OCCUPY=50
export MULTI_THREAD_ENABLE=false
```

monitor.sh 설치와 방화벽 점검 권한
```bash
# Mac에서 VM으로 복사
scp -P 20022 monitor.sh heoney@<VM_IP>:~/agent-leak-app/
# VM에서
chmod 750 ~/agent-leak-app/monitor.sh
# heoney가 'ufw status' 한 명령만 비밀번호 없이 실행하도록 허용
echo 'heoney ALL=(root) NOPASSWD: /usr/sbin/ufw status' > /tmp/b4-2-monitor
sudo visudo -cf /tmp/b4-2-monitor
sudo install -m 440 -o root -g root /tmp/b4-2-monitor /etc/sudoers.d/b4-2-monitor
```

### 2. 실험 (창 3개)
실험마다 바꾸는 값만 명령 앞에 붙인다(그 실행에만 적용). 다른 값도 명령에 직접 적어서 캡처에 보이게 했다.

```bash
# 창 2: 관제
watch -n 1 ~/agent-leak-app/monitor.sh

# 창 1: 앱 실행 (예: OOM Before)
cd ~/agent-leak-app
date; MEMORY_LIMIT=256 timeout 120 ./agent-leak-app-arm64; echo "exit code: $?"
```

| 실험 | Before | After |
|---|---|---|
| OOM | `MEMORY_LIMIT=256 timeout 120` | `MEMORY_LIMIT=512 timeout 120` |
| CPU | `MEMORY_LIMIT=512 CPU_MAX_OCCUPY=80 MULTI_THREAD_ENABLE=false timeout 180` | `… CPU_MAX_OCCUPY=50 …` |
| Deadlock | `MEMORY_LIMIT=512 CPU_MAX_OCCUPY=50 MULTI_THREAD_ENABLE=true timeout -k 10 120` | `… MULTI_THREAD_ENABLE=false …` |

```bash
# 창 3: 확인 명령 (CPU, Deadlock)
top -d 1 -p $(pgrep -n agent-leak-app)                                  # 앱 자식 프로세스만
ps -ef | grep '[a]gent-leak-app'                                        # PID·부모 관계
ps -L -o pid,lwp,stat,pcpu,pmem,wchan:20,comm -p $(pgrep -n agent-leak-app)   # 스레드별 상태
top -H -b -n 1 -p $(pgrep -n agent-leak-app)                            # 스레드별 CPU·MEM
date; tail -3 ~/agent-leak-app/logs/agent_app.log                       # 로그가 늘어나는지
```

- `timeout`을 쓰는 이유: 앱의 워커 스레드는 `Ctrl+C`(메인 스레드에만 전달)로 멈추지 않는다. Deadlock은 저절로 풀리지 않는다. 그래서 실행 시간을 정해 두고 끝냈다. `-k 10`은 SIGTERM 뒤 10초가 지나도 살아 있으면 SIGKILL을 보낸다.
- 종료 코드 읽기: `124` timeout이 끝냄, `137` = 128+9(SIGKILL), `143` = 128+15(SIGTERM).
- 실험 단계를 마칠 때마다 `logs/*.log*`를 단계 폴더로 옮겨, 다음 실험 기록과 섞이지 않게 했다.

## 참고
- 제공 앱의 CPU 부하는 시뮬레이션이다. 앱이 보고한 부하(Load)는 53%까지 올랐지만, 커널이 잰 프로세스 CPU는 0~7%였다. CPU 보고서는 두 값을 구분해 적었다.
- 바이너리 디컴파일·리버스 엔지니어링은 하지 않았다. 앱의 동작은 실행 출력, 로그, Linux 표준 도구(`ps`, `top`, `ss`, `/proc`)로만 판단했다.
