# Security-Assistent-RAG-Project — SUASecLab extension

## Milestone 1: NETWORK

An isolated virtual lab network with two VMs on it, and a test that proves they
can reach each other (and cannot reach the internet). No RAG and no attack
scenarios yet.

| VM       | Built from                     | Resources       | Lab IP (DHCP) |
|----------|--------------------------------|-----------------|---------------|
| target   | Debian 13.8 netinst, SSH only  | 1 vCPU / 4 GB   | 10.10.10.10   |
| attacker | official Kali 2026.3 netinst   | 2 vCPU / 4 GB   | 10.10.10.20   |

Stack: **QEMU + KVM** (hypervisor), **Packer** (image builds), **libvirt**
(network and run time), bash/python for configuration.

### Host requirements

A Debian 13 machine with hardware virtualization and:

```bash
sudo apt install qemu-system-x86 qemu-utils libvirt-daemon-system libvirt-clients python3
# packer: install from HashiCorp's apt repo (https://developer.hashicorp.com/packer/install)
sudo usermod -aG libvirt,kvm "$USER"    # then log out and back in
```

Nothing else is assumed.

### Quick start

```bash
bash build-all.sh                    # network -> target image -> Kali image
bash network/test-connectivity.sh    # boots both, pings target from Kali, prints PASS/FAIL
```

For the full step-by-step procedure, including re-running and troubleshooting,
see [RUN-TESTS.md](RUN-TESTS.md).

### Layout

```
network/net-isolated.xml        libvirt network: isolated, 10.10.10.0/24, DHCP
network/setup-network.sh        define + start + autostart the network (idempotent)
network/test-connectivity.sh    boot both images, Kali pings target -> PASS/FAIL
target/rag.pkr.hcl              Packer: bare Debian 13 target
target/http/preseed.cfg         unattended Debian install answers
attacker/kali.pkr.hcl           Packer: Kali from the official ISO
attacker/http/preseed.cfg       unattended Kali install answers
attacker/scripts/01-install-tools.sh   Kali tooling (kali-linux-headless, ...)
build-all.sh                    runs network, then target, then attacker
output/                         built images (git-ignored)
```

The attacker and the target are **separate Packer builds**. Each one can be
rebuilt on its own:

```bash
packer init attacker/kali.pkr.hcl && packer build -force attacker/kali.pkr.hcl
packer init target/rag.pkr.hcl    && packer build -force target/rag.pkr.hcl
```

### The internet split (build time vs. run time)

The lab network has **no internet** on purpose. Installing an OS and the Kali
tools does need internet. So each VM uses two different networks at two
different times:

```
 BUILD TIME (packer build)                RUN TIME (test / lab use)
 ─────────────────────────                ─────────────────────────
  VM ── QEMU user-mode NAT ── host ── internet     kali ──┐
       (Packer's default, private to             target ──┴── virbr-suas  (suaseclab-isolated)
        each build, needs no libvirt)                          10.10.10.0/24, no forward, no NAT
```

1. **Build time: NAT.** `packer build` starts QEMU directly with QEMU's
   built-in user-mode NAT. The installer downloads packages and Kali installs
   its tools through the host's connection. Packer also serves `preseed.cfg`
   over this NAT and logs in over SSH through a forwarded port. The isolated
   network isn't used at all during a build.
2. **Run time: isolated.** The finished `output/*/*.qcow2` images are booted by
   libvirt with their NIC on `suaseclab-isolated`. That network has no
   `<forward>` element, so libvirt routes and NATs nothing. VMs can talk to
   each other and to the host bridge IP `10.10.10.1`, and to nothing else.
   libvirt's dnsmasq hands out DHCP leases, and fixed MACs pin each VM to its
   IP.

So the network a VM is on depends only on how it is started. Nothing inside
the image changes. The NIC is named `eth0` in both cases
(`net.ifnames=0`, set by the preseed), so the DHCP config the installer writes
at build time also works at run time.

### Credentials (lab only)

| VM     | user   | password |
|--------|--------|----------|
| target | `suas` | `suas`   |
| kali   | `kali` | `kali`   |

Root login is disabled; both users have `sudo`.
