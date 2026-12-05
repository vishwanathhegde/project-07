# Security-Assistent-RAG-Project — SUASecLab extension

## Milestone 1: NETWORK

An isolated virtual network, two VMs built onto it, and a test that proves they
can reach each other. No RAG, no attacks yet.

| VM       | Built from                      | Resources     | Lab IP (DHCP) |
|----------|---------------------------------|---------------|---------------|
| target   | Debian 13.8 netinst: SSH + ping | 1 vCPU / 4 GB | 10.10.10.10   |
| attacker | official Kali 2026.3 netinst    | 2 vCPU / 4 GB | 10.10.10.20   |

Stack: QEMU + KVM, Packer, libvirt, bash/python. Host: Debian 13 with
`qemu-kvm`, `libvirt`, `packer` (plus `qemu-utils` and `python3`), and your user
in the `libvirt` and `kvm` groups.

### Run

```bash
sudo bash setup-host.sh     # once per machine (see HOST-SETUP.md), then log out/in
bash build-all.sh
```

This runs `network/setup-network.sh`, then builds the target, then builds Kali,
then runs `network/test-connectivity.sh`, which ends with `RESULT: PASS` or
`RESULT: FAIL`. To repeat only the test:

```bash
bash network/test-connectivity.sh
```

Step-by-step instructions and troubleshooting: [RUN-TESTS.md](RUN-TESTS.md).

### Files

```
setup-host.sh                   one-time host prep: KVM, QEMU, libvirt, Packer, groups
HOST-SETUP.md                   what setup-host.sh does, step by step (new PC)
RUN-TESTS.md                    how to build, run and repeat the test
network/net-isolated.xml        isolated libvirt network, 10.10.10.0/24, DHCP
network/setup-network.sh        net-define / net-start / net-autostart (idempotent; --recreate)
network/test-connectivity.sh    target up + DHCP IP -> Kali up -> Kali pings target
target/rag.pkr.hcl              Packer: bare Debian 13 target (1 vCPU / 4 GB)
target/http/preseed.cfg         hands-free Debian install
attacker/kali.pkr.hcl           Packer: Kali from the official ISO
attacker/http/preseed.cfg       hands-free Kali install
attacker/scripts/01-install-tools.sh   minimal tools for now
build-all.sh                    network -> target -> Kali -> test
output/                         built qcow2 images (git-ignored)
```

Attacker and target are separate Packer builds and can each be rebuilt on
their own: `packer build -force target/rag.pkr.hcl` or
`packer build -force attacker/kali.pkr.hcl`.

### Internet split: NAT at build time, isolated at run time

The lab network has no internet on purpose, but installing an OS needs
internet. So a VM sees a different network depending on when it runs:

```
 BUILD (packer build)                         RUN (test / lab)
 VM ── QEMU user-mode NAT ── host ── internet     kali ───┐
      private to each build, no libvirt           target ──┴── suaseclab-isolated
                                                           10.10.10.0/24, no forward/NAT
```

- **Build time:** Packer starts QEMU with QEMU's built-in user-mode NAT. The
  installer downloads packages through the host. Packer serves the preseed and
  logs in over SSH through this NAT. The isolated network isn't involved.
- **Run time:** libvirt boots the finished `output/*/*.qcow2` with its NIC on
  `suaseclab-isolated`. That network has no `<forward>` element, so nothing is
  routed or NATed. The VMs reach each other and the host bridge `10.10.10.1`,
  and nothing else. libvirt's dnsmasq provides DHCP.

The image is the same in both cases; only the network it's started on changes.
Both preseeds pin the NIC name to `eth0` (`net.ifnames=0`), so the DHCP config
written at build time still matches at run time.

### Lab credentials

target: `suas` / `suas`  ·  kali: `kali` / `kali`  (root login disabled, both have sudo)
