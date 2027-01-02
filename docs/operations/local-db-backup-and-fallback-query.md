# 로컬 SQLite 사본 백업·대체 조회

이 문서는 운영 EC2의 SQLite DB 사본을 맥북 로컬로 매일 내려받는 절차와, 장애 시 맥북에서 당일 소비기한을 읽기 전용으로 대체 조회하는 명령을 기록한다. 복구 시각 규칙과 백업 전략 전체는 [Data EBS 백업·복구 전략](../data-ebs-backup-and-recovery.md)과 [ADR-0002](../adr/0002-set-rpo-to-one-session-and-use-time-based-recovery-rules.md)를 따른다.

## 목적과 범위

- **AWS 계정 전체 상실 대비**: Data EBS 스냅샷과 Recycle Bin은 모두 같은 AWS 계정 안에 있다. 계정 침해·정지·해지 시 상품 목록을 되살릴 AWS 밖 사본을 맥북 로컬에 둔다.
- **당일 소비기한 대체 조회**: Data EBS 장애를 21:00 이후에 알아차리거나 21:30까지 복구하지 못하면 복구를 멈추고, 로컬 사본을 맥북 `sqlite3`로 읽기 전용 조회해 당일 소비기한을 확인한다.
- **복원 절차**: 로컬 사본을 새 환경이나 Data EBS에 복원하는 절차와 검증은 [Issue #173](https://github.com/J4EU/Store-Expiration-Tracker/issues/173)에서 별도로 다룬다.

## 전제

- 맥북에 macOS FileVault가 켜져 있다.
- 맥북에 `ssh`, `scp`, `sqlite3`가 있고, EC2 접속용 SSH 개인 키를 가지고 있다.
- EC2가 실행 중이고 Data EBS(`/srv/store-expiration-tracker/data`)가 마운트된 상태에서 백업을 실행한다(업무 종료 후 EC2 stop 전).
- 맥북을 가져가지 않은 날이나 이 스크립트 실행이 실패한 날에도 AWS DLM 일간 스냅샷은 독립적으로 생성된다.

## 보안과 보관 정책

- **평문 보관 근거**: [ADR-0004](../adr/0004-stop-storing-discard-history-and-quantity.md)로 폐기 이력과 수량 저장을 제거해, DB에는 상품 목록(`products`), 소비기한 상태(`expiration_states`), 관리자 계정(`users`)만 남았다. 별도 파일 단위 암호화 대신 macOS FileVault(분실·도난 대비)와 디렉터리 `700`·파일 `600` 권한으로 관리하고, `users`의 scrypt 해시는 강한 `ADMIN_PASSWORD`로 대응한다.
- **보관 위치**: 맥북 로컬 `~/backups/store-expiration-tracker/` (저장소 밖).
- **보관 세대**: 날짜별 파일(`store_expiration_tracker_YYYY-MM-DD.db`)로 최근 7일치를 보관하고, 초과한 오래된 파일은 자동 정리한다.
- **최신 링크**: `~/backups/store-expiration-tracker/latest.db` 심볼릭 링크가 가장 최근 정상 사본을 가리킨다.

## 1. 로컬 사본 내려받기 [로컬]

저장소 최상위에서 [scripts/backup-db-local.sh](../../scripts/backup-db-local.sh)를 실행한다.

```bash
./scripts/backup-db-local.sh --key <private_key_path>
```

기본 호스트는 `store.j4eu.dev`, 사용자는 `ec2-user`, 로컬 저장 경로는 `~/backups/store-expiration-tracker`, 보관 개수는 최근 7개다. 호스트나 보관 경로를 바꿔야 하면 옵션이나 환경변수로 지정한다.

```bash
./scripts/backup-db-local.sh --host <public_ip> --key <private_key_path>
```

스크립트는 아래 순서로 동작한다.

1. EC2에 SSH로 접속해 Data EBS 마운트를 확인한 뒤, Python `sqlite3` Online Backup API로 `/tmp`에 일관된 백업 파일을 만든다.
2. `scp`로 맥북 임시 파일에 내려받고, 원격 `/tmp` 백업 파일을 삭제한다.
3. 맥북 `sqlite3`로 `PRAGMA integrity_check`를 실행한다. 결과가 `ok`가 아니면 임시 파일을 폐기하고 종료하며, 기존 `latest.db`와 과거 사본은 건드리지 않는다.
4. 무결성 검사를 통과하면 `store_expiration_tracker_YYYY-MM-DD.db`(권한 `600`)로 저장하고, `latest.db` 심볼릭 링크를 갱신한 뒤 최근 7개를 넘는 오래된 파일을 삭제한다.

### 결과 확인

백업 직후 보관 상태와 최신 링크를 확인한다.

```bash
ls -la ~/backups/store-expiration-tracker
```

`latest.db -> store_expiration_tracker_YYYY-MM-DD.db`가 오늘 날짜를 가리키고 권한이 `-rw-------`이면 정상이다.

## 2. 편의점 당일 소비기한 대체 조회 [로컬]

21:00 이후 장애를 알아차렸거나 21:30까지 복구하지 못하면, 복구를 멈추고 아래 명령을 복사해 맥북 터미널에서 바로 실행한다.

- `-readonly` 옵션으로 사본을 읽기 전용으로 연다.
- 화면의 "오늘 처리" 규칙(지난 상품, 오늘, 내일 유제품)을 그대로 옮긴 쿼리다.
- 맥북 로컬 시각(KST) 기준 오늘 날짜를 자동으로 사용한다.

### 오늘 기준 바로 조회

```bash
sqlite3 -readonly -header -column ~/backups/store-expiration-tracker/latest.db "
SELECT
  CASE
    WHEN es.expiration_date < date('now', 'localtime') THEN '지난 상품'
    WHEN es.expiration_date = date('now', 'localtime') THEN '오늘'
    ELSE '내일 유제품'
  END AS 구분,
  es.expiration_date AS 소비기한,
  p.barcode AS 바코드,
  p.name AS 상품명
FROM products AS p
JOIN expiration_states AS es ON es.product_id = p.id
WHERE p.status = 'active'
  AND es.expiration_date IS NOT NULL
  AND (
    es.expiration_date <= date('now', 'localtime')
    OR (es.expiration_date = date('now', 'localtime', '+1 day') AND p.category = '유제품')
  )
ORDER BY es.expiration_date, p.id;
"
```

### 특정 날짜를 지정해 조회

자정을 넘겼거나 특정 기준일로 확인해야 할 때는 `TARGET_DATE`만 바꿔 실행한다.

```bash
TARGET_DATE=2026-12-29
sqlite3 -readonly -header -column ~/backups/store-expiration-tracker/latest.db "
WITH params(d) AS (SELECT '${TARGET_DATE}')
SELECT
  CASE
    WHEN es.expiration_date < params.d THEN '지난 상품'
    WHEN es.expiration_date = params.d THEN '오늘'
    ELSE '내일 유제품'
  END AS 구분,
  es.expiration_date AS 소비기한,
  p.barcode AS 바코드,
  p.name AS 상품명
FROM products AS p
JOIN expiration_states AS es ON es.product_id = p.id
CROSS JOIN params
WHERE p.status = 'active'
  AND es.expiration_date IS NOT NULL
  AND (
    es.expiration_date <= params.d
    OR (es.expiration_date = date(params.d, '+1 day') AND p.category = '유제품')
  )
ORDER BY es.expiration_date, p.id;
"
```

### 사본 기준일 확인

대체 조회 시 사용 중인 `latest.db`가 어느 날 백업인지 확인한다.

```bash
readlink ~/backups/store-expiration-tracker/latest.db
```

## 참고

- [Issue #113](https://github.com/J4EU/Store-Expiration-Tracker/issues/113): AWS 계정이 통째로 사라지면 상품 목록을 되살릴 사본이 없다
- [Issue #173](https://github.com/J4EU/Store-Expiration-Tracker/issues/173): 로컬 SQLite 사본으로 DB를 복원하는 절차를 문서화하고 검증한다
- [Issue #174](https://github.com/J4EU/Store-Expiration-Tracker/issues/174): 실데이터 이전 후 대체 조회 쿼리 결과와 앱 화면을 대조 검증한다
- [Data EBS 백업·복구 전략](../data-ebs-backup-and-recovery.md)
- [ADR-0002](../adr/0002-set-rpo-to-one-session-and-use-time-based-recovery-rules.md)
- [ADR-0004](../adr/0004-stop-storing-discard-history-and-quantity.md)
