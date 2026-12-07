# Attacker VM: Kali Linux from the official Kali full installer ISO.
#
# OFFLINE: installs only from the local ISO in attacker/offline/iso/
# (downloaded once by fetch-offline.sh); the tools come from the same ISO.
# No internet is used.
#
# Build network: Packer's built-in QEMU user-mode NAT (only for the preseed
#                HTTP server and Packer's SSH login; no internet needed).
# Run network:   the finished qcow2 is attached to the isolated libvirt
#                network "suaseclab-isolated" (see network/).
# Output:        attacker/output/kali.qcow2
#
#   packer build attacker/kali.pkr.hcl   (build-all.sh does this)

packer {
  required_plugins {
    qemu = {
      source  = "github.com/hashicorp/qemu"
      version = ">= 1.1.0"
    }
  }
}

# Pinned Kali 2026.3 full installer ISO, local copy. Unlike the netinst ISO it
# contains every package the build installs, so no mirror is needed.
variable "iso_file" {
  type    = string
  default = "kali-linux-2026.3-installer-amd64.iso"
}

variable "iso_checksum" {
  type    = string
  default = "sha256:db9cbed33edb45727d16911813c2434fcd1419585007884153be22a03b30ec2f"
}

# Credentials come from lab.env (git-ignored): build-all.sh passes
# KALI_USER / KALI_PASSWORD as PKR_VAR_username / PKR_VAR_password.
# No defaults on purpose: no credentials live in this file.
variable "username" {
  type      = string
  sensitive = true
}

variable "password" {
  type      = string
  sensitive = true
}

source "qemu" "kali" {
  iso_url      = "${path.root}/offline/iso/${var.iso_file}"
  iso_checksum = var.iso_checksum

  output_directory = "${path.root}/output"
  vm_name          = "kali.qcow2"
  format           = "qcow2"
  disk_size        = "40G"
  disk_interface   = "virtio"
  net_device       = "virtio-net"

  accelerator = "kvm"
  cpus        = 2
  memory      = 4096
  headless    = true

  # The preseed is a template: Packer fills in the user and password.
  http_content = {
    "/preseed.cfg" = templatefile("${abspath(path.root)}/http/preseed.cfg", {
      username = var.username
      password = var.password
    })
  }
  boot_wait = "5s"
  boot_command = [
    "<esc><wait>",
    "/install.amd/vmlinuz initrd=/install.amd/initrd.gz ",
    "auto=true priority=critical ",
    "url=http://{{ .HTTPIP }}:{{ .HTTPPort }}/preseed.cfg ",
    "locale=en_US.UTF-8 keymap=us hostname=kali domain=lab ",
    "net.ifnames=0 biosdevname=0 ",
    "--- quiet<enter>",
  ]

  communicator     = "ssh"
  ssh_username     = var.username
  ssh_password     = var.password
  ssh_timeout      = "90m"
  shutdown_command = "echo '${var.password}' | sudo -S systemctl poweroff"
}

build {
  sources = ["source.qemu.kali"]

  provisioner "shell" {
    script          = "${path.root}/scripts/01-install-tools.sh"
    execute_command = "echo '${var.password}' | sudo -S -E bash '{{ .Path }}'"
  }
}
