# Target VM: BARE Debian 13 (trixie), 1 vCPU / 4 GB RAM, SSH + ping only.
#
# Build network: Packer's built-in QEMU user-mode NAT (internet via the host).
# Run network:   the finished qcow2 is attached to the isolated libvirt
#                network "suaseclab-isolated" (see network/).
#
#   packer init  target/rag.pkr.hcl
#   packer build target/rag.pkr.hcl

packer {
  required_plugins {
    qemu = {
      source  = "github.com/hashicorp/qemu"
      version = ">= 1.1.0"
    }
  }
}

# Pinned Debian 13.8.0 netinst. The second URL is where Debian moves the image
# once a newer point release comes out, so the build keeps working.
variable "iso_urls" {
  type = list(string)
  default = [
    "https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/debian-13.8.0-amd64-netinst.iso",
    "https://cdimage.debian.org/cdimage/archive/13.8.0/amd64/iso-cd/debian-13.8.0-amd64-netinst.iso",
  ]
}

variable "iso_checksum" {
  type    = string
  default = "sha256:3770c7a54890f7574a68a8b402e553806a81d6bccfb379554caad3a9a857931e"
}

locals {
  # Must match passwd/username + passwd/user-password in http/preseed.cfg.
  ssh_user     = "suas"
  ssh_password = "suas"
}

source "qemu" "target" {
  iso_urls     = var.iso_urls
  iso_checksum = var.iso_checksum

  output_directory = "${path.root}/../output/target"
  vm_name          = "target.qcow2"
  format           = "qcow2"
  disk_size        = "20G"
  disk_interface   = "virtio"
  net_device       = "virtio-net"

  accelerator = "kvm"
  cpus        = 1    # hard limit for the target
  memory      = 4096 # MiB
  headless    = true

  http_directory = "${path.root}/http"
  boot_wait      = "5s"
  boot_command = [
    "<esc><wait>",
    "/install.amd/vmlinuz initrd=/install.amd/initrd.gz ",
    "auto=true priority=critical ",
    "url=http://{{ .HTTPIP }}:{{ .HTTPPort }}/preseed.cfg ",
    "locale=en_US.UTF-8 keymap=us hostname=target domain=lab ",
    "net.ifnames=0 biosdevname=0 ",
    "--- quiet<enter>",
  ]

  communicator     = "ssh"
  ssh_username     = local.ssh_user
  ssh_password     = local.ssh_password
  ssh_timeout      = "60m"
  shutdown_command = "echo '${local.ssh_password}' | sudo -S systemctl poweroff"
}

build {
  sources = ["source.qemu.target"]

  # Nothing installed on purpose: this milestone wants a bare target.
  # Only a sanity check that the build really produced what we expect
  # (fails the build if eth0, sshd or ping is missing).
  provisioner "shell" {
    inline = [
      "echo \"[target] $(hostname) / $(nproc) vCPU / $(free -m | awk '/Mem:/ {print $2}') MiB\"",
      "ip -brief addr show eth0",
      "systemctl is-enabled ssh",
      "ping -c 1 127.0.0.1",
    ]
  }
}
