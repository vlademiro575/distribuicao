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
} > "$NOME_ARQUIVO" 2>&1 || erro "Falha ao gerar relatorio"

# Diretorios remotos sao preparados no config. Sem comandos remotos
# arbitrarios e sem exclusao de arquivos no destino.
if rsync -tpv --chmod=F600 -e "$SSH_RSYNC" -- "$NOME_ARQUIVO" "${DESTINO_REMOTO}/"; then
    rm -- "$NOME_ARQUIVO" && rmdir -- "$PASTA_RELATORIO" || STATUS=1
else
    echo "ERRO: Relatorio preservado em $NOME_ARQUIVO" >&2
    STATUS=1
fi

rsync -rtv -e "$SSH_RSYNC" -- /var/log/ "${DESTINO_REMOTO}/logs/" || STATUS=1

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
