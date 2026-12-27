# Removing only Fence’s network rules

PER-971 · 27 December 2026 · Pending review

**★☆☆☆☆** “I ended my session and Fence changed the rest of my network settings.”

**Cause →** At 8fb6719 a failed text decode could replace the file with one newline.
The removal loop also dropped unrelated lines containing the product identifier.
Without its own packet-filter token Fence asked to turn off the filter for everyone.

**Fix →** Match the exact bytes of Fence’s own section at both ends. Leave the
surrounding bytes unchanged. Remove only Fence’s rules and release only its own
reference. When a token is unavailable, reload the remaining configuration
without turning off the filter. A failed command is an unverified stop. Keep
the declared state for retry and roll back a failed break.

**Validation →** See the [logbook](../../../logbook/2026-12.md) and PER-971
for byte comparisons, simulated failures and successful retries. No live
firewall or system configuration was used. A Mac with other network services
enabled still needs a live check in an isolated environment.
