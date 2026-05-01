#!/usr/bin/env zsh
# sidecar_to_dialog.zsh
#
# Tail Microsoft Intune Sidecar (IntuneMDMDaemon) log files in real-time and
# emit swiftDialog command-file entries (listitem updates) for each app and
# script policy event: queued, downloading, success, fail.
#
# Output is written to "Dialog.log" inside the same folder as the sidecar
# logs. Launch swiftDialog separately and point it at that command file:
#
#   sudo dialog --title "Intune Activity" \
#               --commandfile /Library/Logs/Microsoft/Intune/Dialog.log \
#               --listitem "Waiting for activity..."
#
# Designed for deployment via Intune as a "Shell Script" (Run as root: Yes).
# Intune does not support command-line arguments, so behaviour is controlled
# entirely by the variables in the CONFIGURATION section below.
#
#==============================================================================
# CONFIGURATION
#==============================================================================
#
# MODE
#   What this script should do when run. Edit this single value to switch
#   behaviour for an Intune deployment.
#
#     "install"   (default)
#         Copy this script to INSTALL_DIR, write a LaunchDaemon plist, and
#         bootstrap it so the converter runs at every boot. The daemon will
#         self-remove after MAX_LAUNCHES boots. This is the value you want
#         when deploying via Intune.
#
#     "uninstall"
#         Bootout the LaunchDaemon and delete INSTALL_DIR + plist. Deploy
#         the script with MODE="uninstall" via Intune to forcibly remove it
#         from a fleet of Macs.
#
#     "run"
#         Run the converter once in the foreground (does NOT increment the
#         launch counter). Useful for ad-hoc testing from a terminal. The
#         installed LaunchDaemon invokes the script with MODE overridden to
#         "daemon-run" via its environment.
#
#     "status"
#         Print the current install state and launch counter and exit.
#
# MAX_LAUNCHES
#   Number of boots the LaunchDaemon will run for before self-uninstalling.
#   Designed for the early Intune-onboarding window only — long enough to
#   cover a few crashes/reboots during initial setup, short enough that the
#   converter does not haunt the Mac forever. Default: 10.
#
# LOG_DIR
#   Folder containing the IntuneMDMDaemon *.log files to tail, and where
#   Dialog.log will be written. Default: /Library/Logs/Microsoft/Intune.
#
# MONITOR_SCOPE
#   Which classes of Intune policy events to surface in the dialog.
#     "both"    (default) – emit list items for both app and script policies
#     "apps"    – emit list items only for app-install policies
#     "scripts" – emit list items only for script / custom-attribute policies
#
# DAEMON_LABEL / INSTALL_DIR
#   Where the LaunchDaemon plist and the installed copy of this script live.
#   Change these only if you need to avoid a clash with another deployment.
#
#==============================================================================

MODE="install"
MAX_LAUNCHES=10
LOG_DIR="/Library/Logs/Microsoft/Intune"
MONITOR_SCOPE="both"

DAEMON_LABEL="com.intune.sidecartodialog"
INSTALL_DIR="/Library/Management/SidecarToDialog"

#==============================================================================
# End of configuration. Do not edit below this line for normal deployments.
#==============================================================================

emulate -L zsh
setopt extended_glob nullglob pipe_fail

# Allow environment variables to override the configuration above. This is
# how the LaunchDaemon plist forces MODE="daemon-run" without touching the
# installed script. It also lets you do `MODE=uninstall sudo ./...` ad-hoc.
MODE="${SIDECAR_MODE:-$MODE}"
MAX_LAUNCHES="${SIDECAR_MAX_LAUNCHES:-$MAX_LAUNCHES}"
LOG_DIR="${SIDECAR_LOG_DIR:-$LOG_DIR}"
MONITOR_SCOPE="${SIDECAR_MONITOR_SCOPE:-$MONITOR_SCOPE}"

case "$MONITOR_SCOPE" in
    apps|scripts|both) ;;
    *)
        print -u2 "Error: invalid MONITOR_SCOPE='$MONITOR_SCOPE' (expected apps|scripts|both)."
        exit 2 ;;
esac

#------------------------------------------------------------------------------
# Derived paths
#------------------------------------------------------------------------------

DAEMON_PLIST="/Library/LaunchDaemons/${DAEMON_LABEL}.plist"
INSTALLED_SCRIPT="${INSTALL_DIR}/sidecar_to_dialog.zsh"
COUNTER_FILE="${INSTALL_DIR}/launch_count"
DAEMON_STDOUT="${INSTALL_DIR}/sidecar_to_dialog.out.log"
DAEMON_STDERR="${INSTALL_DIR}/sidecar_to_dialog.err.log"
ICON_DIR="${INSTALL_DIR}/icons"
ICON_PKG="${ICON_DIR}/pkg.png"
ICON_SCRIPT="${ICON_DIR}/script.png"

#------------------------------------------------------------------------------
# Embedded icon resources
#------------------------------------------------------------------------------
# Two PNGs (128x128, palette-compressed) are stored here as base64 so the
# script is fully self-contained — Intune cannot deliver loose image files
# alongside a shell-script payload. They are decoded into ICON_DIR on first
# run and referenced by absolute path from the swiftDialog list-item adds.
#
# To replace an icon:
#   sips -Z 128 src.png --out small.png && pngquant --quality=70-85 --strip \
#     --speed=1 --force --output q.png small.png
#   base64 -i q.png | fold -w 76
# Then paste the wrapped output between the heredoc markers below.

ICON_PKG_B64=$(cat <<'PKG_PNG_B64'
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
PKG_PNG_B64
)

ICON_SCRIPT_B64=$(cat <<'SCRIPT_PNG_B64'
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
SCRIPT_PNG_B64
)

#------------------------------------------------------------------------------
# Install / uninstall / status implementations
#------------------------------------------------------------------------------

require_root() {
    if [[ $EUID -ne 0 ]]; then
        print -u2 "Error: MODE=$1 requires root. Re-run with sudo (or deploy via Intune as root)."
        exit 1
    fi
}

# Decode the embedded base64 PNGs into ICON_DIR. Idempotent: safe to call on
# every converter start; only writes files when their bytes are missing or
# differ from the embedded payload (so a script update refreshes the icons
# automatically). Failures are non-fatal — list items will simply render
# without an icon if decoding cannot be done.
install_icons() {
    mkdir -p "$ICON_DIR" 2>/dev/null || return 0
    local kind src out tmp
    for kind in pkg script; do
        if [[ "$kind" == "pkg" ]]; then
            src="$ICON_PKG_B64"; out="$ICON_PKG"
        else
            src="$ICON_SCRIPT_B64"; out="$ICON_SCRIPT"
        fi
        tmp="${out}.tmp.$$"
        if print -r -- "$src" | base64 --decode > "$tmp" 2>/dev/null && [[ -s "$tmp" ]]; then
            if [[ ! -f "$out" ]] || ! cmp -s "$tmp" "$out"; then
                mv -f "$tmp" "$out"
                chmod 644 "$out" 2>/dev/null
            else
                rm -f "$tmp"
            fi
        else
            rm -f "$tmp"
        fi
    done
}

cmd_install() {
    require_root install

    print "Installing sidecar_to_dialog as LaunchDaemon ${DAEMON_LABEL}"
    mkdir -p "$INSTALL_DIR"

    # Write the runtime to disk from the embedded heredoc. We do NOT copy
    # ourselves (cp "$0" "$INSTALLED_SCRIPT") because Intune's macOS Sidecar
    # agent streams scripts from a sqlite store rather than persisting them
    # at a stable on-disk path — $0 / ${(%):-%x} can resolve to a pipe fd
    # or a temp file that has already been removed, so the cp would silently
    # write zero bytes and the LaunchDaemon would fail with exit 127 on the
    # next boot. emit_runtime() is a literal heredoc inside this wrapper, so
    # it works regardless of how the wrapper itself was delivered.
    if ! emit_runtime > "$INSTALLED_SCRIPT"; then
        print -u2 "FATAL: failed to write runtime to '$INSTALLED_SCRIPT'."
        exit 1
    fi
    if [[ ! -s "$INSTALLED_SCRIPT" ]]; then
        print -u2 "FATAL: runtime at '$INSTALLED_SCRIPT' is empty."
        exit 1
    fi
    chown root:wheel "$INSTALLED_SCRIPT"
    chmod 755 "$INSTALLED_SCRIPT"

    # Decode the embedded list-item icons up-front so they are present as
    # soon as the LaunchDaemon (or swiftDialog itself) needs them.
    install_icons
    [[ -d "$ICON_DIR" ]] && chown -R root:wheel "$ICON_DIR"

    # Reset the launch counter so a fresh install always gets MAX_LAUNCHES.
    print "0" > "$COUNTER_FILE"
    chmod 644 "$COUNTER_FILE"

    cat > "$DAEMON_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${DAEMON_LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/zsh</string>
        <string>${INSTALLED_SCRIPT}</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
    <key>StandardOutPath</key>
    <string>${DAEMON_STDOUT}</string>
    <key>StandardErrorPath</key>
    <string>${DAEMON_STDERR}</string>
    <key>EnvironmentVariables</key>
    <dict>
        <key>SIDECAR_MODE</key>
        <string>daemon-run</string>
        <key>SIDECAR_MAX_LAUNCHES</key>
        <string>${MAX_LAUNCHES}</string>
        <key>SIDECAR_LOG_DIR</key>
        <string>${LOG_DIR}</string>
        <key>SIDECAR_MONITOR_SCOPE</key>
        <string>${MONITOR_SCOPE}</string>
        <key>SIDECAR_INSTALL_DIR</key>
        <string>${INSTALL_DIR}</string>
        <key>SIDECAR_DAEMON_LABEL</key>
        <string>${DAEMON_LABEL}</string>
    </dict>
</dict>
</plist>
PLIST
    chown root:wheel "$DAEMON_PLIST"
    chmod 644 "$DAEMON_PLIST"

    # bootstrap (idempotent: bootout first, ignore errors)
    launchctl bootout system "$DAEMON_PLIST" 2>/dev/null
    if launchctl bootstrap system "$DAEMON_PLIST"; then
        print "Installed. Will run at every boot for the next ${MAX_LAUNCHES} boots,"
        print "then self-uninstall."
    else
        print -u2 "Error: launchctl bootstrap failed."
        exit 1
    fi
}

cmd_uninstall() {
    require_root uninstall
    print "Uninstalling sidecar_to_dialog…"
    launchctl bootout system "$DAEMON_PLIST" 2>/dev/null
    rm -f "$DAEMON_PLIST"
    rm -rf "$INSTALL_DIR"
    print "Removed ${DAEMON_PLIST} and ${INSTALL_DIR}."
}

cmd_status() {
    local count=0
    [[ -f "$COUNTER_FILE" ]] && count="$(<"$COUNTER_FILE")"
    print "MODE             $MODE"
    print "MONITOR_SCOPE    $MONITOR_SCOPE"
    print "Daemon plist     $DAEMON_PLIST $([[ -f $DAEMON_PLIST ]] && print '(present)' || print '(absent)')"
    print "Installed script $INSTALLED_SCRIPT $([[ -f $INSTALLED_SCRIPT ]] && print '(present)' || print '(absent)')"
    print "Launch count     ${count} / ${MAX_LAUNCHES}"
    if launchctl print "system/${DAEMON_LABEL}" >/dev/null 2>&1; then
        print "launchctl status loaded"
    else
        print "launchctl status not loaded"
    fi
}

# Self-uninstall: remove plist + install dir, then exit. Called when the
# launch counter exceeds MAX_LAUNCHES. Because we may currently be running
# *as* the daemon, we schedule the deletions in a backgrounded subshell that
# survives our exit.
self_uninstall() {
    print "sidecar_to_dialog: launch count exceeded MAX_LAUNCHES (${MAX_LAUNCHES}); self-uninstalling."
    (
        sleep 2
        launchctl bootout system "$DAEMON_PLIST" 2>/dev/null
        rm -f "$DAEMON_PLIST"
        rm -rf "$INSTALL_DIR"
    ) &!
}

#------------------------------------------------------------------------------
# Embedded runtime
#------------------------------------------------------------------------------
# emit_runtime cats a complete, self-contained zsh runtime to stdout. This is
# what cmd_install writes to $INSTALLED_SCRIPT, and what the run / daemon-run
# dispatch pipes through `zsh -s` for ad-hoc invocation. Defining the runtime
# inside this wrapper as a heredoc (rather than copying $0 to disk) means the
# install does not depend on Intune leaving an on-disk copy of the wrapper at
# any specific path — Intune's macOS Sidecar agent streams scripts from a
# sqlite store, so $0 / ${(%):-%x} cannot be relied upon.
#
# All configuration the runtime needs comes from environment variables set
# either by the LaunchDaemon plist (cmd_install writes them) or by the
# wrapper before invoking emit_runtime ad-hoc (see the dispatch below).

emit_runtime() {
    cat <<'RUNTIME_EOF'
#!/usr/bin/env zsh
# sidecar_to_dialog runtime — generated by scr-utl-101-sidecar-to-dialog.zsh
# (do not edit; regenerate by re-running the wrapper with MODE=install).

emulate -L zsh
setopt extended_glob nullglob pipe_fail

LOG_DIR="${SIDECAR_LOG_DIR:?SIDECAR_LOG_DIR required}"
MAX_LAUNCHES="${SIDECAR_MAX_LAUNCHES:-10}"
MONITOR_SCOPE="${SIDECAR_MONITOR_SCOPE:-both}"
INSTALL_DIR="${SIDECAR_INSTALL_DIR:-/Library/Management/SidecarToDialog}"
DAEMON_LABEL="${SIDECAR_DAEMON_LABEL:-com.intune.sidecartodialog}"
RUN_MODE="${SIDECAR_MODE:-run}"

DAEMON_PLIST="/Library/LaunchDaemons/${DAEMON_LABEL}.plist"
COUNTER_FILE="${INSTALL_DIR}/launch_count"
ICON_DIR="${INSTALL_DIR}/icons"
ICON_PKG="${ICON_DIR}/pkg.png"
ICON_SCRIPT="${ICON_DIR}/script.png"

case "$MONITOR_SCOPE" in
    apps|scripts|both) ;;
    *) print -u2 "Error: invalid MONITOR_SCOPE='$MONITOR_SCOPE'"; exit 2 ;;
esac

if [[ ! -d "$LOG_DIR" ]]; then
    print -u2 "Error: log folder '$LOG_DIR' does not exist."
    exit 1
fi

DIALOG_LOG="$LOG_DIR/Dialog.log"

# Make sure the command file exists and is world-writable. We do NOT
# truncate here — the onboarding launcher truncates it just before
# launching swiftDialog so the dialog's tail starts from a known position.
# Truncating here would race with the launcher and could wipe items the
# previous sidecar instance had already emitted.
[[ -e "$DIALOG_LOG" ]] || : > "$DIALOG_LOG"
chmod 666 "$DIALOG_LOG" 2>/dev/null

print "sidecar_to_dialog: watching $LOG_DIR"
print "sidecar_to_dialog: writing  $DIALOG_LOG"
print "sidecar_to_dialog: scope    $MONITOR_SCOPE"

# Remove the onboarding launcher's "Microsoft Intune — Connecting…"
# placeholder if it was added at dialog launch. swiftDialog silently
# ignores deletes for unknown titles, so this is safe even when the
# launcher is not running.
print -r -- "listitem: title: Microsoft Intune, delete:" >> "$DIALOG_LOG"

# Self-uninstall (called when launch count exceeds MAX_LAUNCHES).
self_uninstall() {
    print "sidecar_to_dialog: launch count exceeded MAX_LAUNCHES (${MAX_LAUNCHES}); self-uninstalling."
    (
        sleep 2
        launchctl bootout system "$DAEMON_PLIST" 2>/dev/null
        rm -f "$DAEMON_PLIST"
        rm -rf "$INSTALL_DIR"
    ) &!
}

if [[ "$RUN_MODE" == "daemon-run" ]]; then
    mkdir -p "$INSTALL_DIR"
    typeset -i count=0
    [[ -f "$COUNTER_FILE" ]] && count="$(<"$COUNTER_FILE")"
    count=$((count + 1))
    print "$count" > "$COUNTER_FILE"
    print "sidecar_to_dialog: launch ${count} of ${MAX_LAUNCHES}"
    if (( count > MAX_LAUNCHES )); then
        self_uninstall
        exit 0
    fi
fi

#------------------------------------------------------------------------------
# Helpers to write swiftDialog commands
#------------------------------------------------------------------------------

typeset -gA SEEN_ITEM
typeset -gA LAST_STATE
typeset -gA POLICY_NAME

dialog_cmd() {
    print -r -- "$1" >> "$DIALOG_LOG"
}

ensure_item() {
    local title="$1" kind="${2:-app}" st="${3:-pending}" stext="${4:-Queued}"
    if [[ -z "${SEEN_ITEM[$title]:-}" ]]; then
        local icon
        case "$kind" in
            script) icon="$ICON_SCRIPT" ;;
            *)      icon="$ICON_PKG" ;;
        esac
        if [[ -n "$icon" && -f "$icon" ]]; then
            dialog_cmd "listitem: add, title: ${title}, icon: ${icon}, status: ${st}, statustext: ${stext}"
        else
            dialog_cmd "listitem: add, title: ${title}, status: ${st}, statustext: ${stext}"
        fi
        SEEN_ITEM[$title]=1
        LAST_STATE[$title]="${st}|${stext}"
    fi
}

update_item() {
    local title="$1" kind="$2" st="$3" stext="$4" key
    ensure_item "$title" "$kind" "$st" "$stext"
    key="${st}|${stext}"
    [[ "${LAST_STATE[$title]:-}" == "$key" ]] && return
    dialog_cmd "listitem: title: ${title}, status: ${st}, statustext: ${stext}"
    LAST_STATE[$title]="$key"
}

extract_field() {
    local line="$1" field="$2"
    print -r -- "$line" | sed -nE "s/.*${field}: ([^,]*).*/\1/p"
}

#------------------------------------------------------------------------------
# Main parser
#------------------------------------------------------------------------------

process_line() {
    local line="$1"

    case "$line" in
        '==> '*' <==') return ;;
        '') return ;;
    esac

    if [[ "$MONITOR_SCOPE" != "both" ]]; then
        case "$line" in
            *"| AppPolicyHandler |"*|*"| AppDetector |"*|*"| AppInstallManager |"*|*"| AppBinaryDownloader |"*)
                [[ "$MONITOR_SCOPE" == "scripts" ]] && return ;;
            *"| ScriptPolicyRunner |"*)
                [[ "$MONITOR_SCOPE" == "apps" ]] && return ;;
        esac
    fi

    # ----- App policy events ------------------------------------------------
    if [[ "$line" == *"| AppPolicyHandler | Handling app policy."* ]]; then
        local name pid
        name="$(extract_field "$line" "AppName")"
        pid="$(extract_field "$line" "PolicyID")"
        [[ -n "$pid" && -n "$name" ]] && POLICY_NAME[$pid]="$name"
        [[ -n "$name" ]] && ensure_item "$name" "app" "pending" "Queued"
        return
    fi

    if [[ "$line" == *"| AppDetector | Detecting app with specific bundle ID."* ]]; then
        local name pid
        name="$(extract_field "$line" "AppName")"
        pid="$(extract_field "$line" "PolicyID")"
        [[ -n "$pid" && -n "$name" ]] && POLICY_NAME[$pid]="$name"
        [[ -n "$name" ]] && ensure_item "$name" "app" "pending" "Queued"
        return
    fi

    if [[ "$line" == *"| AppInstallManager | App policy execution plan:"* ]]; then
        local name; name="$(extract_field "$line" "AppName")"
        [[ -n "$name" ]] && update_item "$name" "app" "pending" "Queued for install"
        return
    fi

    if [[ "$line" == *"| AppInstallManager | App is not required to be installed"* ]]; then
        local name; name="$(extract_field "$line" "AppName")"
        [[ -n "$name" ]] && update_item "$name" "app" "success" "Already installed"
        return
    fi

    if [[ "$line" == *"| AppInstallManager | Starting app installation"* ]]; then
        local name; name="$(extract_field "$line" "AppName")"
        [[ -n "$name" ]] && update_item "$name" "app" "wait" "Installing…"
        return
    fi

    if [[ "$line" == *"| AppBinaryDownloader | Starting app binary download"* ]]; then
        local name size; name="$(extract_field "$line" "AppName")"
        size="$(extract_field "$line" "Size")"
        if [[ -n "$name" ]]; then
            local txt="Downloading…"
            [[ -n "$size" ]] && txt="Downloading ($(printf '%.1f' $((size/1048576.0))) MB)…"
            update_item "$name" "app" "progress" "$txt"
        fi
        return
    fi

    if [[ "$line" == *"| AppBinaryDownloader | Successfully downloaded app binary content."* ]]; then
        local name; name="$(extract_field "$line" "AppName")"
        [[ -n "$name" ]] && update_item "$name" "app" "wait" "Downloaded, installing…"
        return
    fi

    if [[ "$line" == *"| AppInstallManager | Successfully installed all apps"* ]]; then
        local name; name="$(extract_field "$line" "AppName")"
        [[ -n "$name" ]] && update_item "$name" "app" "success" "Installed"
        return
    fi

    if [[ "$line" == *"| AppInstallManager |"*[Ff]ailed* \
       || "$line" == *"| AppBinaryDownloader |"*[Ff]ailed* \
       || "$line" == *"EnforcementState: Failure"* ]]; then
        local name; name="$(extract_field "$line" "AppName")"
        [[ -n "$name" ]] && update_item "$name" "app" "fail" "Failed"
        return
    fi

    # ----- Script policy events --------------------------------------------
    # "Running ad-hoc script policy" / "Running recurring script policy" /
    # "Running custom attribute policy" — start of execution.
    if [[ "$line" == *"| ScriptPolicyRunner | Running "*"script policy"* ]]; then
        local pid kind title
        pid="$(extract_field "$line" "PolicyID")"
        [[ -z "$pid" ]] && return
        kind="$(print -r -- "$line" | sed -nE 's/.*Running (.*) policy PolicyID:.*/\1/p')"
        title="${POLICY_NAME[$pid]:-Script ${pid:0:8} ($kind)}"
        POLICY_NAME[$pid]="$title"
        update_item "$title" "script" "wait" "Running…"
        return
    fi

    # Script advisory lines also identify a script policy by PolicyID and
    # carry the policy kind. They fire even for ad-hoc scripts that never
    # log a "Running" line (some Intune agent versions skip the start log).
    if [[ "$line" == *"| ScriptPolicyRunner | Script advisory on "*"script policy"* ]]; then
        local pid kind title
        pid="$(extract_field "$line" "PolicyID")"
        [[ -z "$pid" ]] && return
        kind="$(print -r -- "$line" | sed -nE 's/.*Script advisory on (.*) policy PolicyID:.*/\1/p')"
        title="${POLICY_NAME[$pid]:-Script ${pid:0:8} ($kind)}"
        POLICY_NAME[$pid]="$title"
        update_item "$title" "script" "wait" "Running…"
        return
    fi

    if [[ "$line" == *"| ScriptPolicyRunner |"*"script policy ran"* ]]; then
        local pid st title
        pid="$(extract_field "$line" "PolicyID")"
        st="$(extract_field "$line" "Status")"
        [[ -z "$pid" ]] && return
        title="${POLICY_NAME[$pid]:-Script ${pid:0:8}}"
        if [[ "$st" == "Success" ]]; then
            update_item "$title" "script" "success" "Completed"
        else
            local code; code="$(extract_field "$line" "ExitCode")"
            update_item "$title" "script" "fail" "Failed${code:+ (exit $code)}"
        fi
        return
    fi
}

#------------------------------------------------------------------------------
# Tail loop
#------------------------------------------------------------------------------

cleanup() {
    [[ -n "${WATCHER_PID:-}" ]] && kill "$WATCHER_PID" 2>/dev/null
    exit 0
}
trap cleanup INT TERM HUP

current_files() {
    local f files=()
    for f in "$LOG_DIR"/*.log~"$DIALOG_LOG"(N); do
        files+=("$f")
    done
    print -rl -- "${files[@]}"
}

seed_files=("$LOG_DIR"/*.log~"$DIALOG_LOG"(N.om))
if (( ${#seed_files} > 0 )); then
    print "sidecar_to_dialog: seeding from ${seed_files[1]}"
fi

while IFS= read -r line; do
    process_line "$line"
done < <(
    if (( ${#seed_files} > 0 )); then
        cat -- "${seed_files[1]}"
    fi
    last_set=""
    tail_pid=
    trap '[[ -n "$tail_pid" ]] && kill "$tail_pid" 2>/dev/null; exit 0' INT TERM HUP
    while true; do
        new_set="$(current_files)"
        if [[ "$new_set" != "$last_set" ]]; then
            [[ -n "$tail_pid" ]] && { kill "$tail_pid" 2>/dev/null; wait "$tail_pid" 2>/dev/null; }
            tail_pid=
            if [[ -n "$new_set" ]]; then
                # shellcheck disable=SC2086
                tail -n 0 -F ${(f)new_set} 2>/dev/null &
                tail_pid=$!
                last_set="$new_set"
            fi
        fi
        sleep 5
    done
)
RUNTIME_EOF
}

#------------------------------------------------------------------------------
# Mode dispatch
#------------------------------------------------------------------------------

case "$MODE" in
    install)   cmd_install;   exit 0 ;;
    uninstall) cmd_uninstall; exit 0 ;;
    status)    cmd_status;    exit 0 ;;
    run|daemon-run)
        # Pipe the embedded runtime through zsh -s with config in env so
        # we work identically whether invoked from the wrapper or from the
        # installed copy. install_icons is called first because the runtime
        # depends on the icons being present at $ICON_DIR.
        install_icons
        SIDECAR_MODE="$MODE" \
        SIDECAR_LOG_DIR="$LOG_DIR" \
        SIDECAR_MAX_LAUNCHES="$MAX_LAUNCHES" \
        SIDECAR_MONITOR_SCOPE="$MONITOR_SCOPE" \
        SIDECAR_INSTALL_DIR="$INSTALL_DIR" \
        SIDECAR_DAEMON_LABEL="$DAEMON_LABEL" \
            emit_runtime | /bin/zsh -s
        exit $? ;;
    *)
        print -u2 "Error: unknown MODE='$MODE' (expected install|uninstall|status|run)."
        exit 2 ;;
esac
