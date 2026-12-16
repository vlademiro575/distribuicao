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

##############################################################
# Parte II: Geração dos arquivos para envio
##############################################################

"${DIRETORIO_ORIGEM}/coletar-agendamentos.sh" \
    > "$NOME_ARQUIVO" 2>&1 || status=1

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

# Logs: preserve a retencao anterior (sem --delete).
rsync -rtv -e "$SSH_RSYNC" \
    /var/log/ "${DESTINO_REMOTO}/logs/" || status=1

# Somente scripts .sh no primeiro nivel, como na coleta anterior.
rsync -rtv -e "$SSH_RSYNC" --include='/*.sh' --exclude='*' \
    "$DIRETORIO_ORIGEM/" "${DESTINO_REMOTO}/scripts/" || status=1

exit "$status"
