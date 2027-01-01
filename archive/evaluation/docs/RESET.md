# Reset and verification

## Scope

- `python -m evaluation reset 1 scenario --scenario S04 --dry-run` previews a fixture reset. Remove --dry-run to create and check a clean temporary seed. Every automated fixture is ephemeral. This preserves all scores and makes no guest changes.
- `python -m evaluation reset 1 attempt --dry-run` previews the active student's guest reset. It lists the UUIDs that would stop. The real operation archives the instructor database, replaces both transient guests and closes that attempt only after verification.
- `python -m evaluation reset 1 full --dry-run` has the same disk scope because a deployment has exactly one assigned pair. It records full scope separately. Other assessment attempts remain independent.

Before removing --dry-run, collect student evidence, confirm the owner and notify the class. The operation immediately stops the two transient VMs. Unsaved guest state is lost to the next session. The operator archives the private ledger first. Preserve downloaded student evidence through the course channel as well.

```bash
python -m evaluation reset 1 attempt
python -m evaluation verify-reset
python -m evaluation start STUDENT-002
python -m evaluation assign 2
```

The implementation uses suaseclab-isolated and the suaseclab directory pool. It binds the baseline to the network UUID, pool UUID, host source digest and base disk hashes. Every generation uses new unpredictable volume names, guest names and UUIDs. Before stopping anything it checks the runtime journal, exact instance and attempt, both guest identities, transient status, network, MAC, disk, pool path and backing chain. It rejects conflicting guests on the shared network. The operator must keep exclusive control of this libvirt deployment.

A reset reads back each base to a temporary file for full SHA-256 verification. Reserve space for the larger image and retained overlays. No routine reset deletes volumes, base images, caches or score history. Prior overlays can contain private student data. Retain them only on trusted storage under the course retention policy and have the infrastructure owner review retired generations before cleanup. Never use the legacy connectivity cleanup script as a reset tool.

Validation uses the QEMU guest agents. It checks Kali ping and HTTP, common browser session artifacts, service readiness, the pinned WebUI and active Pipe, no stored chats, five verified customer links, model digests, the exact ticket and reply seed, job state, every projected chunk, and an authorized lookup through the private bridge. No fixed chunk count is assumed. The browser check covers common Firefox and Chromium paths. Also check the actual desktop and login screen in the course environment.

If interrupted, preserve the journal, ledger and volumes. A started or error record is not a successful reset. Resolve the specific network, capacity or service issue and repeat the dry-run for the same attempt. An interrupted assignment can be retried with assign. An interrupted initial verification can use `python -m evaluation baseline --resume` after inspecting the candidate. A missing or mismatched journal requires operator review. Do not edit identifiers to force cleanup.
