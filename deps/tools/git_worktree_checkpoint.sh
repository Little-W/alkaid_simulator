#!/usr/bin/env bash
#
# 用途：为包含未提交修改的工作树创建可恢复的 Git checkpoint。
#
# checkpoint 使用独立索引生成提交对象，再写入 refs/checkpoints/<名称>。
# 因此创建 checkpoint 不会改动当前索引、工作树或开发分支。默认只保存
# 已跟踪文件和未跟踪的文本文件，避免把海报、波形和其他大型二进制文件混入
# RTL 检查点。恢复操作必须显式给出文件路径，防止误覆盖无关修改。

set -euo pipefail

usage() {
    cat <<'EOF'
用法：
  git_worktree_checkpoint.sh create <名称> <说明文件|->
  git_worktree_checkpoint.sh list
  git_worktree_checkpoint.sh show <名称>
  git_worktree_checkpoint.sh restore <名称> -- <文件或目录>...

create 会将当前工作树保存到 refs/checkpoints/<名称>。说明文件应记录验证命令、
CoreMark、面积、时序和保留原因；文件内容会成为 checkpoint 提交说明。使用 - 时，
脚本从标准输入读取说明。

restore 只恢复命令行列出的路径到工作树，不修改暂存区，也不会删除未跟踪文件。
它会覆盖所列路径的未提交修改，执行前请先检查 git diff。
EOF
}

die() {
    printf '错误：%s\n' "$*" >&2
    exit 1
}

repo_root=$(git rev-parse --show-toplevel 2>/dev/null) || die '当前目录不在 Git 仓库中'
cd "$repo_root"

text_untracked_paths() {
    local path mime
    while IFS= read -r -d '' path; do
        mime=$(file --brief --mime-type -- "$path")
        case "$mime" in
            text/*|application/json|application/x-empty)
                printf '%s\0' "$path"
                ;;
        esac
    done < <(git ls-files --others --exclude-standard -z)
}

create_checkpoint() {
    local name=$1
    local note_file=$2
    local ref="refs/checkpoints/$name"
    local temporary_index tree commit path

    [[ $name =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || \
        die '名称只能包含字母、数字、点、下划线和连字符'
    if [[ $note_file != - ]]; then
        [[ -f $note_file ]] || die "找不到说明文件：$note_file"
    fi
    ! git show-ref --verify --quiet "$ref" || die "checkpoint 已存在：$ref"

    temporary_index=$(mktemp "$repo_root/.git/checkpoint-index.XXXXXX")
    trap 'rm -f "$temporary_index"' EXIT

    GIT_INDEX_FILE=$temporary_index git read-tree HEAD
    GIT_INDEX_FILE=$temporary_index git add -u -- .
    while IFS= read -r -d '' path; do
        GIT_INDEX_FILE=$temporary_index git add -- "$path"
    done < <(text_untracked_paths)

    tree=$(GIT_INDEX_FILE=$temporary_index git write-tree)
    if [[ $note_file == - ]]; then
        commit=$(git commit-tree "$tree" -p HEAD)
    else
        commit=$(git commit-tree "$tree" -p HEAD < "$note_file")
    fi
    git update-ref "$ref" "$commit"
    rm -f "$temporary_index"
    trap - EXIT

    printf '%s\n' "已创建 $ref"
    git show -s --format='commit=%H%nsubject=%s' "$ref"
}

restore_paths() {
    local name=$1
    shift
    local ref="refs/checkpoints/$name"

    [[ ${1:-} == -- ]] || die 'restore 后必须使用 -- 分隔名称和恢复路径'
    shift
    [[ $# -gt 0 ]] || die 'restore 至少需要一个文件或目录路径'
    git rev-parse --verify --quiet "$ref^{commit}" >/dev/null || \
        die "不存在 checkpoint：$ref"

    git restore --source="$ref" --worktree -- "$@"
    printf '已从 %s 恢复：\n' "$ref"
    printf '  %s\n' "$@"
}

command=${1:-}
case "$command" in
    create)
        [[ $# -eq 3 ]] || { usage >&2; exit 2; }
        create_checkpoint "$2" "$3"
        ;;
    list)
        [[ $# -eq 1 ]] || { usage >&2; exit 2; }
        git for-each-ref --sort=-committerdate \
            --format='%(refname:short) %(objectname:short) %(subject)' refs/checkpoints
        ;;
    show)
        [[ $# -eq 2 ]] || { usage >&2; exit 2; }
        git show -s "refs/checkpoints/$2"
        ;;
    restore)
        [[ $# -ge 4 ]] || { usage >&2; exit 2; }
        restore_paths "$2" "${@:3}"
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac
