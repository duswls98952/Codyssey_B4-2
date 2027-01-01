# 평가 증빙 모음

평가 항목 순서대로 증빙 캡처를 모았다. 번호는 `항목-문항` 순서다(예: 1-3은 항목 1의 세 번째 문항). 캡처마다 아래에 무엇을 보여 주는지 짧게 적었다. 자세한 분석은 각 보고서를 본다.

관제 수치가 나오는 문항에는 **관련 코드** 줄을 달았다. 링크를 누르면 [monitor.sh](../monitor.sh)의 해당 줄로 이동한다.

| 보고서 | 파일 |
|---|---|
| OOM Crash | [issues/01-oom-crash.md](../issues/01-oom-crash.md) |
| CPU Latency | [issues/02-cpu-latency.md](../issues/02-cpu-latency.md) |
| Deadlock | [issues/03-deadlock.md](../issues/03-deadlock.md) |

---

## 1-1

![OOM Before monitor.log](screenshots/02-2-before-monitor-log.png)

`grep "PID:3521 " monitor.log`의 결과다. 앱 프로세스의 RSS가 16.5MB에서 266.7MB까지 약 3초마다 25MB씩 직선으로 늘었다. 같은 동안 PROC_CPU는 0~4%로, 메모리만 증가했다.

![OOM Before 앱 실행](screenshots/02-1-before-app.png)

Heap이 25MB에서 275MB까지 늘다가 17:23:00,909에 `[MemoryGuard] Memory limit exceeded (275MB >= 256MB)`, 17:23:00,910에 `Self-terminating process 3521`이 기록됐다. 이어서 `SELF-TERMINATED`, `Killed`, `exit code: 137`(SIGKILL)이 나왔다.

![OOM 앱 로그 grep](screenshots/02-5-app-log-grep.png)

앱 로그 파일에도 MemoryGuard 종료 두 줄(PID 3521)이 남아 있다.

![OOM 재현 실행 ps와 top](screenshots/02-6-repro-ps-top.png)

같은 조건으로 한 번 더 실행했다(PID 91443). `top -b -d 3 -p`로 3초마다 출력해 보니 RES가 145,040KB에서 273,080KB까지 3초마다 25MB씩 늘었다. 17:01:32 회차부터는 앱 줄이 사라졌다.

![OOM 재현 실행 앱 화면](screenshots/02-6-repro-app.png)

재현 실행도 17:01:32,003에 `Self-terminating process 91443`, `exit code: 137`로 같은 방식으로 끝났다.

**관련 코드**
- [monitor.sh:131-135](../monitor.sh#L131-L135): 포트를 연 자식 PID를 측정 대상으로 고른다(로그의 `PID:3521`).
- [monitor.sh:205-214](../monitor.sh#L205-L214): `/proc/<PID>/status`의 `VmRSS`를 읽어 PROC_RSS(MB)와 PROC_MEM(%)을 만든다.
- [monitor.sh:229-230](../monitor.sh#L229-L230): 시각, PID, 측정값을 monitor.log 한 줄로 쓴다.

---

## 1-2

![OOM After 시작](screenshots/02-3-after-app-start.png)

`MEMORY_LIMIT=512` 하나만 바꿔 실행했다. 시작 점검이 `[ MEMORY ] Limit: 512MB [ OK ]`이고, 정상 시나리오가 선택됐다.

![OOM After 회복과 종료 코드](screenshots/02-3-after-app-recovered-exit.png)

525MB에서 `Memory Usage Reached Limit … Starting cleanup` → `Memory Cache Flushed` → `MEMORY RECOVERED`로 회복했다. 마지막 줄은 `exit code: 124`로, 120초 제한까지 살아 있었다. Before는 약 33초 만에 종료됐다(1-1의 두 번째 캡처).

![OOM After monitor.log 회복 구간](screenshots/02-4-after-monitor-recovery.png)

PID 6465의 RSS가 516.4MB(17:32:49)에서 16.5MB(17:32:51)로 떨어진 뒤 다시 늘었다. VM 전체 MEM도 21.7%에서 9.0%로 함께 떨어졌다.

**관련 코드**
- [monitor.sh:205-214](../monitor.sh#L205-L214): 앱 프로세스의 RSS(PROC_RSS)
- [monitor.sh:175-176](../monitor.sh#L175-L176): VM 전체 MEM. `/proc/meminfo`의 (MemTotal − MemAvailable) ÷ MemTotal

---

## 1-3

![CPU Before 앱 실행](screenshots/03-2-before-app.png)

`CPU_MAX_OCCUPY=80`으로 실행했다. 시작 점검은 `WARNING: Recommend Under 50%`였다. CpuWorker Load가 5.00%에서 53.36%까지 오른 뒤 19:04:17,397에 `[CRITICAL] CPU Threshold Violated! (53.36%)`가 기록됐다. 이어서 `WATCHDOG: INITIATING EMERGENCY ABORT (SIGTERM)`, `Terminated`, `exit code: 143`(SIGTERM)이 나왔다.

![CPU 앱 로그 grep](screenshots/03-5-app-log-grep.png)

같은 설정(80)으로 세 번 실행했고, 세 번 모두 52~55%에서 `CPU Threshold Violated!`로 종료됐다. 매번 재현된다.

![CPU Before top](screenshots/03-2-before-top.png)

`top -p`로 앱 자식 PID 29982만 표시한 화면이다. NI 10은 앱이 스스로 우선순위를 낮춘 값이다. 커널 기준 %CPU는 0.0으로, 앱이 보고한 Load는 시뮬레이션 값이다.

![CPU Before monitor.log](screenshots/03-3-before-monitor-log.png)

PID 29982의 13줄이다. 프로세스 CPU(PROC_CPU 0~4%)와 VM 전체 CPU(0.5~3.5%)를 나눠 기록했다. 마지막 19:04:17 줄의 `N/A`는 측정 도중 Watchdog이 프로세스를 끝냈기 때문이다.

**관련 코드**
- [monitor.sh:165-173](../monitor.sh#L165-L173): VM 전체 CPU. `/proc/stat`을 1초 간격으로 두 번 읽은 차이
- [monitor.sh:194-203](../monitor.sh#L194-L203): 같은 1초 동안의 앱 프로세스 CPU(PROC_CPU). 측정 중 프로세스가 사라지면 `N/A`
- [monitor.sh:77-80](../monitor.sh#L77-L80): `N/A`일 때는 단위를 붙이지 않는다.

---

## 1-4

![CPU After 시작](screenshots/03-4-after-app-start.png)

`CPU_MAX_OCCUPY=50` 하나만 바꿔 실행했다. `[ CPU ] Limit: 50% [ OK ]`, `Scenario Selected: [Healthy System Monitoring]`이 나왔다.

![CPU After Peak](screenshots/03-4-after-app-peak.png)

Load가 50%에 닿자 `Peak reached (50.00%). Starting cooldown...`이 나오고 부하가 내려갔다. 기준선을 넘지 않았다.

![CPU After 종료 코드](screenshots/03-4-after-app-end.png)

Peak와 cooldown을 세 번 반복한 뒤 `exit code: 124`로 끝났다. 180초 제한까지 살아 있었다. Before는 약 27초 만에 종료됐다(1-3의 첫 캡처).

![CPU After monitor.log 요약](screenshots/03-5-after-monitor-summary.png)

After PID 31963의 기록 85줄(19:13:42~19:16:41)이다. PROC_CPU 최대 7.0%, VM 전체 CPU 최대 4.0%였다.

**관련 코드**
- [monitor.sh:194-203](../monitor.sh#L194-L203): PROC_CPU 계산
- [monitor.sh:165-173](../monitor.sh#L165-L173): VM 전체 CPU 계산

---

## 1-5

![Deadlock Before 앱 실행](screenshots/04-1-before-app.png)

`MULTI_THREAD_ENABLE=true`로 실행했다. Worker-Thread-1이 `Shared_Memory_A`를, Worker-Thread-2가 `Socket_Pool_B`를 쥔 뒤 19:38:51에 서로 상대 자원을 `WAITING … (Status: BLOCKED)`로 기다렸다. 그 뒤로 새 로그가 없었고, 120초 timeout에 `exit code: 124`로 끝났다.

![Deadlock PID·스레드·로그 정지](screenshots/04-1-before-threads-log.png)

로그가 멈춘 동안 확인한 결과다.
- `ps -ef`: 앱 자식 PID 42420이 살아 있다.
- `ps -L`: 스레드 3개가 모두 `futex_wait_queue_me`(락 대기) 상태다.
- `top -H`: 3개 모두 sleeping이고 %CPU 0.0이다.
- `tail -3`: 19:39:18, 19:39:29, 19:40:02 세 번 모두 마지막 줄이 같다.

![Deadlock monitor.log 정체](screenshots/04-2-before-monitor-log.png)

PID 42420을 56번 쟀는데, 값이 `PROC_CPU:0.0% PROC_RSS:16.5MB PROC_MEM:0.4%` 한 가지뿐이었다(`sort | uniq -c`). CPU와 메모리가 전혀 변하지 않았다.

**관련 코드**
- [monitor.sh:121-126](../monitor.sh#L121-L126): 앱 프로세스가 있는지 `pgrep -f`로 확인한다. 없으면 exit 1이라 로그 줄이 남지 않는다. 56줄이 남았다는 것은 그동안 PID가 살아 있었다는 뜻이다.
- [monitor.sh:194-214](../monitor.sh#L194-L214): 매번 같은 값이 찍힌 PROC_CPU, PROC_RSS, PROC_MEM을 계산하는 부분

---

## 1-6

![Deadlock After 시작](screenshots/04-3-after-app-start.png)

`MULTI_THREAD_ENABLE=false` 하나만 바꿔 실행했다. Scheduler가 Thread-A/B/C를 한 번에 하나씩(Preempted/Resumed) 돌려 19:49:50,187에 `All tasks completed.`까지 진행했다.

![Deadlock After 스레드·로그 진행](screenshots/04-3-after-threads-log.png)

워커 스레드는 `do_select`(잠깐 자고 깨어나는 대기)이고 TIME+가 늘었다. `tail -3`의 마지막 줄도 14초 사이에 바뀌었다.

![Deadlock After monitor.log](screenshots/04-4-after-monitor-log.png)

After PID 46414도 56번 쟀다. 값은 49가지였고(Before는 1가지), RSS가 16.5~516.4MB를 오갔다. 같은 로그 파일 안에서 Before는 `BLOCKED`로, After는 `All tasks completed`로 끝났다.

**관련 코드**
- [monitor.sh:194-214](../monitor.sh#L194-L214): Before와 같은 코드로 잰 값이다. 코드는 그대로이고 앱 설정만 바뀌었다.

![Deadlock After 종료 코드](screenshots/04-3-after-app-end.png)

로그가 120초 제한까지 계속 나왔고 `exit code: 124`로 끝났다.

---

## 1-7

보고서 3건은 모두 `## 1. Description` → `## 2. Evidence & Logs` → `## 3. Root Cause Analysis` → `## 4. Workaround & Verification` 순서다.

| 보고서 | 저장소 파일 | Issues 탭 |
|---|---|---|
| `[Bug] OOM Crash - …` | [01-oom-crash.md](../issues/01-oom-crash.md) | [#1](https://github.com/duswls98952/Codyssey_B4-2/issues/1) |
| `[Bug] CPU Latency - …` | [02-cpu-latency.md](../issues/02-cpu-latency.md) | [#2](https://github.com/duswls98952/Codyssey_B4-2/issues/2) |
| `[Bug] Deadlock - …` | [03-deadlock.md](../issues/03-deadlock.md) | [#3](https://github.com/duswls98952/Codyssey_B4-2/issues/3) |

---

## 1-8

| 장애 | PID | 핵심 로그와 타임스탬프 | 캡처 |
|---|---|---|---|
| OOM | 3521 | `17:23:00,909 [CRITICAL] [MemoryGuard] Memory limit exceeded (275MB >= 256MB)` | [02-1-before-app.png](screenshots/02-1-before-app.png), [02-2-before-monitor-log.png](screenshots/02-2-before-monitor-log.png) |
| CPU | 29982 | `19:04:17,397 [CRITICAL] [CpuWorker] CPU Threshold Violated! (53.36%)` | [03-2-before-app.png](screenshots/03-2-before-app.png), [03-3-before-monitor-log.png](screenshots/03-3-before-monitor-log.png) |
| Deadlock | 42420 | `19:38:51,800 [Worker-Thread-1] WAITING for [Socket_Pool_B]... (Status: BLOCKED)` | [04-1-before-app.png](screenshots/04-1-before-app.png), [04-1-before-threads-log.png](screenshots/04-1-before-threads-log.png) |

세 보고서 모두 같은 증거(PID, 타임스탬프, 로그 원문)를 본문에 발췌해 넣었다.

---

## 2-1

![monitor.sh 실행 결과](screenshots/01-monitor-run.png)

`~/agent-leak-app/monitor.sh`를 한 번 실행한 결과다.
- Health Check: 프로세스와 15034 포트를 확인한다.
- VM 전체: CPU, MEM, DISK를 잰다.
- `[PROCESS MONITORING]`: 앱 PID 하나의 CPU, RSS, 메모리 비율을 잰다.
- 마지막에 `monitor.log`에 한 줄을 남긴다.

두 번 실행하는 사이에 PROC RSS가 41.5MB에서 166.5MB로 늘었다.

![monitor.log 한 줄 형식](screenshots/01-monitor-log.png)

로그 한 줄의 형식은 `[시각] PID CPU MEM DISK_USED PROC_CPU PROC_RSS PROC_MEM`이다. PROC_RSS는 `/proc/<PID>/status`의 `VmRSS`다.

![awk로 필요한 칸만 추출](screenshots/02-2-before-monitor-awk.png)

`grep "PID:3521 " monitor.log`로 한 실행의 줄만 고르고, `awk '{print $2, $5, $8, $9}'`로 시각, VM MEM, PROC_RSS, PROC_MEM 칸만 뽑았다. 시간에 따른 메모리 증가가 한눈에 보인다.

![After 전체 추출](screenshots/02-4-after-monitor-log.png)

같은 방법(`awk '{print $2, $5, $7, $8, $9}'`)으로 After 전체를 뽑은 결과다. 늘다가 회복하고 다시 느는 패턴이 보인다. 이 캡처는 N/A 표시를 고치기 전의 것이라 마지막 줄이 `N/A%`, `N/AMB`로 찍혀 있다.

**관련 코드** (monitor.sh 실행 순서대로)

| 순서 | 코드 | 하는 일 |
|---|---|---|
| 1 | [monitor.sh:121-126](../monitor.sh#L121-L126) | `pgrep -f`로 앱 프로세스 확인 |
| 2 | [monitor.sh:128-143](../monitor.sh#L128-L143) | `ss -tlnpH`로 15034 LISTEN 확인, 포트를 연 자식 PID 선택 |
| 3 | [monitor.sh:165-187](../monitor.sh#L165-L187) | VM 전체 CPU(`/proc/stat`), MEM(`/proc/meminfo`), DISK(`df -P /`)와 임계값 경고 |
| 4 | [monitor.sh:205-214](../monitor.sh#L205-L214) | 메모리 증가 추적의 핵심. `/proc/<PID>/status`의 `VmRSS` → PROC_RSS, PROC_MEM |
| 5 | [monitor.sh:229-230](../monitor.sh#L229-L230) | 로그 한 줄 형식 만들기 |
| 6 | [monitor.sh:234-242](../monitor.sh#L234-L242) | `>>`로 monitor.log에 추가(flock 잠금) |
| 7 | [monitor.sh:82-98](../monitor.sh#L82-L98) | 10MB를 넘으면 monitor.log.1~.9로 교체 |

---

## 2-2

![top -p](screenshots/03-2-before-top.png)

`top -d 1 -p <PID>`로 본 화면이다.
- `-p`: 앱 자식 PID 하나만 표에 남긴다.
- `-d 1`: 1초마다 화면을 새로 그린다.
- `%CPU`는 코어 하나 기준이다(2코어면 최대 200%).
- `NI`는 nice 값, 위쪽 `%Cpu(s)`는 VM 전체 CPU다.

![monitor.log PROC_CPU와 CPU](screenshots/03-3-before-monitor-log.png)

monitor.sh는 같은 1초 동안 `/proc/stat`(VM 전체)과 `/proc/<PID>/stat`의 utime+stime(앱 프로세스)을 함께 읽는다. 그래서 `CPU`와 `PROC_CPU` 칸이 나뉜다. `ps`의 `%cpu`는 시작 후 평균값이라 순간 급상승이 묻히기 때문에, 측정 간격의 증가분으로 계산했다.

![최댓값 추출](screenshots/03-5-after-monitor-summary.png)

`awk '{print $7}' | sort -t: -k2 -n | tail -1`로 PROC_CPU 최댓값을 뽑았다.
- `-t:`: `:`을 기준으로 칸을 나눈다.
- `-k2 -n`: 둘째 칸을 숫자로 정렬한다.

`uniq -c`로는 로그에 든 실행(PID)별 줄 수를 셌다.

![top -H와 ps -L](screenshots/04-1-before-threads-log.png)

스레드 단위로 볼 때 쓴 명령이다.
- `top -H -b -n 1 -p <PID>`: `-H` 스레드별, `-b -n 1` 한 번만 글자로 출력.
- `ps -L -o pid,lwp,stat,pcpu,pmem,wchan:20,comm`: `-L` 스레드별, `wchan` 커널 안에서 기다리는 지점.

**관련 코드**
- [monitor.sh:100-103](../monitor.sh#L100-L103): `/proc/stat` 첫 줄에서 VM 전체 누적 CPU 시간과 idle 시간을 읽는다.
- [monitor.sh:105-112](../monitor.sh#L105-L112): `/proc/<PID>/stat`의 utime+stime을 읽는다. 프로그램 이름의 괄호 안 공백을 피하려고 마지막 `)` 뒤부터 칸을 센다.
- [monitor.sh:194-203](../monitor.sh#L194-L203): 1초 동안 늘어난 틱 ÷ 전체 틱 × 코어 수 × 100. top의 `%CPU`와 같은 "코어 하나 기준"이다.

---

## 2-3

![진단 순서](screenshots/04-1-before-threads-log.png)

판단한 순서는 다음과 같다.
1. `tail -3`을 여러 번: 로그가 멈췄는지 확인한다. 44초 동안 마지막 줄이 같았다.
2. `ps -ef`: 프로세스가 살아 있는지 확인한다. PID 42420이 있었다. 죽은 것이 아니라 멈춘 것이다.
3. `top -H`: 일하고 있는지 확인한다. 모든 스레드가 sleeping, %CPU 0이었다.
4. `ps -L`의 `wchan`: 무엇을 기다리는지 확인한다. 모든 스레드가 futex(락) 대기였다.
5. 마지막 로그: 누가 누구를 기다리는지 확인한다(3-4).

![monitor.log로 정체 확인](screenshots/04-2-before-monitor-log.png)

monitor.log로 전 구간의 정체를 확인했다. 56번 측정값이 1가지뿐이었다.

**관련 코드**
- [monitor.sh:194-214](../monitor.sh#L194-L214): 정체를 확인한 PROC_CPU, PROC_RSS, PROC_MEM 값을 만드는 부분

---

## 3-1

![MemoryGuard 종료 로그](screenshots/02-1-before-app.png)

`Self-terminating process 3521 to prevent system instability.` — 누수가 계속되면 서버 전체 메모리가 바닥난다. 그러면 커널 OOM Killer가 다른 서비스를 죽이거나 스왑으로 서버 전체가 느려질 수 있다. MemoryGuard는 그 전에 원인 프로세스 하나만 정해진 한도에서 끊는다.

![종료 순간 VM 메모리](screenshots/02-2-before-monitor-log.png)

종료 직전 VM 전체 MEM은 15.3%로 여유가 있었다. 커널이 아니라 앱의 보호 정책이 한도(256MB)에서 끊었다는 근거다.

**관련 코드**
- [monitor.sh:175-176](../monitor.sh#L175-L176): VM 전체 MEM(15.3%)
- [monitor.sh:205-214](../monitor.sh#L205-L214): 앱 프로세스 RSS(266.7MB)

---

## 3-2

![Watchdog SIGTERM](screenshots/03-2-before-app.png)

CPU는 여러 프로세스가 번갈아 나눠 쓰는 자원이다. 한 프로세스가 계속 계산하면 다른 프로세스가 실행 대기열에서 오래 기다려 응답이 늦어진다(Latency). 앱은 먼저 `nice=10`으로 우선순위를 낮춘다. 그래도 기준선을 넘자 Watchdog이 SIGTERM으로 원인 프로세스 하나를 끝내 다른 서비스의 응답 시간을 지켰다.

---

## 3-3

![상호 배제와 순환 대기](screenshots/04-1-before-app.png)

- **상호 배제:** `CAUTION: Strict resource locking is enabled.` 자원마다 락이 있어서 한 번에 한 스레드만 쓴다.
- **순환 대기:** Thread-1은 A를 쥔 채 B를, Thread-2는 B를 쥔 채 A를 기다린다(`LOCK ACQUIRED … (Holding...)` 뒤 `WAITING for …`).

점유 대기와 비선점까지 네 조건이 모두 성립해서 둘 다 진행하지 못한다.

---

## 3-4

![LOCK ACQUIRED와 WAITING만 추출](screenshots/04-2-before-monitor-log.png)

`grep -E "LOCK ACQUIRED|WAITING" agent_app.log`로 락을 쥔 줄과 기다린 줄만 뽑았다.
1. 쥔 것: Thread-1 → `Shared_Memory_A`, Thread-2 → `Socket_Pool_B`
2. 기다린 것: Thread-1 → `Socket_Pool_B`, Thread-2 → `Shared_Memory_A`
3. 기다리는 자원을 쥔 쪽이 상대 스레드이므로 Thread-1 → Thread-2 → Thread-1로 원이 닫힌다.

---

## 4-1 ~ 4-5

의견과 개선안을 묻는 문항이라 캡처 대신 보고서의 관련 절을 근거로 쓴다.

| 번호 | 근거 |
|---|---|
| 4-1 | [01-oom-crash.md](../issues/01-oom-crash.md) 4절 "한계와 근본 해결 제안"의 RSS 증가 추세 경고. 고칠 자리는 RSS를 재는 [monitor.sh:205-214](../monitor.sh#L205-L214)와 경고를 내는 [monitor.sh:185-187](../monitor.sh#L185-L187)이다 |
| 4-2 | 세 보고서의 3절 비교. Deadlock은 보호 장치에 걸리지 않고 살아 있는 채 멈춘다([03-deadlock.md](../issues/03-deadlock.md) 3절 "왜 보호 장치가 못 잡나") |
| 4-3 | OOM은 메모리 수치가 계속 변하고, Deadlock은 수치가 정지한다. 1-1과 1-5의 monitor.log 패턴 차이로 구분한다 |
| 4-4 | 세 보고서 4절의 코드 수준 개선: 메모리 해제·캐시 상한 / 작업 분할·cgroup CPUQuota / 락 순서 통일·시간 제한 락 |
| 4-5 | 진행하며 바꾼 점: PyInstaller 자식 PID를 측정 대상으로 고정, `Ctrl+C` 대신 `timeout` 사용, 앱이 보고한 값과 커널 측정값 구분 |
