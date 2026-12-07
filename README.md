# Security-Assistent-RAG-Project — SUASecLab extension

## Milestone 1: NETWORK

An isolated virtual network, two VMs built onto it, and a test that proves they
can reach each other. No RAG, no attacks yet.

| VM       | Built from (local ISO)                   | Resources     | Lab IP (DHCP) |
|----------|------------------------------------------|---------------|---------------|
| target   | Debian 13.8 netinst: SSH + ping          | 1 vCPU / 4 GB | 10.10.10.10   |
| attacker | official Kali 2026.3 full installer ISO  | 2 vCPU / 4 GB | 10.10.10.20   |

Stack: QEMU + KVM, Packer, libvirt, bash/python. Host: Debian 13 (amd64).

### Offline by design

Internet is used **once**, by `fetch-offline.sh`, which downloads everything into
`offline/` folders next to what uses them. After that, every script runs with
**no internet**, on this machine or any other Debian 13 machine the repo
(including its `offline/` folders) is copied to.

### Run

```bash
sudo bash fetch-offline.sh   # ONCE, on an online Debian 13 machine (the only internet step)
sudo bash setup-host.sh      # offline: QEMU/KVM, libvirt, Packer from the bundle; then log out/in
cp lab.env.example lab.env   # set the VM users/passwords (git-ignored, never committed)
bash build-all.sh            # offline: network -> target -> Kali -> test
```

`build-all.sh` ends with `RESULT: PASS` or `RESULT: FAIL`. To repeat only the
test: `bash network/test-connectivity.sh`.

Step-by-step instructions and troubleshooting: [RUN-TESTS.md](RUN-TESTS.md).
What `setup-host.sh` does: [HOST-SETUP.md](HOST-SETUP.md).

### Files

```
fetch-offline.sh                one-time download of everything (the ONLY internet step)
setup-host.sh                   offline host prep: KVM, QEMU, libvirt, Packer, groups
build-all.sh                    offline: network -> target -> Kali -> test
lab.env.example                 template for lab.env (VM users/passwords)
lab.env                         YOUR credentials                    (git-ignored, never committed)
network/kali-run.sh             run a command inside Kali from the host (guest agent)
offline/                        host packages, Packer, Packer plugin   (downloaded, git-ignored)
network/net-isolated.xml        isolated libvirt network, 10.10.10.0/24, DHCP
network/setup-network.sh        net-define / net-start / net-autostart (idempotent; --recreate)
network/test-connectivity.sh    target up + DHCP IP -> Kali up -> Kali pings target
target/rag.pkr.hcl              Packer: bare Debian 13 target (1 vCPU / 4 GB)
target/http/preseed.cfg         hands-free Debian install from the ISO (no mirror)
target/offline/iso/             Debian 13 netinst ISO               (downloaded, git-ignored)
target/output/                  built target.qcow2                  (git-ignored)
attacker/kali.pkr.hcl           Packer: Kali from the official ISO
attacker/http/preseed.cfg       hands-free Kali install from the ISO (no mirror)
attacker/scripts/01-install-tools.sh   installs the Kali tools from the ISO (offline)
attacker/offline/iso/           Kali full installer ISO             (downloaded, git-ignored)
attacker/output/                built kali.qcow2                    (git-ignored)
RUN-TESTS.md, HOST-SETUP.md     how to run, test and replicate
```

Attacker and target are separate Packer builds and can each be rebuilt on
their own: `packer build -force target/rag.pkr.hcl` or
`packer build -force attacker/kali.pkr.hcl` (with
`PACKER_PLUGIN_PATH=$PWD/offline/packer-plugins`, as `build-all.sh` sets it).

### Two networks: NAT at build time, isolated at run time

The lab network has no internet on purpose. A VM sees a different network
depending on when it runs:

```
 BUILD (packer build)                          RUN (test / lab)
 VM ── QEMU user-mode NAT ── host                  kali ───┐
      private to each build, no libvirt            target ──┴── suaseclab-isolated
      (preseed over HTTP + Packer's SSH login)               10.10.10.0/24, no forward/NAT
```

- **Build time:** Packer starts QEMU with QEMU's built-in user-mode NAT. Packer
  serves the preseed and logs in over SSH through it. The installer installs
  everything from the local ISO (no mirror), so this NAT needs no internet.
- **Run time:** libvirt boots the finished `target/output/target.qcow2` and
  `attacker/output/kali.qcow2` with their NICs on `suaseclab-isolated`. That
  network has no `<forward>` element, so nothing is routed or NATed. The VMs
  reach each other and the host bridge `10.10.10.1`, and nothing else.
  libvirt's dnsmasq provides DHCP.

The image is the same in both cases; only the network it's started on changes.
Both preseeds pin the NIC name to `eth0` (`net.ifnames=0`), so the DHCP config
written at build time still matches at run time.

### Lab credentials

The VM users and passwords live only in `lab.env` (git-ignored, never
committed). Create it once from the template and set your own values:

```bash
cp lab.env.example lab.env      # then edit KALI_USER/KALI_PASSWORD, TARGET_USER/TARGET_PASSWORD
```

`build-all.sh` reads it and passes the values to Packer as hidden (sensitive)
variables; the preseed files are templates filled in at build time. Root login
is disabled in both VMs; the lab user has sudo. Changing a password needs a
rebuild.
