# Live-only device discovery

Oxita Camera IP Search is a live network scanner, not a persistent inventory manager.

- Remove Saved Inventory, inventory backup/restore, saved-device CRUD and database persistence of discovered or manual device records.
- Keep device observations and operation history in memory only. Do not create, open, migrate or write a database for discovery/session data.
- Start every new scan with an empty result set. Stopping/cancelling clears results and selection.
- Run recurring discovery cycles while the live scan is active. Remove devices only after a bounded missed-response policy; current implementation expires observations after 20 seconds without a valid response.
- App backgrounding/exit ends the session; relaunch starts empty.
- Manual IP candidates remain session-only.
- Camera initialization stays available from a live result and must not depend on a persistent inventory record.
- OS secure credential storage may remain separate from discovered-device persistence.

Acceptance: cold launch empty; current responders appear; disconnected devices expire; stop clears; next scan is fresh; restart is empty; no SQLite inventory database is created; initialization remains accessible; desktop/mobile lifecycle semantics match.
