#!/bin/sh

#############################################################
# Parte I: Declaração das variáveis do script
#############################################################

# PATH (O CRONTAB nao inclui)
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# Configuracao local (mantida fora do repositorio)
umask 077
DIRETORIO_CONFIG="/root/distribuicao"
ARQUIVO_CONFIG="$DIRETORIO_CONFIG/config.conf"

erro() { echo "ERRO: $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || erro "Execute como root"
[ -d "$DIRETORIO_CONFIG" ] && [ ! -L "$DIRETORIO_CONFIG" ] &&
    [ "$(stat -f '%u:%OLp' "$DIRETORIO_CONFIG")" = "0:700" ] ||
    erro "Diretorio de configuracao deve pertencer ao root e ter permissao 700"
[ -f "$ARQUIVO_CONFIG" ] && [ ! -L "$ARQUIVO_CONFIG" ] && [ -r "$ARQUIVO_CONFIG" ] &&
    [ "$(stat -f '%u:%OLp' "$ARQUIVO_CONFIG")" = "0:600" ] ||
    erro "config.conf deve ser arquivo regular do root com permissao 600"

unset PLATAFORMA DIRETORIO_ORIGEM DIRETORIO_DESTINO_BASE USUREMOTO IPREMOTO
unset TAMANHO_MAXIMO_LOG IDADE_MAXIMA_LOG
. "$ARQUIVO_CONFIG" || erro "Falha ao carregar config.conf"
[ "${PLATAFORMA:-}" = pfsense ] || erro "PLATAFORMA deve ser pfsense"

case "${DIRETORIO_ORIGEM:-}" in
    /) erro "Diretorio de origem invalido" ;;
    /*) [ -d "$DIRETORIO_ORIGEM" ] || erro "Diretorio de origem inexistente" ;;
    *) erro "Diretorio de origem invalido" ;;
esac
case "${DIRETORIO_DESTINO_BASE:-}" in
    /|*[!a-zA-Z0-9._/-]*) erro "Diretorio de destino invalido" ;;
    /*) ;;
    *) erro "Diretorio de destino invalido" ;;
esac
case "${USUREMOTO:-}" in
    ''|[!a-zA-Z0-9_]*|*[!a-zA-Z0-9_-]*) erro "Usuario remoto invalido" ;;
esac
case "${IPREMOTO:-}" in
    ''|[!a-zA-Z0-9]*|*[!a-zA-Z0-9.-]*) erro "Endereco remoto invalido" ;;
esac
command -v rsync >/dev/null 2>&1 || erro "rsync nao encontrado"

# Politica local: MiB inteiros (1 a 90) e janela de 1 a 3650 dias.
TAMANHO_MAXIMO_LOG="${TAMANHO_MAXIMO_LOG-20M}"
IDADE_MAXIMA_LOG="${IDADE_MAXIMA_LOG-30}"
case "$TAMANHO_MAXIMO_LOG" in
    [1-9]M|[1-9][0-9]M) ;;
    *) erro "TAMANHO_MAXIMO_LOG deve ser de 1M a 90M" ;;
esac
[ "${TAMANHO_MAXIMO_LOG%M}" -le 90 ] || erro "TAMANHO_MAXIMO_LOG deve ser de 1M a 90M"
case "$IDADE_MAXIMA_LOG" in
    ''|0*|*[!0-9]*) erro "IDADE_MAXIMA_LOG deve ser de 1 a 3650 dias" ;;
esac
[ "${#IDADE_MAXIMA_LOG}" -le 4 ] && [ "$IDADE_MAXIMA_LOG" -le 3650 ] ||
    erro "IDADE_MAXIMA_LOG deve ser de 1 a 3650 dias"
LIMITE_BYTES=$(( ${TAMANHO_MAXIMO_LOG%M} * 1024 * 1024 ))

# Identificador geral do HOST
ARQUIVO_IDHOST="/root/IDHOST"

if [ ! -r "$ARQUIVO_IDHOST" ]; then
    echo "ERRO: Arquivo IDHOST inexistente ou inacessivel." >&2
    exit 1
fi

if ! IDHOST="$(cat "$ARQUIVO_IDHOST")"; then
    echo "ERRO: Falha ao ler o arquivo IDHOST." >&2
    exit 1
fi

case "$IDHOST" in
    ''|[!a-z0-9]*|*[!a-z0-9-]*)
        echo "ERRO: IDHOST vazio ou invalido." >&2
        exit 1
        ;;
esac

# Chave usada para transferencia
CHAVE="/root/.ssh/$IDHOST"


[ -r "$CHAVE" ] || erro "Chave SSH inexistente ou inacessivel"
cd "$DIRETORIO_ORIGEM" || erro "Falha ao acessar diretorio de origem"

# Nome do arquivo a ser gerado
NOME_ARQUIVO="${DIRETORIO_ORIGEM}/${IDHOST}_$(date +%A).txt"

# Data utilizada no backup do XML
DATA=$(date +%Y%m%d-%H%M%S)

# Para onde vao os arquivos
DIRETORIO_DESTINO="${DIRETORIO_DESTINO_BASE%/}/${IDHOST}"
DESTINO_REMOTO="${USUREMOTO}@${IPREMOTO}:${DIRETORIO_DESTINO}"

SSH_RSYNC="ssh -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -i $CHAVE"

# Status geral da coleta
status=0

# Inventario temporario protegido, fora do diretorio dos scripts.
PASTA_LOGS="$(mktemp -d "$DIRETORIO_CONFIG/.logs.XXXXXXXX")" || erro "Falha ao criar diretorio temporario"
INVENTARIO_LOGS="$PASTA_LOGS/.inventario-logs"
LISTA_LOGS="$PASTA_LOGS/.lista-logs"
trap 'rm -f "$INVENTARIO_LOGS" "$LISTA_LOGS"; rmdir "$PASTA_LOGS"' 0
trap 'exit 1' HUP INT TERM

# FreeBSD: find -x, stat -f e /bin/sh, sem depender de Bash.
# O find passa os nomes como argumentos; a lista para rsync usa NUL.
preparar_logs() {
    agora="$(date +%s)" || return 1
    corte=$(( agora - IDADE_MAXIMA_LOG * 86400 ))
    printf '\n=== Politica de coleta de logs ===\n' || return 1
    printf 'Limite por arquivo: %s (%s bytes)\nIdade maxima: %s dias (mtime)\n' \
        "$TAMANHO_MAXIMO_LOG" "$LIMITE_BYTES" "$IDADE_MAXIMA_LOG" || return 1
    : > "$LISTA_LOGS" && : > "$INVENTARIO_LOGS" || return 1
    find -x /var/log -type f -exec /bin/sh -c '
        limite=$1 corte=$2 lista=$3 inventario=$4
        shift 4
        for caminho do
            metadados="$(stat -f "%z %m" "$caminho")" || exit 1
            bytes=${metadados%% *}
            segundos=${metadados#* }
            case "$bytes" in ""|*[!0-9]*) exit 1 ;; esac
            case "${segundos#-}" in ""|*[!0-9]*) exit 1 ;; esac
            relativo=${caminho#/var/log/}
            motivo=""
            if [ "$bytes" -gt "$limite" ]; then motivo="tamanho"; fi
            if [ "$segundos" -le "$corte" ]; then motivo="${motivo:+$motivo e }idade"; fi
            if [ -n "$motivo" ]; then
                exibicao="$(printf "%s" "$relativo" | LC_ALL=C tr -c "[:print:]" "?")" || exit 1
                printf "EXCLUIDO do envio: %s | %s bytes | motivo: %s\n" "$exibicao" "$bytes" "$motivo" || exit 1
                printf "E\n" >> "$inventario" || exit 1
            else
                printf "./%s\000" "$relativo" >> "$lista" || exit 1
                printf "S %s\n" "$bytes" >> "$inventario" || exit 1
            fi
        done
    ' sh "$LIMITE_BYTES" "$corte" "$LISTA_LOGS" "$INVENTARIO_LOGS" {} + || return 1
    awk '$1 == "S" { n++; total += $2 } $1 == "E" { e++ }
         END { printf "Selecionados: %d arquivo(s), %.0f bytes estimados\nExcluidos: %d arquivo(s)\n", n, total, e }' \
         "$INVENTARIO_LOGS"
}


##############################################################
# Parte II: Geração dos arquivos para envio
##############################################################

"${DIRETORIO_ORIGEM}/coletar-agendamentos.sh" \
    > "$NOME_ARQUIVO" 2>&1 || status=1

LOGS_OK=0
if preparar_logs >> "$NOME_ARQUIVO" 2>&1; then
    LOGS_OK=1
else
    printf '\nERRO: Politica de logs nao aplicada; nenhum log sera enviado.\n' >> "$NOME_ARQUIVO"
    status=1
fi

##############################################################
# Parte III: Envio dos arquivos
##############################################################

# Os diretorios remotos devem ser preparados pelo administrador do config.

# Arquivo que foi gerado
rsync -tv -e "$SSH_RSYNC" \
    "$NOME_ARQUIVO" "${DESTINO_REMOTO}/" &&
    rm "$NOME_ARQUIVO" || status=1

# Backup da configuracao do pfSense (XML em claro no destino, para
# compactacao/criptografia pelo servidor central antes da publicacao Git).
rsync -tpv --chmod=F600 -e "$SSH_RSYNC" \
    /conf/config.xml \
    "${DESTINO_REMOTO}/${IDHOST}-${DATA}.xml" || status=1

# Lista explicita de arquivos: sem recursao e sem exclusao no destino.
if [ "$LOGS_OK" -eq 1 ] && [ -s "$LISTA_LOGS" ]; then
    rsync -tv --from0 --files-from="$LISTA_LOGS" \
        --max-size="$TAMANHO_MAXIMO_LOG" -e "$SSH_RSYNC" -- \
        /var/log/ "$DESTINO_REMOTO/logs/" || status=1
fi

# Somente scripts .sh no primeiro nivel, como na coleta anterior.
rsync -rtv -e "$SSH_RSYNC" --include='/*.sh' --exclude='*' \
    "$DIRETORIO_ORIGEM/" "${DESTINO_REMOTO}/scripts/" || status=1

exit "$status"
