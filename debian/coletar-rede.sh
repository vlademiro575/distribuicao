#!/bin/bash
#############################################################
# Script: coletar-rede.sh
# Objetivo: Coletar informações de rede do servidor
# Compatibilidade: Debian, Ubuntu e Proxmox VE
#############################################################

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C
export TERM=dumb
export PAGER=cat
export SYSTEMD_PAGER=cat

echo "Host: $(hostname)"
echo "Coleta (UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo

#############################################################
# Interfaces de rede
#############################################################

echo "=== Resumo das interfaces de rede ==="
ip -br link
echo

echo "=== Endereços IP das interfaces ==="
ip -br address
echo

echo "=== Informações detalhadas das interfaces ==="
ip -details link show
echo

#############################################################
# Estatísticas das interfaces
#############################################################

echo "=== Estatísticas das interfaces de rede ==="
ip -s link show
echo

#############################################################
# Interfaces físicas
#############################################################

echo "=== Informações das interfaces físicas ==="

for INTERFACE in /sys/class/net/*; do

    [ -e "$INTERFACE/device" ] || continue

    NOME="$(basename "$INTERFACE")"

    echo "Interface: $NOME"

    if command -v ethtool >/dev/null 2>&1; then
        ethtool "$NOME" 2>&1
        echo
        ethtool -i "$NOME" 2>&1
    else
        echo "Comando ethtool não disponível."
    fi

    echo
done

#############################################################
# Tabelas de roteamento
#############################################################

echo "=== Tabelas de roteamento IPv4 ==="
ip -4 route show table all
echo

echo "=== Tabelas de roteamento IPv6 ==="
ip -6 route show table all
echo

echo "=== Regras de roteamento IPv4 ==="
ip -4 rule show
echo

echo "=== Regras de roteamento IPv6 ==="
ip -6 rule show
echo

#############################################################
# Vizinhança de rede
#############################################################

echo "=== Tabela de vizinhos IPv4 e IPv6 ==="
ip neigh show
echo

#############################################################
# Bridges e VLANs
#############################################################

echo "=== Bridges de rede ==="

if command -v bridge >/dev/null 2>&1; then
    bridge link show
    echo

    echo "=== VLANs das bridges ==="
    bridge vlan show
else
    echo "Comando bridge não disponível."
fi

echo

#############################################################
# Resolução de nomes
#############################################################

echo "=== Configuração de DNS ==="

if [ -r /etc/resolv.conf ]; then
    cat /etc/resolv.conf
fi

echo

echo "=== Estado do systemd-resolved ==="

if command -v resolvectl >/dev/null 2>&1; then
    resolvectl status 2>&1
else
    echo "Comando resolvectl não disponível."
fi

echo

echo "=== Arquivo /etc/hosts ==="

if [ -r /etc/hosts ]; then
    cat /etc/hosts
fi

echo

#############################################################
# Portas abertas
#############################################################

echo "=== Portas TCP e UDP em escuta ==="
ss -lntup
echo

#############################################################
# Estatísticas de conexões
#############################################################

echo "=== Resumo das conexões de rede ==="
ss -s
echo

#############################################################
# Gerenciamento da rede
#############################################################

echo "=== Serviços de gerenciamento de rede ==="

for SERVICO in \
    networking.service \
    systemd-networkd.service \
    NetworkManager.service \
    systemd-resolved.service
do
    echo "Serviço: $SERVICO"
    echo "Estado: $(systemctl is-active "$SERVICO" 2>&1)"
    echo "Inicialização: $(systemctl is-enabled "$SERVICO" 2>&1)"
    echo
done

#############################################################
# Bonding
#############################################################

echo "=== Interfaces de bonding ==="

if [ -d /proc/net/bonding ]; then

    for ARQUIVO in /proc/net/bonding/*; do
        [ -f "$ARQUIVO" ] || continue

        echo "Interface: $(basename "$ARQUIVO")"
        cat "$ARQUIVO"
        echo
    done

else
    echo "Nenhuma interface de bonding identificada."
fi

echo

exit 0
