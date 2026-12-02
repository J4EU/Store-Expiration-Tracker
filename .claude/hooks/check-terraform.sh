#!/bin/bash
# Claude가 .tf 파일을 고친 뒤 terraform fmt와 tflint를 실행하는 PostToolUse 훅.
# fmt 실패나 tflint 지적 사항은 Claude에게 넘겨 같은 흐름에서 고치게 한다.
set -u

file=$(jq -r '.tool_input.file_path // empty')
case "$file" in
  *.tf) ;;
  *) exit 0 ;;
esac
[ -f "$file" ] || exit 0

infra="${CLAUDE_PROJECT_DIR}/infra"
nl=$'\n'
problems=""
context=""

if fmt_out=$(terraform fmt -no-color "$file" 2>&1); then
  # fmt는 파일을 고쳤을 때만 파일 이름을 출력한다.
  if [ -n "$fmt_out" ]; then
    context="terraform fmt가 ${file}의 형식을 고쳤다. 다시 편집하기 전에 파일을 다시 읽어라."
  fi
else
  problems+="terraform fmt 실패 (${file}):${nl}${fmt_out}${nl}${nl}"
fi

# 설정 파일을 절대 경로로 넘겨야 모든 레이어에 .tflint.hcl 규칙이 적용된다. (infra/README.md)
if ! lint_out=$(cd "$infra" && tflint --recursive --no-color --config "${infra}/.tflint.hcl" 2>&1); then
  problems+="tflint 지적 사항 (infra/에서 tflint --recursive):${nl}${lint_out}${nl}"
fi

if [ -n "$problems" ]; then
  jq -n --arg reason "$problems" --arg context "$context" \
    '{decision: "block", reason: $reason}
     + (if $context != "" then {hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $context}} else {} end)'
elif [ -n "$context" ]; then
  jq -n --arg context "$context" \
    '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $context}}'
fi
exit 0
