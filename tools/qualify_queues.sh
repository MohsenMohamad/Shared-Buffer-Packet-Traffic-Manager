#!/usr/bin/env bash
# Run from the validated repository checkout. Only build in isolated worktrees.
set -euo pipefail
if [[ $# != 2 || ! "$1" =~ ^[0-9a-f]{40}$ || ! "$2" =~ ^[0-9a-f]{40}$ ]]; then
    echo 'usage: tools/qualify_queues.sh FROZEN_PREPARATION_SHA RTL_SHA' >&2
    exit 2
fi

root=$(git rev-parse --show-toplevel)
cd "$root"
freeze=$1
rtl=$2
dv=$(git rev-parse HEAD)
git cat-file -e "$freeze^{commit}"
git merge-base --is-ancestor "$freeze" "$dv"
git cat-file -e "$rtl^{commit}"

source .tools/activate.sh
mkdir -p .build/queue-evidence
evidence=$(mktemp -d "$root/.build/queue-evidence/queue-qualification.XXXXXXXX")
checkout=$(mktemp -d "$root/.build/queue-source.XXXXXXXX")
trap 'git worktree remove --force "$checkout" >/dev/null 2>&1 || true' EXIT
git worktree add --quiet --no-checkout --detach "$checkout" "$dv"
# Exclude the RTL owner's independent source set from this worktree.
git -C "$checkout" sparse-checkout set --no-cone '/*' '!/dv/designer/'
git -C "$checkout" reset --quiet --hard "$dv"
if ! git merge-base --is-ancestor "$rtl" "$dv"; then
    git -C "$checkout" -c user.name='Queue qualification' \
        -c user.email='actions@users.noreply.github.com' merge --no-ff --quiet --no-edit "$rtl"
fi
{
    printf 'preparation=%s\nrtl=%s\ndv=%s\n' "$freeze" "$rtl" "$dv"
    git -C "$checkout" show -s --format='effective_commit=%H%neffective_tree=%T%nparents=%P' HEAD
} | tee "$evidence/source-identity.txt"
test ! -e "$checkout/dv/designer"

cd "$checkout"
options="--candidate-revision $rtl --preparation-revision $freeze --output $evidence"
status=0
make multi-egress-queues-candidate JOBS=2 RUN_ARGS="$options --mutations --prune-builds" || status=1
make multi-egress-queues-formal RUN_ARGS="$options --timeout 480" || status=1
exit "$status"
