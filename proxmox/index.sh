#!/bin/bash
#############################################################
# Parte I: Declaração das variáveis do script
#############################################################

# PATH (O CRONTAB nao inclui)
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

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

##############################################################
# Parte III: Envio dos arquivos
##############################################################

# Os diretorios remotos devem ser preparados pelo administrador do config.

# Arquivo que foi gerado
rsync -tv -e "$SSH_RSYNC" \
    "$NOME_ARQUIVO" "$DESTINO_REMOTO/" && \
    rm -- "$NOME_ARQUIVO" || STATUS=1

# Logs
rsync -rtv --delete-delay -e "$SSH_RSYNC" \
    /var/log/ "$DESTINO_REMOTO/logs/" || STATUS=1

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

