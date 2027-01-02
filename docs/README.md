# Documentation

새로 쌓는 결정 기록(ADR)은 `adr/`, 아직 ADR로 옮기지 않은 기존 결정 기록은 `decisions/`, 운영 절차는 `operations/`에 두고, 나머지 문서는 분류하지 않고 이 폴더에 바로 둡니다.

## ADR

- [ADR-0001: 앞으로 결정 문서 초안은 직접 적는다](adr/0001-write-decision-drafts-by-hand.md) (대체됨: ADR-0005)
- [ADR-0002: RPO는 최대 한 회차로 확정하고 RTO 대신 시각 기준 복구 규칙을 쓴다](adr/0002-set-rpo-to-one-session-and-use-time-based-recovery-rules.md)
- [ADR-0003: Data EBS의 월간 스냅샷을 없애고, 그 역할을 이벤트 기반 수동 스냅샷으로 대체한다](adr/0003-remove-monthly-snapshots-and-use-event-based-manual-snapshots.md)
- [ADR-0004: 폐기 이력과 수량을 더 이상 저장하지 않는다](adr/0004-stop-storing-discard-history-and-quantity.md)
- [ADR-0005: ADR 초안은 에이전트가 작성하고 검토·승인해 반영한다](adr/0005-let-agent-draft-adrs-with-review.md)
- [ADR 템플릿](adr/template.md)

## 기존 결정

- [Technology Stack](decisions/technology-stack.md)
- [Operator Session Policy](decisions/operator-session-policy.md)
- [Same-Origin API Boundary](decisions/same-origin-api-boundary.md)
- [Public Surface and Secret Handling](decisions/public-surface-and-secret-handling.md)
- [Data EBS Lifecycle](decisions/data-ebs-lifecycle.md)
- [Product Retention and Archiving](decisions/product-retention-and-archiving.md)
- [Discard History Scope](decisions/discard-history-scope.md) (대체됨: ADR-0004)

## 운영

- [EC2 Manual Deploy Runbook](operations/ec2-manual-deploy.md)
- [EC2 Manual Deploy Measurement](operations/ec2-manual-deploy-measurement.md)
- [EC2 인증서 백업·복원](operations/ec2-cert-backup-restore.md)
- [Data EBS 스냅샷 복원](operations/data-ebs-snapshot-restore.md)
- [로컬 SQLite 사본 백업·대체 조회](operations/local-db-backup-and-fallback-query.md)

## 그 밖의 문서

- [Product Overview](product-overview.md)
- [Product Operating Rules](product-operating-rules.md)
- [Product Problem Observation](product-problem-observation.md)
- [Product Direction Pivot](product-direction-pivot.md)
- [Local Development](local-development.md)
- [Application Development Guide](application-development-guide.md)
- [Application and Request Flow](application-and-request-flow.md)
- [Infrastructure and Data Lifecycle](infrastructure-and-data-lifecycle.md)
- [Project Workflow](project-workflow.md)
- [Data EBS 백업·복구 전략](data-ebs-backup-and-recovery.md)
