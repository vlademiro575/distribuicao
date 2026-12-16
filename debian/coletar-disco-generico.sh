#!/usr/bin/env bash
# Coleta local de espaço em disco para servidores Debian.
set -u
export LC_ALL=C
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

falhas=0

secao() {
    local titulo=$1
    shift
    printf '\n=== %s ===\n' "$titulo"
    if ! "$@" 2>&1; then
        printf 'Falha ao executar %s.\n' "$1"
        falhas=1
    fi
}

printf 'Servidor: %s\nColeta (UTC): %s\n' "$(hostname)" "$(date -u +%FT%TZ)"

secao 'Sistemas de arquivos montados: espaço total, usado e disponível' \
    df -h -l -x tmpfs -x devtmpfs --output=source,fstype,size,used,avail,pcent,target

secao 'Discos, partições e volumes: capacidade e montagem' \
    lsblk -o NAME,TYPE,SIZE,FSTYPE,MOUNTPOINTS

if command -v vgs >/dev/null && command -v lvs >/dev/null; then
    printf '\n=== Grupos LVM: capacidade e espaço livre para alocação ===\n'
    if grupos=$(vgs --units g -o vg_name,vg_size,vg_free,lv_count); then
        if [[ -n "$grupos" ]]; then
            printf '%s\n' "$grupos"
            secao 'Volumes lógicos: tamanho, tipo e ocupação de pools thin' \
                lvs --units g -o vg_name,lv_name,lv_size,segtype,pool_lv,data_percent,metadata_percent
        else
            printf 'Nenhum grupo de volumes LVM encontrado.\n'
        fi
    else
        printf 'Falha ao consultar os grupos LVM. Execute a coleta como root.\n'
        falhas=1
    fi
else
    printf '\nConsulta LVM indisponível: comandos vgs e/ou lvs ausentes no PATH.\n'
fi

exit "$falhas"


