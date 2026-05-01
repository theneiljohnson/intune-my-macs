#!/bin/zsh
############################################################################################
##
## Swift Dialog - Onboarding Launcher
##
## VER 3.0.0
##
## Purpose: Launches Swift Dialog as a passive UI shell during macOS onboarding. The
##          dialog starts with an empty list — all list items, statuses and progress
##          updates are produced by the sidecar_to_dialog LaunchDaemon, which tails the
##          Intune MDM Daemon log and writes swiftDialog commands into the shared
##          Dialog.log command file at /Library/Logs/Microsoft/Intune/Dialog.log.
##
## This script intentionally contains no app-detection, no install logic, and no
## listitem/progress hard-coding. Its only responsibilities are:
##   1. Wait for the desktop and the Swift Dialog binary to be available.
##   2. Render the Microsoft branding splash.
##   3. Open Swift Dialog pointed at the shared command file.
##   4. Wait for the user to dismiss it, then mark onboarding complete.
##
############################################################################################

# Define variables
logDir="/Library/Logs/Microsoft/IntuneScripts/Swift Dialog"
DIALOG_BIN="/usr/local/bin/dialog"
# Shared command file written by scr-utl-101-sidecar-to-dialog. Must match
# the sidecar's LOG_DIR/Dialog.log so the sidecar's listitem/status updates
# land in the dialog this script launches.
DIALOG_CMD="/Library/Logs/Microsoft/Intune/Dialog.log"
DIALOG_WAIT_MINUTES=20
DESKTOP_TIMEOUT_MINUTES=15
SLEEP_SECONDS=5
POLL_INTERVAL_SECONDS=2

# Microsoft logo - embedded base64 to ensure icon is available without external dependencies
# To replace this icon, convert your image to base64 with:
#   base64 -i /path/to/image.png | tr -d '\n'
# Then paste the output as the MSFT_ICON value below
MSFT_ICON="iVBORw0KGgoAAAANSUhEUgAAAOEAAADhCAMAAAAJbSJIAAAAhFBMVEXz8/PzUyWBvAYFpvD/ugjz9fb19Pbz+fr39fr69vPy9foAofD/tgDzRQB9ugAAo/Df6dCv0Xjz2dPzTBfzl4PznImz04CAx/H60oHS5vJ5xPH60Hn16dIAnvDz7u3z4t7n7dzzNADzkXurz3BwtQDzvrLM36zf6/Os2PL336z07d/7z3RN8WfWAAABg0lEQVR4nO3cyVLCYBCFURwCkXlygDBFUBTf//3cSGIVf5WrDi7O9wJdp3p/Wy1JkvSrLLzqVDu8FHAzjW57JrZ34+hSH5yWg9jK187PrXx/GMZ2GF9+MZsObmKbzSvhZHgb25CQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQsJmhetebOtr75dmi+iO1anTKrrNJbDRsvCuDJQk6Z/1DSzvYqEfRCNJAAAAAElFTkSuQmCC"

# Create log directory and decode Microsoft logo BEFORE logging starts
mkdir -p "$logDir"

# Logging function using UTC timestamps for consistency across timezone changes
log() {
    echo "$(date -u '+%Y-%m-%d %H:%M:%S UTC') | $1"
}

# Start Logging
exec > >(tee -a "$logDir/onboarding.log") 2>&1


log "=========================================="
log "Swift Dialog Onboarding Launcher"
log "=========================================="

# Decode embedded Microsoft logo to /var/tmp (accessible without permissions issues)
MSFT_ICON_FILE="/var/tmp/logo.png"
if [[ -f "$MSFT_ICON_FILE" ]]; then
    log "Icon file exists at $MSFT_ICON_FILE, deleting..."
    rm -f "$MSFT_ICON_FILE"
fi
echo "$MSFT_ICON" | base64 --decode > "$MSFT_ICON_FILE"
log "Icon file created at $MSFT_ICON_FILE"

# Check if we've run before
if [[ -f "$logDir/onboardingComplete" ]]; then
    log "Onboarding already completed. Exiting."
    exit 0
fi

############################################################################################
## PHASE 1: Wait for Desktop
############################################################################################

WaitForDesktop() {
    local timeout_epoch=$(( $(date +%s) + (DESKTOP_TIMEOUT_MINUTES * 60) ))

    log "PHASE 1 | Waiting for desktop (Dock process)..."

    while true; do
        # Check if Dock is running (indicates desktop is loaded)
        if pgrep -x "Dock" >/dev/null 2>&1; then
            # Also verify Finder is running
            if pgrep -x "Finder" >/dev/null 2>&1; then
                log "PHASE 1 | Desktop ready (Dock and Finder running)"
                sleep 2
                return 0
            fi
        fi

        # Check timeout
        if [[ $(date +%s) -ge $timeout_epoch ]]; then
            log "PHASE 1 | Timeout waiting for desktop after ${DESKTOP_TIMEOUT_MINUTES} minutes"
            return 1
        fi

        sleep $SLEEP_SECONDS
    done
}

if ! WaitForDesktop; then
    log "ERROR | Failed to detect desktop, exiting"
    exit 1
fi

############################################################################################
## PHASE 2: Wait for Swift Dialog Binary
############################################################################################

WaitForDialog() {
    local end_epoch=$(( $(date +%s) + (DIALOG_WAIT_MINUTES * 60) ))

    log "PHASE 2 | Waiting for $DIALOG_BIN (timeout ${DIALOG_WAIT_MINUTES}m)"

    while true; do
        if [[ -x "$DIALOG_BIN" ]]; then
            log "PHASE 2 | Found executable: $DIALOG_BIN"
            return 0
        fi

        if [[ $(date +%s) -ge $end_epoch ]]; then
            log "PHASE 2 | Timeout after ${DIALOG_WAIT_MINUTES} minutes waiting for $DIALOG_BIN"
            return 1
        fi

        sleep $POLL_INTERVAL_SECONDS
    done
}

if ! WaitForDialog; then
    log "ERROR | Swift Dialog not available, exiting"
    exit 1
fi

############################################################################################
## PHASE 3: Launch Dialog (placeholder list — sidecar populates real items)
############################################################################################

log "PHASE 3 | Preparing shared command file: $DIALOG_CMD"

# Make sure the directory exists and the command file is world-writable so
# the sidecar daemon (root) and any per-user dialog instance can both append.
# Truncating here gives swiftDialog a clean tail position (it ignores any
# bytes already in the file when it starts watching).
mkdir -p "$(dirname "$DIALOG_CMD")"
: > "$DIALOG_CMD" 2>/dev/null || true
chmod 666 "$DIALOG_CMD" 2>/dev/null || true

log "PHASE 3 | Launching Swift Dialog with placeholder list item"
killall Dialog 2>/dev/null

# We launch with one placeholder --listitem so the list pane is rendered
# immediately. Without an initial --listitem swiftDialog hides the list
# area entirely, so any later "listitem: add" commands from the sidecar
# would have nowhere visible to land. The sidecar's first action on
# startup is to delete this "Microsoft Intune" row, after which only the
# real Intune events populate the list.
SIDECAR_ICON="/Library/Management/SidecarToDialog/icons/pkg.png"
[[ -f "$SIDECAR_ICON" ]] || SIDECAR_ICON="$MSFT_ICON_FILE"

/usr/local/bin/dialog \
    --title "Setting Up Your Mac" \
    --message "Please wait while we configure your device. Applications and configurations will appear below as they are processed by Microsoft Intune." \
    --icon "$MSFT_ICON_FILE" \
    --iconsize 120 \
    --width 800 \
    --height 800 \
    --button1text "Continue" \
    --button1disabled \
    --blurscreen \
    --ontop \
    --listitem "Microsoft Intune,status=wait,statustext=Connecting to Microsoft Intune…,icon=$SIDECAR_ICON" \
    --commandfile "$DIALOG_CMD" &

DIALOG_PID=$!
sleep 2

if ! ps -p $DIALOG_PID >/dev/null 2>&1; then
    log "ERROR | Failed to launch Swift Dialog"
    exit 1
fi
log "PHASE 3 | Swift Dialog launched (PID: $DIALOG_PID)"

# Kickstart the sidecar daemon so it re-runs against a fresh Dialog.log
# now that swiftDialog is up and tailing. Without this, any items the
# sidecar emitted at boot (before the dialog existed) would be lost,
# because swiftDialog only sees writes appended AFTER it starts watching
# the command file. kickstart -k stops the running daemon (if any) and
# starts a new instance, which replays the most recent IntuneMDMDaemon
# log and then tails for new events.
log "PHASE 3 | Restarting sidecar daemon to populate the list"
if /bin/launchctl kickstart -k system/com.intune.sidecartodialog 2>/dev/null; then
    log "PHASE 3 | Sidecar kickstart succeeded"
else
    log "PHASE 3 | Sidecar kickstart failed (daemon may not be installed)"
fi

############################################################################################
## PHASE 4: Wait for dismissal and finalize
############################################################################################

log "PHASE 4 | Waiting for Swift Dialog to be dismissed..."
wait $DIALOG_PID 2>/dev/null
log "PHASE 4 | Swift Dialog exited"

# Mark onboarding complete
sudo touch "$logDir/onboardingComplete"
log "PHASE 4 | Onboarding complete flag written"

log "Script finished"
exit 0
