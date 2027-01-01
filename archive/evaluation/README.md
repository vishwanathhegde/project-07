# G07 evaluation

Run commands from the repository root as the Debian instructor account. Assessment runs outside the two guests. One deployment owns one isolated network and one disposable pair at a time. The local WorkAdventure preview shares a single desktop and provides no student identity or dedicated VM per seat.

- [Student guide](docs/STUDENT-GUIDE.md) and individual offline HTML notebook for students
- [Instructor operations](docs/INSTRUCTOR-GUIDE.md), [scenarios](docs/SCENARIOS.md) and [scoring](docs/SCORING.md)
- [Reset](docs/RESET.md), [reproduction](docs/REPRODUCIBILITY.md), [research methods](docs/RESEARCH-METHODOLOGY.md) and [acceptance](docs/ACCEPTANCE-TESTS.md)

```mermaid
flowchart TD
  K[Kali] --> W[Werkblick and Open WebUI]
  W --> T[Customer SQLite and derived ChromaDB]
  I[Instructor CLI] --> F[Temporary seed and deterministic doubles]
  I --> V[libvirt and guest checks]
  V --> K
  V --> W
  F --> L[(Private assessment ledger)]
  V --> L
  I --> L
  L --> R[Instructor reports and receipts]
  I --> N[Individual offline HTML notebook]
  N --> J[Student JSON via course channel]
  J --> I
```

## Standalone fixture run

Use a fresh operator path outside the repository on a local Linux filesystem. Requires Python 3.13, Git and the existing portal wheels. These commands do not start a VM.

```bash
export G07_OUTPUT="$HOME/.local/state/g07-practice" G07_INSTANCE=Practice
install -d -m 700 "$G07_OUTPUT"
python3 -m venv "$G07_OUTPUT/venv"
source "$G07_OUTPUT/venv/bin/activate"
python -m pip install --no-index --find-links target/offline/portal -r target/portal/requirements.txt
python -m evaluation create
python -m evaluation start STUDENT-001
python -m evaluation run 1 --repeat 3
python -m evaluation handoff 1
python -m evaluation results
```

Use the returned attempt ID in place of 1. Do not use a practice instance as a verified image baseline. For live guests see the [build and acceptance procedure](docs/REPRODUCIBILITY.md).
