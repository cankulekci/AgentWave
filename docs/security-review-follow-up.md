# Security review follow-up — 1.4.4 (build 18)

Date: 10 September 2026. Follow-up to scan `1e6e4d17-e979-4cc4-83fb-144db5dddbb8`.

The scan substantiated no security vulnerabilities. Its three code concerns and the mailbox-location discrepancy are resolved in this local version. The original scan remains an unchanged record of the earlier source.

| Concern | Resolution | Verification |
| --- | --- | --- |
| Unrelated notify command removed because an argument or comment mentions the helper | Ownership requires the exact configured helper path as the sole argument. Removal/restoration preserves other commands, comments, backup state, and unrelated spacing. | Regression tests cover misleading arguments/comments, other executable paths, extra arguments, multiline/literal strings, escaped paths, restoration, and marker-like text in other settings. |
| Unbounded event reads and queues | Input is capped at 1 MiB, stored events at 16 KiB, helper mailbox at 256 event/state files, directory scans at 1,024 entries, and feedback queue at 64. File reads reject symlinks/non-regular files and remain bounded if a file grows. Old pending events are evicted before live markers; approval signals have queue priority. Lock acquisition times out after one second. | Tests cover oversized/sparse files, read boundaries, symlinks/FIFOs, mailbox eviction, unrelated-file preservation, queue overload, and listener rejection. |
| Existing local binaries signed without source provenance | Publisher builds the selected, CI-verified main commit in a fresh detached worktree. It never consumes the existing local app bundle. Build subprocesses receive neither GitHub publishing tokens nor the signing seed. Worktree cleanup runs on success, publication failure, and build failure. | A real temporary Git repository test proves stale products and uncommitted source cannot become the published build, checks credential exclusion, and verifies cleanup/failure behavior. No release was published. |
| Mailbox could fall back to a temporary directory | Fallback now derives `Library/Application Support/CodexWave` from the current user's home. | Source review; documented in Privacy. |

Validation: 86 Swift tests passed; four publisher tests passed. The real command helper preserved literal arguments, terminal input/output, exit codes, SIGTERM, and Ctrl-C behavior. Installed-app smoke checks passed for command failure delivery, grouped completions, Claude stdin/ancestor translation, approval delivery, restoration after restart, and resume/end cleanup. Temporary Command/Claude monitoring was restored to the user's original selection after testing.

The app is built for arm64 and x86_64 and installed at `/Applications/CodexWave.app`. Local builds are ad-hoc signed; no public release or notarization was performed. GitHub server-side protections and Sparkle's internal implementation were not newly audited by this follow-up.
