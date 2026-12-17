#!/bin/bash
#############################################################
# Parte I: Declaração das variáveis do script
#############################################################

# PATH (O CRONTAB nao inclui)
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
umask 077
erro() { echo "ERRO: $*" >&2; exit 1; }

# Configuracao local (mantida fora do repositorio)
DIRETORIO_CONFIG="/root/distribuicao"
ARQUIVO_CONFIG="${DIRETORIO_CONFIG}/config.conf"

if [ ! -d "$DIRETORIO_CONFIG" ] || [ -L "$DIRETORIO_CONFIG" ] ||
   [ "$(stat -c '%u:%a' -- "$DIRETORIO_CONFIG")" != "0:700" ]; then
    echo "ERRO: Diretorio de configuracao deve pertencer ao root e ter permissao 700." >&2
    exit 1
fi

if [ ! -f "$ARQUIVO_CONFIG" ] || [ -L "$ARQUIVO_CONFIG" ] ||
   [ "$(stat -c '%u:%a' -- "$ARQUIVO_CONFIG")" != "0:600" ] ||
   [ ! -r "$ARQUIVO_CONFIG" ]; then
    echo "ERRO: config.conf deve ser arquivo regular do root, com permissao 600." >&2
    exit 1
fi

# Nao utilizar valores eventualmente herdados do ambiente.
unset PLATAFORMA DIRETORIO_ORIGEM DIRETORIO_DESTINO_BASE USUREMOTO IPREMOTO
unset TAMANHO_MAXIMO_LOG IDADE_MAXIMA_LOG

if ! source "$ARQUIVO_CONFIG"; then
    echo "ERRO: Falha ao carregar config.conf." >&2
    exit 1
fi

if [ "${PLATAFORMA:-}" != "proxmox" ]; then
    echo "ERRO: PLATAFORMA deve ser proxmox." >&2
    exit 1
fi

if [[ "${DIRETORIO_ORIGEM:-}" != /* || "$DIRETORIO_ORIGEM" == "/" ||
      ! -d "$DIRETORIO_ORIGEM" ||
      ! "${DIRETORIO_DESTINO_BASE:-}" =~ ^/[a-zA-Z0-9._/-]+$ ||
      ! "${USUREMOTO:-}" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]*$ ||
      ! "${IPREMOTO:-}" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]]; then
    echo "ERRO: Diretorios, usuario ou endereco remoto invalidos em config.conf." >&2
    exit 1
fi

# Politica local: MiB inteiros (1 a 90) e janela de 1 a 3650 dias.
# Valores ausentes usam os padroes seguros; valores invalidos interrompem.
TAMANHO_MAXIMO_LOG="${TAMANHO_MAXIMO_LOG-20M}"
IDADE_MAXIMA_LOG="${IDADE_MAXIMA_LOG-30}"
[[ "$TAMANHO_MAXIMO_LOG" =~ ^[1-9][0-9]?M$ ]] &&
    (( ${TAMANHO_MAXIMO_LOG%M} <= 90 )) ||
    erro "TAMANHO_MAXIMO_LOG deve ser de 1M a 90M"
[[ "$IDADE_MAXIMA_LOG" =~ ^[1-9][0-9]{0,3}$ ]] &&
    (( IDADE_MAXIMA_LOG <= 3650 )) ||
    erro "IDADE_MAXIMA_LOG deve ser de 1 a 3650 dias"
LIMITE_BYTES=$(( ${TAMANHO_MAXIMO_LOG%M} * 1024 * 1024 ))

# Variavel IDHOST armazena o identificador geral do HOST.
# Pode ou nao ser o hostname.
# Uso ela para nomear a chave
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

# Nome do arquivo a ser gerado
NOME_ARQUIVO="${DIRETORIO_ORIGEM}/${IDHOST}_$(date +%A).txt"

# Para onde vai o arquivo
DIRETORIO_DESTINO="${DIRETORIO_DESTINO_BASE%/}/${IDHOST}"
DESTINO_REMOTO="${USUREMOTO}@${IPREMOTO}:${DIRETORIO_DESTINO}"

# Parametros do SSH utilizado pelo rsync
SSH_RSYNC="ssh -o BatchMode=yes -o IdentitiesOnly=yes -i $CHAVE"

# Status geral do envio
STATUS=0

# Inventario temporario protegido, fora do diretorio dos scripts.
PASTA_LOGS="$(mktemp -d "$DIRETORIO_CONFIG/.logs.XXXXXXXX")" || erro "Falha ao criar diretorio temporario"
INVENTARIO_LOGS="$PASTA_LOGS/.inventario-logs"
LISTA_LOGS="$PASTA_LOGS/.lista-logs"
trap 'rm -f -- "$INVENTARIO_LOGS" "$LISTA_LOGS"; rmdir -- "$PASTA_LOGS"' EXIT
trap 'exit 1' HUP INT TERM

# Inventariar apenas arquivos regulares, sem seguir links ou atravessar
# outros sistemas de arquivos. Campos NUL preservam nomes com espacos e
# quebras de linha; caminhos ficam relativos a /var/log.
preparar_logs() {
    local agora corte bytes mtime segundos caminho motivo
    local selecionados=0 excluidos=0 total=0
    agora="$(date +%s)" || return 1
    corte=$(( agora - IDADE_MAXIMA_LOG * 86400 ))
    printf '\n=== Politica de coleta de logs ===\n' || return 1
    printf 'Limite por arquivo: %s (%s bytes)\nIdade maxima: %s dias (mtime)\n' \
        "$TAMANHO_MAXIMO_LOG" "$LIMITE_BYTES" "$IDADE_MAXIMA_LOG" || return 1
    find /var/log -xdev -type f -printf '%s\0%T@\0%P\0' > "$INVENTARIO_LOGS" || return 1
    : > "$LISTA_LOGS" || return 1
    while IFS= read -r -d '' bytes; do
        IFS= read -r -d '' mtime && IFS= read -r -d '' caminho || return 1
        segundos="${mtime%%.*}"
        [[ "$bytes" =~ ^[0-9]+$ && "$segundos" =~ ^-?[0-9]+$ && -n "$caminho" ]] || return 1
        motivo=""
        if (( bytes > LIMITE_BYTES )); then
            motivo="tamanho"
        fi
        if (( segundos <= corte )); then
            motivo="${motivo:+$motivo e }idade"
        fi
        if [ -n "$motivo" ]; then
            printf 'EXCLUIDO do envio: %q | %s bytes | motivo: %s\n' "$caminho" "$bytes" "$motivo" || return 1
            (( excluidos += 1 ))
        else
            printf './%s\0' "$caminho" >> "$LISTA_LOGS" || return 1
            (( selecionados += 1, total += bytes ))
        fi
    done < "$INVENTARIO_LOGS"
    printf 'Selecionados: %s arquivo(s), %s bytes estimados\nExcluidos: %s arquivo(s)\n' \
        "$selecionados" "$total" "$excluidos"
}



##############################################################
# Parte II: Geração dos arquivos para envio
##############################################################

"${DIRETORIO_ORIGEM}/coletar-sistema.sh" > "$NOME_ARQUIVO"
"${DIRETORIO_ORIGEM}/coletar-hardware.sh" >> "$NOME_ARQUIVO"
"${DIRETORIO_ORIGEM}/coletar-disco-generico.sh" >> "$NOME_ARQUIVO"
"${DIRETORIO_ORIGEM}/coletar-smart.sh" >> "$NOME_ARQUIVO"
"${DIRETORIO_ORIGEM}/coletar-seguranca.sh" >> "$NOME_ARQUIVO"
"${DIRETORIO_ORIGEM}/coletar-rede.sh" >> "$NOME_ARQUIVO"
"${DIRETORIO_ORIGEM}/coletar-servicos.sh" >> "$NOME_ARQUIVO"
"${DIRETORIO_ORIGEM}/coletar-agendamentos.sh" >> "$NOME_ARQUIVO"

"${DIRETORIO_ORIGEM}/coletar-proxmox.sh" >> "$NOME_ARQUIVO"
"${DIRETORIO_ORIGEM}/coletar-container-proxmox.sh" >> "$NOME_ARQUIVO"

LOGS_OK=0
if preparar_logs >> "$NOME_ARQUIVO" 2>&1; then
    LOGS_OK=1
else
    printf '\nERRO: Politica de logs nao aplicada; nenhum log sera enviado.\n' >> "$NOME_ARQUIVO"
    STATUS=1
fi

##############################################################
# Parte III: Envio dos arquivos
##############################################################

# Os diretorios remotos devem ser preparados pelo administrador do config.

# Arquivo que foi gerado
rsync -tv -e "$SSH_RSYNC" \
    "$NOME_ARQUIVO" "$DESTINO_REMOTO/" && \
    rm -- "$NOME_ARQUIVO" || STATUS=1

# Lista explicita de arquivos: sem recursao e sem exclusao no destino.
if [ "$LOGS_OK" -eq 1 ] && [ -s "$LISTA_LOGS" ]; then
    rsync -tv --from0 --files-from="$LISTA_LOGS" \
        --max-size="$TAMANHO_MAXIMO_LOG" -e "$SSH_RSYNC" -- \
        /var/log/ "$DESTINO_REMOTO/logs/" || STATUS=1
fi

# Os próprios scripts que compoem esse sistema de coleta
rsync -rtv --delete-delay -e "$SSH_RSYNC" \
    --exclude="/${IDHOST}_*.txt" \
    "$DIRETORIO_ORIGEM/" \
    "$DESTINO_REMOTO/scripts/" || STATUS=1

# Configuração principal do SSH
rsync -tv -e "$SSH_RSYNC" \
    /etc/ssh/sshd_config \
    "$DESTINO_REMOTO/ssh/" || STATUS=1

# Configurações adicionais do SSH
if [ -d /etc/ssh/sshd_config.d ]; then
    rsync -rtv --delete-delay -e "$SSH_RSYNC" \
        /etc/ssh/sshd_config.d/ \
        "$DESTINO_REMOTO/ssh/sshd_config.d/" || STATUS=1
fi

exit "$STATUS"

