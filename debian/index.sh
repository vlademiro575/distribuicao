#!/bin/bash
# Coleta e envio para servidores Debian e Ubuntu (PLATAFORMA=debian).
set -u
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C
export TERM=dumb PAGER=cat SYSTEMD_PAGER=cat
umask 077

erro() { echo "ERRO: $*" >&2; exit 1; }
[ "$#" -eq 0 ] || erro "Uso: $0"
[ "$EUID" -eq 0 ] || erro "Execute como root"

BASE="/root/distribuicao"
CONFIG="$BASE/config.conf"
ARQUIVO_IDHOST="/root/IDHOST"

arquivo_protegido() {
    [ -f "$1" ] && [ ! -L "$1" ] &&
        [ "$(stat -c '%u:%a' -- "$1")" = "0:600" ]
}
diretorio_protegido() {
    [ -d "$1" ] && [ ! -L "$1" ] &&
        [ "$(stat -c '%u:%a' -- "$1")" = "0:700" ]
}
diretorio_protegido "$BASE" || erro "Diretorio de configuracao inseguro"
arquivo_protegido "$CONFIG" || erro "config.conf inseguro ou ausente"
arquivo_protegido "$ARQUIVO_IDHOST" || erro "IDHOST inseguro ou ausente"

unset PLATAFORMA DIRETORIO_ORIGEM DIRETORIO_DESTINO_BASE USUREMOTO IPREMOTO
unset TAMANHO_MAXIMO_LOG IDADE_MAXIMA_LOG
source "$CONFIG" || erro "Falha ao carregar config.conf"
[ "${PLATAFORMA:-}" = debian ] || erro "PLATAFORMA deve ser debian (Debian/Ubuntu)"
DIRETORIO_ORIGEM="${DIRETORIO_ORIGEM:-}"
[[ "$DIRETORIO_ORIGEM" == /* && "$DIRETORIO_ORIGEM" != / ]] &&
    diretorio_protegido "$DIRETORIO_ORIGEM" || erro "Diretorio dos scripts deve ser root:700"
[[ "${DIRETORIO_DESTINO_BASE:-}" =~ ^/[a-zA-Z0-9._/-]+$ &&
    "${DIRETORIO_DESTINO_BASE%/}" != "" &&
    ! "${DIRETORIO_DESTINO_BASE}/" =~ /\.\.?/ &&
    "${USUREMOTO:-}" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]*$ &&
    "${IPREMOTO:-}" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]] ||
    erro "Destino remoto invalido em config.conf"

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

IDHOST="$(cat "$ARQUIVO_IDHOST")" || erro "Falha ao ler IDHOST"
[[ "$IDHOST" =~ ^[a-z0-9][a-z0-9-]*$ ]] || erro "IDHOST vazio ou invalido"
CHAVE="/root/.ssh/$IDHOST"
arquivo_protegido "$CHAVE" || erro "Chave SSH insegura ou ausente (esperado root:600)"
command -v rsync >/dev/null || erro "rsync nao encontrado"
command -v flock >/dev/null || erro "flock nao encontrado"

# A mesma trava e utilizada pelo atualizador: nao executar os dois juntos.
exec 9>"$BASE/operacao.lock"
flock -n 9 || erro "Coleta ou atualizacao em andamento"

COLETORES=(
    coletar-sistema.sh
    coletar-hardware.sh
    coletar-disco-generico.sh
    coletar-smart.sh
    coletar-seguranca.sh
    coletar-rede.sh
    coletar-servicos.sh
    coletar-agendamentos.sh
)
GERENCIADOS=("${COLETORES[@]}" index.sh atualizar-scripts.sh)
SCRIPTS=()
for nome in "${GERENCIADOS[@]}"; do
    arquivo="$DIRETORIO_ORIGEM/$nome"
    [ -f "$arquivo" ] && [ ! -L "$arquivo" ] &&
        [ "$(stat -c '%u:%a' -- "$arquivo")" = "0:700" ] ||
        erro "Script gerenciado ausente ou inseguro: $nome"
    SCRIPTS+=("$arquivo")
done

# O ID identifica o destino; a chave individual e que autentica o cliente.
DESTINO_REMOTO="${USUREMOTO}@${IPREMOTO}:${DIRETORIO_DESTINO_BASE%/}/${IDHOST}"
SSH_RSYNC="ssh -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -i $CHAVE"
STATUS=0
PASTA_RELATORIO="$(mktemp -d "$BASE/coleta.XXXXXXXX")" || erro "Falha ao criar diretorio temporario"
NOME_ARQUIVO="$PASTA_RELATORIO/${IDHOST}_$(date +%A).txt"
INVENTARIO_LOGS="$PASTA_RELATORIO/.inventario-logs"
LISTA_LOGS="$PASTA_RELATORIO/.lista-logs"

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


# Guardar o relatorio parcial mesmo se algum coletor falhar. Em ambientes
# virtualizados o SMART pode nao estar disponivel; registrar o retorno.
{
    printf 'IDHOST: %s\nColeta (UTC): %s\n' "$IDHOST" "$(date -u +%FT%TZ)"
    for nome in "${COLETORES[@]}"; do
        printf '\n=== %s ===\n' "$nome"
        "$DIRETORIO_ORIGEM/$nome"
        retorno=$?
        if [ "$retorno" -ne 0 ]; then
            printf '\nAVISO: %s retornou %s\n' "$nome" "$retorno"
            STATUS=1
        fi
    done
    LOGS_OK=0
    if preparar_logs; then
        LOGS_OK=1
    else
        printf '\nERRO: Politica de logs nao aplicada; nenhum log sera enviado.\n'
        STATUS=1
    fi
} > "$NOME_ARQUIVO" 2>&1 || erro "Falha ao gerar relatorio"

# Diretorios remotos sao preparados no config. Sem comandos remotos
# arbitrarios e sem exclusao de arquivos no destino.
if rsync -tpv --chmod=F600 -e "$SSH_RSYNC" -- "$NOME_ARQUIVO" "${DESTINO_REMOTO}/"; then
    rm -- "$NOME_ARQUIVO" || STATUS=1
else
    echo "ERRO: Relatorio preservado em $NOME_ARQUIVO" >&2
    STATUS=1
fi

# Lista de arquivos (nao diretorios): nao usar -r nem --delete.
# O max-size revalida o tamanho durante a preparacao da transferencia.
if [ "$LOGS_OK" -eq 1 ] && [ -s "$LISTA_LOGS" ]; then
    rsync -tv --from0 --files-from="$LISTA_LOGS" \
        --max-size="$TAMANHO_MAXIMO_LOG" -e "$SSH_RSYNC" -- \
        /var/log/ "${DESTINO_REMOTO}/logs/" || STATUS=1
fi
rm -f -- "$INVENTARIO_LOGS" "$LISTA_LOGS" || STATUS=1
if [ ! -e "$NOME_ARQUIVO" ]; then
    rmdir -- "$PASTA_RELATORIO" || STATUS=1
fi

# Apenas os dez programas gerenciados, nao a configuracao, chaves,
# relatorios temporarios ou scripts locais particulares.
rsync -tv -e "$SSH_RSYNC" -- "${SCRIPTS[@]}" "${DESTINO_REMOTO}/scripts/" || STATUS=1

# Um cliente pode nao ter openssh-server instalado.
if [ -f /etc/ssh/sshd_config ] && [ ! -L /etc/ssh/sshd_config ]; then
    rsync -tv -e "$SSH_RSYNC" -- /etc/ssh/sshd_config "${DESTINO_REMOTO}/ssh/" || STATUS=1
fi
if [ -d /etc/ssh/sshd_config.d ]; then
    shopt -s nullglob
    CONFIGS=()
    for arquivo in /etc/ssh/sshd_config.d/*.conf; do
        [ -f "$arquivo" ] && [ ! -L "$arquivo" ] && CONFIGS+=("$arquivo")
    done
    if [ "${#CONFIGS[@]}" -gt 0 ]; then
        rsync -tv -e "$SSH_RSYNC" -- "${CONFIGS[@]}" "${DESTINO_REMOTO}/ssh/sshd_config.d/" || STATUS=1
    fi
fi

exit "$STATUS"
