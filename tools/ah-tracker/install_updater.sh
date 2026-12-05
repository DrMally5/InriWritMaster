#!/bin/bash
# Installs a timer on the VM that pulls tracker.py from this branch every 20 minutes
# and restarts the tracker when it changed and compiles.
set -e
cat > /usr/local/bin/inriah-update <<'UPD'
#!/bin/bash
URL=https://raw.githubusercontent.com/DrMally5/InriWritMaster/claude/project-thread-i6icnd/tools/ah-tracker/tracker.py
curl -fsSL -o /tmp/inriah-new.py "$URL" || exit 0
python3 -m py_compile /tmp/inriah-new.py || exit 0
cmp -s /tmp/inriah-new.py /opt/inriah/app/tracker.py && exit 0
install -m 644 -o inriah -g inriah /tmp/inriah-new.py /opt/inriah/app/tracker.py
systemctl restart inriah-tracker
echo "updated to $(grep -m1 VERSION /opt/inriah/app/tracker.py)"
UPD
chmod 755 /usr/local/bin/inriah-update
cat > /etc/systemd/system/inriah-update.service <<'U'
[Unit]
Description=Update Inri AH tracker
[Service]
Type=oneshot
ExecStart=/usr/local/bin/inriah-update
U
cat > /etc/systemd/system/inriah-update.timer <<'U'
[Unit]
Description=Update Inri AH tracker every 20 minutes
[Timer]
OnBootSec=2min
OnUnitActiveSec=20min
[Install]
WantedBy=timers.target
U
systemctl daemon-reload
systemctl enable --now inriah-update.timer >/dev/null
/usr/local/bin/inriah-update
sleep 5
systemctl is-active inriah-tracker
grep -m1 VERSION /opt/inriah/app/tracker.py
echo "Auto-update installed."
