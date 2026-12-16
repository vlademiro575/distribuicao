#!/usr/bin/env bash
# Lista as máquinas virtuais e os contêineres de um nó Proxmox VE.
set -u
export LC_ALL=C
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

falhas=0

secao() {
    local titulo=$1
    shift
    printf '\n=== %s ===\n' "$titulo"
    if ! "$@" 2>&1; then
        printf 'Falha nesta seção (%s).\n' "$1"
        falhas=1
    fi
}

if ! command -v qm >/dev/null || ! command -v pct >/dev/null; then
    printf 'ERRO: Não encontrei os comandos qm OU pct.\n' >&2
    exit 1
fi

no=$(hostname -s) || exit 1
coletado_em=$(date -u +%FT%TZ) || exit 1
printf 'Nó Proxmox: %s\nColeta (UTC): %s\n' "$no" "$coletado_em"

secao 'Máquinas virtuais QEMU/KVM' qm list
secao 'Contêineres LXC' pct list

exit "$falhas"


