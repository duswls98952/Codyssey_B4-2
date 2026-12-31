# [Bug] Deadlock - MULTI_THREAD_ENABLE=true에서 두 워커 스레드가 서로의 락을 기다려 프로세스가 살아 있는 채로 멈춤

## 1. Description

### 환경
| 항목 | 값 |
|---|---|
| 서버 | UTM VM, Ubuntu 22.04 ARM64, 2 vCPU, 메모리 약 3.9GB |
| 대상 | `agent-leak-app-arm64` (PyInstaller 바이너리, 일반 사용자 `heoney` uid 1000으로 실행) |
| 포트 | `0.0.0.0:15034` |
| 공통 환경변수 | `AGENT_HOME=/home/heoney/agent-leak-app`, `AGENT_PORT=15034`, `AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files`, `AGENT_KEY_PATH=$AGENT_HOME/api_keys`, `AGENT_LOG_DIR=$AGENT_HOME/logs` |
| 관제 | `watch -n 1 ~/agent-leak-app/monitor.sh` (약 2초마다 `logs/monitor.log`에 한 줄 기록), `ps`, `top -H` |

> PyInstaller 바이너리는 껍데기 부모와 실제 앱 자식 두 프로세스로 뜬다. 아래 PID는 모두 포트 15034를 연 **실제 앱 자식** 프로세스다.

### 발생 조건
- `MULTI_THREAD_ENABLE=true` (나머지 `MEMORY_LIMIT=512`, `CPU_MAX_OCCUPY=50`)
- 앱 시작 점검에서 이미 경고가 나온다: `[ THREAD ] Concurrency: True [ WARNING ]`, `>>> SYSTEM WARNING: POTENTIAL DEADLOCK IN CONCURRENT MODE.`

### 현상
- 시작 약 9초 뒤 두 워커 스레드가 `WAITING … (Status: BLOCKED)`를 남긴 다음, 로그가 한 줄도 늘지 않는다.
- 프로세스(PID)는 계속 살아 있다. 하지만 CPU 0%, 메모리 16.5MB에서 전혀 변하지 않는다.
- 앞의 두 장애(OOM, CPU)와 달리 **앱이 스스로 꺼지지 않는다.** 120초 제한(`timeout`)이 끝낼 때까지 약 111초 동안 멈춘 채로 있었다.

### 재현 경로
```bash
cd ~/agent-leak-app
# 창 2: 관제
watch -n 1 ~/agent-leak-app/monitor.sh
# 창 1: 앱 실행 (120초 뒤 SIGTERM, 그래도 살아 있으면 10초 뒤 SIGKILL)
date; MEMORY_LIMIT=512 CPU_MAX_OCCUPY=50 MULTI_THREAD_ENABLE=true timeout -k 10 120 ./agent-leak-app-arm64; echo "exit code: $?"
# 창 3: 창 1의 로그가 10초 넘게 멈추면 아래 2-2 ~ 2-4의 명령 실행
```

## 2. Evidence & Logs

### 진단 순서 (살아 있지만 멈춘 상태를 확인한 흐름)
| 순서 | 질문 | 도구 | 판단 |
|---|---|---|---|
| ① | 로그가 정말 멈췄나? | `date; tail -3 agent_app.log` 여러 번 | 시각은 흐르는데 마지막 줄이 같으면 정지 |
| ② | 프로세스는 살아 있나? | `ps -ef` | PID가 있으면 "죽은 것"이 아니라 "멈춘 것" |
| ③ | 일은 하고 있나? | `top -H`, monitor.log | 모든 스레드 CPU 0%, 메모리 변화 없음 → 아무도 일하지 않음 |
| ④ | 스레드는 무엇을 기다리나? | `ps -L -o …,wchan` | 모든 스레드가 커널 `futex` 대기 → 락이 풀리기를 기다림 |
| ⑤ | 누가 누구를 기다리나? | 마지막 로그 (`grep -E "LOCK ACQUIRED|WAITING"`) | A→B, B→A 순환 대기 |

### 2-1. 앱 실행 로그 (PID 42420, 2026-12-30 19:38:42 시작)
```text
Wed Dec 30 07:38:42 PM KST 2026
...
   ... MEMORY_LIMIT=512MB, CPU_MAX_OCCUPY=50%, MULTI_THREAD_ENABLE=True
...
 [ THREAD ] Concurrency: True           [ WARNING ]
--------------------------------------------------
 >>> SYSTEM WARNING: POTENTIAL DEADLOCK IN CONCURRENT MODE.
==================================================

2026-12-30 19:38:44,749 [WARNING] [AgentWorker] Initializing concurrent transaction processors...
2026-12-30 19:38:44,750 [WARNING] [System] CAUTION: Strict resource locking is enabled.
2026-12-30 19:38:49,778 [INFO] [Worker-Thread-1] Process Started. Attempting to lock [Shared_Memory_A]...
2026-12-30 19:38:49,779 [INFO] [AgentWorker][Worker-Thread-2] Process Started. Attempting to lock [Socket_Pool_B]...
2026-12-30 19:38:49,779 [INFO] [AgentWorker][Worker-Thread-1] LOCK ACQUIRED: [Shared_Memory_A]. (Holding...)
2026-12-30 19:38:49,782 [INFO] [AgentWorker] Waiting for worker threads to complete transactions...
2026-12-30 19:38:49,785 [INFO] [AgentWorker][Worker-Thread-2] LOCK ACQUIRED: [Socket_Pool_B]. (Holding...)
2026-12-30 19:38:49,787 [INFO] [AgentWorker][Worker-Thread-2] Establishing network connections in Pool B...
2026-12-30 19:38:49,785 [INFO] [AgentWorker][Worker-Thread-1] Processing critical data in Memory A...
2026-12-30 19:38:51,799 [INFO] [AgentWorker][Worker-Thread-1] Need resource [Socket_Pool_B] to finish job.
2026-12-30 19:38:51,800 [INFO] [AgentWorker][Worker-Thread-2] Need resource [Shared_Memory_A] to write logs.
2026-12-30 19:38:51,801 [INFO] [AgentWorker][Worker-Thread-2] WAITING for [Shared_Memory_A]... (Status: BLOCKED)
2026-12-30 19:38:51,800 [INFO] [AgentWorker][Worker-Thread-1] WAITING for [Socket_Pool_B]... (Status: BLOCKED)
exit code: 124
```
- 19:38:51 이후 `exit code`(120초 timeout)까지 새 로그가 없다.
- exit 124는 `timeout`의 SIGTERM으로 정리됐다는 뜻이다. `-k 10`의 SIGKILL까지는 가지 않았다.

![Before 앱 실행 화면](../docs/screenshots/04-1-before-app.png)

### 2-2. PID 존재와 스레드 상태 (19:38~19:39, 로그 정지 중)
`ps -ef | grep [a]gent-leak-app` (watch·grep 자신의 줄은 생략)
```text
heoney   42402  1280  0 19:38 pts/0    00:00:00 timeout -k 10 120 ./agent-leak-app-arm64
heoney   42403 42402  0 19:38 pts/0    00:00:00 ./agent-leak-app-arm64
heoney   42420 42403  0 19:38 pts/0    00:00:00 ./agent-leak-app-arm64
```
- `timeout`(42402) → 껍데기 부모(42403) → **앱 자식(42420)**이 PPID로 이어져 있고, 모두 살아 있다.

`ps -L -o pid,lwp,stat,pcpu,pmem,wchan:20,comm -p 42420`
```text
  PID   LWP STAT %CPU %MEM WCHAN                COMMAND
42420 42420 SNl+  0.1  0.4 futex_wait_queue_me  agent-leak-app-
42420 42606 SNl+  0.0  0.4 futex_wait_queue_me  agent-leak-app-
42420 42607 SNl+  0.0  0.4 futex_wait_queue_me  agent-leak-app-
```
| 칸 | 뜻 |
|---|---|
| `LWP` | 스레드 번호. 42420은 메인 스레드, 42606과 42607은 워커 스레드 |
| `STAT SNl+` | `S` 잠든 채 대기, `N` 낮은 우선순위(nice), `l` 멀티스레드 프로세스, `+` 포그라운드 |
| `WCHAN` | 스레드가 커널 안에서 기다리는 지점. `futex_wait_queue_me`는 futex(리눅스가 락을 구현하는 장치)의 대기열, 즉 **락이 풀리기를 기다리는 중** |

`top -H -b -n 1 -p 42420` (19:39:10)
```text
Threads:   3 total,   0 running,   3 sleeping,   0 stopped,   0 zombie
%Cpu(s):  0.0 us,  0.0 sy,  0.0 ni,100.0 id,  0.0 wa,  0.0 hi,  0.0 si,  0.0 st

  PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
42420 heoney    30  10  172736  16848   8760 S   0.0   0.4   0:00.03 agent-leak-app-
42606 heoney    30  10  172736  16848   8760 S   0.0   0.4   0:00.00 agent-leak-app-
42607 heoney    30  10  172736  16848   8760 S   0.0   0.4   0:00.00 agent-leak-app-
```
- 세 스레드 모두 잠든 상태(`S`)이고 %CPU 0.0이다. 워커 두 개의 누적 CPU 시간(TIME+)은 0:00.00이다.

### 2-3. 로그 정지 확인 (44초 동안 마지막 줄 동일)
```text
$ date; tail -3 ~/agent-leak-app/logs/agent_app.log
Wed Dec 30 07:39:18 PM KST 2026
2026-12-30 19:38:51,800 [INFO] [AgentWorker][Worker-Thread-2] Need resource [Shared_Memory_A] to write logs.
2026-12-30 19:38:51,801 [INFO] [AgentWorker][Worker-Thread-2] WAITING for [Shared_Memory_A]... (Status: BLOCKED)
2026-12-30 19:38:51,800 [INFO] [AgentWorker][Worker-Thread-1] WAITING for [Socket_Pool_B]... (Status: BLOCKED)
$ date; tail -3 ~/agent-leak-app/logs/agent_app.log
Wed Dec 30 07:39:29 PM KST 2026
(위와 같은 3줄)
$ date; tail -3 ~/agent-leak-app/logs/agent_app.log
Wed Dec 30 07:40:02 PM KST 2026
(위와 같은 3줄)
```
- 파일에서 `,801` 줄이 `,800` 줄보다 먼저 적혀 있다. 두 스레드가 거의 동시에 로그를 쓴 흔적으로, 실제로 동시에 실행됐음을 보여 준다.

![PID·스레드·로그 정지 확인](../docs/screenshots/04-1-before-threads-log.png)

### 2-4. monitor.sh 기록: 56번 잰 값이 모두 같음
```text
$ grep -c "PID:42420 " monitor.log
56
$ grep "PID:42420 " monitor.log | head -2
[2026-12-30 19:38:44] PID:42420 CPU:0.5% MEM:10.3% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:38:46] PID:42420 CPU:1.0% MEM:10.3% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
$ grep "PID:42420 " monitor.log | tail -2
[2026-12-30 19:40:40] PID:42420 CPU:0.5% MEM:10.4% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
[2026-12-30 19:40:42] PID:42420 CPU:0.5% MEM:10.3% DISK_USED:42% PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
$ grep "PID:42420 " monitor.log | awk '{print $7, $8, $9}' | sort | uniq -c
     56 PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%
```
- 19:38:44부터 19:40:42까지 약 2초마다 56번 쟀고, 프로세스 값(CPU, RSS, 메모리 비율)이 **56번 모두 같았다.** 살아 있는 프로그램이라면 값이 조금이라도 변하는 것이 정상이다.

### 2-5. 마지막 로그로 본 순환 대기 (로그 파일)
```text
$ grep -E "LOCK ACQUIRED|WAITING" agent_app.log
2026-12-30 19:38:49,779 [INFO] [AgentWorker][Worker-Thread-1] LOCK ACQUIRED: [Shared_Memory_A]. (Holding...)
2026-12-30 19:38:49,785 [INFO] [AgentWorker][Worker-Thread-2] LOCK ACQUIRED: [Socket_Pool_B]. (Holding...)
2026-12-30 19:38:51,801 [INFO] [AgentWorker][Worker-Thread-2] WAITING for [Shared_Memory_A]... (Status: BLOCKED)
2026-12-30 19:38:51,800 [INFO] [AgentWorker][Worker-Thread-1] WAITING for [Socket_Pool_B]... (Status: BLOCKED)
```

![monitor.log 정체와 순환 대기 로그](../docs/screenshots/04-2-before-monitor-log.png)

## 3. Root Cause Analysis

### 로그에서 순환 관계를 찾은 과정
1. `LOCK ACQUIRED` 줄로 **누가 무엇을 쥐었는지** 정리한다: Thread-1은 `Shared_Memory_A`, Thread-2는 `Socket_Pool_B`.
2. `WAITING` 줄로 **누가 무엇을 기다리는지** 정리한다: Thread-1은 `Socket_Pool_B`, Thread-2는 `Shared_Memory_A`.
3. 둘을 이어 그린다. 기다리는 자원을 쥔 쪽이 바로 상대 스레드다.

```text
   Worker-Thread-1 ──(쥠)──► Shared_Memory_A
         ▲                          │
   (Socket_Pool_B를 기다림)     (Thread-2가 기다림)
         │                          ▼
   Socket_Pool_B ◄──(쥠)── Worker-Thread-2

   Thread-1 → Thread-2 → Thread-1 : 원이 닫힘 = 순환 대기
```
- 두 스레드 모두 자기 락을 쥔 채 상대가 놓기를 기다린다. 아무도 먼저 놓지 않으므로 영원히 진행되지 않는다.
- 메인 스레드는 `Waiting for worker threads to complete transactions...` 뒤 두 워커가 끝나기를 기다리므로 함께 멈춘다.

### 교착상태 4대 조건
교착상태는 아래 네 조건이 **모두** 성립할 때 생긴다. 하나라도 깨면 생기지 않는다.

| 조건 | 뜻 | 이번 로그의 근거 |
|---|---|---|
| 상호 배제 | 한 자원은 한 번에 한 스레드만 쓴다 | `CAUTION: Strict resource locking is enabled.` |
| 점유 대기 | 하나를 쥔 채 다른 것을 기다린다 | `LOCK ACQUIRED … (Holding...)` 뒤 `WAITING for …` |
| 비선점 | 남이 쥔 락을 빼앗을 수 없다 | `Status: BLOCKED` 뒤 아무도 진행하지 못함 |
| 순환 대기 | 기다림이 원을 이룬다 | Thread-1 → B(Thread-2 보유), Thread-2 → A(Thread-1 보유) |

식사하는 철학자 문제와 같은 구조다. 철학자 둘이 각자 왼쪽 젓가락을 먼저 들고 오른쪽 젓가락을 기다리면, 둘 다 영원히 먹지 못한다.

### OS 원리
- **futex 대기는 CPU를 쓰지 않는다:** 락을 얻지 못한 스레드는 커널의 futex 대기열에 들어가 잠든다(`S` 상태). 스케줄러는 잠든 스레드에 CPU를 주지 않는다. 그래서 Deadlock은 CPU 0%, 메모리 변화 없음, 로그 정지로 나타난다. 계산을 반복하며 CPU를 태우는 무한 루프와 구별되는 점이다.
- **판단 기준:** futex 대기 자체는 정상 프로그램에도 흔하다(아래 After의 메인 스레드도 futex 대기). 그래서 futex 하나로 단정하지 않는다. 이번에는 네 가지가 **함께** 성립해서 Deadlock으로 판단했다.
  1. 모든 스레드가 락을 기다림
  2. 로그 정지
  3. 수치 정체
  4. 마지막 로그의 순환 관계
- **왜 보호 장치가 못 잡나:** OOM과 CPU 장애는 "값이 한도를 넘는" 사건이라 MemoryGuard와 Watchdog이 잡았다. Deadlock은 아무 값도 변하지 않는 상태라 한도 감시로는 잡히지 않는다. 그래서 프로세스가 꺼지지 않고, 겉으로는 "살아 있는데 응답이 없는" 상태로 남는다.

## 4. Workaround & Verification

### 조치: `MULTI_THREAD_ENABLE`만 true → false
```bash
date; MEMORY_LIMIT=512 CPU_MAX_OCCUPY=50 MULTI_THREAD_ENABLE=false timeout -k 10 120 ./agent-leak-app-arm64; echo "exit code: $?"
```
- 바꾼 값은 하나뿐이다. 나머지와 `timeout -k 10 120`은 Before와 같다.

### 결과 (PID 46414, 2026-12-30 19:49:46 시작)
```text
 [ THREAD ] Concurrency: False          [ OK ]
--------------------------------------------------
 >>> SYSTEM STATUS: STABLE. STARTING WORKLOAD MONITORING...
==================================================

2026-12-30 19:49:49,066 [INFO] >>> Scenario Selected: [Healthy System Monitoring]
...
2026-12-30 19:49:49,069 [INFO] [Scheduler] Starting task execution...
2026-12-30 19:49:49,070 [INFO] [Thread-A] Task Started. Calculating... (20%)
2026-12-30 19:49:49,176 [INFO] [Thread-A] Preempted. Progress saved at (40%)
2026-12-30 19:49:49,230 [INFO] [Thread-B] Task Started. Calculating... (20%)
2026-12-30 19:49:49,340 [INFO] [Thread-B] Preempted. Progress saved at (40%)
2026-12-30 19:49:49,392 [INFO] [Thread-C] Task Started. Calculating... (20%)
2026-12-30 19:49:49,503 [INFO] [Thread-C] Preempted. Progress saved at (40%)
2026-12-30 19:49:49,555 [INFO] [Thread-A] Resumed. Calculating... (60%)
...
2026-12-30 19:49:50,026 [INFO] [Thread-A] Resumed. Calculating... (100%)
2026-12-30 19:49:50,079 [INFO] [Thread-B] Resumed. Calculating... (100%)
2026-12-30 19:49:50,131 [INFO] [Thread-C] Resumed. Calculating... (100%)
2026-12-30 19:49:50,187 [INFO] [Scheduler] All tasks completed.
...
2026-12-30 19:51:45,837 [INFO] [CpuWorker] Current Load: 25.78%
exit code: 124
```
- Scheduler가 작업을 **한 번에 하나씩** 번갈아 돌렸다. 로그의 시각이 서로 겹치지 않는다. 동시에 락을 쥐는 스레드가 둘이 될 수 없으니 순환 대기가 생기지 않는다.
- Before에서 `WAITING … (BLOCKED)`로 멈췄던 자리에 `All tasks completed.`(시작 약 1.1초 뒤)가 나왔다. 이후에도 메모리와 CPU 작업의 로그가 120초 제한까지 계속 나왔다.

![After 시작부터 All tasks completed까지](../docs/screenshots/04-3-after-app-start.png)
![After 종료 코드](../docs/screenshots/04-3-after-app-end.png)

같은 확인을 After 실행 중(19:50)에도 했다.
```text
$ ps -L -o pid,lwp,stat,pcpu,pmem,wchan:20,comm -p 46414
  PID   LWP STAT %CPU %MEM WCHAN                COMMAND
46414 46414 SNl+  0.2  2.9 futex_wait_queue_me  agent-leak-app-
46414 46512 SNl+  0.5  2.9 do_select            agent-leak-app-
46414 46513 SNl+  0.4  2.9 do_select            agent-leak-app-

$ top -H -b -n 1 -p 46414        (19:50:06, 표 부분)
  PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
46414 heoney    30  10  327384 170496   8768 S   0.0   4.3   0:00.04 agent-leak-app-
46512 heoney    30  10  327384 170496   8768 S   0.0   4.3   0:00.16 agent-leak-app-
46513 heoney    30  10  327384 170496   8768 S   0.0   4.3   0:00.10 agent-leak-app-

$ date; tail -3 ~/agent-leak-app/logs/agent_app.log
Wed Dec 30 07:50:11 PM KST 2026
... 19:50:08,964 [INFO] [CpuWorker] Current Load: 34.83%
$ date; tail -3 ~/agent-leak-app/logs/agent_app.log
Wed Dec 30 07:50:25 PM KST 2026
... 19:50:24,581 [INFO] [CpuWorker] Current Load: 38.73%
```
- 워커 스레드의 WCHAN이 `do_select`다. 정해진 시간만 잠깐 잤다가 깨어나 일하는 대기다. 누적 CPU 시간(TIME+)도 0:00.16, 0:00.10으로 늘었다.
- 메인 스레드는 After에도 futex 대기다. 워커를 기다리는 정상 동작이다. futex 하나만으로 Deadlock을 판단하면 안 되는 이유다.
- `tail -3`의 마지막 줄이 14초 사이에 19:50:08에서 19:50:24로 바뀌었다. 로그가 계속 늘고 있다.

![After 스레드와 로그 진행](../docs/screenshots/04-3-after-threads-log.png)

monitor.log (PID 46414)
```text
$ grep -c "PID:46414 " monitor.log
56
$ grep "PID:46414 " monitor.log | awk '{print $7, $8, $9}' | sort -u | wc -l
49
$ grep "PID:46414 " monitor.log | awk '{print $8}' | sort -t: -k2 -n | sed -n '1p;$p'
PROC_RSS:16.5MB
PROC_RSS:516.4MB
$ grep -E "WAITING|All tasks completed" agent_app.log
2026-12-30 19:38:51,801 [INFO] [AgentWorker][Worker-Thread-2] WAITING for [Shared_Memory_A]... (Status: BLOCKED)
2026-12-30 19:38:51,800 [INFO] [AgentWorker][Worker-Thread-1] WAITING for [Socket_Pool_B]... (Status: BLOCKED)
2026-12-30 19:49:50,187 [INFO] [Scheduler] All tasks completed.
```
- 같은 56번 측정에서 서로 다른 값이 49가지였다(Before는 1가지). RSS는 16.5MB에서 516.4MB 사이를 오갔다.
- 같은 로그 파일 안에서 Before는 `BLOCKED`로, After는 `All tasks completed`로 끝났다.

![After monitor.log 요약](../docs/screenshots/04-4-after-monitor-log.png)

### Before & After
| 항목 | Before | After |
|---|---|---|
| 바꾼 값 | `MULTI_THREAD_ENABLE=true` | `MULTI_THREAD_ENABLE=false` |
| PID | 42420 | 46414 |
| 시작 점검 | `THREAD … [ WARNING ]`, `POTENTIAL DEADLOCK IN CONCURRENT MODE` | `THREAD … [ OK ]`, `Healthy System Monitoring` |
| 작업 결말 | 19:38:51 `WAITING … (BLOCKED)` 2줄 뒤 정지 | 19:49:50 `All tasks completed.` 뒤 계속 진행 |
| 워커 스레드 WCHAN | `futex_wait_queue_me` (락 대기) | `do_select` (잠깐 자고 깨어남) |
| 워커 TIME+ | 0:00.00 · 0:00.00 | 0:00.16 · 0:00.10 |
| 로그 (`tail -3` 반복) | 44초 동안 마지막 줄 동일 | 14초 사이 마지막 줄이 바뀜 |
| monitor.log 56줄의 값 | **1가지** (CPU 0.0%, RSS 16.5MB) | **49가지** (RSS 16.5 ~ 516.4MB) |
| 종료 코드 | 124 (timeout. 약 111초 동안 멈춘 채 생존) | 124 (timeout. 120초 동안 계속 진행) |
| 결론 | **재현**: PID는 살아 있으나 CPU·메모리·로그 정지 | **회피**: 같은 조건에서 작업 완료 |

### 한계와 근본 해결 제안
- `false`는 동시 실행을 끄는 **우회책**이다. 작업을 하나씩 처리하므로 처리량이 줄어든다.
- 코드 수준의 근본 해결
  - **락 순서 통일:** 모든 스레드가 항상 같은 순서(예: `Shared_Memory_A` → `Socket_Pool_B`)로 락을 잡게 한다. 순환 대기 조건이 깨진다.
  - **시간 제한 있는 락:** `acquire(timeout=…)`처럼 정해진 시간 안에 못 얻으면 쥔 락을 놓고 다시 시도하게 한다. 점유 대기 조건이 깨진다.
  - **필요한 자원을 한 번에 얻기:** 두 자원을 묶는 상위 락 하나로 보호해서, 하나만 쥔 채 기다리는 상황을 없앤다.
- 운영 수준의 탐지
  - Deadlock은 한도 감시에 걸리지 않는다. 그래서 "로그나 처리 건수가 N초 동안 늘지 않으면 경고"하는 **진행 감시**(heartbeat)가 필요하다.
  - 이번 진단에 쓴 값 정체(monitor.log 값 1가지)와 로그 정지(`tail` 반복)를 monitor.sh에 넣으면 자동 탐지에 쓸 수 있다.
