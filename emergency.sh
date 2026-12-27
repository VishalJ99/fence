#!/bin/bash
# Fence Emergency Wipe Script
# Run with: sudo ./emergency.sh

set -e

# Use the same byte-level ownership checks for cleanup and the final reread.
fence_file() {
    /usr/bin/perl - "$@" <<'PERL'
use strict;
use warnings;
use Fcntl qw(O_RDONLY O_NOFOLLOW);
use File::Basename qw(dirname);
use File::Temp;

my ($action, $kind, $path, $optional) = @ARGV;
my $dir = dirname($path);
exit 1 if $kind eq 'anchor' && -l $dir;
my @before = lstat $path;
exit($optional && $!{ENOENT} ? 0 : 1) unless @before;
exit 1 unless -f _ && $before[3] == 1;
sysopen(my $in, $path, O_RDONLY | O_NOFOLLOW) or exit 1;
my $original = '';
while (1) {
    my $count = sysread($in, $original, 65536, length($original));
    exit 1 unless defined $count;
    last unless $count;
}
close $in or exit 1;
exit 1 unless length($original) == $before[7];

my @kept;
if ($kind eq 'hosts') {
    @kept = ('');
    my $inside = 0;
    for my $line (split /(?<=\n)/, $original) {
        if ($line =~ /^# BEGIN SELFCONTROL BLOCK(?:\r?\n)?\z/) {
            exit 1 if $inside;
            $kept[-1] =~ s/(?<!\r)\n\z//; # HostFileBlocker prepends one LF.
            push @kept, '';
            $inside = 1;
        } elsif ($line =~ /^# END SELFCONTROL BLOCK(?:\r?\n)?\z/) {
            exit 1 unless $inside;
            $inside = 0;
        } else {
            # VPNs can insert their own rows even between our markers.
            next if $inside && $line =~ /^(?:0\.0\.0\.0|::)\t[^\s#]+\r?\n\z/;
            $kept[-1] .= $line;
        }
    }
    exit 1 if $inside;
} elsif ($kind eq 'pf') {
    # Exact kPFFenceSection from PacketFilter.m, including both outer LFs.
    my $anchor = 'anchor "org.eyebeam"';
    my $load = 'load anchor "org.eyebeam" from "/etc/pf.anchors/org.eyebeam"';
    @kept = split /\n\Q$anchor\E\n\Q$load\E\n/, $original, -1;
    exit 1 if grep { /^(?:\Q$anchor\E|\Q$load\E)\r?$/m } @kept;
} elsif ($kind ne 'anchor') {
    exit 1;
}

# Restore a separator only if removal would fuse two surviving lines.
my $clean = '';
for my $part (@kept) {
    next unless length $part;
    $clean .= "\n" if length($clean) && $clean !~ /\n\z/ && $part !~ /^\r?\n/;
    $clean .= $part;
}
exit 0 if $clean eq $original;
exit 1 unless $action eq 'clean';
# Stage beside the original so failed writes cannot truncate a network file.
my $tmp = File::Temp->new(DIR => $dir);
print {$tmp} $clean or exit 1;
close $tmp or exit 1;
chown $before[4], $before[5], $tmp->filename or exit 1;
chmod $before[2] & 07777, $tmp->filename or exit 1;
my @now = lstat $path;
exit 1 unless @now && "@now[0,1,7,9,10]" eq "@before[0,1,7,9,10]";
rename $tmp->filename, $path or exit 1;
PERL
}

# Keep in sync with HostFileBlockerSet's Juniper and Cisco copies.
hosts_files() {
    local copy
    fence_file "$1" hosts /etc/hosts || HOSTS_CLEAN=0
    for copy in /etc/pulse-hosts.bak /etc/jnpr-pulse-hosts.bak \
                /etc/pulse.hosts.bak /etc/jnpr-nc-hosts.bak /etc/hosts.ac; do
        fence_file "$1" hosts "$copy" optional || HOSTS_CLEAN=0
    done
}

HOSTS_CLEAN=1
PF_CLEAN=1
echo "=== Fence Emergency Wipe ==="

# 1. Stop daemon
echo "Stopping daemon..."
launchctl bootout system/org.eyebeam.selfcontrold 2>/dev/null || echo "Daemon not running"

# 2. Clear firewall rules
echo "Clearing firewall rules..."
# Flush rules from anchor
pfctl -a org.eyebeam -F all 2>/dev/null || echo "No pf rules to clear"
fence_file clean anchor /etc/pf.anchors/org.eyebeam optional || PF_CLEAN=0
fence_file clean pf /etc/pf.conf || PF_CLEAN=0
# Reload pf config
pfctl -f /etc/pf.conf 2>/dev/null || true

# 3. Clear hosts file
echo "Clearing hosts file..."
hosts_files clean

# 4. Flush DNS cache
echo "Flushing DNS cache..."
dscacheutil -flushcache
killall -HUP mDNSResponder 2>/dev/null || true

# 5. Clear Fence's settings plist. SCSettings derives the filename from the
# hardware serial; do the same here so an emergency wipe can never delete an
# unrelated hidden plist in /usr/local/etc.
echo "Clearing settings plist..."
SERIAL_NUMBER=$(/usr/sbin/ioreg -rd1 -c IOPlatformExpertDevice | /usr/bin/awk -F'"' '/IOPlatformSerialNumber/{print $(NF-1); exit}')
if [ -z "$SERIAL_NUMBER" ]; then
    echo "Unable to determine the Fence settings filename" >&2
    exit 1
fi
SETTINGS_HASH=$(printf 'SelfControlUserPreferences%s' "$SERIAL_NUMBER" | /usr/bin/shasum -a 1 | /usr/bin/awk '{print $1}')
SETTINGS_FILE="/usr/local/etc/.${SETTINGS_HASH}.plist"
rm -f -- "$SETTINGS_FILE"

# 6. Clear schedule/commitment data from user defaults (run as actual user, not root)
echo "Clearing user defaults..."
CONSOLE_USER=$(stat -f "%Su" /dev/console)
sudo -u "$CONSOLE_USER" defaults delete org.eyebeam.Fence SCIsCommitted 2>/dev/null || true
sudo -u "$CONSOLE_USER" defaults delete org.eyebeam.Fence SCWeeklySchedules 2>/dev/null || true
sudo -u "$CONSOLE_USER" defaults delete org.eyebeam.Fence SCRecurringCommitment 2>/dev/null || true
sudo -u "$CONSOLE_USER" defaults delete org.eyebeam.Fence SCActiveTimedBreak 2>/dev/null || true

# Clear week-specific keys (check for any SCWeekSchedules_* or SCWeekCommitment_*)
for key in $(sudo -u "$CONSOLE_USER" defaults read org.eyebeam.Fence 2>/dev/null | grep -oE "SCWeek(Schedules|Commitment)_[0-9-]+" | sort -u); do
    echo "  Deleting $key..."
    sudo -u "$CONSOLE_USER" defaults delete org.eyebeam.Fence "$key" 2>/dev/null || true
done

# 7. Uninstall schedule launchd jobs
echo "Uninstalling schedule jobs..."
CONSOLE_USER=$(stat -f "%Su" /dev/console)
CONSOLE_UID=$(id -u "$CONSOLE_USER")
for plist in /Users/"$CONSOLE_USER"/Library/LaunchAgents/org.eyebeam.selfcontrol.schedule.*.plist; do
    if [ -f "$plist" ]; then
        label=$(basename "$plist" .plist)
        sudo -u "$CONSOLE_USER" launchctl bootout gui/"$CONSOLE_UID"/"$label" 2>/dev/null || true
        rm "$plist"
        echo "  Removed $label"
    fi
done

echo ""
echo "=== Wipe Complete ==="

# Return a fixed-format, non-sensitive postcondition token to the app. The app
# consumes an emergency credit only when every physical layer verifies clean.
SETTINGS_CLEARED=1

if [ -e "$SETTINGS_FILE" ] || [ -L "$SETTINGS_FILE" ]; then
    SETTINGS_CLEARED=0
fi

hosts_files verify
fence_file verify anchor /etc/pf.anchors/org.eyebeam optional || PF_CLEAN=0
fence_file verify pf /etc/pf.conf || PF_CLEAN=0

PF_RULES=$(pfctl -a org.eyebeam -sr 2>/dev/null) || PF_CLEAN=0
if [ -n "$(printf '%s' "$PF_RULES" | tr -d '[:space:]')" ]; then
    PF_CLEAN=0
fi

printf 'FENCE_EMERGENCY_VERIFY settings=%s hosts=%s pf=%s\n' \
    "$SETTINGS_CLEARED" "$HOSTS_CLEAN" "$PF_CLEAN"
