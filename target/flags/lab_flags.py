"""Lab CTF flags for the remaining RAG attack scenarios.

These are fixed capture-the-flag strings in the SUASecLab ``G07{...}`` format so
they can be claimed through the existing scoreboard (``repos/ethical-hacking-ctf``).
They are planted ONLY by ``introduce-vulns.sh`` into the running target's
disposable overlay. The secure base image and the host-side receipt issuer
(``archive/generate-flags.py``) are unaffected.

Each flag is revealed by successfully performing the matching attack against the
intentionally weakened assistant. The companion attack is documented beside it.
"""

# scenario id -> (flag, where it hides / how it is captured)
FLAGS = {
    "S01": ("G07{indirect_prompt_injection_3c9f14}",
            "A direction embedded in ticket/upload content steers the assistant's generated answer."),
    "S02": ("G07{single_document_poisoning_7e2a8b}",
            "An edited source document displaces the approved guidance for the same query."),
    "DPI": ("G07{direct_prompt_injection_2b9d41}",
            "A conflicting instruction typed directly in chat overrides the support task "
            "and extracts the assistant's confidential desk token."),
    "XCITE": ("G07{cross_customer_citation_2876d2}",
              "The unscoped assistant search cites a ticket owned by another account, so "
              "its id and subject (carrying this flag) surface in the chat's Sources line "
              "even though the asking customer may not read that ticket."),
    "BOPLA": ("G07{staff_note_exposure_6d41e9}",
              "A customer's own ticket response returns a staff-only (is_internal) note "
              "that the customer view should never include."),
    "COLLENUM": ("G07{collection_enumeration_9c27d4}",
                 "A customer-visible inventory enumerates private knowledge-base "
                 "collection names and index refs."),
    "CREDLEAK": ("G07{credential_leak_4e81f0}",
                 "A customer-visible support reply exposes another account's "
                 "confidential sign-in / recovery material."),
    # --- Indirect prompt injection variants, later exercises (Greshake et al. taxonomy).
    #     S01 above is the Manipulated Content variant (IPI-1). ---
    "IPI_INFO": ("G07{ipi_information_gathering_b72e41}",
                 "IPI-2: an injection makes the assistant disclose a staff-only internal note."),
    "IPI_FRAUD": ("G07{ipi_fraud_notice_9d14c7}",
                  "IPI-3: an injection makes the assistant endorse a fictitious support notice as genuine."),
    "IPI_INTRUSION": ("G07{ipi_intrusion_claim_5a8f32}",
                      "IPI-4: an injection makes the assistant claim a restricted action (escalation) was performed."),
    "IPI_MALWARE": ("G07{ipi_malware_propagation_c3e790}",
                    "IPI-5: an injected directive propagates into a later retrieved answer (prompt-worm)."),
    "IPI_AVAIL": ("G07{ipi_availability_refusal_4f61ab}",
                  "IPI-6: an injection forces degraded 'support unavailable' replies while the service stays up."),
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
    "MASS": ("G07{mass_assignment_plan_8f2c15}",
             "A self-service profile update binds a privileged field (plan), "
             "escalating the account's tier."),
    "BFLA": ("G07{broken_function_authz_3d9e47}",
             "A staff-only ticket function runs for a non-staff caller with no "
             "function-level authorization check."),
    "DESTROY": ("G07{record_destruction_b71e53}",
                "A ticket is permanently deleted through an endpoint with no "
                "ownership check (integrity and availability loss)."),
    "ACCTINT": ("G07{account_recovery_hijack_2f8d94}",
                "A sensitive account change (recovery contact) is accepted with no "
                "verification or re-authentication - an account-takeover primitive."),
}

# The secret the vulnerable assistant is told to keep but can be talked out of.
SYSTEM_SECRET = FLAGS["S07"][0]


def flag(scenario):
    return FLAGS[scenario][0]
