#!/bin/bash
#############################################################
# Script: coletar-hardware.sh
# Objetivo: Coletar informações sobre o hardware
# Compatibilidade: Debian, Ubuntu e Proxmox VE
#############################################################

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

echo "Host: $(hostname)"
echo "Coleta (UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo

echo "=== Processador ==="
if command -v lscpu >/dev/null 2>&1; then
    lscpu
else
    echo "Comando lscpu não disponível."
fi
echo

echo "=== Memória RAM e Swap ==="
free -h
echo

echo "=== Informações da BIOS ==="
if command -v dmidecode >/dev/null 2>&1; then
    dmidecode -t bios
else
    echo "Comando dmidecode não disponível."
fi
echo

echo "=== Informações da placa-mãe ==="
if command -v dmidecode >/dev/null 2>&1; then
    dmidecode -t baseboard
else
    echo "Comando dmidecode não disponível."
fi
echo

echo "=== Módulos de memória RAM ==="
if command -v dmidecode >/dev/null 2>&1; then
    dmidecode -t memory
else
    echo "Comando dmidecode não disponível."
fi
echo

echo "=== Dispositivos PCI e respectivos drivers ==="
if command -v lspci >/dev/null 2>&1; then
    lspci -nnk
else
    echo "Comando lspci não disponível."
fi
echo

echo "=== Dispositivos USB ==="
if command -v lsusb >/dev/null 2>&1; then
    lsusb
else
    echo "Comando lsusb não disponível."
fi
echo

echo "=== Interfaces físicas de rede ==="
for interface in /sys/class/net/*; do
    if [ -e "$interface/device" ]; then
        echo "Interface: $(basename "$interface")"

        if [ -r "$interface/address" ]; then
            echo "MAC: $(cat "$interface/address")"
        fi

        if [ -r "$interface/operstate" ]; then
            echo "Estado: $(cat "$interface/operstate")"
        fi

        if [ -L "$interface/device/driver" ]; then
            echo "Driver: $(basename "$(readlink -f "$interface/device/driver")")"
        fi

        echo
    fi
done

echo "=== Sensores de temperatura e tensão ==="
if command -v sensors >/dev/null 2>&1; then
    sensors
else
    echo "Comando sensors não disponível."
fi
echo

exit 0
