#!/usr/bin/env bash
#
# Recreate the openshell dev sandbox from the config in this directory:
#   ./build-sandbox.sh [name] [extra sandbox create flags...]
#   IMAGE=devbox:abc1234 ./build-sandbox.sh probe
#
# The sandbox's home directory is /sandbox itself: the dotfiles repo is mounted
# read-only at /sandbox/dotfiles, project directories are mounted writable at
# their own /sandbox/<name>, and the image symlinks its config files out of the
# repo mount. dev-policy.yaml spells the same container paths. Everything is
# checked against everything else before anything is built, so a broken set
# never reaches a sandbox.
#
# Host paths appear only in the mount list below, as the @HOME@ token that this
# script substitutes — nothing machine-specific is committed. See the OpenShell
# section of the README for the assumptions.
set -euo pipefail

# Follow the symlink stow installed, so this works from ~/.config/openshell too.
cd "$(dirname "$(readlink -f "$0")")"

name="${1:-dev-sandbox}"     # keep in sync with SBX in .zshrc
if [[ $# -gt 0 ]]; then shift; fi
image="${IMAGE:-devbox:sandbox}"
policy="$PWD/dev-policy.yaml"

die() { echo "build-sandbox: $*" >&2; exit 1; }

[[ -f $policy ]] || die "run me from the dotfiles openshell dir ($policy missing)"

# $HOME is spliced into the mount JSON, so keep it inside a charset that cannot
# break the document.
[[ $HOME =~ ^/[A-Za-z0-9._/-]+$ ]] \
    || die "unsupported HOME: '$HOME' (want a plain path: ASCII letters, digits, . _ -)"

# The sandbox user is the node base image's (uid 1000), which writes the writable
# mounts — a different host uid means permission mismatches, not hard failures.
[[ "$(id -u)" == 1000 ]] \
    || echo "warning: host uid is $(id -u), not 1000 -> expect permission mismatches on the writable mounts" >&2

# Mounts are visibility, the policy is the permission boundary: don't mirror the
# policy's read/write split here. Landlock can only revoke, so a read_only mount
# would make a directory unwritable in a way the policy cannot undo.
# Quoted heredoc: @HOME@ is the only thing substituted, and never inside prose.
mounts_json=$(cat <<'JSON'
{ "docker": { "mounts": [
  { "type": "bind", "source": "@HOME@/dotfiles",          "target": "/sandbox/dotfiles",          "read_only": true },
  { "type": "bind", "source": "@HOME@/.gitconfig.local",  "target": "/sandbox/.gitconfig.local",  "read_only": true },
  { "type": "bind", "source": "@HOME@/dev",               "target": "/sandbox/dev",               "read_only": false },
  { "type": "bind", "source": "@HOME@/sbx",               "target": "/sandbox/sbx",               "read_only": false },
  { "type": "bind", "source": "@HOME@/.config/nixos",     "target": "/sandbox/.config/nixos",     "read_only": false }
] } }
JSON
)

# The two sets the checks run against: the host-relative sources and the
# container targets, extracted from the JSON rather than hand-typed twice.
to_path_set() {
    while IFS= read -r p; do printf '%s\n' "${p##*@HOME@/}"; done | sort -u
}
mount_sources=$(grep -oE '"@HOME@/[^"]+"' <<<"$mounts_json" | tr -d '"' | to_path_set)
mount_targets=$(grep -oE '"target": "[^"]+"' <<<"$mounts_json" | tr -d '"' | awk '{print $2}' | sort -u)

# --- every mount source must exist on the host. Docker turns a missing bind
# source into a root-owned empty directory at the target, which shows up in the
# sandbox as a project directory that is inexplicably empty — so name it up front.
while IFS= read -r rel; do
    [[ -e $HOME/$rel ]] \
        || die "missing mount source: $HOME/$rel — create it, or drop the entry from the mount list and $policy"
done <<<"$mount_sources"

# --- policy paths must be exactly the mount targets
policy_paths=$(grep -oE '^[[:space:]]*-[[:space:]]+/sandbox/[^[:space:]]+' "$policy" | awk '{print $2}' | sort -u) || true
[[ -n $policy_paths ]] || die "no /sandbox/... paths found in $policy"
if [[ $mount_targets != $policy_paths ]]; then
    diff <(printf '%s\n' "$mount_targets") <(printf '%s\n' "$policy_paths") || true
    die "the mount list and $policy name different paths ('<' mount only, '>' policy only)"
fi

# --- the image's symlinks must be covered by a mount, and the file must exist
# on the host. A symlink into a directory mount is allowed nested; into a file
# mount it must match exactly (a file has no children).
[[ -f Dockerfile.dev ]] || die "Dockerfile.dev missing next to $0"
dangling=(); absent=(); ln_count=0
while IFS= read -r line; do
    [[ $line == *'ln -s "/sandbox/'* ]] || continue
    ln_count=$((ln_count + 1))
    target=$(grep -oE '"[^"]+"' <<<"$line" | head -1 | tr -d '"')
    [[ -n $target ]] || die "cannot parse a symlink target from Dockerfile.dev: $line"
    covered=
    covered_host=
    for t in $mount_targets; do
        t_host="$HOME/${t#/sandbox/}"
        if [[ -d $t_host ]]; then
            [[ $target == "$t" || $target == "$t"/* ]] && covered=$t && covered_host=$t_host && break
        elif [[ $target == $t ]]; then
            covered=$t && covered_host=$t_host && break
        fi
    done
    if [[ -z $covered ]]; then
        dangling+=("$target")
        continue
    fi
    if [[ -d $covered_host && $target != $covered ]]; then
        host_file="$covered_host/${target#$covered/}"
    else
        host_file="$covered_host"
    fi
    [[ -e $host_file ]] || absent+=("$host_file")
done < Dockerfile.dev
[[ $ln_count -gt 0 ]] || die "no ln -s lines found in Dockerfile.dev — did you comment out the symlinks?"

if ((${#dangling[@]})); then
    echo "Dockerfile.dev symlinks into /sandbox, but no mount covers:" >&2
    printf '  %s\n' "${dangling[@]}" >&2
fi
if ((${#absent[@]})); then
    echo "Dockerfile.dev symlinks into /sandbox, but do not exist on the host:" >&2
    printf '  %s\n' "${absent[@]}" >&2
fi
if ((${#dangling[@]} + ${#absent[@]})); then exit 1; fi

mounts_json=${mounts_json//@HOME@/$HOME}

echo "==> building $image"
docker build -t "$image" -f Dockerfile.dev --build-arg "HOST_HOME=${HOME%/}" .

echo "==> deleting '$name' (no-op if it does not exist)"
# delete is async: it returns while cleanup is pending and the name stays
# reserved, so delete and re-check until the name is gone. Whether the name is
# still there is asked of the sandbox *list*, not read out of the delete
# command's message: that wording is the CLI's to change, and an
# unrecognised-but-successful message used to mean an endless retry loop.
openshell sandbox delete "$name" 2>&1 || true
for _ in {1..30}; do
    if ! list_out=$(openshell sandbox list 2>&1); then
        echo "cannot list sandboxes (gateway up?) — refusing to guess whether '$name' is gone:" >&2
        printf '%s\n' "$list_out" >&2
        exit 1
    fi
    if [[ $list_out != *"$name"* ]]; then break; fi
    openshell sandbox delete "$name" >/dev/null 2>&1 || true
    sleep 1
done
if [[ ${list_out:-} == *"$name"* ]]; then
    echo "sandbox '$name' is still listed after 30 checks; 'openshell sandbox list' says:" >&2
    printf '%s\n' "$list_out" >&2
    exit 1
fi

echo "==> creating '$name' from $image"
exec openshell sandbox create \
    --name "$name" \
    --from "$image" \
    --policy "$policy" \
    --driver-config-json "$mounts_json" \
    --detach \
    "$@"
