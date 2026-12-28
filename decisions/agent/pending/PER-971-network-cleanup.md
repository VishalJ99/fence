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

## Emergency cleanup

At 7a17723 the emergency path still looked only at the main hosts file.
Treat every supported VPN copy that Fence can modify as part of cleanup.
Use the existing file paths. Leave unreadable or ambiguous files untouched
and report incomplete recovery. A failed final rule query also prevents
a success message. Keep the fallback independent of the helper because
an unresponsive helper is one reason to use it.

The emergency resource runs a local Perl file operation with core modules.
It stages changed data in the same directory, preserving owner, group and
mode. ACLs and extended attributes are not explicitly copied. If another
writer puts a row indistinguishable from a generated rule inside Fence’s
markers, the reader cannot distinguish its author. The raw-byte checks
and temporary file behavior were verified with fixtures only.

## Live follow-up · 28 December 2026

The [Mac lab](https://linear.app/usefence/issue/PER-971/prevent-one-star-failures-in-the-shipping-fence-mac-calendar-and#comment-66f27cb9)
has now exercised real network enforcement and both cleanup paths.
The guest's hosts file and packet-filter configuration returned to their
initial digests. An unrelated hosts.bak and an additional entry inserted
during blocking survived. The VPN-style hosts files were fixtures on the
disposable guest. Live VPN clients, ACLs and extended attributes remain
unverified. The policy above is unchanged.
