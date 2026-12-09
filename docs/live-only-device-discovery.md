# Live-only device discovery — implementation contract

## Product behavior

Oxita Camera IP Search is a live network scanner, not a persistent inventory manager. Desktop and mobile must present one current-session device list and keep discovered device records only in memory.

## Required behavior

- Remove the Saved Inventory view, saved-device CRUD, inventory backup/restore, and all persistence of discovered/manual device records.
- Do not create, open, migrate, or write a SQLite/SQL database for device discovery, device metadata, labels, scan snapshots, or operation history.
- Do not hydrate the device list from files, databases, backups, or prior sessions at startup.
- A new scan starts a fresh session and clears the prior result set before discovery begins.
- Stopping/cancelling a scan clears the live result set and selection.
- While live discovery is active, refresh observations and remove devices only after a bounded missed-response/reachability policy (never on one missed packet). A practical default is expiry after 3 missed discovery cycles or 20 seconds without a valid response, whichever is later; document and test the chosen policy.
- When the application loses its active network session or exits, live device records are discarded. Relaunch starts empty.
- Manual IP candidates, if retained, are session-only and disappear on stop/reset.
- Camera initialization is available directly from the selected live result. Initialization state is transient and must not require a saved inventory record.
- Preserve non-inventory security functions such as OS secure credential storage only if they remain explicitly separate from device/session persistence. Do not persist camera discovery results or credentials in a new general-purpose database.
- Operation history, if displayed, is in-memory for the current app session only. Diagnostic export must not reintroduce a persistent inventory database.

## Cross-platform acceptance

1. Cold launch shows no previously discovered devices.
2. Scan discovers and displays currently responding devices.
3. A device that stops responding is removed only after the documented expiry policy.
4. Stop/reset clears devices, selection, and transient initialization state.
5. A subsequent scan shows only fresh observations.
6. App restart shows an empty result list.
7. No SQLite database is created or accessed for device records/history.
8. Initialization can be launched from a current live result and uses the existing safe HTTP(S)/ONVIF flows.
9. Desktop and mobile have matching lifecycle semantics and equivalent tests.

## Engineering notes

- Keep discovery protocol, ONVIF configuration, identity verification, and camera setup support. This change removes persistence, not capabilities.
- Keep device records in a session-scoped in-memory map keyed by the strongest available identity evidence, with safe IP fallback and conflict handling.
- Never infer successful initialization from opening a browser page or from a camera merely being rediscovered.
- Add deterministic tests for fresh scan reset, stop reset, stale expiry, transient manual candidates, and initialization from a live result.
