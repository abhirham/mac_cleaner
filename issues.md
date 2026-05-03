# UI Issues

- [x] Utility sidebar destinations selected correctly but reused the main cleaner checklist, making Duplicates Finder, Uninstaller, and Storage Analyzer look broken.
- [x] Settings selected in the sidebar but still showed cleaner metrics, checklist rows, and cleanup inspector copy.
- [x] The right inspector was always the cleanup item inspector, so non-cleaner destinations showed "No item selected" instead of destination-specific context.
- [x] Non-cleaner destinations had no compact native header, status summary, or safety boundary.
- [x] Empty first-run cleaner rows said "run a scan again" before any scan had run.
- [x] Idle state displayed a tiny progress artifact even when no work was active.
- [x] Disabled Scan/Clean buttons used prominent styling and looked like broken primary actions during scanning or idle states.
- [x] The Scan command could visually disappear from the header after changing sidebar tabs even though the accessible button was still present.
- [x] Scan startup could sit on `0 paths scanned` with generic status text, which made the UI feel frozen.
- [x] Long or opaque scan paths could dominate or collapse the status line instead of showing a readable abbreviated path.
- [x] Skipped/permission notice paths were too faint and constrained to one line, making important paths hard to read.
