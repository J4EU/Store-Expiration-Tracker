# Store-Expiration-Tracker

편의점 소비기한 추적 서비스를 AWS EC2에 직접 배포하고 운영하는 프로젝트입니다. 인프라는 Terraform으로 관리하고, 데이터 보존과 백업·복구 규칙은 실제 근무 시간에 맞춰 정했습니다.

## 배경

### 현장의 문제

편의점 POS에도 소비기한 등록 기능은 있지만, POS는 소비기한이 없는 상태를 따로 관리하지 못합니다. 오늘까지인 상품을 폐기한 뒤 다음 소비기한이 없으면 기존 정보를 지워야 합니다. 그러면 날짜뿐 아니라, 그 상품을 다시 확인해야 한다는 사실까지 함께 사라집니다. 근무자는 어떤 상품을 지웠는지 기억에 의존하거나, 진열대를 다시 전수 확인해야 했습니다.

### 서비스가 하는 일

이 서비스는 한 번 관리 대상으로 올린 상품이 `확인됨`인지 `미확인`인지를 계속 남겨 둡니다.

- 바코드로 상품을 찾고, 등록되지 않은 바코드일 때만 새로 등록합니다.
- 소비기한이 없는 상품도 지우지 않고 `미확인` 상태로 유지합니다.
- 한 화면에서 오늘 처리할 상품과 `미확인` 상품을 함께 봅니다.
- `폐기 완료`와 `폐기 없음`을 구분해 다음 상태로 넘기고, 폐기 이력을 쌓습니다.

### 운영 조건

단일 점포에서 운영자 한 명이 저녁 근무 중 하루 약 2시간 씁니다. 인프라 결정은 이 조건에서 출발했습니다.

- 쓰기는 업무 시간에만 일어나므로, 스냅샷을 자주 찍기보다 그날 마지막 쓰기 뒤 EC2를 stop한 상태에서 찍습니다.
- 사용 시간 밖에서 서비스가 멈춰도 비용이 없어서 RTO를 두지 않았습니다. 대신 근무 시간표에 맞춘 시각 기준 복구 규칙을 정했습니다.
- 운영자 한 명만 쓰는 도구라, 집과 편의점 공인 IP만 접근하도록 열었습니다.

제품의 범위와 운영 규칙은 [Product Overview](docs/product-overview.md)와 [Product Operating Rules](docs/product-operating-rules.md)에 정리했습니다.

## 아키텍처

```mermaid
flowchart LR
    operator["운영자 브라우저"]

    subgraph aws["AWS ap-northeast-2"]
        eip["Elastic IP<br/>store.j4eu.dev"]

        subgraph sg["Security Group<br/>집·편의점 IP만 22/80/443 허용"]
            subgraph ec2["EC2 t3.micro · Docker Compose"]
                nginx["Nginx<br/>TLS 종료 · Vue 정적 파일<br/>/api 프록시"]
                backend["FastAPI"]
            end
        end

        root[("Root EBS<br/>OS · Docker · 인증서")]
        data[("Data EBS gp3<br/>SQLite")]
        dlm["DLM<br/>매일 03:00 스냅샷 · 7일 보관"]
        snap[("EBS 스냅샷<br/>Recycle Bin 21일")]
    end

    operator -- HTTPS --> eip --> nginx
    nginx -- "/api/*" --> backend
    backend -- bind mount --> data
    ec2 --- root
    dlm --> data
    data -.-> snap
```

- Root EBS는 EC2와 함께 삭제되고, 서비스 데이터는 EC2와 수명을 분리한 Data EBS에만 둡니다.
- 업무 데이터 API는 로그인 뒤에 두고, 공개 회원가입은 없습니다.

### Terraform 레이어

```mermaid
flowchart LR
    bucket["state-bucket<br/>S3 state 버킷"]
    dataebs["data-ebs<br/>Data EBS · DLM · Recycle Bin"]
    eip["eip<br/>Elastic IP"]
    infra["infra<br/>EC2 · Security Group · 연결"]

    bucket -. state 저장 .-> dataebs & eip & infra
    dataebs -- data_volume_id --> infra
    eip -- allocation_id --> infra
```

보존할 리소스(Data EBS, EIP)와 EC2를 서로 다른 state로 나눴습니다. EC2를 교체하거나 destroy해도 같은 볼륨과 같은 공인 IP를 다시 연결합니다. 의존은 EC2 레이어가 보존 레이어를 읽는 한 방향뿐입니다. 자세한 구성은 [infra/README.md](infra/README.md)에 있습니다.

## 주요 설계 결정

| 결정 | 문서 |
| --- | --- |
| RPO는 최대 한 회차로 두고, RTO 대신 시각 기준 복구 규칙을 쓴다 | [ADR-0002](docs/adr/0002-set-rpo-to-one-session-and-use-time-based-recovery-rules.md) |
| 월간 스냅샷을 없애고, 사건 직전 수동 스냅샷으로 대체한다 | [ADR-0003](docs/adr/0003-remove-monthly-snapshots-and-use-event-based-manual-snapshots.md) |
| 서비스 데이터를 EC2와 분리된 Data EBS에 보존한다 | [Data EBS Lifecycle](docs/decisions/data-ebs-lifecycle.md) |
| 프론트와 API를 같은 origin에 두고 `/api`로 나눈다 | [Same-Origin API Boundary](docs/decisions/same-origin-api-boundary.md) |
| 외부에 노출할 경로와 secret 취급 기준 | [Public Surface and Secret Handling](docs/decisions/public-surface-and-secret-handling.md) |

## 운영

| 문서 | 내용 |
| --- | --- |
| [EC2 Manual Deploy Runbook](docs/operations/ec2-manual-deploy.md) | 새 EC2에서 서비스 실행까지의 수동 배포 절차 |
| [EC2 Manual Deploy Measurement](docs/operations/ec2-manual-deploy-measurement.md) | Runbook대로 배포한 소요 시간(6분 37초~10분 1초)과 불편한 지점 |
| [Data EBS 백업·복구 전략](docs/data-ebs-backup-and-recovery.md) | 스냅샷 구성, RPO, 시각 기준 복구 규칙 |
| [Data EBS 스냅샷 복원](docs/operations/data-ebs-snapshot-restore.md) | 스냅샷으로 볼륨을 교체하는 절차 |
| [EC2 인증서 백업·복원](docs/operations/ec2-cert-backup-restore.md) | Let's Encrypt 인증서 백업과 복원 |

## 기술 스택

- **Infra**: AWS (EC2, EBS, DLM, Recycle Bin, EIP, S3), Terraform, tflint
- **Runtime**: Docker Compose, Nginx, Let's Encrypt
- **Application**: FastAPI, Vue, SQLite

## 문서

전체 문서 목록과 로컬 개발 방법은 [Documentation](docs/README.md)에 있습니다.
