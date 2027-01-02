#!/bin/bash

# Keep the shared-folder permissions.
cat >>/etc/sudoers.d/kali <<EOF
laboratory laboratory = (root) NOPASSWD: /usr/bin/mount
laboratory laboratory = (root) NOPASSWD: /usr/bin/umount
EOF

# Network
mv /tmp/network.sh /opt/network.sh
chmod a+x /opt/network.sh

# Setup networking script
(crontab -l 2>/dev/null; echo "* * * * * sudo bash /opt/network.sh") | crontab -

# Use the signed distribution packages installed by install-kali-packages.sh.
python3 -m venv --system-site-packages /opt/venv || exit 1
echo "source /opt/venv/bin/activate" >> .zshrc
source /opt/venv/bin/activate
python -c "import mechanize, requests" || exit 1

## Configure TCP client
# Compile
python -c "import py_compile; py_compile.compile('/tmp/tcp_client.py')"
cp /tmp/__pycache__/tcp_client.*.pyc /opt/tcp_client
chmod a+x /opt/tcp_client

# Create crontab entry
(crontab -l 2>/dev/null; echo "* * * * * /opt/tcp_client") | crontab -

## Install SUASecLab CA cert

# Operating system
cp /tmp/suasploitable_ca.crt /usr/local/share/ca-certificates
update-ca-certificates

# Firefox
mkdir -p /usr/lib/mozilla/certificates /usr/lib/firefox-esr/distribution
cp /tmp/suasploitable_ca.crt /usr/lib/mozilla/certificates
mv /tmp/firefox_policies.json /usr/lib/firefox-esr/distribution/policies.json

## Disable screensaver and hibernate
mv /tmp/kali_environment.sh /opt/kali_environment.sh
chmod a+x /opt/kali_environment.sh

# Create autostart directory
mkdir -p /home/laboratory/.config/autostart
cd /home/laboratory/.config/autostart

# Run script
touch xfce_environment.desktop
desktop-file-edit \
    --set-name="Set up environment" \
    --set-key="Type" --set-value="Application" \
    --set-key="Exec" --set-value="/opt/kali_environment.sh" \
    xfce_environment.desktop
