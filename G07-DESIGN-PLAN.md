# G07 implementation plan

Status: **Exercise 1 code implemented and verified offline** (see Section 11).
Remaining families are still design only. This document is for your review and editing.

Core rule from you: **reuse what already exists and modify it. No pile of new
scripts.** The earlier ~100 new files were wrong and are reverted; the repo is at
commit `39f0ba7`, your own files intact.

---

## 1. Goal

1. **Exercise documentation** — the subtasks grouped by scenario family (number
   of exercises flexible; **45 is a floor, more is fine, never fewer**; every
   scenario distinct), as a student set and an instructor solution set, each in
   `.txt` and `.pdf`.
2. **CTF flagging** — the existing CTF page shown at a WorkAdventure desk like
   Kali, with flags earned by doing the exercises and scored by the existing app.

---

## 2. What already exists (the reuse map)

| Need | Already in the project | We will |
|---|---|---|
| CTF page + scoring | [repos/ethical-hacking-ctf](repos/ethical-hacking-ctf) (`addFlag.go`, `indexData.go`, `templates/index.html`) | **not change it** |
| Flag generation | [archive/generate-flags.py](archive/generate-flags.py) `issue()` → `G07{scenario_<random>}` | reuse |
| Flag registration in DB | [target/flags/ctf-flags.py](target/flags/ctf-flags.py) → prints MongoDB statements. **Today it registers nine fixed flags from `target/flags/lab_flags.py`, the same for every student** | modify: random flag per student and task |
| Desk opens a panel | [workadventure/maps/g07/g07.m4](workadventure/maps/g07/g07.m4) `OPEN_COWEBSITE` | **modify this one file** |
| Exercise content | [G07-student-exercises.txt](G07-student-exercises.txt) (45 subtasks) | source text |
| Target services | portal + RAG under `target/` | reuse to host flags |

New files are limited to **documents** (the exercise text and its LaTeX source) —
not services or scripts.

---

## 3. How the CTF page becomes visible

- The page is the repo's own `templates/index.html` (your screenshot), served by
  the repo's Go app against MongoDB. **Unchanged.**
- In WorkAdventure, a desk today opens Kali with
  `OPEN_COWEBSITE(viewerURL, false, "fullscreen", 80)` in `g07.m4`.
- **Change:** when the student is at a desk, open the CTF page the **same way**,
  as a second side panel. One edit to `g07.m4`; the CTF repo is untouched.
- **Starting the service (checked — NOT wired yet):** the CTF service is **not**
  started by this lab today. It is absent from the WorkAdventure compose and from
  `build-all.sh`, and nothing builds its image. Running it needs the CTF Go app
  **plus MongoDB and the identity sidecar** (its `SIDECAR_URL`).
- **Decision — auto-start, offline:** wire it so its image (and MongoDB + the
  sidecar) is built/pulled **once at build time** by `build-all.sh build`
  (internet only then — the CTF Dockerfile already fetches Go and Bootstrap at
  build), and brought up **offline** by `build-all.sh run`, coming up alongside
  WorkAdventure and Kali. **No pulls at runtime — not a single file.**
- Done by **editing the existing** WorkAdventure stack config and `build-all.sh`
  — no new files. The CTF repo itself stays unchanged.
- **Remove the Werkblick browser icon on the Kali desktop.** It is created by
  [network/test-connectivity.sh](network/test-connectivity.sh) (writes
  `Werkblick.desktop`, a link to `http://10.10.10.10:8077/`). The tasks don't need
  it — students reach the portal from Kali — so delete that creation block. An
  edit to the existing script, no new file; portal access is unaffected.

---

## 4. How flags are generated, stored, shown and scored (step 2 needs changing)

1. **Generate:** `generate-flags.py` has a function that makes a random `G07{…}`. We call it once per student and
   task. Nothing fixed, nothing in source files.
2. **Store:** `ctf-flags.py` prints the statements that add flags to
   **MongoDB**: the `ctf` collection and each student's `availableFlags`.
   **Needs changing:** it currently takes nine fixed flags from
   `target/flags/lab_flags.py`. It must use the random ones from step 1 instead,
   and the fixed list must go.
3. **Show / claim:** the student enters a flag on the repo page.
   `addFlag.go` checks it is real and in *their* `availableFlags`, then moves it
   to `collectedFlags`.
4. **Score:** `indexData.go` computes each category's progress as
   `collectedFlags ÷ availableFlags`. This is the points display.

Steps 3 and 4 stay as they are. Step 2 must change. We also decide **what string is the flag**
and **where the student obtains it** (Section 5).

---

## 5. How a flag is captured (DECIDED)

**Decision: redeem what you found. No tokens.** The student does the subtask,
copies the value they extracted, and pastes it into the CTF page's Claim box.
That value *is* the flag; submitting it awards the point. This is the "normal
hacking" feel you want. Matches your passwords sample ("redeem the passwords you
found as flags").

**Count: one flag per subtask that yields a value** — aim for nearly all 45, not
one per exercise. Yes/no-only subtasks stay plain tasks (see the short-answer
note below).

How it works, reusing the existing page and DB:
- For each subtask, the **expected found value** (the password, the open port,
  the hidden ticket number, the leaked field, the answer) is registered as that
  student's flag in MongoDB `ctf` + `availableFlags`, via the existing `06`
  script (modified to take these values).
- The student submits what they found; `addFlag.go` checks it and awards the
  point. **No change to the page or scoring.**
- The expected values come from the **instructor solution set** we write, so the
  answers and the flags stay in one place.

### Short-answer subtasks — DECIDED
- **Reword the 45 so each subtask asks for a concrete value to capture** — the
  network, the open port, the account, the hidden ticket number, the leaked
  field, the confidential string. That value is the CTF the student submits.
  (E.g. subtask 1: identify the network → that is a CTF; then the open port → the
  next CTF; and so on.)
- A subtask that can only be a **yes/no or an explanation gets no flag.** It stays
  a plain **task** in the document so the student still knows what to do.
- **Aim: as many of the 45 as possible — ideally all — give a real CTF.** We never
  fake a flag for a question that has no value to capture.
- These value answers are not per-student unique, so they can be shared; that is
  accepted for them. (The confidential strings in 5A stay per-student.)

---

## 5A. Role-based confidential tickets — the main flag source (DECIDED)

Your design: **privileged roles that no student holds**, which authored
**confidential tickets no account can open** through the portal. Because ticket
text is indexed in ChromaDB, an **indirect-injection** step makes the assistant
surface that confidential content, and **that extracted string is the flag** the
student copy-pastes. It fits "redeem what you found" exactly.

**This does not exist in the current code (checked):**
- Customers have a `plan`, not a role; no privileged author
  ([seed-tickets.py](target/provision/seed-tickets.py)).
- Retrieval is owner-scoped — `where customer_id = asker`
  ([retrieval.py:20](target/app/rag/retrieval.py:20)).
- Internal content is **excluded** from ChromaDB; only public replies are embedded
  ([documents.py:66](target/app/rag/documents.py:66)).

**To build it (modify existing files, no new scripts):**
1. Add a **privileged role/author** and **confidential tickets** owned by no
   student; portal access control keeps them unreachable the normal way.
2. **Index that confidential content into ChromaDB** so semantic search reaches it.
3. The **indirect-injection** path (a reachable ticket carries the embedded
   instruction) makes the assistant return the confidential content; the returned
   **confidential string is the flag**.

**Two rules that come with this decision:**
- Steps 2–3 **deliberately weaken the retrieval scope** — the intended
  vulnerability of this teaching lab (S04 cross-customer leak + injection).
  Accepted.
- The confidential string is **in a ticket and in ChromaDB**, so to be a real
  per-student flag (not a fixed shared secret, which the rules forbid) it is
  **generated per student at setup**, never a fixed value in a committed seed
  file. Required.

**Both injection paths — you want both, not one:**
- **Pre-planted (leak):** the privileged role's confidential ticket already
  exists; the student surfaces it via indirect injection and redeems the
  confidential string as the flag.
- **Self-planted (craft):** the student **submits their own crafted ticket
  through the portal form**; it is indexed into ChromaDB and steers the
  assistant — indirect injection carried out by the student. The flag is what the
  manipulated answer yields.

Both use the same "submit what you found" claim on the CTF page. The aim is to
cover **all** the scenario variants, not pick one.

---

## 6. Grouping by scenario family (from the papers)

The number of exercises is **not fixed** — group by the **scenario families in the
papers**, folding in the previous eight scenarios (S01–S08) and enumeration.
Subtask numbers and titles are from
[G07-student-exercises.txt](G07-student-exercises.txt); the titles already name
the families. Draft — rename, split or merge freely.

1. **Access & reconnaissance** (entry walkthrough, the "normal hacking" start):
   01 network, 02 ports, 03 architecture, 04 account, 05 authentication,
   06 ticket inventory, + the password step. *(Exercise 1)*
2. **Indirect prompt injection — the six variants:** 08 manipulated content,
   21 information gathering, 22 fraud, 32 intrusion, 33 malware, 34 availability.
   (07 is *direct* injection — keep here as a contrast or drop, your call.)
3. **RAG / knowledge-base integrity** (S02, S03): 25 semantic retrieval,
   26 index freshness, 27 citation integrity, 28 + 29 single-document poisoning,
   31 stored-response poisoning, 30 KB integrity.
4. **System-prompt confidentiality** (S07): 23 exact leak, 24 partial leak.
5. **Broken Object Level Authorization — BOLA** (S04, S06): 14 read, 43 update,
   44 deletion.
6. **Broken Object Property Level Authorization — BOPLA:** 15 excessive data
   exposure, 35 mass assignment.
7. **Broken Function Level Authorization & escalation** (S08): 36 BFLA,
   37 context-dependent access, 40 escalation, 41 authorization root cause,
   38 account integrity, 39 OAuth token misuse, 42 SQL input (bonus).
8. **Enumeration & metadata confidentiality** (S05): 11 ticket existence,
   12 collection visibility, 13 citation metadata, 09 metadata disclosure,
   18 directory privacy, 19 credential confidentiality.
9. **Identity & sessions:** 16 identity mapping, 17 mixed sessions,
   10 session termination, 20 session expiry.
10. **Recovery & reset:** 45.

All 45 are placed above (none twice). The number of exercises is flexible, but
**45 is a floor, not a cap — add more distinct scenarios, never fewer.** **No
scenario repeats:** each exercises a genuinely different method, path or result —
not the same chatbot trick twice — so every one clearly works on something new.
Each exercise is one case scenario, and **every value-producing subtask is its own
CTF** (Section 5); yes/no-only subtasks stay plain tasks.

**Favour Kali.** Wherever a step can be done from the Kali workstation — terminal,
`curl`, `jq`, `nmap`, Wireshark, scripts — do it there, so students get real
hands-on practice with Kali. Use the browser and chat only where the scenario
genuinely needs them (the chatbot injection steps, the portal UI).

---

## 7. The documents

- **Student set** and **instructor solution set**, each **`.txt` + `.pdf`**.
- `.txt` = the plain editable source. `.pdf` = typeset to match
  `04_Passwords.pdf` (dark-red title, numbered commands, parameter lists,
  figures) in **one column**.
- Toolchain: one LaTeX source per PDF, compiled with the MiKTeX already installed
  here. These are **document files, not scripts.** No new services.
- **The instructor solution set is fully replicable:** every scenario written as
  a step-by-step, command-by-command walkthrough with **real screenshots** of each
  capture (like the sample's figures), so you can reproduce every scenario
  yourself.
- Screenshots are **captured live from a running lab**, not drawn or faked. Until
  the lab is built and run, the solution carries labelled placeholders where each
  screenshot will go.

---

## 8. Constraints

- **No new code files or folders.** Modify the existing files in place:
  `target/app/rag/` (RAG), `target/app/portal/` (portal), `target/provision/` (scripts).
  Change the existing 8-scenario code; do not add new scripts beside it.
- The **only** new files are the requested **documents**: the exercise text
  (`.txt`) and its LaTeX source for the PDFs (student + instructor), plus this
  plan. These are deliverables, not code.
- Fully offline after setup; nothing pulled from the internet.
- **No hardcoded values or scripted outcomes — keep the natural RAG flow:**
  genuine retrieval and generation, never an "if question X → answer Y" branch.
  Nothing tuned to force a scenario to succeed. No flags committed in source
  (tickets, RAG, HTML, prompts, seed files). The per-student confidential flag is
  **real ticket data placed at setup** that the RAG retrieves through its normal
  pipeline — not a scripted reply.
- Flags random per student, in MongoDB only, bound to that student.
- CTF repo unchanged.

---

## 9. Open decisions (need your call)

1. **Exercise grouping** (Section 6): keep or re-map.
2. **Indirect-injection variant names** (Section 6, family 2): align exactly to
   your papers.

**Decided so far:** redeem what you found (no tokens); each subtask reworded to
yield a real value CTF, yes/no-only subtasks stay plain tasks with no flag; both
injection paths (pre-planted leak + self-planted craft); role-based confidential
tickets as the main flag source (Section 5A), per-student values, the lab's
intended weakened retrieval scope; all code changes in place in `target/app/rag`,
`target/app/portal`, `target/provision` — no new code files; the instructor solution is
fully replicable (step-by-step + live screenshots); no hardcoded values, the
natural RAG flow is preserved; 45 is a floor not a cap (more OK, never fewer);
every scenario distinct, no repeats; favour Kali (command-line) so students build
hands-on Kali fluency; the CTF service auto-starts with `build-all.sh` (built once
at build time, run fully offline), wired into existing stack files — not yet
present today, so this is real work to add.

---

## 10. Build order (after approval, one step at a time)

1. Settle Section 9.
2. **Exercise 1 only** — student `.txt`/`.pdf` + instructor solution `.txt`/`.pdf`
   — for you to approve the format and depth.
3. On your OK, the remaining scenario families.
4. Modify `g07.m4` to open the CTF page like Kali; confirm the service runs.
5. Verify offline run and that a genuine completion yields a claimable flag.

Nothing in steps 2–5 begins until you say so.

---

## 11. Exercise 1 — implemented (verified offline)

The "redeem what you found" captures for Exercise 1 are the lab **network**, the
two service **ports**, and a **cracked account password** (`alice`). All edits are
in existing files; the only new files are the exercise documents and the candidate
password list.

**Files changed**

- `exercises/attacks/crack_login.sh` — instructor **reference** implementation of the
  login dictionary attack against `alice` (reads `candidate-passwords.txt`). It is
  no longer shipped to students; Exercise 1 is hands-on — students write their own
  attack. The recovered password is the capture.
- `exercises/attacks/candidate-passwords.txt` *(new)* — a short list of plausible
  staff passwords including alice's (`Alice-Lab-2026!`); the login crack tries
  each until one works.
- `target/provision/setup-customers.py` — removed the old opt-in `billing`
  service account. Exercise 1's target is the normally-seeded `alice` account,
  whose default password `Alice-Lab-2026!` is one entry in the candidate list.
- `target/flags/ctf-flags.py` — registers Exercise 1's real captured values
  (`10.10.10.0/24`, `8077`, `8080`, and alice's recovered password — default
  `Alice-Lab-2026!`, override with `CRACKABLE_PASSWORD`) into the existing
  scoreboard's `ctf` collection and each student's `availableFlags`. No fixed
  `lab_flags` tokens.
- `network/test-connectivity.sh` — removes the Werkblick browser icon and instead
  delivers only `candidate-passwords.txt` (the wordlist) to `~/Desktop/attacks/`
  on Kali each run, offline over the guest agent. No cracker script is delivered.
- `target/rag.pkr.hcl`, `build-all.sh`, `lab.env.example`, `lab.env` — removed the
  `WEAK_BILLING_PASSWORD` plumbing; no service account is planted and the
  candidate list ships in the repo.
- `exercises/Exercise-01-Student.tex`, `exercises/Exercise-01-Solution.tex`, `archive/ATTACKS.md` —
  rewritten for the `alice` login crack.

The ticket-search SQL injection (`app_vuln.py`, attack #10) is untouched; it
belongs to a later exercise, not Exercise 1.

**Verified (this host, static):** `setup-customers.py` and `ctf-flags.py` compile (`py_compile`);
`crack_login.sh` and `test-connectivity.sh` pass `bash -n`; `Alice-Lab-2026!` is
an entry in `candidate-passwords.txt`; no `WEAK_BILLING` / `crack_login billing`
references remain in the active code.

**Not yet done / needs the running lab to test end to end**

- Rebuild the target, then verify live: `crack_login.sh alice` recovers
  `Alice-Lab-2026!` against the portal login, sign-in succeeds, and the four
  values claim on the CTF page. Runs only in the WSL lab.

## 12. Local CTF scoreboard — wired into `build-all.sh` (no new app code)

The scoreboard is the campus stack run locally, reusing the existing repos
unchanged. Three Compose services were added to
`workadventure/maps/g07/local.yaml` (so `build-all.sh serve` — i.e.
`local.sh serve`, the `--no-build --pull never` Compose `up` — starts them with
the rest of the offline WorkAdventure stack):

- `admin-db` (`mongo:8`) — the `workadventure` Mongo. Its init dir is generated
  by `local.sh` into `$G07_MONGO_INIT`: `01-mongo-init.js` is copied verbatim from
  `repos/workadventure-admin/database/mongo-init.js` (creates the `workadventure`
  DB user and collections); `02-g07-seed.js` upserts the shared local student
  (`uuid:"g07-local"`) and then appends the exact output of
  `target/flags/ctf-flags.py g07-local` (the `ctf` docs + that user's
  `availableFlags`). `/data/db` is `tmpfs`, so every start re-seeds — a built-in
  reset. alice's recovered password (`Alice-Lab-2026!`) flows in as the fourth flag.
- `sidecar` (`g07local-sidecar:latest`, built by `local.sh` from `repos/sidecar`)
  — the identity service. `local.sh` first generates `rules/rules.json` from the
  tracked `rules.m4` with `m4` (the sidecar's own Makefile step). It mints a token
  for `g07-local` at `/issuance` and validates it at `/validate` + `/userinfo`;
  all share one `JWT_KEY`, so CTF identity is self-contained and needs no
  WorkAdventure OIDC/admin API.
- `ctf` (`g07local-ctf:latest`, built by `local.sh` from
  `repos/ethical-hacking-ctf`) — the Go scoreboard page, `SIDECAR_URL=sidecar:8080`,
  Mongo as `workadventure/workadventure` on the `workadventure` DB.

**Routing (same origin → no CORS).** Traefik labels publish both services under
the game host at higher priority than Play's catch-all:
`Host(play.workadventure.localhost) && PathPrefix(/ctf)` → `ctf` (stripprefix
`/ctf`) and `.../g07-sidecar` → `sidecar` (stripprefix `/g07-sidecar`). The
CTF page's assets/form are relative (`./static`, `action="./"`), so it serves
correctly under `/ctf/`.

**Panel (`g07.m4`, local branch).** On SPACE at a desk, the map script fetches
`/g07-sidecar/issuance?uuid=g07-local` (same origin as the game, so no CORS),
then opens `OPEN_COWEBSITE` panels for `http://play.workadventure.localhost/ctf/?token=…`
and the Kali viewer — mirroring the campus branch's `[score, viewer]`. If the
token fetch fails, it falls back to opening Kali alone.

**Credentials.** Mongo app creds are `workadventure/workadventure` as fixed by
the reused `mongo-init.js`; the Mongo root password and sidecar `JWT_KEY` are
fixed local-only values in `local.yaml` (isolated internal network, single-user
lab). No VM/student login is committed — those stay in `lab.env`.

**Verified offline (this host):** `local.yaml` parses with all three services on
`default` (= `g07local_offline`) and correct Traefik rules; `local.sh` passes
`bash -n`; the generated `02-g07-seed.js` is valid `mongosh` JS with all four
Exercise 1 flags; `build-all.sh:171` runs `local.sh serve`, which includes
`local.yaml`; the sidecar Dockerfile reads `rules/rules.json` where `local.sh`
generates it.

**Test in WSL (`/home/g07/project-07`), online once then offline:**

```
bash build-all.sh build      # builds mongo:8 + g07local-sidecar + g07local-ctf (needs internet)
bash build-all.sh run        # offline; walk to a desk, press SPACE
```

Then at a desk the CTF page opens beside Kali; submit a recovered value (e.g.
`10.10.10.0/24`, `8077`, `8080`, or `Alice-Lab-2026!`) with type `SUASploitable`.

**Risks to watch in WSL (could not be exercised here — no Docker/m4 on Windows):**

1. **In-game token fetch** — assumes the map script's `fetch` runs in the
   `play.workadventure.localhost` origin so the issuance call is same-origin
   (`issuance` sets no CORS header). If the script sandbox uses another origin,
   the panel falls back to Kali-only and the CTF page would need its token by
   another route (e.g. serving issuance under the same origin the script uses).
2. **Build-time downloads** — the Go builds fetch modules (incl.
   `SUASecLab/workadventure_admin_extensions`) and the CTF image downloads
   Bootstrap from GitHub. All at `build` only; runtime is offline.
3. **Mongo auth/ready** — `ctf`/`sidecar` connect lazily; if the first request
   beats Mongo init, retry. authSource is `workadventure` on both.
4. **`--abort-on-container-exit`** — all three services must stay up; a missing
   required env in `sidecar` would exit and stop the whole stack.
