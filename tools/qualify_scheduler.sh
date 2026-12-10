#!/usr/bin/env bash
# Use the validated installation in the calling checkout.
set -euo pipefail

if [[ $# -lt 2 || $# -gt 3 || ! "$1" =~ ^[0-9a-f]{40}$ || ! "$2" =~ ^(small|primary)$ ]]; then
    echo 'usage: tools/qualify_scheduler.sh RTL_SHA PROFILE [DV_SHA]' >&2
    exit 2
fi

root=$(git rev-parse --show-toplevel)
cd "$root"
candidate=$1
profile=$2
dv=${3:-$(git rev-parse HEAD)}
[[ "$dv" =~ ^[0-9a-f]{40}$ ]]
git merge-base --is-ancestor "$dv" HEAD
git cat-file -e "$candidate^{commit}"
test -z "$(git status --porcelain)"
source .tools/activate.sh
make doctor

mkdir -p .build/runs/scheduler-evidence
evidence=$(mktemp -d "$root/.build/runs/scheduler-evidence/$profile.XXXXXXXX")
checkout=$(mktemp -d "$root/.build/scheduler-source.XXXXXXXX")

cleanup() {
    if [[ -d "$checkout/.build/runs/failures" ]]; then
        cp -a "$checkout/.build/runs/failures" "$evidence/"
    fi
    git -C "$root" worktree remove --force "$checkout"
}
trap cleanup EXIT

git worktree add --quiet --no-checkout --detach "$checkout" HEAD
git -C "$checkout" sparse-checkout set --no-cone '/*' '!/dv/designer/'
git -C "$checkout" restore --source=HEAD --staged --worktree .
git -C "$checkout" sparse-checkout reapply
resolution=none
if ! git -C "$checkout" merge-base --is-ancestor "$candidate" HEAD; then
    if ! git -C "$checkout" -c user.name='Scheduler qualification' \
        -c user.email='actions@users.noreply.github.com' merge --no-stat --no-ff --no-edit "$candidate"; then
        test "$(git -C "$checkout" diff --name-only --diff-filter=U)" = docs/bugs.md
        test -z "$(git -C "$checkout" ls-files -u -- docs/bugs.md | awk '$3 == 1')"
        git -C "$checkout" diff --cc -- docs/bugs.md > "$evidence/docs-bugs-conflict.diff"
        git -C "$checkout" checkout --ours -- docs/bugs.md
        git -C "$checkout" add docs/bugs.md
        git -C "$checkout" -c user.name='Scheduler qualification' \
            -c user.email='actions@users.noreply.github.com' commit --no-edit --no-stat
        resolution=docs/bugs.md:independent-defect-record
    fi
fi
test ! -e "$checkout/dv/designer"
{
    printf 'rtl=%s\ndv=%s\nprofile=%s\nresolution=%s\n' "$candidate" "$dv" "$profile" "$resolution"
    git -C "$checkout" show -s --format='effective_commit=%H%neffective_tree=%T%nparents=%P' HEAD
    git -C "$checkout" status --porcelain
} | tee "$evidence/source-identity.txt"

cd "$checkout"
options=(--candidate-sha "$candidate" --dv-sha "$dv" --profile "$profile" --output "$evidence")
if [[ -n "${SCHEDULER_WITNESS:-}" ]]; then
    python3 tools/run.py multi-egress-scheduler-candidate "${options[@]}" --witness "$SCHEDULER_WITNESS" --prune-builds
    exit
fi

formal_mode=${SCHEDULER_FORMAL_MODE:-}
if [[ -n "$formal_mode" && "$formal_mode" != focused ]]; then
    [[ "$profile" == small || "$formal_mode" == integration-prove ]]
    python3 tools/run.py multi-egress-scheduler-formal "${options[@]}" --formal-mode "$formal_mode" --timeout 3600
    exit
fi

status=0
simulation=(--jobs 2 --timeout 600 --prune-builds)
if [[ "$profile" == small ]]; then
    simulation+=(--mutations)
fi
python3 tools/run.py multi-egress-scheduler-candidate "${options[@]}" "${simulation[@]}" || status=1
if [[ "$profile" == small ]]; then
    formal=(--timeout 3600)
    if [[ "$formal_mode" == focused ]]; then
        formal=(--formal-mode focused --timeout 600)
    fi
    python3 tools/run.py multi-egress-scheduler-formal "${options[@]}" "${formal[@]}" || status=1
elif [[ "$formal_mode" == focused ]]; then
    python3 tools/run.py multi-egress-scheduler-formal "${options[@]}" \
        --formal-mode integration-prove --timeout 600 || status=1
fi
exit "$status"
