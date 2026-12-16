#!/bin/bash

# Git Auto-Pull Script
# Auto-discovers git repos in ~/Projects and ~/dotfiles
# Optional repos.conf for explicit branch overrides and additional repositories

usage() {
    cat <<'EOF'
Usage: pull.sh [--help]

Fetch and update configured and auto-discovered Git repositories.
EOF
}

case "${1:-}" in
    '') ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        printf 'Error: unknown option: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
esac

CONFIG_DIR="$HOME/.config/git-auto-pull"
CONFIG_FILE="$CONFIG_DIR/repos.conf"
LOG_FILE="$CONFIG_DIR/pull.log"
ERROR_LOG="$CONFIG_DIR/error.log"

if ! mkdir -p "$CONFIG_DIR"; then
    printf 'Error: unable to create log directory: %s\n' "$CONFIG_DIR" >&2
    exit 1
fi

export GIT_TERMINAL_PROMPT=0

# An unreachable host (work VPN off) is not a run failure. Each reachable probe
# refreshes a job record instead, and the heartbeat reports the host as stale
# once it has been unreachable for HOST_MAX_AGE_HOURS.
JOB_STATUS_BIN="${JOB_STATUS_BIN:-$HOME/.local/bin/job-status}"
HOST_MAX_AGE_HOURS=96
unreachable_skips=0

# Each diverged repo keeps a marker until a run sees it clean. publish_diverged lists
# them in the heartbeat's health status, already marked as alerted, so it never re-alerts.
DIVERGED_DIR="$CONFIG_DIR/diverged.d"
DIVERGED_RECORD="${JOB_STATUS_DIR:-$HOME/.local/state/jobs}/git-auto-pull-diverged"

diverged_marker() {
    printf '%s/%s' "$DIVERGED_DIR" "$(printf '%s %s' "$1" "$2" | cksum | cut -d' ' -f1)"
}

publish_diverged() {
    local marker repo branch list=""
    for marker in "$DIVERGED_DIR"/*; do
        [[ -f "$marker" ]] || continue
        read -r repo branch < "$marker"
        [[ -d "$repo/.git" ]] || { rm -f "$marker"; continue; }
        list="${list}${list:+, }${repo##*/} ($branch)"
    done
    if [[ -z "$list" ]]; then
        rm -f "$DIVERGED_RECORD.status" "$DIVERGED_RECORD.alerted"
        return 0
    fi
    mkdir -p "$(dirname "$DIVERGED_RECORD")"
    printf 'last_failure=%s\nreason=%s\n' "$(date +%s)" "$list; rebase by hand" > "$DIVERGED_RECORD.status"
    : > "$DIVERGED_RECORD.alerted"
}

notify_divergence() {
    local repo_path="$1" branch_name="$2" local_sha="$3" remote_sha="$4"
    local key="$repo_path $branch_name $local_sha $remote_sha" ops_bin="${OPS_BIN:-$HOME/.agents/ops/bin/ops}"
    local seen_dir="$CONFIG_DIR/diverged-notified.d" seen tmp
    seen="$seen_dir/$(printf '%s %s' "$repo_path" "$branch_name" | cksum | cut -d' ' -f1)"
    grep -qxF "$key" "$seen" 2>/dev/null && return 0
    [[ -x "$ops_bin" ]] || return 1
    local ahead behind
    ahead=$(git rev-list --count "$remote_sha..$local_sha")
    behind=$(git rev-list --count "$local_sha..$remote_sha")
    if "$ops_bin" notify "git-auto-pull: ${repo_path##*/} diverged" \
        "$branch_name: $ahead local, $behind remote commit(s). Rebase by hand: git -C $repo_path pull --rebase" --priority 4 >/dev/null 2>&1; then
        mkdir -p "$seen_dir"
        tmp=$(mktemp "$seen_dir/.seen.XXXXXX") || return 0
        printf '%s\n' "$key" > "$tmp"
        mv "$tmp" "$seen"
        return 0
    fi
    return 1
}

# An app that writes through a symlink (KDE autostart, for one) leaves
# ~/dotfiles dirty, and the fast-forward above carries on around it. Alert once
# per changed-file set after DIRTY_ALERT_AFTER seconds; a clean tree clears it.
check_dotfiles_dirty() {
    local repo="$HOME/dotfiles" state="$CONFIG_DIR/dotfiles-dirty"
    local ops_bin="${OPS_BIN:-$HOME/.agents/ops/bin/ops}" status now since notified sum files count
    [[ -d "$repo/.git" ]] || return 0
    status=$(git -C "$repo" status --porcelain 2>/dev/null) || return 0
    if [[ -z "$status" ]]; then
        rm -f "$state"
        return 0
    fi
    now=$(date +%s)
    [[ -f "$state" ]] || printf '%s new\n' "$now" > "$state"
    read -r since notified < "$state"
    (( now - since >= ${DIRTY_ALERT_AFTER:-7200} )) || return 0
    sum=$(printf '%s' "$status" | cksum | cut -d' ' -f1)
    [[ "$notified" == "$sum" ]] && return 0
    [[ -x "$ops_bin" ]] || return 0
    count=$(printf '%s\n' "$status" | wc -l | tr -d ' ')
    files=$(printf '%s\n' "$status" | cut -c4- | head -3 | paste -sd' ' -)
    if "$ops_bin" notify "git-auto-pull: dotfiles has uncommitted changes" \
        "$count file(s) uncommitted for $(( (now - since) / 3600 )) h on $(hostname -s): $files. Commit and push, or revert: git -C $repo status" >/dev/null 2>&1; then
        printf '%s %s\n' "$since" "$sum" > "$state"
        log_error "Dirty dotfiles alerted: $files"
    fi
}

timestamp() {
    date '+%Y-%m-%d %H:%M:%S'
}

# Keep each log under 5 MB. One .1 generation is enough for post-mortems;
# error.log reached 2.5 MB unbounded before this existed.
MAX_LOG_BYTES=5242880

rotate_log() {
    local file="$1" size
    [[ -f "$file" ]] || return 0
    size=$(wc -c < "$file" 2>/dev/null | tr -d ' ')
    [[ -z "$size" ]] && return 0
    if (( size > MAX_LOG_BYTES )); then
        mv -f "$file" "$file.1"
    fi
}

log_info() {
    echo "$(timestamp): $1" >> "$LOG_FILE"
}

log_error() {
    echo "$(timestamp): $1" >> "$ERROR_LOG"
}

# gitlab.com occasionally rejects a single SSH auth (Permission denied
# (publickey)) while the same key works seconds earlier and later.
REMOTE_RETRY_DELAY="${REMOTE_RETRY_DELAY:-10}"

git_remote() {
    git "$@" 2>&1 && return 0
    sleep "$REMOTE_RETRY_DELAY"
    git "$@" 2>&1
}

resolve_default_branch() {
    local repo_path="$1"
    local remote
    local head_output
    local branch_name

    remote=$(git -C "$repo_path" remote get-url origin 2>/dev/null || true)
    if [[ -z "$remote" ]]; then
        return 2
    fi

    if ! head_output=$(git_remote -C "$repo_path" ls-remote --symref origin HEAD); then
        log_error "Default branch lookup failed for $repo_path: $head_output"
        return 1
    fi

    branch_name=$(printf '%s\n' "$head_output" | sed -n 's/^ref: refs\/heads\/\([^[:space:]]*\)[[:space:]]HEAD$/\1/p' | head -n 1)
    if [[ -z "$branch_name" ]]; then
        log_error "Remote did not advertise a default branch for $repo_path"
        return 1
    fi

    printf '%s\n' "$branch_name"
}

# One reachability probe per remote host, cached. Without this, a run started
# while the VPN is down logs one authentication failure per repository, so a
# single condition that has nothing to do with any individual repo produces a
# dozen error lines. bash 3.2 has no associative arrays, hence parallel arrays.
PROBE_HOSTS=()
PROBE_RESULTS=()

remote_host() {
    local url="$1"
    case "$url" in
        *://*) printf '%s\n' "$url" | sed -e 's|^[^:]*://||' -e 's|^[^@]*@||' -e 's|[:/].*$||' ;;
        *@*:*) printf '%s\n' "$url" | sed -e 's|^[^@]*@||' -e 's|:.*$||' ;;
        *)     printf '%s\n' "" ;;
    esac
}

host_is_reachable() {
    local host="$1" repo="$2" i

    for (( i = 0; i < ${#PROBE_HOSTS[@]}; i++ )); do
        if [[ "${PROBE_HOSTS[$i]}" == "$host" ]]; then
            [[ "${PROBE_RESULTS[$i]}" == ok ]] && return 0
            return 1
        fi
    done

    if GIT_TERMINAL_PROMPT=0 git -C "$repo" ls-remote origin HEAD >/dev/null 2>&1; then
        PROBE_HOSTS[${#PROBE_HOSTS[@]}]="$host"
        PROBE_RESULTS[${#PROBE_RESULTS[@]}]="ok"
        if [[ -x "$JOB_STATUS_BIN" ]]; then
            "$JOB_STATUS_BIN" ok "git-auto-pull-$host" --max-age "$HOST_MAX_AGE_HOURS" >/dev/null 2>&1 \
                || log_error "Unable to record reachability of $host"
        fi
        return 0
    fi

    PROBE_HOSTS[${#PROBE_HOSTS[@]}]="$host"
    PROBE_RESULTS[${#PROBE_RESULTS[@]}]="down"
    log_error "Skipped all $host repositories: probe via $repo failed (VPN down or host unreachable)"
    return 1
}

repo_is_scheduled() {
    local repo_path="$1"
    local scheduled_path

    for scheduled_path in "${REPO_PATHS[@]}"; do
        [[ "$scheduled_path" == "$repo_path" ]] && return 0
    done

    return 1
}

schedule_repo() {
    local repo_path="$1" branch_name="$2"

    REPO_PATHS[${#REPO_PATHS[@]}]="$repo_path"
    REPO_BRANCHES[${#REPO_BRANCHES[@]}]="$branch_name"
}

process_repo() {
    local repo_path="$1" branch_name="$2"

    if ! cd "$repo_path"; then
        log_error "Unable to enter repository $repo_path"
        return 1
    fi

    local remote
    remote=$(git remote get-url origin 2>/dev/null || true)
    if [[ -z "$remote" ]]; then
        log_error "No origin remote configured for $repo_path"
        return 1
    fi

    local fetch_output
    if ! fetch_output=$(git_remote fetch --quiet origin "$branch_name"); then
        log_error "Fetch failed for $repo_path ($branch_name): $fetch_output"
        return 1
    fi

    local LOCAL REMOTE
    LOCAL=$(git rev-parse --verify --quiet "refs/heads/$branch_name" 2>/dev/null || true)
    REMOTE=$(git rev-parse --verify --quiet "refs/remotes/origin/$branch_name" 2>/dev/null || true)

    if [[ -z "$REMOTE" ]]; then
        log_error "Unable to resolve remote ref for $repo_path ($branch_name)"
        return 1
    fi

    rm -f "$(diverged_marker "$repo_path" "$branch_name")"

    if [[ -z "$LOCAL" ]]; then
        if git update-ref "refs/heads/$branch_name" "$REMOTE" 2>/dev/null; then
            log_info "Created local branch $branch_name for $repo_path"
        else
            log_error "Failed to create local branch $branch_name for $repo_path"
            return 1
        fi
        return
    fi

    if [[ "$LOCAL" != "$REMOTE" ]]; then
        if git merge-base --is-ancestor "$LOCAL" "$REMOTE"; then
            local current_branch
            current_branch=$(git symbolic-ref --quiet --short HEAD 2>/dev/null || true)
            if [[ "$current_branch" == "$branch_name" ]]; then
                local merge_output
                if merge_output=$(git merge --ff-only --quiet "origin/$branch_name" 2>&1); then
                    log_info "Updated $repo_path ($branch_name)"
                else
                    log_error "Fast-forward failed for $repo_path ($branch_name): $merge_output"
                    return 1
                fi
            elif git worktree list --porcelain | grep -qxF "branch refs/heads/$branch_name"; then
                log_error "Skipped $repo_path ($branch_name): checked out in another worktree"
            elif git update-ref "refs/heads/$branch_name" "$REMOTE" "$LOCAL" 2>/dev/null; then
                log_info "Updated $repo_path ($branch_name)"
            else
                log_error "Failed to update branch ref for $repo_path ($branch_name)"
                return 1
            fi
        else
            local merge_base_status=$?
            if (( merge_base_status == 1 )) && git merge-base --is-ancestor "$REMOTE" "$LOCAL"; then
                log_info "Skipped $repo_path ($branch_name): $(git rev-list --count "$REMOTE..$LOCAL") unpushed local commit(s)"
            elif (( merge_base_status == 1 )); then
                log_error "Skipped diverged branch for $repo_path ($branch_name)"
                mkdir -p "$DIVERGED_DIR"
                printf '%s %s\n' "$repo_path" "$branch_name" > "$(diverged_marker "$repo_path" "$branch_name")"
                # An alerted divergence passes the run, so the heartbeat does not repeat the alert.
                notify_divergence "$repo_path" "$branch_name" "$LOCAL" "$REMOTE"
            else
                log_error "Unable to compare branches for $repo_path ($branch_name)"
                return 1
            fi
        fi
    fi
}

# Load explicit configuration first so it overrides auto-discovery and prevents
# the same repository from being processed twice.
run_status=0
setup_failures=0
rotate_log "$LOG_FILE"
rotate_log "$ERROR_LOG"
log_info "Starting git auto-pull"

REPO_PATHS=()
REPO_BRANCHES=()

if [[ -f "$CONFIG_FILE" ]]; then
    while IFS=':' read -r repo_path branch_name; do
        [[ -z "$repo_path" ]] && continue
        [[ "$repo_path" =~ ^[[:space:]]*# ]] && continue

        repo_path=$(echo "$repo_path" | xargs)
        repo_path="${repo_path/#\~/$HOME}"
        repo_path="${repo_path%/}"
        branch_name=$(echo "$branch_name" | xargs)
        [[ -z "$branch_name" ]] && {
            log_error "Missing configured branch for $repo_path"
            run_status=1
            setup_failures=$((setup_failures + 1))
            continue
        }

        if [[ ! -d "$repo_path/.git" ]]; then
            log_error "Configured repository not found: $repo_path"
            run_status=1
            setup_failures=$((setup_failures + 1))
            continue
        fi

        cfg_remote=$(git -C "$repo_path" remote get-url origin 2>/dev/null || true)
        cfg_host=$(remote_host "$cfg_remote")
        if [[ -n "$cfg_host" ]] && ! host_is_reachable "$cfg_host" "$repo_path"; then
            unreachable_skips=$((unreachable_skips + 1))
            continue
        fi

        if repo_is_scheduled "$repo_path"; then
            log_error "Duplicate repository configuration ignored for $repo_path"
            run_status=1
            setup_failures=$((setup_failures + 1))
            continue
        fi

        schedule_repo "$repo_path" "$branch_name"
    done < "$CONFIG_FILE"
fi

# Auto-discover repos in ~/Projects and ~/dotfiles. Auto-discovered repositories
# follow the remote's advertised default branch, never the checked-out branch.
for d in "$HOME/Projects"/*/; do
    [[ -d "${d}.git" ]] || continue
    repo="${d%/}"
    repo_is_scheduled "$repo" && continue

    disc_remote=$(git -C "$repo" remote get-url origin 2>/dev/null || true)
    [[ -z "$disc_remote" ]] && continue
    disc_host=$(remote_host "$disc_remote")
    if [[ -n "$disc_host" ]] && ! host_is_reachable "$disc_host" "$repo"; then
        unreachable_skips=$((unreachable_skips + 1))
        continue
    fi

    if branch=$(resolve_default_branch "$repo"); then
        [[ -n "$branch" ]] && schedule_repo "$repo" "$branch"
    else
        lookup_status=$?
        if (( lookup_status != 2 )); then
            run_status=1
            setup_failures=$((setup_failures + 1))
        fi
    fi
done

if [[ -d "$HOME/dotfiles/.git" ]]; then
    repo="$HOME/dotfiles"
    if ! repo_is_scheduled "$repo"; then
        dot_remote=$(git -C "$repo" remote get-url origin 2>/dev/null || true)
        dot_host=$(remote_host "$dot_remote")
        if [[ -z "$dot_host" ]] || host_is_reachable "$dot_host" "$repo"; then
            if branch=$(resolve_default_branch "$repo"); then
                [[ -n "$branch" ]] && schedule_repo "$repo" "$branch"
            else
                lookup_status=$?
                if (( lookup_status != 2 )); then
                    run_status=1
                    setup_failures=$((setup_failures + 1))
                fi
            fi
        else
            unreachable_skips=$((unreachable_skips + 1))
        fi
    fi
fi

pids=()
repo_count=${#REPO_PATHS[@]}
log_info "Scheduled git auto-pull: repositories=$repo_count setup_failures=$setup_failures unreachable_skips=$unreachable_skips"

for i in "${!REPO_PATHS[@]}"; do
    process_repo "${REPO_PATHS[$i]}" "${REPO_BRANCHES[$i]}" &
    pids[${#pids[@]}]=$!
done

completed_count=0
failed_count=0
for pid in "${pids[@]}"; do
    if wait "$pid"; then
        :
    else
        failed_count=$((failed_count + 1))
    fi
    completed_count=$((completed_count + 1))
done

if (( failed_count > 0 )); then
    run_status=1
fi

check_dotfiles_dirty
publish_diverged

log_info "Completed git auto-pull: repositories=$completed_count/$repo_count setup_failures=$setup_failures repo_failures=$failed_count unreachable_skips=$unreachable_skips status=$run_status"
exit "$run_status"
