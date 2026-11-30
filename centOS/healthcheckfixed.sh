#!/bin/bash
# SERVER HEALTH MONITOR SCRIPT
# This script checks basic server health and saves a report.
# I used the Bash manual to help understand how scripts, variables, and functions work.
# Bash reference: https://www.gnu.org/software/bash/manual/bash.html


# Settings used by the health checks
# I learned about variables in Bash and used them so I can change the warning limits here.
# Bash reference: https://www.gnu.org/software/bash/manual/bash.html
CPU_LOAD_LIMIT=80
MEMORY_LIMIT=85
DISK_LIMIT=85
WARNING_COUNT=0

# Save the report in the home directory of the user running the script.
# I looked up getent to find the user's home directory when running with sudo.
# getent reference: https://man7.org/linux/man-pages/man1/getent.1.html
# cut reference: https://man7.org/linux/man-pages/man1/cut.1.html
# Bash conditionals and variables: https://www.gnu.org/software/bash/manual/bash.html
REPORT_DIR="$HOME"
if [ -n "$SUDO_USER" ]; then
    USER_HOME=$(getent passwd "$SUDO_USER" | cut -d: -f6)
    if [ -n "$USER_HOME" ]; then
        REPORT_DIR="$USER_HOME"
    fi
fi

# I used date and the process ID to give each report a different filename.
# date reference: https://man7.org/linux/man-pages/man1/date.1.html
# Bash process ID reference: https://www.gnu.org/software/bash/manual/bash.html
LOGFILE="$REPORT_DIR/server_health_report_$(date +%Y%m%d_%H%M%S)_$$.txt"

# Write a message to the report
# I used output redirection to add each message to the report file.
# Bash redirection reference: https://www.gnu.org/software/bash/manual/bash.html
function writeReport() {
    echo "$1" >> "$LOGFILE"
}

# Write the report header
# I used date to show when the report was made and hostname to identify the server.
# date: https://man7.org/linux/man-pages/man1/date.1.html
# hostname: https://man7.org/linux/man-pages/man1/hostname.1.html
function headerWriter() {
    writeReport "--------------------------------------"
    writeReport "Server Health Report - $(date)"
    writeReport "Hostname: $(hostname)"
    writeReport "--------------------------------------"
    writeReport ""
}

# Check CPU load
# I used nproc to see how many CPU cores are available and /proc/loadavg for the load.
# awk helps me read the load value and calculate it compared with the cores.
# nproc: https://man7.org/linux/man-pages/man1/nproc.1.html
# /proc/loadavg: https://man7.org/linux/man-pages/man5/proc.5.html
# awk: https://www.gnu.org/software/gawk/manual/gawk.html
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
# I used free to get memory information and awk to calculate the percentage used.
# free: https://man7.org/linux/man-pages/man1/free.1.html
# awk: https://www.gnu.org/software/gawk/manual/gawk.html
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
# I used df to check disk space. The read loop goes through the information it returns.
# df: https://man7.org/linux/man-pages/man1/df.1.html
# Bash read, case, and process substitution: https://www.gnu.org/software/bash/manual/bash.html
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
# I used ping to test multiple IP addresses so the check does not rely on one host.
# ping reference: https://man7.org/linux/man-pages/man8/ping.8.html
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
# I used systemctl to see if any services are listed as failed.
# systemctl reference: https://www.freedesktop.org/software/systemd/man/latest/systemctl.html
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
# I used UFW on Ubuntu or firewalld on CentOS to check whether the firewall is active.
# UFW reference: https://help.ubuntu.com/community/UFW
# firewalld reference: https://firewalld.org/documentation/man-pages/firewall-cmd
# grep reference: https://www.gnu.org/software/grep/manual/grep.html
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
# I used systemctl to check whether the SSH service is active.
# systemctl reference: https://www.freedesktop.org/software/systemd/man/latest/systemctl.html
# OpenSSH information: https://www.openssh.com/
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
# I used cat to display the report after the checks finish.
# cat reference: https://man7.org/linux/man-pages/man1/cat.1.html
function summarize() {
    writeReport "--------------------------------------"
    writeReport "Health check completed."
    writeReport "Warnings found: $WARNING_COUNT"
    writeReport "Report saved to: $LOGFILE"
    writeReport "--------------------------------------"
    cat "$LOGFILE"
}

# Run the health checks
# I used a main function to call each check in order.
# Bash functions reference: https://www.gnu.org/software/bash/manual/bash.html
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

