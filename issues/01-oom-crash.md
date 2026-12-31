# [Bug] OOM Crash - MEMORY_LIMIT=256MB에서 메모리 누수로 약 33초 만에 MemoryGuard가 프로세스를 강제 종료

## 1. Description

### 환경
| 항목 | 값 |
|---|---|
| 서버 | UTM VM, Ubuntu 22.04 ARM64, 2 vCPU, 메모리 약 3.9GB |
| 대상 | `agent-leak-app-arm64` (PyInstaller 바이너리, 일반 사용자 `heoney` uid 1000으로 실행) |
| 포트 | `0.0.0.0:15034` |
| 공통 환경변수 | `AGENT_HOME=/home/heoney/agent-leak-app`, `AGENT_PORT=15034`, `AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files`, `AGENT_KEY_PATH=$AGENT_HOME/api_keys`, `AGENT_LOG_DIR=$AGENT_HOME/logs` |
| 관제 | `watch -n 1 ~/agent-leak-app/monitor.sh` (약 2초마다 `logs/monitor.log`에 한 줄 기록) |

> PyInstaller 바이너리는 껍데기 부모와 실제 앱 자식 두 프로세스로 뜬다. 아래 PID는 모두 포트 15034를 연 **실제 앱 자식** 프로세스다.

### 발생 조건
- `MEMORY_LIMIT=256` (나머지 `CPU_MAX_OCCUPY=50`, `MULTI_THREAD_ENABLE=false`)
- 앱 시작 점검에서 이미 경고가 나온다: `[ MEMORY ] Limit: 256MB [ WARNING: Recommend Over 256MB ]`

### 현상
- 앱의 Heap이 3초마다 25MB씩 늘어난다. 커널이 잰 실제 메모리(RSS)도 같은 속도로 늘어난다.
- 시작 약 33초 뒤 275MB에서 `MemoryGuard`가 한도 초과를 감지하고 프로세스를 스스로 강제 종료한다.
- 셸에는 `Killed`가 찍히고 종료 코드는 **137**(128 + 9, SIGKILL)이다.

### 재현 경로
```bash
cd ~/agent-leak-app
# 창 2: 관제
watch -n 1 ~/agent-leak-app/monitor.sh
# 창 1: 앱 실행 (최대 120초)
date; MEMORY_LIMIT=256 timeout 120 ./agent-leak-app-arm64; echo "exit code: $?"
```

## 2. Evidence & Logs

### 2-1. 앱 실행 로그 (PID 3521, 2026-12-30 17:22:28 시작)
```text
Wed Dec 30 05:22:28 PM KST 2026
...
[6/6] Verifying Mission Environment       [OK]
   ... MEMORY_LIMIT=256MB, CPU_MAX_OCCUPY=50%, MULTI_THREAD_ENABLE=False
...
 [ MEMORY ] Limit: 256MB                [ WARNING: Recommend Over 256MB ]
...
2026-12-30 17:22:30,490 [INFO] [MemoryWorker] Current Heap: 25MB
2026-12-30 17:22:33,535 [INFO] [MemoryWorker] Current Heap: 50MB
2026-12-30 17:22:36,588 [INFO] [MemoryWorker] Current Heap: 75MB
...
2026-12-30 17:22:57,869 [INFO] [MemoryWorker] Current Heap: 250MB
2026-12-30 17:23:00,908 [INFO] [MemoryWorker] Current Heap: 275MB
2026-12-30 17:23:00,909 [CRITICAL] [MemoryGuard] Memory limit exceeded (275MB >= 256MB) / (Recommend Over 256MB)
2026-12-30 17:23:00,910 [CRITICAL] [MemoryGuard] Self-terminating process 3521 to prevent system instability.

>>> [SYSTEM] SELF-TERMINATED (Memory Limit Exceeded) <<<

Killed
exit code: 137
```

![Before 앱 실행 화면](../docs/screenshots/02-1-before-app.png)

### 2-2. monitor.sh 기록: 프로세스 메모리가 직선으로 증가
`grep "PID:3521 " ~/agent-leak-app/logs/monitor.log` (15줄)

```text
[2026-12-30 17:22:30] PID:3521 CPU:0.0% MEM:8.8% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 17:22:32] PID:3521 CPU:0.5% MEM:9.5% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:41.6MB PROC_MEM:1.1%
[2026-12-30 17:22:34] PID:3521 CPU:0.5% MEM:10.2% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:66.6MB PROC_MEM:1.7%
[2026-12-30 17:22:36] PID:3521 CPU:2.5% MEM:10.7% DISK_USED:42% PROC_CPU:4.0% PROC_RSS:91.7MB PROC_MEM:2.3%
[2026-12-30 17:22:38] PID:3521 CPU:0.5% MEM:10.8% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:91.7MB PROC_MEM:2.3%
[2026-12-30 17:22:41] PID:3521 CPU:0.5% MEM:11.5% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:116.7MB PROC_MEM:3.0%
[2026-12-30 17:22:43] PID:3521 CPU:2.0% MEM:12.0% DISK_USED:42% PROC_CPU:1.0% PROC_RSS:141.7MB PROC_MEM:3.6%
[2026-12-30 17:22:45] PID:3521 CPU:0.5% MEM:12.1% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:141.7MB PROC_MEM:3.6%
[2026-12-30 17:22:47] PID:3521 CPU:0.5% MEM:12.8% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:166.7MB PROC_MEM:4.3%
[2026-12-30 17:22:49] PID:3521 CPU:1.5% MEM:13.3% DISK_USED:42% PROC_CPU:3.0% PROC_RSS:191.7MB PROC_MEM:4.9%
[2026-12-30 17:22:51] PID:3521 CPU:0.0% MEM:13.3% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:191.7MB PROC_MEM:4.9%
[2026-12-30 17:22:53] PID:3521 CPU:0.5% MEM:14.1% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:216.7MB PROC_MEM:5.5%
[2026-12-30 17:22:55] PID:3521 CPU:0.0% MEM:14.7% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:241.7MB PROC_MEM:6.2%
[2026-12-30 17:22:58] PID:3521 CPU:1.5% MEM:15.2% DISK_USED:42% PROC_CPU:2.0% PROC_RSS:266.7MB PROC_MEM:6.8%
[2026-12-30 17:23:00] PID:3521 CPU:1.0% MEM:15.3% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:266.7MB PROC_MEM:6.8%
```

| 칸 | 뜻 |
|---|---|
| `PROC_RSS` | `/proc/<PID>/status`의 `VmRSS`. 프로세스가 실제로 차지한 물리 메모리 |
| `PROC_MEM` | RSS / 전체 메모리 |
| `MEM` | VM 전체 메모리 사용률 |
| `PROC_CPU` | `/proc/<PID>/stat`의 utime+stime을 1초 간격으로 두 번 읽어 계산한 프로세스 CPU (코어 하나 기준) |

- RSS: 16.5MB → 266.7MB. 약 3초마다 +25MB로, 한 번도 줄지 않고 직선으로 증가한다.
- 같은 동안 PROC_CPU는 0~4%로 낮다. **메모리만** 계속 늘어난다.
- 앱이 출력한 Heap(25MB 단위)과 커널이 잰 RSS 증가 폭이 일치한다. 숫자를 출력만 한 것이 아니라 실제로 메모리를 차지했다.

![Before monitor.log 추출](../docs/screenshots/02-2-before-monitor-log.png)

### 2-3. 앱 로그 파일에 남은 종료 기록
`grep -E "MemoryGuard|Reached Limit|Cache Flushed" ~/agent-leak-app/logs/agent_app.log`

```text
2026-12-30 17:23:00,909 [CRITICAL] [MemoryGuard] Memory limit exceeded (275MB >= 256MB) / (Recommend Over 256MB)
2026-12-30 17:23:00,910 [CRITICAL] [MemoryGuard] Self-terminating process 3521 to prevent system instability.
2026-12-30 17:32:50,046 [WARNING] [MemoryWorker] Memory Usage Reached Limit (525MB). Starting cleanup...
2026-12-30 17:32:50,083 [INFO] [System] Memory Cache Flushed. Process Stabilized.
```
- 앞 2줄이 Before(256)의 종료 기록, 뒤 2줄이 아래 4절 After(512)의 회복 기록이다.
- `SELF-TERMINATED` 배너와 셸의 `Killed`는 화면에만 출력되고 파일에는 남지 않는다. 그래서 화면 캡처(2-1)와 파일 기록(2-3)을 함께 증거로 둔다.

![앱 로그 grep](../docs/screenshots/02-5-app-log-grep.png)

### 2-4. 시스템 도구 출력: ps, top (같은 조건의 재현 실행)
Before와 같은 명령(`MEMORY_LIMIT=256 timeout 120`)으로 한 번 더 실행했다. 2026-12-31 17:00:59에 시작했고 앱 자식 PID는 91443이다. 실행하는 동안 다른 창에서 아래 명령을 돌렸다.

```bash
sleep 5; ps -ef | grep '[a]gent-leak-app'; top -b -d 3 -n 11 -p $(pgrep -n agent-leak-app) | grep -E '^top -|agent-leak'
```
- `top -b -d 3 -n 11 -p <PID>`: 앱 자식 프로세스 하나를 3초 간격으로 11번 글자로 출력한다. 앱이 Heap을 늘리는 주기와 같은 3초 간격이다.

```text
heoney   91441  1280  0 17:00 pts/0    00:00:00 timeout 120 ./agent-leak-app-arm64
heoney   91442 91441  0 17:00 pts/0    00:00:00 ./agent-leak-app-arm64
heoney   91443 91442  1 17:00 pts/0    00:00:00 ./agent-leak-app-arm64
top - 17:01:14 up  6:43,  3 users,  load average: 0.04, 0.04, 0.00
  91443 heoney    30  10  153172 145040   8944 S   0.0   3.6   0:00.16 agent-leak-app-
top - 17:01:17 up  6:43,  4 users,  load average: 0.04, 0.04, 0.00
  91443 heoney    30  10  178776 170648   8944 S   1.0   4.3   0:00.19 agent-leak-app-
top - 17:01:20 up  6:43,  3 users,  load average: 0.04, 0.04, 0.00
  91443 heoney    30  10  204380 196256   8944 S   1.0   4.9   0:00.22 agent-leak-app-
top - 17:01:23 up  6:43,  3 users,  load average: 0.03, 0.04, 0.00
  91443 heoney    30  10  229984 221864   8944 S   0.7   5.5   0:00.24 agent-leak-app-
top - 17:01:26 up  6:43,  3 users,  load average: 0.03, 0.04, 0.00
  91443 heoney    30  10  255588 247472   8944 S   0.7   6.2   0:00.26 agent-leak-app-
top - 17:01:29 up  6:43,  3 users,  load average: 0.03, 0.04, 0.00
  91443 heoney    30  10  281192 273080   8944 S   1.7   6.8   0:00.31 agent-leak-app-
top - 17:01:32 up  6:43,  3 users,  load average: 0.03, 0.03, 0.00
top - 17:01:35 up  6:44,  3 users,  load average: 0.03, 0.03, 0.00
...
```
(`ps -ef` 결과 중 다른 창의 `watch` 줄은 생략했다.)

| 칸 | 뜻 |
|---|---|
| `PID 91443`, `PPID 91442` | `timeout`(91441) → 껍데기 부모(91442) → 앱 자식(91443) |
| `NI 10` | 앱이 시작할 때 스스로 우선순위를 낮춘 값(`nice=10`) |
| `VIRT` | 프로세스가 받은 가상 메모리 크기(KB) |
| `RES` | 실제로 차지한 물리 메모리(KB). monitor.sh의 PROC_RSS와 같은 값 |
| `%CPU` | 코어 하나 기준 CPU 사용률 |

- `RES`가 3초마다 정확히 25,608KB(= 25MB)씩 늘었다. 145,040KB에서 273,080KB까지 직선으로 증가했다. `VIRT`도 같은 폭으로 늘었다. 새로 받은 메모리를 바로 실제로 쓰고 있다는 뜻이다.
- 같은 동안 `%CPU`는 0~1.7%다. CPU가 아니라 메모리만 늘어난다.
- 17:01:32 회차부터 앱 줄이 사라진다. 앱 로그의 종료 시각과 일치한다.

```text
2026-12-31 17:01:32,002 [INFO] [MemoryWorker] Current Heap: 275MB
2026-12-31 17:01:32,003 [CRITICAL] [MemoryGuard] Memory limit exceeded (275MB >= 256MB) / (Recommend Over 256MB)
2026-12-31 17:01:32,003 [CRITICAL] [MemoryGuard] Self-terminating process 91443 to prevent system instability.

>>> [SYSTEM] SELF-TERMINATED (Memory Limit Exceeded) <<<

Killed
exit code: 137
```
- 시작부터 종료까지 약 33초, 275MB에서 MemoryGuard가 종료, exit 137이다. 2-1의 Before(PID 3521)와 똑같이 재현됐다.

![재현 실행 앱 화면](../docs/screenshots/02-6-repro-app.png)
![재현 실행 ps와 top](../docs/screenshots/02-6-repro-ps-top.png)

## 3. Root Cause Analysis

### 무엇이 일어났나
1. **메모리 누수:** MemoryWorker가 3초마다 25MB를 새로 잡고 놓지 않는다. 잡은 메모리를 해제하지 않으니 RSS가 직선으로 쌓인다. 누수의 전형적인 모양은 "계단처럼 오르기만 하고 내려오지 않는 그래프"이고, 2-2의 RSS가 정확히 이 모양이다.
2. **보호 정책에 의한 종료:** 275MB가 한도 256MB를 넘자 앱 안의 보호 장치 `MemoryGuard`가 `Self-terminating process 3521`을 남기고 자기 프로세스에 SIGKILL을 보냈다. 셸의 `Killed`와 exit 137(= 128 + 9)이 SIGKILL 종료임을 확인해 준다.

### 커널 OOM Killer가 아니라 앱의 MemoryGuard가 죽였다는 근거
| 근거 | 내용 |
|---|---|
| 로그 | 종료 직전 `[MemoryGuard] … Self-terminating process 3521`이 남아 있다 |
| VM 여유 메모리 | 종료 순간 VM 전체 MEM은 15.3%였다. 커널이 메모리 부족을 겪을 상황이 아니었다 |
| 종료 시점 | 앱이 설정한 한도(256MB)를 넘은 직후(275MB)에 정확히 종료됐다 |

### OS 원리
- **가상 메모리와 RSS:** 프로세스가 `malloc` 등으로 메모리를 요청하면 커널은 가상 주소를 내주고, 실제로 쓰는 페이지만 물리 메모리에 올린다. 물리 메모리에 올라간 양이 RSS(Resident Set Size)다. 누수는 "다시 쓰지 않을 메모리를 해제하지 않아 RSS가 계속 커지는 것"이다.
- **왜 한 프로세스를 죽이나:** 누수가 계속되면 결국 시스템 메모리가 바닥나고, 그때는 커널 OOM Killer가 점수(`oom_score`)가 높은 프로세스를 골라 강제로 죽인다. 이 경우 같은 서버의 다른 서비스가 대신 죽을 수도 있고, 그 전에 스왑으로 서버 전체가 느려진다. `MemoryGuard`는 그보다 먼저, 원인 프로세스 하나만 정해진 한도에서 끊어 다른 서비스를 지키는 장치다.
- **SIGKILL의 특성:** SIGKILL(9)은 프로세스가 붙잡거나 무시할 수 없는 신호라 즉시 끝난다. 대신 종료 처리 코드가 돌지 못해 정리(로그 마무리, 연결 종료)를 하지 못한다. 그래서 `SELF-TERMINATED` 배너 같은 마지막 출력은 파일에 남지 않았다.

## 4. Workaround & Verification

### 조치: `MEMORY_LIMIT`만 256 → 512로 상향
```bash
date; MEMORY_LIMIT=512 timeout 120 ./agent-leak-app-arm64; echo "exit code: $?"
```
- 바꾼 값은 하나뿐이다. 나머지(`CPU_MAX_OCCUPY=50`, `MULTI_THREAD_ENABLE=false`, `timeout 120`)는 Before와 같다.

### 결과 (PID 6465, 2026-12-30 17:31:45 시작)
- 시작 점검: `[ MEMORY ] Limit: 512MB [ OK ]`, `Scenario Selected: [Healthy System Monitoring]`
- RSS가 16.5MB에서 516.4MB까지 같은 속도로 늘어난 뒤, 한도 근처에서 앱이 캐시를 비우고 회복한다.

```text
2026-12-30 17:32:50,045 [INFO] [MemoryWorker] Current Heap: 525MB
2026-12-30 17:32:50,046 [WARNING] [MemoryWorker] Memory Usage Reached Limit (525MB). Starting cleanup...
2026-12-30 17:32:50,083 [INFO] [System] Memory Cache Flushed. Process Stabilized.

>>> [SYSTEM] MEMORY RECOVERED (Cache Cleared) <<<
...
2026-12-30 17:33:44,868 [INFO] [CpuWorker] Current Load: 10.55%
exit code: 124
```

monitor.log (PID 6465, 57줄 중 회복 구간)
```text
17:32:49] MEM:21.7% PROC_CPU:1.0% PROC_RSS:516.4MB PROC_MEM:13.2%
17:32:51] MEM:9.0%  PROC_CPU:0.0% PROC_RSS:16.5MB  PROC_MEM:0.4%
17:32:53] MEM:9.1%  PROC_CPU:0.0% PROC_RSS:16.5MB  PROC_MEM:0.4%
17:32:55] MEM:9.7%  PROC_CPU:4.0% PROC_RSS:41.2MB  PROC_MEM:1.1%
```
- RSS 516.4MB → 16.5MB로 떨어지고, VM 전체 MEM도 21.7% → 9.0%로 함께 떨어진다. 앱이 잡고 있던 메모리를 실제로 운영체제에 돌려줬다.
- exit 124는 `timeout`이 120초에 끝낸 것이다. 앱 스스로 죽지 않았다.

![After 시작 화면](../docs/screenshots/02-3-after-app-start.png)
![After 회복과 종료 코드](../docs/screenshots/02-3-after-app-recovered-exit.png)
![After monitor.log 회복 구간](../docs/screenshots/02-4-after-monitor-recovery.png)

### Before & After
| 항목 | Before | After |
|---|---|---|
| 바꾼 값 | `MEMORY_LIMIT=256` | `MEMORY_LIMIT=512` |
| PID | 3521 | 6465 |
| 시작 점검 | `WARNING: Recommend Over 256MB` | `OK`, `Healthy System Monitoring` |
| RSS 추이 | 16.5 → 266.7MB, 약 3초마다 +25MB | 16.5 → 516.4MB → **16.5MB 회복** → 441.4MB |
| VM 전체 MEM | 8.8 → 15.3% | 9.2 → 21.7% → 회복 후 9.0% |
| 한도 도달 시 | 275MB에서 `MemoryGuard` 강제 종료 | 525MB에서 `Starting cleanup` → `Cache Flushed` |
| 종료 코드 | 137 (SIGKILL) | 124 (timeout) |
| **생존 시간** | **약 33초** (17:22:28 → 17:23:00.910) | **120초 이상** (제한 시간까지) |

### 한계와 근본 해결 제안
- 한도를 올린 것은 **우회책**이다. After에서도 메모리는 같은 속도로 늘어난다. 512MB에서는 앱이 캐시를 비우는 동작이 있어 회복됐을 뿐, 늘어나는 원인 자체는 그대로다.
- 근본 해결은 코드에서 메모리를 놓아 주는 것이다.
  - 다 쓴 객체의 참조를 지워 가비지 컬렉터가 회수할 수 있게 한다.
  - 캐시에 최대 크기와 만료 정책(예: LRU, 오래 안 쓴 것부터 버리기)을 둬서 한도에 닿기 전에 스스로 줄어들게 한다.
- 운영 관점에서는 monitor.sh에 **RSS 증가 추세 경고**를 두면 장애 전에 알아챌 수 있다. 예: 최근 N번 측정에서 RSS가 계속 오르기만 하면 경고, 한도의 80%에 닿으면 경고.
