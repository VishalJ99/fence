#!/bin/bash
# Inside the guest only. The expected state still comes from the user's story.
set -eu
[[ $(sysctl -n hw.model) == VirtualMac* && $(id -un) == lume ]] || exit 64
app=/Applications/Fence.app/Contents
helper=org.eyebeam.selfcontrold
date '+%F %T %Z'
printf 'Fence build '
plutil -extract CFBundleVersion raw "$app/Info.plist"
if cmp -s "$app/Library/LaunchServices/$helper" "/Library/PrivilegedHelperTools/$helper"; then
    echo 'Installed helper matches this build'
else
    echo 'Installed helper missing or different'
fi
launchctl print "system/$helper" 2>/dev/null | grep -m1 'state =' || echo 'Helper not registered'

# Cross-check what the UI saved against the helper's root-owned record.
prefs=$(defaults export org.eyebeam.Fence -)
pref() { plutil -extract "$1" raw -o - - <<<"$prefs" 2>/dev/null; }
cid=$(pref SCRecurringCommitment.commitmentID || :)
echo "Credits $(pref SCBreakCreditsRemainingToday || echo unset)"
if [[ -n $cid ]]; then
    echo "Saved $cid, generation $(pref SCRecurringCommitment.generation)"
    echo "Saved deadline $(pref SCRecurringCommitment.lockEndsAt)"
else
    echo "No saved commitment"
fi
for k in SCScheduleBundles SCRecurringSchedules; do
    plutil -extract "$k" json -o - - <<<"$prefs" 2>/dev/null || echo "$k absent"
    echo
done
for file in /usr/local/etc/.*.plist; do
    [[ -f $file && $(stat -f %u "$file") == 0 ]] || continue
    value() { plutil -extract "$1" raw -o - "$file" 2>/dev/null; }
    value ApprovedRecurringScheduleCommitments >/dev/null || continue
    echo "Root commitments $(value ApprovedRecurringScheduleCommitments), running $(value BlockIsRunning)"
    if [[ -n $cid ]]; then
        key=ApprovedRecurringScheduleCommitments.$cid
        [[ $(value "$key.generation") == "$(pref SCRecurringCommitment.generation)" &&
           $(value "$key.controllingUID") == "$(id -u)" ]] || { echo 'Owner or generation mismatch'; exit 1; }
        echo "Service deadline $(value "$key.lockEndsAt")"
        echo "Zone $(value "$key.timeZoneIdentifier"), all accounts $(value "$key.blockSettings.BlockAppsForAllUsers" || echo unspecified)"
        plutil -extract "$key.segments" json -o - "$file"
        echo
        echo "Break ends $(value "ActiveScheduleBreaks.$cid.endsAt" || echo none)"
    fi
    if [[ $(value BlockIsRunning) == true ]]; then
        echo "Active $(value ActiveScheduleCommitmentID), generation $(value ActiveScheduleGeneration)"
        plutil -extract ActiveBlocklist json -o - "$file"
        echo
    fi
done

shasum -a 256 /etc/hosts /etc/pf.conf
for app in Fence Chess Calculator TextEdit; do
    ps -axo uid=,pid=,ucomm= | awk -v app="$app" '$3==app {print app,"uid",$1,"pid",$2; found=1}
        END {if (!found) print app,"absent"}'
done
for site; do
    curl --max-time 7 --silent --output /dev/null --write-out '%{url_effective} HTTP %{http_code} curl %{exitcode}\n' "https://$site/" || :
done
