# Documentation

새로 쌓는 결정 기록(ADR)은 `adr/`, 아직 ADR로 옮기지 않은 기존 결정 기록은 `decisions/`, 운영 절차는 `operations/`에 두고, 나머지 문서는 분류하지 않고 이 폴더에 바로 둡니다.

| ADR (`adr/`) | 기존 결정 (`decisions/`) | 운영 (`operations/`) | 그 밖의 문서 |
| --- | --- | --- | --- |
| [ADR-0001: 앞으로 결정 문서 초안은 직접 적는다](adr/0001-write-decision-drafts-by-hand.md) | [Decisions](decisions/README.md) | [EC2 Manual Deploy Runbook](operations/ec2-manual-deploy.md) | [Product Overview](product-overview.md) |
| [ADR-0002: RPO는 최대 한 회차로 확정하고 RTO 대신 시각 기준 복구 규칙을 쓴다](adr/0002-set-rpo-to-one-session-and-use-time-based-recovery-rules.md) | [Technology Stack](decisions/technology-stack.md) | [EC2 Manual Deploy Measurement](operations/ec2-manual-deploy-measurement.md) | [Product Operating Rules](product-operating-rules.md) |
| [ADR-0003: Data EBS의 월간 스냅샷을 없애고, 그 역할을 이벤트 기반 수동 스냅샷으로 대체한다](adr/0003-remove-monthly-snapshots-and-use-event-based-manual-snapshots.md) | [Operator Session Policy](decisions/operator-session-policy.md) | [EC2 인증서 백업·복원](operations/ec2-cert-backup-restore.md) | [Product Problem Observation](product-problem-observation.md) |
| [ADR 템플릿](adr/template.md) | [Same-Origin API Boundary](decisions/same-origin-api-boundary.md) | [Data EBS 스냅샷 복원](operations/data-ebs-snapshot-restore.md) | [Product Direction Pivot](product-direction-pivot.md) |
| | [Public Surface and Secret Handling](decisions/public-surface-and-secret-handling.md) | | [Local Development](local-development.md) |
| | [Data EBS Lifecycle](decisions/data-ebs-lifecycle.md) | | [Application Development Guide](application-development-guide.md) |
| | [Product Retention and Archiving](decisions/product-retention-and-archiving.md) | | [Application and Request Flow](application-and-request-flow.md) |
| | [Discard History Scope](decisions/discard-history-scope.md) | | [Infrastructure and Data Lifecycle](infrastructure-and-data-lifecycle.md) |
| | | | [Project Workflow](project-workflow.md) |
| | | | [Data EBS 백업·복구 전략](data-ebs-backup-and-recovery.md) |
