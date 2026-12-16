#!/bin/bash
#############################################################
# Script: coletar-sistema.sh
# Objetivo: Coletar informações gerais do sistema operacional
# Compatibilidade: Debian, Ubuntu e Proxmox VE
#############################################################

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

echo "Host: $(hostname)"
echo "Coleta (UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo

echo "=== Identificação do sistema ==="
if command -v hostnamectl >/dev/null 2>&1; then
    hostnamectl
else
    hostname
fi
echo

echo "=== Distribuição Linux ==="
if [ -r /etc/os-release ]; then
    cat /etc/os-release
else
    echo "Arquivo /etc/os-release não encontrado."
fi
echo

echo "=== Kernel e arquitetura ==="
uname -a
echo

echo "=== Tempo de atividade ==="
uptime
echo

echo "=== Última inicialização do sistema ==="
who -b
echo

echo "=== Data, hora e fuso horário ==="
date
if command -v timedatectl >/dev/null 2>&1; then
    timedatectl
fi
echo

echo "=== Tipo de virtualização ==="
if command -v systemd-detect-virt >/dev/null 2>&1; then
    systemd-detect-virt
else
    echo "Comando systemd-detect-virt não disponível."
fi
echo

echo "=== Versão do systemd ==="
if command -v systemctl >/dev/null 2>&1; then
    systemctl --version
else
    echo "Systemd não disponível."
fi
echo

exit 0
