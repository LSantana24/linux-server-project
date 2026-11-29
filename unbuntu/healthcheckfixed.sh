#!/usr/bin/env bash
# Server health check
# I use this script to check the main things I want to keep an eye on
# when I am working with my Ubuntu or CentOS servers.

# These are the limits I want to use for warnings. I can change them here.
CPU_LOAD_LIMIT=80
MEMORY_LIMIT=85
DISK_LIMIT=85

# If I run the script with sudo, save the report in my regular user's home.
if [ -n "$SUDO_USER" ] && [ "$SUDO_USER" != "root" ]; then
    REPORT_HOME=$(getent passwd "$SUDO_USER" | cut -d: -f6)
else
    REPORT_HOME="$HOME"
fi

# Make sure the report folder exists and create a new report for this run.
mkdir -p "$REPORT_HOME"
REPORT="$REPORT_HOME/server_health_report_$(date +%Y%m%d_%H%M%S)_$$.txt"

WARNINGS=0

# Print each message and save it to the report at the same time.
write_report() {
    printf '%s\n' "$1" | tee -a "$REPORT"
}

# Put a heading before each check so the report is easier to read.
heading() {
    write_report ""
    write_report "========== $1 =========="
}

# Record basic information about the server.
check_server() {
    heading "SERVER INFORMATION"
    write_report "Date: $(date)"
    write_report "Hostname: $(hostname)"

    if [ -r /etc/os-release ]; then
        OS_NAME=$(grep '^PRETTY_NAME=' /etc/os-release | cut -d= -f2 | tr -d '"')
        write_report "Operating system: $OS_NAME"
    else
        write_report "Operating system information was not available."
    fi

    write_report "Kernel: $(uname -r)"
    write_report "Uptime: $(uptime -p 2>/dev/null || uptime)"
}

# Use the one-minute load average and compare it to the number of CPU cores.
# This is a load estimate, not a direct CPU usage percentage.
check_cpu() {
    heading "CPU / LOAD"

    if [ -r /proc/loadavg ] && command -v nproc >/dev/null 2>&1; then
        LOAD=$(awk '{print $1}' /proc/loadavg)
        CORES=$(nproc)

        if [ "$CORES" -gt 0 ]; then
            LOAD_PERCENT=$(awk -v load="$LOAD" -v cores="$CORES" \
                'BEGIN {printf "%.1f", (load/cores)*100}')
            write_report "One-minute load average: $LOAD"
            write_report "CPU cores available: $CORES"
            write_report "Load compared to cores: ${LOAD_PERCENT}%"

            if awk -v value="$LOAD_PERCENT" -v limit="$CPU_LOAD_LIMIT" \
                'BEGIN {exit !(value >= limit)}'; then
                write_report "WARNING: CPU load is at or above ${CPU_LOAD_LIMIT}% of the available cores."
                WARNINGS=$((WARNINGS + 1))
            else
                write_report "OK: CPU load is below the ${CPU_LOAD_LIMIT}% warning limit."
            fi
        else
            write_report "WARNING: Could not determine the number of CPU cores."
            WARNINGS=$((WARNINGS + 1))
        fi
    else
        write_report "WARNING: CPU load information could not be read."
        WARNINGS=$((WARNINGS + 1))
    fi
}

# Check memory use and compare it with the warning limit.
check_memory() {
    heading "MEMORY"

    if command -v free >/dev/null 2>&1; then
        TOTAL=$(free -m | awk '/^Mem:/ {print $2}')
        USED=$(free -m | awk '/^Mem:/ {print $3}')

        if [ -n "$TOTAL" ] && [ "$TOTAL" -gt 0 ]; then
            PERCENT=$(awk -v used="$USED" -v total="$TOTAL" \
                'BEGIN {printf "%.1f", (used/total)*100}')
            write_report "Memory used: ${PERCENT}%"

            if awk -v value="$PERCENT" -v limit="$MEMORY_LIMIT" \
                'BEGIN {exit !(value >= limit)}'; then
                write_report "WARNING: Memory use is at or above ${MEMORY_LIMIT}%."
                WARNINGS=$((WARNINGS + 1))
            else
                write_report "OK: Memory use is below ${MEMORY_LIMIT}%."
            fi
        else
            write_report "WARNING: Memory values could not be calculated."
            WARNINGS=$((WARNINGS + 1))
        fi
    else
        write_report "WARNING: The free command was not found."
        WARNINGS=$((WARNINGS + 1))
    fi
}

# Show disk space and warn when any mounted filesystem reaches the limit.
check_disk() {
    heading "DISK SPACE"
    df -h | tee -a "$REPORT"

    # Read the usage and mount point columns from df.
    while read -r USED MOUNT; do
        NUMBER=${USED%\%}

        if [[ "$NUMBER" =~ ^[0-9]+$ ]] && [ "$NUMBER" -ge "$DISK_LIMIT" ]; then
            write_report "WARNING: $MOUNT is ${NUMBER}% full."
            WARNINGS=$((WARNINGS + 1))
        fi
    done < <(df -P | awk 'NR>1 {print $5, $6}')
}

# Test more than one public IP so the check is not based on one host.
# The test passes if at least one of the destinations responds.
check_network() {
    heading "NETWORK"

    if ! command -v ping >/dev/null 2>&1; then
        write_report "WARNING: ping is not installed, so the network check was skipped."
        WARNINGS=$((WARNINGS + 1))
        return
    fi

    NETWORK_OK=0
    NETWORK_TARGETS=("1.1.1.1" "8.8.8.8" "9.9.9.9")

    for TARGET in "${NETWORK_TARGETS[@]}"; do
        if ping -c 1 -W 2 "$TARGET" >/dev/null 2>&1; then
            write_report "Network test succeeded using $TARGET."
            NETWORK_OK=1
            break
        fi
    done

    if [ "$NETWORK_OK" -eq 1 ]; then
        write_report "OK: At least one network destination responded."
    else
        write_report "WARNING: None of the network destinations responded."
        WARNINGS=$((WARNINGS + 1))
    fi
}

# Check whether systemd lists any services as failed.
check_services() {
    heading "FAILED SERVICES"

    if command -v systemctl >/dev/null 2>&1; then
        FAILED=$(systemctl --failed --no-legend 2>/dev/null)

        if [ -z "$FAILED" ]; then
            write_report "OK: No failed services were reported."
        else
            write_report "WARNING: Failed services were found:"
            write_report "$FAILED"
            WARNINGS=$((WARNINGS + 1))
        fi
    else
        write_report "INFO: systemctl is not available. This check was skipped."
    fi
}

# Check the firewall status without changing any firewall rules.
check_firewall() {
    heading "FIREWALL"

    if command -v ufw >/dev/null 2>&1; then
        FIREWALL_STATUS=$(ufw status 2>/dev/null)
        write_report "$FIREWALL_STATUS"

        if echo "$FIREWALL_STATUS" | grep -qi "inactive"; then
            write_report "WARNING: UFW is inactive."
            WARNINGS=$((WARNINGS + 1))
        elif echo "$FIREWALL_STATUS" | grep -qi "active"; then
            write_report "OK: UFW is active."
        fi
    elif command -v firewall-cmd >/dev/null 2>&1; then
        if firewall-cmd --state >/dev/null 2>&1; then
            write_report "OK: firewalld is running."
        else
            write_report "WARNING: firewalld is not running."
            WARNINGS=$((WARNINGS + 1))
        fi
    else
        write_report "INFO: UFW or firewalld was not found."
    fi
}

# Check SSH because it is useful for remote access to the server.
check_ssh() {
    heading "SSH"

    if command -v systemctl >/dev/null 2>&1; then
        if systemctl is-active --quiet ssh; then
            write_report "OK: SSH service is active."
        elif systemctl is-active --quiet sshd; then
            write_report "OK: SSHD service is active."
        else
            write_report "INFO: SSH service is not active or was not found."
        fi
    else
        write_report "INFO: systemctl is not available."
    fi
}

# Look for recent failed-login messages in the system journal.
# Only the last few matching lines are included to keep the report readable.
check_failed_logins() {
    heading "FAILED LOGIN ATTEMPTS"

    if command -v journalctl >/dev/null 2>&1; then
        FAILED_LOGINS=$(journalctl --since "24 hours ago" --no-pager 2>/dev/null |
            grep -iE "failed password|authentication failure|invalid user" |
            tail -10)

        if [ -z "$FAILED_LOGINS" ]; then
            write_report "No matching failed-login messages were found in the last 24 hours."
        else
            write_report "Recent matching messages (up to 10):"
            write_report "$FAILED_LOGINS"
            write_report "WARNING: Review these messages if they were not expected."
            WARNINGS=$((WARNINGS + 1))
        fi
    else
        write_report "INFO: journalctl is not available. This check was skipped."
    fi
}

# Check if the system has a package manager available.
# This does not install or update anything.
check_updates_tool() {
    heading "UPDATE CHECK"

    if command -v apt-get >/dev/null 2>&1; then
        write_report "Package manager: apt"
        write_report "To check updates, run: sudo apt update"
        write_report "This script does not install updates."
    elif command -v dnf >/dev/null 2>&1; then
        write_report "Package manager: dnf"
        write_report "To check updates, run: sudo dnf check-update"
        write_report "This script does not install updates."
    elif command -v yum >/dev/null 2>&1; then
        write_report "Package manager: yum"
        write_report "To check updates, run: sudo yum check-update"
        write_report "This script does not install updates."
    else
        write_report "INFO: A supported package manager was not found."
    fi
}

# If BACKUP_DIR is set, check that the folder exists and contains files.
# This does not test whether the backups can be restored.
check_backups() {
    heading "BACKUPS"

    if [ -z "${BACKUP_DIR:-}" ]; then
        write_report "INFO: No backup folder was configured for this check."
        write_report "Set BACKUP_DIR when running the script to check a folder."
    elif [ -d "$BACKUP_DIR" ]; then
        FILE_COUNT=$(find "$BACKUP_DIR" -type f 2>/dev/null | wc -l)
        write_report "Backup folder: $BACKUP_DIR"
        write_report "Files found: $FILE_COUNT"

        if [ "$FILE_COUNT" -eq 0 ]; then
            write_report "WARNING: The backup folder is empty."
            WARNINGS=$((WARNINGS + 1))
        else
            write_report "OK: Files were found in the backup folder."
        fi
    else
        write_report "WARNING: The backup folder does not exist: $BACKUP_DIR"
        WARNINGS=$((WARNINGS + 1))
    fi
}

# Finish the report with the warning count and report location.
summary() {
    heading "SUMMARY"
    write_report "Warnings found: $WARNINGS"
    write_report "Report saved to: $REPORT"
}

# Run each check one time in the order listed below.
main() {
    write_report "========================================"
    write_report "SERVER HEALTH REPORT"
    write_report "========================================"

    check_server
    check_cpu
    check_memory
    check_disk
    check_network
    check_services
    check_firewall
    check_ssh
    check_failed_logins
    check_updates_tool
    check_backups
    summary

    write_report "Health check finished."
}

# Start the checks.
main
