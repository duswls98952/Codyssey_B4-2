# [Bug] CPU Latency - CPU_MAX_OCCUPY=80%에서 CPU 부하가 Watchdog 기준선을 넘어 약 27초 만에 SIGTERM으로 종료

## 1. Description

### 환경
| 항목 | 값 |
|---|---|
| 서버 | UTM VM, Ubuntu 22.04 ARM64, 2 vCPU, 메모리 약 3.9GB |
| 대상 | `agent-leak-app-arm64` (PyInstaller 바이너리, 일반 사용자 `heoney` uid 1000으로 실행) |
| 포트 | `0.0.0.0:15034` |
| 공통 환경변수 | `AGENT_HOME=/home/heoney/agent-leak-app`, `AGENT_PORT=15034`, `AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files`, `AGENT_KEY_PATH=$AGENT_HOME/api_keys`, `AGENT_LOG_DIR=$AGENT_HOME/logs` |
| 관제 | `watch -n 1 ~/agent-leak-app/monitor.sh` (약 2초마다 `logs/monitor.log`에 한 줄 기록), `top` |

> PyInstaller 바이너리는 껍데기 부모와 실제 앱 자식 두 프로세스로 뜬다. 아래 PID는 모두 포트 15034를 연 **실제 앱 자식** 프로세스다.

### 발생 조건
- `CPU_MAX_OCCUPY=80` (나머지 `MEMORY_LIMIT=512`, `MULTI_THREAD_ENABLE=false`)
- 앱 시작 점검에서 이미 경고가 나온다: `[ CPU ] Limit: 80% [ WARNING: Recommend Under 50% ]`

### 현상
- 정상 시나리오(`Healthy System Monitoring`)가 선택되지 않고, CPU 작업(CpuWorker) 하나만 돈다.
- CpuWorker가 보고하는 부하(Load)가 약 3초마다 2~9%씩 오르기만 하고 내려오지 않는다.
- Load가 53.36%가 된 순간 `[CRITICAL] CPU Threshold Violated!`가 기록되고, Watchdog이 SIGTERM으로 프로세스를 종료한다.
- 셸에는 `Terminated`가 찍히고 종료 코드는 **143**(128 + 15, SIGTERM)이다.
- 같은 설정(80)으로 세 번 실행해 세 번 모두 같은 방식으로 종료됐다(재현성).

> **측정 범위 메모:** 제공 앱은 CPU 부하를 시뮬레이션한다. 앱이 보고한 Load는 53%까지 올랐지만, 커널이 잰 실제 프로세스 CPU(`top`의 %CPU, monitor.sh의 PROC_CPU)는 0~4%였다. 이 보고서는 두 값을 구분해서 적는다.

### 재현 경로
```bash
cd ~/agent-leak-app
# 창 2: 관제
watch -n 1 ~/agent-leak-app/monitor.sh
# 창 3: 앱 자식 프로세스만 보는 top (창 1의 Agent READY 이후)
top -d 1 -p $(pgrep -n agent-leak-app)
# 창 1: 앱 실행 (최대 180초)
date; MEMORY_LIMIT=512 CPU_MAX_OCCUPY=80 MULTI_THREAD_ENABLE=false timeout 180 ./agent-leak-app-arm64; echo "exit code: $?"
```

## 2. Evidence & Logs

### 2-1. 앱 실행 로그 (PID 29982, 2026-12-30 19:03:50 시작)
```text
Wed Dec 30 07:03:50 PM KST 2026
...
   ... MEMORY_LIMIT=512MB, CPU_MAX_OCCUPY=80%, MULTI_THREAD_ENABLE=False
...
2026-12-30 19:03:50,299 [INFO] [SafetyGuard] Process priority lowered (nice=10).
...
 [ CPU    ] Limit: 80%                  [ WARNING: Recommend Under 50% ]
...
2026-12-30 19:03:52,310 [INFO] [CpuWorker] Started. Maximum CPU Limit: 80%
2026-12-30 19:03:52,311 [INFO] [CpuWorker] Current Load: 5.00%
2026-12-30 19:03:55,439 [INFO] [CpuWorker] Current Load: 13.74%
2026-12-30 19:03:58,563 [INFO] [CpuWorker] Current Load: 20.96%
2026-12-30 19:04:01,678 [INFO] [CpuWorker] Current Load: 28.62%
2026-12-30 19:04:04,795 [INFO] [CpuWorker] Current Load: 32.82%
2026-12-30 19:04:07,916 [INFO] [CpuWorker] Current Load: 42.17%
2026-12-30 19:04:11,041 [INFO] [CpuWorker] Current Load: 44.52%
2026-12-30 19:04:14,176 [INFO] [CpuWorker] Current Load: 49.82%
2026-12-30 19:04:17,294 [INFO] [CpuWorker] Current Load: 53.36%
2026-12-30 19:04:17,397 [CRITICAL] [CpuWorker] CPU Threshold Violated! (53.36%).

>>> [SYSTEM] WATCHDOG: INITIATING EMERGENCY ABORT (SIGTERM) <<<

Terminated
exit code: 143
```

![Before 앱 실행 화면](../docs/screenshots/03-2-before-app.png)

### 2-2. top: 앱 프로세스 하나만 관찰 (19:04:00)
`top -p` 로 앱 자식 PID 29982만 표시

```text
  PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
29982 heoney    30  10   26176  16860   8768 S   0.0   0.4   0:00.06 agent-leak-app-
```
- `-p`로 앱 자식 PID 하나만 표에 남겼다. `NI 10`은 앱 시작 로그의 `nice=10`과 같다. 이 앱은 스스로 우선순위를 낮춰 실행된다.
- 같은 시각 앱은 `Current Load: 28.62%`(19:04:01)를 보고했지만, 커널 기준 %CPU는 0.0이었다.

![Before top](../docs/screenshots/03-2-before-top.png)

### 2-3. monitor.sh 기록: 프로세스 CPU와 VM 전체 CPU를 나눠 기록
`grep "PID:29982 " ~/agent-leak-app/logs/monitor.log` (13줄)

```text
[2026-12-30 19:03:52] PID:29982 CPU:0.5% MEM:9.6% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:03:54] PID:29982 CPU:1.0% MEM:9.7% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:03:56] PID:29982 CPU:0.5% MEM:9.7% DISK_USED:42% PROC_CPU:1.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:03:58] PID:29982 CPU:1.0% MEM:9.7% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:04:00] PID:29982 CPU:0.5% MEM:9.7% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:04:02] PID:29982 CPU:1.5% MEM:9.7% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:04:04] PID:29982 CPU:2.0% MEM:9.7% DISK_USED:42% PROC_CPU:4.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:04:07] PID:29982 CPU:0.5% MEM:9.7% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:04:09] PID:29982 CPU:1.0% MEM:9.7% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:04:11] PID:29982 CPU:2.5% MEM:9.7% DISK_USED:42% PROC_CPU:4.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:04:13] PID:29982 CPU:1.0% MEM:9.7% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:04:15] PID:29982 CPU:1.0% MEM:9.7% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:04:17] PID:29982 CPU:3.5% MEM:9.3% DISK_USED:42% PROC_CPU:N/A PROC_RSS:N/A PROC_MEM:N/A
```

| 칸 | 뜻 |
|---|---|
| `CPU` | VM 전체 CPU. `/proc/stat`의 누적 시간을 1초 간격으로 두 번 읽어 계산 |
| `PROC_CPU` | 앱 프로세스 하나의 CPU. `/proc/<PID>/stat`의 utime+stime 증가분을 같은 1초 동안 재서 계산. `top`과 같은 "코어 하나 기준" |

- 마지막 줄 19:04:17의 `N/A`는 측정하던 1초 사이(19:04:17,397)에 Watchdog이 프로세스를 끝냈기 때문이다. 관제 기록으로도 종료 시각이 확인된다.
- 메모리는 16.5MB로 고정이다. 메모리 장애가 섞이지 않은 CPU 시나리오다.

| 시각 | 앱이 보고한 Load | 커널 측정 PROC_CPU | VM 전체 CPU |
|---|---|---|---|
| 19:03:52 | 5.00% | 0.0% | 0.5% |
| 19:04:04 | 32.82% | 4.0% | 2.0% |
| 19:04:11 | 44.52% | 4.0% | 2.5% |
| 19:04:17 | 53.36% → 종료 | N/A | 3.5% |

![Before monitor.log 추출](../docs/screenshots/03-3-before-monitor-log.png)

### 2-4. 앱 로그 파일의 Watchdog 기록 (재현 3회)
`grep -E "CRITICAL|WATCHDOG" ~/agent-leak-app/logs/agent_app.log`

```text
2026-12-30 19:00:15,224 [CRITICAL] [CpuWorker] CPU Threshold Violated! (52.33%).
2026-12-30 19:03:16,732 [CRITICAL] [CpuWorker] CPU Threshold Violated! (55.10000000000001%).
2026-12-30 19:04:17,397 [CRITICAL] [CpuWorker] CPU Threshold Violated! (53.36%).
```
- 세 줄 모두 `CPU_MAX_OCCUPY=80` 실행이다(PID 27661, 28863, 29982). 세 번 모두 52~55%에서 종료됐다.
- After 실행 시간대(19:13~19:16)에는 해당 줄이 하나도 없다.
- `WATCHDOG … (SIGTERM)` 배너와 셸의 `Terminated`는 화면에만 출력되고 파일에는 남지 않는다. 그래서 화면 캡처(2-1)와 파일 기록(2-4)을 함께 증거로 둔다.

![앱 로그 grep](../docs/screenshots/03-5-app-log-grep.png)

## 3. Root Cause Analysis

### 무엇이 일어났나
1. **허용치가 기준선보다 높다:** `CPU_MAX_OCCUPY`는 CPU 작업이 **최대 몇 %까지 차지해도 되는지** 허락하는 값이다. 50 이하이면 작업이 그 한도에서 스스로 부하를 낮춘다(cooldown). 80이면 작업이 50%를 넘어서까지 부하를 계속 올린다.
2. **Watchdog의 보호 종료:** 앱의 Watchdog은 약 50%를 기준선으로 감시하다가, 넘는 순간 `CPU Threshold Violated!`를 남기고 SIGTERM으로 프로세스를 끝냈다. 기준선을 약 50%로 보는 근거는 세 가지다.
   - 세 번의 종료 지점이 모두 52.33~55.1%였다. 한도 80%보다 훨씬 아래다.
   - 앱이 직접 `Recommend Under 50%`라고 경고했다.
   - After(50)에서는 Load가 최대 50.00%에 머물렀고 종료가 없었다.

탐색 실행(각 `timeout 20`, `MEMORY_LIMIT=512`)에서 값에 따라 시나리오가 갈리는 것도 확인했다.

| `CPU_MAX_OCCUPY` | 시작 점검 | 시나리오 | 동작 |
|---|---|---|---|
| 10 | OK | `Healthy System Monitoring` | 10%에 닿으면 `Peak reached` → cooldown |
| 30 | OK | `Healthy System Monitoring` | 20초 안에 29.34%까지 오름 |
| 80 | `WARNING: Recommend Under 50%` | 시나리오 줄 없음, CpuWorker만 | 오르기만 함 |
| 100 | `WARNING: Recommend Under 50%` | 시나리오 줄 없음, CpuWorker만 | 오르기만 함 |

> 2단계 `MEMORY_LIMIT`과 방향이 반대다. 메모리는 한도가 **낮을수록** 먼저 닿아 종료되고, CPU는 허용치가 **높을수록** 기준선을 넘어 종료된다.

### OS 원리: 왜 프로세스 하나를 끝내야 하나
- **CPU는 나눠 쓰는 자원이다.** 리눅스 스케줄러(CFS)는 실행 가능한 프로세스들에게 CPU 시간을 조금씩 번갈아 나눠 준다. 한 프로세스가 계산만 계속하면(CPU-bound) 그 몫이 커지고, 같은 코어를 기다리는 다른 프로세스는 실행 대기열에서 더 오래 기다린다. 사용자가 느끼는 증상이 **응답 지연(Latency)**이다. `load average`가 오르는 것도 이 대기열이 길어진다는 뜻이다.
- **우선순위 낮추기(nice):** 이 앱은 시작할 때 `nice=10`으로 스스로 우선순위를 낮춘다. 스케줄러가 다른 프로세스에 CPU를 먼저 주게 하는 1차 방어다. 하지만 경쟁하는 프로세스가 없으면 nice가 높아도 CPU를 계속 쓸 수 있어서, 이것만으로는 독점을 막지 못한다.
- **Watchdog의 2차 방어:** 기준선을 넘으면 원인 프로세스 하나를 끝내서 같은 서버의 다른 서비스 응답 시간을 지킨다. 서버 전체가 느려지는 것보다 문제 프로세스 하나를 재시작하는 편이 피해가 작다.
- **SIGTERM을 쓰는 이유:** SIGTERM(15)은 "정상적으로 끝내 달라"는 요청이라 프로세스가 붙잡아 정리할 수 있다. 그래서 `WATCHDOG … (SIGTERM)` 배너를 출력한 뒤 끝났다. 정리 없이 즉시 끝나는 SIGKILL(9, OOM 보고서의 exit 137)과 다르다.

## 4. Workaround & Verification

### 조치: `CPU_MAX_OCCUPY`만 80 → 50으로 하향
```bash
date; MEMORY_LIMIT=512 CPU_MAX_OCCUPY=50 MULTI_THREAD_ENABLE=false timeout 180 ./agent-leak-app-arm64; echo "exit code: $?"
```
- 바꾼 값은 하나뿐이다. 나머지와 `timeout 180`은 Before와 같다.

### 결과 (PID 31963, 2026-12-30 19:13:40 시작)
```text
 [ CPU    ] Limit: 50%                  [ OK ]
...
2026-12-30 19:13:42,745 [INFO] >>> Scenario Selected: [Healthy System Monitoring]
...
2026-12-30 19:14:08,956 [INFO] [CpuWorker] Current Load: 44.34%
2026-12-30 19:14:11,071 [INFO] [CpuWorker] Peak reached (50.00%). Starting cooldown...
...
2026-12-30 19:16:00,476 [INFO] [CpuWorker] Cooldown complete (5.00%). Resuming load increase...
...
2026-12-30 19:16:37,950 [INFO] [CpuWorker] Peak reached (50.00%). Starting cooldown...
2026-12-30 19:16:38,960 [INFO] [CpuWorker] Current Load: 50.00%
exit code: 124
```
- `Peak reached (50.00%)`가 세 번(19:14:11, 19:15:22, 19:16:37) 나왔다. 50%에 닿으면 5%까지 내렸다가 다시 올리는 동작을 반복했다. Load는 50%를 한 번도 넘지 않았다.
- Before가 종료됐던 시점(시작 후 27초)을 지나서도 계속 실행됐고, 180초 제한까지 살아 있었다(exit 124).

![After 시작 화면](../docs/screenshots/03-4-after-app-start.png)
![After 첫 Peak](../docs/screenshots/03-4-after-app-peak.png)
![After 종료 코드](../docs/screenshots/03-4-after-app-end.png)

monitor.log 요약 (PID 31963)
```text
$ awk '{print $3}' monitor.log | uniq -c
     10 PID:27661
     16 PID:28863
     13 PID:29982
     85 PID:31963
$ grep "PID:31963 " monitor.log | head -2
[2026-12-30 19:13:42] PID:31963 CPU:0.5% MEM:9.6% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:13:44] PID:31963 CPU:3.4% MEM:10.2% DISK_USED:42% PROC_CPU:4.9% PROC_RSS:41.5MB PROC_MEM:1.1%
$ grep "PID:31963 " monitor.log | tail -2
[2026-12-30 19:16:39] PID:31963 CPU:3.0% MEM:19.3% DISK_USED:42% PROC_CPU:6.0% PROC_RSS:391.3MB PROC_MEM:10.0%
[2026-12-30 19:16:41] PID:31963 CPU:2.5% MEM:10.0% DISK_USED:42% PROC_CPU:N/A PROC_RSS:N/A PROC_MEM:N/A
$ grep "PID:31963 " monitor.log | awk '{print $7}' | sort -t: -k2 -n | tail -1
PROC_CPU:7.0%
$ grep "PID:31963 " monitor.log | awk '{print $4}' | sort -t: -k2 -n | tail -1
CPU:4.0%
```
- 85줄 동안 PROC_CPU 최대 7.0%, VM 전체 CPU 최대 4.0%였다. Before와 After의 차이는 실제 CPU 사용량이 아니라 **종료 여부와 생존 시간**에서 나타난다.
- 이 시나리오에서는 메모리 작업도 함께 돌아 RSS가 늘었다 줄었다 한다(OOM 보고서의 After와 같은 정상 동작).

![After monitor.log 요약](../docs/screenshots/03-5-after-monitor-summary.png)

### Before & After
| 항목 | Before | After |
|---|---|---|
| 바꾼 값 | `CPU_MAX_OCCUPY=80` | `CPU_MAX_OCCUPY=50` |
| PID | 29982 | 31963 |
| 시작 점검 | `WARNING: Recommend Under 50%`, CpuWorker만 | `OK`, `Healthy System Monitoring` |
| 앱이 보고한 Load | 5.00 → 53.36%, 내려오지 않음 | 5 → 50.00% → cooldown 반복 3회, 최대 50.00% |
| 커널 측정 (monitor.log) | PROC_CPU 최대 4.0%, VM CPU 최대 3.5% | PROC_CPU 최대 7.0%, VM CPU 최대 4.0% |
| 종료 로그 | `CPU Threshold Violated! (53.36%)` → `WATCHDOG … (SIGTERM)` | 없음 |
| 종료 코드 | 143 (SIGTERM) | 124 (timeout) |
| **생존 시간** | **약 27초** (19:03:50 → 19:04:17.397) | **180초 이상** (제한 시간까지) |
| 재현성 | 80으로 3회 실행, 3회 모두 52~55%에서 종료 | — |

### 한계와 근본 해결 제안
- 허용치를 낮춘 것은 **우회책**이다. 부하가 기준선에 닿기 전에 작업이 스스로 쉬게 만들었을 뿐, 부하를 만드는 작업 자체는 그대로다.
- 이 앱의 Load는 시뮬레이션이라 커널 측정과 맞지 않았다. 실제 서비스라면 앱이 스스로 보고하는 값만 믿지 말고, 관제에서 `/proc` 기준의 프로세스 CPU를 함께 봐야 한다. 이번 monitor.sh처럼 프로세스 CPU와 시스템 전체 CPU를 나눠 기록하는 방식이 그 역할을 한다.
- 코드 수준 개선
  - 무거운 계산을 작은 단위로 나누고, 단위 사이에 쉬거나 양보하게 한다.
  - 작업 큐와 동시 실행 수에 상한을 둔다.
  - 무한 반복이 될 수 있는 계산에는 반복 횟수나 시간 제한을 둔다.
- 운영 수준 개선
  - cgroup(`systemd`의 `CPUQuota=` 등)으로 프로세스가 쓸 수 있는 CPU 상한을 운영체제 쪽에서 강제한다. 앱이 잘못 설정돼도 서버 전체가 느려지지 않는다.
