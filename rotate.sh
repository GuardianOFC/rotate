#!/bin/bash

SOCAT_SERVICE="/etc/systemd/system/socat-local.service"
ROTATE_SCRIPT="/usr/local/bin/rotate-socat.sh"
ROTATE_TIMER="/etc/systemd/system/socat-rotate.timer"
ROTATE_TIMER_SERVICE="/etc/systemd/system/socat-rotate.service"
MANAGER_SCRIPT="/usr/local/bin/socat-manager.sh"
LOG_FILE="/var/log/socat-rotate.log"

if ! command -v socat &> /dev/null; then
    apt update && apt install socat -y
fi

if [ ! -f "$SOCAT_SERVICE" ]; then
    cat > "$SOCAT_SERVICE" << 'EOF'
[Unit]
Description=SOCAT Local Backend
After=network.target

[Service]
Type=simple
ExecStart=/usr/bin/socat TCP4-LISTEN:8443,fork,reuseaddr TCP4:127.0.0.1:443
Restart=always
User=root

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable socat-local
    systemctl start socat-local
fi

if [ ! -f "$ROTATE_SCRIPT" ]; then
    cat > "$ROTATE_SCRIPT" << 'EOF'
#!/bin/bash
SERVICE_FILE="/etc/systemd/system/socat-local.service"
IPS=(
    "127.0.0.1"
)
CURRENT_IP=$(grep -oP 'TCP4:\K[0-9.]+' "$SERVICE_FILE")
for i in "${!IPS[@]}"; do
    if [ "${IPS[$i]}" = "$CURRENT_IP" ]; then
        NEXT_INDEX=$(( (i + 1) % ${#IPS[@]} ))
        NEXT_IP="${IPS[$NEXT_INDEX]}"
        break
    fi
done
if [ -z "$NEXT_IP" ]; then
    NEXT_IP="${IPS[0]}"
fi
sed -i "s/TCP4:${CURRENT_IP}:443/TCP4:${NEXT_IP}:443/" "$SERVICE_FILE"
systemctl daemon-reload
systemctl restart socat-local
echo "$(date): Alternado de ${CURRENT_IP} para ${NEXT_IP}" >> /var/log/socat-rotate.log
EOF
    chmod +x "$ROTATE_SCRIPT"
fi

if [ ! -f "$ROTATE_TIMER_SERVICE" ]; then
    cat > "$ROTATE_TIMER_SERVICE" << 'EOF'
[Unit]
Description=SOCAT Rotator Service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/rotate-socat.sh
EOF
fi

if [ ! -f "$ROTATE_TIMER" ]; then
    cat > "$ROTATE_TIMER" << 'EOF'
[Unit]
Description=Rotate SOCAT every minute

[Timer]
OnBootSec=1min
OnUnitActiveSec=1min

[Install]
WantedBy=timers.target
EOF
    systemctl daemon-reload
    systemctl enable socat-rotate.timer
    systemctl start socat-rotate.timer
fi

cat > "$MANAGER_SCRIPT" << 'EOF'
#!/bin/bash
ROTATE_SCRIPT="/usr/local/bin/rotate-socat.sh"
SERVICE_FILE="/etc/systemd/system/socat-local.service"

case "$1" in
    list)
        grep -oP '"\K[0-9.]+(?=")' "$ROTATE_SCRIPT"
        ;;
    add)
        if [ -z "$2" ]; then
            echo "Uso: $0 add <IP>"
            exit 1
        fi
        sed -i "/^IPS=(/a \    \"$2\"" "$ROTATE_SCRIPT"
        systemctl restart socat-rotate.timer
        echo "IP $2 adicionado"
        ;;
    remove)
        if [ -z "$2" ]; then
            echo "Uso: $0 remove <IP>"
            exit 1
        fi
        CURRENT_IP=$(grep -oP 'TCP4:\K[0-9.]+' "$SERVICE_FILE")
        if [ "$CURRENT_IP" = "$2" ]; then
            NEXT_IP=$(grep -oP '"\K[0-9.]+(?=")' "$ROTATE_SCRIPT" | grep -v "$2" | head -1)
            if [ -n "$NEXT_IP" ]; then
                sed -i "s/TCP4:${CURRENT_IP}:443/TCP4:${NEXT_IP}:443/" "$SERVICE_FILE"
                systemctl daemon-reload
                systemctl restart socat-local
            fi
        fi
        sed -i "/\"$2\"/d" "$ROTATE_SCRIPT"
        systemctl restart socat-rotate.timer
        echo "IP $2 removido"
        ;;
    *)
        echo "Uso: $0 {list|add <IP>|remove <IP>}"
        ;;
esac
EOF

chmod +x "$MANAGER_SCRIPT"

echo "Instalação concluída"
echo "Comandos:"
echo "  sudo socat-manager.sh list"
echo "  sudo socat-manager.sh add <IP>"
echo "  sudo socat-manager.sh remove <IP>"
