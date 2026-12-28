# Fence Mac lab

[PER-962](https://linear.app/usefence/issue/PER-962) · [isolation decision](../decisions/agent/pending/PER-962-isolated-mac.md)

On the mini, build from a reviewed commit. Use only the guest for opening
the app, installing its helper, changing settings, and blocking. The mini's
own helper, host network and original checkout are outside this test.

## Private Release build

From a terminal on the MacBook

```sh
ssh dross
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
