#!/bin/bash
#############################################################
# Script: coletar-smart.sh
# Objetivo: Coletar informações sobre a saúde dos discos
# Compatibilidade: Debian, Ubuntu e Proxmox VE
#############################################################

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

echo "Host: $(hostname)"
echo "Coleta (UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo

#############################################################
# Verificação da disponibilidade do smartctl
#############################################################

if ! command -v smartctl >/dev/null 2>&1; then
    echo "Comando smartctl não disponível."
    echo "Pacote necessário: smartmontools"
    exit 1
fi

echo "=== Versão do smartctl ==="
smartctl --version
echo

#############################################################
# Identificação dos discos
#############################################################

echo "=== Discos detectados pelo smartctl ==="

DISCOS="$(smartctl --scan-open)"

if [ $? -ne 0 ]; then
    echo "Erro ao identificar os discos."
    exit 1
fi

if [ -z "$DISCOS" ]; then
    echo "Nenhum dispositivo SMART detectado."
    exit 1
fi

echo "$DISCOS"
echo

#############################################################
# Coleta individual dos discos
#############################################################

while read -r DISCO OPCAO TIPO RESTANTE; do

    [ -z "$DISCO" ] && continue
    [[ "$DISCO" == \#* ]] && continue

    echo "=================================================="
    echo "Dispositivo: $DISCO"
    echo "Tipo: $TIPO"
    echo "=================================================="
    echo

    if [ "$OPCAO" = "-d" ] && [ -n "$TIPO" ]; then
        smartctl -a -d "$TIPO" "$DISCO" 2>&1
    else
        smartctl -a "$DISCO" 2>&1
    fi

    STATUS=$?

    echo
    echo "Código de retorno do smartctl: $STATUS"
    echo

done <<< "$DISCOS"

exit 0
