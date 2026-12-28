# Fence Mac lab

[PER-962](https://linear.app/usefence/issue/PER-962) · [isolation decision](../decisions/agent/pending/PER-962-isolated-mac.md)

On the mini, build from a reviewed commit. Use only the guest for opening
the app, installing its helper, changing settings, and blocking. The mini's
own helper, host network and original checkout are outside this test.

The guest can cold boot with a real commitment or break. For sleep tests
check the guest power log. The current virtual Mac denied both Sleep in
the Apple menu and `pmset sleepnow`. A guest reboot cannot prove waking
a physical laptop. Location fallback can be tested here. Verified movement
between cities, real Wi-Fi and a live VPN still need physical validation.

## Native display check without blocking

Run directly on `dross`. The mini's native Codex session could reach guest
SSH but direct Screen Sharing failed with errno 65. Both `ui` and `console`
now use the pinned guest SSH session and a temporary Unix socket under
`FenceLab/cache`. No mini TCP port or laptop connection is needed. The
controller waits three seconds after the first frame before sending input.
OpenSSH can print a `TCP_NODELAY` warning on the Unix socket. Check
the new screenshot at `~/.private/fence-lab/screen.png` after each action.

Use the existing 2560 × 1600 guest only when idle. If another session
owns it, leave it alone. Start from stopped and allow time to boot.

```sh
cd ~/Code/fence-mac-per-962
export FENCE_VM=work-calendar
ctl=scripts/fence-lab.py
"$ctl" start
# Once guest SSH is ready
"$ctl" status
"$ctl" observe
"$ctl" ui region 800 1120 960 470
```

Confirm no saved or root commitment and `running false`. Only if the image
shows the focused, empty **lume** password field, run
`"$ctl" ui auth lume key return wait 4 region 800 1120 960 470`. Verify
Finder and open the draft.

```sh
"$ctl" guest 'stat -f %Su /dev/console; pgrep -x Finder'
"$ctl" guest 'open /Applications/Fence.app'
"$ctl" ui region 20 190 1460 1000
"$ctl" console
```

Use the visible controls. On the tested layout, enter
`click 324 665 wait 0.5 region 880 170 805 1170` at the console to open
**study → Edit**. Confirm Calculator and locate Cancel. Exit with Ctrl-D.
For that layout, `"$ctl" ui click 1400 1212 wait 0.5 region 20 190 1460 1000`
returns to the unchanged draft. Never click Commit in this check.
Compare `"$ctl" observe` with the first sample. Both bundles, all four
windows, the inactive state and both network hashes must match. Run
`"$ctl" stop` and `shasum -a 256 -c /Volumes/MacMiniStorage/FenceLab/logs/host.before`.

## Run a story

On `dross` in `~/Code/fence-mac-per-962`, use one named copy for the whole
story. `fresh` makes a copy on write. `start` resumes a stopped copy. A
second copy is refused while one is running. Never boot the baseline.

```sh
export FENCE_VM=work-$(date +%Y%m%d-%H%M%S)
ctl=scripts/fence-lab.py
"$ctl" fresh
"$ctl" status
"$ctl" ui
```

Allow about 30 seconds for boot before `status`. Inspect the screenshot on
the mini at `~/.private/fence-lab/screen.png`. Each `ui` call replaces it.
For several steps use `"$ctl" console`, one line of actions per screenshot.
Use the controls visible on this run. Example actions include `click X Y`,
`shift-click X Y`, `double X Y`, `drag X1 Y1 X2 Y2`, `key super-a`,
`type "focus"`, `wait 1` and `region X Y WIDTH HEIGHT`. A region affects
the screenshot only.
Use full-screen coordinates. Never enter host or personal credentials.
Only after visually confirming the correct guest password field, use
`auth lume key return` or `auth fencetwo key return`. No passwords in logs.

After login, check that Finder is ready. The default 1440 × 900 guest
starts at 720 × 450 points. Use `display` to switch it to 1440 points.

```sh
"$ctl" guest 'stat -f %Su /dev/console; pgrep -x Finder; date'
"$ctl" display
"$ctl" stage shipping
```

For a laptop-sized Retina display, stop the copy, run
`/Volumes/MacMiniStorage/FenceLab/tools/lume set "$FENCE_VM" --storage fence --display 2560x1600`
and start the same copy. Skip `display` for this test. You now have 1280 ×
800 points. To replay a group edit, select the first window, Shift-click
the second and drag the middle of either. Verify both durations after
Undo, Redo, Quit, reopening and Commit. Check each resize edge separately.

Stage copies just the signed app ZIP over pinned guest SSH and selects
the unpacked app in Finder. Copy it, go to Applications and paste. Open
the installed app. For upgrades use Quit Fence, `"$ctl" stage candidate`
and the same Finder flow with Replace. For a new feature, stage the
candidate directly on a fresh copy. Check both the build and helper
identity. A previous helper can stay in service until a protected edit.

```sh
"$ctl" guest 'open /Applications/Fence.app'
"$ctl" observe
"$ctl" guest 'open -a Chess; open -a Calculator'
"$ctl" observe www.apple.com
"$ctl" stop
```

Run `stop` only after the checks. `observe` reads the test account’s
calendar, matching root records, installed helper, process owners and
network file checksums. Compare both deadlines after Extend. A saved
calendar can remain after a commitment ends. Optional domains make one
HTTPS request each. Compare to the expected outcome. A successful command alone is never proof of a block.
Use a reachable, permitted site, another unrelated site, a disposable app
and a control. Check Safari, a fresh launch, existing app windows and
recovery. A cold start of the same copy preserves state. Use a new copy to
repeat from scratch. Never edit the product's settings files to pass a test.

For recovery if the guest loses connectivity, the mini can stop the
disposable VM independently via `lume stop "$FENCE_VM" --storage fence`
using the lab's `tools/lume`. Check the exact guest name first. Leave
existing disks alone. Check the mini's own files with
`shasum -a 256 -c /Volumes/MacMiniStorage/FenceLab/logs/host.before`.

## Replay the core flows

Start with a review in the customer's words. Name the clicks and the harm.
Compare the shipping app with the candidate on the same guest or two
independent copies. Record the app and installed helper builds, local time,
clicks, expected result, observations and a screenshot on the ticket.

| Guest actions | What must agree |
| --- | --- |
| Add Bundle → Block → add Chess and a test site. Draw a window starting in a few minutes. | Both work before the window. The saved hours and service segments match. The warning appears, then Chess closes and a new site connection fails. Calculator and a separate site still work. |
| Take Break → 5 minutes. Try a stricter edit, Cancel, then repeat and Save. Quit Fence. | Only Save changes the service list. The break keeps its original deadline and costs one credit. Both older and newer targets close at expiry. |
| On another break, choose Extend Commitment → Cancel. Repeat and add one day. | Cancel preserves the break. Accepting ends it without a refund. The lock moves one day. The weekly window still ends on time. |
| Stop and start the same guest during a block or across a break deadline. | Observe before login and after login. Check both deadlines, credits, website access and app relaunch. |
| Edit Schedule → drag a protected window shorter, then longer. Cancel and reopen. | The app rejects weaker blocking. Cancel discards the preview. A saved stricter change survives relaunch. |
| Use End when eligible. On a separate commitment try Emergency Unlock → Cancel, then finish and approve. | Check the saved calendar, service records, processes, both network files and real access. Emergency Unlock ends every account’s commitments. |

For the account test, sign into the standard guest first. Open a blank
TextEdit document and Calculator. Use Fast User Switching to sign into the
administrator, then open both there too. With the default setting, both
TextEdits close. Repeat with a new commitment and all-accounts app blocking
unchecked. The standard user's process should keep the same PID.

## Private Release build

From a terminal on the mini

```sh
cd ~/Code/fence-mac-per-962
git status -sb
git rev-parse HEAD
scripts/build-fence-lab.sh 3.4.18 662
```

Choose the next version and a build number greater than the public build.
These example numbers are local to this test. Verify the intended source
before signing. Never run an unreviewed branch with access to the keychain.
No production license secret is required. If the candidate needs different
entitlements, review them before using this route.

The script uses the existing isolated signing setup, the public profile and
the verified shipping app's entitlements. It locks the keychain again,
checks the result, and prints the source commit and ZIP checksum. It leaves
the release pipeline untouched. A private build does not test notarization,
Sparkle delivery, real purchases or a downloaded app's Gatekeeper prompt.

## Recreate the build inputs

From a fresh clone under `~/Code`, restore the pinned ArgumentParser and
Sparkle.framework per `AGENTS.md`. On this mini the existing CocoaPods
installation matched the reviewed dependency lock exactly. Use these steps
only on a fresh checkout without its own generated dependencies.

```sh
set -e
umask 077
lab=/Volumes/MacMiniStorage/FenceLab
mkdir -p "$lab"/{images/shipping,build,logs,tools,cache,vm}
cmp Podfile ~/fence/Podfile
cmp ~/fence/Podfile.lock ~/fence/Pods/Manifest.lock
(cd ~/fence && echo '7f06fdd6f0a61b160469e75d3622cd6ff8f17880026f34db31af554bb78e2ba7  Podfile.lock' | shasum -a 256 -c -)
for input in Pods Podfile.lock SelfControl.xcworkspace; do ditto "$HOME/fence/$input" "$input"; done
printf '// Lab. Never use live licensing keys here.\n' > Secrets.xcconfig
gh release download v3.4.17 --repo VishalJ99/fence --pattern 'Fence-3.4.17.zip' --output "$lab/images/shipping.zip"
(cd "$lab/images" && echo '7ae16cbb9379e3a387e0691126e561f5f1b84f85b86fd6da45a3cbdd92976d5a  shipping.zip' | shasum -a 256 -c -)
ditto -x -k "$lab/images/shipping.zip" "$lab/images/shipping"
```

Recheck the latest shipping tag before a new pass. For a changed release,
fetch and verify that asset and use its new build number. For a changed
Podfile, install the matching dependencies instead of reusing this snapshot.

## Recreate the isolated Mac

The existing baseline is ready to copy. This section is only for rebuilding
on a new Apple silicon host. Use the [Lume CLI](https://cua.ai/docs/lume/quickstart)
without its persistent service. Keep host folders, keys, clipboard, audio
and personal accounts outside the guest. Allow for Apple temporary files
on the internal disk even with external VM storage.

```sh
cd /Volumes/MacMiniStorage/FenceLab
export LUME_TELEMETRY_ENABLED=false
export LUME_HOME="$PWD/vm"
priv="$HOME/.private/fence-lab"
mkdir -p "$priv"
chmod 700 "$priv"
umask 077
curl -fLsS https://github.com/trycua/cua/releases/download/lume-v0.11.9/lume-0.11.9-darwin-arm64.tar.gz -o tools/lume.tar.gz
echo '0c6d133fffff0f76215ec9183ae3e63f8a6d88f739facc2bfd14f12e2a932dad  tools/lume.tar.gz' | shasum -a 256 -c -
tar xzf tools/lume.tar.gz -C tools
codesign --verify --deep --strict tools/lume.app
uv venv --python /opt/homebrew/bin/python3 tools/venv
uv pip install --python tools/venv/bin/python vncdotool==2.0.0
tools/lume config storage add fence "$PWD/vm"
tools/lume config storage default fence
tools/lume config telemetry disable
tools/lume ipsw | tail -1 > images/restore.url
curl --proto '=https' -fLsS "$(cat images/restore.url)" -o images/restore.ipsw
(cd images && shasum -a 256 restore.ipsw > restore.sha256)
tools/lume create clean --storage fence --ipsw "$PWD/images/restore.ipsw" --cpu 4 --memory 6GB --disk-size 58GB --display 1440x900 --network nat --no-display --unattended tahoe
```

Our Apple image was 27.3.1 build 26C91, SHA-256
`92b0957141a4685d6beed7c9b8c58b2384ca18c28c3bac627b0aa9e0c45845e8`.
Use a currently signed, supported restore image when rebuilding.

For first setup only, run `clean` headless on NAT with one local console
connection. Verify its virtual model, VM MAC and address on the private
bridge. Enroll a guest-only SSH key at `$priv/id_ed25519` and pin that
guest's SSH host key as `fence-guest` in `$priv/known_hosts`. Rotate the
bootstrap password. Keep the admin (lume) and standard (fencetwo) passwords
in separate owner-only files under `$priv`, named `lume.pass` and
`guest.pass`. Never use the mini's password or personal SSH keys.

In the guest turn off automatic login, set Europe/London, enable Screen
Sharing for Administrators only and leave legacy VNC password access off.
Skip Apple Account and analytics. Leave FileVault off in this disposable
guest so the login screen is reachable after a restart. Shut it down.
Prepare a working copy by cloning `clean` to `work` with Lume. Finish
any first-login prompts. Confirm the two users, desktop, SSH and URLs
and verify no installed Fence or helper. Shut down and check stopped state.
Preserve its identity by copying just its three disk/configuration files.

```sh
test ! -e baseline && mkdir baseline
cp -c vm/work/{disk.img,nvram.bin,config.json} baseline/
```

The working copies share one virtual hardware identity. Never use clones
to obtain a trial or paid feature. Use a test entitlement when needed.
