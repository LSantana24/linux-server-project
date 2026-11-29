#!/bin/bash
# SERVER HEALTH MONITOR SCRIPT
# This script checks basic server health and saves a report.


# Settings used by the health checks
CPU_LOAD_LIMIT=80
MEMORY_LIMIT=85
DISK_LIMIT=85
WARNING_COUNT=0

# Save the report in the home directory of the user running the script.
REPORT_DIR="$HOME"
if [ -n "$SUDO_USER" ]; then
    USER_HOME=$(getent passwd "$SUDO_USER" | cut -d: -f6)
    if [ -n "$USER_HOME" ]; then
        REPORT_DIR="$USER_HOME"
    fi
fi

LOGFILE="$REPORT_DIR/server_health_report_$(date +%Y%m%d_%H%M%S)_$$.txt"

# Write a message to the report
function writeReport() {
    echo "$1" >> "$LOGFILE"
}

# Write the report header
function headerWriter() {
    writeReport "--------------------------------------"
    writeReport "Server Health Report - $(date)"
    writeReport "Hostname: $(hostname)"
    writeReport "--------------------------------------"
    writeReport ""
}

# Check CPU load
function checkCPU() {
    writeReport "Checking CPU..."
    cores=$(nproc 2>/dev/null || echo 1)
    load=$(awk '{print $1}' /proc/loadavg)
    load_percent=$(awk -v load="$load" -v cores="$cores" 'BEGIN {
        if (cores > 0) printf "%.2f", (load / cores) * 100;
        else print "0.00"
    }')

    writeReport "CPU cores: $cores"
    writeReport "1-minute load average: $load"
    writeReport "Load compared with available cores: ${load_percent}%"

    if awk -v value="$load_percent" -v limit="$CPU_LOAD_LIMIT" 'BEGIN {exit !(value > limit)}'; then
        writeReport "WARNING: CPU load is above ${CPU_LOAD_LIMIT}% of the available cores."
        WARNING_COUNT=$((WARNING_COUNT + 1))
    else
        writeReport "CPU load looks okay."
    fi
    writeReport ""
}

# Check memory usage
function checkMemory() {
    writeReport "Checking memory..."
    mem_used=$(free -m | awk '/^Mem:/ {print $3}')
    mem_total=$(free -m | awk '/^Mem:/ {print $2}')

    if [ -n "$mem_total" ] && [ "$mem_total" -gt 0 ]; then
        perc=$(awk -v used="$mem_used" -v total="$mem_total" 'BEGIN {printf "%.2f", (used/total)*100}')
        writeReport "Memory in use: ${mem_used} MB of ${mem_total} MB (${perc}%)"
        if awk -v value="$perc" -v limit="$MEMORY_LIMIT" 'BEGIN {exit !(value > limit)}'; then
            writeReport "WARNING: Memory usage is above ${MEMORY_LIMIT}%."
            WARNING_COUNT=$((WARNING_COUNT + 1))
        else
            writeReport "Memory usage looks okay."
        fi
    else
        writeReport "WARNING: Could not read memory information."
        WARNING_COUNT=$((WARNING_COUNT + 1))
    fi
    writeReport ""
}

# Check disk usage
function checkDisk() {
    writeReport "Checking disk usage..."
    while read -r filesystem size used available percent mountpoint; do
        # Skip the header and non-local filesystems.
        [ "$filesystem" = "Filesystem" ] && continue
        case "$filesystem" in
            /dev/*)
                writeReport "Disk: $filesystem | Used: $percent | Mount: $mountpoint"
                disk_percent=${percent%\%}
                if [ -n "$disk_percent" ] && [ "$disk_percent" -gt "$DISK_LIMIT" ]; then
                    writeReport "WARNING: Disk usage on $mountpoint is above ${DISK_LIMIT}%."
                    WARNING_COUNT=$((WARNING_COUNT + 1))
                fi
                ;;
        esac
    done < <(df -P -h)
    writeReport ""
}

# Check network connectivity using more than one destination
function checkNetwork() {
    writeReport "Checking network connectivity..."
    network_ok=0

    for destination in 1.1.1.1 8.8.8.8 9.9.9.9; do
        if ping -c 1 -W 2 "$destination" >/dev/null 2>&1; then
            writeReport "Network test to $destination: successful"
            network_ok=1
        else
            writeReport "Network test to $destination: no reply"
        fi
    done

    if [ "$network_ok" -eq 1 ]; then
        writeReport "Network connection appears to be working."
    else
        writeReport "WARNING: All network tests failed."
        WARNING_COUNT=$((WARNING_COUNT + 1))
    fi
    writeReport ""
}

# Check for failed system services
function checkServices() {
    writeReport "Checking failed services..."
    if command -v systemctl >/dev/null 2>&1; then
        failed_services=$(systemctl --failed --no-legend 2>/dev/null)
        if [ -z "$failed_services" ]; then
            writeReport "No failed services found."
        else
            writeReport "$failed_services"
            writeReport "WARNING: One or more services have failed."
            WARNING_COUNT=$((WARNING_COUNT + 1))
        fi
    else
        writeReport "systemctl is not available; skipped service check."
    fi
    writeReport ""
}

# Check firewall status
function checkFirewall() {
    writeReport "Checking firewall..."
    if command -v ufw >/dev/null 2>&1; then
        firewall_status=$(ufw status 2>/dev/null | head -1)
        writeReport "UFW status: $firewall_status"
        if echo "$firewall_status" | grep -qi "inactive"; then
            writeReport "WARNING: UFW is inactive."
            WARNING_COUNT=$((WARNING_COUNT + 1))
        fi
    elif command -v firewall-cmd >/dev/null 2>&1; then
        if firewall-cmd --state >/dev/null 2>&1; then
            writeReport "Firewalld is running."
        else
            writeReport "WARNING: Firewalld is not running."
            WARNING_COUNT=$((WARNING_COUNT + 1))
        fi
    else
        writeReport "No supported firewall tool was found."
    fi
    writeReport ""
}

# Check whether SSH is running
function checkSSH() {
    writeReport "Checking SSH service..."
    if command -v systemctl >/dev/null 2>&1; then
        if systemctl is-active --quiet ssh 2>/dev/null || systemctl is-active --quiet sshd 2>/dev/null; then
            writeReport "SSH service is active."
        else
            writeReport "WARNING: SSH service is not active."
            WARNING_COUNT=$((WARNING_COUNT + 1))
        fi
    else
        writeReport "systemctl is not available; skipped SSH check."
    fi
    writeReport ""
}

# Summarize the results and display the report
function summarize() {
    writeReport "--------------------------------------"
    writeReport "Health check completed."
    writeReport "Warnings found: $WARNING_COUNT"
    writeReport "Report saved to: $LOGFILE"
    writeReport "--------------------------------------"
    cat "$LOGFILE"
}

# Run the health checks
function main() {
    headerWriter
    checkCPU
    checkMemory
    checkDisk
    checkNetwork
    checkServices
    checkFirewall
    checkSSH
    summarize
}

main
exit 0
