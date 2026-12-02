#!/usr/bin/env python3
"""Claude가 AWS 리소스나 Terraform state를 바꾸는 명령을 실행하지 못하게 막는 PreToolUse 훅.

조회 명령만 허용하고, 그 밖의 terraform·aws 명령은 deny로 돌려보낸다.
명령 문자열을 해석해 판단하므로 실수를 막는 장치일 뿐, 보안 경계는 아니다.
"""

import json
import os
import re
import shlex
import sys

TERRAFORM_ALLOWED = {"plan", "show", "output", "validate", "fmt"}
TERRAFORM_STATE_ALLOWED = {"list", "show"}
AWS_ALLOWED_PREFIXES = ("describe-", "get-", "list-")

# aws 전역 옵션 중 값을 하나 받는 것. 서비스·작업 이름을 찾을 때 값까지 건너뛴다.
AWS_VALUE_OPTIONS = {
    "--region", "--profile", "--output", "--query", "--endpoint-url",
    "--color", "--ca-bundle", "--cli-read-timeout", "--cli-connect-timeout",
    "--cli-binary-format",
}

# 실제 명령 앞에 붙어 그 명령을 그대로 실행하는 래퍼와, 그 래퍼에서 값을 하나 받는 옵션.
# sudo -u root 의 root 처럼 옵션 값을 명령 이름으로 보지 않도록 값까지 건너뛴다.
WRAPPERS = {
    "sudo": {"-u", "-g", "-h", "-p", "-C", "-D", "-r", "-t", "-T", "-U"},
    "env": {"-u", "-C"},
    "xargs": {"-I", "-L", "-n", "-P", "-s", "-E", "-d", "-a"},
    "time": {"-f", "-o"},
    "nice": {"-n"},
    "timeout": {"-s", "-k"},
    "exec": {"-a"},
    "command": set(),
    "nohup": set(),
    "builtin": set(),
}
# timeout 600 terraform apply 처럼 옵션 뒤에 위치 인자를 하나 더 받는 래퍼.
WRAPPER_POSITIONAL_ARGS = {"timeout": 1}
# 명령 앞에 오는 셸 키워드. if terraform apply; then ... 의 if 처럼 건너뛰고 뒤의 명령을 본다.
SHELL_KEYWORDS = {"if", "then", "else", "elif", "do", "while", "until", "!", "{"}
SHELLS = {"sh", "bash", "zsh"}
# bash -c, bash -lc, bash -ec 처럼 c가 들어간 짧은 옵션 묶음.
SHELL_COMMAND_FLAG = re.compile(r"^-[A-Za-z]*c[A-Za-z]*$")
MAX_DEPTH = 3
UNPARSABLE = "해석할 수 없는 terraform·aws 명령"
# 이 문자로만 이루어진 토큰(&&, ;, |, 줄바꿈 등)은 명령 사이의 구분자로 본다.
PUNCTUATION = "();|&\n"
ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
HEREDOC = re.compile(r"(?<!<)<<-?(?!<)\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1")


def strip_heredoc_bodies(command):
    # heredoc 본문은 명령이 아니라 데이터이므로 해석 대상에서 뺀다.
    lines = []
    pending = []
    for line in command.split("\n"):
        if pending:
            if line.strip() == pending[0]:
                pending.pop(0)
            continue
        lines.append(line)
        pending = [match.group(2) for match in HEREDOC.finditer(line)]
    return "\n".join(lines)


def extract_substitutions(command):
    # $( ) 와 백틱 안의 명령을 꺼낸다. 큰따옴표 안에 있어도 실제로 실행되므로 따로 검사한다.
    found = []
    index = 0
    while index < len(command):
        if command.startswith("$(", index):
            depth = 1
            end = index + 2
            while end < len(command) and depth:
                if command[end] == "(":
                    depth += 1
                elif command[end] == ")":
                    depth -= 1
                end += 1
            found.append(command[index + 2:end - 1] if depth == 0 else command[index + 2:])
            index = end
        elif command[index] == "`":
            end = command.find("`", index + 1)
            if end == -1:
                found.append(command[index + 1:])
                break
            found.append(command[index + 1:end])
            index = end + 1
        else:
            index += 1
    return found


def tokenize(command):
    # 백슬래시로 이어 쓴 줄은 한 명령이므로 줄바꿈 구분자로 보지 않게 먼저 합친다.
    command = command.replace("\\\n", " ")
    # $( ) 와 백틱 안의 명령도 각각 하나의 명령으로 보이도록 구분자로 바꾼다.
    command = command.replace("$(", " ( ").replace("`", " ; ")
    lexer = shlex.shlex(command, posix=True, punctuation_chars=PUNCTUATION)
    lexer.whitespace = " \t\r"
    lexer.whitespace_split = True
    return list(lexer)


def is_separator(token):
    return all(char in PUNCTUATION for char in token)


def split_segments(tokens):
    segment = []
    for token in tokens:
        if is_separator(token):
            if segment:
                yield segment
            segment = []
        else:
            segment.append(token)
    if segment:
        yield segment


def strip_wrappers(words):
    while words:
        head = words[0]
        wrapper = os.path.basename(head)
        if ASSIGNMENT.match(head) or head in SHELL_KEYWORDS:
            words = words[1:]
        elif wrapper in WRAPPERS:
            words = words[1:]
            # env -i, sudo -u user 같은 래퍼 옵션은 값까지 건너뛴다.
            while words and words[0].startswith("-"):
                option = words[0]
                words = words[1:]
                if option in WRAPPERS[wrapper] and words:
                    words = words[1:]
            words = words[WRAPPER_POSITIONAL_ARGS.get(wrapper, 0):]
        else:
            break
    return words


def shell_command_string(args):
    # bash -c '...', bash -lc '...' 에서 실행할 명령 문자열을 찾는다.
    for index, arg in enumerate(args):
        if SHELL_COMMAND_FLAG.match(arg):
            return args[index + 1] if index + 1 < len(args) else None
    return None


def check_terraform(args):
    rest = [a for a in args if not a.startswith("-chdir")]
    positional = [a for a in rest if not a.startswith("-")]
    if not positional:
        return None  # terraform -version, -help
    sub = positional[0]
    if sub in TERRAFORM_ALLOWED:
        return None
    if sub == "state" and len(positional) > 1 and positional[1] in TERRAFORM_STATE_ALLOWED:
        return None
    return "terraform " + " ".join(positional[:2])


def check_aws(args):
    positional = []
    skip = False
    for arg in args:
        if skip:
            skip = False
            continue
        if arg.startswith("--"):
            if arg in AWS_VALUE_OPTIONS:
                skip = True
            continue
        positional.append(arg)
        if len(positional) == 2:
            break
    if not positional:
        return None  # aws --version
    if len(positional) == 2 and positional[1].startswith(AWS_ALLOWED_PREFIXES):
        return None
    return "aws " + " ".join(positional)


def find_blocked(command, depth=0):
    if depth > MAX_DEPTH:
        # 너무 깊이 중첩된 명령은 해석하지 않고 막는다.
        return UNPARSABLE
    command = strip_heredoc_bodies(command)
    for inner in extract_substitutions(command):
        blocked = find_blocked(inner, depth + 1)
        if blocked:
            return blocked
    for words in split_segments(tokenize(command)):
        words = strip_wrappers(words)
        if not words:
            continue
        name = os.path.basename(words[0])
        args = words[1:]
        blocked = None
        if name == "terraform":
            blocked = check_terraform(args)
        elif name == "aws":
            blocked = check_aws(args)
        elif name in SHELLS:
            inner = shell_command_string(args)
            if inner is not None:
                blocked = find_blocked(inner, depth + 1)
        elif name == "eval":
            blocked = find_blocked(" ".join(args), depth + 1)
        if blocked:
            return blocked
    return None


def deny(reason):
    json.dump({
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": reason,
        }
    }, sys.stdout, ensure_ascii=False)
    sys.exit(0)


def main():
    payload = json.load(sys.stdin)
    command = payload.get("tool_input", {}).get("command", "")
    if not re.search(r"\b(terraform|aws)\b", command):
        return

    try:
        blocked = find_blocked(command)
    except ValueError:
        # 따옴표가 맞지 않는 등 해석할 수 없으면 안전하게 막는다.
        blocked = UNPARSABLE

    if blocked:
        deny(
            f"`{blocked}`은(는) AWS 리소스나 Terraform state를 바꿀 수 있어서 Claude가 실행할 수 없다. "
            "Claude는 terraform plan·show·output·validate·fmt·state list·state show와 "
            "aws describe-*·get-*·list-*만 실행한다. "
            "실행할 명령과 실행 위치를 정리해 사용자에게 건네고, "
            "사용자가 `! <명령>`으로 직접 실행하도록 안내하라."
        )


if __name__ == "__main__":
    main()
