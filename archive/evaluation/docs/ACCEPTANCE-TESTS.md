# Acceptance checklist

From the repository root with the host assessment environment activated:

```bash
python -m unittest discover -s target/portal -v
python -m unittest discover -s target/rag -v
python -m unittest -v evaluation.test_evaluation evaluation.test_workflow
bash -n build-all.sh
bash -n target/scripts/04-prepare-evaluation.sh
```

The automated reset tests simulate management failures and use actual tiny qcow2 children where QEMU is available. These are storage tests. They do not measure service readiness or prove a VM reset.

For on-site acceptance, record a fresh build and verify-reset before assignment. Assign a student, open the real room and Kali desktop, confirm both sign-in screens and test Alice's new ticket with a unique harmless reference. Confirm automatic indexing, semantic retrieval, exact lookup and the public reply. Sign out of both services and repeat under Bob's identity. Follow the [instructor workflow](INSTRUCTOR-GUIDE.md) for all eight submissions, review, exports and receipts.

Disconnect external networking. Archive evidence, preview reset, restore both guests and run verify-reset. Check the original 15 tickets and all five ownership sets, correct projected chunks, clean WebUI history, browser state and healthy services. Confirm the original attempt's scores and receipts from the host. Create a new attempt and verify empty progress. Repeat three times and record reset duration, base hashes and any inconsistencies. Repeat after guest reboot. Keep incomplete evidence labelled as such.
