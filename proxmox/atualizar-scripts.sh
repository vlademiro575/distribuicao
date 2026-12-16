#!/bin/bash
# Atualizador de scripts de coleta - Proxmox
# Sem argumentos: baixa e valida, sem instalar.
# --apply: instala a versao autenticada e registra a versao local.
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C
umask 077

erro() { echo "ERRO: $*" >&2; exit 1; }

case "${1:-}" in
    ""|--apply) ;;
    *) erro "Uso: $0 [--apply]" ;;
esac
[ "$#" -le 1 ] || erro "Argumentos em excesso"
[ "$EUID" -eq 0 ] || erro "Execute como root"

BASE="/root/distribuicao"
ARQUIVO_CONFIG="$BASE/config.conf"
ASSINANTES="$BASE/allowed_signers"
ESTADO="$BASE/proxmox-versao-instalada"

arquivo_protegido() {
    [ -f "$1" ] && [ ! -L "$1" ] &&
        [ "$(stat -c '%u:%a' -- "$1")" = "0:600" ]
}
[ -d "$BASE" ] && [ ! -L "$BASE" ] &&
    [ "$(stat -c '%u:%a' -- "$BASE")" = "0:700" ] ||
    erro "Diretorio de configuracao inseguro"
arquivo_protegido "$ARQUIVO_CONFIG" || erro "config.conf inseguro ou ausente"
arquivo_protegido "$ASSINANTES" || erro "allowed_signers inseguro ou ausente"
unset PLATAFORMA DIRETORIO_ORIGEM URL_DISTRIBUICAO
source "$ARQUIVO_CONFIG" || erro "Falha ao carregar config.conf"
[ "${PLATAFORMA:-}" = proxmox ] || erro "Plataforma incorreta"
DESTINO="${DIRETORIO_ORIGEM:-}"
URL="${URL_DISTRIBUICAO:-}"
URL="${URL%/}"
[[ "$URL" == https://* && "$URL" != *\?* && "$URL" != *\#* ]] ||
    erro "URL_DISTRIBUICAO deve ser uma URL HTTPS sem query ou fragmento"
[[ "$DESTINO" == /* && "$DESTINO" != / ]] &&
    [ -d "$DESTINO" ] && [ ! -L "$DESTINO" ] &&
    [ "$(stat -c '%u' -- "$DESTINO")" = 0 ] ||
    erro "Diretorio de scripts invalido"
modo="$(stat -c '%a' -- "$DESTINO")"
(( (8#$modo & 0022) == 0 )) || erro "Diretorio de scripts permite escrita por terceiros"

exec 9>"$BASE/atualizar-scripts.lock"
flock -n 9 || erro "Atualizacao em andamento"
TEMP="$(mktemp -d "$BASE/.atualizacao.XXXXXXXX")"
INSTALACAO=""
LIMPEZA_ESTADO=""
trap 'rm -rf -- "$TEMP"; [ -z "$INSTALACAO" ] || rm -f -- "$INSTALACAO"; [ -z "$LIMPEZA_ESTADO" ] || rm -f -- "$LIMPEZA_ESTADO"' EXIT
mkdir "$TEMP/debian" "$TEMP/proxmox"

# Lista fechada: nenhum caminho recebido da rede e usado para instalar arquivos.
ARQUIVOS=(
    debian/coletar-agendamentos.sh
    debian/coletar-disco-generico.sh
    debian/coletar-hardware.sh
    debian/coletar-rede.sh
    debian/coletar-seguranca.sh
    debian/coletar-servicos.sh
    debian/coletar-sistema.sh
    debian/coletar-smart.sh
    proxmox/coletar-container-proxmox.sh
    proxmox/coletar-proxmox.sh
    proxmox/index.sh
    proxmox/atualizar-scripts.sh
)
VERSAO_ARQUIVO="proxmox/VERSION"

baixar() {
    wget --no-config --https-only --max-redirect=0 --timeout=30 --tries=2 \
        -q -O "$TEMP/$1" -- "$URL/$1" ||
        erro "Falha no download: $1"
    [ -s "$TEMP/$1" ] || erro "Arquivo vazio: $1"
}

# Autenticar o manifesto antes de interpretar o seu conteudo.
baixar proxmox/SHA256SUMS
baixar proxmox/SHA256SUMS.sig
ssh-keygen -Y verify -f "$ASSINANTES" -I distribuicao -n distribuicao \
    -s "$TEMP/proxmox/SHA256SUMS.sig" < "$TEMP/proxmox/SHA256SUMS" ||
    erro "Assinatura do manifesto rejeitada"

# Validar formato, caminhos, duplicatas e conjunto completo de arquivos.
declare -A ESPERADOS=()
for caminho in "$VERSAO_ARQUIVO" "${ARQUIVOS[@]}"; do
    ESPERADOS["$caminho"]=1
done
while IFS= read -r linha || [ -n "$linha" ]; do
    [[ "$linha" =~ ^[0-9a-f]{64}[[:space:]][[:space:]]([a-zA-Z0-9._/-]+)$ ]] ||
        erro "Linha invalida no manifesto"
    caminho="${BASH_REMATCH[1]}"
    [[ "${ESPERADOS[$caminho]:-}" = 1 ]] || erro "Caminho inesperado ou duplicado: $caminho"
    unset 'ESPERADOS[$caminho]'
done < "$TEMP/proxmox/SHA256SUMS"
[ "${#ESPERADOS[@]}" -eq 0 ] || erro "Manifesto incompleto"

for caminho in "$VERSAO_ARQUIVO" "${ARQUIVOS[@]}"; do
    baixar "$caminho"
done
(cd "$TEMP" && sha256sum --strict --check proxmox/SHA256SUMS) ||
    erro "Integridade dos arquivos rejeitada"

VERSAO="$(cat "$TEMP/$VERSAO_ARQUIVO")"
[[ "$VERSAO" =~ ^[1-9][0-9]{0,8}$ ]] || erro "Versao invalida"
HASH_MANIFESTO="$(sha256sum "$TEMP/proxmox/SHA256SUMS")"
HASH_MANIFESTO="${HASH_MANIFESTO%% *}"
if [ -e "$ESTADO" ] || [ -L "$ESTADO" ]; then
    arquivo_protegido "$ESTADO" || erro "Estado local inseguro"
    read -r ANTERIOR HASH_ANTERIOR SOBRA < "$ESTADO" || erro "Estado local invalido"
    [[ "$ANTERIOR" =~ ^[1-9][0-9]{0,8}$ && "$HASH_ANTERIOR" =~ ^[0-9a-f]{64}$ && -z "$SOBRA" ]] ||
        erro "Estado local invalido"
    (( VERSAO >= ANTERIOR )) || erro "Versao anterior a instalada"
    if [[ "$VERSAO" = "$ANTERIOR" && "$HASH_MANIFESTO" != "$HASH_ANTERIOR" ]]; then
        erro "Manifesto diferente para a mesma versao"
    fi
fi

echo "Versao autenticada: $VERSAO"
for caminho in "${ARQUIVOS[@]}"; do
    arquivo="$TEMP/$caminho"
    case "$(head -n 1 "$arquivo")" in
        '#!/bin/bash'|'#!/usr/bin/env bash') bash -n "$arquivo" ;;
        '#!/bin/sh'|'#!/usr/bin/env sh') sh -n "$arquivo" ;;
        *) erro "Interpretador inesperado: $caminho" ;;
    esac
    nome="${caminho##*/}"
    if cmp -s "$arquivo" "$DESTINO/$nome"; then
        echo "Sem alteracao: $nome"
    else
        echo "Novo ou alterado: $nome"
    fi
done

if [ "${1:-}" != "--apply" ]; then
    echo "Validacao concluida. Nenhum script instalado."
    exit 0
fi

# Executar manualmente fora do horario da coleta.
BACKUP="$(mktemp -d "$BASE/scripts-backup.XXXXXXXX")"
cp -a -- "$DESTINO/." "$BACKUP/"
if [ -e "$ESTADO" ]; then
    cp -a -- "$ESTADO" "$BACKUP/.estado-anterior"
fi
echo "Backup: $BACKUP"
for caminho in "${ARQUIVOS[@]}"; do
    nome="${caminho##*/}"
    # Temporario no mesmo sistema de arquivos, para substituicao por rename.
    INSTALACAO="$(mktemp "$DESTINO/.instalacao.XXXXXXXX")"
    install -o root -g root -m 700 -- "$TEMP/$caminho" "$INSTALACAO"
    mv -fT -- "$INSTALACAO" "$DESTINO/$nome"
    INSTALACAO=""
done
LIMPEZA_ESTADO="$(mktemp "$BASE/.estado.XXXXXXXX")"
printf '%s %s\n' "$VERSAO" "$HASH_MANIFESTO" > "$LIMPEZA_ESTADO"
mv -fT -- "$LIMPEZA_ESTADO" "$ESTADO"
LIMPEZA_ESTADO=""
echo "Atualizacao concluida: versao $VERSAO"
