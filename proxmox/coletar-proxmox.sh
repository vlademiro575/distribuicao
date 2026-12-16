#!/usr/bin/env bash
# Coleta local de discos e storages em um nó Proxmox VE.
set -uo pipefail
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

storages_em_gib() {
    # pvesm status fornece as colunas de capacidade em KiB.
    pvesm status | awk '
        function gib(kib) {
            return (kib ~ /^[0-9]+$/ ? sprintf("%.2f", kib / 1048576) : "-")
        }
        NR == 1 {
            printf "%-22s %-12s %-10s %12s %12s %12s %8s\n",
                "Storage", "Tipo", "Estado", "Total GiB", "Usado GiB", "Livre GiB", "Uso %"
            next
        }
        NF {
            printf "%-22s %-12s %-10s %12s %12s %12s %8s\n",
                $1, $2, $3, gib($4), gib($5), gib($6), $7
        }
    '
}

if ! command -v pvesm >/dev/null || ! command -v pvesh >/dev/null; then
    printf 'Execute o coletor em um nó Proxmox VE com pvesm e pvesh no PATH.\n' >&2
    exit 1
fi

no=$(hostname -s) || exit 1
printf 'Nó Proxmox: %s\nColeta (UTC): %s\n' "$no" "$(date -u +%FT%TZ)"

secao 'Storages cadastrados no Proxmox: capacidade, ocupação e estado' storages_em_gib
secao 'Sistema de arquivos da raiz do nó' df -hT /
secao 'Discos físicos reconhecidos pelo Proxmox' \
    pvesh get "/nodes/$no/disks/list" --output-format text

if command -v vgs >/dev/null && command -v lvs >/dev/null; then
    secao 'Grupos LVM: tamanho e espaço livre para alocação' \
        vgs --units g -o vg_name,vg_size,vg_free
    secao 'Pools LVM-thin: tamanho e ocupação de dados e metadados' \
        lvs --units g --select 'segtype=thin-pool' \
            -o vg_name,lv_name,lv_size,segtype,data_percent,metadata_percent
fi

if command -v zpool >/dev/null; then
    secao 'Pools ZFS: capacidade, espaço livre e saúde' \
        zpool list -o name,size,alloc,free,cap,health
fi

exit "$falhas"


