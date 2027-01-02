# Data EBS 백업·복구 전략

이 문서는 Data EBS의 SQLite 데이터를 무엇으로 백업하고, 장애가 나면 어떤 규칙으로 복구하는지 기록한다. 결정 과정과 근거는 [Issue #98](https://github.com/J4EU/Store-Expiration-Tracker/issues/98)과 [Issue #130](https://github.com/J4EU/Store-Expiration-Tracker/issues/130)의 코멘트에 있다. 복원 명령은 [Data EBS 스냅샷 복원](operations/data-ebs-snapshot-restore.md)을 따른다.

## 범위

대상은 Data EBS에 있는 SQLite DB다. 백업 수단은 EBS 스냅샷이고, 실수로 지운 스냅샷은 Recycle Bin으로 되살린다.

이 문서에서 다루지 않는 것은 아래 이슈에서 다룬다.

- AWS 밖 로컬 사본 백업·대체 조회: [로컬 SQLite 사본 백업·대체 조회](operations/local-db-backup-and-fallback-query.md) ([Issue #113](https://github.com/J4EU/Store-Expiration-Tracker/issues/113))
- 로컬 사본 복원 절차·검증: [Issue #173](https://github.com/J4EU/Store-Expiration-Tracker/issues/173)
- 매일 무결성 검사: [Issue #112](https://github.com/J4EU/Store-Expiration-Tracker/issues/112)
- 스냅샷 이상 감지: [Issue #114](https://github.com/J4EU/Store-Expiration-Tracker/issues/114)
- 자격 증명 유출 시 스냅샷 삭제 방지: [Issue #125](https://github.com/J4EU/Store-Expiration-Tracker/issues/125)
- EC2 start/stop 자동화: [Issue #111](https://github.com/J4EU/Store-Expiration-Tracker/issues/111)
- 정기 복구 테스트: [Issue #131](https://github.com/J4EU/Store-Expiration-Tracker/issues/131)
- 스냅샷을 비교해 바뀐 상품을 찾는 절차: [Issue #132](https://github.com/J4EU/Store-Expiration-Tracker/issues/132)

Root EBS에 쌓인 데이터는 Data EBS 스냅샷에 담기지 않는다. Data EBS가 mount되지 않은 채 앱이 뜨는 문제는 [Issue #110](https://github.com/J4EU/Store-Expiration-Tracker/issues/110)에서 다룬다.

## 지키려는 데이터

| 데이터 | 값의 정답이 있는 곳 | 잃었을 때 | 우선순위 |
| --- | --- | --- | --- |
| 상품 목록 | 상품명은 POS에서 다시 확인한다. 어떤 상품을 등록해 두었는가라는 목록 자체는 DB에만 있다. | 하나씩 수동으로 등록해 쌓은 목록이라, 통째로 잃으면 다시 등록하는 데 몇 주가 걸릴 수 있다. | 가장 높음 |
| 소비기한 정보 | 진열대 | 운영자 혼자 다시 검사해도 일주일 안에 회복할 수 있다. | 중간 |
| 관리자 계정 | `ADMIN_PASSWORD` 환경 변수 | 앱이 시작할 때 다시 만든다. | 낮음 |

값의 정답은 대부분 DB 밖에 있다. 스냅샷이 지키는 것은 상품 목록 자체와, 값을 한꺼번에 바꿀 수 있는 사건 직전의 상태다.

- 소비기한 정보가 틀어지는 경우는 대부분 입력할 때의 휴먼 에러라 스냅샷으로 막지 못한다. 시간이 지나면 스스로 낡는 데이터라, 오래된 스냅샷일수록 되살릴 가치가 떨어진다.
- 상품명을 잘못 고치거나 소비기한을 잘못 입력하는 것 같은 작은 휴먼 에러는 스냅샷이 아니라 서비스 계층에서 줄인다([ADR-0003](adr/0003-remove-monthly-snapshots-and-use-event-based-manual-snapshots.md)).

## RPO

RPO는 최대 한 회차(그날 입력분)다.

- 쓰기는 소비기한 업무 시간에만 일어난다. 그래서 스냅샷을 자주 찍는 것보다, 그날 마지막 쓰기 이후에 찍는 것이 중요하다.
- 그날 입력분을 잃어도 진열대 확인과 바코드 재입력으로 다시 채울 수 있다.
- EBS 고장으로 당일 데이터를 잃을 확률은 연간 약 0.06%(gp3 연간 고장률 0.2% × 스냅샷 전 위험한 시간 약 7시간/24시간)다.

전제는 운영자가 거의 매일 출근해(올해 11개월 동안 쉰 날은 3주 미만), 대개 다음 날 진열대를 다시 확인할 수 있다는 것이다. 쉬는 날에는 쓰기가 없으므로, 잃는 것은 마지막으로 일한 회차뿐이다.

## 스냅샷 구성

일간 스냅샷과 Recycle Bin 구성은 [infra/data-ebs/snapshot.tf](../infra/data-ebs/snapshot.tf)에 있다. 사건 직전 수동 스냅샷은 [EC2 Manual Deploy Runbook](operations/ec2-manual-deploy.md)의 11-1을 따른다.

| 항목 | 값 |
| --- | --- |
| 일간 스냅샷 | Data Lifecycle Manager(DLM) 정책 하나로 `Backup` 태그가 붙은 볼륨을 매일 03:00(KST)에 찍고, 7일 보관 |
| 사건 직전 스냅샷 | 앱 배포, 스키마 마이그레이션, 스냅샷 복원, 로컬 사본 복원 직전에 수동으로 찍고, 최근 2개 유지 |
| 삭제 방지 | `Backup` 태그가 붙은 스냅샷을 지우면 Recycle Bin에 21일 보존 |

월간 스냅샷은 두지 않는다. 이유는 [ADR-0003](adr/0003-remove-monthly-snapshots-and-use-event-based-manual-snapshots.md)에 있다.

### 시점

- DLM은 지정 시각부터 1시간 안에 시작한다. 03:00은 03:00~04:00에 시작하므로, 한국 날짜로는 항상 업무일 다음 날이다.
- EC2를 켜지 않은 날에도 똑같이 찍는다. 복원 지점은 업무 회차보다 일수로 따지는 것이 일관적이다.
- 사건 직전 스냅샷은 사건을 일으키는 운영자가 그 직전에 찍는다. 사건은 모두 운영자가 일으키고 날짜를 미리 안다.

### stop 상태 전제

스냅샷은 EC2가 stop된 상태에서 찍혀야 한다. 실행 중에 찍으면 crash-consistent일 뿐이라, 복원 후 DB가 정상인지 따로 확인해야 한다. 사건 직전 수동 스냅샷도 EC2를 stop한 뒤에 찍는다.

- DLM은 EC2가 stop됐는지 보장하지 않는다. 지금은 업무가 끝나면 수동으로 stop하고, 자동 stop은 #111에서 다룬다.
- 복구 중이라도 03:00 전에는 EC2를 stop한다. 아래 복구 규칙을 따른다.

### 보관 기간

- 일간 7일: 최근의 완전한 상태로 되돌리는 용도다. EBS 고장이나 mount 누락(#110)처럼 조용하지 않은 사고는 늦어도 다음 사용 때 드러나므로, 출근하지 않는 기간만큼 거슬러 갈 수 있으면 된다. 7일은 가장 길게 잡은 부재 추정치다. 올해 가장 길게 비운 기간은 3일이었다.
- 사건 직전 최근 2개: 나중에 이상을 발견하면 지금 DB와 비교해 바뀐 상품을 찾는 기준으로 쓴다. 의심할 대상은 직전 사건이면 충분하고, 1개는 여유분이다. DLM이 관리하지 않으므로 2개를 넘으면 직접 지운다.
- Recycle Bin 21일: 2주 간격 정기 복구 테스트(#131)에서 스냅샷이 지워진 것을 알아차린다고 보고 1주 여유를 더했다. 정기 복구 테스트는 아직 없다.
- DLM이 지운 스냅샷이 Recycle Bin에 더 남는 기간은 보관 기간의 여유분으로 계산하지 않는다. Recycle Bin은 실수로 지운 스냅샷을 되살리는 용도다.

### `Backup` 태그 주의

- `Backup` 태그가 없는 볼륨은 DLM이 찍지 않는다. 복원하며 새 볼륨을 만들면 반드시 태그를 붙인다.
- `Backup` 태그가 없는 스냅샷은 Recycle Bin 규칙에 해당하지 않아, 지우면 바로 사라진다. 사건 직전 수동 스냅샷에는 반드시 태그를 붙인다.

## 복구 규칙

복구 목표 지표는 RPO만 둔다. RTO는 두지 않고, 아래 시각 기준 규칙을 따른다.

| 시각        | 하는 일                                                                                                                   |
| ----------- | ------------------------------------------------------------------------------------------------------------------------- |
| 20:30       | EC2를 start하고 사이트에 접속해 이상이 없는지 확인한다. 장애를 알아차리면 복구를 시작한다.                                |
| 21:00       | 이 시각 이후에 장애를 알아차리면 복구하지 않고 바로 대체 조회로 넘어간다.                                                 |
| 21:30       | 복구 중이었다면 멈추고 대체 조회로 그날 소비기한을 확인한다.                                                              |
| 21:30~23:30 | 소비기한 관리, 냉장 물류 정리, 식사, 뒷정리를 하고 23:30에 퇴근한다. 복구하지 않는다.                                     |
| 00:00       | 집에서 복구를 시작하거나 재개한다.                                                                                        |
| 03:00       | 이 시각 전까지 복구를 끝내고 EC2 stop을 마친다. 끝내지 못해도 멈추고 stop을 마친다. 남은 복구는 다음 날 출근 준비(16:00) 전을 목표로 한다. |

### 21:00 이후에 알아차리면 현장에서 복구하지 않는 이유

- 21:00은 실사용과 DB 쓰기가 시작되는 시각이다. 이때부터 복구를 하면 그날 소비기한 확인에 쓸 시간을 복구에 쓰게 된다.
- 21:00 뒤에 남는 시간은 최대 30분이다. 실제 사고 때는 원인 파악과 판단에 시간이 더 걸린다.
- 복구가 필요한 사고(EBS 고장, mount 누락, 배포 뒤 데이터 이상 등)는 자주 일어나지 않을 것으로 보고, 현장 복구 기회를 조금 잃는 것은 감수한다.

### 대체 조회

- 폐기 처리(재고 감소)는 POS로 할 수 있지만, "오늘 소비기한이 끝나는 상품" 확인은 이 서비스에만 의존한다. 그래서 복구가 늦어지면 대체 조회가 필요하다.
- 대체 수단은 [로컬 SQLite 사본 백업·대체 조회](operations/local-db-backup-and-fallback-query.md)의 읽기 전용 `sqlite3` 쿼리다. 쿼리는 화면의 "오늘 처리" 규칙(지난 상품, 오늘, 내일 유제품)을 옮긴 것이다. 실데이터 이전 후 앱 화면과의 대조 검증은 [Issue #174](https://github.com/J4EU/Store-Expiration-Tracker/issues/174)에서 진행한다.
- 21:30으로 정한 것은 업무 흐름이 끊기지 않게 하기 위해서다. 22:30 마감 전에 그날 소비기한 확인을 끝내야 하고, 21:40~22:10에 냉장 물류가 들어온다.
- 라인을 직접 확인하는 방법은 최소 2시간, 실제로는 3~4시간 이상 걸려 대체 수단에서 제외했다.

### RTO를 두지 않는 이유

- 하루 약 2시간 쓰는 서비스라, 사용 시간 밖에서 멈추는 것은 비용이 없다.
- 20:30 기동 때 장애를 100% 알아차리기는 어렵다. "알아차린 뒤 몇 시간"으로 정한 목표는 알아차리는 시점에 따라 의미가 흔들린다.
- 실제로 행동을 정하는 것은 21:30이라는 고정 시각이다.

### 복구의 전제

- 기동 시점에 이상을 알아차릴 수 있어야 한다. 지금은 20:30 기동 직후 사이트에 접속해 직접 확인하고, 자동으로 알아차리는 장치는 #110, #114에서 다룬다.
- 복원 테스트에서 잰 볼륨 교체 소요 시간은 약 7분 35초다. 명령과 판단 기준을 미리 준비한 상태에서 잰 값이라, 실제 사고 때는 원인 파악과 판단에 시간이 더 걸릴 수 있다.

## 복원 방법

명령은 [Data EBS 스냅샷 복원](operations/data-ebs-snapshot-restore.md)에 있다. 이 문서는 어떤 경우에 어떤 방법을 쓰는지만 적는다.

| 경우                               | 방법                                                                              |
| ---------------------------------- | --------------------------------------------------------------------------------- |
| 볼륨 전체를 특정 시점으로 되돌린다 | 스냅샷으로 새 볼륨을 만들어 기존 볼륨과 교체한다. 기존 볼륨은 바로 지우지 않는다. |
| 스냅샷을 실수로 지웠다             | Recycle Bin에서 되살린다. 되살린 스냅샷도 DLM이 계속 관리한다.                    |

복원한 DB는 `PRAGMA integrity_check`로 정상인지 확인한다.

## 한계와 남는 위험

- 마지막 스냅샷 이후의 데이터는 잃는다.
- 복원 단위가 볼륨 전체라, 일부 데이터만 되돌리려면 수작업이 필요하다.
- 복원하면 볼륨 ID가 바뀌어 `infra/data-ebs` state를 새 볼륨으로 맞춰야 한다.
- 보관 기간보다 늦게 발견한 손상은 복구할 수 없다.
- 사건 직전 스냅샷은 사람이 찍으므로 깜빡하면 남지 않는다. 이때는 사건 바로 전 회차의 일간 스냅샷과 대조하고, 그 회차 이후의 정상 입력분이 비교 결과에 섞인다. 일간 스냅샷은 7일 보관이므로 그 안에 알아차려야 한다.
- 문제를 알아차리기 전에 사건이 두 번 더 일어나면, 문제를 일으킨 사건 직전의 스냅샷이 먼저 지워질 수 있다.
- 스냅샷이 같은 계정·리전에만 있어, 계정이 정지되거나 해지되면 볼륨과 함께 사라진다. AWS 밖 로컬 사본([로컬 SQLite 사본 백업·대체 조회](operations/local-db-backup-and-fallback-query.md))으로 대비하며, 로컬 사본에서의 복원 절차와 검증은 [Issue #173](https://github.com/J4EU/Store-Expiration-Tracker/issues/173)에서 다룬다.
- 보관 기간이 지나 DLM이 지운 스냅샷도 Recycle Bin에 21일 남는다. 그동안 같은 요금이 나오고, 일간 스냅샷은 최대 약 28일 남는다.
- 자격 증명을 가진 침입자가 Recycle Bin 규칙까지 끄고 스냅샷을 지우는 경우는 막지 못한다(#125).
- 로컬 사본 백업은 수동 실행이므로 맥북을 가져가지 않거나 실행을 빠뜨린 날에는 로컬 사본이 최신 상태보다 뒤처질 수 있다. 또한 실데이터 이전 후 앱 화면과 대체 조회 쿼리의 대조 검증은 [Issue #174](https://github.com/J4EU/Store-Expiration-Tracker/issues/174)에서 마쳐야 한다.

## 재검토 조건

- EC2 start 시각이나 근무 시간대가 바뀔 때
- 실사용 시작 시각(21:00)이 바뀔 때
- 근무 일정이 바뀌어 쉬는 날이 잦아지거나 길어질 때
- 복구가 필요한 날이 실제로 잦아질 때
- POS나 진열대 등 외부에서 되살릴 수 없고 이 DB에만 있는 데이터가 늘어날 때
- 로컬 사본 운영이 안정화될 때(Recycle Bin 21일 보존 기간 축소 여부 재검토)
- 배포 같은 사건이 잦아지거나, 사건 직전 수동 스냅샷을 자동화할 때

## References

- [Issue #98](https://github.com/J4EU/Store-Expiration-Tracker/issues/98)
- [Issue #130](https://github.com/J4EU/Store-Expiration-Tracker/issues/130)
- [ADR-0002](adr/0002-set-rpo-to-one-session-and-use-time-based-recovery-rules.md)
- [ADR-0003](adr/0003-remove-monthly-snapshots-and-use-event-based-manual-snapshots.md)
- [Issue #81](https://github.com/J4EU/Store-Expiration-Tracker/issues/81)
- [Data EBS Lifecycle](decisions/data-ebs-lifecycle.md)
- [Infrastructure and Data Lifecycle](infrastructure-and-data-lifecycle.md)
