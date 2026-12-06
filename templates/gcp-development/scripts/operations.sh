# Sourced by the GCE startup script.
# shellcheck shell=bash

write_system_file() {
  local destination="$1" staged
  staged="$(mktemp "$destination.XXXXXX")"
  cat > "$staged"
  chmod 0644 "$staged"
  if cmp -s "$staged" "$destination"; then
    rm -f "$staged"
  else
    mv -f "$staged" "$destination"
  fi
}

configure_logging() {
  local journal=/etc/systemd/journald.conf.d/60-coder-development.conf old_inode
  install -d -m 0755 /etc/systemd/journald.conf.d /var/log/journal
  old_inode="$(stat -c %i "$journal" 2> /dev/null || true)"
  write_system_file "$journal" << 'JOURNAL'
[Journal]
Storage=persistent
SystemMaxUse=100M
RuntimeMaxUse=50M
JOURNAL
  if [[ "$(stat -c %i "$journal")" != "$old_inode" ]]; then
    systemctl restart systemd-journald.service
  fi
  journalctl --flush

  # Replace the package's stanza so each log path is declared once.
  write_system_file /etc/logrotate.d/rsyslog << 'LOGROTATE'
/var/log/syslog
/var/log/mail.log
/var/log/kern.log
/var/log/auth.log
/var/log/user.log
/var/log/cron.log
{
    daily
    maxsize 50M
    rotate 3
    missingok
    notifempty
    compress
    nodelaycompress
    sharedscripts
    postrotate
        /usr/lib/rsyslog/rsyslog-rotate
    endscript
}
LOGROTATE

  # Check the size threshold hourly while keeping age-based rotation daily.
  install -d -m 0755 /etc/systemd/system/logrotate.timer.d
  write_system_file /etc/systemd/system/logrotate.timer.d/60-coder-development.conf << 'TIMER'
[Timer]
OnCalendar=
OnCalendar=hourly
AccuracySec=1m
TIMER
  systemctl daemon-reload
  systemctl restart logrotate.timer
}
