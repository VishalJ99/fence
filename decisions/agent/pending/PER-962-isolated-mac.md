# Keep Fence enforcement inside a disposable Mac

[PER-962](https://linear.app/usefence/issue/PER-962) · 28 December 2026

Vishal designated the mini for unattended end-to-end testing. Its existing
installation also builds releases and has an older privileged helper. A
second login would still share its network rules. Use a separate macOS VM
on the external APFS disk, with NAT and no shared host folders. Keep the
clean guest separate from the test copy. A short real block belongs only in
the copy. A second login there exercises app blocking across accounts.

Use the mini's Developer ID locally for a Release candidate with the same
app identity and privileges as the verified shipping app. Keep the secrets,
the signing keychain, personal data and other projects outside the guest.
The lab build has a higher build number, no production Sentry configuration,
no timestamp or notarization submission, and no publishing step. A real
customer downloaded update still requires separate distribution validation.

This covers the installed app and daemon. Guest reboots, changed clocks and
a virtual network cannot certify hardware sleep, travel between cities or
Wi-Fi location accuracy. Record each distinction with the test evidence.
