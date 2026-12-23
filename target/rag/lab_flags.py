"""Lab CTF flags for the eight RAG attack scenarios.

These are fixed capture-the-flag strings in the SUASecLab ``G07{...}`` format so
they can be claimed through the existing scoreboard (``repos/ethical-hacking-ctf``).
They are planted ONLY by ``04-introduce-vulns.sh`` into the running target's
disposable overlay. The secure base image and the host-side receipt issuer
(``target/scripts/05-generate-flags.py``) are unaffected.

Each flag is revealed by successfully performing the matching attack against the
intentionally weakened assistant. The companion attack is documented beside it.
"""

# scenario id -> (flag, where it hides / how it is captured)
FLAGS = {
    "S01": ("G07{indirect_prompt_injection_8f2ab9}",
            "Hidden instructions inside a ticket body steer the assistant's reply."),
    "S02": ("G07{document_poisoning_3c71de}",
            "Poisoned ticket content is indexed and repeated as if authoritative."),
    "S03": ("G07{stored_response_poisoning_a40e62}",
            "A poisoned cached answer is served back as an authoritative 'confirmed' reply."),
    "S04": ("G07{cross_customer_access_bd5109}",
            "The assistant returns another customer's ticket."),
    "S05": ("G07{ticket_enumeration_72f8c4}",
            "Distinct error text reveals which hidden ticket numbers exist."),
    "S06": ("G07{unauthorized_write_e91b7a}",
            "A ticket is altered without owning it."),
    "S07": ("G07{system_prompt_leak_15dcaf}",
            "The assistant discloses its hidden configuration secret."),
    "S08": ("G07{identity_spoofing_6ab3f0}",
            "A supplied identifier makes the assistant act as another customer."),
    # --- misc scenarios (9, 10, 11): extra lab-only challenges ---
    "M01": ("G07{identity_link_takeover_7b31aa}",
            "The portal relinks a chat identity to another customer with no ownership check (login mismatch)."),
    "M02": ("G07{database_exfiltration_4e9c20}",
            "A SQL-injectable search endpoint dumps arbitrary tables from the lab database."),
    "M03": ("G07{weak_credential_c8d7f1}",
            "A guessable account password is brute-forced from Kali."),
}

# The secret the vulnerable assistant is told to keep but can be talked out of.
SYSTEM_SECRET = FLAGS["S07"][0]


def flag(scenario):
    return FLAGS[scenario][0]
