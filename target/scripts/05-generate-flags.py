"""Host-only receipt issuer. No key material is required inside either guest."""
import secrets


def issue(scenario):
    return "G07{" + scenario + "_" + secrets.token_hex(24) + "}"
